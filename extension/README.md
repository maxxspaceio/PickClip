# PickClip 拾集浏览器扩展（MV3）

一键剪藏网页到 PickClip 拾集：采集正文与原网址，可选云端 AI 摘要/分类/标签，
通过 Supabase REST 直接写入 `items` 表并对账标签，与 Flutter 客户端共用同一套数据结构。

## 功能

- **采集**：弹窗一键剪藏当前页；右键菜单「剪藏此页」。
- **正文提取**：纯打分挑选正文块（段落/引用/列表），自动取标题、站点、作者、发布时间、favicon。
- **AI 整理（可选）**：配置 OpenAI 兼容 `/chat/completions` 后自动生成摘要、分类、标签；未配置或失败时静默降级，不阻断剪藏。
- **同步**：邮箱登录 Supabase，条目 upsert，标签/集合按名称对账，离线不报错。
- **去重**：URL 规范化（剥离 utm_* 等跟踪参数）+ 正文 SHA-256 哈希。

## 构建

```bash
cd extension
npm install        # 安装 TypeScript 开发依赖；扩展本身无运行时依赖
npm run build      # tsc 编译 src/ -> dist/
npm test           # 编译测试并运行 node:test（20 个用例）
```

## 加载到 Chrome / Edge

1. `npm run build` 生成 `dist/`。
2. 打开 `chrome://extensions`（Edge 为 `edge://extensions`），开启「开发者模式」。
3. 点「加载已解压的扩展程序」，选择 `extension/` 目录（manifest.json 所在目录）。
4. 点开扩展弹窗，在「设置」里填 Supabase URL、anon key，以及可选的 AI Key。
5. 登录后打开任意网页，点「剪藏当前页」。

> 扩展直接调用 Supabase REST，不需要额外后端；RLS 按 `auth.uid()` 隔离。
> 首次使用需先在 Supabase SQL Editor 执行 `../supabase/migrations/0001_init.sql`。

## 目录

```
extension/
├── manifest.json        # MV3 清单
├── popup.html / popup.css
├── src/
│   ├── url.ts           # URL 规范化 + 正文哈希
│   ├── extract.ts       # 正文块打分与元数据提取（纯函数）
│   ├── ai.ts            # 云端 LLM 结构化解析
│   ├── reconcile.ts     # 标签/集合名称对账
│   ├── supabase.ts      # REST 客户端：登录、upsert、标签/集合同步
│   ├── content.ts       # 页面内采集
│   ├── background.ts    # 右键菜单 + 暂存
│   └── popup.ts         # 弹窗交互
└── tests/               # node:test 单测
```

## 已知边界（MVP）

- 正文提取为启发式打分，复杂页面（长文/多栏/JS 渲染）可能需要后续接入 Readability。
- 扩展暂不写 embedding 向量（语义检索由 Flutter 端或服务端补），剪藏后可在客户端触发向量化。
- 未做浏览器端本地缓存与离线队列；未登录时不写入。
- 真实 Supabase 端到端联调需在配好项目后手动验证。
