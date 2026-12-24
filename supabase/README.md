# Supabase 后端初始化（草稿）

本目录存放 PickClip 拾集的 Supabase 数据库迁移脚本。`migrations/0001_init.sql` 是 MVP 阶段的表结构草稿，与《多端剪藏软件-产品与技术方案》3.3 数据模型对齐。

## 如何应用

1. 在 Supabase 控制台新建项目（或使用已有项目）。
2. 按编号顺序执行 `migrations/` 下的脚本：`0001_init.sql` →
   `0002_sync_and_embedding_indexes.sql`。脚本均为幂等设计，可重复运行；
   或本地安装 Supabase CLI 后 `supabase db push`。
3. 在 Storage 中新建私有桶 `attachments`（截图、图片、附件），并配置桶的 RLS 策略（按 `user_id` 隔离）。
4. 配置 Auth：邮箱/密码登录即可，后续可加 OAuth。

> 两端条目行字段契约见仓库根目录 `docs/row-contract.md`；新增字段先登记该契约，
> 再补对应迁移脚本。

## 表清单

| 表 | 作用 |
|----|------|
| `items` | 条目主表：正文、原网址、标题、摘要、分类、同步版本、软删除墓碑 |
| `tags` / `item_tags` | 标签与关联，`is_auto` 区分 AI 自动标签与手动标签 |
| `collections` / `item_collections` | 层级集合（AI 自动归类 + 手动目录） |
| `highlights` | 划线高亮（原文引用 + 上下文 + 位置） |
| `attachments` | 截图/图片/附件元数据，文件本体存 Storage |
| `item_revisions` | 历史版本快照，用于冲突恢复与回溯 |
| `sync_cursors` | 各设备同步游标，增量拉取 |
| `embeddings` | 正文/摘要向量，HNSW 余弦索引，`match_items` RPC 语义检索 |

## 关键设计

- **RLS**：每张表开启行级安全，`user_id = auth.uid()`；关联表通过父表归属校验。
- **同步**：`items.revision` 版本号 + `updated_at` + `deleted_at` 软删除墓碑；客户端按 `updated_at > 本地游标` 拉增量，冲突字段级合并 + LWW。
- **全文检索**：服务端用 `tsvector`（simple 分词）+ `pg_trgm` 模糊匹配；中文分词见下方待确认项。
- **语义检索**：`embeddings` 表存向量，HNSW 余弦索引；`match_items` 为 `security invoker`，RLS 自动生效。
- **Realtime**：`items`、`tags`、`collections` 等表已加入 `supabase_realtime` 发布，端侧订阅增量变更。

## 待确认 / 后续调整

1. **embedding 维度**：脚本默认 `vector(1024)`（bge-m3）。若改用 OpenAI `text-embedding-3-small`（1536 维）或其他模型，需同步修改列定义、HNSW 索引与 `match_items` 参数类型。
2. **中文全文检索**：`simple` 分词对中文按字切分，效果有限。MVP 可先靠 `pg_trgm` + 向量检索；规模上来后评估 `zhparser` 或独立搜索服务。
3. **冲突合并**：服务端目前只存版本与墓碑，字段级合并在端侧完成；是否需要 Edge Function 做服务端合并，待 MVP 联调后决定。
4. **Storage 桶策略**：本脚本只建表，Storage 桶与对象 RLS 需在控制台或单独迁移中配置。
5. **AI 写入路径**：摘要/分类/标签/embedding 由 Edge Function 或客户端直连写入，MVP 先定一条路径再补异步队列。

> 本文件为草稿，未在真实 Supabase 项目执行验证；上线前请在测试项目跑通并核对。
