# PickClip · 拾集 — 命名与品牌方案

> 日期：2026-12-13；2026-12-21 由 Weaveclip · 织藏 更名为 PickClip · 拾集。

## 一、最终命名

| 项 | 内容 |
|----|------|
| 英文名 | **PickClip** |
| 中文名 | **拾集** |
| GitHub 仓库 | `maxxspaceio/PickClip` |
| Slogan | Pick it, clip it, find it.（先捡拾，再剪藏，随时找得到。）

### 词义拆解
- **Pick**：捡拾、选取；**Clip**：剪藏网页与内容。先把有用的内容收进来，再归档成库。
- **拾集**：「拾」是捡拾收集，「集」是归集整理；读音简洁，适合中文界面与应用商店展示。

### 技术标识说明

品牌展示名与内部技术标识已统一为 **PickClip / pickclip**。当前标识对照如下：

| 类别 | 新标识 |
|------|--------|
| Android namespace / applicationId | `com.pickclip.app` |
| iOS Bundle ID（Runner / RunnerTests） | `com.pickclip.app` / `com.pickclip.app.RunnerTests` |
| Share Extension Bundle ID | `com.pickclip.app.ShareExtension` |
| MethodChannel | `com.pickclip/share` |
| iOS App Group | `group.com.pickclip.app` |
| 共享载荷键 | `com.pickclip.sharePayload` |
| OAuth URL scheme | `pickclip://auth-callback` |
| OAuth 环境变量 | `PICKCLIP_OAUTH_REDIRECT` |
| 本地 SQLite 数据库文件名 | `pickclip.db` |
| 扩展 storage key / 菜单 ID / 消息类型 | `pickclip.pending`、`pickclip.config`、`pickclip.session`、`pickclip-clip`、`PICKCLIP_EXTRACT` |
| Linux Application ID / Windows 工程与二进制名 | `com.pickclip.app` / `pickclip` |

**迁移与兼容风险（预发布阶段，无存量安装）：**

- 旧本地数据库 `weaveclip.db` 与扩展旧 storage key（`weaveclip.*`）不自动迁移；升级到新版本后旧开发期本地数据与扩展缓存不会被读取，需要重新登录 / 重新剪藏。
- Supabase 控制台 Authentication → URL Configuration 中需重新登记回调地址 `pickclip://auth-callback`（旧 `weaveclip://` 条目可移除）；原生工程需按新 scheme 配置 deep link。
- 本次在 Linux 沙箱内完成源码与配置改名，未运行 iOS / Android 原生编译；Bundle ID、App Group、Share Extension 挂接需在 Xcode / Android Studio 环境复验通过。

## 二、备选名称（已落选，留档）

| 英文名 | 中文名 | 释义 | 落选原因 |
|--------|--------|------|----------|
| Clipnest | 巢藏 | clip + nest，内容归集如巢穴 | 最终选择更突出「捡拾 + 剪藏」的工具路径 |
| Catchmark | 捕藏 | catch 捕捉 + mark 标记 | 偏工具感，知识沉淀的联想较弱 |
| Shelfmark | 架藏 | shelf 书架 + mark 书签 | 偏静态归档，缺少关联网络含义 |
| Weaveclip | 织藏 | weave 编织 + clip 剪藏 | 旧品牌名，2026-12-21 更名后留档 |

## 三、Logo 概念

### 主方案（`assets/logo/logo-main.png`）
- 深靛蓝 → 青色渐变圆角方形底；白色线条构成交织纹理的书签/纸角造型。
- 意象：两股线条相互交织，外轮廓是一枚书签；网格纹理象征收藏内容被组织成可检索的知识网络。
- 风格：扁平矢量、几何对称、无文字，适配应用商店图标、扩展图标、桌面客户端与移动端启动图。

### 备选方案（`assets/logo/logo-alt.png`）
- 白底；青绿色 + 深蓝线条，书签轮廓内是编织网格，顶部为书签挂环。
- 适合浅色主题界面、文档插图与导出文档封面。

### 配色方向（待 UI 阶段细化）
| 角色 | 色值建议 | 用途 |
|------|----------|------|
| 主色深蓝 | `#1E3A8A` 区间 | 品牌主色、标题、主按钮 |
| 辅助青色 | `#06B6D4` 区间 | 强调、高亮、渐变另一端 |
| 背景浅底 | `#F8FAFC` | 浅色模式页面背景 |
| 文字主色 | `#0F172A` | 正文 |

> 注：当前 Logo 为 AI 生成的概念稿；正式上架前建议由矢量设计师重绘为 SVG，保证小尺寸清晰度与多端一致性，并核查商标与应用商店重名情况。

## 四、命名核查清单（上架前完成）

- [x] GitHub 仓库：`maxxspaceio/PickClip`
- [ ] 各应用商店（App Store / Google Play / Chrome Web Store）名称未被占用
- [ ] 商标检索：中英文名称在目标品类（软件 / 知识库工具）无在先注册
- [ ] 域名备选：`pickclip.app` / `pickclip.dev` / `pickclip.io`
- [x] 包名与 Bundle ID 已迁移：Android `com.pickclip.app`，iOS `com.pickclip.app`；原生编译需在 Xcode / Android Studio 复验（沙箱未构建）

## 五、品牌使用规范（草案）

- 图标最小留白：四周保留不小于图标边长 10% 的安全边距。
- 文字搭配：英文名 **PickClip** 为主，中文副标题用「拾集」。
- 导出 Markdown / 备份文件中的署名：`PickClip · 拾集`。
