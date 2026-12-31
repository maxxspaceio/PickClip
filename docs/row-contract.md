# Items 行数据契约（Flutter 客户端 ↔ MV3 扩展 ↔ Supabase）

本文件是两端写入 `items` 行时必须遵守的共享契约。新增字段时先在这里登记，
再同步 Flutter `ClipItem.toRow()` / `ClipItem.fromRow()` 与扩展 `ClipPayload`，
避免一端改字段、另一端静默写坏。

## 1. 列映射

| Supabase 列 | Flutter `ClipItem` 字段 | 扩展 `ClipPayload` 字段 | 说明 |
|---|---|---|---|
| `id` | `id` | `id` | 条目 UUID，客户端生成；冲突按 id upsert |
| `user_id` | `userId` | （不下发） | 服务端按会话 `auth.uid()` 填充 |
| `canonical_url` | `canonicalUrl` | `canonical_url` | 规范化 URL，去跟踪参数；去重键之一 |
| `url` | `url` | `url` | 原始 URL |
| `content_hash` | `contentHash` | `content_hash` | 正文哈希；去重键之一，可为空 |
| `title` | `title` | `title` | 标题，必填 |
| `site_name` | `siteName` | `site_name` | 站点名 |
| `site_favicon` | `siteFavicon` | `site_favicon` | 站点图标 URL |
| `author` | `author` | `author` | 作者 |
| `published_at` | `publishedAt` | `published_at` | 原文发布时间，ISO 8601 |
| `clipped_at` | `clippedAt` | `clipped_at` | 剪藏时间，ISO 8601 |
| `content` | `content` | `content` | 正文；列表投影不取，详情按 id 读取 |
| `excerpt` | `excerpt` | `excerpt` | AI 摘要，可手动改写 |
| `category_path` | `categoryPath` | `category_path` | AI 分类路径 |
| `language` | `language` | `language` | 语言代码，可选 |
| `word_count` | `wordCount` | `word_count` | 字数 |
| `reading_minutes` | `readingMinutes` | `reading_minutes` | 预计阅读分钟 |
| `metadata` | `metadata` | `metadata` | 自由 JSON；来源、hostname、整理状态等。导入行可含 `sourceFormat`、`sourceFile`、`sourcePath`、`sourceIndex`、`sourceFields` 与 `imported`，其中 `sourceFields` 记录原始列/元素名到规范语义字段的映射，`sourcePath` 记录本地文件的绝对路径或 vault 相对路径；软删除行可含客户端重试标记 `deleteSyncPending`，标记为 `false` 表示墓碑已成功推送，缺失时按待重试兼容旧数据 |
| `revision` | `revision` | `revision` | 版本号，每次修改 +1 |
| `device_source` | `deviceSource` | `device_source` | 最后修改设备：`extension` / `ios-share` / `android` / `windows` … |
| `deleted_at` | `deletedAt` | （不下发） | 软删除墓碑；非空表示已删除，仍参与增量同步 |
| `created_at` / `updated_at` | `createdAt` / `updatedAt` | （不下发） | 服务端触发器维护；增量游标基于 `updated_at` |

## 2. 标签与集合（关联表，不内联在 items 行）

- `tags` / `item_tags`、`collections` / `item_collections` 是独立关联表。
- 条目行只携带名称列表：Flutter 经 `tagIds` / `collectionIds`（历史命名，
  当前存的是展示名称）；扩展经 `syncTags(itemId, names)` /
  `syncCollections(itemId, names)` 把名称解析为服务端稳定 `tag_id` /
  `collection_id` 后写入关联表。
- **待演进**：客户端本地缓存应改为存稳定 id，展示名称单独解析；在此之前，
  两端都只传名称，不要在条目行里直接塞 `tag_id` 数组。

## 3. 写入规则

1. **字段命名**：数据库列用 `snake_case`；Dart 模型用 `camelCase`；扩展
   `ClipPayload` 直接使用 `snake_case`，与 REST 行一致。
2. **可选字段**：缺失时用 `null` / `undefined`，不要写空字符串冒充空值，
   除非该列本身约定如此。
3. **正文分离**：列表接口与列表投影不请求 `content`；正文在详情按 id 读取。
4. **去重**：离线队列与服务端 upsert 的去重键为
   `canonical_url + content_hash`。
5. **时间**：统一 UTC ISO 8601；增量拉取游标比较 `updated_at`。
6. **新增字段**：先在本表登记 → Flutter 模型读写 → 扩展 `ClipPayload` →
   Supabase 迁移脚本（`supabase/migrations/`，幂等、版本递增）。

## 4. 迁移脚本链

`supabase/migrations/` 按编号顺序执行，每个脚本必须可重复运行
（`create table/index if not exists`、`drop policy/trigger if exists` 后重建、
Publication 成员先判断再添加）：

- `0001_init.sql` — 基础表、RLS、Realtime、`match_items` RPC、Storage 桶。
- `0002_sync_and_embedding_indexes.sql` — 游标与向量检索补充索引。

后续结构变更追加 `0003_*.sql`、`0004_*.sql`，不要改写已发布的旧脚本。
