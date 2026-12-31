# Git 仓库与 GitHub 说明

## 当前状态（2026-12-21）

- 远程仓库：`git@github.com:maxxspaceio/PickClip.git`
- 网页地址：https://github.com/maxxspaceio/PickClip
- 默认分支：`main`，本地 `main` 跟踪 `origin/main`。
- 认证方式：仓库级 SSH deploy key（勾选了 **Allow write access**）。Deploy key 只能推送该仓库代码，不能通过 GitHub API 修改仓库描述、Topics 等元数据。
- CI：`.github/workflows/ci.yml` 在 push 到 `main`、Pull Request 以及手动触发（`workflow_dispatch`）时运行：Flutter `analyze` + `test`（Linux runner）、浏览器扩展构建与单元测试，并产出两项可下载产物——Windows 桌面 Release 便携 zip（`windows-latest` runner 构建）与 MV3 扩展 zip，通过 `actions/upload-artifact` 上传，保留 14 天。
- 未纳入自动产物的平台：Linux / Android / macOS / iOS 不在本次交付范围；macOS / iOS 另需 macOS runner、Apple 证书与 provisioning profile 签名。workflow 不改动 iOS Bundle ID、App Group、数据库文件名与扩展 storage key。
- `.env`、`secrets.dart`、`supabase/.env` 等密钥文件均已在 `.gitignore` 排除；提交前扫描未发现硬编码密钥。

## 常用命令

```bash
git clone git@github.com:maxxspaceio/PickClip.git
cd PickClip

git pull --ff-only origin main
git push origin main
```

## 轮换或更换 deploy key

1. 本地生成 ed25519 密钥：
   ```bash
   ssh-keygen -t ed25519 -C "pickclip-deploy" -f ~/.ssh/id_ed25519
   ```
2. 在 GitHub 打开仓库 **Settings → Deploy keys → Add deploy key**，粘贴公钥，勾选 **Allow write access**。
3. 推送时指定对应私钥：
   ```bash
   GIT_SSH_COMMAND="ssh -i ~/.ssh/id_ed25519 -o IdentitiesOnly=yes" git push origin main
   ```

## 仓库网页端配置（deploy key 无 API 权限，需手动设置）

- 描述：`Multi-platform AI web clipper and personal knowledge base (Flutter + Supabase).`
- Topics：`flutter` `supabase` `clipper` `bookmark-manager` `knowledge-base` `ai` `pgvector`
- 默认分支：`main`
- 开源许可证：上架前确定（MIT / Apache-2.0），再加入 `LICENSE` 文件。

## 后续开发分支约定

| 分支 | 用途 |
|------|------|
| `main` | 稳定版本，可发布状态 |
| `feature/*` | 新功能，如 `feature/supabase-sync`、`feature/fulltext-search` |
| `fix/*` | 缺陷修复 |
| `release/*` | 版本发布准备 |

## 未接入的同步渠道与第三方导入（占位，不发起网络请求）

设置页「同步渠道 / 导入数据」中，以下条目为只读占位项，`onTap` 为空、不持有网络客户端；对应模型见 `app/lib/features/settings/sync_channels.dart`。

| 条目 | 状态 | 阻塞点（接入前需要补齐） |
|------|------|--------------------------|
| 本机本地存储 | 已启用 | SQLite 本地优先，离线可用 |
| Supabase 云端同步 | 已启用（代码路径） | 需配置 `SUPABASE_URL` / `SUPABASE_ANON_KEY`，并完成登录 |
| WebDAV / 坚果云 | 待接入 | WebDAV 客户端、服务器地址与凭据；当前版本不发起 WebDAV 请求 |
| S3 / Cloudflare R2 对象存储 | 待接入 | endpoint、bucket 与访问密钥；当前版本不发起 S3 / R2 请求 |
| 局域网直连（LAN） | 待接入 | 局域网设备发现与对等连接的原生能力；当前版本不提供 LAN 传输 |
| Obsidian / Markdown 笔记文件 | 部分接入 | 可手动选择 `.md` 文件或递归选择文件夹，保留正文并解析常见 front matter；附件复制仍待接入，移动端 content URI 目录读取需另行适配 |
| Notion 工作区 | 待接入 | Notion OAuth 与 API 集成；当前版本不发起 Notion 请求 |
| Readwise 高亮 | 待接入 | Readwise API token；当前版本不发起 Readwise 请求 |
| Pocket 收藏 | 待接入 | Pocket OAuth；当前版本不发起 Pocket 请求 |
| Chrome / 浏览器书签 HTML | 本地文件 | 通过文件选择器导入本地导出的书签 HTML、CSV、TXT、Markdown |

沙箱内无真机、无真实 Supabase 与 Stitch 运行时；自动化测试只覆盖本地 UI 与状态逻辑，不代表端到端网络同步已验证。

## 注意事项

- 密钥、Supabase URL / anon key、模型 API Key 一律写入本地 `.env`，已在 `.gitignore` 排除；不要提交到仓库。
- Logo 当前为 AI 概念稿，正式上架前重绘为 SVG，并完成商标与商店重名核查（见 `naming-and-brand.md` 第四节）。
- 内部技术标识（Bundle ID、MethodChannel、App Group、OAuth scheme、本地数据库文件名）仍沿用旧名，更名理由见 `naming-and-brand.md` 的技术标识说明。
