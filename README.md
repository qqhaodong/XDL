# X 媒体浏览器与下载器 — iOS 端（`ios` 分支）

![iOS](https://img.shields.io/badge/iOS-16.0%2B-blue) ![Xcode](https://img.shields.io/badge/Xcode-Swift5%20%2B%20SwiftUI-orange) ![Player](https://img.shields.io/badge/播放器-MobileVLCKit-purple)

本分支为 **iOS 端独立工程分支**，分支根目录就是完整的 Xcode 工程（`XMediaDownloader.xcodeproj`）。当前版本为 **1.1.2（202612300948）**，克隆并拉取 LFS 后可直接用 Xcode 打开构建。

## 分支导航
- 研发资料与各平台总览：[`main` 主分支](https://github.com/qqhaodong/XDL/tree/main)
- iOS 独立工程：[`ios` 分支](https://github.com/qqhaodong/XDL/tree/ios)（当前）
- HarmonyOS 独立工程：[`harmony` 分支](https://github.com/qqhaodong/XDL/tree/harmony)
- Android 独立工程及 64 位测试版说明见 [`android` 分支](https://github.com/qqhaodong/XDL/tree/android)

## 演示与真机截图

<video src="https://raw.githubusercontent.com/qqhaodong/XDL/ios/docs/videos/xdl-ios-demo.mp4" controls width="800"></video>

| 4K 横屏原生播放 + 常驻下载按钮 | 播放器内下载提示不打断播放 | 下载后继续播放 |
| --- | --- | --- |
| ![横屏](docs/screenshots/ios-player-landscape-download.png) | ![下载提示](docs/screenshots/ios-player-download-toast.png) | ![继续播放](docs/screenshots/ios-player-continue-playing.png) |

完整项目讲解视频（14 分 36 秒 1080p）见主分支 README 或 [直接下载](https://github.com/qqhaodong/XDL/blob/main/03-方案汇报与演示/X媒体浏览器与下载器-讲解视频.mp4)。

## 核心架构与功能
- **运行架构**：常驻 `WKWebView` 业务容器（推文 `home`、搜索 `explore` 常驻双槽 + 临时详情/通知容器），共享 7 个 Web 注入 JS（位于 `XMediaDownloader/Web/Resources/Scripts`，源脚本在 `shared/scripts/`）。
- **解析引擎内置**：`ParseEngine` 原生直连公开解析站 `twittervideodownloader.com` 三步解析 MP4 直链，无需后台服务器与 API Key；Cookie 只在 WebView 与 X 官方域流转，绝不外发解析站。
- **原生播放器**：
  - `MobileVLCKit` 解码播放（非网页 `<video>`），`PlayerPresenter` 对前台 keyWindow 顶层 VC 执行 `.fullScreen` 模态展示。
  - 默认竖屏，可手动切换横竖屏。播放中闲置 3.5 秒后控制栏自动隐藏，也可轻点画面隐藏。
  - 隐藏后轻点画面任意位置即可恢复控制栏，连续点击也只会唤出控件。控件已显示时，双击画面左侧快退 10 秒，双击右侧快进 10 秒。
  - 点击蓝色 **`↓ 下载`** 按钮可下载当前视频。首次下载或确认再次下载后，播放器会立即开始下载并显示提示，不打断播放。支持左边缘滑动返回。
- **搜索** 右上角的「重置」会退出快照回放并回到 X 探索页顶部。左上角的返回仍按网页历史后退。
- **下载与队列**
  - 媒体加入队列后会查询总大小，暂停任务保持暂停。查询遵守「仅 Wi-Fi 下载」，服务器未提供可靠长度时显示「未知」。
  - 「同时下载任务数」可选 1～5，默认 2。新增「单任务下载线程数」，默认「智能分配」，可手动选择 1、2、4 或 8 线程。
  - 智能模式按文件大小分配并发请求。小于 2 MiB 用 1 路，2 至不足 10 MiB 用 2 路，10 至不足 50 MiB 用 4 路，50 MiB 起用 8 路。所有任务合计最多 32 路，不支持分片时回退到单路下载。
  - 在「正在下载」页点「开始下载」，一次恢复已暂停和下载失败的任务。点「全部暂停」可暂停下载中、准备中和排队中的任务并保留进度。速度显示在总大小后面。
  - 推文、播放器和图片查看器会在再次下载已完成的媒体前提示确认。不同清晰度分开判断。多选时统一提示已下载的数量，取消后保留勾选，确认后保留原文件并新增下载任务。
  - D6 默认 `autoDownload = false`（入队暂停），再点同一推文按钮立即恢复同推文暂停任务。
  - Range 断点续传（服务端返回 200 忽略 Range 自动重下并记录日志）、直链 403 刷新重试、暂停/恢复/导出到系统相册。
  - 点击下载弹出解析锁与 HUD/Toast 反馈，解析锁防按钮虚拟列表复用卡灰（自动清理全部锁标记）。
- **v1.1.0 修复**：暂停后立即恢复不会被旧下载循环覆盖；相册导出完成后若 SQLite 更新失败，会保留沙箱文件供重试；生产 Release 关闭 WKWebView Inspector。
- **本地快照**：支持 `api.x.com/graphql/<id>/<op>` 与 `/i/api/graphql/...` 录制，冷启动首屏拦截 GraphQL 从本地快照回放（0 网络首页刷新），手动刷新走真实网络。

## 目录结构（分支根目录即工程）

```text
├── XMediaDownloader.xcodeproj/   # Xcode 工程文件
├── XMediaDownloader/
│   ├── App/                      # AppDelegate、场景与生命周期
│   ├── Web/                      # WebContainerManager、JS 桥网关 BridgeGateway、资源加载
│   ├── Player/                   # PlayerPresenter、PlayerViewController、PlayerSession、MobileVLCKit 封装
│   ├── Parse/                    # 内置三步解析引擎、HTML 解析与媒体组装
│   ├── Download/                 # 下载调度、Range 计划、分块流写入与相册导出
│   ├── Snapshot/                 # 快照索引 SQLite、游标链、分片读取与配额 LRU
│   ├── Persistence/              # SQLite 封装、设置存储、会话状态存储
│   ├── Features/                 # 首页/搜索/下载/设置界面与路由协调 RouterCoordinator
│   └── Resources/                # WebScripts 注入脚本、DDL 与资源
├── XMediaDownloaderTests/        # XCTest 单元与运行时集成测试（29 项）
├── Vendor/                       # MobileVLCKit.xcframework（框架二进制走 Git LFS，已剔除 dSYMs）
├── shared/                       # 双端共享 Web 脚本源码、SQLite DDL 与规范文档
└── docs/                         # 演示封面与干净真机验证截图
```

## 快速开始与侧载

### 1. 克隆并拉取 LFS 依赖（必需）
`MobileVLCKit` 框架二进制（模拟器切片约 120MB）超过 GitHub 单文件 100MB 限制，已存入 Git LFS；仓库**不包含**庞大的 `dSYMs` 调试符号目录（不影响编译和运行）。

```bash
git lfs install
git clone -b ios https://github.com/qqhaodong/XDL.git
cd XDL
git lfs pull
open XMediaDownloader.xcodeproj
```

### 2. 本地编译与测试
- 环境：macOS + Xcode，部署目标 **iOS 16.0+**。
- 模拟器测试：
  ```bash
  xcodebuild test -project XMediaDownloader.xcodeproj -scheme XMediaDownloader \
    -destination 'platform=iOS Simulator,name=iPhone Air'
  ```

### 3. 侧载安装到自己的 iPhone
iOS 安装包需要自行签名。

- 下载 [`XMediaDownloader-iOS16-unsigned-latest.ipa`](https://github.com/qqhaodong/XDL/releases/download/v1.1.2/XMediaDownloader-iOS16-unsigned-latest.ipa)（未签名 iOS 1.1.2 客户端，已彻底去除签名与描述文件），用你的签名工具（AltStore、Sideloadly、全能签、轻松签）配合你自己的 Apple 开发者证书签名安装。
- 也可以在 Xcode 中打开本分支的工程，选择自己的开发团队并签名安装。

## 安全与第三方许可
- 解析与下载均只在 App 内完成，无自建服务器；X Cookie 绝不发往解析站，下载直链不带 Cookie 和跨站 Referer。
- `Vendor/MobileVLCKit.xcframework` 遵循 **LGPL v2.1**（仓库内已包含其许可证文本）。请在遵守相应许可的前提下使用。
