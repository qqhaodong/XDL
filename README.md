<p align="center">
  <img src="docs/branding/xdl-icon.png" alt="XDL 应用图标" width="128" height="128" />
</p>

# X 媒体浏览器与下载器（XDL）

![Platform](https://img.shields.io/badge/iOS-16.0%2B-blue)
![HarmonyOS](https://img.shields.io/badge/HarmonyOS%20NEXT-API%2012%2B-red)
![Android](https://img.shields.io/badge/Android-10%2B%20%C2%B7%2064--bit-3DDC84)
![Architecture](https://img.shields.io/badge/解析引擎-内置%20App%20进程内-brightgreen)
![Backend](https://img.shields.io/badge/自建后台-无%20%7C%20无%20API%20Key-lightgrey)

XDL 支持在 iOS、HarmonyOS 和 Android 上浏览 X（原 Twitter）、播放视频和下载媒体。[v1.1.2 发布页](https://github.com/qqhaodong/XDL/releases/tag/v1.1.2) 提供三端安装包和校验清单。

X 官方网页负责内容和登录，原生组件负责播放、下载、导出和快照。无需部署服务或填写 API Key。解析视频时，应用会向 twittervideodownloader.com 发送公开推文链接，X 登录 Cookie 不参与解析。

## 当前版本与研发资料

| 平台 | 版本 | 源码 | 安装包 |
| --- | --- | --- | --- |
| iOS 16+ | 1.1.2（202612300948） | [a5c3ccc](https://github.com/qqhaodong/XDL/tree/a5c3ccc25fd950bc503f88c38c5cc9593401976e) | [未签名 IPA](https://github.com/qqhaodong/XDL/releases/download/v1.1.2/XMediaDownloader-iOS16-unsigned-latest.ipa) |
| HarmonyOS NEXT API 12+ | 1.1.2（202612300948） | [89fa0a3](https://github.com/qqhaodong/XDL/tree/89fa0a3c23e4a131954de2bf503ebf684e46feb6) | [未签名 HAP](https://github.com/qqhaodong/XDL/releases/download/v1.1.2/XMediaDownloader-HarmonyOS-unsigned-latest.hap) |
| Android 10+ · ARM64 | 1.1.2（202612300948） | [6ee8103](https://github.com/qqhaodong/XDL/tree/6ee81039a177751b2936cb7c453727eef5f1f6a6) | [已签名兼容测试版 APK](https://github.com/qqhaodong/XDL/releases/download/v1.1.2/XDL-1.1.2-arm64-compat.apk) |

- 媒体加入队列后会查询总大小，暂停任务保持暂停。查询遵守「仅 Wi-Fi 下载」，服务器未提供可靠长度时显示「未知」。
- 「同时下载任务数」可选 1～5，默认 2。新增「单任务下载线程数」，默认「智能分配」，可手动选择 1、2、4 或 8 线程。
- 智能模式按文件大小分配并发请求。小于 2 MiB 用 1 路，2 至不足 10 MiB 用 2 路，10 至不足 50 MiB 用 4 路，50 MiB 起用 8 路。所有任务合计最多 32 路，不支持分片时回退到单路下载。

[本版更新与校验值](https://github.com/qqhaodong/XDL/releases/tag/v1.1.2) · [安装说明](05-安装包与发布产物/README.md)

- **解决方案**　[在线阅读全文](02-技术方案与研发文档/方案过程稿与配图/organized_draft.md) · [Word 版](02-技术方案与研发文档/X媒体浏览器与下载器-软件工程解决方案.docx) · [单文件 HTML 版](02-技术方案与研发文档/formatted-X媒体浏览器与下载器-软件工程解决方案.html)
- **1.1.1 需求和原型**　[需求及验收步骤](01-需求与原型/PRD-X媒体浏览器与下载器-v1.1.1.md) · [三端交互原型](01-需求与原型/X媒体下载浏览器_交互原型_v1.1.1.html)。下载 HTML 后用浏览器打开，可切换客户端，离线体验 10 个场景。
- **1.1.1 研发资料与当前交付**　[研发技术文档及迭代记录](02-技术方案与研发文档/研发技术文档-X媒体浏览器与下载器-v1.1.1.md) · [安装指南和 SHA-256](05-安装包与发布产物/README.md)
- **旧版资料**　[双端方案](02-技术方案与研发文档/方案过程稿与配图/organized_draft.v1.0.md) · [原有 70 个原型节点](01-需求与原型/X媒体下载浏览器_交互原型_v1.0.html)。旧版和下方历史演示仅供追溯。

> **验证范围**　iOS 模拟器通过 31 项测试，Android 通过 11 项单元测试。鸿蒙发布包和测试包均编译成功，下载逻辑通过模拟系统接口的本地测试。本版尚未在三端真机上验证。 鸿蒙邮箱登录可能停在「确认你的帐户」，出现限制时请等待解除。

---

## 🎬 历史版本讲解与演示视频

### 1. 完整项目讲解视频（14 分 36 秒 · 1080p 有声讲解 · 方案与原型全解析）

<video src="https://raw.githubusercontent.com/qqhaodong/XDL/main/03-%E6%96%B9%E6%A1%88%E6%B1%87%E6%8A%A5%E4%B8%8E%E6%BC%94%E7%A4%BA/X%E5%AA%92%E4%BD%93%E6%B5%8F%E8%A7%88%E5%99%A8%E4%B8%8E%E4%B8%8B%E8%BD%BD%E5%99%A8-%E8%AE%B2%E8%A7%A3%E8%A7%86%E9%A2%91.mp4" controls width="800"></video>

[![完整项目讲解视频封面](https://raw.githubusercontent.com/qqhaodong/XDL/main/docs/videos/overview-cover.jpg)](https://github.com/qqhaodong/XDL/blob/main/03-方案汇报与演示/X媒体浏览器与下载器-讲解视频.mp4)

> 若播放器未自动显示，点击上方封面图或 [直接打开/下载完整讲解视频](https://github.com/qqhaodong/XDL/blob/main/03-方案汇报与演示/X媒体浏览器与下载器-讲解视频.mp4)。

### 2. iOS 真机功能演示（MobileVLCKit 自动横屏 · 控制栏常驻 · 播放器内一键下载）

<video src="https://raw.githubusercontent.com/qqhaodong/XDL/main/docs/videos/xdl-ios-demo.mp4" controls width="800"></video>

> 演示封面与素材取自 iPhone 真机验证（SpaceX 星舰 4K 视频）：自动横屏、顶/底栏与关闭按钮永不自动隐藏、`↓ 下载` 当前播放视频不中断播放。

### 3. HarmonyOS 真机功能演示（Iconfont 统一图标 · 下载 HUD 与队列提示 · 原生播放器控制栏）

<video src="https://raw.githubusercontent.com/qqhaodong/XDL/main/docs/videos/xdl-harmony-demo.mp4" controls width="800"></video>

> 演示素材取自华为 `LMR-AL10`（HarmonyOS 7 / API 26）真机：下载加载 HUD、与 iOS 一致的入队提示、Iconfont 左箭头返回与原生播放器控制栏、目录与下载设置页。
>
> *注：上方演示视频为历史版本录制，其中“自动横屏 / 控制栏常驻”已在最新 `ios`、`harmony` 分支改为“默认竖屏手动横屏 + 播放中 3.5 秒自动隐藏 + 单击画面显隐”。*

---

## 🌿 仓库分支结构

本仓库按「**主分支只放研发资料 + 各端独立工程分支存放项目源码**」组织：

- **`main` 分支不放项目源码**，只保留需求、原型、技术方案、汇报演示和安装包说明等研发资料。
- 客户端源码分别位于 `ios`、`harmony` 和 `android` 分支。

| 分支 | 分支链接 | 内容定位 | 获取方式 |
| --- | --- | --- | --- |
| **`main`（默认主分支）** | [tree/main](https://github.com/qqhaodong/XDL/tree/main) | **研发资料（不含项目源码）**：需求 PRD、交互原型、技术方案与研发文档、汇报材料与讲解/演示视频、安装包说明 | `git clone https://github.com/qqhaodong/XDL.git` |
| **`ios`** | [tree/ios](https://github.com/qqhaodong/XDL/tree/ios) | **iOS 端源码与独立工程分支**：分支根目录即为 Xcode 工程（`XMediaDownloader.xcodeproj`），附 `shared/` 共享脚本与 iOS 验证截图 | `git clone -b ios https://github.com/qqhaodong/XDL.git` |
| **`harmony`** | [tree/harmony](https://github.com/qqhaodong/XDL/tree/harmony) | **HarmonyOS 端源码与独立工程分支**：分支根目录即为 DevEco Studio 工程（`entry/`、`AppScope/`、`oh-package.json5`），内置已同步 JS 资源可直接编译 | `git clone -b harmony https://github.com/qqhaodong/XDL.git` |
| **`android`** | [tree/android](https://github.com/qqhaodong/XDL/tree/android) | Android 原生工程，支持 Android 10 及以上的 ARM64 和 x86_64 设备 | `git clone -b android https://github.com/qqhaodong/XDL.git` |

> **LFS 提示**：`main` 中的 `*.pptx` 以及 `ios` 分支中的 `MobileVLCKit.framework` 框架二进制使用 Git LFS 管理。拉取对应分支前建议安装 [Git LFS](https://git-lfs.com)（`brew install git-lfs`），或克隆后执行 `git lfs pull`。

---

## 📦 安装包直接下载（GitHub Releases）

| 平台 | 下载 | 安装说明 |
| --- | --- | --- |
| iOS 16+ | [未签名 IPA](https://github.com/qqhaodong/XDL/releases/download/v1.1.2/XMediaDownloader-iOS16-unsigned-latest.ipa) | 使用自己的 Apple 开发者证书签名后安装。 |
| HarmonyOS NEXT API 12+ | [未签名 HAP](https://github.com/qqhaodong/XDL/releases/download/v1.1.2/XMediaDownloader-HarmonyOS-unsigned-latest.hap) | 在 DevEco Studio 中用自己的证书及设备描述文件签名后安装。 |
| Android 10+ · ARM64 | [已签名兼容测试版 APK](https://github.com/qqhaodong/XDL/releases/download/v1.1.2/XDL-1.1.2-arm64-compat.apk) | 仅含 arm64-v8a，沿用上一版调试证书，包含 v1、v2、v3 签名。 |

[安装指南](05-安装包与发布产物/README.md) · [更新记录及 SHA-256 校验值](https://github.com/qqhaodong/XDL/releases/tag/v1.1.2)

---

## 🏗️ 总体架构

解析引擎、会话与快照逻辑都跑在 App 自己的进程里；没有任何中间服务器转发用户请求或 X 会话 Cookie。

```mermaid
flowchart TB
    U[用户手指操作] --> UI[原生界面与底部四 Tab<br/>推文 · 搜索 · 下载 · 设置]
    UI --> WV[常驻业务 WebView<br/>iOS WKWebView / 鸿蒙 ArkWeb / Android WebView<br/>加载 X 官方网页与登录态]
    UI --> NP[原生第三方播放器<br/>iOS MobileVLCKit / 鸿蒙 CcPlayer+Ijk / Android LibVLC<br/>默认竖屏手动切横屏 · 控制栏自动隐藏/单击切换 · ↓ 下载]

    WV -->|文档开始注入共享脚本<br/>7 个 JS 模块| JS[共享 Web 注入层<br/>00 桥适配 · 10 样式守护 · 15 导航守护<br/>20 卡片与下载按钮 · 30 媒体拦截<br/>40 本地快照 · 50 锚点恢复]
    JS -->|JSBridge（Origin 校验 + 参数校验）| BR[原生桥网关 BridgeGateway]

    BR --> PE[进程内内置解析引擎 ParseEngine<br/>原生直连公开解析站三步解析<br/>无自建服务器 · 无 API Key]
    PE -->|仅公开推文 URL| UP[(公开解析站<br/>twittervideodownloader.com)]
    BR --> DL[原生下载调度与分块下载器<br/>Range 断点续传 · 并发槽控制 · 导出目录]
    DL -->|CDN 直链直连：无 Cookie / 无跨站 Referer| CDN[(X CDN<br/>video.twimg.com / pbs.twimg.com)]
    BR --> DB[(本地持久层<br/>任务记录、快照索引与会话状态)]
    BR --> SS[本地快照存储<br/>GraphQL 响应离线回放]
```

### 为什么这样设计
1. **零自建成本与隐私底线**：解析站直连在 App 内完成，不部署任何后端服务；X 的 `auth_token`、`ct0` 只在 WebView 与 X 官方域之间流转，绝不发往解析站或媒体 CDN。
2. **网页看内容、原生看片与下载**：绕过网页播放器自动播放/全屏限制与网页下载受限问题，视频统一用原生第三方播放器解码，点击视频不调起系统默认浏览器。

---

## ✨ 核心功能特性

### 1. 网页浏览与媒体入口
- 底部固定四项菜单，依次为**推文 / 搜索 / 下载 / 设置**。通知在设置中独立打开。
- **转发与引用卡片下载按钮准确归属**：处理 2026 X 外层纯转发包装 `<article>` 嵌套内层原推 `<article>` 的 DOM 结构，自动跳过纯包装壳、在原推操作栏注入下载按钮，引用卡只在最外层注入。
- **媒体点击接管与防网页报错**：点击视频几何命中卡片内 `<video>` 区域即拉起原生播放器，支持已显示「无法播放该媒体」错误框的点击兜底；只拒绝自动 `play()` 与限制 `preload`、不调用 `v.load()` 中止流，避免网页播放器报错卸载 `<video>`。
- **SW 安全处理**：保留真实的 `navigator.serviceWorker` 非空容器，拦截实例与原型 `register` 并清理沙箱残留 `Service Worker` 目录，防止旧 `sw.js` 劫持导航跳过文档开始注入导致整包脚本失效。

### 2. 原生解析与外部依赖
- 原生直连 `https://twittervideodownloader.com` 完成三步解析拿到 MP4 变体列表（多清晰度）与图片直链，由原生侧完成超时、重试、HTML 解析与错误分类（超时/解析失败/链接失效/无媒体等）。
- 会话 Cookie **绝不发给解析站**；发往 `video.twimg.com` / `pbs.twimg.com` 的下载请求**不带 Cookie、不带跨站 Referer**。

### 3. 原生播放器
- **iOS**：`MobileVLCKit`（非网页 `<video>`），全屏模态呈现；默认竖屏打开，横屏完全由用户手动控制，点关闭恢复竖屏。
- **HarmonyOS**：`@seagazer/ccplayer` + `@ohos/ijkplayer`（`XComponent` 原生渲染面），默认竖屏打开，手动横竖屏选择跨视频切换保持；窗口方向安全恢复。
- **Android** 使用 LibVLC。手机默认竖屏，播放时可手动旋转，平板浏览时跟随系统方向。
- **控制栏自动隐藏与单击恢复**：播放中控制栏约 **3.5 秒自动隐藏**，**单击画面即可重新显示**（再次单击也可隐藏）；暂停或播放出错时控制栏保持显示不自动隐藏。
- **播放器内 `↓ 下载` 按钮**：一键下载当前播放视频（蓝色胶囊），立即开始下载并用内部气泡提示结果，不打断当前播放。
- 关闭播放器时清理计时器和播放资源，并恢复原窗口方向。

### 4. 本地浏览快照与位置恢复
- 白名单 GraphQL（`HomeTimeline` / `HomeLatestTimeline` / `ExplorePage` / `genericTimelineQuery` / `explorePageQuery` / `SearchTimeline` / `TweetDetail` / `UserTweets`）通过文档开始钩子录制，兼容 **`https://api.x.com/graphql/<id>/<op>` 与旧 `/i/api/graphql/` 路径**；拒绝录制带 `errors` 的错误响应体。
- **冷启动回放**会尝试复用匹配的本地响应并恢复上次位置。1.1.0 增加多页合并和锚点过滤。网页初始化、缺页和会话检查仍可能联网。鸿蒙启动时校验首页路由，避免把通知页当作首页。
- 在推文首页点「刷新」可获取新内容。在搜索页点右上角「重置」可退出快照回放并返回 X 探索页。

### 5. 下载队列、HUD 提示、断点续传与重下确认
- 「正在下载」右上角的「开始下载」会恢复已暂停的任务并重试下载失败的任务。「全部暂停」会暂停排队和下载中的任务，保留进度。速度显示在总大小后方，百分比固定在进度条右侧。
- 普通新任务默认暂停，设置中的「是否立即下载」只影响后续新建任务。播放器内的显式下载直接发起。
- **鸿蒙下载提示**在解析期间显示加载状态，结束或超时后隐藏。入队结果根据设置区分两种提示。
  - 未开立即下载：`已加入队列（暂停中），可在下载页手动开始`（带「去下载」跳转）
  - 已开立即下载：`已开始下载该媒体`
- 同一推文存在暂停或失败的传输任务时，可从原入口继续。遇到解析失败时释放操作锁，允许重试。
- **断点续传**根据临时文件长度恢复，校验响应偏移和总长。鸿蒙采用 2 MiB 范围分块，iOS 防止暂停后旧请求干扰已恢复任务。保存失败时优先重新导出本地文件。
- **已完成媒体二次确认**在 iOS 和 Android 按媒体及画质判断，iOS 多选一次提示并在取消后保留勾选。鸿蒙推文入口优先处理可恢复任务，然后按同一推文已完成数提示。确认后另存副本。
- 下载角标与「正在下载」数量保持一致。保存成功后移入「已下载」。仅 Wi-Fi 模式下手动批量开始需要在移动网络确认一次。
- **保存位置**在 iOS 为照片相簿 `x download`。鸿蒙优先使用授权目录中的 `X download`，提示会话授权和沙箱降级。Android 写入系统媒体库的 `Movies/x download` 和 `Pictures/x download`。

---

## 📱 历史版本真机验证截图

| iOS：4K 横屏播放与常驻 `↓ 下载` | iOS：播放器内下载即时提示不打断播放 |
| --- | --- |
| ![iOS 横屏下载按钮](docs/screenshots/ios-player-landscape-download.png) | ![iOS 播放器内下载提示](docs/screenshots/ios-player-download-toast.png) |

| HarmonyOS：Iconfont 返回与控制栏 | HarmonyOS：设置、下载策略与目录 |
| --- | --- |
| ![Harmony 播放器控制栏](docs/screenshots/harmony-player-controls.jpg) | ![Harmony 设置页](docs/screenshots/harmony-settings.jpg) |

---

## 📂 主分支主要资料（历史底稿从略）

```text
XDL/（main 主分支根目录）
├── 01-需求与原型/
│   ├── PRD-X媒体浏览器与下载器-v1.1.1.md         # 三端需求与验收
│   └── X媒体下载浏览器_交互原型_v1.1.1.html      # 三端离线原型
├── 02-技术方案与研发文档/
│   ├── 研发技术文档-X媒体浏览器与下载器-v1.1.1.md # 版本沿革、实现、状态与验证
│   ├── X媒体浏览器与下载器-软件工程解决方案.docx   # 软件工程解决方案 Word 版
│   ├── formatted-...解决方案.html               # 排版版解决方案
│   └── 方案过程稿与配图/                         # 方案过程稿与架构配图
├── 03-方案汇报与演示/
│   ├── X媒体浏览器与下载器-讲解视频.mp4           # 14m36s 1080p 有声完整讲解视频（仓库内直接收录）
│   ├── X媒体浏览器与下载器-方案汇报.pptx          # 汇报 PPT（Git LFS）
│   ├── X媒体浏览器与下载器-完整演讲稿.md          # 完整演讲稿
│   └── 汇报源文件与素材/                         # 幻灯片源码、设计说明与素材
├── 05-安装包与发布产物/
│   └── README.md                                # 安装包说明（二进制统一存放于 GitHub Releases）
└── docs/
    ├── branding/                                # XDL 应用图标
    ├── screenshots/                             # 精选无隐私敏感的验证截图
    └── videos/                                  # README 演示封面图与演示视频
```

> **项目源码在哪里？**
> - iOS 项目源码：[`ios` 分支](https://github.com/qqhaodong/XDL/tree/ios)（分支根目录即 `XMediaDownloader.xcodeproj`）
> - HarmonyOS 项目源码：[`harmony` 分支](https://github.com/qqhaodong/XDL/tree/harmony)（分支根目录即 DevEco 工程）
> - [Android 工程及构建说明](https://github.com/qqhaodong/XDL/tree/android)

### 关于未直接入库的中间产物（透明说明）
为了保证公开仓库干净、体积合理、不含个人隐私，以下文件未放入 `main` Git 历史，但均有明确去向：
- **签名与描述文件私钥**（`.p12`、`.p7b`、`.mobileprovision`）：涉及个人开发者凭据，绝不提交公开仓库。
- **原始验证截图目录 `verification/`**：部分早期截图包含测试账号真实时间线封面，出于隐私保护仅将精选干净截图放入 `docs/screenshots/`。
- **`03-方案汇报与演示` 下的 `audio/` 中间 TTS 配音分片（约 438MB）**：属于合成最终讲解视频时的中间素材，最终成品 **`讲解视频.mp4`（40MB）已完整收录**在本目录中。
- **`dSYMs` 调试符号包（约 887MB）与 `build/`、`oh_modules/`、`.hvigor/` 构建缓存**：不属于源码，鸿蒙依赖在 `harmony` 分支通过 `ohpm install` 拉取；`MobileVLCKit` 编译必需的框架二进制在 `ios` 分支通过 **Git LFS** 保留，clone 该分支并拉取 LFS 后即可编译。
- **打包好的 IPA、HAP 和 APK 安装包**：统一放在 **[GitHub Releases](https://github.com/qqhaodong/XDL/releases)**，避免 Git 历史膨胀。

---

## 🛠️ 构建与侧载说明（概要）

### iOS（iOS 16.0+）
1. 准备环境：macOS + Xcode + `git lfs`。
2. 拉取 `ios` 分支（根目录即工程）：
   ```bash
   git lfs install
   git clone -b ios https://github.com/qqhaodong/XDL.git
   cd XDL
   git lfs pull
   open XMediaDownloader.xcodeproj
   ```
3. 自行侧载签名：
   - **推荐**：下载 Release 中的 `XMediaDownloader-iOS16-unsigned-latest.ipa`，用你自己的证书/全能签/AltStore/Sideloadly 签名安装。
   - 或在 Xcode 打开 `ios` 分支的 `XMediaDownloader.xcodeproj`，配置自己的开发者签名后直接 Run / Archive 导出 IPA 侧载。
4. 运行单元测试（iPhone 模拟器 XCTest）：
   ```bash
   xcodebuild test -project XMediaDownloader.xcodeproj -scheme XMediaDownloader \
     -destination 'platform=iOS Simulator,name=iPhone 17'
   ```

### HarmonyOS（工程 API 12 基线，支持 API 26 真机）
1. 准备环境：DevEco Studio（API 12+ SDK）、HDC。
2. 拉取 `harmony` 分支并用 DevEco Studio 打开该分支根目录：
   ```bash
   git clone -b harmony https://github.com/qqhaodong/XDL.git
   ```
3. 在 DevEco 中执行 **Sync / ohpm install**，自动拉取 `entry/oh-package.json5` 声明的原生依赖：
   - `@seagazer/ccplayer`（`1.1.2`）
   - `@ohos/ijkplayer`（`2.0.13`）
4. 配置你自己的调试签名（`File > Project Structure > Signing Configs`），连接华为真机点击 Run，或编译后用 HDC 侧载：
   ```bash
   hdc install -r entry/build/default/outputs/default/entry-default-signed.hap
   ```

### Android（Android 10 及以上，64 位）

ARM64 设备可安装 [Android 兼容测试版 APK](https://github.com/qqhaodong/XDL/releases/download/v1.1.2/XDL-1.1.2-arm64-compat.apk)。x86_64 设备请使用源码构建 Preview 版。自行构建需要 JDK 17 和 Android SDK 35。

```sh
git clone -b android https://github.com/qqhaodong/XDL.git
cd XDL
./gradlew testDebugUnitTest assembleCompat assemblePreview assembleRelease
```

---

## ✅ 测试与质量验证

发布构建的 iOS 模拟器测试通过 29 项，HarmonyOS 模拟器测试通过 14 项，Android 单元测试通过 6 项。Android 的 Debug、Preview、Compat 和 Release 四种构建均通过 Lint 检查。兼容包已在 Android 15 ARM64 模拟器验证全新安装、覆盖安装和启动。卓易通、Android 真机和真实账号登录尚未验证。

### 历史构建的验证记录
- **Web 注入层 Playwright E2E（两组全绿）**：验证卡片按钮注入、自动滚动不触发播放/不拉起播放器、`play_blocked` 断言、转发包装与引用卡归属、`api.x.com/graphql` 路径录制与冷启动快照回放命中（`lookupHits=1`、实时网络 GraphQL 请求数为 0）。
- **iOS XCTest（模拟器 20/20 通过）**：含 MobileVLCKit 播放真实 CDN 流、PlayerPresenter 全屏模态与方向声明、播放器下载按钮在 `autoDownload=false` 下仍立即下载、D6 入队语义与去重红线、快照键与分片等。
- **HarmonyOS 华为真机全链路验证**：HDC 侧载与进程保活、Cookie 会话恢复、下载按钮注入与点击、HUD 出现/消失与 toast 提示、2MiB Range 分块真实下载落盘 `completed`、原生播放器拉起/下载/关闭、底部四 Tab 与下载列表双分段切换、底部角标与列表同源计数、冷启动本地快照自动回放命中。

---

## 🔐 安全、隐私与合规说明
- 本工程面向**个人学习与个人侧载使用**，内置解析针对公开可访问的推文链接，请遵守当地法律法规与平台服务条款，尊重原创作者版权。
- 不收集、不上传用户 X Cookie；不存储明文 X 账号密码；不搭建任何远程后端中转数据。
- 第三方组件版权与许可归各自项目所有：MobileVLCKit（LGPL v2.1，包内已附许可证文本）、CcPlayer（`@seagazer/ccplayer`）、IjkPlayer（`@ohos/ijkplayer`）、底部与返回图标来自 Iconfont 图标平台（商用前请自行核对图标授权）。
