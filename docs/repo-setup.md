# Git 仓库与 GitHub 上传说明

## 当前状态（2026-12-13）

- 本地仓库已初始化：目录 `weaveclip/`，分支 `main`，初始提交完成。
- 已跟踪文件：`README.md`、`docs/naming-and-brand.md`、`assets/logo/`、`.gitignore`。
- Git 版本：2.34.1；本机已安装 `gh` CLI（v2.4.0），但**尚未登录 GitHub**。

## 推送到 GitHub 的前置条件

1. GitHub 账号授权登录（二选一）：
   - **浏览器授权**：在本机终端执行 `gh auth login`，选择 GitHub.com → HTTPS → 浏览器登录；当前云主机无图形界面，需在你自己的电脑完成设备码授权流程，或改用 Personal Access Token。
   - **Token 方式**：`gh auth login` 时粘贴具有 `repo` 权限的 Personal Access Token。
2. 登录后确认状态：`gh auth status`。

## 创建远程仓库并推送（授权后执行）

```bash
cd weaveclip

# 方式 A：gh CLI 一键创建并推送（公开仓库示例）
gh repo create weaveclip --public --source=. --remote=origin --push

# 方式 B：先在 GitHub 网页新建空仓库 weaveclip，再关联远程
git remote add origin https://github.com/<你的用户名>/weaveclip.git
git push -u origin main
```

## 仓库建议配置

- 描述：`Multi-platform AI web clipper and personal knowledge base (Flutter + Supabase).`
- Topics：`flutter` `supabase` `clipper` `bookmark-manager` `knowledge-base` `ai` `pgvector`
- 默认分支：`main`
- 开源许可证：上架前确定（MIT / Apache-2.0），加入 `LICENSE` 文件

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
