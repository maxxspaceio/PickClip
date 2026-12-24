-- =============================================================================
-- PickClip · 拾集 — Supabase 初始化表结构（草稿 v1）
-- 2026-12-13
--
-- 适用：Supabase 托管 PostgreSQL（Auth + RLS + pgvector + Realtime + Storage）
-- 说明：本文件为 MVP 草稿，字段与《多端剪藏软件-产品与技术方案》2.1.2 / 3.3 对齐；
--       上线前需在自己的 Supabase 项目里实际执行并按真实 embedding 模型调整维度。
--
-- 执行方式：Supabase Dashboard → SQL Editor 粘贴运行；或 supabase db push。
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 扩展
-- -----------------------------------------------------------------------------
create extension if not exists vector;        -- pgvector：语义向量检索
create extension if not exists pg_trgm;       -- 模糊匹配（标题/标签拼写容错）
create extension if not exists pgcrypto;      -- gen_random_uuid()（Supabase 默认已内置，保险起见）

-- -----------------------------------------------------------------------------
-- 通用：updated_at 自动维护触发器
-- -----------------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- =============================================================================
-- items：条目主表（剪藏正文 + 元数据 + 同步状态）
-- =============================================================================
create table if not exists public.items (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references auth.users(id) on delete cascade,

  -- 网址与去重
  canonical_url   text not null,                 -- 规范化后的 URL（去 utm_* 等跟踪参数）
  url             text not null,                 -- 原始 URL
  content_hash    text,                          -- 正文哈希，重复剪藏去重

  -- 展示元数据
  title           text not null default '',
  site_name       text,
  site_favicon    text,
  author          text,
  published_at    timestamptz,                   -- 原文发布时间
  clipped_at      timestamptz not null default now(),  -- 剪藏时间

  -- 正文与 AI 整理
  content         text,                          -- 正文 Markdown
  excerpt         text,                          -- AI 摘要（可手动改写）
  category_path   text,                          -- AI 自动分类路径，如 AI/大模型/论文
  language        text,                          -- 语言
  word_count      integer,
  reading_minutes integer,
  metadata        jsonb not null default '{}'::jsonb,  -- 域名、字数、来源平台等

  -- 同步与冲突
  revision        bigint not null default 1,     -- 版本号，每次修改 +1
  device_source   text,                          -- 最后修改设备（如 windows / ios / android / extension）
  deleted_at      timestamptz,                   -- 软删除墓碑：非空表示已删除，仍参与增量同步

  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

create index if not exists items_user_updated_idx on public.items (user_id, updated_at desc)
  where deleted_at is null;
create index if not exists items_user_canonical_idx on public.items (user_id, canonical_url);
create index if not exists items_content_hash_idx on public.items (user_id, content_hash);
create index if not exists items_title_trgm_idx on public.items using gin (title gin_trgm_ops);

-- 服务端全文检索（simple 分词；中文分词见 README 说明，MVP 可先靠 pg_trgm + 向量）
alter table public.items add column fts tsvector
  generated always as (
    setweight(to_tsvector('simple', coalesce(title, '')), 'A') ||
    setweight(to_tsvector('simple', coalesce(excerpt, '')), 'B') ||
    setweight(to_tsvector('simple', coalesce(content, '')), 'C')
  ) stored;
create index if not exists items_fts_idx on public.items using gin (fts);

drop trigger if exists items_set_updated_at on public.items;
create trigger items_set_updated_at before update on public.items
  for each row execute function public.set_updated_at();

-- =============================================================================
-- tags：标签（AI 自动 + 用户手动，分开标记）
-- =============================================================================
create table if not exists public.tags (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users(id) on delete cascade,
  name        text not null,
  color       text,
  is_auto     boolean not null default false,   -- true = AI 自动标签，false = 手动
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  unique (user_id, name)
);

create index if not exists tags_user_idx on public.tags (user_id, name);
drop trigger if exists tags_set_updated_at on public.tags;
create trigger tags_set_updated_at before update on public.tags
  for each row execute function public.set_updated_at();

-- 条目-标签关联
create table if not exists public.item_tags (
  item_id     uuid not null references public.items(id) on delete cascade,
  tag_id      uuid not null references public.tags(id) on delete cascade,
  source      text not null default 'manual',   -- manual / auto
  created_at  timestamptz not null default now(),
  primary key (item_id, tag_id)
);
create index if not exists item_tags_tag_idx on public.item_tags (tag_id);

-- =============================================================================
-- collections：集合 / 目录（层级，AI 自动归类 + 用户手动）
-- =============================================================================
create table if not exists public.collections (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users(id) on delete cascade,
  name        text not null,
  parent_id   uuid references public.collections(id) on delete set null,
  path        text,                             -- 物化路径，如 AI/大模型
  sort_order  integer not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create index if not exists collections_user_idx on public.collections (user_id, parent_id);
drop trigger if exists collections_set_updated_at on public.collections;
create trigger collections_set_updated_at before update on public.collections
  for each row execute function public.set_updated_at();

create table if not exists public.item_collections (
  item_id       uuid not null references public.items(id) on delete cascade,
  collection_id uuid not null references public.collections(id) on delete cascade,
  source        text not null default 'manual',
  created_at    timestamptz not null default now(),
  primary key (item_id, collection_id)
);
create index if not exists item_collections_coll_idx on public.item_collections (collection_id);

-- =============================================================================
-- highlights：划线高亮（选区引用 + 上下文）
-- =============================================================================
create table if not exists public.highlights (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users(id) on delete cascade,
  item_id     uuid not null references public.items(id) on delete cascade,
  quote       text not null,                    -- 选中的原文
  context     text,                              -- 上下文片段
  position    jsonb,                             -- 位置信息（段落/偏移，便于回跳）
  color       text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create index if not exists highlights_item_idx on public.highlights (item_id);
drop trigger if exists highlights_set_updated_at on public.highlights;
create trigger highlights_set_updated_at before update on public.highlights
  for each row execute function public.set_updated_at();

-- =============================================================================
-- attachments：截图 / 图片 / 附件元数据（文件本体存 Supabase Storage）
-- =============================================================================
create table if not exists public.attachments (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references auth.users(id) on delete cascade,
  item_id       uuid references public.items(id) on delete cascade,
  kind          text not null default 'image',  -- screenshot / image / file / snapshot
  storage_path  text not null,                   -- Storage 桶内路径
  file_name     text,                            -- 原始文件名
  mime_type     text,
  size_bytes    bigint,
  created_at    timestamptz not null default now(),
  deleted_at    timestamptz
);

create index if not exists attachments_item_idx on public.attachments (item_id);

-- =============================================================================
-- item_revisions：历史版本（冲突恢复、回溯）
-- =============================================================================
create table if not exists public.item_revisions (
  id            uuid primary key default gen_random_uuid(),
  item_id       uuid not null references public.items(id) on delete cascade,
  user_id       uuid not null references auth.users(id) on delete cascade,
  revision      bigint not null,
  snapshot      jsonb not null,                 -- 该版本完整字段快照
  changed_by    text,                            -- 设备来源
  created_at    timestamptz not null default now()
);

create index if not exists item_revisions_item_idx on public.item_revisions (item_id, revision desc);

-- =============================================================================
-- sync_cursors：各设备同步游标（增量拉取）
-- =============================================================================
create table if not exists public.sync_cursors (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references auth.users(id) on delete cascade,
  device_id       text not null,                 -- 设备唯一标识
  last_synced_at  timestamptz not null default now(),
  last_revision   bigint not null default 0,
  updated_at      timestamptz not null default now(),
  unique (user_id, device_id)
);

-- =============================================================================
-- embeddings：语义向量（正文 + 摘要向量化）
-- 维度按实际 embedding 模型调整：bge-m3 = 1024；text-embedding-3-small = 1536
-- =============================================================================
create table if not exists public.embeddings (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references auth.users(id) on delete cascade,
  item_id         uuid not null references public.items(id) on delete cascade,
  embedding       vector(1024) not null,
  embedding_model text not null default 'bge-m3',
  dims            integer not null default 1024,
  created_at      timestamptz not null default now()
);

create index if not exists embeddings_item_idx on public.embeddings (item_id);
-- HNSW 余弦索引；查询用 <=> 余弦距离
create index if not exists embeddings_hnsw_idx on public.embeddings
  using hnsw (embedding vector_cosine_ops);

-- =============================================================================
-- RLS：每张业务表开启行级安全，用户只能读写自己的数据
-- =============================================================================
do $$
declare t text;
begin
  foreach t in array[
    'items', 'tags', 'item_tags', 'collections', 'item_collections',
    'highlights', 'attachments', 'item_revisions', 'sync_cursors', 'embeddings'
  ] loop
    execute format('alter table public.%I enable row level security;', t);
    execute format('revoke all on table public.%I from anon, authenticated;', t);
    execute format('grant select, insert, update, delete on table public.%I to authenticated;', t);
  end loop;
end $$;

-- 通用策略：user_id = auth.uid()
drop policy if exists "items_owner_all" on public.items;
create policy "items_owner_all" on public.items
  for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "tags_owner_all" on public.tags;
create policy "tags_owner_all" on public.tags
  for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "collections_owner_all" on public.collections;
create policy "collections_owner_all" on public.collections
  for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "highlights_owner_all" on public.highlights;
create policy "highlights_owner_all" on public.highlights
  for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "attachments_owner_all" on public.attachments;
create policy "attachments_owner_all" on public.attachments
  for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "item_revisions_owner_all" on public.item_revisions;
create policy "item_revisions_owner_all" on public.item_revisions
  for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "sync_cursors_owner_all" on public.sync_cursors;
create policy "sync_cursors_owner_all" on public.sync_cursors
  for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "embeddings_owner_all" on public.embeddings;
create policy "embeddings_owner_all" on public.embeddings
  for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- 关联表：通过父表归属校验
drop policy if exists "item_tags_owner_all" on public.item_tags;
create policy "item_tags_owner_all" on public.item_tags
  for all to authenticated
  using (exists (select 1 from public.items i where i.id = item_id and i.user_id = auth.uid()))
  with check (exists (select 1 from public.items i where i.id = item_id and i.user_id = auth.uid()));

drop policy if exists "item_collections_owner_all" on public.item_collections;
create policy "item_collections_owner_all" on public.item_collections
  for all to authenticated
  using (exists (select 1 from public.items i where i.id = item_id and i.user_id = auth.uid()))
  with check (exists (select 1 from public.items i where i.id = item_id and i.user_id = auth.uid()));

-- =============================================================================
-- Realtime：增量变更推送到各端（订阅后按 user_id 过滤）
-- =============================================================================
do $$
declare pub_table text;
begin
  foreach pub_table in array[
    'public.items', 'public.tags', 'public.item_tags', 'public.collections',
    'public.item_collections', 'public.highlights', 'public.attachments'
  ] loop
    if not exists (
      select 1 from pg_publication_tables
      where publication = 'supabase_realtime' and schemaname || '.' || tablename = pub_table
    ) then
      execute format('alter publication supabase_realtime add table %s', pub_table);
    end if;
  end loop;
end $$;

-- =============================================================================
-- 语义检索 RPC：按向量相似度返回当前用户的条目（security invoker，RLS 生效）
-- =============================================================================
create or replace function public.match_items(
  query_embedding vector(1024),
  match_count int default 20,
  min_similarity float default 0.35
)
returns table (
  item_id uuid,
  title text,
  excerpt text,
  similarity float
)
language sql
security invoker
as $$
  select e.item_id, i.title, i.excerpt,
         1 - (e.embedding <=> query_embedding) as similarity
  from public.embeddings e
  join public.items i on i.id = e.item_id
  where e.user_id = auth.uid()
    and i.deleted_at is null
    and 1 - (e.embedding <=> query_embedding) > min_similarity
  order by e.embedding <=> query_embedding
  limit match_count;
$$;

grant execute on function public.match_items(vector(1024), int, float) to authenticated;

-- =============================================================================
-- Storage：附件私有桶（路径约定：attachments/<user_id>/<item_id>/<file>）
-- =============================================================================
insert into storage.buckets (id, name, public)
values ('attachments', 'attachments', false)
on conflict (id) do nothing;

create policy "attachments_storage_owner_all" on storage.objects
  for all to authenticated
  using (
    bucket_id = 'attachments'
    and (storage.foldername(name))[1] = auth.uid()::text
  )
  with check (
    bucket_id = 'attachments'
    and (storage.foldername(name))[1] = auth.uid()::text
  );
