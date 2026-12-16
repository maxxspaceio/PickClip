# Weaveclip App（Flutter 客户端）

多端 AI 剪藏与个人知识库的 Flutter 工程，覆盖 **Windows 桌面、iOS、Android**（同一套 Dart 代码）。

## 目录结构

```
lib/
├── main.dart                      # 启动入口：初始化 Supabase + ClipStore
├── app/
│   ├── app.dart                   # MaterialApp.router
│   ├── router.dart                # go_router 路由表
│   └── theme.dart                 # 品牌配色与主题
├── core/
│   ├── env.dart                   # 构建期环境变量（Supabase / AI Key）
│   ├── result.dart                # Result<T> 错误包装
│   └── utils/url_normalizer.dart  # URL 规范化 + 正文哈希去重
├── data/
│   ├── models/                    # 与 Supabase 表对应的领域模型
│   ├── remote/
│   │   ├── supabase_client.dart    # Supabase 单例封装（未配置时本地模式）
│   │   ├── auth_service.dart      # 邮箱密码登录 / 注册 / 退出封装
│   │   ├── supabase_items_api.dart# 条目远程读写 + 标签 / 集合关联同步
│   │   └── association_parser.dart # PostgREST 嵌套关联行扁平化（纯函数，可测试）
│   ├── local/local_store.dart     # LocalStore 接口 + JSON 兜底 + 懒加载工厂
│   ├── local/sqlite_local_store.dart # SQLite 本地缓存（sqflite，桌面 ffi，首启迁移 JSON）
│   └── repositories/item_repository.dart  # 条目读写 + 本地关键词搜索
├── services/
│   ├── ai/                        # AI Provider 接口 + 云端 / 本地实现 + AiService
│   ├── import_export/             # Exporter（JSON/Markdown/CSV/HTML）+ Importer（书签 HTML/链接列表）
│   └── share/                     # 移动端分享通道：载荷解析 + MethodChannel 桥接（Android / iOS）
├── state/clip_store.dart          # ChangeNotifier 应用状态，串联仓库与服务
└── features/
    ├── home/                      # 条目列表 + 搜索
    ├── detail/                    # 条目详情
    ├── capture/                   # 手动剪藏链接
    ├── tags/                      # 标签视图
    ├── collections/               # 分类集合视图
    └── settings/                  # 后端状态、AI 后端切换、导出
```

## 运行

前置：Flutter SDK 3.50+，Dart 3.14+。

```bash
cd app
flutter pub get
flutter run            # 连接的设备上运行（Windows / iOS / Android）
```

平台构建：

```bash
flutter build windows
flutter build apk
flutter build ios
```

## 环境变量（构建期，`--dart-define` 传入）

| 变量 | 说明 |
|------|------|
| `SUPABASE_URL` | Supabase 项目地址；留空则进入本地模式，远程读写跳过 |
| `SUPABASE_ANON_KEY` | Supabase anon / publishable key |
| `CLOUD_AI_API_KEY` | 云端大模型 API Key（可选，未配置时 AI 返回空结果） |
| `CLOUD_AI_BASE_URL` | OpenAI 兼容接口地址，默认 `https://api.deepseek.com` |
| `CLOUD_AI_MODEL` | 模型名，默认 `deepseek-chat`（豆包 Ark / OpenAI 等填各自模型） |

示例：

```bash
flutter run --dart-define=SUPABASE_URL=https://xxx.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=your-key \
  --dart-define=CLOUD_AI_API_KEY=sk-xxx \
  --dart-define=CLOUD_AI_BASE_URL=https://api.deepseek.com \
  --dart-define=CLOUD_AI_MODEL=deepseek-chat \
  --dart-define=CLOUD_EMBEDDING_API_KEY=sk-xxx \
  --dart-define=CLOUD_EMBEDDING_BASE_URL=https://your-embedding-endpoint \
  --dart-define=CLOUD_EMBEDDING_MODEL=bge-m3
```

> 语义搜索需要一个支持 `/embeddings` 的端点（豆包 Ark、OpenAI 等）。
> 不配置时剪藏与关键词搜索照常工作，只是不做向量检索。
> 默认 `bge-m3` 1024 维，与 SQL 的 `vector(1024)` 一致；换 1536/2048 维模型需同步改 `embeddings` 列与 `match_items` 签名。

