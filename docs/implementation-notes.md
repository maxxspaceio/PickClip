# 落地记录与未完成项（PickClip 优化清单）

本文件记录本轮按建议顺序落地的改造，以及受沙箱条件限制尚未实现的部分。
沙箱无真机、真实 Supabase 实例、浏览器扩展运行时；以下改动均通过
`flutter analyze` / `flutter test` 与扩展 `npm test` / `npm run build` 验证，
未做端到端联调。

## 已落地

### 1. 本地存储拆分 + 增量同步

- **SQLite 元数据 / 正文拆列**（数据库版本 6 → 7）：`items` 只存元数据列，
  正文单独存 `items_bodies(item_id, content)`；`loadItemSummaries()` 列表投影
  不取正文，`getItemById(id)` 按单行读取，`loadItemsChangedSince(ms)` 与
  `latestUpdatedAtMs()` 支持增量游标；`loadSyncBases` / `saveSyncBases` 批量读写
  合并基准。v6 → v7 迁移把旧 `data` JSON 拆写进新表并重建 FTS。
- **Repository 增量拉取**：`fetchAll()` 以本地 `updated_at` 游标只拉变更行；
  基准一次批量读取、事务批量写回；`fetchChangedSinceLocalCursor()` 供 Realtime
  事件定向补丁；`getById` 按 id 读取；`searchLocal` 命中后逐条取详情，不再全量
  解码正文。
- **Realtime 定向补丁**：事件防抖后先打本地缓存补丁；补丁拉取失败才回退全量
  `fetchAll` 对账。
- **去掉剪藏后的整库 `load()`**：条目先入本地缓存，后台再做整理。
- `saveItems()` 仅保留给旧 JSON 缓存迁移；日常写入走单条 `upsert()`。

### 2. 本地先入库 + 后台整理；扩展离线队列

- **Flutter**：`capture()` 先落本地条目并立即出现在列表；摘要/分类/标签与向量
  在 detached 后台队列完成；失败写入 `metadata.enrichmentError`，卡片显示
  「待整理 / 整理失败」，不会静默变成无摘要。嵌入文本取标题 + 摘要 + 正文前
  1200 字，控制 token 与延迟。
- **扩展**：新增 `queue.ts` 持久化离线队列（`chrome.storage.local`），按
  `canonical_url + content_hash` 去重；未登录或上传失败时入队，登录后
  `flushQueue` 回放；`payload.ts` 为后台与弹窗共用的条目构造器；右键菜单采集
  结果同时进入队列，不再只存单条 `pending`。
- **扩展密钥边界**：AI API Key 单独存于 `chrome.storage.session`，弹窗输入框
  不回填明文，仅显示“已保存”占位提示；提供手动清除按钮。旧版本写入
  `chrome.storage.local` 的 key 会在首次加载时迁移到会话存储，并从持久化配置中
  删除；不支持 `storage.session` 的运行时使用内存兜底，不回写普通本地存储。

### 3. 数据契约 + 版本化迁移

- `docs/row-contract.md` 登记两端共享的 `items` 行字段映射、标签/集合关联规则
  与新增字段流程；扩展 `ClipPayload` 字段与 Flutter 行对齐。
- `supabase/migrations/0001_init.sql` 改为幂等（表/索引 `if not exists`、策略与
  触发器先 `drop if exists` 再重建、Publication 成员先判断再添加）；新增
  `0002_sync_and_embedding_indexes.sql` 补充游标与向量检索索引。

### 4. 界面接线

- 列表头排序按钮循环「最新优先 / 最早优先 / 标题 A–Z」；筛选按钮弹出来源菜单，
  选中写入来源过滤。
- 顶栏状态徽章四态：已同步 / 同步中 / 待上传 / 同步失败。
- 标签页、集合页再次点击当前项可清除过滤；侧栏同步入口合并到设置页，去除重复
  入口；搜索页与列表输入框共用同一个 `ClipStore.query` 与结果合并逻辑。

### 5. 批量导入协作式取消

- `ImportQueue.shouldCancel` 谓词在每个等待记录启动前检查；取消时仍在排队的
  记录立即标记 `cancelled`，已在执行的单条 SQLite 写入允许跑完（不可中断）。
- `ClipStore.importFromFiles` 把 `shouldCancel` 接入队列泵，并在每个文件处理后
  再次检查；单个大文件导入中途点“取消”不再需要等整个文件写完。谓词在批次
  结束的 `finally` 中清除，不影响后续导入。

### 6. 正文提取：站点选择器 + 文本密度评分

- 新增纯离线、无 DOM 依赖的 `lib/services/link_preview/article_extractor.dart`：
  轻量标签栈解析 HTML，支持 `#id`、`.class`、标签、`[attr]`/`[attr="v"]`、
  后代组合子与逗号分组。
