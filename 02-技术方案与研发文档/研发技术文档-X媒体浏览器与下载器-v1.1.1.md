# XDL 研发技术文档

**发布基线 v1.1.1 · 2026-12-28**

iOS 与 HarmonyOS 1.1.1（202612282054） · Android 1.0.0（202612282056）

[需求与验收编号](../01-需求与原型/PRD-X媒体浏览器与下载器-v1.1.1.md) · [交互原型](../01-需求与原型/X媒体下载浏览器_交互原型_v1.1.1.html) · [方案正文](方案过程稿与配图/organized_draft.md) · [安装与校验值](../05-安装包与发布产物/README.md)

## 1　构建和变更追溯

[发布页](https://github.com/qqhaodong/XDL/releases/tag/v1.1.1) 同时承载三个独立工程。标签指向早期鸿蒙提交 `4613939`，不能用于还原全部最新附件。复现某端时应检出下表对应的提交，核对应用内的构建号和安装包校验值。名称带 `previous` 的附件为回溯用旧包。

| 平台与工程 | 固定源码 | 显示版本与内部字段 | 运行要求 |
| --- | --- | --- | --- |
| iOS · `XMediaDownloader.xcodeproj` | [2c3e2a2](https://github.com/qqhaodong/XDL/tree/2c3e2a22f2226679ef29e9422a31706d25728414) | `CFBundleShortVersionString=1.1.1`，`CFBundleVersion=202612282054` | iOS 16 及以上 |
| HarmonyOS · `AppScope/app.json5` | [4836243](https://github.com/qqhaodong/XDL/tree/48362435a220946bc0f26e1c9095588d5e336335) | `versionName=1.1.1`，`buildVersion=202612282054`，`versionCode=1001002` | HarmonyOS NEXT API 12 及以上 |
| Android · `app/build.gradle` | [17a24ac](https://github.com/qqhaodong/XDL/tree/17a24acd7e812068ef5546962a4670827783ddbb) | `versionName=1.0.0`，`BuildConfig.BUILD_NUMBER=202612282056`，`versionCode=1000000` | minSdk 29，targetSdk 35，Compat 仅含 arm64-v8a，其余构建另含 x86_64 |

### 1.1　按实际提交定位修复

| 阶段 | 提交 | 变化与回归范围 |
| --- | --- | --- |
| 2026-12-27 · 1.0.0 | iOS `82c39eb`（1），鸿蒙 `baf661f`（1000000） | 拆分工程，原生播放、公开推文解析、网页媒体入口、快照与下载。鸿蒙增加图标、加载提示和任务进度 |
| 2026-12-28 · 1.1.0 | iOS `6b38d1b`、`19fcb8e`（2） | 图片居中，手动方向与 3.5 秒隐藏，多页恢复。处理暂停后旧请求回调、导出与数据库不同步，关闭发布调试入口 |
| 1.1.0 | 鸿蒙 `72995d6`、`43ef6f3`（1001000） | 稳定播放器标识，切换视频时保留方向，调整解码策略。纠正游标、锚点和多页缓存，收紧桥接与调试，校验 Range 起点和完整长度 |
| 1.1.1 初版 | iOS `fd5c555`、`b7f35c6`（均为 3） | 单项和多选共用重下判断。隐藏时先接收点击并抑制紧随其后的误跳 |
| 1.1.1 初版 | 鸿蒙 `b8ee6e1`、`4613939`（1001001） | 校正通知页误恢复，隔离官方登录窗口和业务脚本。登录限制仍存在 |
| 1.1.1 当前 | iOS `2c3e2a2`、鸿蒙 `4836243` | 搜索重置与旧锚点保护，批量开始和暂停，速度位置调整，iOS 速度采样修复，更新构建标识与测试 |
| Android 1.0.0 | `2ab0c50`、`76e0f33` | 新建 64 位原生工程，接入播放、下载与快照。修复 19 项 Lint 问题，更新启动图标与单色资源 |

### 1.2　早期设计的替换关系

| 早期设计或演示 | 当前实现 | 验收入口 |
| --- | --- | --- |
| 远程解析网关、自建服务、用户填写 Base URL 或 API Key | 原生解析器直接访问公开解析站。仍有外部网络依赖 | MED-01、02 |
| O6 根据宽高比自动横屏、控件常驻 | 方向由用户控制，播放中自动隐藏并可单击恢复 | VID-01 至 03 |
| 搜索页刷新当前地址 | 退出回放并加载 Explore 根地址 | NAV-03 |
| 认为所有回放都不需要网络 | 仅命中存储且上下文匹配的响应可复用。网页外壳、登录及缺页仍可能联网 | NAV-05 |
| 双端共享全部实现细节 | 行为对齐，三端保留各自的存储、调度、授权和系统播放器适配 | DL-01 至 07 |

旧 [研发规格](研发技术文档-X媒体浏览器与下载器-v1.0.md) 中的接口样例、旧验收编号和未落地配置仅用于追溯。

## 2　组件边界与源码位置

路径分别相对 `ios/XMediaDownloader/`、`harmony/entry/src/main/ets/`、`android/app/src/main/java/com/personal/xdl/`。首段为分支名。三端的文件后缀依次为 `.swift`、`.ets`、`.java`。

| 职责 | iOS | HarmonyOS | Android |
| --- | --- | --- | --- |
| 导航、入口与登录 | Features/RootView、RouterCoordinator、BusinessWebTabView | pages/Index、features/AppRouter | MainActivity、Browser |
| 网页容器与消息 | Web/WebContainerManager、BridgeGateway、ScriptPack | web/WebHost、BridgeGateway、ScriptLoader | Browser |
| 媒体解析和展示选择 | Parse/ParseEngine、ParseHTMLParser、MediaAssembler | parse/ParseEngine、ParseHTMLParser、MediaAssembler | Resolver、MediaItem、MediaActions |
| 视频与图片 | Player/PlayerViewController、PlayerSession、Viewer/ImageViewerViewController | player/PlayerPage、PlayerSessionModel、IjkIPlayerBridge、viewer/ImageViewerPage | Viewer |
| 任务、进度与操作 | Core/Models、Features/DownloadsView | core/Models、TaskDisplay、features/DownloadsView | Job、DownloadPane |
| 调度、传输、导出 | Download/DownloadScheduler、TransferEngine、StorageExporter | download/DownloadScheduler、TransferEngine、StorageExporter | XdlApplication、Downloads、TransferService |
| 持久化与快照 | Persistence/DownloadStore、SQLiteDatabase、Snapshot/SnapshotStore | persistence/DownloadDao、RdbDatabase、snapshot/SnapshotStore | SharedPreferences、SnapshotCache、MediaStore |
| 设置 | Features/SettingsView、Persistence/SettingsStore | features/SettingsView、persistence/SettingsStore | SettingsPane、SharedPreferences |

```mermaid
flowchart LR
  X[X 官方网页] --> W[浏览容器]
  W --> G[消息来源与参数检查]
  W <--> S[快照与位置]
  G --> M[媒体选择]
  M --> P[原生播放器或图片查看器]
  M --> Q[下载调度]
  P --> Q
  M -->|公开推文地址| R[客户端解析器]
  R <--> U[公开解析站]
  R -->|媒体变体| M
  Q --> C[媒体 CDN]
  C --> T[本地临时文件]
  T --> E[系统相册或授权目录]
  Q <--> D[任务存储]
```

### 2.1　网页脚本与可信边界

以 iOS 分支 `shared/scripts/` 为索引。其他工程使用各自打包的脚本资源。变更后分别检查资源是否入包及客户端消息处理器是否匹配。

| 脚本 | 责任与检查点 |
| --- | --- |
| `00-bridge-adapter.js` | 适配消息发送、应答和失败。原生侧复查页面来源、类型和参数 |
| `10-css-guard.js`、`15-nav-guard.js` | 保持网页样式与导航处理。业务脚本只在允许的业务页生效 |
| `20-tweet-dom.js` | 卡片、转发包装与引用归属，操作栏只注入一次。虚拟列表复用时重新确认推文标识 |
| `30-media-hook.js` | 主动点击交给原生层，自动滚动或自动播放请求不应唤起播放器 |
| `40-snapshot-hook.js` | 记录、查找和首屏就绪。区分有效响应与错误响应 |
| `50-anchor.js` | 保存推文锚点与相对位置。过滤锁定状态、浮层及非目标上下文 |

**会话隔离**　登录由 X 官方页面处理。X 登录 Cookie 不随公开链接传给解析站或媒体 CDN。解析站的独立请求上下文仅用于该站点。发布构建避免暴露 Web 检查和诊断入口。排障记录平台、构建号、路由类别、状态码和任务阶段，去掉账号、完整私有链接、凭据及响应正文。

## 3　导航、登录和快照

### 3.1　分清重置、刷新和返回

1. 推文和搜索分别持有网页上下文。搜索入口默认 `https://x.com/explore`，首页为 `https://x.com/home`。从设置进入 `/notifications` 使用单独的目标。
2. iOS 在 `BusinessWebTabView` 显示 `arrow.counterclockwise` 和「重置」，经 `RouterCoordinator` 切换搜索容器。鸿蒙使用 `search_reset.svg`，经 `AppRouter` 调用 `WebHost` 中的 `resetSearch`。Android 使用 `ic_reset` 和 `Browser.reset()`。
3. 重置时结束此次回放，撤销待执行的定位、清除搜索位置并直接加载 Explore。旧文档离开时仍可能上报位置，需要忽略这一轮迟到消息。Android 同时递增 generation、移除延迟恢复、清除 pendingAnchor，避免重入。
4. 正常返回沿网页历史处理。首页刷新重新获取当前内容。搜索重置不清理其他标签、账号或下载记录。失败时保留重试入口。

### 3.2　鸿蒙启动和账号流程

冷启动优先检查首页实际 URL。历史通知外壳与首页上下文冲突时导航到 `/home`。启动、从后台恢复、上次处于通知页以及登录完成后返回目标要分开验证。空白页与登录页不能写成首页锚点。

未登录时，首页、搜索、通知、设置可进入 `https://x.com/i/flow/login`。`AppRouter` 为登录分配独立 ArkWeb 容器，排除业务脚本和业务桥。登录成功后根据原目标继续，取消时清理临时容器和轮询。

**已知限制**　「继续」已能进入账号确认步骤。邮箱路径在真机曾停留于「确认你的帐户」，「使用密码」可能无效或不可见。使用用户名重新开始时也曾出现临时限制。限制期间停止尝试，解除后再由账号所有者完成验证。不得将此路径写为已验证登录成功。

### 3.3　恢复和失效

- 分开记录账号、首页或探索上下文、查询及分页线索。识别 `HomeTimeline`、`HomeLatestTimeline`、`ExplorePage`、`SearchTimeline` 等支持的操作。接口错误响应不作为可用快照。
- iOS 与鸿蒙 1.1.0 修复了首屏覆盖后续页面的问题。按页合并并消除重复，定位依据是推文和可见位置。鸿蒙修正把 entryId 当作下一页游标的错误，保留恢复所需页面并在退后台时持久化。
- 弹窗、模态播放器、锁定页面和异类上下文的位置上报不能污染原记录。命中后等页面就绪再定位。缺页、过期、未登录或无锚点时允许联网加载。Android 使用独立的本地分页缓存和最近最少使用淘汰策略。
- 快照容量默认 200 MiB，可选 100、200、500。清理浏览快照时，不删除已保存媒体和未完成任务。验证时分别记录命中的操作与实际网络请求，禁止将一次命中推广为整页完全离线。

## 4　媒体解析与播放器

### 4.1　获取媒体与判重

原生端归一化公开推文链接。视频解析器访问 `twittervideodownloader.com`，提交公开链接并解析返回的媒体分组。按 `media_index` 区分视频，保留各自封面与 MP4 变体。质量选择看短边，竖屏视频不会因为长边较大被误判。图片使用 `pbs.twimg.com` 的原图地址，视频下载使用 `video.twimg.com`。解析失败、超时、无媒体和临时直链失效分别处理，释放进行中标志，允许用户重试。

| 客户端 | 判定逻辑 | 用户操作结果 |
| --- | --- | --- |
| iOS | `UnifiedMediaItem.makeDedupeKey` 组合 tweetId、类型、视频索引或图片键、画质。`RouterCoordinator.requestDownload` 每次重新过滤活动项，再统计候选项与完成键的交集 | 单项、选择器、视频及图片统一检查。重复数大于零时一次确认。取消保留选择，继续另存新文件 |
| HarmonyOS | `AppRouter.handleDownloadTapped` 先看同推文可继续任务、待保存情况，再按 tweetId 查已完成数 | 提示作用于链接。已下载数和 iOS 当前选择的重复数可能不同 |
| Android | `MediaItem.key()` 的视频键包含推文、视频索引和画质，图片键包含推文和图片路径。`MediaActions` 处理入队与确认 | 阻止相同活动项重复提交，允许确认后保留旧文件并下载副本 |

**回归样本**　同一条推文中视频 A 的 1080p 已完成，720p 正在排队，图片 B 已完成。iOS 勾选 A 的 1080p 与 B 应提示 2 项。取消后选择不丢失。切到 A 的 720p 后排除活动项，只剩 B 需要确认。鸿蒙检查该推文的已有任务优先级。

### 4.2　播放状态和手势

| 条件 | 处理 |
| --- | --- |
| 开始播放或重新显示控制栏 | 手机默认竖屏。用户手动旋转，不根据媒体宽高比切换窗口。约 3.5 秒无操作后隐藏控制栏 |
| 隐藏时点画面 | 保留覆盖画面的点击接收层。iOS 和 Android 将同一组连续点击归入唤起操作，阻止这组点击触发跳转 |
| 已显示时新一组双击 | iOS 与 Android 根据左右区域执行 −10 秒或 +10 秒，约束在可播放时间内 |
| 暂停、失败、拖动和关闭 | 管理隐藏计时器，避免旧计时器在操作中隐藏控制栏。退出时清理播放器并恢复窗口 |
| 播放器下载 | 针对当前视频和清晰度显式发起，普通入队的默认暂停不阻止此操作，仍检查重复和网络策略 |

iOS 使用 MobileVLCKit，全屏模态播放，图片视图在布局变化后重新居中。鸿蒙使用 CcPlayer 1.1.2、IjkPlayer 2.0.13 和 XComponent，模拟器采用软件解码路径，真机使用硬件解码路径，切换视频时保持手动方向和稳定的播放标识。Android 使用 LibVLC 3.6.5，提供倍速、静音、画质切换、图片缩放与切换。触摸探索期间停止自动隐藏。

## 5　下载调度、持久化与导出

### 5.1　列表筛选与状态转换

普通入队默认 `autoDownload=false`，初始暂停。只有新建普通任务读取此设置。显式开始和播放器内下载独立处理。默认并发 2，可选 1 至 4。列表角标与「正在下载」取自同一批任务。「保存失败」即使达到 100% 也未完成导出。

| 语义 | iOS 与鸿蒙 | Android | 顶部操作 |
| --- | --- | --- | --- |
| 需恢复或重新传输 | `paused`、`failed` 且 `pendingSave=false` | `PAUSED`、`FAILED` | 开始下载 |
| 已调度 | `queued`、`preparing`、`downloading` | `QUEUED`、`RUNNING` | 全部暂停 |
| 等待网络 | `waitingWifi` | `WIFI` | 不改变，由网络条件控制 |
| 等待授权或重新保存 | `pendingAuth` 或 `pendingSave=true` | `SAVE_FAILED` | 仅从保存入口重试 |
| 导出中 | `saving` | `SAVING` | 跳过 |
| 已导出 | `completed` | `DONE` | 进入已下载 |

**操作顺序**　列表渲染时根据当前分段判断按钮可见性。点击时从调度器读取可操作 ID。若开启仅 Wi-Fi 且当前使用移动网络，批量开始只确认一次。取消不改状态。提交时再检查任务存在且仍可执行，跳过已删除、完成或已启动的记录，防止等待弹窗期间的竞态。管理模式只处理所选集合。

- iOS 以 `canStartFromList` 和 `canPause` 判断。列表过滤比单项 `canResumeOrRetry` 更严格。`DownloadScheduler` 负责暂停、恢复和分配并发槽。
- 鸿蒙在 `core/TaskDisplay.ets` 定义 `taskCanStartFromList` 及 `taskCanPause`。`DownloadsView` 渲染时使用列表快照，点击时复查调度器。`resumeWithWifiCheck` 处理网络确认。
- Android 通过 `Job.State.canStart()`、`canPause()` 过滤。`XdlApplication` 持有应用级队列，`MainActivity` 随前后台注册和移除监听。`TransferService` 使用 dataSync 前台服务，受系统后台限制。

### 5.2　传输和进度

| 输入与风险 | 实现行为及回归条件 |
| --- | --- |
| 本地已有 `.part` | 续传偏移以实际文件长度为准。快速暂停再恢复后，迟到的旧回调不能覆盖新一轮状态 |
| HTTP 206 | 校验 Content-Range 起点和请求偏移。完整大小取斜杠后的总数，不能把单块 Content-Length 当文件大小。偏移不符时禁止错误拼接 |
| HTTP 200 | 服务端忽略 Range，清空旧内容并从零写入完整响应 |
| Android 403、416 | 视频直链过期时尝试重新解析对应变体。416 只有在非空本地长度与 `bytes */N` 总长匹配时才可按下载完成处理，否则重新获取 |
| 鸿蒙分块 | 每段最多 2 MiB，分块写入并更新进度。重连等待与保存失败分开显示。未知长度不能覆盖已知的有效总长 |
| iOS 速度 | `TransferEngine` 按至少 0.8 秒窗口采样，UI 更新间隔 0.5 秒，数据库进度写入间隔 1 秒。两次有效采样之间复用上次速度，避免每次界面更新归零 |
| 三端卡片 | 首行标识媒体和画质，其下显示「已下载 / 总大小 · 速度」，百分比独立放在进度条右侧。暂停或完成不沿用下载中的速率 |

### 5.3　保存与恢复

| 平台 | 落盘与恢复 | 异常处理 |
| --- | --- | --- |
| iOS | SQLite 记录和 `Application Support/Downloads/.partial` 临时文件，PhotoKit 导出至 `x download` | 导出成功后若数据库写入失败，保留临时文件。删除原件需尊重系统确认结果 |
| 鸿蒙 | RDB 记录，`download_partial` 存放未完成文件。优先写入所选位置的 `X download` | 子目录不可用时使用获准目录。仅会话授权、授权失效或沙箱降级须提示。后台不弹系统目录选择器 |
| Android | 私有 SharedPreferences 的 `transfers` 存任务 JSON，`.part` 保存数据。MediaStore 写入 `Movies/x download` 或 `Pictures/x download` | 进程恢复时 RUNNING 转 QUEUED，SAVING 转 SAVE_FAILED。`retrySave` 使用本地完整文件，按保存 URI 查看本地内容。默认删除记录保留文件 |

**恢复验收**　先暂停并记录实际文件长度，再恢复至完成，比较同一受控样本的文件校验值。模拟保存失败后断网执行重新保存，确认不再请求 CDN。清理快照后核对下载记录、相册原件和未完成文件仍存在。

## 6　Android 64 位版本与 19 项检查修复

使用 JDK 17、Gradle 8.9、Android Gradle Plugin 8.7.3、SDK 35。界面使用 Android Views，网页依赖 AndroidX WebKit 1.12.1，解析使用 jsoup 1.18.3。只打包 `arm64-v8a` 和 `x86_64`。应用自适应图标使用蓝底 X 与向下箭头，支持系统单色主题。`main/docs/branding/xdl-icon.png` 为项目页展示图，工程资源位于 Android 分支。

| 类别 | 数量 | 变更及回归检查 |
| --- | ---: | --- |
| WebView 能力 | 3 | Browser 调用可选特性前查询 WebViewFeature，覆盖不支持相应能力的内核 |
| 应用生命周期 | 1 | 应用持有唯一队列，界面在 onStart / onStop 订阅和解除监听，避免持有销毁的 Activity |
| 备份策略 | 1 | Manifest 与 `res/xml/data_extraction_rules.xml` 明确备份及设备迁移排除项 |
| 方向与大屏 | 3 | 紧凑手机窗口默认竖屏，最小宽度达到 600 dp 的大屏及多窗口适配系统，退出播放恢复方向 |
| 无障碍点击 | 1 | Viewer 支持 performClick 和焦点，触摸探索时保留可用控件 |
| 桌面图标 | 2 | `res/mipmap-anydpi/ic_launcher.xml` 组合前景、背景及 monochrome，适配不同桌面遮罩 |
| 字符串资源 | 8 | 将界面拼接文本移入可格式化资源，检查画质、数量和进度文案 |
| 合计 | **19** | Debug、Preview、Compat、Release 四种 Lint 报告均为 0 错误、0 警告。Java 编译器的弃用提示单独看待 |

## 7　构建、验证和交付

在对应工程分支根目录操作。`main` 仅存资料。以下记录来自对应发布构建，文档校验和 HTML 场景测试不增加客户端通过数。

### iOS

先拉取 Git LFS 中的 MobileVLCKit。按已安装的模拟器型号选择 destination。

```sh
git lfs pull
xcodebuild test -project XMediaDownloader.xcodeproj -scheme XMediaDownloader \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

`XMediaDownloaderTests/XMediaDownloaderTests.swift` 与 `XDLRuntimeIntegrationTests.swift` 共记录 29 项通过。重点复核重置目标、播放器隐藏恢复、重复下载、队列过滤与速度布局。发布的是未签名 IPA。

### HarmonyOS

在 DevEco Studio 打开鸿蒙分支工程根目录，执行依赖同步，选择 API 12 及以上模拟器运行 `entry/src/ohosTest/ets/test/CoreLogic.test.ets` 所在的测试套件。记录 14 项通过。重点复核通知冷启动、独立登录、重置后的旧锚点、字节范围和队列可操作条件。发布的是未签名 HAP。真机登录阻塞不计为通过。

### Android

```sh
./gradlew test lintDebug lintPreview lintCompat lintRelease
./gradlew assembleCompat assemblePreview assembleRelease
```

`app/src/test/java/com/personal/xdl/CoreTest.java` 记录 6 项通过。发布的 Compat 仅含 ARM64 库，沿用 Preview 调试证书，包含 v1、v2、v3 签名。已在 Android 15 ARM64 模拟器验证全新安装、覆盖安装和启动，卓易通仍需真机验证。Preview 另含 x86_64 库，Release 输出供自行签名的 APK。ARM64 Android 15 模拟器已有本地网页、媒体播放、重复确认、暂停续传与文件校验、后台、窗口及手势检查。真机、真实账号、x86_64 运行和不同厂商的后台管理仍需独立验证。

### 发布复查

1. 读取包内版本和支持架构，检查签名类型。Android 的 12 位构建标识不能填入系统的整数 versionCode。
2. 将发布页文件名和 SHA-256 与 [安装指南](../05-安装包与发布产物/README.md) 逐项比对。重新签名会改变校验值，先核对再签名。
3. 检查 [产品验收](../01-需求与原型/PRD-X媒体浏览器与下载器-v1.1.1.md) 的 NAV、ACC、MED、VID 和 DL 路径。记录平台、系统版本、构建号、步骤和可见结果。
4. 版本迭代时同步修改需求、交互原型、解决方案源稿及 Word 和 HTML、技术文档、安装清单和项目页。保留旧提交映射以及未完成验证项。