## 已实现 vs. 待接入

**已实现（MVP 骨架，静态分析与单元测试通过）**
- 条目模型、本地缓存仓库、关键词全文搜索、URL 规范化去重
- 列表 / 详情 / 手动剪藏 / 标签 / 集合 / 设置页面与路由
- AI Provider 抽象（云端、本地两套实现契约），设置可切换后端
- 云端 Provider 真实调用 OpenAI 兼容 `/chat/completions`，结构化 JSON 解析（摘要 / 分类 / 标签），失败静默降级，含单元测试
- 导出 JSON / Markdown / CSV / HTML 存档 / PDF（内置 Noto Sans SC 子集字体，中文可渲染，设置页一键导出）；导入书签 HTML、CSV（url/title/site 列）与链接列表，设置页文件选择器一键导入，重复网址自动跳过
- Supabase Auth：邮箱密码登录 / 注册 / 退出，会话状态变化自动刷新缓存；Google / GitHub 第三方 OAuth 登录（浏览器授权，回调 deep link 由 SDK 自动交换会话，重定向默认 `weaveclip://auth-callback`，可经 `WEAVECLIP_OAUTH_REDIRECT` 覆盖）
- Supabase 条目读写：远程拉取（含标签 / 集合关联扁平化）、插入 / 更新 / 软删除墓碑；标签行与 `item_tags`、集合行与 `item_collections` 链接同步；离线时本地缓存优先，远程失败记入 `lastSyncError`
- Realtime 订阅 `items` 表变更，多端增量刷新
- 登录后自动回推本地未归属条目：local-user 条目改挂当前账号并 upsert，失败逐条跳过、幂等，含单元测试
- 语义检索：云端 `/embeddings` 生成向量并写入 `embeddings` 表；搜索时调用 `match_items` RPC，关键词结果与语义命中合并去重，未配置或失败时静默回退关键词，含单元测试
- 拉取冲突合并：`fetchAll` 对本地与远端同一条目做合并。无基准时走字段级 LWW（较新字段胜出、标签/集合取并集、远端墓碑在本地更新后保留本地）；有 `sync_base` 基准时走真三方合并（仅一侧改动取该侧、两侧同改同值取该值、两侧同改不同值记冲突并按时间戳兜底），本地胜出回推远端，推送成功后才推进基准，失败保留旧基准重试，含单元测试
- 本地缓存：SQLite（sqflite，桌面走 ffi）持久化条目，首启自动迁移旧 JSON 缓存；SQLite 打不开时回退 JSON 文件，含单元测试
- 本地全文检索：SQLite FTS5 虚拟表（CJK bigram 分词，标题/摘要/正文/标签/分类），防抖搜索按 rank 排序，FTS 不可用时回退内存扫描，含单元测试
- 移动端分享：Android `ACTION_SEND` Intent 与 iOS Share Extension 经 `com.weaveclip/share` 通道转发链接 / 标题 / 正文，Dart 层解析并预填剪藏页；载荷解析有 7 个单元测试，iOS 目标挂接步骤见 `../docs/share-extension.md`
- 高亮：详情页可手动添加高亮（引文 + 可选上下文 + 颜色），也可在正文长按选中文字后点「高亮选中」直接生成（自动截取引文与上下文），本地 SQLite 持久化，远程 `highlights` 表 upsert / 软删除，`syncHighlights` 拉取合并、墓碑传播、本地回推，含 19 个单元测试
- 附件：详情页可选择文件（截图 / 图片 / 任意文件），登录后上传到 Supabase Storage `attachments` 私有桶并写 `attachments` 元数据行；未登录或上传失败时保留 `local://` 本地占位行，`syncAttachments` 拉取合并、墓碑传播、已上传行回推，含 24 个单元测试（路径 / 分类 / 大小格式化、本地 CRUD、同步合并 / 墓碑 / 回推 / 失败）；真实 Storage 上传与端到端待联调
- PDF 导出：`pdf` 包纯 Dart 生成 A4 文档，内置 Noto Sans SC 子集字体（GB2312 + ASCII）渲染中文，标题 / 元信息 / 摘要 / 正文分段 / 标签排版，设置页一键导出，含 4 个单元测试（PDF 头 / 尾 / 页对象、空列表、无字体拉丁回退、多条目）
- Supabase 表 / RLS / pgvector / Realtime 对应 SQL（见 `../supabase/migrations/0001_init.sql`）

