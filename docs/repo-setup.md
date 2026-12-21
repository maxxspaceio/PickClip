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

## 注意事项

- 密钥、Supabase URL / anon key、模型 API Key 一律写入本地 `.env`，已在 `.gitignore` 排除；不要提交到仓库。
- Logo 当前为 AI 概念稿，正式上架前重绘为 SVG，并完成商标与商店重名核查（见 `naming-and-brand.md` 第四节）。
- 内部技术标识（Bundle ID、MethodChannel、App Group、OAuth scheme、本地数据库文件名）仍沿用旧名，更名理由见 `naming-and-brand.md` 的技术标识说明。