- `LinkMetadata._mainText` 的取区顺序改为：适配器 `bodySelector`（按逗号顺序，
  空匹配节点自动跳过）→ 文本密度评分（可见长度、段落数、链接密度、标点；
  命中外层容器时向下收敛到主导内容子节点）→ 原 `<article>/<main>/<body>`
  结构兜底。实体解码、脚本/导航等标签剔除、空白折叠与 20k 截断保持不变。
- 微信公众号（`#js_content`）、B 站（`#view_report, .article-content,
  .desc-info-text`）等已登记选择器此前未被 Flutter 侧使用，本轮真正接入；
  登录墙/客户端渲染页仍不伪造正文，提取不到时维持 metadata-only。
- 新增 `test/article_extractor_test.dart` 15 个用例（选择器优先级、逗号回退、
  属性/后代选择器、空选择器密度回退、密度 vs 短摘要卡片、端到端微信/B 站，
  以及微信/B 站作者与日期选择器接线、空作者选择器回退元数据）。
- 适配器的 `authorSelector` / `dateSelector` 此前同样未被消费；现由
  `ArticleExtractor.extractBySelector` 取节点并复用正文的去标签/实体解码，
  选择器命中非空文本时优先于 meta/JSON-LD，空节点则回退既有元数据链路。

### 6.1 Markdown / Obsidian 笔记文件导入

- `.md` / `.markdown` 文件现在按单条笔记导入：保留 Markdown 正文到
  `content`，并解析常见 YAML front matter 字段（`url/source/link`、
  `title`、`tags/labels`、`collection/folder/category`、`author`、
  `published/date`、`created/saved` 等）；原始字段名写入
  `metadata.sourceFields`，本地文件绝对路径写入 `metadata.sourcePath`。
- front matter 没有原链接时，依次回退到正文首个 Markdown 链接、
  `file://` 本地路径或内容哈希定位符，保证重复导入可去重；日期-only
  字段按 UTC 日历日解析，避免时区转换导致日期回退。
- 无 front matter 且主要由多行链接组成的 Markdown 导出仍按旧的链接清单
  行为逐行导入，避免把书签列表误当成一篇笔记。
- 当前支持用户手动选择一个或多个 `.md` 文件，也可选择文件夹递归扫描
  受支持的 Markdown、书签 HTML、JSON、CSV 与 TXT 文件；扫描会跳过
  `.git`、`.obsidian` 等隐藏目录。导入解析会把正文内的本地图片、PDF 等
  附件引用写入 `metadata.attachmentReferences`，包含原始引用、解析后的
  源文件路径、类型与 MIME。笔记入库后，存在且可读的本地附件会先复制到
  应用文档目录的 `pickclip_attachments/<itemId>/` 下并写入附件表；未上传
  成功时 `storage_path` 使用 `file://` URI 指向本地字节，成功上传后则改用
  远端 Storage 路径并清理临时副本。缺失或不可读附件不会阻断笔记导入，
  原始引用仍保留在元数据中。
- Markdown 导入后会在当前库内按 vault 相对路径、文件名和笔记标题解析
  wikilink；唯一命中写入 `resolvedItemId` / `resolvedSourcePath`，多命中
  标记为 `ambiguous` 并保留候选 ID，未命中标记为 `unresolved`。目标笔记
  晚于来源笔记导入时，后续导入会回填此前未解析的链接。阅读器正文会把
  已解析、歧义与未解析的 `[[wikilink]]` 渲染为不同状态的可点击链接，并在
  正文下方展示关联笔记；宽屏嵌入详情直接切换右侧条目，窄屏通过详情路由
  打开目标笔记。附件点击预览/打开、已复制附件的云端上传与移动端
  content URI 目录读取仍未接入。

## 未落地（后续阶段）

- **完整 Readability 与 PDF/代码站适配**：本轮落地的是选择器 + 密度评分的
  轻量引擎；更完整的 Readability 节点打分、PDF 正文抽取与代码托管站专用
  适配仍未做。扩展 `extract.ts` 仍是独立的分块打分实现。
- **深色主题与字体**：`theme.dart` 目前只有浅色 `ColorScheme`；设计稿中的
  Red Hat Display / Commissioner / Reddit Mono 字体文件不在 `assets/`，未注册进
  `pubspec`；等字体资源与深色令牌补齐后再接。
- **本地向量索引（sqlite-vec）**：离线语义检索尚未落地；断网时仍只有 FTS5。
- **标签稳定 id**：本地缓存当前仍把展示名称存进历史命名的 `tagIds` 字段；
  稳定 id 与展示名解析分离需要本地表与服务端关联表一起演进。
- **命令面板合并**：Ctrl+K 独立搜索页与列表内搜索框仍是两个输入面，尚未收成
  同一命令面板；阅读栏固定元信息布局、高亮按段落 position 回跳未重做。
- 服务端中文分词（zhparser 等）按建议不超前重做。

## 保留不变的内部标识

Bundle ID、URL scheme、App Group、本地数据库文件名（`pickclip.db`）、扩展
storage key 均按原样保留；本轮 schema 变更通过 v6 → v7 迁移兼容旧库。