**下一步待补**
- 本地向量索引（sqlite-vec / LanceDB）；~~SQLite FTS5 全文检索替代内存过滤~~ → 已落地（CJK bigram 分词 + rank 排序，FTS 失败回退内存扫描）
- ~~浏览器扩展（TypeScript MV3）复用同一数据模型与 API~~ → 已在 `../extension/` 落地（采集、AI 摘要、Supabase 登录与条目同步，20 个单测通过），待真实联调
- ~~文件选择器接入（file_picker）开放书签 / CSV 导入到界面~~ → 已落地：设置页「选择书签 / CSV 文件」，支持书签 HTML、CSV（url/title/site 列）、一行一链接文本，重复网址自动跳过，含单元测试
- ~~分享扩展（iOS Share Extension、Android Intent）~~ → Dart 桥接与 Android Intent 已落地；iOS 扩展源码、entitlements 与 Xcode 挂接步骤见 `../docs/share-extension.md`，待真机编译联调
- ~~冲突字段级合并~~ → 已落地字段级 LWW 合并（拉取时较新字段胜出、标签/集合并集、墓碑处理）；完整三方合并（存基准快照）已落地：`sync_base` 表记录上次同步基准，拉取时按「仅一侧改动取该侧、两侧同改同值取该值、两侧同改不同值记冲突并按时间戳兜底」合并，推送成功后才推进基准，失败保留旧基准重试，含单元测试；版本历史界面已落地
- ~~本地既有数据登录后回推远程~~ → 已落地：登录后自动把 local-user 条目改挂到当前账号并 upsert，失败逐条跳过，幂等，含单元测试
- ~~附件 / 图片的 Storage 上传~~ → 已落地：详情页选文件上传 Storage 私有桶 + 元数据同步，含单元测试，真实上传待联调
- ~~OAuth 登录~~ → 已落地：设置页提供 Google / GitHub 第三方登录，`AuthService.signInWithOAuth` 走 Supabase 浏览器授权，回调 deep link 由 SDK 自动交换会话；重定向地址默认 `weaveclip://auth-callback`，可用 `WEAVECLIP_OAUTH_REDIRECT` 覆盖，含 6 个单元测试（重定向构造、未配置报错、ClipStore 接线）。真实授权需在 Supabase 控制台注册回调并配置原生 deep link，待联调
- ~~正文直接选区划线~~ → 已落地：正文 `SelectionArea` 长按选中后「高亮选中」，自动截取引文与上下文，复用现有高亮链路
- 端侧本地小模型推理运行时（llama.cpp / ONNX / TFLite 选型待定）；本地向量索引 sqlite-vec / LanceDB 仍待补

## Supabase 联调注意

- 先在 Supabase SQL Editor 执行 `../supabase/migrations/0001_init.sql`，再用 `--dart-define` 传入项目地址与 anon key。
- RLS 策略按 `auth.uid() = user_id` 隔离；未登录时应用以 `local-user` 身份写本地缓存，不触达远程。
- 标签名直接存入 `tags.name`；`item_tags.source` 当前标记为 `auto`，手动标签来源待后续区分。
- 本工程未在沙箱内连接真实 Supabase 实例；远程路径需在配好项目后跑一次登录、剪藏、删除的端到端验证。
- OAuth（Google / GitHub）联调：在 Supabase 控制台 Authentication → URL Configuration 的 Redirect URLs 注册 `weaveclip://auth-callback`（或用 `WEAVECLIP_OAUTH_REDIRECT` 覆盖的地址），并在原生工程配置 deep link——Android 在 `AndroidManifest.xml` 加 `intent-filter`（scheme `weaveclip`），iOS 在 `Info.plist` 注册 URL Scheme；同时在 Supabase 控制台开启对应第三方 Provider 并填好 OAuth 凭据。
