# PickClip · 拾集

> 多端 AI 剪藏与个人知识库：把网页、文章、视频、帖子收进一处，自动摘要、分类、打标签，全文 + 语义检索，跨端云端同步，数据可导入导出。

## 名称释义

| 语言 | 名称 | 含义 |
|------|------|------|
| English | **PickClip** | `pick`（捡拾、选取）+ `clip`（剪藏）：先把有用内容收进来，再剪藏归档 |
| 中文 | **拾集** | 「拾」是捡拾收集，「集」是归集整理成库 |

- 仓库名（GitHub）：`maxxspaceio/PickClip`
- 一句话定位：Pick it, clip it, find it.（先捡拾，再剪藏，随时找得到。）

## 核心功能

- **多端采集**：Windows 桌面、iOS、Android（Flutter 一套代码）；浏览器扩展（MV3）已落地；移动端系统分享（Android Intent / iOS Share Extension）已接入通道，见 `docs/share-extension.md`
- **结构化留存**：正文 + 原网址 + 标题 + 站点 + 时间 + 标签 + 高亮 + 截图 + 摘要
- **AI 自动整理**：摘要、自动分类、自动打标签；云端 API 默认，本地小模型可插拔
- **强搜索**：本地 FTS5 全文检索（CJK bigram 分词，离线可用）+ pgvector 语义向量检索 + 标签/站点/时间过滤
- **云端同步**：Supabase（Auth + PostgreSQL + RLS + Realtime + Storage + Edge Functions）
- **开放数据**：导入书签 HTML / CSV / 链接列表；导出 JSON / Markdown / CSV / HTML 存档 / PDF（内置 CJK 字体，中文可渲染）

## 技术栈（已确认）

| 层 | 选型 |
|----|------|
| 客户端框架 | Flutter（Dart）：Windows / iOS / Android |
| 本地存储 | SQLite（sqflite）+ FTS5 全文索引（CJK bigram）；本地向量索引 sqlite-vec / LanceDB 待补 |
| 后端 BaaS | Supabase：Auth、PostgreSQL、pgvector、Realtime、Storage、Edge Functions |
| AI | 云端大模型 API（摘要/分类/标签/embedding）；Provider 接口抽象，预留本地量化小模型 |
| 浏览器扩展 | TypeScript MV3，复用同一数据模型与后端 API（已落地，见 extension/） |

## 目录结构

```
PickClip/
├── app/                  # Flutter 客户端（Windows / iOS / Android），见 app/README.md
├── extension/            # 浏览器扩展（MV3，TypeScript），见 extension/README.md
├── docs/                 # 产品与技术方案、命名品牌、仓库设置文档
├── assets/logo/          # Logo 资源
├── supabase/             # Supabase 迁移脚本（表结构、RLS、pgvector、Realtime）
├── scripts/              # 工程脚本（预留：初始化、导入导出、索引重建）
└── README.md
```

## 开发路线

- **阶段 1 MVP**：三端剪藏闭环 + Supabase 账号同步 + 基础全文搜索 + 书签/CSV 导入 + JSON/MD/CSV 导出
- **阶段 2**：自动分类、语义向量搜索、站点适配器（视频 / 社交长帖 / 开发者站点 / PDF）
- **阶段 3**：分享扩展真机打磨、冲突合并与版本历史、本地小模型 Provider
- **阶段 4**：更多导入来源与导出格式、本地优先同步、开放 API

## 文档

- [产品与技术方案](../多端剪藏软件-产品与技术方案.md)（项目根目录上级）
- [命名与品牌方案](./docs/naming-and-brand.md)
- [移动端分享扩展](./docs/share-extension.md)

## 许可证

待定（建议 MIT / Apache-2.0，开源前确认）。
