# Git 仓库与 GitHub 上传说明

## 当前状态（2026-12-17）

- 本地仓库已初始化：目录 `weaveclip/`，分支 `main`，共 27 个提交，工作区干净。
- 已跟踪 194 个文件；`.env`、`secrets.dart`、`supabase/.env` 等密钥文件均已在 `.gitignore` 排除，扫描无密钥混入。
- 尚未配置远程仓库；沙箱内 `gh` 未登录、无 `GITHUB_TOKEN`、无 SSH key，推送需要你完成一次授权。

## 推送到 GitHub 的前置条件

GitHub 账号授权登录（二选一）：

1. **Personal Access Token（推荐，不过期）**：在 GitHub → Settings → Developer settings → Personal access tokens → Tokens (classic) 生成一个勾选 `repo` 权限的 token，复制保存。
2. **浏览器设备码授权**：在本机终端执行 `gh auth login`，选择 GitHub.com → HTTPS → 浏览器登录；云主机无图形界面，需在你自己的电脑完成设备码流程。

## 方式 A：PAT 登录后一键建仓推送

```bash
cd weaveclip

# 1. 用 token 登录（把 <TOKEN> 换成你的 PAT）
echo "<TOKEN>" | gh auth login --with-token

# 2. 确认登录状态
gh auth status

# 3. 创建私有仓库并推送 main（默认私有，确定开源后再改公开）
gh repo create weaveclip --private --source=. --remote=origin --push
```

## 方式 B：先在网页建空仓库，再关联推送

```bash
cd weaveclip

# 在 GitHub 网页新建空仓库 weaveclip（不要勾选 README / .gitignore）
git remote add origin https://github.com/<你的用户名>/weaveclip.git
git push -u origin main
```

推送时用户名填 GitHub 账号，密码粘贴 PAT。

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
