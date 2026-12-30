# X 媒体浏览器与下载器 — HarmonyOS 端（`harmony` 分支）

![HarmonyOS](https://img.shields.io/badge/HarmonyOS%20NEXT-API%2012%2B-red) ![ArkTS](https://img.shields.io/badge/语言-ArkTS%20Stage-orange) ![Tested](https://img.shields.io/badge/真机验证-HarmonyOS%207%20%2F%20API%2026-brightgreen)

本分支为 **HarmonyOS 端独立工程分支**，分支根目录就是完整的 DevEco Studio 工程（`oh-package.json5`、`build-profile.json5`、`entry/`、`AppScope/`）。当前版本为 **1.1.2（202612300948）**，工程资源 `rawfile/scripts/` 已内置最新 Web 注入脚本，拉取即可用 DevEco Studio 同步编译。

## 分支导航
- 研发资料与各平台总览：[`main` 主分支](https://github.com/qqhaodong/XDL/tree/main)
- iOS 独立工程：[`ios` 分支](https://github.com/qqhaodong/XDL/tree/ios)
- HarmonyOS 独立工程：[`harmony` 分支](https://github.com/qqhaodong/XDL/tree/harmony)（当前）
- Android 独立工程及 64 位测试版说明见 [`android` 分支](https://github.com/qqhaodong/XDL/tree/android)

## 演示与真机截图

<video src="https://raw.githubusercontent.com/qqhaodong/XDL/harmony/docs/videos/xdl-harmony-demo.mp4" controls width="800"></video>

| 原生播放器 Iconfont 返回与控制栏 | 设置页（下载策略、清晰度与目录） |
| --- | --- |
| ![播放器](docs/screenshots/harmony-player-controls.jpg) | ![设置](docs/screenshots/harmony-settings.jpg) |

## 技术栈与核心实现
- **工程基线**：API 12（`apiCompatibleVersion = 12`），已在华为 `LMR-AL10`（HarmonyOS 7.0 / API 26）真机完成全链路测试。
- **登录与验证** 未登录时，推文和搜索页显示登录入口。从推文、搜索、通知或设置发起登录，都会在独立的 ArkWeb 页面打开 [X 官方登录页](https://x.com/i/flow/login)。该页面不注入业务脚本或原生桥接。若使用邮箱后卡在「确认你的帐户」，可以点「重新开始」，尝试用 [X 用户名](https://help.x.com/en/managing-your-account/change-x-handle) 登录。按 X 的提示完成所需验证后，应用会回到对应页面。
- **常驻网页与脚本注入** 登录后，ArkWeb 常驻 `home` 与 `search` 双业务 Web 槽（`Stack` + `Visibility` 切换不重建 WebView，切 Tab 不重载），`javaScriptOnDocumentStart` 注入 7 个脚本（`entry/src/main/resources/rawfile/scripts/`），源脚本同时放在 `shared/scripts/` 便于对照。
- **内置进程内解析**：`ParseEngine` 原生直连公开解析站三步解析获取高清 MP4 与图片直链；无自建后台、无 API Key；Cookie 绝不发给解析站。
- **原生第三方播放器**：`@seagazer/ccplayer` + `@ohos/ijkplayer`（`XComponent` 原生渲染面）：
  - Iconfont 左箭头矢量返回按钮、蓝色 `↓ 下载` 按钮下载当前视频（不打断播放、内部气泡提示）；
  - 默认竖屏并由用户手动切换方向；播放中控制栏 3.5 秒自动隐藏，单击画面切换显隐；底栏无白边贴底；
  - 防弹关闭流程（幂等标记 + 30/200/600ms 多重兜底移除定时器 + 独立异常隔离），关闭后恢复竖屏。
- **搜索** 右上角的「重置」会退出快照回放并回到 X 探索页顶部。
- **下载队列、HUD 与列表**
  - 媒体加入队列后会查询总大小，暂停任务保持暂停。查询遵守「仅 Wi-Fi 下载」，服务器未提供可靠长度时显示「未知」。
  - 「同时下载任务数」可选 1～5，默认 2。新增「单任务下载线程数」，默认「智能分配」，可手动选择 1、2、4 或 8 线程。
  - 智能模式按文件大小分配并发请求。小于 2 MiB 用 1 路，2 至不足 10 MiB 用 2 路，10 至不足 50 MiB 用 4 路，50 MiB 起用 8 路。所有任务合计最多 32 路，不支持分片时回退到单路下载。
  - 在「正在下载」页点「开始下载」，一次恢复已暂停和下载失败的任务。点「全部暂停」可暂停下载中、准备中和排队中的任务并保留进度。速度显示在总大小后面。
  - 点击下载弹出非阻塞 **HUD 加载浮层**（内外两层 `hitTestBehavior(HitTestMode.None)`），入队即消失、超时自动消失（含 12s 硬超时兜底），随后弹出与 iOS 一致的提示：`已加入队列（暂停中），可在下载页手动开始`（带 `去下载`）。
  - 再次点击已有暂停/失败任务的链接会立即恢复断点续传；已完成链接再次下载弹出「**该媒体已下载过**」二次确认框，「继续下载」则重命名再下一份、不覆盖原文件。
  - 下载时先用 256 KiB 分片确认服务器支持 Range，再并行读取最多 1 MiB 的分片。按顺序写入临时文件，暂停后从连续数据的末尾续传。分片请求中断时按 2、4、8、15 秒逐步延长重试间隔。
  - 「正在下载 / 已下载」分段使用 `@State` 快照驱动（`segUi`/`activeListUi`/`completedListUi`），列表切换互不混合；底部 Tab 角标与列表数量读同一快照严格一致；卡片每 0.5s 刷新字节和实时速度。
  - 数据库状态写采用同步 `executeSync` 后立即同步可读，彻底解决「异步写未落库、同步读读到旧状态导致任务卡 `queued:0`」的竞态。
- **安全与续传修复**：桥接来源使用 ArkWeb 实际调用帧 URL 校验，URL authority 由标准 URL 解析，外站与跨源弹窗不会获得业务桥接权限；生产构建关闭 Web Inspector，网页桥接不暴露诊断日志与签名下载直链。Range 分块正确处理未知总长度和服务器忽略 Range 的 200 响应。
- **本地快照冷启动回放**：
  - 覆盖 `HomeTimeline`、新版 Explore 的 `genericTimelineQuery` / `explorePageQuery` 及 `api.x.com/graphql/` 路径。
  - 冷启动在 `EntryAbility.onCreate`（Web 组件绑定前）清理沙箱内历史 `Service Worker` 目录并拒绝后续 `register`（保留真实非空 `navigator.serviceWorker` 容器），防止旧 `sw.js` 劫持导航导致文档开始脚本不注入。
  - 冷启动直接打开 `/home`，即使旧版保存的首页地址是 `/notifications`。通知从独立入口打开。应用仍会尝试回放本地时间线快照并恢复滚动位置，X 首屏可能包含网络加载的数据。手动点「刷新」可退出快照回放。
- **目录授权与静默降级**：声明 `ohos.permission.FILE_ACCESS_PERSIST`（normal 级 `system_grant` 权限）；遵循华为系统限制（`Download` 根目录/子目录系统返回 `PERSISTENCE_FORBIDDEN` 不支持跨重启持久化），在设置中如实标注「会话授权」，后台下载完成自动静默写入用户目录或应用内导出目录，绝不擅自弹出全屏系统目录选择器遮挡播放器或菜单。

## 目录结构（分支根目录即工程）

```text
├── AppScope/                  # 应用全局配置（bundleName 配置见 AppScope/app.json5）
├── entry/
│   ├── build-profile.json5
│   ├── oh-package.json5       # 原生依赖：@seagazer/ccplayer 1.1.2、@ohos/ijkplayer 2.0.13
│   └── src/main/
│       ├── module.json5       # 权限声明：INTERNET / GET_NETWORK_INFO / FILE_ACCESS_PERSIST
│       ├── ets/               # ArkTS 源码
│       │   ├── entryability/  # EntryAbility（冷启动清理 SW 目录、窗口初始化）
│       │   ├── pages/         # Index 主框架与底部 Iconfont Tab、HUD/弹窗 @State 覆盖层
│       │   ├── features/      # AppRouter、下载列表 DownloadsView、设置 SettingsView、子页
│       │   ├── player/        # PlayerPage（CcPlayer+Ijk）、HybridPlayerEngine、PlayerSessionModel
│       │   ├── parse/         # ParseEngine 内置解析、ParseHTMLParser、MediaAssembler
│       │   ├── download/      # DownloadScheduler、TransferEngine（Range 分块）、StorageExporter
│       │   ├── persistence/   # RdbDatabase（同步读写一致）、DownloadDao、SettingsStore、Cookie 加密分片库
│       │   ├── snapshot/      # SnapshotStore（RDB 索引 + 分片文件 + LRU）
│       │   ├── web/           # WebHost、BridgeGateway（调用帧 Origin 校验与参数校验）、ScriptLoader
│       │   └── diagnostics/   # DiagnosticsKit 诊断日志
│       └── resources/
│           ├── base/media/    # Iconfont 矢量 SVG 图标（tab_* 与 player_back）
│           └── rawfile/       # 内置同步后的 7 个 Web 脚本与 db-schema-v1.sql
├── hvigor/                    # hvigor 构建配置
├── build-profile.json5
├── hvigorfile.ts
├── oh-package.json5
└── shared/                    # 共享脚本与规范源文件副本（方便在双端分支间对照）
```

## 未签名鸿蒙客户端下载

可直接从 Release 下载未签名 HAP（用你自己的调试证书签名后安装）：[`XMediaDownloader-HarmonyOS-unsigned-latest.hap`](https://github.com/qqhaodong/XDL/releases/download/v1.1.2/XMediaDownloader-HarmonyOS-unsigned-latest.hap)。

## 构建与侧载安装

### 方式 1：DevEco Studio（推荐）
1. 用 **DevEco Studio 5.x / 6.x（API 12+ SDK）** 打开本分支根目录（本工程克隆目录名无中文限制，若在本地工作区编译遇到 hvigor 中文路径限制，请放在纯英文路径下）。
2. 等待 DevEco 自动执行 **ohpm install** 拉取依赖：
   - `@seagazer/ccplayer`（`1.1.2`）
   - `@ohos/ijkplayer`（`2.0.13`）
   也可手动在工程根目录执行 DevEco 自带的 `ohpm install`。
3. 在 **File → Project Structure → Signing Configs** 勾选自动签名（或配置你自己的调试 `.p12` + `.p7b`），用 USB/无线 HDC 连接华为手机点击 **Run** 安装。

### 方式 2：命令行构建 + HDC 侧载
```bash
# 1. 同步依赖
ohpm install

# 2. 使用 DevEco 自带 hvigor 编译未签名包（工程路径请勿包含中文）
DEVECO_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk \
NODE_HOME=/Applications/DevEco-Studio.app/Contents/tools/node \
/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw \
  --mode module -p product=default assembleHap --no-daemon

# 3. 使用你自己的调试证书与 profile 签名后（或直接用 DevEco 签好的包）侧载到已连接设备
hdc install -r entry/build/default/outputs/default/<你的已签名hap>.hap
```

> 包名说明：`AppScope/app.json5` 中默认 `bundleName` 为 `com.personal.xdlbrowser`。本测试包使用为此包名单独申请的调试 Profile 侧载，不占用、不覆盖手机其他应用的数据；若在你自己的华为设备上侧载，请用你自己的开发者账号为该 bundleName 生成调试描述文件并在 DevEco 中签名。

## 调试与诊断
- 生产构建关闭 ArkWeb 远程调试，网页 JS bridge 不再暴露诊断日志或活动下载直链。
- 诊断日志仍可通过 App 内诊断页面导出。

## 隐私与第三方声明
- 本工程不搭建、不连接任何自建后台；X 会话 Cookie 仅保存在 WebView 与加密存储中，不发送给解析站与 CDN。
- 依赖组件版权与许可证归原作者所有：`@seagazer/ccplayer`、`@ohos/ijkplayer`、Iconfont 矢量图标（请在使用时遵循相应图标作者授权说明）。
