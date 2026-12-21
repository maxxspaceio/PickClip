# 移动端分享扩展（Android Intent / iOS Share Extension）

从其他 App（浏览器、笔记、社交应用）分享链接到 PickClip 拾集：原生层把链接、标题和备注转发给 Dart 层，预填到剪藏页面，确认后走现有 `capture()` 流程（AI 摘要 / 分类 / 标签 → 本地缓存 → Supabase 同步）。

## 数据流

```
其他 App 分享
   │  Android: ACTION_SEND Intent（text/plain、text/uri-list）
   │  iOS: Share Extension 写入 App Group 共享 UserDefaults
   ▼
MethodChannel  com.weaveclip/share
   │  getInitialPayload  冷启动分享（App 由分享唤起）
   │  receiveShare      热启动分享（App 已在前台）
   ▼
Dart ShareBridge → ClipStore.pendingShare → CapturePage 预填表单
   ▼
ClipStore.capture()（与手动剪藏同一条链路）
```

载荷为纯 Map，键值均可空（`title`、`text` 可选）：

| 键 | 说明 |
|----|------|
| `url` | 提取到的首个 http(s) 链接；为空表示不可收藏，Dart 层忽略 |
| `title` | 来源应用提供的标题（Android `EXTRA_SUBJECT` / iOS `NSExtensionItem.title`） |
| `text` | 备注、摘录或分享正文；链接独占时为 null |

## Dart 层（已实现，单元测试覆盖）

| 文件 | 职责 |
|------|------|
| `app/lib/services/share/share_payload.dart` | 纯解析逻辑：URL 提取与尾部标点清理、标题/正文拆分、Map 序列化与合法性判断 |
| `app/lib/services/share/share_bridge.dart` | MethodChannel 封装；冷启动读初始载荷，监听热启动分享；无原生插件时（桌面 / Web / 测试环境）静默降级 |
| `app/lib/state/clip_store.dart` | `attachShareBridge()` 挂接通道；维护 `pendingShare`，`consumePendingShare()` 供页面取走并清空；`dispose()` 取消订阅并关闭通道 |
| `app/lib/main.dart` | 缓存加载完成后挂接分享通道 |
| `app/lib/features/capture/capture_page.dart` | 进入剪藏页时用待处理载荷预填网址、标题、正文 |

解析规则（`share_payload_test.dart`，7 个用例）：取首个 http(s) URL；清理尾部 `. , ; : ) ] } >` 及中文标点；标题与 URL 相同时不记为标题；无链接的纯文本判定为无效载荷。

## Android

### 已配置

- `app/android/app/src/main/AndroidManifest.xml`：MainActivity 增加两个 `ACTION_SEND` 过滤器（`text/plain`、`text/uri-list`）。
- `app/android/app/src/main/kotlin/com/weaveclip/weaveclip/MainActivity.kt`：
  - 读取 `EXTRA_TEXT` 与 `EXTRA_SUBJECT`，正则提取 URL；
  - `configureFlutterEngine` 注册通道，冷启动载荷通过 `getInitialPayload` 返回；
  - `onNewIntent` 处理热启动分享，调用 `receiveShare` 推给 Dart。

### 验证（需 Android SDK / 真机或模拟器）

```bash
cd app
flutter build apk
```

1. 浏览器或笔记 App 分享一条链接到 PickClip；
2. 应用打开后剪藏页已预填链接与标题；
3. 纯文本（无链接）分享不会生成待处理条目。

## iOS

> 本仓库在 Linux 沙箱内无法编译 iOS；以下步骤需在装有 Xcode 的机器上完成。源码与 entitlements 已备好，只需在 Xcode 中把目标挂进工程。

### 1. 新建 Share Extension 目标

Xcode 打开 `app/ios/Runner.xcworkspace` → Runner 项目 → **Add Target** → **Share Extension**，产品名 `ShareExtension`，Bundle Identifier `com.weaveclip.app.ShareExtension`。

### 2. 加入源码

把 `app/ios/ShareExtension/` 下的文件添加到新目标：

- `ShareViewController.swift`：从 `NSExtensionItem` 提取 URL（先 URL 附件，再文本附件，最后 `userActivity.webpageURL`），写入共享 App Group；
- `Info.plist`：扩展激活规则（网页 URL + 纯文本）；
- `ShareExtension.entitlements`：App Group 声明。

### 3. App Group 授权

两个目标（Runner 与 ShareExtension）都开启 App Group `group.com.weaveclip.app`：

- `app/ios/Runner/Runner.entitlements`
- `app/ios/ShareExtension/ShareExtension.entitlements`

在目标的 **Signing & Capabilities** 中链接对应 entitlements 文件，确认两个目标使用同一 App Group。

### 4. Runner 读取共享载荷

`app/ios/Runner/AppDelegate.swift`：

- `getInitialPayload`：从共享 UserDefaults 读取冷启动载荷；
- 监听 `UserDefaults.didChangeNotification`，扩展写入后清空共享载荷并通过 `receiveShare` 转发给 Flutter；
- 通道名与方法名和 Android / Dart 保持一致。

### 5. 嵌入扩展

在 Runner 目标的 **Embed App Extensions** 中加入 `ShareExtension`，确保打包后扩展随主 App 安装。

## 通道契约

| 项 | 值 |
|----|----|
| MethodChannel 名称 | `com.weaveclip/share` |
| 冷启动方法 | `getInitialPayload` → 返回 `Map {url, title, text}` 或 null |
| 热启动方法 | `receiveShare`，参数同上 Map |
| 无插件行为 | `MissingPluginException` 被捕获，桌面 / Web / 测试环境不报错 |

## 验证清单

- [ ] 冷启动：应用未运行时从浏览器分享链接，唤起后剪藏页预填；
- [ ] 热启动：应用前台时分享链接，剪藏页预填；
- [ ] 标题来自分享 subject，备注进入正文；
- [ ] 无链接的纯文本被忽略；
- [ ] 已登录状态下保存的条目与手动剪藏一样同步到 Supabase。

## 边界与后续

- 当前只转发链接与纯文本；图片 / 文件附件的提取与 Storage 上传尚未接入。
- iOS 目标在 `project.pbxproj` 中的注册需在 Xcode 完成；本仓库提供源码、entitlements 与配置说明，不手工改写工程文件。
- 扩展内不做正文抓取；页面正文由客户端剪藏流程或浏览器扩展采集。
