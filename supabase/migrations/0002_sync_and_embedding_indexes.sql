-- =============================================================================
-- PickClip · 拾集 — Migration 0002
-- 增量索引：同步游标与向量检索按用户隔离。
-- 幂等：可重复执行；不修改既有列定义，仅补充索引。
-- 依赖：0001_init.sql 已执行。
-- =============================================================================

-- 增量拉取按 user_id + device_id 定位游标行。
create index if not exists sync_cursors_user_device_idx
  on public.sync_cursors (user_id, device_id);

-- 语义检索按当前用户过滤向量行，再按条目关联。
create index if not exists embeddings_user_item_idx
  on public.embeddings (user_id, item_id);

-- 软删除条目在增量拉取中被排除；补充 user_id + deleted_at 复合索引。
create index if not exists items_user_deleted_idx
  on public.items (user_id, deleted_at);
