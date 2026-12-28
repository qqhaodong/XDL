# X 媒体浏览器与下载器（XDL）

![Platform](https://img.shields.io/badge/iOS-16.0%2B-blue)
![HarmonyOS](https://img.shields.io/badge/HarmonyOS%20NEXT-API%2012%2B-red)
![Architecture](https://img.shields.io/badge/解析引擎-内置%20App%20进程内-brightgreen)
![Backend](https://img.shields.io/badge/自建后台-无%20%7C%20无%20API%20Key-lightgrey)

一款专为 **X（原 Twitter）网页** 打造的双平台媒体浏览器与视频/图片下载器，面向 **iOS 个人侧载（iOS 16.0+）** 与 **HarmonyOS 开发者调试签名（工程基线 API 12+，真机 HarmonyOS 7 / API 26 实测）**。

核心理念：**「网页生态承载内容，原生能力接管播放与下载」**——列表、搜索、详情与登录复用 X 官方网页体验；视频播放、文件下载、目录导出与本地快照由原生能力接管。解析引擎直接内置于 App 进程内运行，**没有自建后台服务器、没有远程 Base URL 配置、不需要任何 API Key**。

---

## 🎬 项目讲解与演示视频

### 1. 完整项目讲解视频（14 分 36 秒 · 1080p 有声讲解 · 方案与原型全解析）

<video src="https://raw.githubusercontent.com/qqhaodong/XDL/main/03-%E6%96%B9%E6%A1%88%E6%B1%87%E6%8A%A5%E4%B8%8E%E6%BC%94%E7%A4%BA/X%E5%AA%92%E4%BD%93%E6%B5%8F%E8%A7%88%E5%99%A8%E4%B8%8E%E4%B8%8B%E8%BD%BD%E5%99%A8-%E8%AE%B2%E8%A7%A3%E8%A7%86%E9%A2%91.mp4" controls width="800"></video>

[![完整项目讲解视频封面](https://github.com/qqhaodong/XDL/releases/download/v1.0.0/overview-cover.jpg)](https://github.com/qqhaodong/XDL/blob/main/03-方案汇报与演示/X媒体浏览器与下载器-讲解视频.mp4)

> 若播放器未自动显示，点击上方封面图或 [直接打开/下载完整讲解视频](https://github.com/qqhaodong/XDL/blob/main/03-方案汇报与演示/X媒体浏览器与下载器-讲解视频.mp4)。

### 2. iOS 真机功能演示（MobileVLCKit 自动横屏 · 控制栏常驻 · 播放器内一键下载）

<video src="https://raw.githubusercontent.com/qqhaodong/XDL/main/docs/videos/xdl-ios-demo.mp4" controls width="800"></video>

> 演示封面与素材取自 iPhone 真机验证（SpaceX 星舰 4K 视频）：自动横屏、顶/底栏与关闭按钮永不自动隐藏、`↓ 下载` 当前播放视频不中断播放。

### 3. HarmonyOS 真机功能演示（Iconfont 统一图标 · 下载 HUD 与队列提示 · 原生播放器控制栏）

<video src="https://raw.githubusercontent.com/qqhaodong/XDL/main/docs/videos/xdl-harmony-demo.mp4" controls width="800"></video>

> 演示素材取自华为 `LMR-AL10`（HarmonyOS 7 / API 26）真机：下载加载 HUD、与 iOS 一致的入队提示、Iconfont 左箭头返回与原生播放器常驻控制栏、目录与下载设置页。

---

## 🌿 仓库分支结构

本仓库按「**主分支集中全部研发资料 + 各端独立工程分支**」组织：

| 分支 | 分支链接 | 内容定位 | 获取方式 |
| --- | --- | --- | --- |
| **`main`（默认主分支）** | [tree/main](https://github.com/qqhaodong/XDL/tree/main) | **所有研发资料**（需求 PRD、交互原型、技术方案与研发文档、汇报材料与完整讲解视频、完整 Monorepo 源码、测试资料） | `git clone https://github.com/qqhaodong/XDL.git` |
| **`ios`** | [tree/ios](https://github.com/qqhaodong/XDL/tree/ios) | **iOS 端独立工程分支**：分支根目录即为 Xcode 工程（`XMediaDownloader.xcodeproj`），附 `shared/` 共享脚本/规范与 iOS 验证截图 | `git clone -b ios https://github.com/qqhaodong/XDL.git` |
| **`harmony`** | [tree/harmony](https://github.com/qqhaodong/XDL/tree/harmony) | **HarmonyOS 端独立工程分支**：分支根目录即为 DevEco Studio 工程（`entry/`、`AppScope/`、`oh-package.json5`），内置已同步 JS 资源可直接编译 | `git clone -b harmony https://github.com/qqhaodong/XDL.git` |

> **LFS 提示**：仓库使用 Git LFS 管理超过 GitHub 单文件 100MB 限制的文件（`*.pptx` 与 `MobileVLCKit.framework` 框架二进制）。克隆前请安装 [Git LFS](https://git-lfs.com)（`brew install git-lfs`），或克隆后执行 `git lfs pull`。

---

## 📦 安装包直接下载（GitHub Releases）

安装包与封面图托管在（讲解与演示视频直接存放在各分支内） **[GitHub Release v1.0.0](https://github.com/qqhaodong/XDL/releases/tag/v1.0.0)**（仓库主分支 `05-安装包与发布产物/` 中提供索引说明）：

| 文件 | 类型 | 适用范围 |
| --- | --- | --- |
| [`XMediaDownloader-iOS16-unsigned-latest.ipa`](https://github.com/qqhaodong/XDL/releases/download/v1.0.0/XMediaDownloader-iOS16-unsigned-latest.ipa) | **纯无签名 IPA**（已剥离主程序与 `MobileVLCKit` 内嵌签名、无描述文件） | 任何人用全能签/轻松签/AltStore/Sideloadly 等自行签名安装（推荐） |
| [`XMediaDownloader-iOS16-AdHoc-signed.ipa`](https://github.com/qqhaodong/XDL/releases/download/v1.0.0/XMediaDownloader-iOS16-AdHoc-signed.ipa) | 已签 Ad Hoc IPA | 仅可安装在已加入描述文件的指定 iPhone UDID 上（证书有效期至 2027-11） |
| HarmonyOS 侧载包（调试签名） | 已在指定华为测试机通过 `hdc install -r` 直接侧载完成 | 因调试签名仅绑定测试机 UDID，他人下载也无法安装；其他设备请切到 [`harmony` 分支](https://github.com/qqhaodong/XDL/tree/harmony) 用 DevEco Studio 自行签名构建 |

---

## 🏗️ 总体架构

解析引擎、会话与快照逻辑都跑在 App 自己的进程里；没有任何中间服务器转发用户请求或 X 会话 Cookie。

```mermaid
flowchart TB
    U[用户手指操作] --> UI[原生界面与底部四 Tab<br/>推文 · 搜索 · 下载 · 设置]
    UI --> WV[常驻业务 WebView<br/>iOS WKWebView / 鸿蒙 ArkWeb<br/>加载 X 官方网页与登录态]
    UI --> NP[原生第三方播放器<br/>iOS MobileVLCKit / 鸿蒙 CcPlayer+Ijk<br/>自动横竖屏 · 控制栏常驻 · ↓ 下载]

    WV -->|文档开始注入共享脚本<br/>7 个 JS 模块| JS[共享 Web 注入层<br/>00 桥适配 · 10 样式守护 · 15 导航守护<br/>20 卡片与下载按钮 · 30 媒体拦截<br/>40 本地快照 · 50 锚点恢复]
    JS -->|JSBridge（Origin 校验 + 参数校验）| BR[原生桥网关 BridgeGateway]

    BR --> PE[进程内内置解析引擎 ParseEngine<br/>原生直连公开解析站三步解析<br/>无自建服务器 · 无 API Key]
    PE -->|仅公开推文 URL| UP[(公开解析站<br/>twittervideodownloader.com)]
    BR --> DL[原生下载调度与分块下载器<br/>Range 断点续传 · 并发槽控制 · 导出目录]
    DL -->|CDN 直链直连：无 Cookie / 无跨站 Referer| CDN[(X CDN<br/>video.twimg.com / pbs.twimg.com)]
    BR --> DB[(本地持久层<br/>SQLite / RDB：任务库 + 快照索引 + 会话状态)]
    BR --> SS[本地快照存储<br/>GraphQL 响应离线回放]
```

### 为什么这样设计
1. **零自建成本与隐私底线**：解析站直连在 App 内完成，不部署任何后端服务；X 的 `auth_token`、`ct0` 只在 WebView 与 X 官方域之间流转，绝不发往解析站或媒体 CDN。
2. **网页看内容、原生看片与下载**：绕过网页播放器自动播放/全屏限制与网页下载受限问题，视频统一用原生第三方播放器解码，点击视频不调起系统默认浏览器。

---

## ✨ 核心功能特性

### 1. 网页浏览与统一注入（适配 2026 新版 X 网页结构）
- 底部固定四项菜单：**推文 / 搜索 / 下载 / 设置**，底部图标与播放器返回按钮统一采用 **Iconfont（iconfont.cn）同风格 SVG 矢量图标**（统一尺寸、未选中 `#6B7280`、选中 `#1D9BF0`）。
- **转发与引用卡片下载按钮准确归属**：处理 2026 X 外层纯转发包装 `<article>` 嵌套内层原推 `<article>` 的 DOM 结构，自动跳过纯包装壳、在原推操作栏注入下载按钮，引用卡只在最外层注入；真机实测可见卡片按钮注入覆盖率 100%。
- **媒体点击接管与防网页报错**：点击视频几何命中卡片内 `<video>` 区域即拉起原生播放器，支持已显示「无法播放该媒体」错误框的点击兜底；只拒绝自动 `play()` 与限制 `preload`、不调用 `v.load()` 中止流，避免网页播放器报错卸载 `<video>`。
- **SW 安全处理**：保留真实的 `navigator.serviceWorker` 非空容器，拦截实例与原型 `register` 并清理沙箱残留 `Service Worker` 目录，防止旧 `sw.js` 劫持导航跳过文档开始注入导致整包脚本失效。

### 2. 内置进程内解析引擎（三步解析 · 无后台 · 无 Key）
- 原生直连 `https://twittervideodownloader.com` 完成三步解析拿到 MP4 变体列表（多清晰度）与图片直链，由原生侧完成超时、重试、HTML 解析与错误分类（超时/解析失败/链接失效/无媒体等）。
- 会话 Cookie **绝不发给解析站**；发往 `video.twimg.com` / `pbs.twimg.com` 的下载请求**不带 Cookie、不带跨站 Referer**。

### 3. 原生第三方播放器（双端体验一致）
- **iOS**：`MobileVLCKit`（非网页 `<video>`），通过 `PlayerPresenter` 对前台窗口做 `.fullScreen` 模态呈现；宽屏视频自动横屏（`UIInterfaceOrientationLandscape` + `requestGeometryUpdate`），点关闭恢复竖屏。
- **HarmonyOS**：`@seagazer/ccplayer` + `@ohos/ijkplayer`（`XComponent` 原生渲染面），宽屏自动横屏、窄屏竖屏；窗口方向安全恢复。
- **控制栏永不隐藏**：顶栏、底栏与退出按钮**永不自动隐藏、单击屏幕也不隐藏**。
- **播放器内 `↓ 下载` 按钮**：一键下载当前播放视频（蓝色胶囊），立即开始下载并用内部气泡提示结果，不打断当前播放。
- **防弹关闭序列**：多重幂等保护 + 独立异常隔离 + 无条件移除定时器兜底，保证任何状态下都能退出回到竖屏首页，绝不卡死。

### 4. 本地浏览快照（真离线回放，不是“恢复位置再刷新”）
- 白名单 GraphQL（`HomeTimeline` / `HomeLatestTimeline` / `ExplorePage` / `genericTimelineQuery` / `explorePageQuery` / `SearchTimeline` / `TweetDetail` / `UserTweets`）通过文档开始钩子录制，兼容 **`https://api.x.com/graphql/<id>/<op>` 与旧 `/i/api/graphql/` 路径**；拒绝录制带 `errors` 的错误响应体。
- **冷启动自动回放**：真机实测 HarmonyOS 在冷启动时通过轻量引导页 + SPA 路由触发客户端 `HomeTimeline` XHR，由本地快照直接应答（`snapshot.lookup hit=true`、`lookupHits=1`、`recordCalls=0`，首页 **0 次网络时间线请求**），随后恢复上次滚动锚点并弹出「已恢复上次浏览内容」提示。
- 手动点击「刷新」会主动退出快照回放模式、重新拉取真实网络最新数据。

### 5. 下载队列、HUD 提示、断点续传与重下确认
- **D6 默认不自动下载红线**：`autoDownload` 默认 `false`，新任务入队为暂停态，不抢占浏览带宽；设置中可开启「是否立即下载」（只影响新任务，不改变已有任务状态）。
- **点击下载 HUD + iOS 一致提示**：点击下载立即显示非阻塞居中 **HUD 加载浮层**（不拦截任何触摸），**入队完成即消失、超时也消失**（另有 12 秒硬超时兜底自动解锁按钮），随后弹出与 iOS 一致的提示：
  - 未开立即下载：`已加入队列（暂停中），可在下载页手动开始`（带「去下载」跳转）
  - 已开立即下载：`已开始下载该媒体`
- **再点恢复与防卡锁**：再点同一推文按钮立即恢复其暂停/失败任务（断点续传）；解析锁自动清理（按钮不会因虚拟列表复用 ID 串号卡灰）；桥接层拒绝不再静默吞掉（全部记录日志并解锁提示）。
- **2MiB Range 分块断点续传**：绕开 `requestInStream` 等整流结束才回调导致的 0 字节假下载问题，逐块写盘实时更新字节和速度；超时采用 `2s / 4s / 8s / 15s` 递进退避重连并显示「重连等待中…」，且有孤儿任务看门狗防止「假下载中」。`total_bytes` 更新只接受正数覆盖，续传期间绝不倒退成「获取大小…」。
- **已完成链接二次确认（不拦截继续下载）**：再次点击已下载完成的链接时弹出「**该媒体已下载过**」二次确认框，点「取消」不新增任务；点「**继续下载**」则正常解析入队下载，文件名自动加序号**不覆盖原文件**。
- **下载列表分段与角标同源**：「正在下载 (N) / 已下载 (M)」分段互不混合、切换即时高亮；任务完成自动移入「已下载」，底部下载图标角标与列表「正在下载」数量使用同一快照与同一计数口径；卡片每 0.5s 实时刷新进度与速度。
- **目录授权与隐私降级**：声明 `ohos.permission.FILE_ACCESS_PERSIST`（normal 级自动授予）；遵循华为系统限制（`Download` 目录不支持跨重启持久化授权），如实标注「会话授权」与沙箱导出降级，后台下载完成绝不擅自弹出全屏系统目录选择器遮挡操作；完成文件静默导出并可随时在「已下载」直接播放。

---

## 📱 真机验证截图（已精选无敏感封面素材）

| iOS：4K 横屏播放与常驻 `↓ 下载` | iOS：播放器内下载即时提示不打断播放 |
| --- | --- |
| ![iOS 横屏下载按钮](docs/screenshots/ios-player-landscape-download.png) | ![iOS 播放器内下载提示](docs/screenshots/ios-player-download-toast.png) |

| HarmonyOS：Iconfont 返回与控制栏 | HarmonyOS：设置、下载策略与目录 |
| --- | --- |
| ![Harmony 播放器控制栏](docs/screenshots/harmony-player-controls.jpg) | ![Harmony 设置页](docs/screenshots/harmony-settings.jpg) |

---

## 📂 主分支目录说明（全部研发资料）

```text
XDL/（main 主分支根目录）
├── 01-需求与原型/
│   ├── PRD-X媒体浏览器与下载器-v1.0.md           # 完整产品需求规格说明书
│   └── X媒体下载浏览器_交互原型_v1.0.html        # 可交互 HTML 原型
├── 02-技术方案与研发文档/
│   ├── 研发技术文档-X媒体浏览器与下载器-v1.0.md   # 全量架构/模块/接口/红线技术规范
│   ├── X媒体浏览器与下载器-软件工程解决方案.docx   # 软件工程解决方案 Word 版
│   ├── formatted-...解决方案.html               # 排版版解决方案
│   └── 方案过程稿与配图/                         # 方案过程稿与架构配图
├── 03-方案汇报与演示/
│   ├── X媒体浏览器与下载器-讲解视频.mp4           # 14m36s 1080p 有声完整讲解视频（仓库内直接收录）
│   ├── X媒体浏览器与下载器-方案汇报.pptx          # 汇报 PPT（Git LFS）
│   ├── X媒体浏览器与下载器-完整演讲稿.md          # 完整演讲稿
│   └── 汇报源文件与素材/                         # 幻灯片源码、设计说明与素材
├── 04-源码工程/x-media-downloader/              # 完整 Monorepo 源码工程（自洽可构建）
│   ├── apps/ios/                                # iOS Xcode 工程（含 MobileVLCKit xcframework，LFS）
│   ├── apps/harmony/                            # HarmonyOS DevEco 工程（含 Iconfont SVG 与内置 JS 资源）
│   ├── shared/                                  # 双端共享 Web 注入脚本与统一 SQLite DDL / 桥规范
│   ├── scripts/                                 # 脚本同步、Ad Hoc 重签打包等工程脚本
│   ├── tests/                                   # Playwright Web E2E 测试
│   └── README.md                                # Monorepo 详细工程说明
├── 05-安装包与发布产物/
│   └── README.md                                # 安装包说明（二进制统一存放于 GitHub Releases）
└── docs/
    ├── screenshots/                             # 精选无隐私敏感的真机验证截图
    └── videos/                                  # README 演示封面图（视频本体在 Releases）
```

### 关于未直接入库的中间产物（透明说明）
为了保证公开仓库干净、体积合理、不含个人隐私，以下文件未放入 `main` Git 历史，但均有明确去向：
- **签名与描述文件私钥**（`.p12`、`.p7b`、`.mobileprovision`）：涉及个人开发者凭据，绝不提交公开仓库。
- **原始验证截图目录 `verification/`**：部分早期截图包含测试账号真实时间线封面，出于隐私保护仅将精选干净截图放入 `docs/screenshots/`。
- **`03-方案汇报与演示` 下的 `audio/` 中间 TTS 配音分片（约 438MB）**：属于合成最终讲解视频时的中间素材，最终成品 **`讲解视频.mp4`（40MB）已完整收录**在本目录与 Release 中。
- **`dSYMs` 调试符号包（约 887MB）与 `build/`、`oh_modules/`、`.hvigor/` 构建缓存**：不属于源码，鸿蒙依赖通过 `ohpm install` 拉取；`MobileVLCKit.xcframework` 编译必需的框架二进制已通过 **Git LFS** 保留，clone 拉取 LFS 后即可直接编译。
- **打包好的 IPA/HAP 安装包**：统一放在 **[GitHub Releases](https://github.com/qqhaodong/XDL/releases)**，避免 Git 历史膨胀。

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
   - **推荐**：下载 Release 中的 `XMediaDownloader-iOS16-unsigned-latest.ipa`（已彻底去签名与描述文件），用你自己的证书/全能签/Sideloadly 签名安装。
   - 或使用主分支 `04-源码工程/x-media-downloader/scripts/build_adhoc_ipa.py`（内置隔离临时 Keychain，不污染系统信任库）编译并重签为自己的 Ad Hoc IPA。
4. 运行单元测试（模拟器 XCTest，20/20 通过）：
   ```bash
   xcodebuild test -project XMediaDownloader.xcodeproj -scheme XMediaDownloader \
     -destination 'platform=iOS Simulator,name=iPhone Air'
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

---

## ✅ 测试与质量验证
- **Web 注入层 Playwright E2E（两组全绿）**：验证卡片按钮注入、自动滚动不触发播放/不拉起播放器、`play_blocked` 断言、转发包装与引用卡归属、`api.x.com/graphql` 路径录制与冷启动快照回放命中（`lookupHits=1`、实时网络 GraphQL 请求数为 0）。
- **iOS XCTest（模拟器 20/20 通过）**：含 MobileVLCKit 播放真实 CDN 流、PlayerPresenter 全屏模态与方向声明、播放器下载按钮在 `autoDownload=false` 下仍立即下载、D6 入队语义与去重红线、快照键与分片等。
- **HarmonyOS 华为真机全链路验证**：HDC 侧载与进程保活、Cookie 会话恢复、下载按钮注入与点击、HUD 出现/消失与 toast 提示、2MiB Range 分块真实下载落盘 `completed`、原生播放器拉起/下载/关闭、底部四 Tab 与下载列表双分段切换、底部角标与列表同源计数、冷启动本地快照自动回放命中。

---

## 🔐 安全、隐私与合规说明
- 本工程面向**个人学习与个人侧载使用**，内置解析针对公开可访问的推文链接，请遵守当地法律法规与平台服务条款，尊重原创作者版权。
- 不收集、不上传用户 X Cookie；不存储明文 X 账号密码；不搭建任何远程后端中转数据。
- 第三方组件版权与许可归各自项目所有：MobileVLCKit（LGPL v2.1，包内已附许可证文本）、CcPlayer（`@seagazer/ccplayer`）、IjkPlayer（`@ohos/ijkplayer`）、底部与返回图标来自 Iconfont 图标平台（商用前请自行核对图标授权）。
