> **历史设计 v1.0**　早期双端规格，部分设计已调整。请以 [当前三端版本](研发技术文档-X媒体浏览器与下载器-v1.1.1.md) 为准，覆盖 iOS 与鸿蒙 1.1.1（202612282054）及 Android 1.0.0（202612282056）。

# X 媒体浏览器与下载器（iOS / HarmonyOS NEXT）总体研发技术文档

| 项目 | 内容 |
| --- | --- |
| 文档名称 | X 媒体浏览器与下载器 · 总体研发技术方案与技术规格说明书（Technical Design & System Specification） |
| 文档版本 | **v1.0（总体技术定稿版）** |
| 日期 | 2026-12-25 |
| 需求基线 | `PRD-X媒体浏览器与下载器-v1.0.md`（**D1–D8、O1–O6 全部已定稿**，共 14 项关键决策，验收用例 **AC-01～AC-37**） |
| 交互基线 | `X媒体下载浏览器_交互原型_v1.0.html`（原型 v1.1，70 个页面/状态/弹窗节点，含 O6 自动横竖屏与第三方播放器标识） |
| 后端基线 | `twitter-video-api`（FastAPI v1.0.0，`main.py` 210 行、`client.py`、`docs/api.md`、`docs/development.md`、`docs/openapi.json`、`deploy/nginx-twitter-video-api.conf`） |
| 目标平台 | **iOS 16.0+**（Swift 5.9+ / SwiftUI + UIKit 混编，个人签名侧载）＋ **HarmonyOS NEXT（HarmonyOS 5.0+ / API 12+）**（ArkTS / ArkUI / ArkWeb / Stage 模型，开发者调试签名安装；**不含鸿蒙 4.x 安卓包**） |
| 分发方式 | **个人侧载自用**（O1：不上公开 App Store，不公开分发安装包；固定 Bundle ID 覆盖续签） |
| 读者对象 | iOS 开发、HarmonyOS NEXT 开发、后端开发、测试工程师（QA）、产品与项目负责人 |

> **阅读约定**
> - 文中所有规则以 PRD v1.0 定稿与本文档为准；若后续与 PRD 修订版冲突，按最新 PRD 版本号与变更记录对齐。
> - 代码示例用于明确接口契约、状态机与关键算法（非伪代码占位，但需各端按工程规范补齐 import 与异常分支），平台 API 签名以目标 SDK（iOS 16 SDK / HarmonyOS API 12 SDK）声明为准。
> - 标记约定沿用 PRD：**【已确认】**＝D1–D8 / O1–O6 不可擅改的决策；**【P1】**＝已纳入设计但优先级为 P1、不阻塞首期核心验收的增强项（O4 两个按钮及设置页若干偏好项）。

---

## 目录

1. [技术目标、范围与十条工程红线](#1-技术目标范围与十条工程红线)
2. [总体系统架构与工程结构](#2-总体系统架构与工程结构)
3. [应用外壳、容器生命周期、路由与统一返回栈](#3-应用外壳容器生命周期路由与统一返回栈)
4. [账号登录、Cookie 持久化与单账号会话安全（D7）](#4-账号登录cookie-持久化与单账号会话安全d7)
5. [Web 容器与页面注入工程（去底栏、下载按钮、媒体拦截、外链）](#5-web-容器与页面注入工程去底栏下载按钮媒体拦截外链)
6. [D8 状态保活与冷启动接口快照录制回放引擎（S1 核心）](#6-d8-状态保活与冷启动接口快照录制回放引擎s1-核心)
7. [媒体解析、统一媒体模型与错误处理（D2、O3、O5）](#7-媒体解析统一媒体模型与错误处理d2o3o5)
8. [下载引擎、队列调度与两阶段存储导出（D1、D5、D6）](#8-下载引擎队列调度与两阶段存储导出d1d5d6)
9. [第三方视频播放器与 O6 自动横竖屏（P-09、AC-36/37）](#9-第三方视频播放器与-o6-自动横竖屏p-09ac-3637)
10. [原生图片查看器（P-10）与下载/设置页工程实现](#10-原生图片查看器p-10与下载设置页工程实现)
11. [本地数据层与数据库设计（SQLite / RDB DDL）](#11-本地数据层与数据库设计sqlite--rdb-ddl)
12. [后端接口对接规格与最小改造实施方案](#12-后端接口对接规格与最小改造实施方案)
13. [安全、隐私与许可证合规设计](#13-安全隐私与许可证合规设计)
14. [性能优化、内存治理、可观测性与功耗（NFR）](#14-性能优化内存治理可观测性与功耗nfr)
15. [测试策略、Mock 契约与 AC-01～AC-37 全量验收映射](#15-测试策略mock-契约与-ac-01ac-37-全量验收映射)
16. [构建、个人侧载签名续期与部署运维（O1）](#16-构建个人侧载签名续期与部署运维o1)
17. [P0 预研门禁（S1–S4）、里程碑排期与交付 DoD](#17-p0-预研门禁s1s4里程碑排期与交付-dod)
18. [附录：决策映射、常量总表与源码索引](#18-附录决策映射常量总表与源码索引)

---

## 1. 技术目标、范围与十条工程红线

### 1.1 一句话技术目标

用 **「原生外壳 + 双常驻保活 WebView（WKWebView / ArkWeb）+ 接口级快照回放 + 原生两阶段断点下载引擎 + 第三方原生播放器（MobileVLCKit / CcPlayer+Ijk）」**，在不自建内容后端、不上传用户 Cookie、不打断 X 网页浏览的前提下，补齐 X 网页版缺失的高清媒体下载、离线本地播放与无感保活体验。

### 1.2 范围边界（与 PRD §1.2 / §1.3 对齐）

| 范围内（v1 交付） | 非目标（v1 严禁越界开发） |
| --- | --- |
| 底部固定 4 Tab：推文、搜索、下载、设置（顺序不可变） | 通用地址栏编辑、多标签并行窗口、搜索引擎主页 |
| X 网页容器：`x.com/home`、`x.com/explore`、通知 `x.com/notifications` | 多账号同时在线（单账号覆盖槽位，退出后可换号） |
| 单账号 Cookie 本地加密持久化、冷启动自动恢复、登录后回目标页 | 绕过私密/受保护账号权限、破解付费或地区限制、Spaces 语音流下载 |
| 下载按钮注入、纯图端内提取、含视频调 `/api/parse`、M-01 多媒体选择默认全选 | 页面加载/滚动时预解析视频（严禁偷跑流量与触发上游限流） |
| 两阶段下载（沙箱 `.part` → iOS 相簿 `x download` / 鸿蒙 `Download/<包名>/X download`）、断点续传 | 服务端存储用户媒体文件、App 把 X Cookie/密码传给解析服务 |
| 第三方播放器（O6 自动横竖屏）与原生图片查看器，一键关闭零刷新 | 使用网页 `<video>` 或 X 自带播放器作为正片播放方案 |
| 正在下载/已下载、单条与批量操作（全部二次确认）、设置页 15 项与签名提醒 | 后台定时自动刷时间线、批量抓取博主全部历史推文 |

### 1.3 十条工程红线（Code Review 必查项）

1. **【D8 保活红线】** 切底部 Tab、详情返回、关闭播放器/图片查看器，**严禁**对业务 WebView 调用 `reload()` / `reloadFromOrigin()` / 重新 `loadUrl(根URL)` / 销毁重建 WebView；返回二级页只能走 `goBack()` / `history.back()`。
2. **【O6 播放器红线】** 所有视频/MP4 动图正片**一律**由 MobileVLCKit（iOS）或 CcPlayer+Ijk（鸿蒙）渲染，禁止网页 `<video>` 内联正片播放、`requestFullscreen` / `webkitEnterFullscreen` 网页全屏；播放器任何方向下点 ✕ 或系统返回**一次直接关闭整个播放器并恢复竖屏原列表**，且绝不触碰下方 WebView。
3. **【D2 解析分工红线】** `videoDomCount == 0` 的纯图片推文**禁止调用** `/api/parse`（上游必然返回 `422 no_video`）；图片在端内从 DOM 提取 `pbs.twimg.com` 原图直链。
4. **【media_index 红线】** 多视频最高清必须按 `media_index`（1 起，**只数视频**）分组取该组 `is_best == true`（或面积最大兜底）；**严禁**直接用顶层 `best` 作为所有视频或第 2 个视频的片源。顶层 `best` 永远只是第 1 个视频的最高清。
5. **【CDN Header 红线】** 请求 `video.twimg.com` 与 `pbs.twimg.com` 时**只带常规 `User-Agent` 和 `Accept: */*`**，**绝不携带跨站 `Referer`**（不带 `x.com`，也不带 `twittervideodownloader.com`），否则 CDN 返回 403 或断流。
6. **【D6 立即下载开关红线】** 「是否立即下载」`autoDownload` **默认 false**，**只在新任务入队那一刻**读取一次决定初始状态；运行期切换开关**绝不修改**任何存量任务的状态。手动「继续 / 重试 / 批量下载」永远立即进入调度，不受该开关限制。
7. **【Range 续传红线】** 续传请求带 `Range: bytes=<localBytes>-`；响应为 `206` 时必须校验 `Content-Range` 的 `start == localBytes` 后追加写；若响应为 `200`（服务端忽略 Range）**必须先清空/截断本地 `.part` 文件**再从头写入，严禁追加到半文件尾部导致文件损坏。`206` 总大小取 `Content-Range` 分母而非 `Content-Length`。
8. **【Cookie 安全红线】** `auth_token`、`ct0` 等 X 会话 Cookie 只存在于 WebView Cookie 存储与本机加密凭据库（Keychain / Asset Store），**绝不发送给 `/api/parse`、`/api/download`**，不写入明文日志，不写入快照索引明文；退出登录必须物理清除快照（防串号看到上一账号私密时间线）。
9. **【保存位置大小写与原子迁移红线】** iOS 相簿名精确为 **`x download`（小写 x）**；鸿蒙目标子目录精确为 **`X download`（大写 X）**，父目录为 `Download/<包名>/`（若系统限制建子目录则按 D1 降级并如实展示路径）。只有**字节 100% 且成功导出到目标位置**才事务迁移到「已下载」；导出未成功只标 `pendingAuth` / 保存失败，保留沙箱完整文件**不重下网络流量**。
10. **【个人侧载与桥安全红线】** 固定 Bundle ID 覆盖续签（提示用户**切勿先卸载**）；公网后端只走 HTTPS，ATS 仅开 `NSAllowsLocalNetworking=true` 供局域网调试而**不开**全局 `NSAllowsArbitraryLoads`；JSBridge 只对可信 `x.com` / `twitter.com` 域开放且校验参数，非 X 外部网页（P-08）**禁止**调用下载/删除等原生能力。

---

## 2. 总体系统架构与工程结构

### 2.1 三端系统拓扑与网络链路

系统由 **iOS App**、**HarmonyOS NEXT App**、**自部署解析后端（既有 `twitter-video-api` 最小改造）** 三部分组成。注意：**媒体文件字节默认不经过后端服务器**（D5 直连 CDN），后端只承担「把推文 URL 解析成视频 CDN 直链与元数据」的轻计算角色。

```mermaid
flowchart LR
    subgraph Client["手机端（iOS 16+ / HarmonyOS NEXT API 12+）"]
        direction TB
        NativeUI["原生外壳与原生页面<br/>4 Tab / 下载管理 / 设置 / 弹窗"]
        Player["第三方播放器 PlayerKit<br/>MobileVLCKit · CcPlayer+Ijk"]
        Viewer["原生图片查看器 P-10"]
        DL["原生下载引擎与导出器<br/>DownloadScheduler + Exporter"]
        WebHome["业务 WebView 1 · 推文<br/>x.com/home（常驻保活）"]
        WebSearch["业务 WebView 2 · 搜索<br/>x.com/explore（常驻保活）"]
        WebAux["临时 Web 容器<br/>P-05 登录 / P-07 通知 / P-08 外链（用后即毁）"]
        Bridge["JSBridge 网关 + 注入脚本包<br/>CSS / DOM / MediaHook / Snapshot"]
        Store[("本地持久层<br/>SQLite/RDB · 加密快照库 · Keychain/Asset Store")]
        Player --> Store
        DL --> Store
        NativeUI --> DL
        NativeUI --> Player
        NativeUI --> Viewer
        WebHome --- Bridge
        WebSearch --- Bridge
        Bridge --> DL
        Bridge --> Player
        Bridge --> Viewer
        Bridge --> Store
    end

    subgraph Backend["自部署解析后端（HTTPS · 个人服务器）"]
        API["FastAPI · main.py<br/>/api/health · /api/parse · /api/download(兜底)"]
        Cache["内存 TTL 缓存 5min + 会话池"]
        API --> Cache
    end

    subgraph External["外部第三方服务（不受我们控制）"]
        XWeb["X 网页与 GraphQL<br/>x.com / twitter.com / abs.twimg.com"]
        PBSDN["图片 CDN<br/>pbs.twimg.com"]
        VIDCDN["视频 CDN<br/>video.twimg.com"]
        TVD["上游解析站<br/>twittervideodownloader.com"]
    end

    WebHome & WebSearch & WebAux <-->|"HTTPS（携带 X Cookie，仅在 X 域内）"| XWeb
    WebHome & WebSearch -->|"页面内图片渲染"| PBSDN
    API <-->|"解析三步：csrf/gql → POST /download → HTML"| TVD
    DL -->|"POST /api/parse（只传 tweet URL + refresh，无 Cookie）<br/>Header 可选 X-API-Key"| API
    DL -->|"D5 主链路：GET MP4（Range，无 Referer）"| VIDCDN
    DL -->|"GET 原图 name=orig（无 Referer）"| PBSDN
    DL -.->|"仅直连持续失败时兜底 mode=proxy"| API
    API -.->|"proxy 模式服务端拉流"| VIDCDN
    Player -->|"在线播放 GET MP4（无 Referer）"| VIDCDN
    Viewer -->|"预览 name=large"| PBSDN
```

**链路安全与凭证流向核对表**：

| 请求发起方 → 目标 | 传输内容 | 携带凭证 | 是否允许 `Referer` | 失败主处理 |
| --- | --- | --- | --- | --- |
| 业务 WebView → `x.com` / `twitter.com` | 网页 HTML、JS Bundle、GraphQL `fetch/XHR` | **X Cookie**（`auth_token`、`ct0` 等）+ `ct0` 对应 `x-csrf-token`（由 X 前端自行生成） | 浏览器同源策略默认行为 | 401/403/跳登录页 → 标记 Cookie 失效 → P-05 |
| App 原生 `ParseClient` → 自部署后端 `/api/parse` | `{ "url": "https://x.com/.../status/...", "refresh": false/true }` | 仅可选 **`X-API-Key`**；**绝不带 X Cookie** | 原生请求不设置跨站 Referer | 4 分钟缓存 + 在途合并 + ≥1s 节流；按错误码重试 |
| App 原生下载器 / 播放器 → `video.twimg.com` | 视频 MP4 字节流（含 `Range: bytes=N-`） | 无 Cookie；自定义 Header 仅常规 UA、`Accept: */*` | **禁止跨站 Referer** | HTTP 403 → `refresh=true` 重取直链最多 2 次，从原偏移续传 |
| App 原生下载器 / 图片查看器 → `pbs.twimg.com` | 图片原图/预览图 | 无 Cookie；常规 UA、`Accept: */*` | **禁止跨站 Referer** | `orig` 404/403 → `4096x4096` → `large` 降级 |
| App 原生兜底 → `/api/download?mode=proxy` | 视频流代理转发 | `X-API-Key`（若后端开启） | 不设置跨站 Referer | 默认关闭；直连 `video.twimg.com` 持续失败才启用 |

### 2.2 客户端逻辑分层与模块职责

iOS（Swift）与 HarmonyOS（ArkTS）分别原生实现，但**领域模型、状态机、解析规则、文件名规则、方向判定函数与 SQL Schema 保持一致**，确保双端行为完全对齐、验收用例 AC-01～AC-37 一套口径。

| 逻辑模块（双端同名） | 核心职责 | 依赖方向（只允许向下依赖） | 关键实现位置（见对应章节） |
| --- | --- | --- | --- |
| `AppShell` / `RouterCoordinator` | 4 Tab 切换、原生推入页栈、模态/全屏层栈、统一返回优先级（§2.3） | → `SessionManager`、`WebContainerManager` | 第 3 章 |
| `SessionManager` / `CookieVault` | 登录态判定、`loginTarget` 目标恢复、Cookie 备份/回填/域同步、退出清理 | → 系统 Keychain / Asset Store、WebView Cookie API | 第 4 章 |
| `WebContainerManager` | 管理常驻 Home/Search 2 个 WebView 与临时 P-05/P-07/P-08 容器；WebContent 进程崩溃恢复 | → 系统 WebView、ScriptPack、`SnapshotStore` | 第 3、5、6 章 |
| `ScriptPack`（前端注入包） | `css-guard.js`（去底栏）、`tweet-dom.js`（下载按钮幂等注入）、`media-hook.js`（捕获拦截）、`snapshot-hook.js`（fetch/XHR 录制回放） | 在页面 JS 世界运行，通过 `BridgeGateway` 与原生通信 | 第 5、6 章 |
| `BridgeGateway` | JSBridge 消息信封编解码、来源域白名单校验、参数 Schema 校验、限流与分片组装 | → `MediaAssembler`、`PlayerKit`、`DownloadStore`、`SnapshotStore` | 第 5.5 节 |
| `SnapshotStore` | GraphQL 接口快照录制索引、游标提取、LRU 淘汰、回放查询、账号绑定校验 | → 加密关系数据库、加密文件目录、`SessionManager`（取当前 userId） | 第 6 章 |
| `ParseClient` / `ParseRateLimiter` / `ParseCache` | `/api/parse` 调用、双格式错误解析、在途合并、全局 ≥1s 限流、4 分钟本地缓存 | → 原生 HTTPS 网络栈（与 WebView 隔离，不带 Web Cookie） | 第 7 章 |
| `MediaAssembler` / `FileNamer` | `UnifiedMediaItem` 合并、O3 引用归属判定、`media_index` 分组选最高清、O5 命名 | → `ParseClient`、`DownloadStore`（查在队去重） | 第 7 章 |
| `DownloadScheduler` / `TransferEngine` | 任务状态机、D6 立即下载语义、并发槽调度、Wi-Fi/网络监听、Range 断点续传、403 重取直链 | → `ParseClient`（refresh）、`DownloadStore`、原生下载栈 | 第 8.1–8.4 节 |
| `StorageExporter` | 阶段 B 导出到 iOS `x download` 相簿 / 鸿蒙 `Download` 目录、删除原文件一致性、本地播放临时文件导出 | → PhotoKit / 鸿蒙 `DocumentViewPicker` + `fileIo` | 第 8.5–8.7 节 |
| `PlayerKit` | `PlayerSession` 状态机、O6 方向判定与首帧校正、第三方播放器封装、一键关闭 7 步序列 | → MobileVLCKit / CcPlayer+Ijk、`StorageExporter`（本地播放 URL）、`ParseClient` | 第 9 章 |
| `ImageViewerKit` | 图片序列、手势仲裁（缩放/平移/翻页/下滑关闭）、原图下载（P1） | → 原生分页容器、`MediaAssembler`、`DownloadScheduler` | 第 10.1 节 |
| `DownloadStore` | SQLite（iOS）/ 关系型数据库 RDB（鸿蒙）持久化、事务、队列去重、完成迁移 | → 系统数据库 API（建议 iOS 用 GRDB 或自封装 SQLite3；鸿蒙用 `@ohos.data.relationalStore`） | 第 11 章 |
| `SettingsStore` / `DiagnosticsKit` | `AppSettings` 读写、侧载到期解析与提醒、脱敏诊断日志环形缓冲（200 条）与导出 | → UserDefaults / Preferences、系统分享组件 | 第 10.3、14 章 |

### 2.3 推荐 Monorepo 代码仓库结构

```text
x-media-downloader/
├── docs/                            # PRD、本技术文档、原型 HTML、接口文档副本
├── shared/
│   ├── specs/                       # 跨端共享的机器可读契约
│   │   ├── bridge-methods.json      # JSBridge 方法名、参数 JSON Schema、错误码
│   │   ├── db-schema-v1.sql         # 数据库 DDL 基准（iOS SQLite 与 Harmony RDB 共用）
│   │   └── constants.json           # 目录名、TTL、超时、上限等常量基准（生成双端常量类）
│   └── fixtures/                    # 单测固件（两端共用同一批测试输入）
│       ├── tweets/                  # X 推文卡片 HTML fixture（纯图/单视频/多视频/混合/引用/推广/Spaces）
│       ├── parse-responses/         # /api/parse 200、422 no_video、422 detail、502 响应样本
│       └── graphql/                 # GraphQL 分页响应样本（含 bottom_cursor）
├── apps/
│   ├── ios/                         # Xcode 工程 XMediaDownloader.xcworkspace（SwiftUI + UIKit）
│   │   ├── XMediaDownloader/
│   │   │   ├── App/                 # App 入口、SceneDelegate/生命周期、方向控制入口
│   │   │   ├── Core/                # Domain 模型、状态机、FileNamer、OrientationPolicy、DDL 常量
│   │   │   ├── Session/             # SessionManager、KeychainCookieVault
│   │   │   ├── Web/                 # WebContainerManager、BridgeGateway、Resources/Scripts/*.js
│   │   │   ├── Snapshot/            # SnapshotStore、SnapshotRecorder/Replayer、LRU 清理
│   │   │   ├── Parse/               # ParseClient（URLSession 独立 session）、RateLimiter、ParseCache
│   │   │   ├── Download/            # DownloadScheduler、TransferEngine、StorageExporter（PhotoKit）
│   │   │   ├── Player/              # PlayerViewController、VLCPlayerEngine、OrientationController
│   │   │   ├── Viewer/              # ImageViewerViewController、ZoomCell、手势仲裁器
│   │   │   ├── Features/            # SwiftUI 页面：RootTabView、DownloadsView、SettingsView、Modals
│   │   │   ├── Persistence/         # GRDB/SQLite DatabaseManager、Migrations、DAOs
│   │   │   └── Diagnostics/         # 脱敏 Logger、mobileprovision 解析、健康检查
│   │   ├── XMediaDownloaderTests/   # XCTest 单元与契约测试
│   │   ├── XMediaDownloaderUITests/ # XCUITest E2E 验收用例
│   │   └── Podfile / Package.swift  # MobileVLCKit（动态 framework）、GRDB（可选）
│   └── harmony/                     # DevEco Studio 工程（ArkTS，Stage 模型，API 12+）
│       └── entry/src/main/
│           ├── ets/
│           │   ├── entryability/EntryAbility.ets
│           │   ├── pages/Index.ets  # 4 Tab 主壳（Tabs + 自定义导航栈）
│           │   ├── core/            # 与 iOS 对应的领域模型、FileNamer、OrientationPolicy
│           │   ├── session/         # SessionManager、AssetStoreCookieVault（HUKS）
│           │   ├── web/             # WebHost 组件、BridgeGateway、rawfile 脚本注入管理
│           │   ├── snapshot/        # SnapshotStore（RDB 索引 + 加密文件）
│           │   ├── parse/           # ParseClient（@ohos.net.http）、RateLimiter、ParseCache
│           │   ├── download/        # DownloadScheduler、TransferEngine、StorageExporter（Picker+fileIo）
│           │   ├── player/          # CcPlayer 封装、XComponent 控制层、方向控制（window.setPreferredOrientation）
│           │   ├── viewer/          # Swiper + Image 缩放矩阵手势查看器
│           │   ├── persistence/     # RdbStore 封装、SQL 迁移、DAO
│           │   └── diagnostics/
│           ├── resources/rawfile/scripts/  # css-guard.js / tweet-dom.js / media-hook.js / snapshot-hook.js
│           └── module.json5               # 权限声明（ohos.permission.INTERNET 等）
├── server/                          # 后端部署与最小改造分支（基线来自 twitter-video-api）
│   ├── main.py                      # 增加 media_items 响应、可选 X-API-Key 鉴权
│   ├── client.py                    # 基线不改业务逻辑，result_to_dict 增 media_items
│   ├── tests/                       # pytest 契约与鉴权单测
│   └── deploy/                      # Nginx HTTPS 配置、systemd、拨测脚本
└── scripts/                         # 常量/Schema 同步校验、CI 脚本、打包与签名校验脚本
```

> **跨端一致性工程做法**：`shared/specs/constants.json` 与 `db-schema-v1.sql` 作为唯一事实源，用一个小脚本（`scripts/gen_constants.py`）分别生成 Swift `AppConstants.swift` 与 ArkTS `AppConstants.ets`，避免「iOS 写小写 x 相簿、鸿蒙写错大小写」或两端超时/限流数值漂移。注入脚本 `*.js` 也放在共享目录，iOS Bundle 与鸿蒙 `resources/rawfile` 通过构建脚本同步拷贝，保证 DOM 注入行为两端一致。

---

## 3. 应用外壳、容器生命周期、路由与统一返回栈

### 3.1 容器层级与 WebView 生命周期预算

PRD §13 NFR 明确要求：常驻最多同时保活 **2 个重型业务 WebView（推文 Home、搜索 Search）**；通知页（P-07）与外部链接页（P-08）关闭后即销毁；登录页（P-05）为模态容器、关闭后即释放（Cookie 已写入共享数据存储，不依赖登录 WebView 常驻）。

```mermaid
flowchart TD
    subgraph NativeRoot["原生窗口根（全局锁定竖屏 portrait）"]
        subgraph MainShell["MainShell（4 Tab 主界面，常驻）"]
            PaneH["Tab 1 推文 Pane<br/>NativeTopBar + HomeWebViewContainer<br/>Root: x.com/home"]
            PaneS["Tab 2 搜索 Pane<br/>NativeTopBar + SearchWebViewContainer<br/>Root: x.com/explore"]
            PaneD["Tab 3 下载 Pane<br/>原生列表：正在下载 (N) / 已下载 (M)<br/>可选覆盖批量操作栏"]
            PaneT["Tab 4 设置 Pane<br/>原生分组列表 15 项"]
            BottomTabs["原生底部 4 Tab 栏<br/>下载角标 = 未完成任务数 N（>99 显示 99+）"]
        end

        subgraph Overlays["原生覆盖层 / 推入层（按栈叠加，互不重建下层）"]
            PushStack["原生导航推入栈 NavigationStack / NavPathStack<br/>P-07 通知 WebView（可销毁）<br/>P-08 外部链接只读 WebView（可销毁）<br/>设置二级页 / 许可证全文 / 续签说明"]
            ModalStack["原生模态栈<br/>P-05 登录 WebView 容器（独立栈，登录域隔离）"]
            SheetStack["原生底部 Sheet / Alert 弹窗栈<br/>M-01 媒体选择 · M-02 单删 · M-03 批操作<br/>M-04 退出 · M-05 清快照 · 权限引导 · 外链提示"]
            FullscreenStack["原生全屏媒体模态栈（最上层）<br/>P-09 第三方播放器（临时方向由 O6 决定）<br/>P-10 原生图片查看器（默认竖屏）"]
        end
    end

    MainShell --> PushStack
    MainShell --> ModalStack
    ModalStack --> SheetStack
    PushStack --> SheetStack
    MainShell --> FullscreenStack
    FullscreenStack --> SheetStack
```

**容器生命周期规则表**：

| 容器 | 创建时机 | 切换 Tab / 推入上层时的动作 | 销毁时机 | Cookie / 网站数据存储 |
| --- | --- | --- | --- | --- |
| `HomeWebView`（P-01） | 首次进入推文 Tab（或登录成功后） | `isHidden = true` / `visibility = Hidden`（**不调 `stopLoading`，不 unload**，暂停网页媒体声音） | 仅退出登录、WebContent 进程被系统杀死、或内存警告 LRU 强制释放 | `WKWebsiteDataStore.default()`（共享持久）；ArkWeb 默认共享 Cookie 存储 |
| `SearchWebView`（P-02） | 首次进入搜索 Tab（或首次切到搜索时） | 同上：隐藏不销毁，DOM 与 scrollTop 原样保留 | 同 HomeWebView | 同上（与推文互通 Cookie） |
| `P-05` 登录 WebView | 需要登录时 | 覆盖在主界面之上 | 登录成功自动关闭、或用户取消/退出后**销毁释放** | 必须与业务 WebView **同一个持久数据存储**，登录完 Cookie 立即可见 |
| `P-07` 通知 WebView | 设置点「X 通知」且已登录 | 从设置 push 推入 | 返回设置即**销毁释放**（下次进入重新加载通知 URL 属用户主动打开，不违背保活约束） | 与业务 WebView 同一个持久 Cookie 存储 |
| `P-08` 外部链接 WebView | 点击非 X 域 http/https 链接 | push 推入 | 返回即**销毁释放** | 建议使用 **非持久隔离数据存储**（iOS `WKWebsiteDataStore.nonPersistent()`；鸿蒙独立 Web 上下文/清除该临时容器数据），且**不挂载下载桥** |
| `DownloadView` / `SettingsView` | App 启动后首次切到对应 Tab | 原生视图保留在 Tab 容器内（或 State 恢复滚动位置） | 不主动销毁 | 直接订阅 `DownloadStore` / `SettingsStore` |

### 3.2 统一导航状态模型

为保证「返回优先级」在 iOS（SwiftUI `NavigationStack` + `fullScreenCover` + `sheet` 混排容易出栈不同步）和鸿蒙（`Navigation` + `NavDestination` + 自定义弹窗）都不失控，**模态层、Sheet 层与全屏层的“是否打开”必须由单一可观察状态源驱动**，UI 只是该状态的映射（State-Driven UI），禁止散落在多个 ViewController 自行 `present/dismiss` 导致状态不一致。

```swift
// iOS Swift 领域模型示意（ArkTS 使用同名字段与可观察对象 @ObservedV2 / @State）
enum TabId: String, Codable, CaseIterable { case home, search, downloads, settings }

enum PushDestination: Hashable, Identifiable {
    case notifications                 // P-07（内部维护通知 WebView 的 lastSubRoute，支持通知内详情 SPA）
    case external(url: URL, title: String) // P-08
    case settingsSub(id: String)       // 设置二级页（清晰度/并发/许可证/隐私/续签说明/开发者设置）
    var id: String {
        switch self {
        case .notifications: return "push:notifications"
        case .external(let u, _): return "push:external:" + u.absoluteString
        case .settingsSub(let s): return "push:settings:" + s
        }
    }
}

enum ModalRoute: Identifiable, Equatable {
    case mediaPicker(batchDraftId: String)   // M-01（items 草稿存于 MediaPickerViewModel，取消即丢弃）
    case confirmDialog(ConfirmRequest)       // M-02 / M-03 / M-04 / M-05 共用确认弹窗模型（带 variant 区分文案）
    case permissionGuide(PermissionGuideKind)// 相册权限引导 / 鸿蒙目录授权引导 / Wi-Fi 确认
    case healthCheck                         // 服务健康检测弹窗
    case localNetworkPrompt                  // 开发者本地网络说明
}

enum FullscreenRoute: Identifiable, Equatable {
    case player(sessionId: String)           // P-09（状态存于 PlayerSession 对象，横竖屏不重建 Session）
    case viewer(sessionId: String)           // P-10（状态存于 ViewerSession 对象，缩放/滑页不重建 Session）
    var id: String {
        switch self {
        case .player(let s): return "player:" + s
        case .viewer(let s): return "viewer:" + s
        }
    }
}

enum LoginTarget: Equatable {
    case homeTimeline       // 登录成功 → https://x.com/home（有快照先快照恢复）
    case explore            // 登录成功 → https://x.com/explore
    case notifications      // 登录成功 → 打开 P-07 通知页（https://x.com/notifications）
    case restoreURL(URL)    // Cookie 失效前所在业务 URL
}

@MainActor
final class RouterCoordinator: ObservableObject {
    @Published var selectedTab: TabId = .home
    @Published var homePushStack: [PushDestination] = []      // 也可按 Tab 分别保存 push 栈
    @Published var settingsPushStack: [PushDestination] = []
    @Published var modalStack: [ModalRoute] = []              // 支持弹窗上再叠系统权限说明（渲染取栈顶，关闭只弹栈顶）
    @Published var fullscreenStack: [FullscreenRoute] = []    // 正常最多 1 层；用栈表达彻底杜绝层级不明
    @Published var loginPresentation: LoginPresentation?      // P-05（内含 loginTarget 与 WebView 状态）
    @Published var globalToast: ToastMessage?
}
```

### 3.3 统一返回优先级状态机（PRD §2.3 + O6 修正）

**统一入口**：HarmonyOS 系统返回手势/返回键（`onBackPress()` 返回 `true` 表示已消费）、iOS 侧滑返回手势（自绘推入容器手势或 WebView `allowsBackForwardNavigationGestures` 协调）、原生返回按钮、桌面演示的 Esc 键，全部汇入同一个 `handleBack()` 方法：

```mermaid
flowchart TD
    B["收到返回动作 handleBack()"] --> C1{modalStack 非空?<br/>（二次确认 / M-01 / 权限引导）}
    C1 -- 是 --> A1["pop 栈顶弹窗<br/>M-01 取消 = 直接丢弃草稿，不入队"] --> End([结束：本次返回已消费])
    C1 -- 否 --> C2{fullscreenStack 非空?}
    C2 -- 是 --> C2a{栈顶类型}
    C2a -- P-10 图片查看器 --> A2["关闭查看器并释放大图内存<br/>不触碰 WebView"] --> End
    C2a -- P-09 第三方播放器 --> A3["【O6 强约束】不分横竖屏：<br/>一次执行完整关闭序列直接关播放器<br/>恢复竖屏，不触碰 WebView"] --> End
    C2 -- 否 --> C3{loginPresentation 存在?}
    C3 -- 是 --> C3a{登录流程子步骤}
    C3a -- 2FA/验证码/异常子步 --> A4["loginBackStep() 回到上一步"] --> End
    C3a -- 账号首步 --> A5["推入取消登录确认弹窗 M 类<br/>确认后关闭 P-05 回触发页占位"] --> End
    C3 -- 否 --> C4{当前 Tab 原生 push 栈非空?<br/>P-07 通知 / P-08 外链 / 设置二级页}
    C4 -- 是 --> A6["弹出原生 push 栈顶并销毁其临时容器<br/>通知详情子路由优先在通知容器内退一层"] --> End
    C4 -- 否 --> C5{当前 Tab 为推文/搜索<br/>且 WebView 非根 URL 且 canGoBack?}
    C5 -- 是 --> A7["执行 webView.goBack()<br/>严禁 loadUrl(根URL) 或 reload"] --> End
    C5 -- 否 --> C6{当前 Tab != 推文?}
    C6 -- 是 --> A8["切换 selectedTab = .home<br/>（保留各 Tab 原状态）"] --> End
    C6 -- 否 --> C7["已在推文根页面：<br/>鸿蒙：moveAbilityToBackground() 退后台保留任务<br/>iOS：无动作（iOS 无系统退出确认）"] --> End
```

> **O6 关键修正点（实现时最容易踩坑）**：
> - 在播放器（P-09）打开期间，若当前 `landscapeMode == true`，按系统返回**不得**走“先把 `landscapeMode` 设为 false 让用户再看一次竖屏播放器”的分支，而是与 `portrait` 分支合并，统一走 `PlayerSession.closeOnce()`。
> - `PlayerSession.closeOnce()` 内部加 `guard !isClosing else { return }` 幂等锁，防止用户连续点 ✕ 与系统返回手势并发触发两次 dismiss 导致下方页面异常回调。

**WebView 内返回手势冲突协调**：
- iOS：`webView.allowsBackForwardNavigationGestures = true`（X 是 SPA，`goBack` 走 `WKBackForwardList` history，不会整页重载）。当原生推入页（如 P-08）盖在上方时，P-08 自己有独立的侧滑 pop，底层 WebView 被遮挡不会同时响应；当 `canGoBack == false` 时让原生交互返回手势接管（若有原生上层栈）或禁用 WebView 侧滑（`allowsBackForwardNavigationGestures = false`）以防边缘手势无响应给用户「卡住」错觉，动态跟随 `canGoBack` 切换。
- HarmonyOS：页面根组件或容器实现 `onBackPress(): boolean`，调用 `routerCoordinator.handleBack()` 返回是否消费；若最终落到「推文根页面退后台」，返回 `false`（或显式调用 `UIAbility` 后台移动接口）交系统处理，不弹多余「确认退出」框。

### 3.4 全局方向控制架构（支撑 O6 且保护列表位置）

列表、下载页、设置页、登录页、图片查看器默认都以**竖屏**呈现；只有第三方视频播放器（P-09）可以临时进入横屏方向。

| 平台 | 全局默认锁定方式 | 播放器临时横屏/竖屏切换 API | 关闭恢复竖屏方式 |
| --- | --- | --- | --- |
| iOS 16+ | AppDelegate `application(_:supportedInterfaceOrientationsFor:)`：当 `PlayerOrientationGate.shared.allowsLandscape` 为 true 时返回 `[.portrait, .landscape]`，否则返回 `[.portrait]`；`PlayerViewController` 以 `modalPresentationStyle = .fullScreen` 模态呈现并覆写 `supportedInterfaceOrientations` / `preferredInterfaceOrientationForPresentation` | `windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: targetMask))` + `vc.setNeedsUpdateOfSupportedInterfaceOrientations()`（物理手机无需转动；若设备处于方向锁（竖排锁定）状态，`requestGeometryUpdate` 仍可对 App 内几何生效，失败时兜底 `UIDevice` 模拟旋转方案仅作 S3 预研备选，主推 geometryUpdate） | 关闭序列中先置 `allowsLandscape = false` → 调 `windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))` → `dismiss(animated: false)`（或极短交叉淡化，避免列表出现横向残影）→ `setNeedsUpdateOfSupportedInterfaceOrientations()` |
| HarmonyOS NEXT | `EntryAbility` 主窗口 `setPreferredOrientation(window.Orientation.PORTRAIT)`，主 UI 不走系统重力旋转 | 播放器打开时取 `window.getLastWindow(context)` 调 `setPreferredOrientation(landscape ? window.Orientation.LANDSCAPE : window.Orientation.PORTRAIT)`；横屏播放时 ArkUI 组件用媒体查询/尺寸自适应安全区（`safeArea` / `expandSafeArea` 适配挖孔与手势条） | 关闭模态前先 `setPreferredOrientation(window.Orientation.PORTRAIT)`，关闭容器（`router.back()` 或状态驱动弹层卸载），确保回到的列表已是竖屏布局 |

---

## 4. 账号登录、Cookie 持久化与单账号会话安全（D7）

### 4.1 单账号会话状态机

```mermaid
stateDiagram-v2
    [*] --> Bootstrapping : 冷启动
    Bootstrapping --> AuthenticatedLocal : Keychain/Asset 备份或 Cookie 存储含 auth_token 且 ct0 非空（不发校验请求，直接放行）
    Bootstrapping --> Guest : 本地无关键 Cookie
    Guest --> LoggingIn : 点推文/搜索/通知/去登录（记录 loginTarget）
    AuthenticatedLocal --> LoggingIn : 浏览中跳登录流且 Cookie 确认失效
    LoggingIn --> AuthenticatedLocal : Web 导航到 x.com/home 等主站且 auth_token+ct0 就绪 → 备份 Cookie → 关 P-05 → 跳 loginTarget
    LoggingIn --> Guest : 用户确认取消登录（清理本次登录临时态，不删历史已下载）
    AuthenticatedLocal --> Invalidating : 确认会话失效或用户点退出登录（M-04）
    Invalidating --> Guest : 清 Cookie/网站存储 + 物理清快照 + 销毁重建业务 WebView
    AuthenticatedLocal --> AuthenticatedLocal : 切 Tab / 前后台（进入后台触发一次 Cookie 加密备份）
```

**冷启动快速放行原则（PRD §3.1）**：只要本地存在非空 `auth_token` 且 `ct0`，就视为「本地已登录」，**先同步本地快照进入上次页面，不发额外的 `whoami` 或首页预检请求阻塞启动**。后续若真实 X 请求返回未登录跳转，再按失效处理。

**Cookie 失效判定（防误判）**：
满足任一条件进入「疑似失效观察」，确认后执行失效流程：
1. 业务 WebView 最终导航 URL 匹配 `^https?://(www\.)?(x\.com|twitter\.com)/i/flow/login`，且不是用户主动点「切换账号/退出登录」触发；
2. 页面 DOM 中出现 X 登录表单容器（如 `[data-testid="login"]` / 登录流主表单）；
3. 关键时间线 GraphQL 响应体 `errors` 持续返回未认证错误码（如 `code: 32` / `63` 等）且原生读 Cookie 发现 `auth_token` 或 `ct0` 已被服务端清掉。

**Cookie 失效后的动作序列**：
- 停止向该上下文写入「快照回放拦截」（防止未登录公开页或错误页覆盖用户原有快照——注意：失效本身不立刻物理删除快照文件也可以，但一旦确定切换/退出账号则必删；若只是凭证过期且用户随后重新登录**同一账号**，可按需保留或按安全从严处理。**定稿采用从严安全规则：标记会话失效即清理快照中的私密上下文索引与回放开关，重新登录后若 `twid` 与旧快照 `ownerUserId` 一致且文件未损坏可选择性保留未过期页，不一致则物理删除**——为降低实现分支复杂度，v1 推荐统一按「确认退出/换号才物理删除快照目录，仅会话失效只关闭回放并先拉真实登录后页面；回放前强校验快照 `ownerUserId == 当前 twid userId`，不一致立即清空回放」，兼顾安全与重登体验）。

### 4.2 Cookie 双通道持久化设计（解决会话 Cookie 强杀丢失）

**问题背景**：X 的 `auth_token` 往往带较长有效期，但部分 Cookie（如 `ct0` 在特定 Set-Cookie 属性下或 WebKit 会话 Cookie 策略）在 App 被强杀后可能不被 `WKHTTPCookieStore` 持久保存，导致「明明登录过，杀进程重开却掉登录」。

**双通道方案**：

```mermaid
sequenceDiagram
    participant U as 用户
    participant W as WebView (WKWebView / ArkWeb)
    participant CM as 原生 Cookie 存储 (WKHTTPCookieStore / WebCookieManager)
    participant V as 加密凭据保险库 (Keychain / Asset Store+HUKS)
    participant S as SessionManager

    Note over W,CM: 登录阶段（P-05 与业务容器共用同一持久 DataStore）
    U->>W: 在 x.com/i/flow/login 输入密码/2FA
    W->>CM: 服务端 Set-Cookie 写入 .x.com / .twitter.com
    W->>S: 导航回调检测到主站 URL + Cookie 含 auth_token/ct0
    S->>CM: 读取 .x.com 与 .twitter.com 域 Cookie 列表
    S->>S: 合并同名 Cookie（优先 .x.com 非空值）；同步跨域差异
    S->>V: 加密写入 CookieSnapshot{cookies, accountUserId(from twid), savedAt}
    S->>S: 提取 twid 中 u=<id> 记录为当前 accountUserId

    Note over W,V: 日常维护：App 退后台、每次登录流步骤完成、WebView 前台切换前触发备份（节流 ≥5s）

    Note over W,V: 冷启动恢复（WebView 发出首个网络请求之前！）
    S->>V: 读取并解密 CookieSnapshot
    S->>CM: 将缺失或过期的关键 Cookie 构造为会话/持久 Cookie 对象逐条 setCookie 回填
    Note over S,CM: 回填全部 await 完成后，才 loadUrl / 允许首屏回放脚本工作
    S->>S: 清空内存中临时 Cookie 明文字典引用
    S->>W: 执行冷启动快照回放流程（D8）
```

**关键 Cookie 清单与域同步**：
- 必查 Cookie：`auth_token`、`ct0`；辅助识别账号 Cookie：`twid`（形如 `u%3D1234567890` 或 `u=1234567890`，URL decode 后解析 `u=` 得到数字账号 ID，用于快照 `ownerUserId` 绑定）。
- `.twitter.com` ↔ `.x.com` 同步：登录流中 OAuth/跳转常在 `twitter.com` 与 `x.com` 之间切换，若 `.twitter.com` 写入了新 `auth_token` 而 `.x.com` 还是旧的，需要把 `auth_token`/`ct0` 同步 `setCookie` 到 `.x.com`（Domain=`.x.com`, Path=`/`, Secure=true, SameSite=None 视原属性保留）以及反向同步，确保主站域 `x.com` 立即可用。

**平台落地 API**：
- **iOS**：
  - 所有业务与登录 WebView 显式设置同一个 `WKWebViewConfiguration.websiteDataStore = WKWebsiteDataStore.default()`；登录页（P-05）不要图省事用 `.nonPersistent()`，否则登录 Cookie 关窗即丢！
  - 读取 Cookie：`webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { ... }`；写入：`httpCookieStore.setCookie(cookie) { ... }`（多个 Cookie 用 DispatchGroup / TaskGroup 等待全部完成后回调，避免未写完就 loadUrl 的竞态）。
  - 凭据备份：`SecItemAdd` / `SecItemUpdate`（`kSecClassGenericPassword`），Accessibility 设为 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`（**ThisDeviceOnly** 防止备份迁移到新手机后设备绑定异常，且首次解锁后可读支持后台下载回调），Keychain item 本身由 iOS 硬件加密保护。
- **HarmonyOS NEXT**：
  - ArkWeb Cookie：`WebCookieManager.putCookie('x.com', cookieStr)`、`fetchCookie(url)`、`saveCookieAsync()`（触发持久化落盘）、`setCookie` 后务必调用持久化保存接口。所有 `Web` 组件默认共享应用级 Cookie 管理器。
  - 凭据备份：使用 **Asset Store（`@ohos.security.asset` 关键资产存储）** 存 JSON 序列化后的关键 Cookie（设置 `IS_PERSISTENT = true`、同步类型本机 `NO_SYNC`），或 HUKS（`@ohos.security.huks`）生成 AES-GCM 密钥加密后写入应用私有文件。Asset Store 对敏感短文本最省事且免管密钥轮换；Cookie 全量约 2–4KB，注意 Asset Store 单条 value 上限（若超上限或只存 `auth_token`+`ct0`+`twid` 三个核心键即可，通常 <1KB，**推荐只备份这三个核心键 + 必要 SameSite 属性**，最稳妥）。

### 4.3 登录流程编排与 `loginTarget` 恢复

| 触发场景 | `loginTarget` 值 | 登录成功后动作 | 用户点「取消登录」并二次确认后 |
| --- | --- | --- | --- |
| 未登录冷启动进入 App 默认推文 Tab | `.homeTimeline` | 关闭 P-05 → 在 `HomeWebView` 内执行冷启动恢复（有快照先快照回放 `x.com/home`，无快照 `loadUrl("https://x.com/home")`） | 关闭 P-05 → 推文 Tab 展示「登录后查看推文时间线」原生占位卡（带「登录 X」按钮），不闪空屏、不闪退 |
| 未登录点底部「搜索」Tab | `.explore` | 关闭 P-05 → 在 `SearchWebView` 加载 `https://x.com/explore`（有探索快照按快照策略）并高亮 Search Tab | 关闭 P-05 → 留在搜索 Tab 的「登录后查看探索」占位页 |
| 设置页点「X 通知」未登录 | `.notifications` | 关闭 P-05 → 自动 push P-07 通知页并加载 `https://x.com/notifications`（**直达通知页，不是只回首页！**） | 关闭 P-05 → 回到设置页原滚动位置 |
| 设置页「当前账号 / 去登录」 | `.homeTimeline`（或当前页） | 关闭 P-05 → 刷新当前账号信息卡片（从 DOM/`twid` 解析），留在设置页或按目标跳转（设置主动点登录可只关窗留在设置页，在设置回调中指定 `stayOnSettings` 选项） | 回到设置原位置 |
| 浏览中 Cookie 失效 | `.restoreURL(失效前业务 URL)` | 关闭 P-05 → 在当前 Tab WebView 恢复失效前 URL（若失效前在首页详情，重登后按新会话加载该详情或首页快照；快照 `ownerUserId` 一致才可回放） | 关闭 P-05 → 回触发前原生占位 |

**登录页脚本隔离白名单（保护风控验证通过率）**：
- 当 WebView `URL` 匹配以下任一规则时，`ScriptPack` **只注入「Cookie 状态侦测心跳脚本」**，**不注入** `css-guard.js`（去底栏）、`tweet-dom.js`（下载按钮）和 `media-hook.js`（媒体拦截）：
  - 路径以 `/i/flow` 开头（含 `/i/flow/login`、`/i/flow/signup`、邮箱验证、2FA、用户名二次确认步骤）；
  - 路径包含 `/i/oauth`、OAuth 授权确认页（避免覆盖授权按钮）；
  - 非 `x.com` / `twitter.com` 域（如人机验证 iframe、`accounts.google.com` 等第三方登录页）。
- Arkose/FunCaptcha 人机验证 iframe 内不做任何脚本注入、不篡改 `navigator.webdriver` 之外的指纹属性（建议完全不伪造指纹，保持标准移动 WebView UA）。允许 `allowsInlineMediaPlayback` 与标准 UA，降低 X 判定异常环境概率。

### 4.4 退出登录 / 切换账号原子清理序列（M-04 确认后）

M-04 文案严格使用 PRD §3.3：「退出后将清除本机保存的 X 登录信息和浏览快照，下次需重新登录。**已下载列表和已保存到相册/文件夹的文件不会删除。**」

执行顺序（必须在后台串行队列执行 IO，主线程更新 UI，全程显示 1 个不可重复点的清理中遮罩）：

1. **停止回放与采集**：设置 `snapshotReplayEnabled = false`，断开所有业务 WebView 的 JSBridge 注入响应，取消在途 `/api/parse`？（注意：**在途下载任务与解析属于媒体下载，与登录 Cookie 无关，`/api/parse` 本来就不带 Cookie，所以正在进行的下载任务不要取消！**只停止快照录制与 Web 侧自动动作。）
2. **清 Web 数据（仅 X 域，避免误伤无关站点——虽然外部页是 nonPersistent）**：
   - iOS：从 `WKWebsiteDataStore.default()` `fetchDataRecords(ofTypes: [WKWebsiteDataTypeCookies, WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeIndexedDB, WKWebsiteDataTypeServiceWorkerRegistrations, WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache])`，过滤 domain 含 `x.com` 或 `twitter.com` 的记录，调 `removeData(ofTypes:for:)` 删除；再显式遍历 `httpCookieStore` 删除 `auth_token`、`ct0`、`twid`、`guest_id` 等已知 Cookie。
   - 鸿蒙：调 `WebCookieManager.clearAllCookiesSync()`（或按域清理）并 `saveCookieAsync()`，对 Web 上下文执行清除缓存与存储数据（`removeCache` / Web 存储清理接口，按 API 12 支持范围）。
3. **销毁业务 WebView 实例**：从视图树移除 `HomeWebView`、`SearchWebView`、`P-07`（若打开则先关闭 push 栈）并释放引用，下一次进入 Tab 时创建全新实例（防止内存中 React store 仍保留旧账号信息流）。
4. **物理清除快照库**：先 `DELETE FROM snapshot_index;`（或删表重建索引），再删除快照 JSON 文件目录全部内容并 `stat` 确认释放空间；清空 `WebSessionState` 表所有行（防止恢复旧 URL 带旧会话状态）。
5. **清除加密凭据库**：删除 Keychain / Asset Store 中 `cookie_backup`、`account_user_id`、`ios_album_cache_per_user` 中**账号相关**项（注意：`iosAlbumLocalId` 指向本机照片相簿，即使换 X 账号也可以继续沿用同一个本机 `x download` 相簿，**不用**删相簿引用）。
6. **清理检查（必须保留的数据）**：`download_tasks` 表记录数前后不变；`Library/.../Downloads/.partial`（或鸿蒙 `filesDir/download_partial`）中的 `.part` 与 `pendingAuth` 完整文件不动；`AppSettings`（`autoDownload`、并发数、Base URL 等）不动。
7. **UI 落点**：回到未登录态；当前若在设置页则留在设置页显示「未登录」，若业务需要引导则展示 P-05 登录或各 Tab 未登录占位。

---

## 5. Web 容器与页面注入工程（去底栏、下载按钮、媒体拦截、外链）

### 5.1 双平台 WebView 基础配置对照表

| 配置项 | iOS（WKWebView） | HarmonyOS NEXT（ArkWeb `Web`） | 说明 |
| --- | --- | --- | --- |
| 持久数据存储 | `configuration.websiteDataStore = WKWebsiteDataStore.default()` | ArkWeb 默认应用级共享 Cookie/存储；用 `WebCookieManager` 显式持久化 | 保证推文、搜索、登录、通知四个容器登录态互通（P-08 外链除外） |
| 文档开始注入 | `WKUserScript(source:..., injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page)` | `javaScriptOnDocumentStart`（ArkWeb 在文档开始执行的脚本列表） | 去底栏 CSS 与 `snapshot-hook.js` 必须在页面自己的 JS 执行前挂好，防首屏闪烁与首屏请求漏录 |
| 后续补充注入 | `injectionTime: .atDocumentEnd` + 原生路由变化回调 `evaluateJavaScript(..., in: .page)` | `onPageEnd` / SPA 路由回调（`onUrlChange`）调 `runJavaScript` | 负责 DOM 初扫与幂等补挂 |
| 脚本执行世界 | `WKContentWorld.page`（页面世界，能 hook 到 X React 的 `window.fetch`） | ArkWeb 默认页面主 JS 世界 | **关键**：iOS 若用默认 `WKContentWorld.defaultClient`（隔离世界），hook `window.fetch` 抓不到 X 页面请求！ |
| 原生消息桥 | `WKUserContentController`：<br/>• 异步请求-响应用 `addScriptMessageHandler(_:contentWorld:name:)` 绑定 `WKScriptMessageHandlerWithReply`（iOS 14+）<br/>• 单向通知用 `add(_:contentWorld:name:)` | `javaScriptProxy`（同步/异步方法暴露到 `window.xdlBridge`）+ `runJavaScript` 回调原生→网页 | 桥名统一为 `xdlBridge`；在 P-08 外部网页容器中**不注册**该桥 |
| 返回手势 | `allowsBackForwardNavigationGestures` 动态绑定 `canGoBack` | 系统返回经 `onBackPress()` 汇入 `RouterCoordinator.handleBack()`（内部走 `controller.goBack()`） | X 是 SPA，`goBack` 只退 history，不整页刷新 |
| 播放与媒体策略 | `allowsInlineMediaPlayback = true`（仅供页面小窗缩略动图等正常渲染；正片点击已被媒体拦截接管），`mediaTypesRequiringUserActionForPlayback = []`（允许网页自身策略，点正片前已由 capture 拦截阻止播放） | ArkWeb 对应媒体自动播放设置保持默认受控，正片点击拦截 | 原生第三方播放器打开时通过 JS 主动暂停网页内所有 `<video>` 防串音 |
| 进程异常监听 | `WKNavigationDelegate.webViewWebContentProcessDidTerminate(_:)` | ArkWeb `onRenderExited` / `onRenderProcessNotResponding` 回调 | 触发后按「本地快照 + lastUrl + 锚点」恢复（见第 6 章），不白屏卡死 |
| 缓存与选择器 | 关闭自带长按图片保存菜单冲突：`uiContextMenuConfigurationForElement` 对推文图片返回自定义项或禁用（避免与点击查看大图冲突） | 按需拦截长按 | 原生下载按钮已提供下载入口 |

### 5.2 注入脚本包总览（`ScriptPack`）

四个脚本职责分离，加载顺序固定（均在主 frame 注入；iframe 内除文档开始白名单外不注入）：

| 顺序 | 脚本文件 | 注入时机 | 职责 | 登录域 `/i/flow` 是否注入 |
| --- | --- | --- | --- | --- |
| 1 | `snapshot-hook.js` | `atDocumentStart` | 接管/禁用 Service Worker 注册、hook `fetch` 与 `XMLHttpRequest` 做 GraphQL 响应录制与回放拦截、抑制快照恢复期非用户手势跳顶 | 否（防登录态敏感接口入库） |
| 2 | `css-guard.js` | `atDocumentStart` | 注入 `<style id="xdl-css-guard">` 去 X 底层导航栏 CSS、修正底部占位 padding、上移悬浮发帖按钮；导出 `window.__xdlApplyCssGuard()` 供后续补挂 | 否 |
| 3 | `tweet-dom.js` | `atDocumentEnd` | 扫描推文卡片、幂等注入下载按钮、处理 React 虚拟列表 DOM 复用、`MutationObserver`（300ms 防抖）补挂、SPA `pushState`/`replaceState`/`popState`/`hashchange` 监听上报路由变化 | 否 |
| 4 | `media-hook.js` | `atDocumentEnd` | 捕获阶段（`capture=true`）拦截视频/图片点击、提取媒体清单、`videoIndex` 计算、阻止全屏 API、提供网页音视频暂停函数 | 否 |

所有脚本外层使用 IIFE 包裹并挂到唯一命名空间 `window.__XDL__`，用 `if (window.__XDL__ && window.__XDL__.version === EXPECTED_VERSION) return;` 防重复注入；但 SPA 不刷新页面时原生手动刷新后新 document 会自动重新注入，无需担心跨页残留。

### 5.3 去 X 网页底层 Tab（`css-guard.js`）

**选择器策略（PRD §4.2）**：只用 `data-testid`、ARIA `role="navigation"`、固定定位 `position:fixed` 与屏幕下半部位置特征组合判断，**严禁**用 `css-1dbjc4n` 这类编译混淆 class；**绝不能**用全局 `[role="tablist"] { display:none }`（会误伤「为你推荐 / 正在关注」、搜索「热门 / 最新」等顶部子 Tab！）。

```js
// css-guard.js（精简但可直接落地的核心结构）
(function () {
  if (window.__XDL__ && window.__XDL__.cssReady) return;
  window.__XDL__ = window.__XDL__ || {};
  window.__XDL__.cssReady = true;

  var STYLE_ID = 'xdl-css-guard';
  // 1. 只隐藏底部固定主导航（移动 Web 的 BottomBar 语义 testid / 底部 fixed nav）
  var CSS = [
    '[data-testid="BottomBar"] { display: none !important; }',
    'header[data-testid="BottomBar"] { display: none !important; }',
    // 主内容区底部占位由原生底栏高度 + Home Indicator 决定（原生注入 --xdl-bottom-inset-px）
    ':root { --xdl-safe-bottom: calc(var(--xdl-bottom-inset-px, 0px) + var(--xdl-native-tab-h, 49px) + 12px); }',
    'body { padding-bottom: var(--xdl-safe-bottom) !important; }',
    'main[role="main"] { min-height: calc(100vh - var(--xdl-safe-bottom)) !important; }'
  ].join('\n');

  function injectStyle() {
    if (document.getElementById(STYLE_ID)) return;
    var s = document.createElement('style');
    s.id = STYLE_ID;
    s.textContent = CSS;
    (document.head || document.documentElement).appendChild(s);
  }

  // 2. 位置兜底：仅当某个 nav 是 position:fixed 且紧贴视口底部（bottom <= 12px）且宽接近屏宽时才打标记隐藏
  function markBottomNavByPosition() {
    var vh = window.innerHeight || 0;
    var vw = window.innerWidth || 0;
    if (!vh || !vw) return;
    var navs = document.querySelectorAll('nav[role="navigation"]');
    for (var i = 0; i < navs.length; i++) {
      var el = navs[i];
      if (el.getAttribute('data-xdl-bottom-nav') === '1') continue;
      var cs = window.getComputedStyle(el);
      var r = el.getBoundingClientRect();
      var isBottomFixed = (cs.position === 'fixed' || cs.position === 'sticky') &&
        r.width >= vw * 0.85 && r.bottom >= vh - 16 && r.top >= vh * 0.6;
      if (isBottomFixed && r.height <= 90) {
        el.setAttribute('data-xdl-bottom-nav', '1');
        el.style.setProperty('display', 'none', 'important');
      }
    }
    // 3. 清理 X 为原底栏预留的底部空白占位（仅处理底部空白 spacer，不改布局主结构）
    //    若 X 根布局容器带内联 padding-bottom 且大于原生底栏高度，收窄为原生底栏+安全区高度
    var main = document.querySelector('main[role="main"]');
    if (main && main.parentElement) {
      var wrap = main.parentElement;
      var csW = window.getComputedStyle(wrap);
      var pb = parseFloat(csW.paddingBottom || '0');
      var targetPb = 49 + 16; // 由原生下发实际 pt→px 换算值替换
      if (pb > targetPb + 8) wrap.style.setProperty('padding-bottom', targetPb + 'px', 'important');
    }
    // 4. 悬浮发帖按钮上移（避免被原生底栏遮挡）：带 data-testid="FloatingActionButton" 或新建推文语义
    var fab = document.querySelector('[data-testid="FloatingActionButton"]') ||
              document.querySelector('a[href="/compose/post"][role="link"]');
    if (fab) {
      var node = fab;
      for (var k = 0; k < 4 && node.parentElement; k++) {
        var st = window.getComputedStyle(node);
        if (st.position === 'fixed') {
          var bottomPx = 49 + 12 + 12; // 原生顶底栏高度 + 额外偏移（原生下发实际像素值）
          node.style.setProperty('bottom', bottomPx + 'px', 'important');
          break;
        }
        node = node.parentElement;
      }
    }
  }

  // PRD §4.2/4.3 要求：登录页与二次验证流程不注入去底栏逻辑（SPA 跳转到登录流时主动撤销已生效的隐藏）
  window.__xdlIsLoginFlow = function () {
    var p = location.pathname || '';
    return /\/i\/flow\//.test(p) || /\/(login|signup)(\/|$)/.test(p);
  };
  function removeGuardStyle() {
    var s = document.getElementById(STYLE_ID);
    if (s && s.parentNode) s.parentNode.removeChild(s);
    var marked = document.querySelectorAll('[data-xdl-bottom-nav="1"]');
    for (var i = 0; i < marked.length; i++) {
      marked[i].style.removeProperty('display');
      marked[i].removeAttribute('data-xdl-bottom-nav');
    }
  }

  var timer = null;
  window.__xdlApplyCssGuard = function () {
    if (window.__xdlIsLoginFlow()) { removeGuardStyle(); return; }
    injectStyle();
    markBottomNavByPosition();
  };
  window.__xdlSetBottomInset = function (nativeTabPx, bottomInsetPx) {
    document.documentElement.style.setProperty('--xdl-native-tab-h', nativeTabPx + 'px');
    document.documentElement.style.setProperty('--xdl-bottom-inset-px', bottomInsetPx + 'px');
    window.__xdlApplyCssGuard();
  };

  window.addEventListener('DOMContentLoaded', window.__xdlApplyCssGuard, { once: true });
  window.addEventListener('resize', function () {
    clearTimeout(timer);
    timer = setTimeout(window.__xdlApplyCssGuard, 150);
  }, { passive: true });
  // 300ms 防抖监听 DOM 变化（避免高频 Mutation 拖慢 X 滚动帧率）
  var debTimer = null;
  function startObserver() {
    if (!document.documentElement) return;
    new MutationObserver(function () {
      clearTimeout(debTimer);
      debTimer = setTimeout(window.__xdlApplyCssGuard, 300); // 内部含登录流判断，非登录流也会同时做 markBottomNavByPosition
    }).observe(document.documentElement, { childList: true, subtree: true });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', startObserver, { once: true });
  else startObserver();
})();
```

**底部安全区像素换算**：iOS 原生把 `(原生底栏 pt 高度 + safeAreaInsets.bottom) * webView.contentScaleFactor（或 UIScreen.main.scale 对应 CSS px 比）` 传给 `__xdlSetBottomInset`。注意 CSS `px` 与 iOS `pt` 默认 `1:1`（未设置非标准 viewport 缩放时），稳妥做法是原生读取 `window.devicePixelRatio` 并按 `pt * (contentSizePx / boundsWidthPt)` 计算实际 CSS px，直接传换算后的 CSS px 值。

### 5.4 推文卡片识别、幂等下载按钮注入与防串号链接提取（`tweet-dom.js`）

**卡片选择器**：`article[data-testid="tweet"]`。在 X 主站该 testid 长期稳定，作为首选；无 `data-testid` 的老结构退化 `article` 内含 `<time>` 与 `[data-testid="reply"]` 操作栏。

**排除对象（PRD §4.3）**：
1. **推广广告**：卡片内存在文本为「推广」或「Promoted」的标识节点（`[data-testid="placementTracking"]` 内文案或精确小标签 span 文本等于「推广」/「Promoted」/「Ad」），排除！
2. **Spaces 语音直播卡片**：包含 `[data-testid="SpacesCard"]`、`audio` 空间卡片特征链接 `/spaces/` 且非普通 status 详情页的卡片，排除。
3. **推荐关注等非标准卡**：没有 `<time>` 时间戳且主操作栏无 `[data-testid="reply"]` 的容器，排除。

对应的过滤函数（`tweet-dom.js` 每次注入按钮前必须先过 `shouldInjectDownloadButton(card)`）：
```js
function shouldInjectDownloadButton(card) {
  if (!card) return false;
  // 登录与二次验证流（SPA 路径判断 + 原生 P-05 容器不注入 tweet-dom.js 双保险）
  if (window.__xdlIsLoginFlow && window.__xdlIsLoginFlow()) return false;
  if (!card.querySelector('time')) return false;                        // 排除推荐关注等无时间模块
  if (!card.querySelector('[data-testid="reply"]')) return false;        // 无标准推文操作栏
  if (card.querySelector('[data-testid="SpacesCard"], [data-testid="spacesCard"]')) return false;
  // Spaces 链接卡片（非 /status/ 普通推文）
  var spaceLink = card.querySelector('a[href*="/spaces/"]');
  if (spaceLink && !card.querySelector('time a[href*="/status/"]')) return false;

  // 推广标识：严格限定在外层卡片自身头部区域（排除引用卡内部的文字恰好含「推广」误伤外层正常推文）
  var directSpans = card.querySelectorAll('span');
  for (var i = 0; i < directSpans.length; i++) {
    var s = directSpans[i];
    var own = (window.__XDL__ && window.__XDL__.classifyNodeOwnership)
      ? window.__XDL__.classifyNodeOwnership(card, s)
      : (s.closest('[data-testid="quoteTweet"], div[role="blockquote"]') ? 'quotedNested' : 'self');
    if (own !== 'self') continue; // 引用卡内文本不算外层广告
    var txt = (s.textContent || '').trim();
    if (txt === '推广' || txt === 'Promoted' || txt === 'Ad') {
      // 确认是小型灰色标识标签（父链路上没有包含正文 tweetText 的容器，且位于时间戳附近头部区）
      if (!s.closest('[data-testid="tweetText"]')) return false;
    }
  }
  return true;
}
```
（说明：`shouldInjectDownloadButton` 只通过 `window.__XDL__.classifyNodeOwnership` 访问归属判定，带未挂载时的 `closest` 兜底，因此即使四个脚本各自包在独立 IIFE 中也不会跨作用域引用失败；排除逻辑对所有候选卡片幂等执行，只对 `shouldInjectDownloadButton(card) === true` 的卡片注入/保留按钮，若发现已注入按钮所在 `<article>` 被虚拟列表复用成了广告卡（`shouldInjectDownloadButton` 变为 false），则立即移除该注入按钮。）

**防引用串号的 `tweetUrl` 提取算法**（顺序不可颠倒）：

```js
function extractOwnStatusUrl(card) {
  // ① 首选：<time> 所在的父级 <a>（X 卡片右上角时间戳链接恒指向本推文自身，而非引用推文）
  var timeEl = card.querySelector('time');
  var href = null;
  if (timeEl) {
    var a = timeEl.closest('a[href*="/status/"]');
    if (a) href = a.getAttribute('href');
  }
  // ② 兜底：在推文主文本块 [data-testid="tweetText"] 之前的作者/头部区域找第一个 /status/ 链接（跳过嵌套 quote 容器）
  if (!href) {
    var candidates = card.querySelectorAll('a[href*="/status/"]');
    for (var i = 0; i < candidates.length; i++) {
      var link = candidates[i];
      if (link.closest('[data-testid="quoteTweet"]') || link.closest('[role="blockquote"]')) continue;
      // 若链接内部含完整引用卡片则跳过
      if (link.querySelector('article')) continue;
      href = link.getAttribute('href');
      if (href) break;
    }
  }
  if (!href) return null;
  var m = href.match(/\/status(?:es)?\/(\d{1,25})/);
  if (!m) return null;
  var tweetId = m[1];
  // 规范化 URL：优先后端可直接识别的 https://x.com/<user>/status/<id>；无用户名时用 https://x.com/i/status/<id>（client.py 已验证支持 /i/status/）
  var pathUserMatch = href.match(/^https?:\/\/[^/]+\/([A-Za-z0-9_]{1,30})\/status/);
  var relUserMatch = href.match(/^\/([A-Za-z0-9_]{1,30})\/status/);
  var user = pathUserMatch ? pathUserMatch[1] : (relUserMatch ? relUserMatch[1] : null);
  var canonical = user
    ? ('https://x.com/' + user + '/status/' + tweetId)
    : ('https://x.com/i/status/' + tweetId);
  return { tweetId: tweetId, tweetUrl: canonical };
}
```

> **源码核实说明**：`client.py` 中的 `_STATUS_PATH_RE = r"^/(?:i/web/|(?P<user>[A-Za-z0-9_]{1,30})/)?(?:status|statuses)/(?P<id>\d{1,25})(?:/|$)"` 明确支持 `/i/status/<id>`、`/status/<id>`、`/<user>/status/<id>`，因此上述规范化 URL 与后端完全兼容；绝不要传入带分析参数 `?s=20&t=...` 的原始 href（后端规范化本身会剥离 query，但端内先规范化可减少缓存 key 碎片）。

**下载按钮幂等注入（适配 X 虚拟列表复用）**：
- X 的虚拟时间线会**复用同一个 DOM `<article>` 节点去渲染另一條新推文**！如果只在按钮上存旧的 `tweetId`，用户点下去就会下载错推文。
- 解决方案：
  1. 按钮固定挂在本推文**底部原生操作栏**：优先选择 `article` 内**不包含在嵌套引用卡中的最外层** `[data-testid="reply"]` 所在的直接 flex 父容器（`replyBtn.parentElement`，即回复/转推/喜欢/书签所在横排）。
  2. 每次扫描或点击前都**实时重新读取** `extractOwnStatusUrl(article)` 并写入按钮 `dataset.xdlTweetId` 与 `dataset.xdlTweetUrl`（点击处理器从闭包持有当前 `article` 引用并在点击瞬间重新提取，完全不依赖旧缓存！）。
  3. 每个操作栏最多 1 个注入按钮：查找 `opBar.querySelector(':scope > [data-xdl-injected="1"]')`（注意排除嵌套引用卡的按钮）；若 `article` 已被复用到新 `tweetId`，更新按钮数据属性与「队列中」状态样式即可，**不重复 append 新按钮**。
  4. 若被 React 重绘抹掉（按钮不在 DOM 中），由 300ms 防抖 `MutationObserver` 重新补上。
  5. 样式：内联 SVG 单色下载箭头（`stroke="currentColor"`），按钮 `color` 继承操作栏原生图标色（自动适配深浅色主题），`width:34px; height:34px; padding:7px; border-radius:9999px;` 点击热区通过伪元素 `::before { content:''; position:absolute; inset:-4px; }` 扩到 ≥36–40pt；hover 背景 `rgba(29,155,240,.1)`；解析中替换为旋转 SVG 菊花并设 `data-xdl-parsing="1"` 忽略重复点击；队列中有未完成任务时右上角加一个 `6px` 蓝点圆标。

**原生同步按钮状态（不重建 Web DOM）**：
当下载任务状态改变时，原生侧调用注入在页面中的轻量接口 `window.__xdlSetTweetQueueBadge(tweetId, hasActiveTask)`，遍历 `[data-xdl-injected="1"]` 匹配 `dataset.xdlTweetId` 切换圆点 class，**绝不重绘或刷新推文 DOM**。

### 5.5 O3 媒体归属采集与 `videoIndex` 精确计算

用户在卡片上点「下载按钮」或「视频/图片」时，JS 侧采集一份 `TweetMediaSnapshot` 传给原生。必须处理 **O3 引用归属** 与 **混合媒体 `videoIndex`** 两个核心难点。

**O3 媒体归属算法**：

```js
// 判断某个节点是否属于「当前卡片自身直接拥有的媒体」还是「引用卡片内的媒体」
function classifyNodeOwnership(card, node) {
  // 找节点向上最近的引用卡边界（X 引用推文常见容器：div[role="link"][tabindex="0"] 内含嵌套 tweet 结构、
  // 或带 data-testid="quoteTweet" 的容器；以工程 fixture 验证后的引用边界选择器列表 QUOTE_BOUNDARY_SELECTOR 为准）
  var QUOTE_BOUNDARY_SELECTOR = '[data-testid="quoteTweet"], div[role="blockquote"]';
  var q = node.closest(QUOTE_BOUNDARY_SELECTOR);
  if (q && card.contains(q) && q !== card) return 'quotedNested';
  // 有些版本引用卡不是 blockquote，而是内部嵌套了头像+作者栏+时间的卡片块：
  // 若 node 位于 card 内另一个「带 <time> 的子文章容器」里，也属于引用媒体而非自身
  var innerTimeOwners = card.querySelectorAll('article, [data-testid="tweet"]');
  for (var i = 0; i < innerTimeOwners.length; i++) {
    var sub = innerTimeOwners[i];
    if (sub !== card && sub.contains(node) && card.contains(sub)) return 'quotedNested';
  }
  return 'self';
}

function isValidTweetImage(img) {
  if (!img) return false;
  var src = img.currentSrc || img.src || '';
  if (!src || src.indexOf('https://pbs.twimg.com/') !== 0) return false;
  // 排除头像、emoji、横幅与网站卡片小缩略图
  if (src.indexOf('/profile_images/') !== -1 || src.indexOf('/profile_banners/') !== -1) return false;
  if (src.indexOf('abs.twimg.com/emoji') !== -1 || src.indexOf('/emoji/') !== -1) return false;
  if (src.indexOf('twimg.com/card_img/') !== -1) return false;
  if (!img.closest('[data-testid="tweetPhoto"]')) return false;
  return true;
}
```

**采集步骤（`collectTweetMediaSnapshot(card, context)`）**：
1. 按 DOM 顺序收集所有 `[data-testid="tweetPhoto"]` 容器内的图片：
   - `ownership = classifyNodeOwnership(card, photoContainer)`；
   - 过滤 `isValidTweetImage`；
   - 提取原图候选 URL（将 URL 中 `:small`/`:medium`/`:large` 后缀或 `name=...` 参数统一处理，详见第 7.4 节）；
   - 记录 `visualOrder`（由 `getBoundingClientRect()` 按「先 `top` 聚类成行（容差 8px），行内按 `left` 升序」计算真实视觉从左到右、从上到下顺序——直接 `querySelectorAll` 在 4 宫格 CSS grid 改版时可能不按视觉序，加 `rect` 排序更稳）。
2. 收集视频/动图 DOM 节点（按 DOM 顺序与位置排序）：
   - 选择器：卡片内 `video` 元素所在的可点击媒体容器（`video.closest('[data-testid="videoPlayer"]') || video.parentElement`），以及 X 动图容器（X GIF 常以自动循环静音 `<video>` 存在，因此也落在 `video` 节点里；不要仅凭海报图当静态图）。
   - 用 `Set` 去重同一个视频容器内的多个 video/源节点；过滤掉 `ownership` 非目标范围的节点。
   - **纯视频 DOM 个数 `videoDomCount`** = 归属范围内视频容器个数。
3. **应用 O3 归属过滤（严格按定稿）**：
   - `selfImages` 与 `selfVideos` = 归属为 `self` 的项；
   - 若 `selfImages.length + selfVideos.length > 0`（**本推文自身有媒体**）→ 最终媒体范围**只取 self**（即使直接引用的卡里有视频，也不混入！）；
   - 若 `selfImages.length + selfVideos.length === 0`（自身纯文字）→ 找**第一层直接引用卡**（用引用边界选择器在 `card` 内只选最浅一层容器，忽略引用卡内再嵌套的第二层引用卡）里的媒体，标记 `sourceKind = 'quoted'`、`isQuote = true`；
   - 若两者都无 → 返回空数组（纯文字推文，原生直接 Toast「该推文没有可下载的图片或视频」）。
4. **编号规则**：
   - 视觉排序后赋连续 `mediaOrder = 1..N`；
   - 遍历最终列表，每遇到一个视频 `videoSeq += 1` 赋 `videoIndex = videoSeq`（**只数视频，从 1 开始**，与后端 `media_index` 一一对应）；图片另编 `imageIndex = 1..K` 仅作展示与文件名编号（注意：图片文件名里的 `img<图片序号>` 用图片在图片序列中的序号，视频 `v<videoIndex>` 用视频序号，与 PRD §6.6 示例一致）；
   - 每个视频项记录 DOM 线索：`posterUrl`（容器内 `<img>` 的 `pbs.twimg.com` 地址）、`domWidth`、`domHeight`（容器 `getBoundingClientRect()` 宽高或 `<video>` 的 `videoWidth`/`videoHeight` 非 0 时优先取后者）。

**可执行采集函数与 `window.__XDL__` 命名空间挂载**（放在同一脚本包 IIFE 尾部，确保 `media-hook.js` 与原生锚点恢复脚本可调；`extractOwnStatusUrl` 定义见 §5.4）：

```js
window.__XDL__ = window.__XDL__ || {};
window.__XDL__.version = '1.0.0';
if (typeof extractOwnStatusUrl === 'function') window.__XDL__.extractOwnStatusUrl = extractOwnStatusUrl;
window.__XDL__.classifyNodeOwnership = classifyNodeOwnership; // 跨 IIFE 也统一从命名空间取
if (!Object.getOwnPropertyDescriptor(window.__XDL__, 'loginDomainActive')) {
  Object.defineProperty(window.__XDL__, 'loginDomainActive', {
    configurable: true,
    get: function () {
      var p = location.pathname || '';
      return /\/i\/flow\//.test(p) || /\/(login|signup)(\/|$)/.test(p); // 覆盖 /i/flow/login、二次验证 challenge、signup 等全部流程
    }
  });
}

// pbs 图片 URL 拆解与三档构造（与 §7.4.2 原生 normalizePbsImageUrl 同规则）
function pbsUrls(src) {
  var noQuery = src.split('?')[0].replace(/:(small|medium|large|orig|4096x4096)$/, '');
  var m = noQuery.match(/\.(jpg|jpeg|png|webp)$/i);
  var ext = m ? m[1].toLowerCase().replace('jpeg', 'jpg') : 'jpg';
  var stem = m ? noQuery.slice(0, -m[0].length) : noQuery;
  var id = stem.split('/').pop() || '';
  var base = 'https://pbs.twimg.com/media/' + id;
  return {
    id: id,
    baseUrl: noQuery,
    urlOrig: base + '?format=' + ext + '&name=orig',
    urlLarge: base + '?format=' + ext + '&name=large',
    previewUrl: base + '?format=' + ext + '&name=small'
  };
}

function visualOrderSort(els) {
  var decorated = els.map(function (el, idx) {
    var r = el.getBoundingClientRect();
    return { el: el, top: r.top, left: r.left, domIdx: idx };
  });
  decorated.sort(function (a, b) {
    if (Math.abs(a.top - b.top) > 8) return a.top - b.top; // 同行容差 8px
    return a.left !== b.left ? a.left - b.left : a.domIdx - b.domIdx;
  });
  return decorated.map(function (d) { return d.el; });
}

// 第一层直接引用卡容器集合（忽略引用卡里再嵌套的第二层引用卡）
function firstLevelQuoteRoots(card) {
  var sel = '[data-testid="quoteTweet"], div[role="blockquote"]';
  var all = Array.prototype.slice.call(card.querySelectorAll(sel));
  return all.filter(function (q) {
    return !all.some(function (other) { return other !== q && other.contains(q); });
  });
}

function collectRawMediaInScope(card, rootNodes, scopeName, selfTweetInfo) {
  var items = [];
  rootNodes.forEach(function (root) {
    // 图片：root 本身是 tweetPhoto 或内部查找
    var photoBoxes = [];
    if (root.matches && root.matches('[data-testid="tweetPhoto"]')) photoBoxes.push(root);
    root.querySelectorAll('[data-testid="tweetPhoto"]').forEach(function (p) { photoBoxes.push(p); });
    photoBoxes.forEach(function (pb) {
      var img = pb.querySelector('img');
      if (!isValidTweetImage(img)) return;
      var u = pbsUrls(img.currentSrc || img.src);
      items.push({
        type: 'image', domContainer: pb, imageMediaKey: u.id, baseUrl: u.baseUrl,
        urlOrig: u.urlOrig, urlLarge: u.urlLarge, previewUrl: u.previewUrl
      });
    });
    // 视频：每个 video 归并到可点击媒体容器，Set 去重
    var seenBoxes = [];
    root.querySelectorAll('video').forEach(function (v) {
      var box = v.closest('[data-testid="videoPlayer"]') || v.closest('[data-testid="videoComponent"]') || v.parentElement;
      if (!box || seenBoxes.indexOf(box) >= 0) return;
      seenBoxes.push(box);
      var pImg = box.querySelector('img');
      var poster = (pImg && (pImg.currentSrc || pImg.src || '').indexOf('https://pbs.twimg.com/') === 0)
        ? (pImg.currentSrc || pImg.src).split('?')[0] : '';
      var vw = v.videoWidth || 0, vh = v.videoHeight || 0;
      var rect = box.getBoundingClientRect();
      items.push({
        type: 'video', domContainer: box,
        posterUrl: poster,
        domWidth: Math.round(vw || rect.width || 0),
        domHeight: Math.round(vh || rect.height || 0),
        width: Math.round(vw || 0),
        height: Math.round(vh || 0),
        kindGuess: (v.loop && v.muted) ? 'gif' : 'video' // 仅端内预估，最终 kind 以 /api/parse 结果为准
      });
    });
  });
  // 视觉排序后统一编号：mediaOrder=1..N，videoIndex 只数视频 1..M，imageIndex 1..K
  var sortedContainers = visualOrderSort(items.map(function (it) { return it.domContainer; }));
  var ordered = sortedContainers.map(function (c) { return items.filter(function (it) { return it.domContainer === c; })[0]; });
  var vSeq = 0, iSeq = 0;
  ordered.forEach(function (it, idx) {
    it.mediaOrder = idx + 1;
    it.sourceKind = scopeName;       // 'self' | 'quoted'
    it.isQuote = (scopeName === 'quoted');
    it.tweetId = selfTweetInfo.tweetId; // 注意：记录所属外层卡片 ID；quoted 时原生可另从引用卡提取
    it.tweetUrl = selfTweetInfo.tweetUrl;
    if (it.type === 'video') { vSeq += 1; it.videoIndex = vSeq; it.imageIndex = null; }
    else { iSeq += 1; it.imageIndex = iSeq; it.videoIndex = null; }
  });
  return ordered;
}

// 主采集入口：严格执行 O3（自身有媒体只取 self；自身无媒体才取第一层直接引用，标注 quoted）
function collectTweetMediaSnapshot(card, context) {
  var info = extractOwnStatusUrl(card);
  if (!info) return { tweetId: '', tweetUrl: '', isQuote: false, videoDomCount: 0, items: [] };
  // 收集非嵌套于引用边界的 self 媒体容器
  var selfRoots = [];
  card.querySelectorAll('[data-testid="tweetPhoto"], video').forEach(function (n) {
    if (classifyNodeOwnership(card, n) === 'self' && selfRoots.indexOf(n) < 0) selfRoots.push(n);
  });
  // 按最近公共媒体容器归组，避免 video 与其父容器重复
  var selfNormalized = [];
  selfRoots.forEach(function (n) {
    var c = n.tagName === 'VIDEO' ? (n.closest('[data-testid="videoPlayer"]') || n.closest('[data-testid="videoComponent"]') || n.parentElement)
                                  : n.closest('[data-testid="tweetPhoto"]');
    if (c && selfNormalized.indexOf(c) < 0 && classifyNodeOwnership(card, c) === 'self') selfNormalized.push(c);
  });
  var selfItems = collectRawMediaInScope(card, selfNormalized, 'self', info);
  if (selfItems.length > 0) {
    return { tweetId: info.tweetId, tweetUrl: info.tweetUrl, isQuote: false,
      videoDomCount: selfItems.filter(function (x) { return x.type === 'video'; }).length,
      items: selfItems, context: context || null };
  }
  // 自身纯文字 → 只找第一层直接引用卡
  var qRoots = firstLevelQuoteRoots(card);
  var quotedItems = qRoots.length ? collectRawMediaInScope(card, [qRoots[0]], 'quoted', info) : [];
  return { tweetId: info.tweetId, tweetUrl: info.tweetUrl, isQuote: quotedItems.length > 0,
    videoDomCount: quotedItems.filter(function (x) { return x.type === 'video'; }).length,
    items: quotedItems, context: context || null };
}

// 传给原生的纯 JSON 序列化（剥离 domContainer DOM 引用，防 WKScriptMessage 序列化循环引用崩溃）
function serializeMediaItem(it) {
  var o = {};
  for (var k in it) { if (Object.prototype.hasOwnProperty.call(it, k) && k !== 'domContainer') o[k] = it[k]; }
  return o;
}

function currentPageContext() {
  var path = location.pathname || '/';
  var ctxKey = 'other';
  if (path === '/home' || path.indexOf('/home') === 0) ctxKey = 'home:foryou';
  else if (path === '/explore' || path.indexOf('/explore/') === 0) ctxKey = 'explore:default';
  else if (path.indexOf('/search') === 0) ctxKey = 'search:' + location.search.slice(0, 120);
  else if (/\/status\/\d+/.test(path)) ctxKey = 'detail:' + (path.match(/\/status\/(\d+)/) || [])[1];
  else if (path.indexOf('/notifications') === 0) ctxKey = 'notifications';
  var originTab = path.indexOf('/notifications') === 0 ? 'notifications'
    : (path.indexOf('/explore') === 0 ? 'explore' : (path.indexOf('/search') === 0 ? 'search' : 'home'));
  return { url: location.href, contextKey: ctxKey, originTab: originTab, scrollTop: Math.round(window.scrollY || 0) };
}

// media-hook.js 使用的 4 个辅助接口
window.__XDL__.currentPageContext = currentPageContext;
window.__XDL__.classifyMediaInCard = function (card, node) {
  var info = extractOwnStatusUrl(card) || { tweetId: '', tweetUrl: '' };
  var own = classifyNodeOwnership(card, node); // 'self' | 'quotedNested'
  return {
    scope: own === 'self' ? 'self' : 'quoted',
    isQuote: own !== 'self',
    tweetId: info.tweetId,
    tweetUrl: info.tweetUrl
  };
};
// 说明：播放序列按被点元素所在归属层（自身层或引用层）返回该层序列，保证「点第 2 个播第 2 个」且索引不越界；
// 下载入队仍严格走 collectTweetMediaSnapshot 的 O3 规则（自身有媒体绝不混入引用媒体）。
window.__XDL__.collectImageSequenceForOwner = function (card, ownerInfo) {
  var snap = collectTweetMediaSnapshot(card, currentPageContext());
  var pool = (ownerInfo.scope === 'quoted' && !snap.isQuote)
    ? collectRawMediaInScope(card, firstLevelQuoteRoots(card).slice(0, 1), 'quoted', ownerInfo)
    : snap.items;
  return pool.filter(function (it) { return it.type === 'image' && it.sourceKind === ownerInfo.scope; });
};
window.__XDL__.collectVideoSequenceForOwner = function (card, ownerInfo) {
  var snap = collectTweetMediaSnapshot(card, currentPageContext());
  var pool = (ownerInfo.scope === 'quoted' && !snap.isQuote)
    ? collectRawMediaInScope(card, firstLevelQuoteRoots(card).slice(0, 1), 'quoted', ownerInfo)
    : snap.items;
  return pool.filter(function (it) { return it.type === 'video' && it.sourceKind === ownerInfo.scope; });
};

// 原生 → JS 批量同步下载按钮「队列中」蓝点（不重绘推文 DOM）
window.__xdlSetTweetQueueBadge = function (tweetId, hasActiveTask) {
  var btns = document.querySelectorAll('[data-xdl-injected="1"]');
  for (var i = 0; i < btns.length; i++) {
    var b = btns[i];
    // 虚拟列表复用节点可能未刷新 dataset，先实时核对当前卡片 tweetId
    var art = b.closest('article');
    var cur = art && window.__XDL__.extractOwnStatusUrl ? window.__XDL__.extractOwnStatusUrl(art) : null;
    var effectiveId = cur ? cur.tweetId : b.dataset.xdlTweetId;
    b.classList.toggle('xdl-in-queue', effectiveId === String(tweetId) ? !!hasActiveTask : false);
  }
};

// 注入下载按钮的专属点击监听（media-hook.js 对 [data-xdl-injected="1"] 主动放行，由这里消费并拦截冒泡）
if (!window.__XDL__.downloadBtnListenerBound) {
  window.__XDL__.downloadBtnListenerBound = true;
  document.addEventListener('click', function (e) {
    if (window.__XDL__.loginDomainActive) return;
    var btn = e.target && e.target.closest ? e.target.closest('[data-xdl-injected="1"]') : null;
    if (!btn) return;
    e.preventDefault(); e.stopPropagation(); if (e.stopImmediatePropagation) e.stopImmediatePropagation();
    if (btn.dataset.xdlParsing === '1') return; // 解析中忽略连点
    var card = btn.closest('article');
    if (!card) return;
    var info = extractOwnStatusUrl(card); // 点击瞬间实时重取，防虚拟列表复用串号
    if (!info) return;
    var snap = collectTweetMediaSnapshot(card, currentPageContext());
    window.__xdlBridgeSend('media.downloadTapped', {
      tweetId: info.tweetId,
      tweetUrl: info.tweetUrl,
      isQuote: snap.isQuote,
      items: snap.items.map(serializeMediaItem),
      videoDomCount: snap.videoDomCount,
      context: currentPageContext()
    });
  }, true);
}
```

> **虚拟列表 `article` 复用的最后一道防线**：上面的 `collectRawMediaInScope` 记录的是外层卡片 `tweetId`；若引用媒体被下载（`isQuote == true`），原生在收到 Bridge 消息后应依据 `tweetId + tweetUrl` 重新解析外层引用关系，并用 DOM 传来的 `quotedTweetUrl`（若有）或保持 O3「引用媒体归属到发起下载的推文批次」口径——文件命名与任务 `tweetId` 归属以 **PRD §6.6 命名前缀 `twitter_<tweetId>`** 为准（引用兜底任务 `sourceKind = quoted`，文件名中的 `<tweetId>` 沿用 PRD §6.6 规定；若 PRD 按来源推文 ID 命名则保持上面 `info.tweetId` 不变，两端用同一 `FileNamer` 单测锁定，切勿一端用引用 ID 一端用外层 ID）。本文统一采用：**`tweetId` / `fileName` 前缀恒为被点击下载按钮所属那条推文的 ID（外层卡片），`sourceKind = "quoted"` 标识内容取自引用媒体**，保证队列蓝点归属、按钮角标与去重键（`dedupeKey` 加 `sourceKind` 或按外层 `tweetId` 维度）一致不串号。

### 5.6 捕获阶段媒体点击拦截与网页全屏阻断（`media-hook.js`，AC-08 / AC-36）

**核心原则**：
- 监听加在 `window` 上，选项 `{ capture: true }`，保证在事件到达 X React 挂在 `document`/`root` 上的冒泡监听器**之前**执行。
- 命中媒体区才调用 `e.preventDefault(); e.stopPropagation(); if (e.stopImmediatePropagation) e.stopImmediatePropagation();`。
- 命中文字、`<time>`、作者头像/昵称链接、回复/转推/喜欢/书签按钮（`[data-testid="reply"]` 等）、我们注入的下载按钮（`[data-xdl-injected="1"]`）时**直接 `return`，绝不拦截**，让 X 正常执行 SPA 跳转/交互。

```js
(function () {
  if (window.__XDL__ && window.__XDL__.mediaHookReady) return;
  window.__XDL__ = window.__XDL__ || {};
  window.__XDL__.mediaHookReady = true;

  function findTweetCard(el) {
    if (!el || !el.closest) return null;
    var art = el.closest('article[data-testid="tweet"]') || el.closest('article');
    return art || null;
  }

  function onCaptureClick(e) {
    if (window.__XDL__.loginDomainActive) return; // 登录页不拦截
    var t = e.target;
    if (!t || t.nodeType !== 1) return;
    // 0. 我们自己注入的下载按钮、原生操作栏按钮一律放行给各自处理器
    if (t.closest('[data-xdl-injected="1"]') ||
        t.closest('[data-testid="reply"], [data-testid="retweet"], [data-testid="like"], [data-testid="bookmark"], [data-testid="share"], [data-testid="caret"]')) {
      return;
    }

    var card = findTweetCard(t);
    if (!card) return; // 非推文卡区域（如顶部横幅、用户头像墙）按普通链接处理

    // 1. 图片判定：命中 tweetPhoto 内的 img（排除 emoji/头像/外链卡）
    var photoBox = t.closest('[data-testid="tweetPhoto"]');
    if (photoBox && t.closest('img')) {
      var ownerInfo = window.__XDL__.classifyMediaInCard(card, photoBox);
      var imgs = window.__XDL__.collectImageSequenceForOwner(card, ownerInfo);
      if (imgs.length === 0) return;
      var tappedSrc = (t.currentSrc || t.src || '').split('?')[0];
      var tappedIndex = 0;
      for (var i = 0; i < imgs.length; i++) {
        if (imgs[i].baseUrl === tappedSrc || photoBox.contains(imgs[i].domEl) && imgs[i].domEl === t.closest('img')) {
          tappedIndex = i; break;
        }
      }
      stopEvent(e);
      window.__xdlBridgeSend('media.imageTapped', {
        tweetId: ownerInfo.tweetId,
        tweetUrl: ownerInfo.tweetUrl,
        isQuote: ownerInfo.isQuote,
        tappedIndex: tappedIndex,
        images: imgs.map(function (it) {
          return { urlOrig: it.urlOrig, urlLarge: it.urlLarge, previewUrl: it.previewUrl, imageIndex: it.imageIndex, mediaOrder: it.mediaOrder };
        }),
        context: window.__XDL__.currentPageContext()
      });
      return;
    }

    // 2. 视频判定：命中 video 标签、视频封面 poster 或播放按钮区域
    var videoEl = t.closest('video');
    var playerBox = t.closest('[data-testid="videoPlayer"]') ||
                    (videoEl ? (videoEl.closest('[data-testid="videoComponent"]') || videoEl.parentElement) : null) ||
                    t.closest('[data-testid="playButton"]');
    if (playerBox || videoEl) {
      // 排除误伤非当前卡外部引用（按 O3 取归属视频列表）
      var vOwner = window.__XDL__.classifyMediaInCard(card, playerBox || videoEl);
      var vids = window.__XDL__.collectVideoSequenceForOwner(card, vOwner);
      if (vids.length === 0) return;
      var targetVideoNode = videoEl || playerBox.querySelector('video');
      var vidPos = 0;
      for (var j = 0; j < vids.length; j++) {
        var box = vids[j].domContainer;
        if ((targetVideoNode && box.contains(targetVideoNode)) || box === playerBox) { vidPos = j; break; }
      }
      stopEvent(e);
      // 立即静音暂停被点到的网页视频，防止它已在后台缓冲出声
      window.__xdlPauseAllWebVideos();
      window.__xdlBridgeSend('media.videoTapped', {
        tweetId: vOwner.tweetId,
        tweetUrl: vOwner.tweetUrl,
        isQuote: vOwner.isQuote,
        videoIndex: vidPos + 1,             // 1 起，只数视频，对应 media_index！
        posterUrl: vids[vidPos].posterUrl || '',
        domWidth: Math.round(vids[vidPos].width || 0),
        domHeight: Math.round(vids[vidPos].height || 0),
        context: window.__XDL__.currentPageContext()
      });
    }
  }

  function stopEvent(e) {
    e.preventDefault();
    e.stopPropagation();
    if (e.stopImmediatePropagation) e.stopImmediatePropagation();
  }

  window.addEventListener('click', onCaptureClick, true);

  // 拦截网页全屏 API：O6 禁止 X 自带全屏播放器与浏览器 Fullscreen 弹层
  function blockFullscreenAPI(proto, methodName) {
    if (proto && proto[methodName]) {
      proto[methodName] = function () {
        window.__xdlBridgeSend('media.fullscreenBlocked', { method: methodName });
        return Promise.reject(new DOMException('Fullscreen is handled by native player', 'NotAllowedError'));
      };
    }
  }
  if (window.Element) {
    blockFullscreenAPI(Element.prototype, 'requestFullscreen');
    blockFullscreenAPI(Element.prototype, 'webkitRequestFullscreen');
  }
  // webkitEnterFullscreen 是 HTMLVideoElement 特有方法（iOS Safari / WKWebView 视频原生全屏按钮）
  if (window.HTMLVideoElement && HTMLVideoElement.prototype.webkitEnterFullscreen) {
    blockFullscreenAPI(HTMLVideoElement.prototype, 'webkitEnterFullscreen');
  }

  // 原生播放器打开期间由原生调用：暂停所有网页内视频（关闭后【不自动恢复】，防突然出声）
  window.__xdlPauseAllWebVideos = function () {
    var vs = document.querySelectorAll('video');
    for (var i = 0; i < vs.length; i++) { try { vs[i].pause(); } catch (_) {} }
  };

  // O6 播放守卫：原生播放器打开期间（window.__xdlNativePlayerActive === true）拦截所有网页 <video> play()（含静音自动循环），
  // 防止 X 控制条漏网点击、React 自动播放或 IntersectionObserver 自动起播在后台拉流；关闭后原生置回 false 且不自动恢复网页视频
  if (window.HTMLMediaElement && HTMLMediaElement.prototype.play && !window.__XDL__.playHookInstalled) {
    window.__XDL__.playHookInstalled = true;
    var origPlay = HTMLMediaElement.prototype.play;
    HTMLMediaElement.prototype.play = function () {
      if (window.__xdlNativePlayerActive === true) {
        return Promise.resolve();
      }
      return origPlay.apply(this, arguments);
    };
  }
})();
```

> **O6 补充：阻止网页 `<video>` 正片被意外拉起播放（已实现于上方 `play()` hook）**
> 捕获 click 已拦住绝大多数点击；但若用户点击位置是 X 自定义控制条（例如进度条滑块或音量键，被分类到非容器区域）仍可能触发内嵌播放。原生 `PlayerKit` 打开瞬间执行 `window.__xdlNativePlayerActive = true` 并调 `window.__xdlPauseAllWebVideos()`；`closeOnce()` Step 4 恢复方向阶段执行 `window.__xdlNativePlayerActive = false`（**不恢复网页视频播放**）。这样既保证 O6「打开原生播放器期间绝不出网页正片声音」，又完全隔离原生与网页两套解码器。

### 5.7 原生 JSBridge 协议与网关（`BridgeGateway`）

#### 5.7.1 统一信封与传输方式

为保证双向调用可追踪、超时可控、返回值结构化，统一使用如下 JSON 信封：

```jsonc
// JS → Native（异步请求-响应，requestId 由 JS 生成 UUID）
{
  "v": 1,
  "id": "3f6a8c1e-....",
  "method": "snapshot.lookup",
  "origin": "https://x.com",
  "ts": 1795591200123,
  "params": { "contextKey": "home:foryou", "operationName": "HomeTimeline", "cursor": "" }
}

// Native → JS 响应（WKScriptMessageHandlerWithReply 直接回传该字典，JS Promise resolve；ArkWeb 调 window.__xdlBridgeOnReply(id, resp)）
{
  "ok": true,
  "data": { /* 各方法自定义 */ }
}
// 失败响应
{ "ok": false, "error": { "code": "BRIDGE_FORBIDDEN_ORIGIN", "message": "Origin not allowed" } }
```

- **iOS 实现**：使用 `WKScriptMessageHandlerWithReply` 注册名为 `xdlBridge` 的 handler 到 `WKContentWorld.page`。页面内包装函数：
  `window.__xdlBridgeSend = function(method, params) { return window.webkit.messageHandlers.xdlBridge.postMessage({ v:1, id: crypto.randomUUID(), method:method, params:params||{}, origin: location.origin, ts: Date.now() }); };`
  注意：`postMessage` 在 `WKScriptMessageHandlerWithReply` 下**原生返回一个 Promise**，resolve 值就是原生 `replyHandler(dict, nil)` 传入的 `dict`，不需要 JS 再维护回调表，非常干净。
- **鸿蒙 ArkWeb 实现**：`javaScriptProxy` 注册到 `window.xdlBridge`，暴露方法 `postMessage(msgJsonStr: string): string`（或按 HarmonyOS API 12 支持的异步回调签名注册 `async` 回调对象）。若 ArkWeb `javaScriptProxy` 方法为同步返回字符串，则：
  - 轻量即时读取（如查询快照内存索引命中且 ≤ 1MB）可直接返回 JSON 字符串同步返回；
  - 重 IO 或需网络的方法采用「请求返回 `{ accepted: true }` + 原生完成后 `runJavaScript('window.__xdlBridgeResolve("<id>", ...)')`」回调模式。建议鸿蒙统一封装成 Promise 接口，由代理方法内部投递到 ArkTS TaskPool/主线程异步任务再 `runJavaScript` 回包。

#### 5.7.2 Bridge 方法清单

| 方法名 `method` | 方向 | 参数要点 | 返回 / 动作 | 允许的页面上下文 |
| --- | --- | --- | --- | --- |
| `media.downloadTapped` | JS→原生 | `tweetId, tweetUrl, items:[MediaDomItem], videoDomCount, context, isQuote` | 立即返回 `{ accepted:true }`；原生异步执行媒体构建后决定 Toast / 直接入队 / 弹 M-01 | 仅 `x.com`/`twitter.com` 业务容器（推文、搜索、主页、详情、通知内推文） |
| `media.downloadBtnStateRequest` | JS→原生 | `tweetIds: string[]` | 返回 `{ queueActiveTweetIds: [...] }`（批量同步蓝点，避免 N 次单查） | 同上 |
| `media.videoTapped` | JS→原生 | `tweetId, tweetUrl, videoIndex(>=1), posterUrl, domWidth, domHeight, context` | 立即打开 P-09 第三方播放器容器（≤100ms），原生异步解析片源 | 同上 |
| `media.imageTapped` | JS→原生 | `tweetId, tweetUrl, images:[...], tappedIndex, context` | 立即打开 P-10 原生图片查看器 | 同上 |
| `media.fullscreenBlocked` | JS→原生 | `method` | 记诊断日志；若当前无播放器打开，可轻提示或直接拉起对应视频原生播放器 | 同上 |
| `nav.routeChanged` | JS→原生 | `url, title, canGoBack, contextKey, subTab('foryou'/'following' 等)` | 原生更新顶栏标题、返回按钮高亮、`WebSessionState.lastUrl` 持久化 | 业务 WebView |
| `nav.openExternal` | JS→原生 | `url`（非 X 域 http/https） | push P-08 内置只读页（不在 P-08 注入桥） | 业务 WebView |
| `nav.sessionSuspect` | JS→原生 | `reason`（URL 跳 `/i/flow/login` 或 401/403 特征） | 触发 §4.1 Cookie 失效判定与处理 | 业务 WebView |
| `snapshot.record` | JS→原生 | `{ meta:{ contextKey, operationName, bizParamsCanonical, cursor, requestUrlNoQueryAuth }, transferId, seq, totalChunks, bodyChunk }`（单块 240KB） | 原生按 `transferId` 暂存分片（`isLast` 由原生按 `seq == totalChunks - 1` 判定；`owner_user_id` **强制取自 `SessionManager` 当前登录 userId，不信 JS 自报**）→ 全部到齐后异步写文件 + 事务更新索引（每块立即返回 `{ received:true }`） | 业务 WebView（仅 X GraphQL 域） |
| `snapshot.lookup` | JS→原生 | `{ contextKey, operationName, bizParamsCanonical, cursor, pageKind }` | 校验 `owner_user_id == 当前 twid userId` 后：未命中回 `{ hit:false }`；命中且 ≤1.2MB 回 `{ hit:true, body:"<json string>", fetchedAt, nextCursor }`；命中且 >1.2MB 回 `{ hit:true, transferId, totalBytes, chunkCount, fetchedAt }`（句柄 TTL 60s，最多同时缓存 4 个分片句柄） | 业务 WebView |
| `snapshot.readChunk` | JS→原生 | `{ transferId, seq }`（`0 <= seq < chunkCount`） | 返回 `{ bodyChunk, seq }`：原生将快照按 UTF-16 码元安全边界（不在代理对 surrogate pair 中间切开）预切为 ≤256KB 字符串块，支持随机访问，全部读完后立即释放该 `transferId` 内存 | 业务 WebView |
| `snapshot.pageReplayed` | JS→原生 | `{ operationName, cursor }` | 原生在内存游标链记录「已回放至 cursor」，异步更新 `snapshot_index.last_accessed_at`，并把当前回放链 `context_key` 标记为 `isProtected` 防 LRU 误删；返回 `{ ok:true }`（JS 侧 fire-and-forget 不等结果） | 业务 WebView |
| `snapshot.markFirstScreenReady` | JS→原生 | `{ anchorTweetId, renderedCount }` | 首屏快照回放后约 300ms（React 已 commit DOM）由 JS 上报；原生收到后下发执行 §6.6 `restoreAnchorPosition(...)` 位置锚点恢复 JS（3s 超时退化 `scrollTop`） | 业务 WebView |
| `nav.externalProtocol` | JS→原生（或原生导航拦截） | `mailto:`/`tel:`/`sms:` URL | 原生调系统能力打开（需用户确认或无感跳转由系统弹窗决定） | 所有业务容器 |

#### 5.7.3 安全网关四道防线（对应 AC-31 与 NFR）

1. **来源域校验（不能信 `params.origin` 字符串自报！）**：iOS 在 `WKScriptMessageHandlerWithReply` 回调里读取 `message.frameInfo.request.url` 与 `message.webView.url`，校验其 `scheme == "https"` 且 host 属于 `{ "x.com", "www.x.com", "mobile.x.com", "twitter.com", "www.twitter.com" }`（严格后缀白名单，拒绝 `evilx.com` 或 `x.com.evil.com`——判断方式 `host == "x.com" || host.hasSuffix(".x.com")`）；鸿蒙在消息回调中结合当前 `Web` 组件的 `getUrl()` 做同样白名单校验，并拒绝主 frame 之外的 iframe（iOS 校验 `message.frameInfo.isMainFrame == true`）调用敏感方法。
2. **方法白名单与参数 Schema 校验**：`method` 必须存在于上表；字符串参数长度上限（如 `tweetUrl <= 1024`、`tweetId` 纯数字长度 1–25、`bodyChunk` 单块 ≤ 384KB 字符串）；数值范围（`videoIndex >= 1`、`tappedIndex >= 0`）；数组长度（`items.count <= 64`）。校验失败直接回 `{ ok:false, error:{ code:"INVALID_PARAMS" } }` 并记脱敏日志，绝不抛未捕获异常导致闪退。
3. **外部网页容器物理隔离**：P-08 外部链接 WebView 使用独立的 `WKUserContentController`（不添加任何 `xdlBridge` handler）+ `nonPersistent()` 数据存储；P-05 登录容器不注入下载按钮与媒体脚本（不响应 `media.*` 方法）。
4. **路径与文件安全**：JS 传来的 `tweetId` 只能进入数据库或拼入 `tweetUrl` 文本，**绝不能直接用于拼接文件路径**；本地文件名只用系统生成的 `taskId`（UUID）或经 `FileNamer` 白名单字符过滤后的名称，杜绝 `../` 路径穿越。

### 5.8 站内链接、外部链接与原生顶栏行为（D4）

- **URL 导航拦截**（iOS `webView(_:decidePolicyFor:decisionHandler:)`，鸿蒙 `onLoadIntercept`）：
  - `about:blank`、`blob:`（媒体内部对象 URL，禁止作为页面顶层导航）按规则处理：顶层导航到非 http(s) 的 `blob:` 拒绝。
  - `mailto:` / `tel:` / `sms:` → `decisionHandler(.cancel)`（鸿蒙 `true` 拦截），交系统打开并捕获失败 Toast。
  - `http:` / `https:`：
    - Host 属于 X 白名单（`x.com` 后缀、`twitter.com` 后缀、`t.co` 短链——`t.co` 短链在 X 站内常用于外链跳转，先放行进内置浏览器流程或直接跟随后判域名：**策略定为** `t.co` 链接打开 P-08 内置只读页跟随 302 跳转，若 302 落到 `x.com` 则关闭 P-08 并在源业务 WebView 打开该 X URL，保持站内体验）→ 在当前 WebView 内正常导航（`allow`）。
    - 其他外部域名 → 拦截当前导航（`.cancel` / `true`），由 `RouterCoordinator` push **P-08 内置只读页**（顶栏显示域名、返回、刷新、「在 Safari / 系统浏览器打开」按钮）。用户主动点推文正文/作者/时间戳产生的 `x.com` 站内跳转一律放行当前 WebView SPA 路由。
- **原生顶栏返回按钮状态**：当前 Tab WebView 非根 URL 且 `canGoBack == true`（或处于通知/外链/登录子流程）时高亮可点；点击调 `goBack()`（`P-07`/`P-08` 则优先其自身内部返回，其次 pop 原生容器）。
- **原生刷新按钮**：点击调 `ManualRefreshCoordinator.refreshCurrent()`（见 §6.7），按钮图标旋转并 `isEnabled = false`（防连点），直到刷新成功回调、快照恢复完成或超时兜底结束才恢复。

---

## 6. D8 状态保活与冷启动接口快照录制回放引擎（S1 核心）

> 本章是 D8 与普通「WebView 不刷新」最大的技术分水岭：
> - **会话内保活**靠「保留 WebView 实例 + 隐藏不销毁 + SPA history 后退 + 原生模态覆盖」就能 100% 做到（对应 AC-10、AC-11、AC-12、AC-14、AC-15）。
> - **冷启动（杀进程重开）保活**（AC-16）不能只靠 HTTP 磁盘缓存，因为 X 的时间线数据来自带登录态的 GraphQL `fetch/XHR`，响应头通常是 `cache-control: no-cache, no-store, must-revalidate`，WebView 标准 HTTP 缓存根本不存或冷启动必回源验证。因此必须做 **GraphQL 接口响应录制与回放**：把 X 前端需要的 JSON 原样喂回给它，让 X 自己的 React 代码正常渲染虚拟列表，从而卡片点击、详情跳转、原生下载按钮注入、图片/视频预览**全部天然可用**（优于静态 HTML 截图方案）。

### 6.1 四种保活层级与降级关系

| 保活层级 | 触发场景 | 技术手段 | 是否发首屏网络请求 | 失败兜底 |
| --- | --- | --- | --- | --- |
| L1 · 容器热隐藏 | 底部 Tab 推文↔搜索↔下载↔设置来回切换 | 隐藏原 WebView（不销毁、不 stopLoading），恢复时取消隐藏并暂停网页声音 | **否** | 仅当 WebContent 进程已被系统杀死时降级 L4 |
| L2 · SPA 历史后退 | 首页进详情/主页/话题再返回（原生返回、X 页内返回、侧滑/系统手势） | `webView.goBack()` / `controller.goBack()`（等价 `history.back()`） | **否**（仅可能触发 X 自身内存态增量请求） | 若 X 自身因内部缓存驱逐重新拉详情接口属 X 正常行为，列表页不被卸载 |
| L3 · 原生媒体模态 | 打开/关闭第三方播放器（P-09）、图片查看器（P-10）、M-01 弹窗 | 原生模态盖在 WebView 上方；关闭时只释放原生播放器/图片资源 | **否**（严禁 reload/loadUrl/goBack/派发合成 click） | 不存在降级路径（纯原生层操作） |
| L4 · 持久快照回放 | 冷启动、WebContent 渲染进程被系统 jetsam / 退出后恢复 | 本地接口 JSON 快照通过拦截层返回 HTTP 200 → X React 正常渲染 → 锚点定位 | **回放期内不请求首屏列表接口**；图片封面 CDN 仍按需加载 | 快照缺失/损坏/版本不符/`ownerUserId` 不一致 → 直接正常联网加载 `lastUrl` 并重建快照 |

### 6.2 录制对象、GraphQL 请求特征与索引键规范化

#### 6.2.1 哪些请求值得录制

X 网页 GraphQL 接口的 URL 形如：

```text
POST https://x.com/i/api/graphql/<queryId>/<operationName>
GET  https://x.com/i/api/graphql/<queryId>/<operationName>?variables=<urlencoded JSON>&features=<urlencoded JSON>
```

> **关键事实**：URL 倒数最后一段 path 就是 **`operationName`**（例如 `HomeTimeline`、`HomeLatestTimeline`、`ExplorePage`、`SearchTimeline`、`TweetDetail`、`UserTweets`）。因此识别业务语义**不依赖每次发版会变的 `queryId`（32 位 hash）**，只需从 pathname 最后一段提取 `operationName` 并对白名单匹配。同时请求 JSON body（POST）里也通常含 `operationName` 与 `variables` 字段，两者交叉校验。

**录制的 `operationName` 白名单（可配置热更）**：

| 业务页面 | `operationName`（常见值，按包含/前缀匹配白名单集合） | 对应 `contextKey` 构造 |
| --- | --- | --- |
| 推文 Tab「为你推荐」 | `HomeTimeline` | `home:foryou` |
| 推文 Tab「正在关注」 | `HomeLatestTimeline` | `home:following` |
| 探索首页（搜索 Tab 根） | `ExplorePage` / `ExploreSidebar`（录主列表 `ExplorePage`） | `explore:default`（含子频道参数如 `trending`） |
| 搜索结果页 | `SearchTimeline` | `search:<searchType>:<base64url(原始关键词小写归一或原词)>`——关键词与类型必须隔离，严禁串台（PRD §5.5） |
| 推文详情与回复流 | `TweetDetail` | `detail:<tweetId>` |
| 个人主页推文列表（可选录制） | `UserTweets` / `UserMedia` | `profile:<userId>:<tabType>` |

**明确不录制的接口**：`AddToTweetList`、点赞/转推 mutation（`FavoriteTweet`、`CreateRetweet`）、通知标记已读、私信、设置变更等写操作或会改变用户账号状态的接口——**回放拦截只作用于 GET 和白名单内的纯查询型时间线 POST（且 method、URL、参数完全匹配）**，绝不拦截任何写操作！

#### 6.2.2 业务主参数 `bizParamsCanonical` 规范化（忽略随机抖动字段）

直接拿完整 `variables` JSON 当 key 会导致每次请求因为 `count` 或随机参数不同而失配。规范化算法：

1. 解析 `variables` 为字典 `V`；
2. **删除忽略键**：`count`（分页大小差值）、`withDownvotePerspective`、`withForumPost`、`withCandidateNofollow`、`withReactionsMetadata`、`withReactionsMetadataItemTypes`、`includePromotedContent`（可选保留，若广告影响结构可统一忽略）及任何以 `include` 开头的布尔展示开关（保留会改变业务主集的布尔值如 `isSearch` 慎重——采用**白名单保留键**比黑名单更稳）：
   - 对 `HomeTimeline` / `HomeLatestTimeline`：**`bizParams` 固定为 `{}`（空对象）**，首页子流已由 `contextKey` 区分。
   - 对 `SearchTimeline`：只保留 `{ "rawQuery": V.rawQuery, "product": V.product }`（`product` 为 `Top`/`Latest`/`People`/`Media` 等结果类型）。
   - 对 `TweetDetail`：只保留 `{ "tweetId": V.tweetId, "focalTweetId": V.focalTweetId }`。
   - 对 `UserTweets`：只保留 `{ "userId": V.userId }`。
   - 对 `ExplorePage`：只保留 `{ "withDmReferral": false }` 或 `{}`（子频道上下文由 contextKey 承担）。
3. 递归按字典 key 字典序排序，序列化成**紧凑无空格 JSON 字符串**得到 `bizParamsCanonical`（如 `{"product":"Top","rawQuery":"星空"}`）。
4. **游标 `cursor`**：若请求是**首屏**（URL `variables` 中 `cursor` 为 null/空且 body 中 `cursor` 也为空），索引键中 `cursor = ""`（首屏固定空游标键）；若是翻页请求，取 `variables.cursor`（或 POST body 顶层 `variables.cursor`）字符串作为索引键的 `cursor` 字段。

因此主索引键精确定义为：
```text
SnapshotKey = SHA256_HEX( schemaVersion + "|" + contextKey + "|" + operationName + "|" + bizParamsCanonical + "|" + cursor )
```
注意：索引键里存一份**人类可读的明文字段**（`contextKey`, `operationName`, `bizParamsCanonical`, `cursor`）方便调试和按游标精确查找，`keyHash` 做主键/唯一索引即可。

#### 6.2.3 下一页游标 `nextCursor` 提取算法（对 X GraphQL 结构漂移容错）

X GraphQL 返回体结构一般是 `data.<operationKey>.timeline.instructions[]`（部分新版为 `timeline_add_entries` 等 instruction `type`），其中 `entries` 或 `entry` 里包含 `content.cursorType == "Bottom"` 或 `entryId` 以 `cursor-bottom-` 开头的游标 entry，`value` 字段即下一页游标字符串。

采用**递归有界深度遍历（maxDepth=16，限制总访问节点数 ≤ 20,000 防异常大 JSON 卡死）**查找 `cursor-bottom-`：

```text
extractBottomCursor(jsonObj):
  stack = [jsonObj], visited = 0
  while stack not empty and visited < 20000:
    node = stack.pop(); visited++
    if node is Dictionary:
      if node["entryId"] is String and node["entryId"].startsWith("cursor-bottom-"):
          v = findNestedValue(node, key: "value")   // 常见路径 content.value 或 itemContent.value
          if v is non-empty String: return v
      // 备选语义特征：content.cursorType == "Bottom" 的同层 value
      content = node["content"]
      if content is Dictionary and content["cursorType"] == "Bottom":
          if content["value"] is non-empty String: return content["value"]
      push all child values onto stack (跳过 "user_results"/"tweet_results" 深层也可，但浅层优先队列 BFS 更快找到顶层 timeline entry)
    else if node is Array:
      push elements onto stack (用先进先出队列 BFS 优先扫顶层 instructions/entries，几轮就能命中 cursor-bottom)
  return nil
```
实现用**广度优先队列 BFS**（而不是 DFS），因为 `cursor-bottom` 通常位于 JSON 顶层不远的 `timeline.instructions[i].entries[last]`，BFS 几层就能命中，性能最优。

### 6.3 快照存储格式与体积控制

**落盘结构（双端逻辑一致）**：

| 存储介质 | 存什么 | 约束与加密 |
| --- | --- | --- |
| 本地关系数据库表 `snapshot_index`（DDL 见 §11.2） | `id/keyHash`、`owner_user_id`、`context_key`、`operation_name`、`biz_params_canonical`、`cursor`、`next_cursor`、`file_path`、`byte_size`、`fetched_at`、`last_accessed_at`、`schema_version` | 索引本身只存元数据，不存大 JSON 文本；数据库文件加密（iOS 文件保护类 `NSFileProtectionCompleteUntilFirstUserAuthentication` 或 SQLCipher；鸿蒙 `relationalStore` 加密库） |
| 加密文件目录 `Snapshots/<ownerUserId>/<keyHash>.json` | 完整接口响应 JSON **原文**（不改写 URL、不改字段，保证回放时 X 前端签名校验/字段校验完全兼容）+ 不写 Cookie 和请求 Header | 文件级保护属性同上（iOS `NSFileProtectionCompleteUntilFirstUserAuthentication`）；鸿蒙应用私有沙箱目录默认加密，可叠加应用层 AES-GCM 文件加密（密钥存 HUKS）提升离线安全性 |

- **不存的字段**：请求原始 Header（含 Cookie、Authorization Bearer、ct0 token）、Cookie 字符串。回放构造 HTTP 200 `Response` 时由页面自己的 `fetch` 机制处理 Headers（如 CORS `content-type: application/json`）。
- **体积与淘汰**：
  - 上限 `snapshotMaxBytes` 默认 **200 MB**（设置可选 100 / 200 / 500 MB）。
  - 每次写入新快照后触发一次异步 `enforceQuota()`：统计当前 `ownerUserId` 下所有快照文件总大小；超过上限时按 `last_accessed_at` 升序（LRU，最久未访问先删）淘汰**非当前正在回放上下文链**（当前正在回放的 `contextKey` 首屏及当前游标链上的页标记 `isProtected = true` 暂不删，或最后才删）的旧页记录与文件。
  - 冷启动回放加速：把当前 `contextKey` 的首屏快照 JSON 解析结果或原文在回放会话开启时预读进内存（单页通常 200KB–1.5MB），连续翻页已访问页保留最近 8 页内存 LRU（约 ≤12MB 内存），避免滚动加载更多时频繁磁盘 IO 导致掉帧。

### 6.4 双平台拦截与回放技术实现

```mermaid
sequenceDiagram
    participant P as X React 前端 (页面 JS 世界)
    participant H as 页面注入层 (fetch/XHR Hook 或 ArkWeb 拦截)
    participant B as BridgeGateway / Native SnapshotStore
    participant D as 本地快照库 (内存索引 + 加密文件)

    Note over B,D: 冷启动准备（loadUrl 之前完成）
    B->>D: 加载当前 ownerUserId 的 snapshot_index 到内存字典<br/>检查 twid userId == snapshot.ownerUserId
    B->>H: 下发 ReplayContext{ contextKey, currentCursor="", mode="snapshot" }

    Note over P,D: 首屏请求到达
    P->>H: fetch(".../graphql/<qid>/HomeTimeline?variables=...")
    H->>H: 解析 operationName=HomeTimeline, cursor="", bizParams={}
    H->>B: snapshot.lookup(contextKey, operationName, bizParams, cursor="")
    B->>D: 按唯一键查索引并读文件原文
    alt 命中首屏快照
        D-->>B: JSON 原文（1.2 MB）
        B-->>H: 返回快照原文（iOS WithReply 直接 resolve；超大分片见注）
        H-->>P: 构造标准 200 Response(JSON, headers: content-type=application/json) 交回 fetch Promise
        Note over P: X React 当作正常后端响应渲染时间线<br/>URL 不变、虚拟列表与跳转完整工作
    else 未命中（无快照 / 已退出回放）
        H-->>P: 放行执行原始原生 fetch/XHR 走真实网络
        H->>B: 响应回来后 clone() 读 body → snapshot.record(...) 异步录制
    end

    Note over P,D: 用户继续下滑翻页（cursor = "DAADDA..."）
    P->>H: fetch(".../HomeTimeline", variables.cursor = cursor1)
    H->>B: snapshot.lookup(..., cursor=cursor1)
    alt 快照库存在 cursor1 对应页
        B-->>H: 返回 cursor1 页快照（其内 next_cursor = cursor2）
        H-->>P: 本地回放拼接第 2 页，列表自然向下延伸
    else 本地快照链尽头（cursor1 不在库中）
        H-->>P: 放行真实网络请求（属用户主动下滑触发的加载更多）
        H->>B: 录制新真实响应为 cursor1 页，更新前页 next_cursor 指针，写入快照库
    end
```

#### 6.4.1 iOS 实现（`WKContentWorld.page` hook `fetch` 与 `XMLHttpRequest`）

WKWebView **没有公开 API 拦截普通 `https://x.com/...` 子资源请求**（`WKURLSchemeHandler` 只能拦截自定义 scheme，私有 API `NSURLProtocol` 不可靠且会被 App Review 拒，个人侧载也不建议依赖私有 API）。因此 iOS 必须在**页面 JS 世界（`.page`）的 document start** hook `window.fetch` 和 `XMLHttpRequest`：

1. **注册原生异步桥**：
   ```swift
   // 在创建 WKWebViewConfiguration 时（业务容器专用 contentController）
   contentController.addScriptMessageHandler(
       BridgeMessageHandler(target: bridgeGateway), // 实现 WKScriptMessageHandlerWithReply
       contentWorld: .page,
       name: "xdlBridge"
   )
   // 回调签名：
   // func userContentController(_ userContentController: WKUserContentController,
   //     didReceive message: WKScriptMessage,
   //     replyHandler: @escaping (Any?, String?) -> Void)
   ```
   - 成功时调 `replyHandler(responseDictionary, nil)`（`responseDictionary` 直接是 JSON 兼容字典，其中 `"body"` 字段放响应 JSON 字符串）；
   - 失败时调 `replyHandler(nil, "ERR_CODE")`（JS Promise reject）。
   - **分片返回注意**：若单页快照 JSON 超过 ~1.5 MB，建议原生返回 `{ hit: true, transferId, totalBytes, chunkCount }` 并由 JS 用同一桥并发/循环调 `snapshot.readChunk(transferId, seq)` 拉取 256KB 分片拼字符串，避免单次 WKScriptMessage 跨进程序列化大字符串卡顿主线程；常规时间线页（50–100 条 ≈ 300KB–1MB）直接单次返回即可（上限阈值设为 1.2MB 自动切分片）。
   - **超时保护**：JS 调 `snapshot.lookup` 时包一层 `Promise.race([bridgePromise, timeout(1500ms)])`——若原生查询超时未响应，**自动降级放行真实网络 fetch**，绝不让 X 页面永远卡在骨架屏 loading！

2. **页面世界核心 hook 骨架（`snapshot-hook.js`）**：

```js
(function () {
  if (window.__XDL__ && window.__XDL__.snapHookInstalled) return;
  window.__XDL__ = window.__XDL__ || {};
  window.__XDL__.snapHookInstalled = true;

  var state = {
    replayEnabled: false,        // 仅冷启动快照恢复窗口期为 true；手动刷新后设为 false
    contextKey: '',              // 当前页面快照上下文，如 home:foryou
    protectedAnchorIds: {},      // 防程序化跳顶
    lockScrollUntil: 0,
    seq: 0
  };
  window.__XDL__.snapState = state;

  var origFetch = window.fetch.bind(window);
  var origOpen = XMLHttpRequest.prototype.open;
  var origSend = XMLHttpRequest.prototype.send;

  // 0. 抑制 Service Worker 旁路（防止 SW 自行 fetch 绕过 window.fetch hook）
  if (navigator.serviceWorker && navigator.serviceWorker.register) {
    try {
      navigator.serviceWorker.register = function () {
        return Promise.reject(new DOMException('Service worker disabled by app container', 'SecurityError'));
      };
    } catch (_) {}
  }

  // 从 URL 或 POST body 解析 GraphQL 请求元信息
  function parseGraphQLRequest(input, init) {
    try {
      var urlStr = (typeof input === 'string') ? input : (input && input.url);
      if (!urlStr || urlStr.indexOf('/i/api/graphql/') === -1) return null;
      var u = new URL(urlStr, location.origin);
      if (u.hostname !== 'x.com' && u.hostname !== 'twitter.com' && !u.hostname.endsWith('.x.com')) return null;
      var parts = u.pathname.split('/').filter(Boolean); // ['i','api','graphql',queryId,operationName]
      var idx = parts.indexOf('graphql');
      if (idx < 0 || !parts[idx + 2]) return null;
      var opName = parts[idx + 2];
      var method = ((init && init.method) || (input && input.method) || 'GET').toUpperCase();
      if (method !== 'GET' && method !== 'POST') return null;

      var vars = {};
      if (u.searchParams.get('variables')) {
        try { vars = JSON.parse(u.searchParams.get('variables')); } catch (_) {}
      }
      if (method === 'POST' && init && typeof init.body === 'string') {
        try {
          var b = JSON.parse(init.body);
          if (b && b.variables) vars = b.variables;
          if (b && b.operationName) opName = b.operationName;
        } catch (_) {}
      }
      return { opName: opName, vars: vars, method: method, url: u.href };
    } catch (_) { return null; }
  }

  function canonicalize(opName, vars) {
    var keep = {};
    if (opName === 'SearchTimeline') {
      keep.rawQuery = vars.rawQuery || '';
      keep.product = vars.product || 'Top';
    } else if (opName === 'TweetDetail') {
      keep.tweetId = vars.tweetId || vars.focalTweetId || '';
      keep.focalTweetId = vars.focalTweetId || vars.tweetId || '';
    } else if (opName === 'UserTweets') {
      keep.userId = vars.userId || '';
    } else {
      // HomeTimeline / HomeLatestTimeline / ExplorePage 主集由 contextKey 决定，bizParams 归一为空对象
      keep = {};
    }
    // key 字典序紧凑序列化
    var keys = Object.keys(keep).sort();
    var pairs = keys.map(function (k) { return JSON.stringify(k) + ':' + JSON.stringify(keep[k]); });
    return '{' + pairs.join(',') + '}';
  }

  function allowedOp(opName) {
    return /^(HomeTimeline|HomeLatestTimeline|ExplorePage|SearchTimeline|TweetDetail|UserTweets)$/.test(opName);
  }

  function lookupSnapshot(meta) {
    var p = window.__xdlBridgeSend('snapshot.lookup', {
      contextKey: state.contextKey,
      operationName: meta.opName,
      bizParamsCanonical: canonicalize(meta.opName, meta.vars),
      cursor: (meta.vars.cursor || ''),
      pageKind: meta.vars.cursor ? 'page' : 'first'
    });
    return Promise.race([
      p,
      new Promise(function (_, rej) { setTimeout(function () { rej(new Error('lookup_timeout')); }, 1500); })
    ]);
  }

  // 大响应分片还原：≤1.2MB 原生直返 data.body；>1.2MB 原生返回 { transferId, chunkCount }，JS 按 256KB 分片拉取拼接
  function readSnapshotBody(data) {
    if (!data) return Promise.resolve(null);
    if (typeof data.body === 'string') return Promise.resolve(data.body);
    if (!data.transferId || !data.chunkCount || data.chunkCount > 64) return Promise.resolve(null);
    var parts = new Array(data.chunkCount);
    var chain = Promise.resolve();
    for (var s = 0; s < data.chunkCount; s++) {
      (function (seq) {
        chain = chain.then(function () {
          return window.__xdlBridgeSend('snapshot.readChunk', { transferId: data.transferId, seq: seq });
        }).then(function (r) {
          if (!r || !r.ok || !r.data || typeof r.data.bodyChunk !== 'string') throw new Error('chunk_missing');
          parts[seq] = r.data.bodyChunk;
        });
      })(s);
    }
    var assembled = chain.then(function () { return parts.join(''); });
    // 分片读取整体最多 4 秒，超时宁可放行真实网络也不能让 X 骨架屏卡死
    return Promise.race([
      assembled,
      new Promise(function (_, rej) { setTimeout(function () { rej(new Error('read_chunks_timeout')); }, 4000); })
    ]);
  }

  var firstScreenNotified = false;
  function notifyFirstScreenRendered(cursorVal) {
    if (firstScreenNotified || cursorVal) return; // 仅首屏（空 cursor）通知一次
    firstScreenNotified = true;
    setTimeout(function () {
      var rendered = document.querySelectorAll('article[data-testid="tweet"]').length;
      window.__xdlBridgeSend('snapshot.markFirstScreenReady', { anchorTweetId: '', renderedCount: rendered });
    }, 300); // 等 X React commit 首屏 DOM 后再由原生下发 §6.6 锚点恢复脚本
  }

  // 异步读取完整 body 字符串（用于录制 XHR/fetch 响应原文，不修改返回给 X 的响应）
  function recordResponse(meta, status, bodyText, responseUrl) {
    if (status !== 200 || !bodyText || bodyText.length < 32 || bodyText.length > 8 * 1024 * 1024) return;
    // 用前 512 字符粗略判断是有效 JSON 对象而非错误 HTML
    if (bodyText.trim().charAt(0) !== '{') return;
    var transferId = 'tr_' + Date.now() + '_' + (++state.seq);
    var CHUNK = 240 * 1024;
    var totalChunks = Math.ceil(bodyText.length / CHUNK);
    var chain = Promise.resolve();
    for (var i = 0; i < totalChunks; i++) {
      (function (seqIdx, chunkStr) {
        chain = chain.then(function () {
          return window.__xdlBridgeSend('snapshot.record', {
            meta: {
              contextKey: state.contextKey,
              operationName: meta.opName,
              bizParamsCanonical: canonicalize(meta.opName, meta.vars),
              cursor: meta.vars.cursor || '',
              requestUrlNoQueryAuth: meta.url.split('?')[0] // 不存敏感 query
            },
            transferId: transferId, seq: seqIdx, totalChunks: totalChunks,
            bodyChunk: chunkStr
          });
        }).catch(function () { /* 录制失败静默忽略，绝不影响用户浏览 */ });
      })(i, bodyText.slice(i * CHUNK, (i + 1) * CHUNK));
    }
  }

  // 1. hook fetch
  window.fetch = function (input, init) {
    var meta = parseGraphQLRequest(input, init);
    if (!meta || !allowedOp(meta.opName)) return origFetch(input, init);

    if (state.replayEnabled) {
      return lookupSnapshot(meta).then(function (res) {
        if (res && res.ok && res.data && res.data.hit) {
          return readSnapshotBody(res.data).then(function (bodyText) {
            if (typeof bodyText === 'string') {
              // 通知原生已回放一页，供原生推进游标链状态与 LRU 访问时间
              window.__xdlBridgeSend('snapshot.pageReplayed', { operationName: meta.opName, cursor: meta.vars.cursor || '' });
              notifyFirstScreenRendered(meta.vars.cursor || '');
              return new Response(bodyText, {
                status: 200,
                statusText: 'OK',
                headers: { 'Content-Type': 'application/json; charset=utf-8', 'X-XDL-Snapshot': '1' }
              });
            }
            return doRealFetchAndRecord(input, init, meta);
          }, function () { return doRealFetchAndRecord(input, init, meta); });
        }
        // 本地无该游标快照 → 用户下滑翻页链尽头，放行真实请求并录制新页
        return doRealFetchAndRecord(input, init, meta);
      }).catch(function () {
        return doRealFetchAndRecord(input, init, meta);
      });
    }
    return doRealFetchAndRecord(input, init, meta);
  };

  function doRealFetchAndRecord(input, init, meta) {
    return origFetch(input, init).then(function (resp) {
      // 只 clone 读文本异步录制，原 resp 原封不动返回给 X
      try {
        resp.clone().text().then(function (txt) { recordResponse(meta, resp.status, txt, resp.url); });
      } catch (_) {}
      return resp;
    });
  }

  // 2. hook XMLHttpRequest（X 部分接口或降级路径使用 XHR）
  XMLHttpRequest.prototype.open = function (method, url) {
    this.__xdlMeta = parseGraphQLRequest(String(url), { method: method });
    return origOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function (body) {
    var xhr = this;
    var meta = xhr.__xdlMeta;
    if (!meta || !allowedOp(meta.opName)) return origSend.apply(this, arguments);

    // XHR 回放需替换底层请求：用 fetch 包装后通过 Object.defineProperty 伪造 XHR readyState/responseText
    if (state.replayEnabled) {
      lookupSnapshot(meta).then(function (res) {
        if (res && res.ok && res.data && res.data.hit) {
          readSnapshotBody(res.data).then(function (text) {
            if (typeof text === 'string') {
              deliverSyntheticXHR(xhr, text);
              window.__xdlBridgeSend('snapshot.pageReplayed', { operationName: meta.opName, cursor: meta.vars.cursor || '' });
              notifyFirstScreenRendered(meta.vars.cursor || '');
            } else {
              runRealXHR(xhr, meta, body);
            }
          }, function () { runRealXHR(xhr, meta, body); });
        } else {
          runRealXHR(xhr, meta, body);
        }
      }).catch(function () { runRealXHR(xhr, meta, body); });
      return;
    }
    runRealXHR(xhr, meta, body);
  };

  function deliverSyntheticXHR(xhr, text) {
    setTimeout(function () {
      try {
        Object.defineProperty(xhr, 'readyState', { value: 4, configurable: true });
        Object.defineProperty(xhr, 'status', { value: 200, configurable: true });
        Object.defineProperty(xhr, 'statusText', { value: 'OK', configurable: true });
        Object.defineProperty(xhr, 'responseText', { value: text, configurable: true });
        Object.defineProperty(xhr, 'response', { value: text, configurable: true });
        if (typeof xhr.onreadystatechange === 'function') xhr.onreadystatechange(new Event('readystatechange'));
        if (typeof xhr.onload === 'function') xhr.onload(new Event('load'));
        xhr.dispatchEvent(new Event('readystatechange'));
        xhr.dispatchEvent(new Event('load'));
        xhr.dispatchEvent(new Event('loadend'));
      } catch (_) {}
    }, 0);
  }

  function runRealXHR(xhr, meta, body) {
    // 注意：若 open 尚未执行真实请求（上面 replayEnabled 分支没调 origOpen），需要先调 origOpen
    if (xhr.readyState === 0) origOpen.call(xhr, meta.method, meta.url, true);
    xhr.addEventListener('loadend', function () {
      try {
        if (xhr.status === 200 && typeof xhr.responseText === 'string') {
          recordResponse(meta, xhr.status, xhr.responseText, xhr.responseURL);
        }
      } catch (_) {}
    }, { once: true });
    origSend.call(xhr, body);
  }

  // 3. 回放恢复期抑制非用户手势程序化跳顶（窗口期由原生开启，默认 4s）
  var origScrollTo = window.scrollTo;
  window.scrollTo = function (x, y) {
    if (Date.now() < state.lockScrollUntil) {
      var top = (typeof x === 'object' && x !== null) ? x.top : y;
      if ((top || 0) === 0) return; // 忽略程序性 scrollTo(0,0)，用户真实触摸滚动不走 window.scrollTo
    }
    return origScrollTo.apply(window, arguments);
  };

  window.__XDL__.setSnapshotReplay = function (enabled, contextKey) {
    state.replayEnabled = !!enabled;
    if (contextKey) state.contextKey = contextKey;
  };
})();
```

> **iOS 实注**：若某次 X 改版弃用 `fetch` 全走 `fetch` 流式响应（ReadableStream），`Response` 构造传字符串完全兼容 `res.json()` / `res.text()` / `res.clone()`，因为 X 拿到的是标准 WHATWG `Response` 实例。XHR 合成路径需注意真实未命中分支之前不要提前调 `origOpen`（上面代码已按 `readyState === 0` 补调保证正确）。

#### 6.4.2 HarmonyOS NEXT（ArkWeb）实现（`onInterceptRequest` 原生拦截 + JS 辅助）

ArkWeb 相比 WKWebView 的核心优势是提供 `onInterceptRequest(event)` 回调，可在原生 ArkTS 层直接决定是否用本地 `WebResourceResponse` 替换网络请求。

- **工作流**：
  1. 冷启动回放会话开启时，原生 `SnapshotStore` 已把当前 `contextKey` 相关的索引（含首屏 `cursor=""` 与后续 `nextCursor` 链）预加载到内存 `Map<String, SnapshotIndexEntry>`。
  2. `Web` 组件设置 `.onInterceptRequest((event) => { ... })`：
     - 读取 `event.request.getRequestUrl()`，仅拦截 path 包含 `/i/api/graphql/` 且 `operationName` 在回放白名单内、且非写操作的请求；
     - 解析 URL query 的 `variables`（POST body 在 `onInterceptRequest` 里不一定能完整读取，**这是 S1 预研必须实测的点**：若 X 首页 GraphQL 用 POST 且 ArkWeb `onInterceptRequest` 拿不到 POST body 中的 `variables.cursor`，则在 JS 世界同时注入上面 `fetch/XHR` hook 方案统一处理，与 iOS 保持同一套代码路径——**因此架构上建议双端共用 JS 世界 hook 方案作为主路径，ArkWeb `onInterceptRequest` 作为可拦截 GET 时的加速补充**）；
     - 命中快照：构造 `WebResourceResponse()`，`setResponseData(bodyText)`、`setResponseMimeType('application/json')`、`setResponseEncoding('utf-8')`、`setResponseStatusCode(200)`（若 API 提供）、`setResponseHeader` 写入 `Content-Type: application/json; charset=utf-8`，返回该对象；
     - 未命中：返回 `null` 放行真实网络。
  3. **文件读取线程约束**：`onInterceptRequest` 要求快速返回。严禁在回调里同步打开数据库查询 SQL！必须先查内存索引字典拿到 `file_path` 与预读缓存；小文件（<2MB）同步 `fileIo.openSync` + `readSync` 到预分配 `ArrayBuffer` 一般 <2ms 可接受；同时准备内存 LRU 缓存最近 8 页原文，翻页回放零磁盘 IO。
  4. 录制路径在 ArkWeb 同样用 `snapshot-hook.js` 的 JS hook（`snapshot.record` 通过 `javaScriptProxy` 传给原生异步 TaskPool 写文件），双端一份录制代码，行为完全一致。

### 6.5 快照回放状态机与连续翻页游标链衔接

```mermaid
stateDiagram-v2
    [*] --> IdleOnline : 正常联网模式（回放关闭，录制开启）
    IdleOnline --> PreparingReplay : 冷启动检测到有可用快照且 ownerUserId 匹配
    PreparingReplay --> SnapshotReplaying : 注入脚本就绪 + setSnapshotReplay(true, contextKey) + loadUrl(lastUrl 或根URL)
    PreparingReplay --> IdleOnline : 快照损坏/版本不符 → 降级联网加载

    SnapshotReplaying --> SnapshotReplaying : 首屏与已缓存游标页命中本地（回放 JSON，不请求首屏接口）
    SnapshotReplaying --> CatchingUpTail : 下滑请求 cursor 超出本地快照链（首次游标未命中）
    CatchingUpTail --> IdleOnline : 新真实响应拼接成功并写入快照（标记 context 已接入最新尾部，回放保护结束或保持混合模式）

    SnapshotReplaying --> Refreshing : 用户点顶栏刷新 / 下拉刷新
    CatchingUpTail --> Refreshing : 用户手动刷新
    IdleOnline --> Refreshing : 用户手动刷新

    Refreshing --> SnapshotReplaying : 极端异常兜底（可选）/ 一般走 IdleOnline
    Refreshing --> IdleOnline : 刷新成功（根时间线滚到顶部）→ 用新首屏覆盖快照首屏与游标链，清旧游标链孤儿页
    Refreshing --> RollbackRestore : 刷新进入错误页 / 15–20s 超时 / 白屏 → 用刷新前备份 manifest 恢复旧快照链
    RollbackRestore --> SnapshotReplaying : 恢复旧快照回放并 Toast「刷新失败，已为你保留原内容」

    SnapshotReplaying --> IdleOnline : 会话内导航到其他 context（详情返回非根列表仍优先 SPA goBack，不触发重新加载）
```

**连续翻页无缝拼接算法（旧游标链 + 新尾页）**：
- 每个快照页都记录了它的 `nextCursor`（来自 JSON 里的 `cursor-bottom`）。
- 在本地快照回放过程中，X 前端拿到第 1 页（快照）后会自动使用第 1 页里的 `nextCursor = C1` 发起第 2 页请求。
- 端上收到 `(contextKey, cursor=C1)` 的 `snapshot.lookup`：直接按 `(contextKey, operationName, bizParams, cursor=C1)` 查索引（**不依赖前页是否刚回放**），有就回放第 2 页；第 2 页里的 `nextCursor = C2` 又被 X 用于请求第 3 页——**因此游标链是链式自维持的**，完全按 X 自身的分页协议咬合。
- 当某个 `cursor=Ck` 在库中查不到：
  - 如果请求来源是**用户继续下滑触发的加载更多**（非首屏自动刷新、非 X 页面自己后台发起的 refresh 请求）：放行真实网络请求，录制返回的新页（其请求游标为 `Ck`），并把库中「`next_cursor == Ck` 的上一页」的关联关系保持自然（无需改上一页 JSON，因为上一页 JSON 里的 `next_cursor` 本来就是 `Ck`，新页请求参数游标也正是 `Ck`——完美闭环！），随后转入「混合尾部模式」（`replayEnabled` 对已有快照游标继续本地回放，对新游标放行网络）。
  - **特例**：回放后用户**刷新或切子流**（`forYou ↔ following`）时，子流切换 `contextKey` 立即切到 `home:foryou` / `home:following` 并检查对应子流快照是否存在：有快照则该子流也可回放（PRD §5.4：切子流各自记录快照上下文，切回不强制 reload；X 自身 SPA 切子流若触发网络请求，回放开启时返回对应子流首屏快照即可）。

### 6.6 位置锚点记录与恢复算法（精度 ≤2px 目标）

**为什么不只存 `scrollTop`**：X 虚拟列表会回收屏幕外 DOM 并动态调整前后 spacer 高度，图片加载完成后高度也会微变；冷启动时字体/图片未加载完，直接 `scrollTo(0, oldScrollTop)` 很容易偏到别的推文。因此采用 **「稳定锚点推文 ID + 相对视口顶偏移」为主、`scrollTop` 为兜底** 的双保险。

**记录时机（节流 500ms，页面隐藏/`visibilitychange`/`pagehide` 与退后台时立即强刷一次）**：

```js
function capturePositionAnchor() {
  var articles = document.querySelectorAll('article[data-testid="tweet"]');
  var best = null;
  var vh = window.innerHeight || 800;
  for (var i = 0; i < articles.length; i++) {
    var r = articles[i].getBoundingClientRect();
    // 选「底部刚好越过视口顶部（r.bottom > 0）」的最上面那条可见推文作为锚点
    if (r.bottom > 60) { // 跳过已被顶栏遮住大半的条目，优先完整可见首条（若有）
      if (!best || r.top < best.rect.top) best = { el: articles[i], rect: r };
    }
  }
  if (!best && articles.length) {
    var r0 = articles[0].getBoundingClientRect();
    best = { el: articles[0], rect: r0 };
  }
  var anchorTweetId = '';
  if (best) {
    var info = window.__XDL__.extractOwnStatusUrl(best.el);
    anchorTweetId = info ? info.tweetId : '';
  }
  return {
    url: location.href,
    anchorTweetId: anchorTweetId,       // 屏幕顶部第一条稳定推文 ID
    anchorOffsetY: best ? Math.round(best.rect.top * 10) / 10 : 0, // 该元素相对视口顶部的偏移（通常为负的小数值或正值，单位 CSS px）
    scrollTop: Math.round(window.scrollY || document.documentElement.scrollTop || 0),
    updatedAt: Date.now()
  };
}
```

**恢复执行算法（在原生确认首屏快照已返回后启动，最长窗口 3 秒）**：

```js
function restoreAnchorPosition(target) {
  var start = Date.now();
  var TIMEOUT = 3000;
  window.__XDL__.snapState.lockScrollUntil = Date.now() + 3500; // 同步开启防程序化跳顶锁

  function tryOnce() {
    var el = null;
    if (target.anchorTweetId) {
      // 在时间线卡中找对应 tweetId 的 <time> 链接所属 article
      var links = document.querySelectorAll('article[data-testid="tweet"] time');
      for (var i = 0; i < links.length; i++) {
        var a = links[i].closest('a[href*="/status/"]');
        if (a && a.getAttribute('href').indexOf('/status/' + target.anchorTweetId) !== -1) {
          el = a.closest('article'); break;
        }
      }
    }
    if (el) {
      var currentRectTop = el.getBoundingClientRect().top;
      var desiredScrollY = (window.scrollY || 0) + currentRectTop - target.anchorOffsetY;
      window.scrollTo(0, Math.max(0, desiredScrollY));
      // 校验一次偏移误差，若在 120ms 内被图片撑开导致偏移 >2px 再微调最多 3 次（总预算不超过窗口期）
      return Math.abs(currentRectTop - target.anchorOffsetY) <= 2;
    }
    if (Date.now() - start < TIMEOUT) {
      setTimeout(tryOnce, 100); // 每 100ms 轮询锚点 DOM 是否被 React 渲染出来
      return false;
    }
    // 超时仍未找到锚点推文（如快照分页游标链异常）→ 退化 scrollTop 恢复
    window.scrollTo(0, Math.max(0, target.scrollTop || 0));
    return true;
  }
  return tryOnce();
}
```

- 若发现锚点推文 `anchorTweetId` 根本不在首屏快照页（例如退出前已下滑到第 15 屏，而首屏快照只是第 1 页）：**增强策略（推荐实现）**是在冷启动连续回放时不仅回放首屏快照，还要**一次性把快照链中直到包含 `anchorTweetId` 所在页的前 K 页（K 上限 10 页）按顺序「虚拟预拼接」**——实现方式是把这 K 页 JSON 通过修改其 `timeline.instructions` 中的 entries 合并成一个合成首页响应返回（`cursor` 仍取最后一页的 `bottom_cursor`）！
  - 这能保证 X 首屏渲染出来的 DOM 直接包含第 15 屏的锚点推文，一次 `scrollTo` 精准落位，用户甚至不需要等滚动加载！
  - 合并 JSON 时注意去重相邻页边界重叠推文（按 `entryId` 去重，X `entries[].entryId` 形如 `tweet-<id>` 天然唯一），并把合成首页的 cursor entry 替换为第 K 页的 `bottom_cursor` entry。该「多页合成首屏」算法放入 S1 预研验证，若 X 对响应签名/结构敏感导致白屏，则退回「先回放单首屏 + 自动顺序拉取中间快照页模拟下滑拼接直至锚点页（≤3s）」备选方案。

### 6.7 手动一键刷新与刷新失败回滚（AC-17 / AC-32）

**手动刷新的触发源**：
1. 原生顶栏右侧刷新按钮（必备）；
2. 顶部下拉手势（原生 `UIRefreshControl` / 鸿蒙 `Refresh` 组件包裹 WebView，或 JS 检测 `scrollY <= 0` 下拉阈值）。注意防与 X 自带下拉重复触发：一旦原生触发手动刷新，设置 `isNativeRefreshing = true` 并拦截/忽略页面内部重复请求首屏的防抖逻辑。

**执行流程**：

```mermaid
sequenceDiagram
    participant U as 用户
    participant R as RefreshCoordinator (原生)
    participant S as SnapshotStore
    participant W as 当前 Tab WebView (JS 世界)

    U->>R: 点击顶栏刷新（或下拉触发）
    alt 正在刷新中
        R-->>U: 忽略（刷新按钮已置灰防连点）
    else 空闲
        R->>S: 备份当前 contextKey 的「活跃快照链 manifest」（首屏 key + 连续 nextCursor 链的 keyHash 列表 + 当前锚点元数据）到内存/临时表
        S-->>R: backupManifest 就绪
        R->>W: 关闭快照回放：__XDL__.setSnapshotReplay(false, ctx)；清除 lockScrollUntil 标记
        R->>W: 刷新当前 URL（见下方策略 A / B）
        Note over R,W: 启动 18s 超时计时器（PRD 建议 15–20s 区间取 18s）
        alt 15–18s 内加载成功且非 X 错误占位页
            W-->>R: onPageFinished + 首屏 GraphQL 200 且含 timeline entries
            R->>S: 提交新快照为首屏与游标链起点，清理不再可达的旧链孤儿页
            R->>W: 若为根时间线页（home/explore 根）→ scrollTo(0,0) 回顶部（详情页刷新详情保持详情）
            R-->>U: 刷新按钮恢复，Toast 可选（非必需，保持安静）
        else 超时 / 断网 / 进入错误页
            R->>W: 用 refreshBackupManifest 立即回滚：重新开启 setSnapshotReplay(true, ctx)，把回放游标定位到备份链首屏，重新触发列表渲染（或 history.go(0) 但本地回放秒回且零网络请求）
            R->>S: 恢复备份 manifest 为活跃快照索引
            R-->>U: Toast「刷新失败，已为你保留原内容」+ 恢复之前保存的锚点/scrollTop
        end
    end
```

**刷新策略 A / B 的选择**：
- 若当前处于**非快照回放状态（正常在线浏览）**：点击刷新直接 `webView.reload()`（刷新**当前 URL**，详情页就刷详情 URL，首页就刷首页 URL，符合 PRD §5.3「刷新当前所在页面 URL」）。
- 若当前处于**快照回放状态**（冷启动恢复后的旧列表）：
  - 调 `webView.reload()` 会让 X 整页重新加载 HTML 与 JS（白屏 1–2s）。为了体验更好且不违背约束，S1 预研同时验证两种：
    - 策略 A（保守稳妥，默认采用）：关闭回放后调 `webView.reload()`（会真实请求最新首页数据，100% 不被快照劫持，满足 AC-32）；失败回滚时同样用本地快照重新加载并回放备份链（也是本地拦截，不走外网首屏）。
    - 策略 B（S1 验证后可选优化）：不整页 reload，只通过页面内触发 X 顶部「显示新推文」胶囊点击或 SPA `history.go(0)`，复杂度与 X 前端耦合高，v1 优先选策略 A 保证稳定。
  - **AC-32 验证点**：快照回放模式下点击刷新后，拦截层必须已关闭（`setSnapshotReplay(false)` 同步生效后才调 `reload()`），保证首屏 GraphQL 请求**真实发往 `x.com`** 而不被本地快照拦截。

### 6.8 Web 渲染进程被系统杀死的恢复（白屏防线）

- iOS 回调：`webViewWebContentProcessDidTerminate(_ webView: WKWebView)`（以及 `webView(_:didFailProvisionalNavigation:...)` 出现 `NSURLErrorWebViewWebContentProcessTermination` 类错误码）。
- 鸿蒙回调：ArkWeb `onRenderExited`（渲染进程异常退出）/`onRenderProcessNotResponding`（无响应）。
- **恢复流程**：
  1. 在主线程标记该容器 `isRecoveringWebProcess = true`，显示原生轻量半透明加载占位（不要直接白屏裸露）。
  2. 持久 `WebView` 对象本身无需新建（WebContent 进程系统会自动重启），直接从 `WebSessionState` 读该 Tab 的 `lastUrl`、`anchorTweetId`、`anchorOffsetY`、`scrollTop`，并查 `SnapshotStore` 是否有对应 `contextKey` 快照。
  3. 有快照 → 走 §6.5 冷启动快照回放路径（不拉新首页）；无快照 → `loadUrl(lastUrl)`（联网重载最后 URL）。
  4. 恢复成功后显示轻 Toast「页面已恢复」（可选，PRD 允许无感或仅轻提示）。

---

## 7. 媒体解析、统一媒体模型与错误处理（D2、O3、O5）

### 7.1 `UnifiedMediaItem` 统一媒体模型

弹窗（M-01）、单媒体直加入队、播放器多视频序列共享同一个构建结果。所有进入下载队列的项在入队时拷贝为 `DownloadTask` 持久化。

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `itemKey` | String | 本次解析内的唯一标识：`tweetId + "_v" + videoIndex`（视频）或 `tweetId + "_img_" + imageMediaKey`（图片） |
| `dedupeKey` | String | 跨模块去重键：将 `tweetId`、`kind.rawValue`、序号段（视频为 `"v\(videoIndex!)"`、图片为 `"img_\(imageMediaKey ?? "")"`）、`quality` 四段按顺序用半角竖线字符（U+007C，不含空格）拼接，即 `[tweetId, kind.rawValue, seqPart, quality].joined(separator: "\u{7C}")`（见 PRD §11.1） |
| `tweetId` / `tweetUrl` | String | 推文 ID 与规范化 URL（`refresh=true` 重取直链必备） |
| `kind` | Enum | `video` / `gif`（落盘均为 MP4）/ `image` |
| `videoIndex` | Int? | 视频序号 1..M（严格对应 API `media_index`）；图片为 nil |
| `imageIndex` | Int? | 本次图片序列中的序号 1..K（用于 O5 文件名 `img<n>`） |
| `imageMediaKey` | String? | `pbs.twimg.com/media/<id>` 的 `<id>` |
| `mediaOrder` | Int | 在卡片视觉展示序列中的连续序号 1..N |
| `sourceKind` | Enum | `self`（本推文自身媒体）/ `quoted`（引用媒体兜底，O3） |
| `isQuote` | Bool | 等价 `sourceKind == .quoted`，UI 角标显示「引用」/「引用视频」 |
| `quality` | String | 视频如 `"1920x1080"`（文件名用 `x`，展示标签用 `×`）；图片固定 `"orig"`（展示「原图」） |
| `width` / `height` | Int? | **视频宽高（O6 自动横竖屏首选数据源！）** 来自解析档位 `width`/`height`；图片可后续解码填充 |
| `format` | String | `"mp4"`（视频/动图）或 `jpg`/`png`/`webp`（图片扩展名） |
| `downloadUrl` | String? | 视频最高清 CDN 直链；图片 `name=orig` 原图 URL；解析失败项为 nil |
| `remoteThumbUrl` | String? | 缩略图远端 URL：优先 `media_items[i].thumbnail`（后端 P0 改造），否则 JSBridge DOM 第 `videoIndex-1` 个视频 poster，再否则图片自身 `name=small` URL |
| `previewThumbLocalPath` | String? | 弹窗打开前用已加载线索预取的本地缩略图路径（可选，弹窗里也可直接加载 `remoteThumbUrl` 并落缓存） |
| `durationMs` | Int64? | 视频时长（若 DOM `video.duration` 可读则填入，播放器进度条初始总时长参考） |
| `status` | Enum | `ready`（可下载）/ `failed`（解析失败占位，默认不勾选，可单项重试） |
| `errCode` / `errMessage` | String? | 失败占位原因 |
| `inActiveQueue` | Bool | 构建时查询 `DownloadStore` 得出：是否已有相同 `dedupeKey` 的非完成、非失败任务 |
| `downloadedBefore` | Bool | 是否已存在 `completed` 任务（只打浅灰「已下载过」标签，**仍默认勾选**） |
| `checked` | Bool | M-01 勾选态：初始值 = `status == .ready && !inActiveQueue` |

### 7.2 媒体构建总流水线

```mermaid
flowchart TD
    A["收到下载点击：media.downloadTapped<br/>(tweetId, tweetUrl, DOM items, videoDomCount, context)"] --> B{本推文媒体数为 0?}
    B -- 是 --> T0["Toast「该推文没有可下载的图片或视频」<br/>（若 DOM 显示有引用视频但解析无项走失败分支）"] --> Z([结束])
    B -- 否 --> C{videoDomCount == 0<br/>且归属媒体全是静态图片<br/>（无引用视频兜底需求）?}
    C -- 是（纯图快速路径，D2） --> P1["零调用 /api/parse！<br/>图片项直接按 pbs 原图规则构建 UnifiedMediaItem<br/>全部 status=ready"]
    C -- 否（含视频/动图，或需引用视频兜底） --> D{ParseCache 有该 tweetUrl<br/>且年龄 < 240s?}
    D -- 命中 --> R1["直接用缓存解析响应<br/>（不请求后端，不触发限流）"]
    D -- 未命中 --> R2["ParseRateLimiter 调度 + InFlight 合并<br/>POST /api/parse { url, refresh:false }<br/>Header: X-API-Key（若有）<br/>连接超时 10s，整体超时 60s"]
    R2 --> R3{解析响应解析}
    R3 -- HTTP 200 ok=true --> R4["videos[] 按 media_index 分组<br/>每组选 1 个最高清 variant（is_best 优先，面积兜底）"]
    R3 -- 部分/全部失败（422 no_video / 502 / 超时） --> R5["重试策略见 §7.7<br/>仍失败：若含图片则生成图片 ready 项 + 视频 failed 占位项<br/>纯视频则出 Toast/错误提示+重试按钮"]
    R1 --> R4
    P1 --> M["合并图片项与视频项<br/>① 数量等于 DOM 可映射位置时按卡片视觉顺序对齐<br/>② 无法精确交错时采用稳定规则：按视觉序重排可用项并赋 mediaOrder=1..N<br/>③ videoIndex 保持 media_index 不变，不重新编号！<br/>④ 补充 remoteThumbUrl 兜底与 inActiveQueue / downloadedBefore 标记"]
    R4 --> M
    R5 --> M
    M --> N["计算可下载项数 V = items.filter(status == ready && !inActiveQueue).count<br/>（PRD §6.5：队列中项默认不可勾选）"]
    N --> O{分流判定}
    O -- "媒体总数为 0 且无失败可重试视频" --> T0
    O -- "全部媒体均已在队列（可新增项 == 0 且无失败占位）" --> TQ["Toast「该推文的媒体已在下载队列中」<br/>按钮「去查看」→ 切到下载 Tab 正在下载"]
    O -- "可下载媒体总数 == 1 且无其他需展示项" --> S1["不弹窗：直接创建 1 个 DownloadTask<br/>按 autoDownload 决定 queued 或 paused(autoStartOff)<br/>Toast + 不自动跳下载 Tab"]
    O -- "存在多个候选媒体（≥2）或部分失败待选场景" --> S2["弹出 M-01 媒体选择底部 Sheet<br/>默认可勾选且非在队项全部 checked = true"]
```

> **单/多分流口径细化（调和 PRD §6.5 与纯失败边界）**：
> - **严格可下载总数 `readyCount == 1` 且无失败占位项**：不弹窗，直接入队这 1 个（若它恰好已在队列 `inActiveQueue == true`，则走「已在下载队列中」Toast 而不重复入队）。
> - **可下载总数 ≥ 2**：弹 M-01，默认勾选所有 `status == .ready && !inActiveQueue` 的项。
> - **混合部分失败**（如 2 图 ready + 1 视频 `failed`）：总候选项 = 3（≥2），**弹 M-01**：2 张图默认勾选可提交，失败视频占位显示「视频解析失败」+ 单项「重试」按钮，用户可以只下 2 图不被视频卡死（对应 PRD 场景 5 与 AC-05）。如果只有 1 图 ready + 1 视频 `failed`：为让用户能处理失败视频重试与选择，同样弹 M-01（候选总数 ≥ 2）。若 `readyCount == 0` 且全部是 `failed` 视频：弹错误提示/带重试的 M-01 零可勾态或直接错误 Sheet（推荐统一用 M-01 失败重试态，复用一个界面闭环，底部主按钮因 `checkedCount == 0` 置灰）。

### 7.3 `ParseClient`、在途合并、限流器与解析缓存

**网络层隔离**：App 调用自家后端 `/api/parse` 使用**独立的原生 HTTP 会话**（iOS `URLSession(configuration: .ephemeral)` 或专用 default session，**设置 `httpCookieStorage = nil` 或 `httpShouldSetCookies = false`、`httpCookieAcceptPolicy = .never`**，彻底杜绝误把 WebView Cookie 发给自己的服务器；鸿蒙 `@ohos.net.http` 新建请求时不传任何 Cookie header）。

**手写容错 JSON 解析（AC-30）**：
后端存在三种非 2xx 结构，客户端解析器伪代码：

```text
parseResponse(httpStatus, data):
  json = tryParseJSONObject(data)   // 解析失败则按 unknown_body 处理，不抛未捕获异常
  if httpStatus in 200..299:
      if json == nil: throw ApiError(code: "bad_response", httpStatus, message: "服务响应格式异常")
      if json["ok"] as? Bool == false:
          errObj = json["error"] as? [String: Any]
          throw ApiError(code: errObj?["code"] as? String ?? "tvd_error", httpStatus, message: ...)
      return tryParse ParseResultDTO(json)   // 字段宽度：videos 可为空数组，width/height 可能为 null，is_best 可能缺省（Bool? 默认 false）
  else:
      // 优先业务错误结构 {"ok":false,"error":{"code","message"}}
      if let e = json?["error"] as? [String: Any], let code = e["code"] as? String:
          throw ApiError(code: code, httpStatus, message: e["message"] as? String ?? defaultMessage(code))
      // 其次 FastAPI 参数校验结构 {"detail": [ { "loc": [...], "msg": "...", "type": "..." } ]}
      if let detailArr = json?["detail"] as? [[String: Any]], !detailArr.isEmpty:
          msg = detailArr.prefix(2).compactMap { $0["msg"] as? String }.joined(separator: "；")
          throw ApiError(code: "validation_error", httpStatus: httpStatus, message: "请求参数异常：" + (msg.isEmpty ? "参数校验未通过" : msg))
      // 兜底非 JSON / 网关 502 HTML 页
      throw ApiError(code: "http_\(httpStatus)", httpStatus, message: "服务暂时不可用（HTTP \(httpStatus)）")
```

**Swift actor 实现：在途合并 + 全局回源限流 + 4 分钟缓存**

```swift
import Foundation

actor ParseRateLimiter {
    static let shared = ParseRateLimiter()
    private var lastUpstreamStart: Date = .distantPast
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// 约束：回源并发最多 1 个，且相邻「真实请求发出时刻」间隔 >= 1.0 秒
    func acquire() async {
        if !busy {
            busy = true
        } else {
            await withCheckedContinuation { cont in
                waiters.append(cont)
            }
        }
        let now = Date()
        let elapsed = now.timeIntervalSince(lastUpstreamStart)
        if elapsed < 1.0 {
            let delayNs = UInt64((1.0 - elapsed) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: delayNs)
        }
        lastUpstreamStart = Date()
    }

    func release() {
        if let next = waiters.first {
            waiters.removeFirst()
            // 直接把锁移交给下一个等待者（busy 保持 true），它会重新检查与上次启动间隔
            next.resume()
        } else {
            busy = false
        }
    }
}

actor MediaParseService {
    struct CacheEntry { let value: ParseResultDTO; let cachedAt: Date; let tweetUrl: String }
    private let ttl: TimeInterval = 240   // 4 分钟 < 服务端 300s
    private var cache: [String: CacheEntry] = [:]  // key = canonicalTweetUrl
    private var inflight: [String: Task<ParseResultDTO, Error>] = [:] // key = canonicalTweetUrl
    private let urlSession: URLSession

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 60
        self.urlSession = URLSession(configuration: cfg)
    }

    func parse(tweetUrl: String, refresh: Bool = false, forceNetwork: Bool = false) async throws -> ParseResultDTO {
        // forceNetwork 用于解析失败占位项的「重试解析」（用户明确点重试，跳过 4min 缓存中的失败项；注意成功结果缓存不受失败影响）
        if !refresh && !forceNetwork, let entry = cache[tweetUrl], Date().timeIntervalSince(entry.cachedAt) < ttl {
            return entry.value   // 命中缓存：不经过 acquire() 网络节流（PRD §6.1 步骤 3 括号内说明防止连发主要指回源）
        }
        // 在途合并：同一 tweetUrl 正在解析则直接 await 同一个 Task，绝不并发重复发请求
        if let existing = inflight[tweetUrl] {
            return try await existing.value
        }
        let task = Task<ParseResultDTO, Error> { [urlSession] in
            // 注意：命中后端 5min 缓存的重复请求也不连续猛发 → 所有非命中端内缓存的真实 HTTP 请求都过 RateLimiter
            await ParseRateLimiter.shared.acquire()
            defer { Task { await ParseRateLimiter.shared.release() } }
            var req = URLRequest(url: URL(string: settingsBaseUrl() + "/api/parse")!)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let key = apiKey(), !key.isEmpty { req.setValue(key, forHTTPHeaderField: "X-API-Key") }
            req.httpBody = try JSONSerialization.data(withJSONObject: ["url": tweetUrl, "refresh": refresh])
            // 超时：连接 10s 由 URLSession 层配合，整体请求超时 60s（req.timeoutInterval = 60）
            req.timeoutInterval = 60
            let (data, resp) = try await urlSession.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            // 解析（抛错走统一 ApiError）
            let dto = try ParseResultParser.parse(httpStatus: status, data: data)
            return dto
        }
        inflight[tweetUrl] = task
        defer { inflight[tweetUrl] = nil }
        do {
            let dto = try await task.value
            cache[tweetUrl] = CacheEntry(value: dto, cachedAt: Date(), tweetUrl: tweetUrl) // refresh=true 新结果覆盖旧缓存
            return dto
        } catch {
            // 失败结果【不写 4 分钟成功缓存】，避免一次网络抖动让后续 4 分钟都直接失败
            throw error
        }
    }

    func invalidateCache(tweetUrl: String) { cache.removeValue(forKey: tweetUrl) }
    private func settingsBaseUrl() -> String { SettingsStore.shared.parseBaseUrl }
    private func apiKey() -> String? { CredentialVault.shared.apiKey }
}
```

> **超时说明**：iOS `URLSessionConfiguration.timeoutIntervalForRequest = 60` 控制的是「数据到达间隔空闲超时」而非严格总墙钟时间，为确保整体 60s 超时与「用户可点取消」，对解析 Task 外层包一层 `withThrowingTaskGroup` 跑 `race(task.value, Task.sleep(60s) → throw TimeoutError)`，超时或用户取消时 `task.cancel()` 并调 `urlSession` 对应 `task.cancel()`。连接超时 10s 可通过 `URLSessionConfiguration` 的 `waitsForConnectivity = false` 配合自定义 socket/网关层或内部连接计时器实现（在预研联调中校准）。

### 7.4 分组最高清挑选、清晰度偏好与图片原图规则

#### 7.4.1 视频分组最高清挑选算法（D2）

```swift
func bestVariant(for mediaIndex: Int, from resp: ParseResultDTO, qualityPref: String = "best") -> VideoVariantDTO? {
    // 1. 按 media_index 过滤（只数视频，从 1 开始）
    let group = resp.videos.filter { $0.mediaIndex == mediaIndex }
    guard !group.isEmpty else { return nil }

    // 2. 组内最高清 baseBest（严格对齐 client.py 的 MediaItem.best）：
    //    score = (width*height, height, width) 取最大；若 resp 中该组有 is_best == true 优先选它（与后端标记一致）
    let groupBest: VideoVariantDTO = {
        let marked = group.filter { $0.isBest == true }
        if let topMarked = marked.max(by: { $0.score < $1.score }) { return topMarked }
        return group.max { $0.score < $1.score }! // 必有元素
    }()

    // 3. 默认清晰度偏好（P1 设置项 defaultQuality，默认 "best" 直接返回 groupBest）
    if qualityPref == "best" || qualityPref.isEmpty { return groupBest }
    // 若用户选了 1080p / 720p / 480p：映射规则与后端 client.py pick_variant 一致：
    // 解析数字 target；先找 height == target || width == target 中 score 最大者；
    // 没有精确匹配则找 height <= target 中 score 最大者；再没有则取组内最低分者（避免黑屏无片源）
    guard let target = Int(qualityPref.replacingOccurrences(of: "p", with: "")) else { return groupBest }
    let exact = group.filter { $0.height == target || $0.width == target }
    if let v = exact.max(by: { $0.score < $1.score }) { return v }
    let notTaller = group.filter { ($0.height ?? 0) <= target }
    if let v = notTaller.max(by: { $0.score < $1.score }) { return v }
    return group.min(by: { $0.score < $1.score })
}
```

- `score` 计算严格对齐 `client.py`：`area = (width ?? 0) * (height ?? 0)`，元组比较 `(area, height ?? 0, width ?? 0)`（Swift 元组不直接支持 `<`，定义 `Comparable` 扩展或依次比较 area → height → width）。
- 为什么即使端内算了 `qualityPref` 也仍把精确的 `quality` 字符串（如 `"1920x1080"`）存入 `DownloadTask`？因为：
  - 文件名 `twitter_<id>_<quality>_<time>.mp4` 与列表标签显示需要精确值；
  - 万一 403 过期重新解析后最高清档位变化，默认规则仍以新解析结果对应 `media_index` 的所选变体为准，但若用 `/api/download` 兜底传精确 `quality` 时必须与已下载的部分字节属于**同一编码流**（重要！不同清晰度码率字节不同，续传时**绝不能**从 720p 换到 1080p 直链接着 append！**403 刷新重取直链时必须取与任务原 `quality` 相同的变体 URL**，找不到完全相同 `quality` 时，宁可重开临时文件下载新 quality 并更新 `fileName` 中 quality 段？——**定稿规则**：403 重取直链时优先在该 `media_index` 组内找 `quality` 与任务原 `quality` **完全相等**的变体，命中则直接 Range 续传原 `.part`；若该档位已下架不存在，则**清空 `.part` 从 0 重下该 `media_index` 的新 best 档位并同步更新任务 `quality`/`width`/`height`/`fileName`**（文件名是展示与落盘一致要求，此处属于极罕见档位下架场景，需保证文件不损坏优先）。同理若 `mode=proxy` 兜底，带精确 `quality` 与 `media=<media_index>`。）

#### 7.4.2 图片原图 URL 构造与降级链（D2）

X 的 `pbs.twimg.com/media/<id>` 在 DOM `src` 中常见两种形态：
- 路径后缀型：`https://pbs.twimg.com/media/Gxxxxxx?format=jpg&name=small`（现在主流是 query 参数型）；
- 老式冒号后缀型：`https://pbs.twimg.com/media/Gxxxxxx.jpg:small`（少见但 fixture 兼容）。

**统一规范化函数 `normalizePbsImageUrl(rawUrl, targetName)`**：

```text
1. 用 URLComponents 解析 rawUrl；校验 host == "pbs.twimg.com" 且 path 以 "/media/" 开头，否则返回 nil（防头像/卡片图混入）。
2. 提取资源 ID 与原扩展名：
   - 若 path 末段含 "."：split 出 (id, extFromPath)；去掉 ":" 后缀；
   - 取 query 中 format 参数 extFromQuery；扩展名优先级：extFromQuery（jpg/jpeg→jpg, png, webp）> extFromPath > "jpg"。
   - 白名单过滤 ext ∈ { "jpg", "png", "webp" }（png 动图/特殊格式若 API 只返回静态，按原样保存扩展名）。
3. 构造输出 URL："https://pbs.twimg.com/media/\(id)?format=\(ext)&name=\(targetName)"
   - targetName = "orig"：用于下载保存（PRD §6.3 原图）；
   - targetName = "large"：用于查看器高清预览（或调用方指定 "4096x4096"）；
   - targetName = "small"：用于弹窗缩略图快速预览（但本地缓存键统一用不含 name 的规范 base 做 key，存高质量缓存）。
```

**原图下载失败自动降级链**：下载图片 `name=orig` 若收到 HTTP `404` 或 `403`（非网络断开），自动按顺序尝试：
`orig` → `name=4096x4096` → `name=large`。
任一级返回 200 下载成功即按正常完成处理，并在任务记录实际成功 URL、实际文件扩展名与尺寸；**三级全部 404/403** 才置该图片任务 `failed(errorCode="media_unavailable")`。

**动图（GIF）处理**：上游解析结果里 X 动图返回的是 `.mp4` MP4 文件，作为 `kind = "gif"`（仅 UI 标签区分显示「动图」）落盘，`format = "mp4"`、文件后缀 **`.mp4`**、`Content-Type: video/mp4`，在「已下载」点击走 **MobileVLCKit / CcPlayer+Ijk 播放**（尺寸如 720×720 触发 O6 方形默认竖屏！）。

### 7.5 O5 文件命名器（`FileNamer`，AC-33）

**入参约定**：一个批次 `BatchContext`（一次点击单媒体入队 = 独立 `batchId`；一次 M-01 确认选中的 N 个新任务 = 同一个 `batchId`），批次内所有任务共享**同一个 `batchTimestamp`（本地入队时间 `Date`）**。

**重要口径核对（按 PRD §6.6 与 §11.1）**：
- 分支中的「单视频 / 多视频」「单图 / 多图」判断基数是**本次确认批次内实际要创建任务的媒体构成**：
  - 批次只含 1 个视频（即便同批次还有图片？看 PRD §6.6 原文：「该下载批次只含 1 个视频：`twitter_<tweetId>_<quality>_<time>.mp4`；含多个视频加 `_v<videoIndex>`；图片：该批次仅 1 张图片可省略 `img` 序号；含多张图片或图文混合时加 `img<图片序号>`」）。
  - 仔细对齐 PRD 文字细节：
    - 视频是否加 `v<videoIndex>`：当批次内**视频数量 > 1**（多视频批次）时加 `v<videoIndex>`；若批次内只有 1 个视频（无论是纯单视频批次还是 1 视频+1 图的图文混合批次），按「该下载批次只含 1 个视频」规则可省略 `v1`（避免歧义）。图片规则写明了「含多张图片**或图文混合**时加 `img<图片序号>`」——因此**图文混合批次（同时有 image 和 video）中，所有图片必须带 `img` 序号**，即使只有 1 张图也加 `img1`！这样图文混合文件名之间绝不相撞。
  - 下面代码严格按此口径实现（与原型 `buildFileName` 中 `videos.length === 1` / `images.length === 1` 的判定在纯批次下一致，并额外处理图文混合图片加 `img` 的 PRD 明文要求）。

```swift
struct FileNamer {
    static func batchTimeString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current        // 本地时间！
        f.dateFormat = "yyyyMMdd_HHmmss"     // 24 小时制精确到秒
        return f.string(from: date)
    }

    /// 在任务创建时一次性生成并持久化，之后暂停/重试/续传【绝不改名】
    static func makeFileName(item: UnifiedMediaItem, batchItems: [UnifiedMediaItem], createdAt: Date, actualExt: String? = nil) -> String {
        let t = batchTimeString(createdAt)
        let videos = batchItems.filter { $0.kind == .video || $0.kind == .gif }
        let images = batchItems.filter { $0.kind == .image }
        let isVideo = item.kind == .video || item.kind == .gif
        let tweetId = sanitizeId(item.tweetId)

        var core: String
        if isVideo {
            let q = sanitizeToken(item.quality.replacingOccurrences(of: "×", with: "x"))
            if videos.count <= 1 {
                core = "twitter_\(tweetId)_\(q)_\(t)"
            } else {
                let vi = item.videoIndex ?? 1
                core = "twitter_\(tweetId)_v\(vi)_\(q)_\(t)"
            }
        } else {
            let rawExt = (actualExt ?? item.format).lowercased()
            let ext = ["jpg", "jpeg", "png", "webp"].contains(rawExt) ? (rawExt == "jpeg" ? "jpg" : rawExt) : "jpg"
            let ii = item.imageIndex ?? 1
            // 含多张图片或图文混合（videos 非空）时加 img<序号>
            if images.count <= 1 && videos.isEmpty {
                return "twitter_\(tweetId)_orig_\(t).\(ext)"   // 单图纯图批次省略 img
            } else {
                core = "twitter_\(tweetId)_img\(ii)_orig_\(t)"
            }
        }
        let ext = isVideo ? "mp4" : (item.format == "png" ? "png" : (item.format == "webp" ? "webp" : "jpg"))
        var name = sanitizeToken(core) + ".\(ext)"
        // 长度保护（常规 45–70 字符，远低于 255 字节）
        if name.utf8.count > 200 { name = String(name.prefix(190)) + "." + ext }
        return name
    }

    private static func sanitizeToken(_ s: String) -> String {
        // 只保留安全字符：字母、数字、_、-、x、.
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-x."))
        let filtered = s.unicodeScalars.filter { allowed.contains($0) }.map(String.init).joined()
        return filtered.isEmpty ? "media" : filtered
    }
    private static func sanitizeId(_ s: String) -> String {
        let digits = s.filter { $0.isNumber }
        return digits.isEmpty ? "0" : String(digits.prefix(25))
    }
}
```

**同名冲突 `_1` 规则（AC-33）**：
- 任务创建入库时：若同一批次内或本机未导出记录中出现完全相同的 `fileName`（极少见，如 1 秒内重复强制重下同媒体），创建任务时先在 `fileName` 扩展名前加 `_1` 确保库内未完成任务文件名不撞车。
- **导出到目标位置那一刻**：检查目标位置（iOS 相册内本 App 记录的同名资产 / 鸿蒙目标目录 URI 下同名文件）是否已存在同名文件：若存在则追加 `_1`、`_2`…直到不冲突，**不静默覆盖已有文件**，并将最终落盘使用的文件名同步写回 `DownloadTask.fileName`（保证列表「下载名称」与落盘文件名一致，PRD §6.6）。

### 7.6 M-01 媒体选择弹窗与队列去重状态机

- **队列去重查询集合（`activeStatuses`）**：
  在队未完成任务 = `['queued', 'downloading', 'paused', 'waitingWifi', 'preparing', 'saving', 'pendingAuth']`。
  - 这些状态中的相同 `dedupeKey`：`inActiveQueue = true` → 弹窗卡片标「队列中」，**`checked = false` 且不可勾选（禁用态）**，底部「全选」也不选它们。
  - `status == 'failed'`（下载失败，仍在「正在下载」列表）的任务：**不算占用队列去重名额**，允许在弹窗中重新勾选生成新任务（或引导重试原任务；按 PRD §6.5「未失败」字面定义，失败项允许重新加入队列，底部计数不包含它，原失败记录保留由用户自行删除或重试）。为了让「已在队列不可重复勾选」与「全选只作用于可勾选项」严格闭环，弹窗提交时后端仓储层 `enqueueBatch` **必须再次做一次事务内查重**（防止弹窗开着的同时后台任务入队产生重复）：
    - 事务内过滤掉 `requestedItems` 中已存在于 `activeStatuses` 的 `dedupeKey` 项；
    - 若过滤后实际新增为 0 → 返回 `addedCount = 0`，UI Toast「所选媒体已在下载队列中」并关闭弹窗，不创建空批次。
  - `status == 'completed'`（已下载过）：`downloadedBefore = true`，显示浅灰「已下载过」标签，**仍默认勾选**，允许重下生成新文件（导出时冲突自动 `_1`）。

- **M-01 视图状态与按钮规则**：
  - 顶栏：标题「选择要下载的文件」，副信息「已选 X / 共 M 项」（M 为可勾选总数，或可写「已选 X / 共 N 项」按 PRD §6.5「已选 X / 共 M 项」展示总数 M=全部媒体项数，X 为当前勾选数），右侧「全选 / 全不选」文字按钮（切换逻辑：若当前所有可勾选项都已选 → 点击全部取消；否则 → 点击选中全部可勾选项；全不选状态按钮文案变为「全选」）。
  - 卡片网格：2 列（窄屏）/ 3 列自适应，正方形缩略图 `aspectFill`，勾选圆圈右上角实心蓝底白勾，左下类型角标（`视频` / `动图` / `图片` / `引用`），底部清晰度文字（`1920×1080` / `原图`）；失败项灰底虚线框 + ⚠️「视频解析失败」+「重试」小按钮（点重试调 `ParseService.parse(tweetUrl, forceNetwork: true)`，成功后该占位替换为 `ready` 项并**自动设为勾选**；重试失败保持失败态并短暂提示原因）。
  - 底部主按钮：`autoDownload == true` 显示 `立即下载（X）`；`autoDownload == false` 显示 `加入下载队列（X）`；`X == 0` 时 `disabled = true` 置灰。
  - 关闭路径（「取消」按钮、下滑关闭手势、系统返回）：全部直接丢弃弹窗 ViewModel 中的 `items` 草稿，**不创建任何 `DownloadTask`、不发任何下载请求**。
  - 确认提交后：不自动切到下载 Tab；Toast 文案带「去查看 / 去下载」动作按钮（点了才切 Tab 到下载 → 正在下载）。

### 7.7 错误码与重试策略矩阵（源码核实增强版）

| 阶段 / 错误来源 | 具体错误码 / HTTP 状态 | 是否自动重试 | 客户端精确处理策略 |
| --- | --- | --- | --- |
| 端内拦截 | 纯图片推文 `videoDomCount == 0` | 不调 `/api/parse` | 直接构建图片清单，0 概率出现 `422 no_video`（AC-04） |
| `/api/parse` | `400 invalid_url` | 否 | Toast「推文链接无效，无法解析」；记诊断日志（链接规范化失败原因） |
| `/api/parse` 或 `/api/download` | `400 quality_not_found` / `400 media_not_found` | 不盲目重试原参数 | 清空本地该 URL 解析缓存并重新解析 1 次，按返回的真实 `media_index` 分组重新匹配；仍失败提示「所选清晰度或媒体序号不可用」，引导重试解析或改选 |
| `/api/parse` | HTTP `422` 且 body 含 `detail` 数组 | 否 | FastAPI 参数校验失败（客户端 bug 级）：提示「请求参数异常」，记脱敏诊断日志（截断到 msg 字段，不记 token） |
| `/api/parse` | HTTP `401`（后端开启 `X-API-Key` 后新增错误码 `unauthorized`） | 否 | 提示「解析服务鉴权失败，请到设置检查 API Key」，开发者设置可检测并重新保存 Key（**后端改造需让鉴权失败也走 `{ok:false,error:{code,message}}` 结构**，见 §12.3） |
| `/api/parse` | `422 no_video`（但 DOM 显示有视频或引用视频） | 退避约 **3s 后自动重试 1 次**（仍过 ≥1s 全局限流器） | 仍失败：① 有图 → 图片正常可勾选，视频项标 `failed`「视频解析失败」可单独重试；② 纯视频 → Toast/弹窗「该视频暂时无法解析（可能为受保护推文、已删除或上游波动）」+「重试」/「取消」。若用户本来就是纯图点下载却因 `videoDomCount` 误判进了 API 收到 `no_video` → 自动回退用 DOM 图片清单兜底（容错最后一道防线！） |
| `/api/parse` | `502 upstream_error` / `500 tvd_error` / 网络超时（60s）/ HTTP 5xx / 网络不可达 | 指数退避重试 **2 次**（如 2s、5s，均过 ≥1s 限流器；若遇 `429` 尊重 `Retry-After` 或延长退避到 8s） | 仍失败：同 `no_video` 的部分成功原则，不连累已提取成功的图片；纯视频给「重试 / 取消」。超时期间 UI 提供「取消」（取消即丢弃本次解析回调，不入队） |
| 图片 CDN `pbs.twimg.com` | `name=orig` 返回 `404` / `403` | 换 URL 降级（非重发原 URL） | 依次降级 `4096x4096` → `large`，成功后正常导出，全部失败置图片任务 `failed` |
| 直连视频 CDN `video.twimg.com`（D5 主链路） | HTTP **`403`**（直链过期或签名失效） | 自动调 `/api/parse` `refresh=true` 最多 **2 次** | 第 1 次 403 → `refresh=true` 拿新 `videos` → 按原 `media_index` 与原 `quality` 找新 URL → 若找到且质量一致，用**原 `.part` 当前字节偏移** `Range: bytes=offset-` 继续下载；第 2 次仍 403 再 refresh 1 次；2 次都失败置 `failed`（`errorMessage = "链接已失效，请重试"`），**保留 `.part` 与已下载字节**，手动点「继续」时先重新 `refresh=true` 再续传 |
| 直连 CDN 其他响应 | 网络断开 / DNS 失败 / 连接超时 / 5xx | 非暴力重试：监听网络恢复 | 无连接时进行中任务转 `paused(pauseReason = .network)`；网络恢复后**仅自动恢复 `pauseReason != .user`（即非用户手动暂停，如 `network`/`wifi`/`system`）且符合 `autoDownload`/Wi-Fi 条件的任务**。5xx 网络服务波动做 2 次（3s、8s）退避重试 |
| 兜底代理链路 `/api/download?mode=proxy`（默认关） | 返回 `502 upstream_error`（源码事实：`client.py` 的 `open_video()` 内部请求 `video.twimg.com` 若返回 403 会捕获并抛出 `UpstreamError`，经 `main.py` 异常处理器映射为 **HTTP 502 `upstream_error`**，而非原始 403！） | 先调 `/api/parse?refresh=true` 刷新解析缓存后重试 `mode=proxy`（最多 2 次） | 切记：**在 `mode=proxy` 兜底模式下收到 502 也可能代表上游 CDN 403 直链过期**（看 `error.message` 是否含「403」或「直链可能已过期」），此时先触发 `refresh=true` 重新解析再重试 proxy 请求。主链路直连 `video.twimg.com` 收到的是原生 HTTP 403，按上行处理 |
| 导出阶段（本地 IO / 权限） | 相册权限被拒 / 鸿蒙 URI 授权失效 / 磁盘满（`ENOSPC`） | 不自动反复重试 IO | 网络已 100% 但无权限 → `pendingAuth`「待保存授权」，主按钮「授权并保存」→ 前台引导授权后直接从沙箱完整文件导出（**0 网络流量**）；磁盘满等 IO 错 → `failed`（标记保存阶段失败，`pendingSave=true`）+「重新保存」按钮；空间不足时给用户明确文案而非崩溃 |

---

## 8. 下载引擎、队列调度与两阶段存储导出（D1、D5、D6）

### 8.1 两阶段落盘模型（传输与导出解耦）

```mermaid
flowchart LR
    A["解析/原图直链<br/>remoteUrl"] -->|"阶段 A：网络传输<br/>Range 断点续传"| B["沙箱临时文件<br/>.part（后缀仅做内部标识）"]
    B -->|"字节达到 totalBytes（100%）<br/>且校验文件大小"| C{"阶段 B：目标位置可写？<br/>iOS 相册 readWrite 权限<br/>鸿蒙持久目录 URI 有效"}
    C -- 权限未授予/被拒 --> P["任务留「正在下载」<br/>status = pendingAuth<br/>主按钮「授权并保存」<br/>沙箱完整文件保留，0 重下"]
    P -->|"用户前台授权/开启权限后"| C
    C -- 可写 --> D["流式导出写入目标位置<br/>iOS: 照片 App 相簿「x download」<br/>鸿蒙: Download/<包名>/X download/"]
    D -->|"导出成功且大小一致<br/>拿到 PHAsset.localIdentifier 或文件 URI"| E["DB 原子事务：<br/>status=completed, completedAt,<br/>fileSizeSaved, destRef<br/>写入成功提交后删除沙箱 .part"]
    E --> F["UI 从正在下载移除、插入已下载顶部<br/>发送本地通知（已授权时）"]
    D -- "磁盘满 / IO 失败" --> F1["保留完整 .part，标保存失败<br/>status = failed（saveStage=true）<br/>提供「重新保存」不重新下载"]
```

**沙箱临时文件精确路径**（统一只用 `taskId` 命名，**文件名与展示名解耦**，避免文件名含特殊字符引发 IO 问题）：
- iOS：`Application Support/Downloads/.partial/<taskId>.part`（目录创建时设置 `isExcludedFromBackup = true` 防止未导出临时大文件被 iCloud 备份，导出完成后删除该 `.part`）。同目录下正式导出用的沙箱完整暂存名也可直接复用 `<taskId>.part` 不改名，导出时按 `DownloadTask.fileName` 命名目标资产/目标文件（iOS PhotoKit 添加资源时可建议文件名或直接写 PHAssetResourceType 数据）。
- 鸿蒙：`context.filesDir/download_partial/<taskId>.part`（同样设置不随云备份策略/仅应用沙箱使用）。

**为什么鸿蒙先下沙箱再导出，而不是直接 `request.agent` 下到公共目录**：API 12–20 设备上公共 URI 直写能力受限，且直写公共目录遇到 403 刷新/暂停续传时难以精确控制 `.part` 偏移；两阶段统一保证断点续传、暂停、权限拒绝不丢文件与「待保存授权」语义在双端完全一致（对应 PRD §7.1）。

### 8.2 `DownloadTask` 状态机与 `pauseReason` 语义

`status` 共 9 个枚举值（与 PRD §11.1 完全一致）：

```mermaid
stateDiagram-v2
    [*] --> paused_auto : 新任务入队且 autoDownload=OFF<br/>status=paused, pauseReason=autoStartOff
    [*] --> queued : 新任务入队且 autoDownload=ON<br/>status=queued, pauseReason=null

    state paused_auto {
        [*] --> p
        p : status = paused
    }

    queued --> downloading : 调度器分配空闲并发槽
    queued --> paused_user : 用户点「暂停」或确认「批量暂停」<br/>pauseReason = user
    queued --> waitingWifi : 开启仅Wi-Fi且当前蜂窝
    downloading --> paused_user : 用户暂停/批量暂停<br/>取消网络请求，落库字节数
    downloading --> paused_net : 网络断开<br/>pauseReason = network
    downloading --> waitingWifi : Wi-Fi 断开进入蜂窝且 wifiOnly 开<br/>pauseReason = wifi
    downloading --> downloading : CDN 403 → refresh=true 取新直链后按原偏移续传（最多自动 2 次）

    paused_user --> queued : 手动点「继续/重试」或确认「批量下载」<br/>（manualTrigger = true，无视 autoDownload，清 pauseReason）
    paused_net --> queued : 网络恢复且非用户手动暂停 && autoDownload=ON（或属于手动启动集合）→ 自动续传
    waitingWifi --> queued : 恢复 Wi-Fi && pauseReason != user → 自动续传
    waitingWifi --> queued : 用户点「继续」并确认「本次使用蜂窝」→ ignoreWifiOnce = true（内存态单次有效）

    downloading --> saving : 字节下载达到 100%
    queued --> preparing : 调度启动准备（校验本地偏移/解析直链）<br/>preparing → downloading 或 saving
    preparing --> downloading : 准备完成
    saving --> completed : 导出成功 + 写 destRef/completedAt/fileSizeSaved 事务提交 → 删除 .part
    saving --> pendingAuth : 权限缺失/授权被取消（导出前检查）<br/>保留 100% 沙箱完整文件
    saving --> failedSave : 磁盘满/IO 错 → status=failed, 保存失败标记

    pendingAuth --> saving : 用户点「授权并保存/重新保存」或从系统设置回 App 检测权限已开 → 直接导出（0 网络）
    pendingAuth --> paused_user : 外部条件清理（特殊手动回退）→ 一般不经此分支，重导直接 saving

    downloading --> failed : 不可恢复错误（如 403 重取 2 次仍失败 / 422 参数错）<br/>保留 .part 字节
    paused_user --> failed : 手动重试仍立即失败
    failed --> queued : 点「继续/重试」（手动触发，保留进度）

    paused_user --> [*] : 删除确认 M-02/M-03 通过 → 删 .part + 删缩略图缓存 + DELETE 行
    downloading --> [*] : 同上（先取消网络任务并等待 IO 句柄关闭再删文件）
    completed --> [*] : 在「已下载」删除：按勾选项决定是否删原文件；iOS 系统删除确认取消则整体保留
```

**状态机补充规则（必须写进单测）**：

| 规则 | 实现细节 |
| --- | --- |
| 手动触发（`manualTrigger`）与自动恢复分离 | 调度器区分入口 `enqueueNew()`、`resumeManual(ids)`、`resumeAuto(reason)`。`resumeManual` 不看 `autoDownload` 开关，且清掉 `pauseReason`（设为 `nil`，进入 `queued`）；`resumeAuto` 只处理 `pauseReason != .user` 的任务。 |
| `ignoreWifiOnce` 单次蜂窝放行 | 是**内存字典 `Set<UUID>`** 而非持久字段（或退出 App 即失效）；仅对本次连续运行有效，任务暂停/失败后重开自动清除，防止用户无意中长期在蜂窝下跑大流量。 |
| 失败态 `pauseReason` | `failed` 状态保留 `pauseReason = nil`，用户点「继续」走 `resumeManual`；网络恢复自动任务**不会自动重启 `failed` 任务**（避免持续刷失败接口）。 |
| 「下载失败但已有完整文件」区分 | 增加数据库内部标志位 `pendingSave: Bool`（或复用 `pendingAuth` 与 `saveStageFailed` 标记）：凡沙箱字节已 100% 的任务，后续点「重新保存 / 继续」优先检查沙箱文件完整性并直接进入 `saving` 导出，**绝不重下**。 |

#### 单条与批量操作 → 状态机动作映射表

| 当前 `status` | 主按钮文案 | 次按钮 | 批量暂停是否作用于它 | 批量下载是否作用于它 |
| --- | --- | --- | --- | --- |
| `downloading` / `queued` / `preparing` | 暂停 | 删除 | **是**（计入确认文案 X 个将被暂停） | 否（跳过，计入 Y 个已跳过项） |
| `paused`（含 `autoStartOff`、`user`） | 继续 | 删除 | 否（已是暂停态，计入「其余 Y 个将自动跳过」） | **是**（清 `pauseReason` → `queued`） |
| `waitingWifi` | 继续（非 Wi-Fi 时弹「本次使用蜂窝」确认） | 删除 | 可选计入暂停项（建议计入可暂停项，或明确跳过；定稿：**计入跳过项 Y**，因为它本身未在下载） | **是**（若仍非 Wi-Fi 且 `wifiOnly` 开，未勾单次蜂窝确认则置 `waitingWifi` 并在确认弹窗提示「当前非 Wi-Fi，任务将进入等待 Wi-Fi」） |
| `failed`（下载失败或保存失败） | 继续 / 重试（统一按钮名「继续」，文案可保留「重试」） | 删除 | 否（跳过） | **是**（保留进度续传；若 100% 完整沙箱文件则直接重新导出） |
| `saving` | loading 中（禁用） | 删除按钮禁用或排队到导出结束后安全执行（定稿：**禁用删除**，防写一半损坏） | 否（跳过） | 否（跳过） |
| `pendingAuth` | **授权并保存** | 删除 | 否（跳过） | **是**（语义映射为触发授权检查/导出；若已授权直接导出，未授权进 `pendingAuth` 保持并弹引导） |

**二次确认弹窗文案计算（M-02 / M-03）**：
- 所有确认弹窗 UI 展示的数字（`N` 选中数、`X` 可执行数、`Y` 跳过数）**必须由纯函数 `BatchSummary.compute(tasks, selectedIds, action)` 实时计算**，与点击确认后实际执行的过滤条件调用**同一个函数**——这样保证「弹窗说会暂停 2 个，点确认就绝不会暂停第 3 个」。
- M-02 单条删除：「正在下载」中的任务文案按 §9.2 区分普通未完成、待保存授权（提示「文件已下载到临时区但尚未保存到相册/文件夹，删除后该文件将被清除，不可恢复」）；「已下载」中的任务带默认勾选 **`☑ 同时删除已保存的原文件`** 与平台说明文案。

### 8.3 `DownloadScheduler` 队列调度器（D6 精确实现）

#### 8.3.1 D6「立即下载」开关的防误改机制（AC-24 / AC-29）

最容易写错的代码是：给 `settings.$autoDownload` 加一个订阅，一变化就遍历更新任务状态——这会导致把开关拨到 ON 时所有暂停任务突然全开始，违背 D6！

**正确实现（靠代码结构从根上杜绝）**：
- `autoDownload` 存在 `SettingsStore`（UserDefaults / Preferences，默认 `false`）。它的 setter **只做 `defaults.set(newValue, forKey:)` 持久化，不触发任何任务状态修改函数**。
- 全工程**只有两处**读取 `autoDownload` 来决定任务状态：
  1. `DownloadScheduler.enqueueNewTasks(items:)`：新任务创建入库那一刻读取一次 `let auto = SettingsStore.shared.autoDownload` → `status = auto ? .queued : .paused, pauseReason = auto ? nil : .autoStartOff`。
  2. 进程重启对账 `reconcileOnAppLaunch()`（见 §8.6，PRD §7.5 明确规定重启时退出前正在下载的任务：开关 ON 则自动续传，开关 OFF 则恢复 `paused(systemRestart)` 等待手动——这是 PRD 明文要求的重启边界，不是运行期开关切换）。
- 用户在运行期把开关从 OFF→ON 或 ON→OFF：仅改变之后新入队任务的初始状态，**绝不触碰存量 `queued`/`downloading`/`paused` 任务**。

#### 8.3.2 并发槽与调度循环算法

调度器必须是**单线程串行执行核心状态变更**（iOS 用 `@MainActor` 或专用 Swift `actor DownloadScheduler`；鸿蒙用 ArkTS 主线程 Task 队列或单 worker 串行队列），严禁在多个并发回调里各自 `activeCount += 1` 导致超发并发。

```swift
actor DownloadScheduler {
    private var runningTasks: [UUID: TransferHandle] = [:]   // taskId -> 活跃传输句柄
    private var ignoreWifiOnce: Set<UUID> = []               // 本次会话内单次允许蜂窝下载
    private var manuallyStartedSessionIds: Set<UUID> = []    // 本次会话内用户显式点过开始的任务（用于网络恢复自动续传）

    // 并发槽计算：PRD §10.1-6 定稿「调小并发上限不打断当前正在下载的，只限制后续新启动」
    private func availableSlots() -> Int {
        let limit = max(1, SettingsStore.shared.maxConcurrentDownloads) // 默认 2，可选 1..4
        return max(0, limit - runningTasks.count)
    }

    // 每次任务状态落库、任务完成/失败/暂停、网络变化、开关并发数变化后调用 kick()
    func kick() {
        // 1. 先处理网络约束（仅把不应继续的活跃任务停下来，但绝不因为 autoDownload 开关改状态）
        let net = NetworkMonitor.shared.current // .wifi / .cellular / .offline

        for (id, handle) in runningTasks where net == .offline {
            handle.pauseForReason(.network) // 保留进度，落库 paused(network)
            runningTasks.removeValue(forKey: id)
            manuallyStartedSessionIds.remove(id) // 等网络恢复按条件恢复（下方规则）
        }

        if SettingsStore.shared.wifiOnly && net == .cellular {
            for (id, handle) in runningTasks where !ignoreWifiOnce.contains(id) {
                handle.pauseForReason(.wifi) // status=waitingWifi, pauseReason=wifi
                runningTasks.removeValue(forKey: id)
            }
        }

        // 2. 取候选任务（排除 saving / pendingAuth：这些不耗网络，saving 直接异步跑导出即可）
        guard let allActive = try? DownloadStore.shared.fetchActiveNonTerminal() else { return }

        for t in allActive where t.status == .saving || (t.status == .failed && t.pendingSave) {
            StorageExporter.shared.exportInBackgroundIfNeeded(taskId: t.id) // 内部有防重入 Set 保证同任务只导一次
        }

        // 3. 自动入队候选：只选 status == .queued 的（paused 任务不在队列里，它们只通过用户手动 resumeManual 或明确的恢复规则转为 queued）
        let candidates = allActive
            .filter { $0.status == .queued }
            .sorted { $0.createdAt < $1.createdAt } // 先加入先调度（FIFO 队列公平）；列表 UI 展示仍按 createdAt DESC 固定排

        var slots = availableSlots()
        for t in candidates {
            guard slots > 0 else { break }
            if net == .offline {
                updatePausedKeepQueue(t.id, reason: .network) // 转 paused(network) 等网络恢复自动续
                continue
            }
            if SettingsStore.shared.wifiOnly && net == .cellular && !ignoreWifiOnce.contains(t.id) {
                try? DownloadStore.shared.updateStatus(t.id, to: .waitingWifi, pauseReason: .wifi)
                continue
            }
            startTransfer(t)
            slots -= 1
        }
    }

    // 用户手动点「继续 / 重试」或「批量下载」确认后调用：
    func resumeManual(taskIds: [UUID], confirmedCellularOnce: Bool = false) {
        for id in taskIds {
            if confirmedCellularOnce { ignoreWifiOnce.insert(id) }
            // 若沙箱已完整（pendingAuth / 保存失败 100%），直接进 saving，不走网络
            if let t = DownloadStore.shared.fetch(id), t.pendingSave {
                updateToSaving(t.id)
            } else {
                try? DownloadStore.shared.updateStatus(id, to: .queued, pauseReason: nil, clearError: true)
            }
            manuallyStartedSessionIds.insert(id)
        }
        kick()
    }

    // 网络从断开恢复 / Wi-Fi 连回时的自动恢复（尊重 pauseReason != user 原则）：
    func onNetworkConditionChanged() {
        if let pausedList = try? DownloadStore.shared.fetchPausedByReasons([.network, .wifi, .system]) {
            let net = NetworkMonitor.shared.current
            for t in pausedList {
                if t.pauseReason == .network && net != .offline {
                    // 网络断开恢复：仅当「开关 ON 自动启动」或「本会话内是用户手动开始过的任务」且不是纯手动暂停时才自动续
                    if SettingsStore.shared.autoDownload || manuallyStartedSessionIds.contains(t.id) {
                        try? DownloadStore.shared.updateStatus(t.id, to: .queued, pauseReason: nil)
                    }
                } else if t.pauseReason == .wifi && (!SettingsStore.shared.wifiOnly || net == .wifi) {
                    if SettingsStore.shared.autoDownload || manuallyStartedSessionIds.contains(t.id) {
                        try? DownloadStore.shared.updateStatus(t.id, to: .queued, pauseReason: nil)
                    }
                }
            }
        }
        kick()
    }
}
```

> **说明**：`updatePausedKeepQueue` 把因临时无网/切蜂窝而暂停的下载中转成 `paused(network)` / `waitingWifi` 时，通过 `manuallyStartedSessionIds` 或 `autoDownload` 记录恢复权限，保证「用户手动点开始 → 途中地铁断网 → 出地铁恢复网后能自动接着下」，同时「用户手动暂停（`pauseReason = user`）的任务在任何网络/开关变化下都绝不自动复活」。这与 PRD §6.4「恢复网络后，仅自动恢复非用户手动暂停且符合规则的任务」完全一致。

### 8.4 `TransferEngine`：Range 断点续传与精确字节落盘

#### 8.4.1 单任务下载执行循环（每个任务一个独立串行 worker）

```text
runTaskLoop(taskId):
  loop (max 403-refresh iterations = 2, transient retry = 2):
    1. 读最新任务记录 t = DB.fetch(taskId)
       if t.status 属于取消/暂停态（外部已改状态并取消了我）: 退出 worker，保留 .part，关闭句柄
    2. 检查本地 .part 真实大小：localBytes = fileStatSize(.partial/<taskId>.part)
       （只信任磁盘 stat 结果，若 localBytes > t.downloadedBytes 则以 localBytes 为准修正 DB）
    3. 构造请求 URL：t.remoteUrl（图片可能按 orig→4096x4096→large 降级链尝试）
    4. 构造 GET 请求：
       - 只设置 Header: User-Agent: <统一 UA 常量>, Accept: */*
       - 若 localBytes > 0: 设置 Range: "bytes=\(localBytes)-"
       - 显式不设 Referer（URLSession 默认跨站请求不会自动带 x.com Referer，但若从 WebView 上下文带过来要清掉；在 header 检查里确保 Referer == nil）
       - 若下载链路配置为兜底 mode=proxy：URL = baseUrl + "/api/download?mode=proxy&url=<enc>&quality=<enc>&media=<videoIndex>&refresh=false"，按需带 X-API-Key
    5. 发起流式请求（超时：连接 10s、无数据活动超时 30–60s）：
       收到 HTTP 响应头 (status, headers)：
       a) status == 200:
            if localBytes > 0:
                // 服务器忽略 Range！必须从头覆盖（AC-22）
                open .part with O_TRUNC（清空文件），writeOffset = 0
            else: writeOffset = 0
            total = headers["Content-Length"] 解析 Int64（无则 -1 表示未知大小）
            contentRangeTotal = nil
       b) status == 206:
            解析 Content-Range，格式严格正则 ^bytes (\d+)-(\d+)/(\d+|\*)$
            guard start == localBytes else:
                // start 不匹配：不写入！关闭连接，若 start==0 可清空重来；否则视为对齐异常重置文件从头下（最多1次）
                throw RangeMismatchError(serverStart: start, local: localBytes)
            total = (denominator != "*") ? Int64(denominator) : Int64(end + 1)（优先分母 total）
            // 以本地 writeOffset = localBytes 继续顺序 append 写（同时校验 fileHandle.offset == localBytes）
       c) status == 403（直连 video.twimg.com 直链过期）:
            关闭响应与临时句柄
            if refreshAttempts < 2:
                refreshAttempts += 1
                newURL = ParseService.reparseForExactVariant(tweetUrl: t.tweetUrl, mediaIndex: t.videoIndex ?? 1, quality: t.quality)  // refresh=true 绕过缓存
                if newURL != nil: DB.updateRemoteUrl(taskId, newURL); continue loop（回到步骤 2 按原 localBytes 续传）
                else: 标记 failed("链接已失效，请重试")，退出
            else: 标记 failed("链接已失效，请重试")，退出
       d) status == 404/403 且 kind == image 且还有降级档位:
            切换到下一档图片 URL，继续 loop（图片降级因文件大小可能变化，**若已下载过部分字节，换 name 档位后必须清零重下**，因为不同 name 图片字节内容不同！）
       e) 其他 4xx（400/422 等）: 标记 failed，退出
       f) 5xx / 超时 / 连接重置: 走有限次指数退避或转 paused(network)，退出或 loop

    6. 流式接收 body chunks（每个 chunk 通常 32KB–256KB）：
       每次循环前检查「取消/暂停标志位」（actor 状态或原子 Bool）：
         若外部用户点了暂停 → 立即停止读取流、关闭 URLSessionTask 或 ArkTS http request、flush 并 fsync 落盘当前字节、DB 更新 downloadedBytes、退出 worker
       写入文件：
         使用 RandomAccessFileHandle 在固定 writeOffset 处 write(chunk)，writeOffset += chunk.count
         （严禁多线程并发写同一个 fd 不指定 offset；单 worker 顺序 append 写入）
       更新统计：receivedBytes += chunk.count，计算瞬时速度（滑动 2 秒窗口字节均值）
       节流更新：
         - UI 进度回调：每 500ms 最多一次 → 发 Observable 事件（只更新对应卡片进度条与字节 label，不重排列表）
         - DB downloadedBytes 落库：每 1000ms 最多一次 → 轻量 UPDATE 单行

    7. 流正常结束（EOF）：
       最终 actualBytes = fileStatSize(.part)
       if total > 0 && actualBytes < total:
           // 提前断流未下完 → 视为可恢复网络中断，按断点继续 loop（算 transient retry）
       else:
           DB.update { totalBytes = actualBytes（若未知则回填实际值）, downloadedBytes = actualBytes }
           // 网络字节 100% 达成 → 进入阶段 B 导出（状态转 saving）
           DB.updateStatus(taskId, to: .saving)
           StorageExporter.export(taskId)   // 见 §8.5
           break loop
```

**单任务 worker 生命周期与取消竞态**：暂停按钮点击 → 先调 `TransferHandle.requestCancel()`（同步标记 `cancelRequested = true` 并 `urlSessionTask.cancel()`）→ worker 的 catch 分支捕获 `CancellationError` / `NSURLErrorCancelled` 时不把它当作「下载失败」，而是检查数据库最新 `status`（已是 `paused`）则只落库最终字节数并安静退出。防「用户点暂停却弹下载失败」经典 bug。

#### 8.4.2 双平台下载底层技术选型

| 平台 | 推荐主方案 | 为什么选它 / 关键注意点 | 后台与重启策略 |
| --- | --- | --- | --- |
| iOS | **自研流式 `URLSessionDataTask`（或 `URLSession.bytes(for:)` iOS 15+ async sequence）+ 自管 `.part` 文件写入** | `URLSessionDownloadTask` 自动管理临时文件在续传 `resumeData` 跨 403 换 URL 时容易失效（换 CDN 签名 URL 后旧 resumeData 无法复用），且暂停后要等系统生成 `resumeData` 回调；而自管 `URLSessionDataTask` + `Range: bytes=N-` + `.part` 文件 offset，**跨 403 换 URL 续传逻辑完全自主可控**，AC-22 抓包断言 Range 起点 100% 可验证。配合 `URLSessionConfiguration`（普通 default 会话用于精确暂停，`allowsCellularAccess` 配合 Wi-Fi 策略） | 退后台用 `UIApplication.shared.beginBackgroundTask`（约 30s 宽限期完成当前连接/落盘）+ 向用户说明大文件尽量前台；若选用 `background` URLSession 配置做长后台下载，需要用 `urlSession(_:task:didWriteData:)` delegate 写临时文件而非自带沙箱缓存文件。**推荐定稿：default 流式 session + BackgroundTask 宽限 + 挂起时落库保留进度，重启按 §7.5 自动续传（兼顾精度和可维护性）**；本地通知在 App 激活或后台完成导出时发送 |
| HarmonyOS NEXT | **自研流式 `@ohos.net.http`（`HttpRequest` `on('dataReceive')` / `on('dataEnd')`）+ `@ohos.file.fs` 按 fd 写入**（`request.agent` 作为备选） | `request.agent` 适合下到沙箱固定路径的简单任务，但其断点续传受任务 ID 与系统缓存管理约束，换 403 新 URL 后跨任务续传 `.part` 偏移需自行核对；`http.createHttp()` 流式 `dataReceive`（ArrayBuffer）直接写入 `fileIo` 文件描述符，Range 请求头、暂停 `destroy()`/取消订阅、字节统计完全自主可控，与 iOS 同一套算法 | 退后台遵循系统规范（短时延迟挂起；若系统因后台资源策略挂起网络 → 触发错误回调把任务转 `paused(system)`，`pauseReason = system`，回前台或网络恢复时按规则自动续传，见 PRD §7.5）；完成导出后发送本地通知 `notificationManager.publish`（需 `ohos.permission.NOTIFICATION_CONTROLLER` 不需要，普通通知权限在运行时向用户申请 `requestEnableNotification`） |

### 8.5 阶段 B 导出器 `StorageExporter`

#### 8.5.1 iOS：保存到相簿 **`x download`**（小写 x）

**权限准备**：
- `Info.plist` 必须同时配置：
  - `NSPhotoLibraryUsageDescription`（读写定位自定义相簿与管理资产）
  - `NSPhotoLibraryAddUsageDescription`（向相册添加内容）
- 使用 `PHPhotoLibrary.requestAuthorization(for: .readWrite)` 请求 **`.readWrite`** 权限（`.addOnly` 只能往系统临时相簿/最近项目写而**无法枚举和查找自建相簿 `x download`**，这是 S4 预研核心）。若用户只给了 `.addOnly`（iOS 16 有限照片选择器可能如此），按无权限处理进入 `pendingAuth` 引导去系统设置改「完全访问」，因为需要查找并入库到指定 `x download` 相簿。

**查找或创建 `x download` 相簿算法（防重复建同名相簿）**：

```swift
final class IOSAlbumExporter {
    private let albumTitle = "x download"          // 精确小写 x！
    private let albumIdKey = "ios_x_download_album_local_id"
    private(set) var albumLocalId: String? {
        get { UserDefaults.standard.string(forKey: albumIdKey) }
        set { UserDefaults.standard.set(newValue, forKey: albumIdKey) }
    }

    func resolveAlbumCollection() async throws -> PHAssetCollection {
        // 1. 先用持久化的 albumLocalIdentifier 精确查（即使相册里有多个同名相簿也锁定本 App 创建的那一个）
        if let savedId = albumLocalId {
            let fetched = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [savedId], options: nil)
            if let col = fetched.firstObject, !col.isPlaceholder {
                // 若用户手动在相册里改了这个相簿的名字，仍沿用该相簿或重建？定稿：优先沿用已绑定相簿 ID，但若名称已不含 x download 则尝试找标准名；通常直接沿用绑定 ID 最稳
                return col
            }
        }
        // 2. 没有持久 ID 或 ID 失效（用户删了相簿）→ 在自建相簿类型中查找名为 "x download" 的相簿
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "title = %@", albumTitle)
        let existing = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: fetchOptions)
        if let found = existing.firstObject {
            albumLocalId = found.localIdentifier
            return found
        }
        // 3. 确实不存在 → 创建相簿（performChanges 闭包内只创建 collection，返回后重新 fetch 拿 localIdentifier）
        var placeholderId: String?
        try await PHPhotoLibrary.shared().performChanges({
            let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: self.albumTitle)
            placeholderId = req.placeholderForCreatedAssetCollection.localIdentifier
        }, completionHandler: nil)
        // 异步等待 performChanges 完成（用 withCheckedThrowingContinuation 包住 completionHandler，上面闭包需完整实现为 async）
        let fetched = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [placeholderId ?? ""], options: nil)
        guard let col = fetched.firstObject else { throw ExportError.albumNotFound }
        albumLocalId = col.localIdentifier
        return col
    }
}
```
（工程实现时将 `performChanges` 包在 `withCheckedThrowingContinuation` 中等待完成回调后返回，上面仅示意关键调用逻辑。）

**图片与 MP4 入库执行步骤**：
1. 调 `resolveAlbumCollection()`（若权限非 `.readWrite` 抛 `ExportError.permissionDenied` → 上层把任务转 `pendingAuth`）。
2. 调 `PHPhotoLibrary.shared().performChanges({ ... })`：
   - 视频/动图（MP4）：
     `let req = PHAssetCreationRequest.forAsset()`
     `req.addResource(with: .video, fileURL: partialFileURL, options: nil)`（`PHAssetResourceCreationOptions` 可设 `originalFilename = task.fileName`）
     记录 `assetLocalId = req.placeholderForCreatedAsset.localIdentifier`。
   - 图片（jpg/png/webp）：
     注意 `PHAssetCreationRequest` 的 `.photo` 资源对 webp 兼容性：WebP 图片入库系统照片若不支持直接作为 `photo` 资源，可先用 `UIImage(data:)` 解码转 PNG/JPEG 数据通过 `.photo` `data` 资源写入（**但这会改变文件格式**）。**核实策略**：现代 iOS 16+ PhotoKit 支持 webp 图片资源（`UTType.webP`），优先直接 `addResource(with: .photo, fileURL:..., options:)` 并设置原始文件名；S4 预研真机验证 WebP 原图是否原样入库成功，若 iOS 16 特定版本拒绝 webp 资源则按内容类型转 PNG 并在任务中如实更新扩展名与格式（保证「能看、不丢」优先）。JPG/PNG 直接原样字节入库零重编码，保留原图画质与 EXIF。
     同时把 `req` 与目标相簿绑定：在 `performChanges` 里先创建 asset placeholder，再 `let albumChange = PHAssetCollectionChangeRequest(for: collection); albumChange.addAssets([assetPlaceholder] as NSArray)`。
3. `performChanges` 成功完成后：
   - 确认 `assetLocalId` 非空，并执行导出冲突命名一致性检查（iOS 相册允许同名资产并存，文件名冲突 `_1` 主要针对鸿蒙目录文件与任务表内展示重名：如果相册内已存在同名 `fileName` 的资产（可选：用 `PHAssetResource` 查 `originalFilename` 成本高，v1 采用「库内任务名冲突已在创建时防重 + 磁盘文件冲突 `_1`」策略即可满足不覆盖已有文件，因为 PhotoKit 入库绝不会覆盖已有资产）。
   - **DB 原子事务更新**：`status = completed`、`completedAt = Date()`、`destType = "iosPhotos"`、`destRef = assetLocalId`、`fileSizeSaved = 沙箱文件字节数`、`pendingSave = false`、`fileName`（如有变化则同步）、`lastPlayPositionMs` 保留。
   - **事务提交成功之后**：删除沙箱 `.part` 文件（释放双份副本空间）。
   - 异步生成并缓存缩略图到 `thumbLocalPath`（视频用 `AVAssetImageGenerator` 或 PhotoKit `PHImageManager.requestImage` 请求 `PHAsset` 缩略图写 JPEG 80% 到本地缩略图缓存目录，图片同理压缩尺寸，不直接存几十 MB 原图进内存）。

**本地第三方播放器播放 iOS 相册资产（`PHAsset` → 本地文件 URL）**：
MobileVLCKit `VLCMedia` 需要一个本地文件 URL（`file://...`）最稳定高效（直接传 `PHAsset` 对象给 VLC 不支持）。因此：
- 本地已下载视频点击播放：通过 `PHAsset.fetchAssets(withLocalIdentifiers: [task.destRef], options: nil)` 拿 `PHAsset` → `PHAssetResource.assetResources(for: asset).first` → `PHAssetResourceManager.default().requestData(for: resource, options: nil, dataReceivedHandler: ..., completionHandler: ...)` 把字节流写到 **临时播放缓存目录** `Library/Caches/PlaybackTemp/<taskId>_<fileName>`（若文件已存在且大小等于 `fileSizeSaved` 直接复用秒开！）。
- 播放结束后：可保留最近播放的 1–2 个临时文件加速下次秒开（总量上限如 1GB LRU 清理），或立即删除（PRD §7.2：「导出可播放的本地文件 URL 到临时播放缓存目录，播放结束/清理缓存时删除临时副本」——采用 LRU 保留最近 2 个 + 设置「清理缓存」一并清理，长期绝不占双份磁盘）。
- 若导出的临时文件已 100% 就绪且沙箱原本就有 `.part`（未导出前）：**直接播沙箱 `.part` 文件**（无需重导出相册），播放记忆位置照写 `lastPlayPositionMs`。

**iOS 删除资产与「用户点系统取消则保留记录」一致性（AC-27）**：
- 单删或批量删「已下载」且勾选「同时删除已保存的原文件」：
  - 收集所有 `destType == "iosPhotos"` 的有效 `PHAsset`（先从 `PHAsset.fetchAssets` 过滤出当前仍存在的资产；已在外部删除的资产直接视为「原文件不存在」）。
  - 调用 `PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.deleteAssets(assetsToDelete as NSArray) }, completionHandler: { success, error in ... })`。
  - 系统会自动弹出「是否要删除这些照片/视频？」系统确认框（文件进入系统「最近删除」）。
  - **`success == true`**（用户点了删除）→ 事务删除 DB 中对应记录并清理缩略图缓存。
  - **`success == false`**（用户点了取消，或系统报错）→ **整体取消本次删除，App 内 DB 记录一行都不删**，Toast「已取消删除」（若 error 非取消错误则显示对应原因）。绝不先删 DB 记录再调 PhotoKit！

#### 8.5.2 HarmonyOS NEXT：保存到 `Download/<包名>/X download`（大写 X，D1）

**持久目录授权（前置到前台用户操作时刻）**：
- 不使用 `Environment.getUserDownloadDir()`（手机返回 801 不支持，PRD §0.2-7 已核实）。
- 触发时机：鸿蒙端首次「前台主动开始下载」（M-01 确认且 `autoDownload` 开、单媒体点下载立即开始、单条点「继续」、确认「批量下载」）且本地 `harmonyRootDirUri` 为空时，先调用 `DocumentViewPicker` 的 DOWNLOAD 模式（`pickerMode = picker.DocumentPickerMode.DOWNLOAD`，API 12+）获取持久目录 URI（系统自动创建 `Download/<应用包名>/` 并跳过文件选择界面）。
- **持久权限保存与激活**：将返回的目录 URI 字符串存入 Preferences `harmonyRootDirUri`，标记 `harmonyRootPersisted = true`；冷启动后按系统接口要求调用权限激活接口（如 `FileSharePersistence` / `ohos.fileshare` 相关持久授权激活接口或 picker 返回即持久生效——**具体持久激活 API 形态列入 S2 真机预研核对目标系统版本 SDK**，失败则下次前台点「授权并保存」重新拉起 DOWNLOAD 授权）。

**子目录 `X download` 创建与 D1 降级逻辑**：

```ts
// ArkTS 伪代码级参考（具体 mkdir URI 形式在 S2 预研锁定）
async function resolveTargetDirUri(context: common.UIAbilityContext): Promise<{ dirUri: string, effectiveLabel: string, usingSubDir: boolean }> {
  let rootUri = PreferencesStore.getString('harmonyRootDirUri', '');
  if (!rootUri) throw new Error('DIR_AUTH_MISSING'); // 上层转 pendingAuth 并在前台拉起授权

  // 尝试在 rootUri 下创建并访问 "X download"（大写 X，中间半角空格）子目录
  const subDirUri = rootUri.endsWith('/') ? (rootUri + 'X download') : (rootUri + '/X download');
  try {
    // 使用 fileIo（@ohos.file.fs）尝试创建子目录；若已存在视为成功（捕获 FileExists 错误码）
    // 注：Document Picker 返回的目录 URI 支持通过对应 fileIo/fs 路径操作访问（S2 验证 URI 与沙箱路径映射方式）
    await fs.mkdir(subDirUri, true); // recursive = true（若 API 12 第二参数语义以 SDK 为准则先 access 判断再 mkdir）
    return { dirUri: subDirUri, effectiveLabel: `Download/${bundleName}/X download/`, usingSubDir: true };
  } catch (e) {
    // 判断「已存在」错误码则视为子目录可用
    if (isFileAlreadyExistsError(e)) {
      return { dirUri: subDirUri, effectiveLabel: `Download/${bundleName}/X download/`, usingSubDir: true };
    }
    // 真机系统限制不允许在该目录 URI 下 mkdir 子目录 → 按 D1 预案降级直接写 Download/<包名>/
    DiagnosticsKit.log('export', 'mkdir X download failed, fallback to root uri, code=' + String(e?.code));
    SettingsStore.shared.harmonyEffectiveSubDir = false;
    return { dirUri: rootUri, effectiveLabel: `Download/${bundleName}/`, usingSubDir: false };
  }
}
```

**分块流式写入与大小校验**：
1. 根据 `resolveTargetDirUri` 拿到目标目录 URI；处理同名冲突：用目标 URI + 文件名构造目标文件 URI，若文件已存在（`fs.accessSync`）则在扩展名前循环追加 `_1`、`_2` 直到不存在；确定最终 `finalFileName`。
2. 打开源 `.part`（只读 `fs.OpenMode.READ_ONLY`）和目标文件（`CREATE | READ_WRITE | TRUNC` 若新建），用固定 **256KB 或 512KB `ArrayBuffer`** 循环 `fs.readSync(srcFd, buf, { offset: readOffset })` → `fs.writeSync(dstFd, buf, { length: readLen })`，累加 `writtenBytes`，**绝不把整个视频一次性读进内存**（防大视频 OOM）。导出进度写入任务 ViewModel 显示「保存中… X%」（状态 `saving`）。
3. 关闭句柄后校验 `writtenBytes == partialActualBytes`（且与 `fileSizeSaved` 预期一致）：不一致则删掉写了一半的目标残文件并抛 IO 错误（保留源 `.part` 不删，置 `failed` 保存失败）。
4. 成功后：DB 原子事务写 `status = completed`、`completedAt`、`destType = "harmonyFile"`、`destRef = 目标文件 URI`、`fileName = finalFileName`、`fileSizeSaved = writtenBytes` → 删沙箱 `.part` → 生成缩略图缓存。
5. **删除文件**：鸿蒙删除公共目录文件时，若系统要求通过 `fileshare` 或 picker 持久权限删除，用授权 URI 对应的 `fs.unlink(targetUri)` 执行；若跨重启权限失效提示重新授权（S2 验证跨重启免弹窗删除自建文件）。
6. **UI 说明**：设置页「保存位置」永远显示 `effectiveLabel`（真实生效路径，降级时显示 `Download/<包名>/` 不假装在子目录），并展示副标题：「文件在系统「文件管理」App 对应目录查看；公共目录文件默认不会在系统图库相册显示。」

### 8.6 进程重启对账（Reconciliation）与外部文件丢失处理

**冷启动对账算法（App 启动后台 IO 队列执行，在开放用户下载操作前或并行安全执行）**：

```text
reconcileOnAppLaunch():
  1. 扫描 .partial 目录得到所有 <taskId>.part 文件的真实大小 map: diskSize[taskId]
  2. 查 DB 所有 status != 'completed' 的记录：
     for each t:
       a) 如果 DB 有非完成任务但磁盘无 .part 文件：
          if t.pendingSave || t.status == 'saving':
              // 临时文件意外丢失（不应发生，除非外部清理）：重置 pendingSave=false, downloadedBytes=0, totalBytes=-1（或保留原总大小），状态按 autoDownload 规则恢复
          else:
              downloadedBytes = 0
          状态重置：status = autoDownload ? .queued : .paused(pauseReason = .systemRestart)
       b) 有 .part 文件：用 diskSize[t.id] 覆盖 DB.downloadedBytes（修正「内存推进了但未来得及写库就被杀」的滞后字节）
          if t.status in ['saving', 'pendingAuth'] or (t.totalBytes > 0 and diskSize >= t.totalBytes):
              // 网络字节已下完：重新检查导出条件
              status = 'pendingAuth'（若当前无导出权限）或 'saving'（稍后调度器 kick 直接触发导出，0 网络流量）
          else if t.status in ['downloading', 'queued', 'preparing', 'waitingWifi']:
              // PRD §7.5：退出前正在下载/排队的任务
              if SettingsStore.shared.autoDownload == true:
                  status = 'queued', pauseReason = null   // 开关 ON 且满足网络/Wi-Fi 条件则自动 Range 续传
              else:
                  status = 'paused', pauseReason = .systemRestart  // 开关 OFF 则等待用户手动开始
          else if t.status == 'paused' and t.pauseReason == 'user':
              // 用户手动暂停的永远保持暂停！
              status = 'paused', pauseReason = .user
          else: // paused(network/wifi) 或 failed 保持原状态（failed 不自动重启，手动重试）
              keep as is
  3. 清理孤儿 .part：遍历磁盘所有 .part 文件名 taskId，若 DB 中已不存在该 taskId 的记录 → 删除该孤儿文件（防卸载前崩溃留下的无主垃圾永久占盘）
  4. 对已下载任务（status == 'completed'）做轻量存在性抽样或进入「已下载」Tab 时校验 destRef：
     - iOS: PHAsset.fetchAssets(withLocalIdentifiers:) 查不到 → 标记内存 `externalMissing = true`（UI 卡片标「原文件不存在」）
     - 鸿蒙: 检查文件 URI 是否可访问 → 同上
```

**外部文件丢失点击行为（PRD §7.5 / §9.5）**：
- 已下载卡片点播放/看图时若检测到原文件不存在 → 弹窗「找不到原文件，可能已在相册或文件管理中被删除」，按钮「移除这条记录」（只删 DB 记录）/「取消」（【P1】可再加「重新下载」跳原 `tweetUrl` 重新走解析下载）。
- 已下载点删除时若文件本就不存在 → 视为原文件已删除，直接清理本地记录并在结果 Toast 说明「原文件已不在，已移除记录」，不报「删除失败」吓用户。

### 8.7 缩略图缓存与存储占用统计口径

- **缩略图二级缓存**：
  - 内存缓存：iOS `NSCache<NSString, UIImage>`（`totalCostLimit` 设 ~48MB）/ 鸿蒙自实现带权重 LRU（按解码后字节数估算，上限 ~32MB）。
  - 磁盘缓存：`Library/Caches/Thumbnails/<imageMediaKey 或 itemHash>.jpg`（鸿蒙 `cacheDir/thumbnails/`），统一尺寸压缩至最长边 ≤ 320px、JPEG quality 0.8（单张 10–25KB），离线秒开。
  - 来源优先级：`thumbLocalPath`（磁盘缓存）> 内存解码 `remoteThumbUrl`（经 URLSession 无 Cookie session 下载，带内存/磁盘缓存）> 类型占位 SVG/图标。
- **设置页「存储占用明细」（PRD §10.1 第 9 项）精确口径**：
  - 「浏览快照缓存 XX MB」= 遍历 `SnapshotStore` 当前快照目录所有文件大小之和（实时算文件系统大小，不信 DB 缓存字段）。
  - 「下载临时文件 XX MB」= 遍历沙箱 `.partial` 目录所有 `.part` 文件大小之和（**只算未导出沙箱临时文件**；已导出到相册/公共目录的文件归系统管理，不虚算成 App 沙箱占用）。
  - 附加展示「播放与缩略图缓存 XX MB」（可在点击「清理浏览快照」或单独清理缩略图缓存时释放，**清理缓存绝不删除 `.part` 与 DB 任务记录**）。

---

## 9. 第三方视频播放器与 O6 自动横竖屏（P-09、AC-36/37）

> 本章实现最新补充定稿 **O6**（对应验收 **AC-36** 与 **AC-37**）以及原播放器需求（AC-08～AC-10、AC-26）和 O4 多视频切换（AC-35）。

### 9.1 引擎选型与许可证合规落地

| 平台 | 定稿引擎 | 集成方式 | 许可与合规要求（写入工程与「开源许可证」页） |
| --- | --- | --- | --- |
| iOS 16+ | **MobileVLCKit**（libVLC 内核） | 使用官方预编译动态 framework（通过 CocoaPods `pod 'MobileVLCKit'` 或官方 xcframework 动态嵌入，`Embed & Sign` 动态链接，**严禁静态库直接链进主二进制**导致闭源合规问题） | **LGPL-2.1+**：① 动态框架随包分发允许用户替换；② 设置「开源许可证」页展示 MobileVLCKit / libVLC 的 LGPL-2.1 全文与版权声明、对应源码获取说明（附官方下载地址文字）；③ 不修改 libVLC 源码（若修改必须公开对应修改部分源码）；④ 在播放器界面显示「MobileVLCKit」引擎标识 |
| 鸿蒙 NEXT API 12+ | **CcPlayer（`@seagazer/ccplayer`）+ IjkPlayer 内核插件（`@seagazer/ccplayer-ijk` 或 `@ohos/ijkplayer`）**，XComponent surface 渲染 | OHPM 包管理安装，通过 CcPlayer 自定义内核接口绑定 Ijk 解码插件；控制 UI 使用**自研 ArkUI 覆盖层**叠在播放器 surface 上方，不依赖 CcPlayer 默认皮肤也可统一视觉 | ① CcPlayer 按其开源许可证（Apache-2.0 或组件声明）保留版权/NOTICE 并在许可证页展示；② IjkPlayer / FFmpeg 选用 **LGPL-2.1+ 兼容编译配置**（FFmpeg configure **严禁开启 `--enable-gpl`**、不链 x264 等 GPL 组件；H.264 优先走系统硬件解码降低许可与性能风险）；③ FFmpeg/Ijk 以**动态库 `.so` 形式**随包加载；④ 许可证页展示对应 LICENSE 原文并说明源码获取方式（上架/分发前开发核对实际 OHPM 包内 LICENSE 文件） |
| 备选说明 | KSPlayer（仅评估记录） | 默认 GPL-3.0 | **本项目默认不采用其 GPL 版**（会强制 App 源码 GPL 开源）；只有取得作者 LGPL/商业授权后才可作为备选替换 iOS 引擎（许可证页已按原型含 KSPlayer 说明项展示原因） |

### 9.2 播放会话模型与片源加载时序（先弹窗、后解析）

#### 9.2.1 `PlayerSession` 核心状态字段

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `sessionId` | UUID | 本次播放会话唯一 ID（每次打开新播放器生成新实例；`goNode` 或重开即全新会话） |
| `source` | Enum | `online`（在线解析 CDN MP4）/ `local`（本地已下载文件或沙箱完整文件） |
| `items` | `[PlayableItem]` | 本次可切换的视频列表（只含视频/MP4 动图，不含图片）：元素含 `mediaIndex`（1 起）、`title`、`posterUrl`、`quality`、`url`（当前流地址）、`localFilePath`（本地源）、`estimatedWidth` / `estimatedHeight`（解析档位或本地任务记录的 `width`/`height`）、`durationSec` |
| `index` | Int | 当前在 `items` 中的下标 0..count-1（UI 显示 `index + 1` / `count`） |
| `phase` | Enum | `loading`（海报 + 中央菊花 + 左上 ✕）/ `playing` / `paused` / `error` |
| `currentWidth` / `currentHeight` | Int | 当前用于方向判定的宽高（初值来自 `estimatedWidth/Height`，首帧后可能被解码器实测值校正一次） |
| `manualOrientation` | Enum? | `nil`（未手动干预，按尺寸自动）/ `.landscape` / `.portrait`（手动覆盖，**仅当前会话当前视频有效，换视频或重开清空**） |
| `landscapeMode` | Bool | **当前 UI 容器实际方向**（`true` = 横屏，`false` = 竖屏）。方向状态机的唯一输出真值 |
| `firstFrameCorrected` | Bool | 当前视频是否已执行过一次「首帧实测尺寸校正」（防止解码器多次回调尺寸导致方向反复横跳） |
| `positionMs` / `durationMs` | Int64 | 当前播放进度 / 总时长（本地续播取 `lastPlayPositionMs`，剩余 <5s 或已看完则从头播） |
| `rate` / `muted` | Float / Bool | 倍速（`0.75 / 1 / 1.25 / 1.5 / 2` 循环）/ 静音 |
| `controlsVisible` / `lastInteractionAt` | Bool / Date | 控制栏显隐（单击画面切换；无操作 3s 自动隐藏，暂停或拖进度条时常驻） |
| `retryCount` | Int | CDN 403 自动重取重试计数（上限 2） |
| `errorText` | String? | `error` 态友好文案（区分「视频暂时无法解析」/「网络连接失败」/「视频链接已过期」） |

#### 9.2.2 打开播放器与片源决策时序

```mermaid
sequenceDiagram
    participant U as 用户
    participant G as BridgeGateway / UI 点击
    participant PS as PlayerSession + PlayerKit
    participant LM as 本地已完成记录查询
    participant P as ParseClient (缓存+限流+在途合并)
    participant E as 第三方引擎 (VLCMediaPlayer / CcPlayer+Ijk)

    U->>G: 点击第 videoIndex 个视频 / 已下载卡片视频
    G->>PS: openPlayer(tweetId, videoIndex, originContext)
    Note over PS: ① 立即（≤100ms）创建 PlayerSession 并 present 全屏模态<br/>初始 phase = loading（本地直读命中则直接准备播放），landscapeMode 暂保持竖屏或按本地已知尺寸立即定方向<br/>② 背景黑色 + 海报图 + 中央 loading + 左上角立即可点 ✕ + 引擎名标识
    PS-->>U: 显示第三方播放器模态（不阻塞等待接口返回！）
    alt 来源是本地「已下载」或该媒体已有完成本地文件
        PS->>LM: 查 dedupeKey 对应 completed 任务且文件存在？
        LM-->>PS: 命中（本地 file URL 或 PHAsset 导出临时 URL）
        PS->>PS: currentWidth/Height = task.width/height（无则用视频元数据探测 AVAsset tracks / fileIo 解析）→ applyAutoOrientation() 定方向
        PS->>E: setMedia(localFileURL, headers 无 Referer 本地无需), 从 lastPlayPositionMs 续播（<5s 余量规则）
        PS->>E: play() → phase = playing
    else 在线片源（未下载）
        PS->>P: parse(tweetUrl, refresh: false)（查 4min 缓存，无则在途合并调 /api/parse）
        alt 解析成功且找到对应 mediaIndex 分组
            P-->>PS: 该 media_index 组 best variant（含 url, width, height, quality）
            PS->>PS: items 更新为该推文全部可播视频（每项各自取该组 is_best！），定位 index = videoIndex - 1
            PS->>PS: currentWidth/Height = variant.width/height（缺失时用 domWidth/domHeight）<br/>调 applyAutoOrientation()：宽>高 → 切横屏；高>宽或相等 → 保持竖屏
            PS->>E: 构建 VLCMedia / CcPlayer 数据源(url, headers: UA + Accept: */*，无 Referer) 并 play()
            E-->>PS: 首帧渲染回调 / 尺寸回调 → 若实测宽高与预估方向不符且未校正过 → 校正方向一次
            PS->>PS: phase = playing
        else 解析失败 / 403 重试耗尽
            PS->>PS: phase = error, errorText = 对应原因（保留左上 ✕ 与「关闭」按钮）
        end
    end
```

> **本地优先是否适用于首页点已下载过的视频？**
> PRD §8.3「片源优先级：① 本地已下载文件（该媒体已有完成的本地记录且文件存在）→ 直接播放本地文件，离线无网也可播；② 否则在线解析」。因此首页/详情点视频时也可先查一次 `DownloadStore` 是否有该 `tweetId + videoIndex` 的 `completed` 记录且 `destRef` 对应文件仍在 → 有则直接播本地（秒开、零解析、省流量、离线可播），播放来源标记 `source = .local`；没有才走在线解析。**AC-09**（已下载视频断网可播）同时覆盖「从已下载 Tab 打开」和「从首页打开已下载媒体走本地优先」两种路径。

### 9.3 O6 自动横竖屏核心算法（纯函数，可单测 100% 覆盖）

#### 9.3.1 方向判定与状态迁移规则

**方向分类 `OrientationKind`**（用于描述视频内容形态）：
```swift
enum VideoShape: String, Codable { case landscape, portrait, square }

func videoShape(width: Int, height: Int) -> VideoShape {
    if width > height { return .landscape }
    if height > width { return .portrait }
    return .square
}
```
注意：若 `width <= 0` 或 `height <= 0`（解析元数据缺失且 DOM 也没有），视为未知尺寸 → **初始保持竖屏（`landscapeMode = false`）**，等解码器首帧回调真实宽高后再执行「首帧校正一次」。在上表分类前需处理未知：`width > 0 && height > 0` 才参与比较，否则默认竖屏。

**方向状态机（`landscapeMode` 唯一真值 + `manualOrientation` 覆盖标记）**：

| 触发事件 | 对 `manualOrientation` 的处理 | 对 `landscapeMode` 的计算规则 | 是否触发解码器切换/重载 |
| --- | --- | --- | --- |
| 新打开播放器会话 | 设为 `nil` | 初始 loading 保持 `false`（竖屏 loading 海报 + ✕）；解析得到 `width`/`height` 后执行自动判定：`w > h → true`，否则 `false`（含方形与未知） | 打开/加载新片源 |
| 手动点顶部「⇄ 横屏 / 竖屏」按钮 | 写入当前**目标**方向：当前是横屏点按钮 → `manualOrientation = .portrait`；当前是竖屏点按钮 → `manualOrientation = .landscape` | `landscapeMode = (manualOrientation == .landscape)` | **不重新解析/重载片源**，只切容器方向与横竖屏 UI 布局（无缝旋转当前播放画面） |
| 点击「下一个视频 / 上一个视频」（O4 P1） | **清空 `manualOrientation = nil`**（定稿强约束） | 先取新 `items[newIndex]` 的预估 `width`/`height`（本地已知或已缓存解析 `width`/`height`），重置 `firstFrameCorrected = false`：按新尺寸自动判定 `w > h → true` 否则 `false` | 释放当前旧媒体流（`stop`）→ 换新媒体源播放（复用解析结果不重调 API）→ `positionMs = 0` |
| 解码器首帧尺寸回调 `onVideoSize(w, h)`（或 `VLCMediaPlayer` `videoSize` 有效更新） | 不变 | 更新 `currentWidth = w, currentHeight = h`；若 `!firstFrameCorrected && manualOrientation == nil` 且 `shapeOf(w,h) != shapeOf(oldW,oldH)` 且 `w>0 && h>0` → 按真实宽高重新设置 `landscapeMode`（仅校正这一次）；然后 `firstFrameCorrected = true` | 不重载片源，只按需调整方向一次 |
| 物理手机横转/竖转（重力感应变化） | 不变 | **完全忽略！** 不监听加速度计自动旋转，方向只由「视频宽高比 + 手动按钮」驱动（PRD §8.3「不依赖纯重力感应乱转」） | 无 |
| 关闭播放器（✕ / 系统返回 / Esc / 下滑手势） | 会话销毁 | `closeOnce()` 中统一先恢复窗口为竖屏，关闭整个播放器 | 释放解码器 |

**核心 Swift 参考实现（ArkTS 一比一翻译）**：

```swift
enum PlayOrientation: String, Codable { case landscape, portrait }

struct OrientationDecision {
    let landscapeMode: Bool
    let reasonText: String   // 展示在播放器副标题，如「宽>高 自动横屏」「高>宽 自动竖屏」「宽=高 方形默认竖屏」「已手动切换方向」
}

struct PlayerOrientationPolicy {
    static func shape(w: Int, h: Int) -> VideoShape {
        guard w > 0, h > 0 else { return .square } // 未知尺寸先按默认竖屏处理
        if w > h { return .landscape }
        if h > w { return .portrait }
        return .square
    }

    /// 统一计算入口：只根据 session 当前 manualOrientation + 当前视频宽高决定方向，纯函数无副作用
    static func decide(manual: PlayOrientation?, width: Int, height: Int) -> OrientationDecision {
        if let m = manual {
            return OrientationDecision(landscapeMode: (m == .landscape), reasonText: "已手动切换方向")
        }
        switch shape(w: width, h: height) {
        case .landscape: return OrientationDecision(landscapeMode: true,  reasonText: "宽>高 自动横屏")
        case .portrait:  return OrientationDecision(landscapeMode: false, reasonText: "高>宽 自动竖屏")
        case .square:    return OrientationDecision(landscapeMode: false, reasonText: "宽=高 方形默认竖屏")
        }
    }
}
```

**会话方法绑定**：

```swift
extension PlayerSession {
    // 手动切换按钮：显示目标方向文案 —— 当前横屏显示「⇄ 竖屏」，当前竖屏显示「⇄ 横屏」
    var manualToggleButtonTitle: String { landscapeMode ? "⇄ 竖屏" : "⇄ 横屏" }

    func applyAutoOrientation() {
        let item = items[index]
        let decision = PlayerOrientationPolicy.decide(manual: manualOrientation, width: item.width, height: item.height)
        setLandscapeMode(decision.landscapeMode, reason: decision.reasonText) // 内部：改属性 → 调原生窗口方向 API → 刷新 UI（不改变播放进度）
    }

    func toggleManualOrientation() {
        let target: PlayOrientation = landscapeMode ? .portrait : .landscape
        manualOrientation = target
        applyAutoOrientation()
    }

    func switchToVideo(at newIndex: Int) {
        guard newIndex >= 0 && newIndex < items.count, newIndex != index else { return }
        engine?.stop()                          // 释放旧流解码器（不关闭播放器窗口本身）
        index = newIndex
        manualOrientation = nil                 // O6：清手动覆盖
        firstFrameCorrected = false
        positionMs = 0
        durationMs = Int64((items[index].durationSec ?? 0) * 1000)
        items[index].width  = items[index].estimatedWidth  ?? items[index].width
        items[index].height = items[index].estimatedHeight ?? items[index].height
        applyAutoOrientation()                  // 按新机位尺寸重判方向
        loadCurrentItemIntoEngine(autoPlay: true) // 用已有解析结果换流播放（不重新解析 API）
    }

    // 解码器首帧宽高回调（MobileVLCKit 媒体属性 videoSize 变为非 0 / Ijk 视频尺寸变化回调）
    func onDecoderReportedSize(width w: Int, height h: Int) {
        guard w > 0, h > 0 else { return }
        let oldShape = PlayerOrientationPolicy.shape(w: items[index].width, h: items[index].height)
        let newShape = PlayerOrientationPolicy.shape(w: w, h: h)
        items[index].width = w
        items[index].height = h
        if !firstFrameCorrected {
            firstFrameCorrected = true
            if oldShape != newShape {
                applyAutoOrientation()          // 首帧尺寸与预估不一致，仅校正这一次（尊重 manualOrientation 若已存在）
            }
        }
        refreshSubtitleDimensionsOnly()         // 只更新顶部尺寸副标题，不再动方向
    }
}
```

**与交互原型 v1.1 节点对应关系（保证设计/原型/实现术语一致）**：
原型左侧 6.1 分组共 7 个播放器节点，线上真实状态映射如下（原型是把这些方向组合拆成了可一键直达的演示状态节点）：

| 原型节点 ID | 线上对应状态 | 原型演示入口特征 |
| --- | --- | --- |
| `N-PLAYER-LOADING` | `phase == .loading`（尚未解析完成，竖屏 loading 容器） | 立即弹窗、海报 + loading + 左上常驻 ✕ |
| `N-PLAYER-LANDSCAPE` | `landscapeMode == true` 的横屏全屏态（自动横屏或手动切横屏） | 横版视频解析完成后自动进入，或手动点「横屏」进入 |
| `N-PLAYER-PORTRAIT` | 竖版视频自动竖屏全屏（`orientation == portrait` 且 `manualOrientation == nil`） | 点 9:16 竖版视频自动落此视觉态 |
| `N-PLAYER-ONLINE` | 横版视频被手动切回竖屏（`manualOrientation != nil` 且 `landscapeMode == false`）或方形默认竖屏 | 手动覆盖「已手动切换方向」标记 |
| `N-PLAYER-MULTI` | 多视频（`items.count > 1`）且当前为竖屏方向的控制态 | 显示 `1/3` 与「‹ 上一个」「下一个 ›」按钮 |
| `N-PLAYER-LOCAL` | `source == .local` 本地离线播放（方向同样按 `width`/`height` 走 O6，横屏视频本地播放同样进横屏容器） | 带断点续播位置、不请求 `/api/parse` |
| `N-PLAYER-ERROR` | `phase == .error` 失败态（带「重试」与「关闭」按钮） | 403 重取失败或解析失败 |

> **注意**：以上线上状态共享**同一个 `PlayerViewController` / 播放器容器与同一个 `PlayerSession` 实例**！所谓「横屏态 ↔ 竖屏态」的切换只改窗口方向几何与 UI 约束，**绝不销毁或重建 `PlayerSession`**（所以切换方向播放不中断、进度不归零）；而原型为了左侧导航能高亮不同节点，在演示状态切换时会直接切预览模板，这是原型展示方式与线上真实运行时机制的唯一差异（线上换视频才重建媒体源，但仍在同一窗口会话内）。**验收 AC-36/37 以真实播放连续不中断 + 方向正确为准**。

### 9.4 iOS MobileVLCKit 集成与控制层实现细节

1. **播放视图层级（自研控制层，不用 VLC 自带 UI）**：
   ```text
   PlayerViewController.view (背景 #000000，isModalInPresentation = true 防意外下拉 dismiss 绕过序列)
   ├── blurredPosterImageView       （模糊封面填充层：poster 图 + UIVisualEffectView blur 或 CIImage 模糊，铺满全屏）
   ├── playerDrawableContainerView  （VLCMediaPlayer.drawable 指向它：UIView，内部子视图按 aspect fit 由 VLC 渲染或约束比例）
   ├── posterImageView              （loading 海报，首帧回调后隐藏）
   ├── centerOverlayView            （loading 菊花 / 暂停大播放钮 / error 错误卡）
   ├── engineBadgeLabel             （底部悬浮胶囊：「⚡ MobileVLCKit · 第三方原生播放器（非网页 video） · 当前横屏/竖屏」）
   ├── topBarView                   （渐变背景：左 ✕ [44×44pt 热区] · 中标题+尺寸方向副标题 · 右「⇄ 横屏/竖屏」按钮）
   └── bottomControlView            （进度 Slider + 时间 + 播放/暂停 + 上一个/下一个(仅多视频) + 倍速 + 静音）
   ```
2. **无 Referer 与 headers 设置**：
   - `let media = VLCMedia(url: streamURL)`
   - 自定义网络参数通过 `media.addOptions([...])` 配置：
     - `"network-caching": 1200`（毫秒，网络缓冲约 1.2s 兼顾首帧 <2s 与拖动流畅）；
     - `"http-user-agent": AppConstants.CDN_USER_AGENT`（常规移动/桌面浏览器 UA 字符串，与下载器一致）；
     - `"http-referrer": ""`（或不设置该项并确保不写入 `http-referrer`；libVLC 默认 HTTP 请求不会伪造 `x.com` Referer，显式传空字符串确保无 Referer）。**S3 预研用抓包代理（如 Charles/Proxyman 或本地 mitm 记录）断言请求头无 `Referer` 或为空**。
   - 本地文件播放：`VLCMedia(url: localFileURL)` 直接读沙箱文件 URL，不走网络。
3. **解码器事件回调**：
   - 遵守 `VLCMediaPlayerDelegate`：
     - `mediaPlayerStateChanged(_ notification: Notification)`：`.playing` → `phase = .playing`、首帧出画后隐藏海报；`.paused` → 更新播放钮；`.error` / `.stopped`（非主动 stop）→ 若是在线流且错误疑似 403/HTTP 失败，触发 403 重取重播流程；否则 `phase = .error`。
     - `mediaPlayerTimeChanged(_ notification: Notification)`：约每秒回调，更新 Slider 值与时间 label（不重建视图）；拖动 Slider 中不覆盖 Slider 值。
   - 视频真实宽高获取：`mediaPlayer.videoSize`（`CGSize`，VLC 解码出视频轨道后有效，包含 SAR 像素宽高比处理后的尺寸）在 `mediaPlayerStateChanged` 进入 `.playing` 后轮询最多 2s（每 100ms 查一次直到 `videoSize.width > 0`）→ 调 `session.onDecoderReportedSize(width: Int(vs.width), height: Int(vs.height))`。同时可用 `media.tracksInformation` 中 `Video` track 的 `width`/`height` 兜底（在 `.opening`/`.buffering` 阶段即可读轨道宽高，比首帧更早知道方向！）。
4. **倍速 / 快进快退 / Seek / 静音**：
   - 倍速：`mediaPlayer.rate = Float(rateValue)`（`VLCMediaPlayer.rate` 支持 0.25–4.0 变速不变调，需开启 libVLC 默认 pitch 处理）。
   - 左右半屏双击快退/快进 10s：双击手势识别器判断 `location.x < view.bounds.width/2` 调 `jumpBackward(10)`，右侧调 `jumpForward(10)`（VLC API `jumpBackward(_ interval: Int32)` / `jumpForward(_ interval: Int32)`，或精确算 `position` 后 seek 避免溢出片头片尾），并显示短暂气泡「⏪ -10s」/「+10s ⏩」。
   - 竖屏下滑手势跟手关闭：仅当 `!landscapeMode` 且手指起点不在底部进度 Slider 热区、非进度拖动中时启用 `UIPanGestureRecognizer`，跟手向下平移整个播放器 View，位移超过阈值（如 140pt）或向下速度 > 800pt/s 松手 → 执行 `closeOnce()`；未达阈值弹簧动画回原位。横屏态关闭该下滑手势避免误触，横屏用 ✕ 或返回。
5. **音频与系统协同**：
   - 打开原生播放器时：通过 `webView.evaluateJavaScript("window.__xdlNativePlayerActive = true; window.__xdlPauseAllWebVideos && window.__xdlPauseAllWebVideos();", ...)` 设置播放器独占标志并暂停源业务 WebView 内网页音视频（`media-hook.js` 的 `play()` hook 在 `__xdlNativePlayerActive == true` 期间拦截非静音网页播放；记录不自动恢复，关闭后网页视频保持暂停，防止突然出声）。
   - 激活音频会话：`try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])` + `setActive(true)`（本地/流媒体视频正常输出声音，尊重 App 内静音按钮 `audioOutputEnabled` 或 VLC 音量设为 0）。
   - 电话/闹钟/ Siri 中断监听 `AVAudioSession.interruptionNotification`：`.began` → 自动 `pause()` 并记忆中断前是否在播；`.ended` 且 `shouldResume` → 提示或自动恢复播放（来电中断自动暂停满足 PRD §8.3）。
   - 屏幕常亮：播放中 `UIApplication.shared.isIdleTimerDisabled = true`；暂停与关闭播放器时恢复为 `false`。
   - 关闭后音频会话处理：若无其他音频播放则 `setActive(false, options: .notifyOthersOnDeactivation)`，**不主动 resume WebView 内视频**。

### 9.5 HarmonyOS CcPlayer + Ijk 集成细节

1. **渲染承载**：使用 `XComponent`（`type: XComponentType.SURFACE`，controller 绑定 CcPlayer 的 surface 生命周期接口）作为画面输出层；Ijk 插件负责 demuxer/decoder 与音视频输出。自定义控制 UI 用 `Stack { XComponent(...) ; PlayerControlsOverlay(...) }` 叠放，**隐藏/不使用 CcPlayer 默认控制栏**，保证左上 ✕ 常驻、引擎标识胶囊与手动方向按钮位置完全符合 P-09 规范。
2. **无 Referer headers**：在 CcPlayer / Ijk 数据源配置接口中设置 HTTP headers 映射：`User-Agent` = 统一 UA，`Accept` = `*/*`，**不添加 `Referer` 键**（如底层 ijkplayer 默认参数 `headers` 支持字符串 `"User-Agent: ...\r\nAccept: */*\r\n"`，确保字符串内不含 `Referer:`）。S3 预研抓包验证 `video.twimg.com` 请求不携带 Referer 且首帧 <2s。
3. **尺寸与首帧回调**：监听播放器「视频尺寸变化回调 / 首帧渲染完成回调」（CcPlayer 状态回调或 Ijk `onVideoSizeChanged(width, height)`）→ 调 `session.onDecoderReportedSize(width, height)`（与 iOS 同一纯函数逻辑）。
4. **方向 API**：`window.getLastWindow(context).then(win => win.setPreferredOrientation(landscape ? window.Orientation.LANDSCAPE : window.Orientation.PORTRAIT))`；方向变化后 ArkUI 自动按新屏幕宽高重算 `Stack` 与 `Row/Column` 布局，控制栏自动使用 `padding` 避开挖孔与系统导航条（读取 `window` 的 `getWindowAvoidArea` 或 ArkUI `safeArea` 适配）。
5. **本地文件播放权限**：`Download/<包名>/X download` 下的文件带 picker 持久授权 URI，播放时用带持久权限 URI 构造播放源；若跨重启 URI 直接传给 Ijk fd 打不开，先用 `fileIo.openSync(uri, READ_ONLY)` 打开拿到 **文件描述符 fd**（`file:///proc/self/fd/<fd>` 或直接传 fd 路径给解码器，具体 Ijk 支持的 fd 播放接口在 S3 验证），播放完关闭 fd；或拷贝到播放临时缓存目录再播。沙箱 `.part` 未导出文件直接传沙箱绝对路径播放无障碍。
6. **返回与返回键**：播放器模态容器（全屏 `bindContentCover` 或独立路由页）覆写 `onBackPress(): boolean` → 调用 `session.closeOnce()` 并返回 `true`（消费掉返回事件，不让底层路由再退一层），保证「按一次返回只关播放器」。

### 9.6 一键关闭 7 步强约束序列（AC-10 / AC-37 验收核心）

无论当前 `landscapeMode` 是 true 还是 false，`phase` 是 loading/playing/paused/error，统一执行 `PlayerSession.closeOnce()`：

```mermaid
sequenceDiagram
    participant U as 用户（点✕ / 系统返回 / Esc / 下滑关闭）
    participant PS as PlayerSession (closeOnce)
    participant E as 第三方播放器引擎 (MobileVLCKit / CcPlayer+Ijk)
    participant OS as 系统窗口方向管理
    participant UI as 原生模态容器管理器
    participant W as 下方业务 WebView

    U->>PS: 关闭动作
    Note over PS: Step 0: guard !isClosing else return<br/>isClosing = true（幂等锁防二次触发）
    PS->>E: Step 1: pause() 停止播放、停止进度定时器
    PS->>E: Step 2: 释放解码器与第三方播放器实例（VLC: stop + media=nil + drawable=nil；<br/>CcPlayer: release() 解绑 XComponent surface，取消回调订阅）
    PS->>PS: Step 3: 保存本地进度（若 source==local 写 lastPlayPositionMs）<br/>关闭临时播放文件句柄；异步清理临时副本/LRU 登记
    PS->>OS: Step 4: 恢复窗口界面方向为竖屏（allowsLandscape=false；<br/>requestGeometryUpdate(.portrait) / setPreferredOrientation(PORTRAIT)）<br/>恢复 isIdleTimerDisabled=false、音频会话 deactivate；<br/>W.evaluateJavaScript 置 window.__xdlNativePlayerActive = false（不 resume 网页视频）
    PS->>UI: Step 5: 关闭播放器全屏模态（在竖屏恢复后 pop/dismiss 整个 P-09 容器，只关这一层）
    Note over PS: Step 6: 清理 session 对闭包/Delegate 强引用，避免循环引用内存泄漏<br/>通知 RouterCoordinator 弹出 fullscreenStack 栈顶
    Note over W: 全程零调用：不改 URL、不调 reload()/loadUrl()/goBack()、<br/>不向页面派发 click/refresh 事件、不触发 X 前端路由跳转。<br/>结果：DOM 实例不变，列表内容与 scrollTop 与打开前完全一致（误差 ≤2px）
```

**写进自动化测试的断言点**：
1. 打开前记录 WebView 对象指针/哈希、`URL`、`scrollY`、当前页面 `<html>` DOM 节点 identity 标记（在 JS 侧写 `window.__probeMarker = (window.__probeMarker || Math.random())`，关闭后读回值**完全相等**，证明页面根本没重新加载）。
2. 在网络层挂请求拦截计数：关闭播放器前后，业务首屏 GraphQL `HomeTimeline` / `ExplorePage` 请求增量为 **0**（没有触发重新拉取列表）。
3. `scrollY` 差值绝对值 **≤ 2px**（播放器开关不动 WebView 布局高度，理想情况下为 0；原生底栏高度与顶栏不变所以稳定为 0）。
4. 横屏态连续两次快速点返回（间隔 50ms）：第一次已关闭播放器，第二次只作用于下方页面的返回规则（若下方在根页则无副作用），**绝不出现播放器幽灵页复活或把详情多退一层**（第 2 次返回落在主界面根规则，属用户连按两下的合理语义；关键是单次动作只关播放器，不卡中间竖屏态）。

---

## 10. 原生图片查看器（P-10）与下载/设置页工程实现

### 10.1 原生图片查看器（P-10，AC-11 / AC-12 / AC-35）

#### 10.1.1 打开数据与图片序列范围

- 触发来源：
  - 推文内点图片（Bridge `media.imageTapped`）：传入 `tappedIndex` 与图片序列 `images`。
  - 「已下载」点图片：在当前已下载列表所有 `status == completed && kind == image` 且原文件存在的项之间滑动（按 `completedAt DESC` 与列表一致的顺序）。
- **图片集范围规则（PRD §8.4）**：
  - 只收集当前推文归属范围内的**静态图片**（O3 自身优先、自身无媒体才取第一层引用图片）；**混合媒体（图+视频）里只在图片之间左右滑动，绝不把视频页混进图片分页器**。
  - `images.count == 1`（单图）时不显示页码、小圆点与左右切换箭头（仅保留左上 ✕、右上「下载当前原图」按钮）。

#### 10.1.2 渐进加载与防 OOM 采样解码

- **三级图片来源无缝切换**：
  1. 第 0 帧先显示 JS 传入的网页已加载缩略图 `previewUrl`（或直接本地缓存/已下载的原图 URL），立即显示不黑屏；
  2. 后台并发加载当前页的高清预览图 `urlLarge`（`name=large`，必要时 `4096x4096`），下载完成后淡入替换当前页；预取相邻页（`index ± 1`）的 `urlLarge` 提升左右滑流畅度；
  3. 本地已下载原图直接走本地文件 URL 解码（可额外加载系统 PhotoKit 已生成的高质量缩略图作为瞬时占位）。
- **按屏幕分辨率采样解码（防 40MP 原图 OOM 崩溃）**：
  - 先只读图片 Header 元数据（`CGImageSourceCopyPropertiesAtIndex` / ArkTS `ImageSource.getImageInfo`）拿原始像素宽 `W`、高 `H`，不分配像素内存。
  - 目标解码长边上限 `targetLongSide = max(screenWidthPx, screenHeightPx) * 2`（例如 iPhone 3x 屏高约 2532px，目标约 2532–3000px；足够清晰支撑 5 倍内查看主体细节，同时一张解码后位图内存约 `3000×2200×4 ≈ 26MB` 而非 `8000×6000×4 ≈ 192MB`）。
  - `scaleFactor = min(1.0, targetLongSide / max(W, H))`，只按采样后尺寸解码（iOS 用 `ImageIO` `CGImageSourceCreateThumbnailAtIndex` 设置 `kCGImageSourceCreateThumbnailFromImageAlways = true`、`kCGImageSourceThumbnailMaxPixelSize = targetLongSide`、`kCGImageSourceShouldCacheImmediately = true`；鸿蒙用 `imageSource.createPixelMap(DecodingOptions(desiredSize: { width: Int(W*scaleFactor), height: Int(H*scaleFactor) }))`）。
  - **离屏页释放**：分页容器只保留当前页 ±1 页的高清 PixelMap 在内存，滑远页主动释放高清引用（仅留磁盘缓存小图），设置页与全局内存警告时清空非可视缓存。

#### 10.1.3 手势仲裁矩阵（解决缩放、平移、翻页、下滑关闭互相打架）

用一张明确的状态/手势优先级表约束（iOS 用 `UIScrollView` 嵌套缩放 scrollView + `UIPageViewController` 或自研水平 `UIPan` 手势；鸿蒙用 `Swiper` + `Gesture` 组合绑定，`priorityGesture`/`parallelGesture` 按状态启停）：

| 手势 | 生效前提条件 | 执行行为 | 与外层翻页（左右滑）仲裁 |
| --- | --- | --- | --- |
| 双指捏合缩放 | 任意时刻 | 缩放倍数限制在 **1.0×–5.0×**（松手小于 1.0 弹回 1.0，大于 5.0 弹回 5.0） | 双指触点 ≥2 时外层横向翻页 `Swiper` 禁用（`scrollEnabled = false` 或手势互斥），缩放结束后恢复 |
| 双击 | 任意时刻（排除双击右上按钮区） | `scale == 1.0` → 以点击点为焦点放大到 `2.5×`（或 3×）；`scale > 1.0` → 动画还原到 `1.0×` 并清零位移 | 双击不触发单击控制栏隐藏（延时 0.25s 等待双击判定失败再切控制栏） |
| 单指平移 | 仅当 `scale > 1.0` | 移动图片可视窗口，限制边界不拉出图片外过多（橡皮筋阻尼） | **横向边缘冲突判定**：仅当图片内容在当前方向**已经平移到边界**（左边缘已露底且继续向右拖、或右边缘已露底且继续向左拖，位移超出边界容差 >12pt）才把手势**让渡给横向翻页**切上一张/下一张；否则只平移当前图不翻页 |
| 横向翻页（左右滑） | `scale == 1.0`（未放大） | 切换 `index ± 1`，**非循环**：第 1 张再向右滑、最后 1 张再向左滑只做边界阻尼回弹不切页；切换后把新页 `scale` 重置为 1 | 底部更新页码 `当前 / 总数` 与小圆点指示器 |
| 下滑关闭（竖向跟手拖动） | **`scale == 1.0`** 且当前拖动为竖直主方向（`abs(dy) > abs(dx) * 1.5`）且位移 `dy > 0` | 整个查看器容器随手指下移并同步降低黑色背景透明度（跟手反馈）；松手时位移 >120pt 或向下速度 >800pt/s → 关闭查看器，否则弹回原位 | 一旦进入下滑关闭候选态，锁定横向翻页不触发 |

**左上 ✕ 与右上「下载当前原图」按钮**：
- 左上 `✕`：`zIndex` 高于所有图片层与手势层，热区 ≥44×44pt，**在缩放中、滑动中、加载失败态、加载中任何时刻都置顶可见可点**（点击事件不走外层手势识别器，直接消费关闭）。
- 右上「下载当前原图」按钮【P1 · O4 保留】：
  - 点击目标 = **当前页 `images[currentIndex]`**（滑到哪张下哪张），不是打开时的初始图！
  - 构造单个图片 `UnifiedMediaItem`（使用当前图片的 `urlOrig`、原 `imageMediaKey` 与图片序号，或按单媒体批次 `imageIndex = 1` 走单图命名 `twitter_<id>_orig_<time>.<ext>`？**注意核对 PRD §8.4 与 §6.6 一致性**：「作用于当前正在查看的这一张图片……点击后按 §7.4『是否立即下载』开关逻辑创建该单图任务」。它是独立一次下载动作 → **自成 1 个批次**（`batchId` 新生成，`batchItems` 仅含这 1 张图），按 O5 单图纯图批次命名 `twitter_<tweetId>_orig_<yyyyMMdd_HHmmss>.<ext>`（若同批次仅这 1 张图不带 img 序号，符合 §6.6 示例）。若用户连续点 4 次下载 4 张不同图，每次各自是独立单图批次 → 4 个文件名都是 `twitter_<id>_orig_<time>.<ext>` 但秒级时间不同或冲突加 `_1`，互不覆盖！跨批次同图去重靠 `dedupeKey`（含 `imageMediaKey` 与 `quality`），同一图片 1 秒内重复点会被在队去重拦下提示「该图片已在下载队列中」，与原型验证一致）。
  - 行为：`autoDownload` ON → 立即调度下载并 Toast「已开始下载当前图片」；OFF → `paused(autoStartOff)` 入队并 Toast「已加入下载队列（暂停中）」；已在队列 → Toast「该图片已在下载队列中」。
  - **硬约束**：操作过程**不关闭查看器、不改变当前页码、不刷新底层 WebView**（AC-35）。

**查看器关闭序列**：先释放解码后的高清 PixelMap 与大图内存 → 移除全屏模态（iOS dismiss / 鸿蒙关 cover）→ 更新 `fullscreenStack` → 恢复状态栏样式。同样**严禁触碰下方 WebView**（AC-12 断言 `window.__probeMarker` 不变、`scrollY` 不变、无新网络首屏请求）。

### 10.2 下载 Tab 工程实现（正在下载 / 已下载 / 批量）

#### 10.2.1 数据源与列表渲染（MVVM + 单向数据流）

- 列表数据直接由 `DownloadStore` 查询（iOS 用 GRDB `ValueObservation` 或 0.5s 增量 diff 订阅；鸿蒙用 RDB `dataChange` 订阅 + 定时器节流拉取更新到 `@State` ViewModel 数组），UI 只渲染状态，不在 View 内直接改数据库。
- **分段记忆**：
  - `downloadSeg: 'active' | 'completed'` 持久化到 Preferences/UserDefaults（首次默认 `'active'`）。
  - `N` = `status != 'completed'` 的任务总数（含 `queued/downloading/paused/waitingWifi/preparing/saving/pendingAuth/failed`）；`M` = `status == 'completed'` 总数。底部 Tab「下载」角标 = `N`（`N > 99` 显示 `"99+"`，`N == 0` 隐藏）。
  - 切换分段动作：`exitBatchMode()`（**清空 `selectedTaskIds` 并关闭批量栏**，防跨列表误删）→ 切换 `downloadSeg` → 恢复各自分段上次记忆的 `scrollOffset`（iOS 用两段各自 offset 记录，鸿蒙 `ListScroller` 分别 `scrollToIndex` / 位置记录）。
- **排序稳定性（PRD §7.4 / §9.2）**：
  - 「正在下载」固定按 `createdAt DESC`（加入队列时间倒序）排列；状态从 `downloading` 变 `paused` 或 `queued` 时**排序位置不动**，只原地更新该行的状态标签、进度条与按钮！
  - 「已下载」按 `completedAt DESC`（完成时间倒序）排列；完成迁移时插入到顶部。
- **进度节流**：只在每秒 tick 或 500ms 节流回调里更新正在 `downloading` 的行的进度字段，使用细粒度 row diff（按 `task.id` 匹配局部刷新该行），避免每秒整个 `List` 全量重建导致 60fps 掉帧。

#### 10.2.2 批量管理模式与二次确认（O2 / AC-23 / AC-24 / AC-27）

- 进入「管理」：
  - 顶栏左变「取消」（点击退出批量模式并清空勾选），右变「全选 / 取消全选」（作用于**当前分段**全部项，再次点击取消当前分段全选）。
  - 卡片左侧显示勾选圆圈，点击卡片任意非按钮区域切换勾选（卡片播放/查看点击在批量模式下被屏蔽，避免误触）。
  - 底部批量操作栏覆盖在原生底部 4 Tab 栏区域（高度与 Tab 栏一致或略高含安全区），显示「已选 X 项」与操作按钮；未勾选任何项时所有操作按钮 `disabled` 置灰。
- **「正在下载」底部三按钮**：`批量暂停`（次要色）、`批量下载`（主色蓝）、`批量删除`（警示红）。
- **「已下载」底部单按钮**：只有 `批量删除`（红）与全选/取消全选，不显示无意义的批量暂停/下载。
- **确认弹窗（M-03）文案模板**（动态数字全部来自同一个 `BatchSummary` 函数计算）：
  - 批量暂停：「确定暂停选中的任务吗？本次选中 N 项，其中 X 个正在下载或排队的任务将被暂停（已下载进度保留），其余 Y 个已是暂停/结束态将自动跳过。」按钮「取消」/「确认暂停」。点「确认暂停」→ 对所有选中且 `status in {downloading, queued, preparing}` 的任务执行暂停（`status=paused, pauseReason=user`，取消网络、落库字节）。
  - 批量下载：「确定开始/继续下载选中的任务吗？本次选中 N 项，可执行 X 项（已跳过正在下载/排队中的 Y 项）。任务将立即下载，不受“立即下载”开关关闭的影响。」（若当前 `wifiOnly` 开且当前非 Wi-Fi 且未单独确认蜂窝 → 追加「当前非 Wi-Fi，任务将进入等待 Wi-Fi」。）按钮「取消」/「确认下载」→ 调 `scheduler.resumeManual`（AC-24 验证 OFF 下也立即开始）。
  - 批量删除（正在下载）：「确定删除选中的 N 个下载任务吗？进行中的任务将停止并清除已下载的临时进度，此操作不可恢复。」按钮「取消」/「确认删除」（红）。确认后逐个取消传输、等 IO 句柄关闭后删 `.part` 与缩略图缓存、DELETE DB 行，完成后自动退出管理模式恢复普通 Tab 栏。
  - 删除（已下载，单删 M-02 与批删 M-03 共用文件处理组件）：弹窗显示「已选 N 个文件，共占用约 XX MB。」（单删显示文件名与大小），默认勾选 `☑ 同时删除已保存的原文件`：
    - 勾选 → iOS 走 PhotoKit 系统删除确认（系统取消则保留全部记录，AC-27）；鸿蒙从目录删除文件 → 成功后清 DB。
    - 取消勾选 → 只删 DB 记录与缩略图缓存，**相册/文件夹里的原文件原封不动保留**（SOP 提示文案写清平台差异）。
    - 未勾选「同时删除原文件」时后续若再次下载同名媒体不影响原文件（文件名时间不同，冲突加 `_1`）。

#### 10.2.3 完成迁移不打扰规则（AC-25）

- 单任务导出成功进入 `completed` 的事务提交后：
  - 从「正在下载」列表移除、插入「已下载」顶部，更新分段数字 `(N)`/`(M)` 与 Tab 角标；
  - 若 `selectedTaskIds` 包含该任务 ID，**自动从勾选集合剔除**（它已不在正在下载列表，不能留在批量操作目标里误删）；
  - **绝不自动切换当前分段**（用户正看「正在下载」批选其他文件时，只实时减少 N 并轻 Toast「有文件已下载完成」）；
  - 若当前不在下载 Tab：发送本地通知「下载完成 · 已保存」（已授权通知权限时，点通知拉起 App 并切到下载 Tab 的「已下载」分段）。

### 10.3 设置 Tab 工程实现（15 项功能映射）

设置页用原生分组列表（iOS SwiftUI `List` grouped / 鸿蒙 `List` 分组卡片）实现。每行开关即时写入 `SettingsStore` 持久化，无需「保存」按钮。

| 序号 | 设置项 | 存储键 / 默认值 | 原生调用接口与工程实现要点 |
| --- | --- | --- | --- |
| 1 | **X 通知**（第一项） | 不存开关；读 X 页面低成本未读角标（可选，拿不到就不显示红点，**严禁伪造红点**） | `sessionManager.isLoggedIn` ? push P-07（`https://x.com/notifications`） : 打开 P-05（`loginTarget = .notifications`），登录成功直达通知页（AC-28） |
| 2 | 当前账号 | 不单独存；读 `twid` Cookie 与本地账号缓存昵称 | 已登录显示头像（缓存自 Web 侧 `profileImage` 可选）/昵称/`@handle`（从 `twid` 解析数字 userId，昵称/handle 由 `SessionManager` 在登录成功或首页 DOM 扫到顶栏账号按钮 aria-label 时缓存到本地）；未登录显示「未登录」+「去登录」按钮 |
| 3 | 退出登录 / 切换账号 | 未登录显示「登录 X 账号」 | 已登录点击 → M-04 确认 → 执行 §4.4 原子清理序列（保留下载任务与文件） |
| 4 | **是否立即下载** | `autoDownload: Bool = false`（默认关！） | Switch 即时持久化；副标题固定写「关闭时新任务暂停入队，不影响浏览网速；开启后新任务自动开始。仅影响新加入的任务。」setter **不触碰存量任务**（§8.3.1） |
| 5 | 默认下载清晰度【P1】 | `defaultQuality = "best"`（选项：最高/1080p/720p/480p） | 存字符串 `"best"`/`"1080p"`/`"720p"`/`"480p"`；影响后续新解析构建的 `UnifiedMediaItem` 默认档位（映射算法见 §7.4.1），图片永远原图不受影响；已在队列任务不改 |
| 6 | 同时下载任务数【P1】 | `maxConcurrentDownloads: Int = 2`（1/2/3/4） | 调大后触发 `scheduler.kick()` 补满新槽；调小后正在下载的超出任务**不强行中断**，等自然完成后不再补新槽位直到低于新上限（与 `availableSlots()` 公式天然一致） |
| 7 | 仅 Wi-Fi 下载【P1】 | `wifiOnly: Bool = false`（默认关） | 开启后若当前蜂窝，把非手动暂停原因且未 `ignoreWifiOnce` 的活跃任务转 `waitingWifi`；Wi-Fi 恢复自动续；手动「继续」在蜂窝下弹「本次使用蜂窝」确认 |
| 8 | 保存位置（只读说明+按钮） | `iosAlbumLocalId`（UserDefaults/Keychain）/ `harmonyRootDirUri` + `harmonyEffectiveSubDir`（Preferences） | iOS 显示「照片 App → 相簿 → x download」+「检查相册权限」按钮（先查 `PHPhotoLibrary.authorizationStatus(for: .readWrite)` 弹权限状态，跳系统设置用 `UIApplication.openSettingsURLString` 官方常量，不用私有 scheme）。鸿蒙显示真实生效目录（`Download/<包名>/X download` 或降级目录）+「重新授权保存目录」按钮（**必须在前台点击回调栈里**调 DOWNLOAD 模式 Picker 拿新 URI 更新 Preferences；旧已下载记录的 `destRef` 不改，仍指向旧 URI 文件） |
| 9 | 存储占用明细 | 实时 stat 计算 | 显示「浏览快照缓存 XX MB」「下载临时文件 XX MB」（口径见 §8.7），进入页面与清理后刷新 |
| 10 | 清理浏览快照 | M-05 二次确认 | 文案：「清理后，冷启动将无法恢复旧时间线快照，下次打开会正常联网加载。不会影响当前页面、下载任务和已下载文件。」确认后删除快照文件目录与 `snapshot_index` 行，关闭当前会话回放标记（当前已打开 WebView 页面不动！），刷新占用数字 |
| 11 | 解析服务状态 | `parseBaseUrl`（默认正式 HTTPS 域名） | 显示当前域名（只显示 host，不带 path/key）+「检测」按钮 → 调 `GET /api/health`（1–5s 超时，如 5s）→ 显示「正常 · xx ms」或「连接失败：原因」。文案写「解析服务在线」（`health` 不访问上游，不能代表上游解析站一定可用，PRD §10.2 已明确！）。API Key 只显示掩码如 `tvd_****` 或不显示明文 |
| 12 | 开源许可证 | 内置静态清单 JSON | 列出 MobileVLCKit / libVLC（LGPL-2.1+）、CcPlayer、IjkPlayer/FFmpeg（LGPL-2.1+ 动态库），以及 KSPlayer（GPL-3.0 说明项：仅评估未采用）与所有第三方依赖名称、版本与 LICENSE 全文查看页（push 原生文本页） |
| 13 | 使用与版权说明 / 隐私说明 | 内置静态富文本页 | 写明个人备份用途、版权与 X 条款责任、Cookie 仅存本机、解析接口只接收推文链接不接收账号密码、公共目录文件位置说明 |
| 14 | 版本号与开发者设置 | `versionTapCount`（内存计数，2.4s 无连点清零）；`devBaseUrlOverride` / `apiKey` 存安全位置 | 连续点击版本号 **5 次**进入「开发者设置」页（个人侧载包默认可开启）。开发者设置可改解析服务 Base URL（允许局域网 `http://192.168.x.x:8000`）与 API Key（存 Keychain/Asset Store，界面默认密码掩码输入）。点「保存」前先调目标 Base URL 的 `GET /api/health` 校验连通性：成功提示并保存；失败弹「健康检查未通过」允许「仍要保存 / 放弃修改」（AC-34） |
| 15 | **侧载签名有效期**（O1） | `lastCertWarnShownDate`（UserDefaults） | iOS 解析 `embedded.mobileprovision` 的 `ExpirationDate`（解析算法见下方）；非 mobileprovision 签名或解析失败则不显示该行。鸿蒙调试包若能从包签名证书信息读取有效期则同样显示，读不到不显示。显示「签名有效期至 YYYY-MM-DD」；到期前 **3 天**首次冷启动在首页和设置页轻提示一次（按日期去重每天最多一次），黄色提醒「请用相同 Bundle ID 覆盖重签，切勿先卸载 App（卸载会清空下载记录与未导出任务）」，附「查看续签说明」弹层 |

**`mobileprovision` 到期日解析算法（iOS）**：
`embedded.mobileprovision` 是一个 **CMS（PKCS#7 SignedData）DER 编码文件**，其中内嵌了一段明文 XML Property List。简单可靠的解析无需引入 OpenSSL：
1. 从 `Bundle.main.path(forResource: "embedded", ofType: "mobileprovision")` 读取二进制 `Data`。
2. 在 `Data` 中查找 XML 起始标识字节序列 `"<?xml"` 与结束标识 `"</plist>"`（mobileprovision 内嵌 plist 必有 `<?xml version="1.0" encoding="UTF-8"?>` 与 `</plist>`）。
3. 截取 `[xmlStart, plistEnd + "</plist>".count)` 区间字节转 `String` → `PropertyListSerialization.propertyList(from:options:format:)` 解析成 `[String: Any]`。
4. 读取字典中的 `ExpirationDate`（`Date` 类型）与 `TeamIdentifier`/`Name`（可选展示）。若查找边界失败或解析异常 → 返回 `nil`，按规则不显示该卡片（绝不 crash）。
5. 也可校验 `CreationDate` 辅助提示；到期前 3 天本地通知（可选）：若用户已授予通知权限，调度一条 `UNCalendarNotificationTrigger`（到期日 −3 天的 10:00）提醒续签，覆盖重签或新启动后清理旧 pending 通知重算。

---

---

## 11. 本地数据层与数据库设计（SQLite / RDB DDL）

### 11.1 `download_tasks` 下载任务表（PRD §11.1 全字段落地）

**跨平台类型约定（双端共用同一份 `db-schema-v1.sql`）**：
- iOS 使用系统 SQLite（`libsqlite3.tbd`，自封装 `SQLiteDatabase` 串行 actor，或选 GRDB.swift）；HarmonyOS NEXT 使用 `@ohos.data.relationalStore`（底层同为 SQLite，支持标准 SQLite DDL 子集）。
- 为保证 `relationalStore.executeSql` 与 iOS `sqlite3_exec` 100% 兼容：**不使用 `STRICT` 表、不使用 SQL `JSON1` 函数、不使用平台特有存储类**。
- 类型映射：Bool → `INTEGER`（`0`/`1`）；`Date` → `INTEGER`（Unix 毫秒时间戳 `epochMs`，避免字符串时区与 REAL 精度误差；Swift/ArkTS 模型层做 `Date(timeIntervalSince1970: ms/1000)` 转换）；枚举 → `TEXT`（存 `rawValue`）；未知大小 `totalBytes` → `INTEGER DEFAULT -1`。
- **列名统一 snake_case**，Swift/ArkTS 模型属性用 camelCase，在 DAO 映射层一一对应（下表括号内给出模型字段名，便于与 PRD §11.1 核对）。

```sql
CREATE TABLE IF NOT EXISTS download_tasks (
    id                   TEXT PRIMARY KEY,                -- 模型 id：UUID 字符串（小写连字符标准格式）
    dedupe_key           TEXT NOT NULL,                    -- 模型 dedupeKey：tweetId|kind|v<videoIndex> 或 img_<imageMediaKey>|quality
    tweet_id             TEXT NOT NULL,                    -- 模型 tweetId：外层被下载推文的数字 ID（字符串防 64 位溢出比较问题）
    tweet_url            TEXT NOT NULL,                    -- 模型 tweetUrl：规范化 https://x.com/<user|i>/status/<id>（重解析 refresh=true 必用）
    kind                 TEXT NOT NULL,                    -- 模型 kind：video / gif / image（gif 落盘也是 .mp4）
    video_index          INTEGER,                         -- 模型 videoIndex：1..N，只数视频，对应后端 media_index；图片为 NULL
    image_media_key      TEXT,                            -- 模型 imageMediaKey：pbs.twimg.com/media/<id> 的 <id>；视频为 NULL
    media_order          INTEGER NOT NULL DEFAULT 1,      -- 模型 mediaOrder：批次内展示视觉序号 1..N
    file_name            TEXT NOT NULL,                   -- 模型 fileName：O5 含 yyyyMMdd_HHmmss 的完整文件名，重试/续传不改名
    quality              TEXT NOT NULL,                   -- 模型 quality：视频如 "1920x1080"，图片固定 "orig"（用于 dedupeKey 与兜底参数）
    quality_label        TEXT NOT NULL,                   -- 模型 qualityLabel：UI 展示标签，如 "1920×1080" / "1080P" / "原图"
    format               TEXT NOT NULL,                   -- 模型 format：mp4 / jpg / png / webp（实际文件扩展名，不带点）
    width                INTEGER,                         -- 模型 width：像素宽（O6 播放方向首选预估尺寸；图片解码后可回填）
    height               INTEGER,                         -- 模型 height：像素高（同上）
    remote_url           TEXT NOT NULL,                   -- 模型 remoteUrl：当前 CDN 直链（403 过期后经 refresh=true 更新此列）
    source_kind          TEXT NOT NULL DEFAULT 'self',    -- 模型 sourceKind：self（自身媒体）/ quoted（O3 引用兜底媒体）
    origin_tab           TEXT NOT NULL DEFAULT 'home',    -- 模型 originTab：home / explore / search / detail / notifications / viewer / downloaded
    thumb_local_path     TEXT,                            -- 模型 thumbLocalPath：本地缩略图相对缓存键/路径（相对路径，见下方路径规范）
    thumb_remote_url     TEXT,                            -- 模型 thumbRemoteUrl：远端封面图 URL（无本地缩略图时网络加载并落缓存）
    total_bytes          INTEGER NOT NULL DEFAULT -1,     -- 模型 totalBytes：文件总字节数，未知或尚未拿到响应头为 -1
    downloaded_bytes     INTEGER NOT NULL DEFAULT 0,      -- 模型 downloadedBytes：已完成字节数（以 .part 文件真实字节为准对账）
    status               TEXT NOT NULL,                   -- 模型 status：9 状态枚举（§8.2），不在 DB 写死 CHECK 以便后续平滑扩展
    pause_reason         TEXT,                            -- 模型 pauseReason：user / autoStartOff / wifi / network / system / systemRestart；运行中为 NULL
    pending_save         INTEGER NOT NULL DEFAULT 0,      -- 模型 pendingSave：Bool，1 表示字节已 100% 但未成功导出，继续时直接走导出（0 流量）
    error_code           TEXT,                            -- 模型 errorCode：如 no_video / upstream_error / http_403 / ENOSPC / album_denied
    error_message        TEXT,                            -- 模型 errorMessage：用户可读简述（不得写入 Cookie、API Key、完整带 token URL）
    created_at           INTEGER NOT NULL,                -- 模型 createdAt：入队时间 epochMs（「正在下载」展示与稳定排序）
    completed_at         INTEGER,                         -- 模型 completedAt：成功导出到目标位置的时间 epochMs（「已下载」展示与排序）
    dest_type            TEXT,                            -- 模型 destType：iosPhotos / harmonyFile；未完成导出为 NULL
    dest_ref             TEXT,                            -- 模型 destRef：iOS PHAsset.localIdentifier 或鸿蒙目标文件 URI；未完成导出为 NULL
    file_size_saved      INTEGER,                         -- 模型 fileSizeSaved：最终导出文件大小（字节），未完成导出为 NULL
    last_play_position_ms INTEGER NOT NULL DEFAULT 0,     -- 模型 lastPlayPositionMs：已下载视频上次播放进度（默认 0）
    batch_id             TEXT NOT NULL,                   -- 模型 batchId：一次点击/一次 M-01 确认产生同一批次 UUID（O5 编号与时间共享依据）
    origin_user_id       TEXT NOT NULL DEFAULT ''         -- 扩展实现字段：入队时本机 X accountUserId（仅诊断用，不参与去重；未登录为 ''）
);

-- 常用查询索引（均为普通索引，刻意不给 dedupe_key 加全局 UNIQUE，原因见下）
CREATE INDEX IF NOT EXISTS idx_dl_status_created ON download_tasks(status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_dl_completed      ON download_tasks(status, completed_at DESC);
CREATE INDEX IF NOT EXISTS idx_dl_dedupe         ON download_tasks(dedupe_key);
CREATE INDEX IF NOT EXISTS idx_dl_tweet          ON download_tasks(tweet_id);
CREATE INDEX IF NOT EXISTS idx_dl_batch          ON download_tasks(batch_id);
```

**为什么 `dedupe_key` 用普通索引而不是 `UNIQUE` 约束（关键防 Bug 设计）**：
1. PRD §6.5 / 队列去重规则是：**「正在队列中（非 `completed`、非 `failed`）的同 `dedupe_key` 任务不重复入队」**；而**已完成（`completed`）允许用户再次下载一份新副本**，**失败（`failed`）项允许删除后重新添加或另建任务**。
2. 若把 `dedupe_key` 设为全局 `UNIQUE`：用户下载完一个视频后过一天再点下载，INSERT 会直接报 `SQLITE_CONSTRAINT_UNIQUE`；若改用 `INSERT OR REPLACE` 覆盖旧行，则会**把旧「已下载」记录连同它的 `destRef`、完成时间一起顶掉**，导致「已下载」列表里旧资产「凭空消失」——严重违反 AC-25 / AC-26！
3. 正确做法是在**单个写事务内做「过滤状态查重 + 插入」**（见 §11.4 代码），依靠数据库单写者串行事务保证并发点击下也不会出现两个相同活跃任务。

**相对路径存储规范（防 iOS 容器路径漂移）**：
- iOS App 沙箱根目录（`/var/mobile/Containers/Data/Application/<UUID>/...`）在系统升级、备份恢复后 `<UUID>` 可能改变，**数据库中禁止持久化绝对路径字符串**！
- `thumb_local_path` 存相对标识（如 `thumbcache/<taskId>.jpg`），读取时运行时拼接 `FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]`；沙箱 `.part` 路径固定由 `task.id` 运行时推导（§8.1 `.../.partial/<taskId>.part`），根本不落库存路径，避免不一致。

### 11.2 `snapshot_index` 快照索引表（配合 §6.2–6.3）

索引表只存元数据，**接口 JSON 原文存独立文件** `Snapshots/<ownerUserId>/<keyHash>.json`，不把 300KB–1.5MB 的大文本塞进 SQLite 行里（避免数据库膨胀、WAL 暴涨与全表查询卡顿）。

```sql
CREATE TABLE IF NOT EXISTS snapshot_index (
    key_hash              TEXT PRIMARY KEY,               -- SnapshotKey = SHA256_HEX(schemaVersion|contextKey|operationName|bizParamsCanonical|cursor)
    owner_user_id         TEXT NOT NULL,                  -- 绑定的 X 账号 ID（twid 的 u= 值）；强制由原生写入，防跨账号串看时间线
    context_key           TEXT NOT NULL,                  -- home:foryou / home:following / explore:default / search:<type>:<query> / detail:<tweetId> 等
    operation_name        TEXT NOT NULL,                  -- HomeTimeline / HomeLatestTimeline / ExplorePage / SearchTimeline / TweetDetail / UserTweets
    biz_params_canonical  TEXT NOT NULL,                  -- 规范化紧凑 JSON（key 字典序，§6.2.2），如 {"product":"Top","rawQuery":"星空"}
    cursor                TEXT NOT NULL DEFAULT '',       -- 首屏固定 ''，翻页为该页请求的游标字符串
    next_cursor           TEXT,                           -- 从该页 JSON 用 BFS 提取的 bottom cursor（cursor-bottom-*），供游标链 manifest 使用
    file_name             TEXT NOT NULL,                  -- 快照文件相对文件名 <keyHash>.json（绝对目录由运行时按 owner_user_id 拼出）
    byte_size             INTEGER NOT NULL,               -- 文件字节数，用于 200MB 配额统计与 LRU
    fetched_at            INTEGER NOT NULL,               -- 真实网络捕获该响应的时间 epochMs（UI 提示「已恢复 HH:mm 的浏览内容」取链首屏的此值）
    last_accessed_at      INTEGER NOT NULL,               -- 最近一次录制或回放读取的时间 epochMs（LRU 淘汰排序键）
    schema_version        INTEGER NOT NULL DEFAULT 1,     -- 快照结构/序列化协议版本，升级不兼容结构时递增使旧快照自然失效
    protected_until       INTEGER NOT NULL DEFAULT 0      -- 保护截止时间 epochMs：当前正在回放链上的页设 now+30min，防回放中途被 LRU 删除
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_snapshot_lookup
    ON snapshot_index(owner_user_id, context_key, operation_name, biz_params_canonical, cursor);
CREATE INDEX IF NOT EXISTS idx_snapshot_lru
    ON snapshot_index(owner_user_id, last_accessed_at ASC);
CREATE INDEX IF NOT EXISTS idx_snapshot_cursor_chain
    ON snapshot_index(owner_user_id, context_key, next_cursor);
```

**`snapshot_index` 事务一致性规则**：
- 写文件与写库顺序：**先写临时文件 `<fileName>.tmp` → `fsync` → 原子 rename 为 `<fileName>.json` → 最后 UPSERT `snapshot_index` 行**。若中途崩溃，最多留下一个孤儿 `.json` 文件，启动清理任务扫描「磁盘有文件但 DB 无 `key_hash` 行」超过 24h 的文件删除即可；绝不出现「DB 有索引但文件为空/半截」导致回放给 X 喂坏 JSON 的情况。
- 首屏覆盖语义：同一 `(owner_user_id, context_key, operation_name, biz_params_canonical, cursor='')` 再次真实联网录制成功时，`INSERT ... ON CONFLICT(key_hash) DO UPDATE SET ...`（或 `INSERT OR REPLACE`）覆盖该 keyHash 对应文件与行；`key_hash` 由内容主键不含 `fetched_at`，所以新首屏天然复用同一 `key_hash` 覆盖，不会产生多条互相打架的首屏记录！
- 清理浏览快照（设置第 10 项 M-05）与退出登录（M-04）的区别：设置页「清理浏览快照」删除**当前账号全部快照文件与索引行**并保留登录 Cookie、下载任务、已下载文件；退出登录还要额外删除 Cookie、`web_session_state` 并销毁重建业务 WebView（见 §4.4）。

### 11.3 `web_session_state` 会话状态表与 `app_kv` 通用键值表

`web_session_state`（PRD §11.2 `WebSessionState` 逐字段对应）：

```sql
CREATE TABLE IF NOT EXISTS web_session_state (
    tab_id                TEXT PRIMARY KEY,               -- 'home'（推文）/ 'explore'（搜索）；P-07 通知/P-08 外链为非保活临时页不入此表
    last_url              TEXT NOT NULL,                  -- 模型 lastUrl：退出或隐藏前最后停留 URL（如 https://x.com/status/xxx 详情或 /home）
    last_non_root_back_url TEXT,                          -- 模型 lastNonRootBackUrl：返回目标 URL（用于原生顶栏返回提示与恢复兜底）
    anchor_tweet_id       TEXT,                           -- 模型 anchorTweetId：离开/隐藏时视口顶部第一条稳定推文 ID（§6.6）
    anchor_offset_y       REAL,                           -- 模型 anchorOffsetY：该元素相对视口顶部的 CSS px 偏移
    scroll_top            REAL NOT NULL DEFAULT 0,        -- 模型 scrollTop：兜底 window.scrollY
    snapshot_context_key  TEXT,                           -- 模型 snapshotContextKey：如 home:foryou、search:Top:xxx
    context_chain_json    TEXT,                           -- 活跃游标链 manifest 备份 JSON（数组存连续 key_hash），供手动刷新失败回滚（§6.7）
    owner_user_id         TEXT NOT NULL DEFAULT '',       -- 该会话归属的账号 userId（切号时直接清空全表）
    updated_at            INTEGER NOT NULL                -- 最后写入时间 epochMs
);
```

`app_kv`（持久存储绑定与基础设施状态；**用户开关偏好仍按 §8.3.1 / §10.3 存 `UserDefaults` / `Preferences`**，两套分工明确）：

```sql
CREATE TABLE IF NOT EXISTS app_kv (
    k          TEXT PRIMARY KEY,
    v          TEXT NOT NULL,
    updated_at INTEGER NOT NULL
);
```

`app_kv` 约定键名与默认值：

| 键 `k` | `v` 内容格式 | 默认值 / 用途 |
| --- | --- | --- |
| `ios_album_local_id` | 字符串（`PHAssetCollection.localIdentifier`） | 空；缓存已创建的 `x download` 相簿标识，查找失败再按精确标题 `x download` 查找，找不到才新建（保证 AC-06「同名相簿不重复乱建」） |
| `harmony_root_dir_uri` | 字符串（DOWNLOAD Picker 返回的持久目录 URI） | 空；空表示尚未完成首次 DOWNLOAD 授权 |
| `harmony_effective_subdir` | `'1'` 或 `'0'` | `'1'`；记录 `X download` 子目录 mkdir 是否可用（D1 降级标志，设置第 8 项据此显示真实路径） |
| `ios_effective_album_ready` | `'1'` 或 `'0'` | `'0'`；相册权限与相簿初始化状态缓存 |
| `signing_expire_ms` | epoch 毫秒字符串 | 空；启动时从 `mobileprovision` 解析缓存，用于本地提醒调度校验 |

### 11.4 DAO / Repository 事务接口与关键实现

#### 11.4.1 `DownloadStore` 接口契约（双端统一）

| 方法 | 事务 / 原子性要求 | 说明 |
| --- | --- | --- |
| `enqueueBatch(newItems: [DownloadTaskRecord]) throws -> EnqueueSummary` | **`BEGIN IMMEDIATE` 单事务** | 同一批次共享 `batchId` 与 `batchTimestamp`（O5）；`DownloadScheduler` 在调用前按**当时读取一次的 `autoDownload`** 把 `initialStatus`（`"queued"`/`"paused"`）与 `initialPauseReason`（`nil`/`"autoStartOff"`）写进各 `DownloadTaskRecord`（纯持久层不反向依赖 `SettingsStore`）；事务内对 `dedupeKey` 查「非 `completed`、非 `failed`」存量 → 拆分为 `inserted` 与 `skipped` 两组。返回 `{ insertedIds, skippedCount, batchId }`（UI Toast 用「已添加 X 项到队列（跳过 Y 项已在队列）」精确文案） |
| `updateProgressThrottled(id, bytes, total)` | 单条 UPDATE，节流 1s | 只更新 `downloaded_bytes`、`total_bytes`（不写 `status`）；UI 由内存 StateFlow/@Published 以 500ms 刷新（§8.4.1） |
| `updateStatus(id, status, pauseReason, errorCode?, errorMessage?, clearError)` | 条件 UPDATE | 支持乐观并发保护：`WHERE id = ? AND status NOT IN ('completed')`（防止迟到的下载回调把已删除/已完成任务「复活」）；状态变更同时广播变更事件给下载页 ViewModel |
| `completeExportTransaction(id, destType, destRef, fileSizeSaved, fileName, nowMs)` | **单事务提交后才删 `.part`** | 原子写入 `status='completed'`、`completed_at`、`dest_type`、`dest_ref`、`file_size_saved`、`file_name`（若导出加 `_1` 则同步新名）、`pending_save=0`、`error_code=NULL`、`error_message=NULL`、`pause_reason=NULL`。事务提交成功回调里再执行文件删除与内存 `activeStatuses` 移除 |
| `pauseBatch(ids, reason)` | 单事务 | 仅把 `status IN ('queued','downloading','preparing')` 的行改为目标状态；返回实际变更行数供批量结果提示（与 §8.2 `BatchSummary` 规则一致） |
| `deleteTasks(ids)` | 单事务先删行（或先标记删除） | 见下方「删除顺序铁律」 |
| `reconcileOnLaunch(diskPartSizes: [String: Int64], autoDownload: Bool)` | 单事务批量修正 | 按 §8.6 对账算法执行（磁盘字节覆盖 DB 滞后字节、崩溃孤儿 `.part` 清理、`systemRestart` 语义） |
| `fetchPage(filter, offset, limit)` / `observeChanges` | 只读查询 | 「正在下载」`status != 'completed'` 按 `created_at DESC, id ASC`（加 `id` 次排序键保证同毫秒入队的批次内顺序绝对稳定！）；「已下载」`status = 'completed'` 按 `completed_at DESC, id ASC` |

> **排序稳定性细节**：PRD §10.2 / AC-20–AC-21 列表滚动时若两条任务 `created_at` 同毫秒，仅按时间排序在 SQLite 分页时可能出现顺序抖动。所有列表查询 `ORDER BY` 末尾统一加 `, id ASC` 作为 tie-breaker，保证 60fps 滚动列表不跳项。

#### 11.4.2 `enqueueBatch` 单事务查重 Swift 参考实现（SQLite3）

```swift
import Foundation
import SQLite3

actor DownloadStore {
    static let shared = DownloadStore()
    private var db: OpaquePointer?

    // activeStatuses：除 completed、failed 外的全部状态（含 pendingAuth / saving，防止「待保存」任务被重复加入重下）
    static let activeStatusSQL = "('queued','downloading','paused','waitingWifi','preparing','saving','pendingAuth')"

    struct EnqueueSummary { let insertedIds: [String]; let skippedCount: Int; let batchId: String }

    /// 新任务入队唯一入口。调用方传进来的 items 必须在同一 batchId 下已完成 FileNamer 命名（含批次时间）。
    func enqueueBatch(_ newItems: [DownloadTaskRecord]) throws -> EnqueueSummary {
        guard !newItems.isEmpty else { return EnqueueSummary(insertedIds: [], skippedCount: 0, batchId: "") }
        try exec("BEGIN IMMEDIATE")   // 立即拿写锁，串行化并发点击，避免「两个请求都查到无活跃记录后双双插入」
        do {
            var insertedIds: [String] = []
            var skipped = 0
            // 同批次内也要按 dedupeKey 去重（极端情况：选择列表里同名媒体重复点两次）
            var seenInBatch = Set<String>()
            for t in newItems {
                if !seenInBatch.insert(t.dedupeKey).inserted { skipped += 1; continue }

                // 1) 事务内查是否已有非完成/非失败记录
                let checkSQL = "SELECT 1 FROM download_tasks WHERE dedupe_key = ? AND status IN \(Self.activeStatusSQL) LIMIT 1"
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, checkSQL, -1, &stmt, nil) == SQLITE_OK else { throw DBError.sql }
                sqlite3_bind_text(stmt, 1, t.dedupeKey, -1, SQLITE_TRANSIENT)
                let exists = (sqlite3_step(stmt) == SQLITE_ROW)
                sqlite3_finalize(stmt)

                if exists { skipped += 1; continue }

                // 2) 插入新行（列名与值成对构造，从结构上保证数量与顺序 100% 对应）
                let initialStatus = t.initialStatus // autoDownload ? "queued" : "paused"
                let initialPauseReason = t.initialPauseReason // autoDownload ? nil : "autoStartOff"
                try insertRow(t, status: initialStatus, pauseReason: initialPauseReason)
                insertedIds.append(t.id)
            }
            try exec("COMMIT")
            return EnqueueSummary(insertedIds: insertedIds, skippedCount: skipped, batchId: newItems[0].batchId)
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    // 列名与绑定值成对声明，由代码自动拼 SQL 与 placeholders，杜绝手写 `?` 个数错位
    private func insertRow(_ t: DownloadTaskRecord, status: String, pauseReason: String?) throws {
        let pairs: [(String, DBValue)] = [
            ("id", .text(t.id)), ("dedupe_key", .text(t.dedupeKey)),
            ("tweet_id", .text(t.tweetId)), ("tweet_url", .text(t.tweetUrl)),
            ("kind", .text(t.kind.rawValue)), ("video_index", .optInt(t.videoIndex)),
            ("image_media_key", .optText(t.imageMediaKey)), ("media_order", .int(Int64(t.mediaOrder))),
            ("file_name", .text(t.fileName)), ("quality", .text(t.quality)),
            ("quality_label", .text(t.qualityLabel)), ("format", .text(t.format)),
            ("width", .optInt(t.width)), ("height", .optInt(t.height)),
            ("remote_url", .text(t.remoteUrl)), ("source_kind", .text(t.sourceKind.rawValue)),
            ("origin_tab", .text(t.originTab)), ("thumb_local_path", .optText(t.thumbLocalPath)),
            ("thumb_remote_url", .optText(t.thumbRemoteUrl)), ("total_bytes", .int(t.totalBytes)),
            ("downloaded_bytes", .int(t.downloadedBytes)), ("status", .text(status)),
            ("pause_reason", .optText(pauseReason)), ("pending_save", .int(0)),
            ("error_code", .null), ("error_message", .null),
            ("created_at", .int(t.createdAtMs)), ("completed_at", .null),
            ("dest_type", .null), ("dest_ref", .null),
            ("file_size_saved", .null), ("last_play_position_ms", .int(0)),
            ("batch_id", .text(t.batchId)), ("origin_user_id", .text(t.originUserId))
        ]
        let cols = pairs.map { $0.0 }.joined(separator: ", ")
        let marks = pairs.map { _ in "?" }.joined(separator: ", ")
        try executePrepared("INSERT INTO download_tasks (\(cols)) VALUES (\(marks))", bindings: pairs.map { $0.1 })
    }

    func executePrepared(_ sql: String, bindings: [DBValue]) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw DBError.sql }
        defer { sqlite3_finalize(stmt) }
        precondition(sqlite3_bind_parameter_count(stmt) == Int32(bindings.count), "bindings count mismatch")
        for (i, v) in bindings.enumerated() {
            let idx = Int32(i + 1)
            switch v {
            case .text(let s): sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT)
            case .optText(let s): if let s { sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT) } else { sqlite3_bind_null(stmt, idx) }
            case .int(let n): sqlite3_bind_int64(stmt, idx, n)
            case .optInt(let n): if let n { sqlite3_bind_int64(stmt, idx, Int64(n)) } else { sqlite3_bind_null(stmt, idx) }
            case .null: sqlite3_bind_null(stmt, idx)
            }
        }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw DBError.sql }
    }

    private func exec(_ sql: String) throws {
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
            throw NSError(domain: "SQLite", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }
}
enum DBValue { case text(String), optText(String?), int(Int64), optInt(Int?), null }
enum DBError: Error { case sql }
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
```

> **代码落地提示**：上面 `INSERT` 语句仅作字段清单示意，工程 DAO 统一封装 `execute(sql: String, bindings: [DBValue])`（按 Swift 数组 `count` 循环 `bind` 并断言 `bindings.count == sqlite3_bind_parameter_count(stmt)`），**严禁手写 `?` 位置逐个 `sqlite3_bind`**——手写 30 个占位符极易因增字段产生绑定错位。推荐直接引入轻量 `GRDB.swift`（MIT 许可证，兼容闭源个人侧载）或自封装一个带 `bindings` 数组断言的 `SQLiteDatabase`（约 150 行代码，零第三方依赖）。

#### 11.4.3 文件系统与数据库跨资源一致性顺序铁律

文件系统不支持数据库回滚，因此所有跨「沙箱文件 + 外部目标 + DB」操作严格遵循以下固定顺序，靠**幂等可恢复**而非幻想全局回滚：

1. **入队**：仅写 DB 行（此时沙箱还没有 `.part` 或为空文件，启动对账能自动对齐磁盘大小，安全）。
2. **导出完成迁移（AC-25）**：
   - 第一步：外部目标文件写入完成并校验字节数一致（iOS 已拿到 `PHAsset.localIdentifier`；鸿蒙已 `close` 文件且 `writtenBytes == 源字节数`）。
   - 第二步：执行 `completeExportTransaction` 提交 DB 事务。
   - 第三步：**事务提交成功后**删除沙箱 `.part`。
   - *为什么这个顺序安全*：若第一步后、第二步前 App 被杀 → DB 仍是 `saving` 且 `pending_save=1`，下次启动对账发现 `.part` 还在、磁盘字节已满，重新导出一次（鸿蒙遇同名生成 `_1` 或先按 `taskId` 查重避免重复副本——**鸿蒙防重复导出改进**：重启对账发现「沙箱 `.part` 完整但目标目录已存在同名同字节文件且修改时间在崩溃窗口内」时，直接复用该目标文件 URI 补写 DB `completed`，不再重复生成 `_1` 副本！）；若第三步前被杀 → DB 已是 `completed`，残留 `.part` 会被下次启动「清理孤儿 `.part`」自动删除（§8.6 规则 3），零副作用。
3. **删除任务（含二次确认）**：
   - 正在下载任务：先取消 worker 并等待文件句柄 `close`（避免已 unlink 文件句柄仍在写入或写入失败回调覆盖状态）→ 删沙箱 `.part` 与本地缩略图 → 删 DB 行（若删 `.part` 失败，仍删 DB 行，残留文件由孤儿扫描兜底）。
   - 已下载任务：
     - 用户**不勾选**「同时删除原文件」→ 仅删 DB 行，相册/公共目录原文件保留。
     - 用户**勾选**「同时删除原文件」→ **先调系统删除接口**（iOS `PHAssetChangeRequest.deleteAssets` 弹系统确认框 / 鸿蒙 `fileIo.unlink` 或 Picker 删除授权）→ **确认外部原文件已删除成功（iOS completion `success == true`，鸿蒙无异常且文件不存在）后，才在事务里删除 DB 行** → 若用户取消系统弹窗或系统返回失败，**保留 DB 行不动**，Toast 提示「已取消删除原文件，下载记录已保留」（AC-27 核心验收点！）。
   - 清理顺序反过来（先删 DB 再弹系统确认）会导致用户取消后记录丢了但原文件还在相册里成「孤儿」——严禁颠倒！

### 11.5 数据库加密、文件保护与备份排除

| 平台 | 数据库与快照加密方案 | 凭据存储 | 云备份 / 迁移策略 |
| --- | --- | --- | --- |
| iOS 16+ | 采用 **iOS 文件保护类 `NSFileProtectionCompleteUntilFirstUserAuthentication`**（满足 PRD §11.2「文件保护或数据库加密」二选一要求，零第三方加密库体积）：启动时递归对 `Application Support/` 数据库文件（含 `-wal`、`-shm`）、`Snapshots/` 目录、`Library/Caches/.partial`（或 `Application Support/Downloads/.partial`）设置 `NSFileProtectionKey = .completeUntilFirstUserAuthentication`。首次解锁后即可读，支持退后台短暂完成导出任务。可选增强（P2）：SQLCipher 4（`PRAGMA key` 从 Keychain 取 32 字节随机口令），**若用 SQLCipher 必须从 v1.0 首版建库即启用，不可后期明文转加密丢数据** | Keychain（`kSecClassGenericPassword`，`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`）存 Cookie 快照（只存 `auth_token`/`ct0`/`twid` 核心键 + Domain/Path/SameSite）与可选 `apiKey` | `.partial` 目录与 `Snapshots/` 目录、`Library/Caches/` 全部设置 `isExcludedFromBackup = true`（`URLResourceValues`），防未导出大视频与浏览缓存被上传 iCloud 占用用户云空间；**已导出到系统相册 `x download` 的文件由 iOS 系统相册自身 iCloud 照片图库策略管理**（与 App 无关） |
| HarmonyOS NEXT | `relationalStore.getRdbStore(context, StoreConfig(name: "xmedia.db", securityLevel: relationalStore.SecurityLevel.S1, encrypt: true))` 直接以 **RDB 透明加密（`encrypt: true`）** 建库（API 12 支持）；快照文件存应用私有沙箱 `context.filesDir/Snapshots/<ownerUserId>/`（应用沙箱系统级加密隔离），高敏场景可用 HUKS AES-GCM 密钥对快照文件二次加密（P2 可选，默认沙箱加密已满足个人侧载） | Asset Store（`@ohos.security.asset`，`IS_PERSISTENT: true`、不同步）存核心 Cookie JSON；API Key 同样存 Asset Store | 快照目录、`.partial` 临时目录与缩略图缓存在备份恢复配置中**排除**（不随 `hdc backup` / 云空间备份迁移）；已下载到公共 `Download/` 目录的文件由系统文件管理，不随 App 卸载删除 |

> **鸿蒙 `encrypt: true` 注意**：启用 RDB 加密后生成的 `.db` 是加密格式，不能在不传密钥的原生 `sqlite3` CLI 里直接打开（排查问题时用 App 内导出的脱敏诊断摘要，不要把加密库拷出来明文转换）；同一数据库生命周期内**严禁来回切换** `encrypt` 配置。

---

## 12. 后端接口对接规格与最小改造实施方案

> 本章全部结论基于本机参考后端源码逐行核实（路径：`/Users/quhao/WorkBuddy AI/2026-12-25-16-49-57/twitter-video-api/`），非凭空推测。改造原则：**最小改动、向后兼容、不改上游解析算法主体、不把改造做成重写**。

### 12.1 现有后端源码核实结论与接口契约

#### 12.1.1 源码事实速查表

| 模块 / 位置 | 已核实的源码事实 | 对客户端 / 改造的影响 |
| --- | --- | --- |
| 上游站点与三步流程（`client.py:28–30`、`client.py` 文件头注释 1–10 行） | 上游固定为 `https://twittervideodownloader.com`：① `GET /en/` 拿 `csrftoken` Cookie 与页面隐藏 `csrfmiddlewaretoken`、`gql`；② `POST /download` 带 `cloudflares=<时间戳>` Cookie 与表单 `csrfmiddlewaretoken/tweet/gql`；③ 从结果页 HTML 提取 `<a href="https://video.twimg.com..." data-filename=...>` 与缩略图 `<img src="https://pbs.twimg.com/...">` | 上游是第三方 HTML 抓取而非官方 X API，天然存在改版与 Cloudflare 风控风险；App 必须做好失败降级与图片不依赖上游的架构隔离 |
| 常量（`client.py:38–44`、`main.py:38`） | `SESSION_TTL = 1200`（20 分钟）、`CACHE_TTL = 300`（5 分钟）、`PARSE_TIMEOUT = (10, 30)`（连接 10s / 读 30s）、`STREAM_TIMEOUT = (10, 60)`、服务端流式转发 `CHUNK_SIZE = 256 * 1024`（256KB） | App 解析缓存 TTL 定 **240s（4 分钟）**，严格小于服务端 300s，避免 App 缓存里还存着已被服务端淘汰或直链更老的结果 |
| URL 规范化（`client.py:137–175`） | `_ALLOWED_HOSTS` 限定 x.com / twitter.com 等域名；`_STATUS_PATH_RE` 支持 `/i/status/<id>`、`/status/<id>`、`/<user>/status/<id>`、`statuses`；`_resolve_short_link` 处理 `t.co`；归一输出 `https://x.com/<user或i>/status/<id>` | App 端先规范化（§5.4 `extractOwnStatusUrl`）再传，规范化后 URL 不带 `?s=20&t=...` 追踪参数 |
| 清晰度模型（`client.py:89–130`） | `VideoVariant.score = ((width or 0)*(height or 0), height or 0, width or 0)`；`MediaItem.best = max(variants, key=score)`；**顶层 `ParseResult.best` 恒为 `medias[0].best`（第 1 个视频）**；`ParseResult.thumbnail` 恒为第 1 个视频的 `thumbnail` | **第 2 个视频绝不能取顶层 `best`**！必须按 `videos[].media_index` 分组取各组 `is_best=true`（新增 `media_items` 后也可直接用 `media_items[i].best`，二者等价） |
| `pick_variant`（`client.py:274` 起） | `quality` 支持 `best` / `worst` / 纯数字高度（如 `"1080"`、`"720"`）/ `1080p` / 精确 `1920x1080` 等；精确匹配优先；指定数字高度时取**不超过目标高度的最高清**，没有更低时才报错或兜底；找不到抛 `QualityNotFoundError`（`code = "quality_not_found"`） | App 调 `/api/download` 兜底时，多视频场景 `quality` 传**已选定档位的精确字符串**（如 `"1920x1080"`），不要传模糊的 `"best"`（对第 2 个视频 `"best"` 是安全的——注意 `pick_variant` 的 `best` 是在 `item = result.medias[media - 1]` **该 `media` 组内**取 `max`，见 `main.py:182–183`！**服务端 `/api/download` 的 `best` 是按 `media` 参数指定的组内取 best 的，这一点源码是安全的**，但 `main.py:478` 的 JSON 顶层 `"best"` 字段才是第 1 个视频的 best——两者务必区分清楚！） |
| `TVDClient.parse` 缓存与并发（`client.py:405–426`） | 按 `tweet_id` 做内存字典缓存（过期时间 `now + cache_ttl`），`refresh=True` 跳过缓存读但会写回缓存；缓存条数 >500 时清理过期项；**`_cache_lock` 只保护字典读写，不保护 `_post_download` 上游请求本身——同一 URL 并发 miss 会并发打上游！** | 端内已有 ≥1s 限流 + 在途合并；服务端建议再补一层「同 URL single-flight + 全局上游串行闸」（见 §12.6.3） |
| `open_video` 拉流（`client.py:428–444`） | Header 只发 `User-Agent`（固定桌面 Chrome UA）和 `Accept: */*`，带 Range 时透传 `Range`；`status_code not in (200, 206)`（**含 403**）直接 `raise UpstreamError("视频 CDN 返回 HTTP <code>...")` | **重要排障事实**：经 `/api/download?mode=proxy` 访问时，若上游 CDN 直链过期（原生 403），后端会把它包装成 **HTTP 502 `upstream_error`** 返回给 App！App 在 proxy 模式收到 502 时要意识到可能是 CDN 403 过期，应触发一次 `refresh=true` 重解析（见 §12.4） |
| `main.py` 错误映射（`main.py:62–77`） | `_ERROR_STATUS` 用 **`_ERROR_STATUS.get(type(exc), 500)` 精确按异常具体类型查表**；`InvalidTweetURLError`→400 `invalid_url`、`QualityNotFoundError`→400 `quality_not_found`、`MediaIndexError`→400 **`media_not_found`**（注意不是 `media_index_error`！）、`NoVideoError`→422 `no_video`、`UpstreamError`→502 `upstream_error`、未注册子类默认 500 `tvd_error`；错误体统一 `{"ok": false, "error": {"code", "message"}}` | ① 新增 `UnauthorizedError` 子类**必须显式加进 `_ERROR_STATUS` 映射 401**，否则会被默认成 500！② 客户端解析错误必须优先读 `error.code`（`media_not_found` 字符串别写错），并兼容 FastAPI 422 `{"detail": [...]}`（§7.3 / §7.7） |
| FastAPI 参数校验（`main.py:122–125, 172–174`） | `/api/parse` GET 缺 `url`、`/api/download` `media < 1` 或 `mode` 不匹配正则 `^(proxy\|redirect)$` 时，由 FastAPI/Pydantic 抛出 HTTP **422**，响应体 `{"detail": [{"loc": [...], "msg": "...", "type": "..."}]}`（FastAPI 默认非 `{ok:false}` 包装） | 这就是 AC-30 要求兼容两种 422 格式的源码根因。客户端手写解码器双格式兼容（不依赖 `openapi.json` codegen） |
| `ParseBody` 与 `POST /api/parse`（`main.py:83–90, 129–135`） | 请求 JSON：`{"url": string, "refresh": bool = false}`；`extra` 字段 Pydantic 默认忽略；返回 `_do_parse` 字典 | App 首选 `POST /api/parse` JSON，避免长 query 编码问题 |
| `/api/health`（`main.py:100–102`） | 只返回 `{"ok": true, "service": "twitter-video-api"}`，**不发起任何上游请求、不校验上游 token 是否有效** | 设置页检测结果文案必须写「解析服务在线 · xx ms」，**不能**写「上游解析正常」（PRD §10.2 明确要求） |
| `/api/download`（`main.py:141–210`） | 参数：`url`、`quality="best"`、`media=1 (ge=1)`、`mode` 取 `"proxy"` 或 `"redirect"`、`refresh=False`；`mode=redirect` 直接 302 到 `variant.url`；`mode=proxy` 返回 `StreamingResponse` 透传 `Content-Length`/`Content-Range`/`Accept-Ranges`，带 `Content-Disposition: attachment; filename="..."`；`_build_filename` 格式为 `twitter_<id>[_v<n>]_<quality>.mp4`（**不含 O5 时间**） | App 导出文件名**绝不用** `Content-Disposition` 的值，始终用本地 `DownloadTask.fileName`（O5 含 `yyyyMMdd_HHmmss`） |
| 部署文件现状（`Dockerfile`、`run.sh`、`deploy/nginx-twitter-video-api.conf`） | `Dockerfile` 基于 `python:3.12-slim` 单进程 `uvicorn main:app --host 0.0.0.0 --port 8000`（带 `/api/health` HEALTHCHECK）；`run.sh` 默认绑 `127.0.0.1:8000` 自动建 `.venv`；Nginx 模板只有 `listen 80`（**无 HTTPS**）、限流 `limit_req_zone` 为注释状态、`proxy_buffering off`、`proxy_read_timeout 300s`；`main.py` 内置 CORS `allow_origins=["*"]`、挂载 `/` 返回 `static/index.html` 网页下载页、默认开放 `/docs` 和 `/openapi.json` | 公网部署必须补齐：HTTPS 证书、开启限流与连接数限制、公网隐藏 `/`、`/docs`、`/openapi.json`、`/redoc`、环境变量 `TVD_API_KEY` 鉴权（否则公网任何人扫到域名就能免费刷你的服务器和上游额度） |

> **修正一个易混淆点的精确说明**（已在上方表格括号内点明，这里单列强调供所有开发者背诵）：
> - `GET /api/parse` 返回 JSON 里的**顶层 `"best"`** = 第 1 个视频（`media_index = 1`）的最高清变体（`client.py:472–478`）。
> - `GET /api/download?quality=best&media=2` 中的 **`quality=best` 参数**：服务端在 `main.py:182–183` 先取 `item = result.medias[media - 1]`（即第 2 个视频），再调 `pick_variant(item.variants, "best")`，因此这里拿到的是**第 2 个视频组内**的最高清，**不会串到第 1 个视频**！
> - 但 App 默认下载链路（D5 直连 CDN）不经过 `/api/download`，而是走 `/api/parse` 的 `videos[]` 按 `media_index` 分组选 `is_best=true` 再直连 `variant.url`；走 `/api/parse` 时**最容易犯的错就是把响应 JSON 顶层的 `"best"` 字段塞给所有视频**——这是 AC-02 重点验收的反例！

#### 12.1.2 `/api/parse` 200 响应完整契约（含改造后的 `media_items`）

改造后响应示例（一条含 **2 个视频**的推文：第 1 个横版 `1920x1080`，第 2 个竖版 `1080x1920`）：

```json
{
  "ok": true,
  "tweet": { "id": "2079276059250270555", "url": "https://x.com/i/status/2079276059250270555" },
  "thumbnail": "https://pbs.twimg.com/media/Gxxx1.jpg",
  "media_count": 2,
  "best": {
    "media_index": 1, "label": "1920x1080: mp4", "quality": "1920x1080",
    "width": 1920, "height": 1080, "format": "mp4",
    "url": "https://video.twimg.com/.../vid1_1920x1080.mp4", "is_best": true
  },
  "videos": [
    { "media_index": 1, "label": "1920x1080: mp4", "quality": "1920x1080", "width": 1920, "height": 1080, "format": "mp4", "url": "https://video.twimg.com/.../vid1_1920x1080.mp4", "is_best": true },
    { "media_index": 1, "label": "1280x720: mp4", "quality": "1280x720", "width": 1280, "height": 720, "format": "mp4", "url": "https://video.twimg.com/.../vid1_1280x720.mp4", "is_best": false },
    { "media_index": 2, "label": "1080x1920: mp4", "quality": "1080x1920", "width": 1080, "height": 1920, "format": "mp4", "url": "https://video.twimg.com/.../vid2_1080x1920.mp4", "is_best": true },
    { "media_index": 2, "label": "720x1280: mp4", "quality": "720x1280", "width": 720, "height": 1280, "format": "mp4", "url": "https://video.twimg.com/.../vid2_720x1280.mp4", "is_best": false }
  ],
  "media_items": [
    {
      "media_index": 1,
      "thumbnail": "https://pbs.twimg.com/media/Gxxx1.jpg",
      "best": { "media_index": 1, "label": "1920x1080: mp4", "quality": "1920x1080", "width": 1920, "height": 1080, "format": "mp4", "url": "https://video.twimg.com/.../vid1_1920x1080.mp4", "is_best": true },
      "variants": [
        { "media_index": 1, "label": "1920x1080: mp4", "quality": "1920x1080", "width": 1920, "height": 1080, "format": "mp4", "url": "https://video.twimg.com/.../vid1_1920x1080.mp4", "is_best": true },
        { "media_index": 1, "label": "1280x720: mp4", "quality": "1280x720", "width": 1280, "height": 720, "format": "mp4", "url": "https://video.twimg.com/.../vid1_1280x720.mp4", "is_best": false }
      ]
    },
    {
      "media_index": 2,
      "thumbnail": "https://pbs.twimg.com/media/Gxxx2.jpg",
      "best": { "media_index": 2, "label": "1080x1920: mp4", "quality": "1080x1920", "width": 1080, "height": 1920, "format": "mp4", "url": "https://video.twimg.com/.../vid2_1080x1920.mp4", "is_best": true },
      "variants": [
        { "media_index": 2, "label": "1080x1920: mp4", "quality": "1080x1920", "width": 1080, "height": 1920, "format": "mp4", "url": "https://video.twimg.com/.../vid2_1080x1920.mp4", "is_best": true },
        { "media_index": 2, "label": "720x1280: mp4", "quality": "720x1280", "width": 720, "height": 1280, "format": "mp4", "url": "https://video.twimg.com/.../vid2_720x1280.mp4", "is_best": false }
      ]
    }
  ],
  "cached": false,
  "elapsed_ms": 1840
}
```

字段约束：
- `videos[]`、`best`、`thumbnail`、`media_count`、`tweet`、`cached`、`elapsed_ms` 全部保留原语义、原类型、原字段名（**零 Breaking Change**）。
- `media_items` 长度 == `media_count` == `len(result.medias)`，按 `media_index` 升序排列。
- 每个 `variant` 的 `width` / `height` 在绝大多数情况下是非空整数（`_LABEL_RE` 匹配 `<w>x<h>: <fmt>` 成功时填入），但**类型允许 `null`**（标签不匹配正则的极端变体），客户端 `width`/`height` 必须按可选 `Int?` 解码（§7.1、§9.3 未知尺寸默认竖屏）。

### 12.2 `/api/parse` 增补 `media_items` 补丁（P0，向后兼容）

只需替换 `client.py` 末尾的 `result_to_dict` 函数（第 463–484 行），`main.py` 的 `/api/parse` **一行都不用改**（因为 `_do_parse` 已经调 `result_to_dict(result, elapsed_ms=elapsed_ms)` 返回整个 dict）：

```python
# client.py 第 463 行起整体替换
def result_to_dict(result: ParseResult, elapsed_ms: int | None = None) -> dict[str, Any]:
    videos: list[dict[str, Any]] = []
    media_items: list[dict[str, Any]] = []

    for media in result.medias:
        best = media.best
        variants_payload = [
            variant_to_dict(v, media_index=media.index, is_best=(v.url == best.url))
            for v in media.variants
        ]
        # 组内清晰度从高到低排序（纯展示排序，best 仍按 score 精确取，不依赖排序下标）
        variants_payload.sort(
            key=lambda item: (
                -(item["width"] or 0) * (item["height"] or 0),
                -(item["height"] or 0),
                -(item["width"] or 0),
            )
        )
        videos.extend(variants_payload)

        best_dict = variant_to_dict(best, media_index=media.index, is_best=True)
        media_items.append(
            {
                "media_index": media.index,
                "thumbnail": media.thumbnail,          # 每个视频各自的封面图（源码已有，原函数漏返回）
                "best": best_dict,                     # 该视频自己的最高清变体（完整 variant 字段）
                "variants": variants_payload,          # 该视频自己的全部清晰度档位
            }
        )

    # 保持原有外层 videos 排序规则完全不变：先按 media_index，再按面积降序
    videos.sort(key=lambda item: (item["media_index"], -(item["width"] or 0) * (item["height"] or 0)))

    best = result.best  # 保持原有语义：顶层 best 恒为第 1 个视频的最高清
    payload: dict[str, Any] = {
        "ok": True,
        "tweet": {"id": result.tweet_id, "url": result.tweet_url},
        "thumbnail": result.thumbnail,                 # 保持原有语义：第 1 个视频的缩略图
        "media_count": len(result.medias),
        "best": variant_to_dict(best, media_index=1, is_best=True),
        "videos": videos,
        "media_items": media_items,                    # 【新增字段】向后兼容，旧客户端忽略该字段即可
        "cached": result.cached,
    }
    if elapsed_ms is not None:
        payload["elapsed_ms"] = elapsed_ms
    return payload
```

上线顺序：**先部署这步后端补丁 → 旧版 App 完全不受影响；新版 App 直接消费 `media_items`，同时保留「若 `media_items` 不存在则用 `videos` 分组 + DOM 封面兜底」逻辑（§6.2 PRD 要求）**，因此后端升级无需与 App 发版严格卡点。

### 12.3 公网鉴权补丁（`TVD_API_KEY` 与 401 `unauthorized` 统一错误体）

> 本节对应 §7.7 错误矩阵引用的「`401` / `code: "unauthorized"`，见 §12.3」契约。核心目标：
> 1. 未开启环境变量时行为与现状 100% 一致（本地电脑联调零摩擦）；
> 2. 设置 `TVD_API_KEY` 后，`/api/parse`（GET/POST）与 `/api/download` 强制校验 `X-API-Key`；
> 3. 鉴权失败返回 **HTTP 401 + `{"ok": false, "error": {"code": "unauthorized", "message": "..."}}`**（而不是 FastAPI 默认的 `{"detail": ...}`）；
> 4. `/api/health` **免鉴权**（供设置页检测服务在线与运维探活）。

只需修改 `main.py`（改动约 25 行）：

```python
# ---------- main.py 顶部 import 区新增 ----------
import hmac
import os
from typing import Annotated
from fastapi import Depends, Header

# ---------- 异常类新增（放在 _ERROR_STATUS 定义之前）----------
class UnauthorizedError(TVDError):
    """X-API-Key 缺失或错误（走统一 TVDError 处理器，输出 {ok:false,error:{...}}）。"""
    code = "unauthorized"

# ---------- _ERROR_STATUS 字典中显式增加一行（关键！源码按 type(exc) 精确查表）----------
_ERROR_STATUS: dict[type[TVDError], int] = {
    InvalidTweetURLError: 400,
    QualityNotFoundError: 400,
    MediaIndexError: 400,
    NoVideoError: 422,
    UpstreamError: 502,
    UnauthorizedError: 401,          # ← 新增！漏加这行会被 .get(type(exc), 500) 映射成 HTTP 500
}

# ---------- 鉴权依赖函数 ----------
_CONFIGURED_API_KEY = os.environ.get("TVD_API_KEY", "").strip()

async def verify_api_key(
    x_api_key: Annotated[str | None, Header(alias="X-API-Key")] = None,
) -> None:
    # 未配置 TVD_API_KEY 时不启用鉴权（向后兼容本机/局域网开发）
    if not _CONFIGURED_API_KEY:
        return
    if not x_api_key:
        raise UnauthorizedError("缺少请求头 X-API-Key")
    # 使用恒定时间比较防止时序侧信道猜测；encode 成 bytes 避免非 ASCII 字符导致 compare_digest 抛 TypeError
    if not hmac.compare_digest(x_api_key.encode("utf-8"), _CONFIGURED_API_KEY.encode("utf-8")):
        raise UnauthorizedError("无效的 X-API-Key")

# ---------- 三个受保护端点函数签名各加一个参数（装饰器与函数体均不变）----------
# def parse_get(
#     url: str = Query(..., ...),
#     refresh: bool = Query(False, ...),
#     _auth: None = Depends(verify_api_key),     # ← 新增这一行
# ) -> dict:

# def parse_post(
#     body: ParseBody,
#     _auth: None = Depends(verify_api_key),     # ← 新增这一行
# ) -> dict:

# def download(
#     request: Request,
#     url: str = Query(..., ...),
#     quality: str = Query("best", ...),
#     media: int = Query(1, ge=1, ...),
#     mode: str = Query("proxy", pattern="^(proxy|redirect)$", ...),
#     refresh: bool = Query(False, ...),
#     _auth: None = Depends(verify_api_key),     # ← 新增这一行
# ):
```

为什么用 `Depends(verify_api_key)` 而不是抛 `HTTPException(status_code=401)`？
- `HTTPException` 在 FastAPI 中走默认 `http_exception_handler`，响应体是 `{"detail": "..."}`；而自定义 `UnauthorizedError(TVDError)` 会被项目已有的 `@app.exception_handler(TVDError)` 捕获，经 `_ERROR_STATUS[UnauthorizedError] == 401` 输出标准 `{ok:false,error:{code:"unauthorized",...}}`，与业务错误完全同构，客户端一套解码器通吃。
- FastAPI 在处理请求时先解析 `Depends` 依赖再执行视图函数；未授权请求在进入 `client.parse()` 之前就会被拦截，**绝不会消耗上游解析配额**。

补充工程细节：
- 环境变量在进程启动时读一次缓存到 `_CONFIGURED_API_KEY`（简单高效）；运维轮换 Key 时需重启服务进程（Docker 改 `env_file` 重启容器 / systemd 改 EnvironmentFile 后 `systemctl restart`）。
- App 端 `X-API-Key` 存放位置：设置页「开发者设置」输入后写入 **Keychain（iOS）/ Asset Store（鸿蒙）**，不放明文 `UserDefaults` / 普通 `Preferences`（PRD §11.2 凭据存储规范）；`ParseClient` 与兜底 `/api/download` 请求统一从 Keychain/Asset Store 读取附加到 Header，**绝不拼到 URL query**（`?api_key=` 会被 Nginx access log 明文记录）。
- 公网访问日志脱敏：即便把 Key 放在 Header，也要确认 Nginx 默认日志格式 `$request` 只记录请求行不含 Header（默认 Nginx `combined` 格式确实不记录 `X-API-Key` Header，安全），不要在 Nginx 自定义 log_format 里加 `$http_x_api_key`。

OpenAPI 声明同步（最小改动 P1）：在 `app = FastAPI(...)` 后通过自定义 `openapi()` 或在 `docs/openapi.json` 中补全 `/api/parse` 的 200/400/401/422/502 响应 Schema 与 `components.securitySchemes.ApiKeyAuth = {"type": "apiKey", "in": "header", "name": "X-API-Key"}`，方便后续维护与契约测试比对；客户端仍保持手写 DTO 解析器（兼容服务端缓存字段 `null` 与两种错误体）。

### 12.4 `/api/download` 兜底链路参数与 `mode=proxy` 注意事项

| 场景 | 推荐请求参数 | 工程注意事项 |
| --- | --- | --- |
| 直连 CDN 连续失败后的可选兜底（D5，默认关闭） | `GET /api/download?url=<encodeURIComponent(tweetUrl)>&quality=<quality>&media=<videoIndex>&mode=proxy&refresh=false` | ① Header 带 `X-API-Key`（若开启）；② `quality` 传任务 `quality` 精确字符串（如 `"1920x1080"`，避免档位挑选歧义；`videoIndex` 对应 `media` 从 1 开始）；③ 支持 Range：续传请求必须带 `Range: bytes=<localBytes>-`，服务端原样透传给 `client.open_video` 并把上游 `Content-Range` / `Content-Length` 原样写回响应（`main.py:198–201`）；④ 忽略本地文件名中的 `Content-Disposition`，目标文件名用 `task.fileName` |
| `mode=proxy` 收到 **502 `upstream_error`** | **先重解析刷新直链，而非立刻重试同一个 proxy 请求** | 源码 `client.py:440–443`：`open_video` 遇到 CDN 403/过期会抛 `UpstreamError`，被 `main.py` 映射为 **502 `upstream_error`**。因此 proxy 模式下收到 502，应当先调一次 `POST /api/parse {"url":..., "refresh":true}` 更新本地任务 `remoteUrl`；若重解析返回的新直链直连 CDN 依然失败且 proxy 也返回 502，再按网络/上游故障退避提示用户（不要陷入「proxy 502 → 原参数重试 proxy → 再 502」死循环） |
| `mode=redirect`（302 跳 CDN） | 仅在无跨域限制的纯原生 GET 中测试使用 | 302 跳到 `video.twimg.com` 后，HTTP 客户端**自动跟随重定向时可能继承原请求 Headers**（包括 `X-API-Key`！把自家后端 API Key 泄露给 CDN 域名是不必要的，尽管 `video.twimg.com` 是可信 CDN 也不该外发无关凭证）。因此 App 若用 `redirect` 模式，必须配置**重定向拦截回调**：iOS `URLSessionTaskDelegate` 的 `willPerformHTTPRedirection` 中基于 `request` 新建一个**只保留 `User-Agent` / `Accept` / `Range`、剔除 `X-API-Key` 且不带 Referer** 的新请求；或直接优先用 `mode=proxy`。默认 `proxy` 模式无 302 跳转，无此泄露面 |
| `mode=proxy` 超时与 Nginx 限制 | 连接超时 10s，读取空闲超时 60s（服务端 `STREAM_TIMEOUT=(10,60)`，Nginx `proxy_read_timeout 300s` 已足够宽） | `StreamingResponse` 是流式输出，下载大文件总时长可以很长（只要持续有数据流动就不会触发读超时）；客户端进度按收到字节实时推进。服务端 Nginx 必须 `proxy_buffering off`（模板已配置），否则 Nginx 会把整个 500MB 视频缓冲到磁盘或内存后再发给手机，导致进度条前几分钟一直是 0% 然后瞬间 100% |

### 12.5 Nginx HTTPS、限流、文档隐藏与反代配置（公网生产模板）

#### 12.5.1 `http {}` 层全局配置（`/etc/nginx/nginx.conf` 或 `/etc/nginx/conf.d/00-tvd-limits.conf`）

```nginx
# 放在 http {} 上下文（不能放在 server {} 内）
limit_req_zone  $binary_remote_addr zone=tvd_api:10m  rate=5r/s;
limit_req_zone  $binary_remote_addr zone=tvd_dl:10m   rate=1r/s;   # proxy 下载耗带宽，单独限启动频率
limit_conn_zone $binary_remote_addr zone=tvd_conn:10m;
```

#### 12.5.2 `server` 层完整 HTTPS 配置（替换 `deploy/nginx-twitter-video-api.conf`）

```nginx
# HTTP 80 全部跳转 HTTPS 443（局域网联调不走 Nginx，直连电脑 192.168.x.x:8000）
server {
    listen 80;
    listen [::]:80;
    server_name video-api.example.com;          # 改成你的真实域名
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name video-api.example.com;

    ssl_certificate     /etc/letsencrypt/live/video-api.example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/video-api.example.com/privkey.pem;
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_session_cache   shared:SSL:10m;

    client_max_body_size 64k;                    # /api/parse JSON body 只有 url 和 refresh，64KB 绰绰有余，防大包攻击
    server_tokens off;

    # ① 公网物理屏蔽网页调试页与 API 文档/Schema（个人自用只给原生 App 调接口）
    location = /            { return 404; }
    location = /docs        { return 404; }
    location = /redoc       { return 404; }
    location = /openapi.json { return 404; }

    # ② 健康检查：免鉴权、宽松放行但同样限制突发频率
    location = /api/health {
        limit_req zone=tvd_api burst=20 nodelay;
        proxy_pass http://127.0.0.1:8000;
        proxy_set_header Host $host;
    }

    # ③ 下载兜底代理：耗服务器带宽，限制并发连接与启动频率
    location = /api/download {
        limit_req zone=tvd_dl burst=4 nodelay;
        limit_req_status 429;
        limit_conn tvd_conn 3;                   # 单 IP 同时最多 3 路代理下载
        limit_conn_status 429;

        proxy_pass http://127.0.0.1:8000;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header Range $http_range;      # 显式透传 Range（默认也会透传，显式声明更保险）

        proxy_buffering off;
        proxy_request_buffering off;
        proxy_read_timeout 300s;
        proxy_send_timeout 300s;
        proxy_connect_timeout 10s;
    }

    # ④ 解析接口：单 IP ≤ 5 req/s + burst 10 排队平滑（与客户端 ≥1s 节流配合）
    location /api/ {
        limit_req zone=tvd_api burst=10 nodelay;
        limit_req_status 429;                    # 触发限流返回 HTTP 429（非 JSON 体时客户端按 HTTP 状态码识别 429 并退避 8s）

        proxy_pass http://127.0.0.1:8000;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_read_timeout 90s;                  # 后端 PARSE_TIMEOUT 连接 10s + 读 30s + 一次重试，最坏约 80s，留 90s 余量
        proxy_connect_timeout 10s;
    }
}
```

**两个与 PRD/客户端矩阵对齐的细节**：
1. Nginx `limit_req` 拒绝时返回的是 HTTP 429 空文本/HTML 页（非 `{ok:false}` JSON），客户端解析器对非 JSON body 的 HTTP 429 直接按 HTTP 状态码归类为「限流（HTTP 429）」，走 8s 退避（§7.7），不会 JSON 解析崩溃（AC-30）。
2. `proxy_read_timeout` 从模板 300s 调整为解析路径 90s 的依据：`client.py` `PARSE_TIMEOUT=(10,30)` 单次最坏 40s，`_post_download` 遇到特定状态码只重试 1 次（最坏约 80s）+ HTML 解析开销，给 90s 足够；同时 App 端整体解析超时设为 **60s**（连接 10s）会先超时并允许用户取消，不会干等 90s。若用户点击「取消」，App 取消 `URLSessionTask` 会断开与 Nginx 的连接，Nginx `proxy_ignore_client_abort` 默认 `off` 会随之断开上游请求，避免后台继续空跑。

证书自动签发（首次配置一次）：
```bash
sudo apt install -y certbot python3-certbot-nginx   # Debian/Ubuntu；CentOS 用 dnf 或 snap
sudo certbot --nginx -d video-api.example.com       # 自动改好 SSL 证书路径并配置定时续期
sudo certbot renew --dry-run                        # 验证自动续期
```

### 12.6 部署（Docker / systemd）、服务端并发收敛与 10 分钟拨测

#### 12.6.1 Docker 部署（推荐，环境干净易回滚）

**安全关键点**：`uvicorn` 在容器内监听 `0.0.0.0:8000` 是必要的（Docker bridge 网络要求），但 `docker run` 的端口映射**必须写 `127.0.0.1:8000:8000`（只绑定宿主机回环地址）**，不能只写 `-p 8000:8000`（默认绑 `0.0.0.0` 会把 8000 端口直接暴露公网，任何人绕过 Nginx 的 HTTPS/限流直连裸 HTTP 8000，甚至绕过部分网络层防火墙规则）！

`docker-compose.yml` 参考（新增在部署目录，不侵入原仓库结构）：

```yaml
services:
  twitter-video-api:
    build: .
    image: twitter-video-api:1.0.1-patched   # 每次改动打具体版本 tag，不要只覆盖 latest 以便秒级回滚
    container_name: twitter-video-api
    restart: unless-stopped
    env_file:
      - ./deploy/tvd.env                     # 存放 TVD_API_KEY=一串足够长的随机字符串（chmod 600，绝不提交 git）
    ports:
      - "127.0.0.1:8000:8000"                # 只暴露给本机 Nginx！
    # 仅单进程 uvicorn：client.py 的缓存和 _cache_lock 都是进程内存态，开多 worker 缓存不共享且单账号自用 1 个 worker 足够
    command: ["python", "-m", "uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1"]
```

生成随机 `TVD_API_KEY` 命令：`python3 -c "import secrets; print(secrets.token_urlsafe(32))"`（生成 43 位 URL 安全随机串，写入 `deploy/tvd.env` 的 `TVD_API_KEY=<值>`）。

部署与验证：
```bash
docker compose up -d --build
curl -fsS http://127.0.0.1:8000/api/health
# 期望：{"ok":true,"service":"twitter-video-api"}

# 未带 Key 应返回 401 unauthorized：
curl -s -o - -w "\nHTTP %{http_code}\n" -X POST http://127.0.0.1:8000/api/parse \
  -H "Content-Type: application/json" -d '{"url":"https://x.com/i/status/2079276059250270240"}'

# 经 Nginx 公网域名带 Key 验证：
curl -fsS https://video-api.example.com/api/parse \
  -H "Content-Type: application/json" \
  -H "X-API-Key: <你的Key>" \
  -d '{"url":"https://x.com/i/status/2079276059250270240","refresh":false}'
```

#### 12.6.2 systemd 部署备选（不用 Docker 时，贴合原仓库 `run.sh`）

`/etc/systemd/system/twitter-video-api.service`：
```ini
[Unit]
Description=Twitter Video Parse API
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=tvdapi
WorkingDirectory=/opt/twitter-video-api
EnvironmentFile=/etc/twitter-video-api/tvd.env
ExecStart=/opt/twitter-video-api/.venv/bin/python -m uvicorn main:app --host 127.0.0.1 --port 8000 --workers 1
Restart=on-failure
RestartSec=3
# 基础沙箱加固
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true

[Install]
WantedBy=multi-user.target
```
其中 `/etc/twitter-video-api/tvd.env` 权限 `chown root:tvdapi ... && chmod 640`（内含 `TVD_API_KEY=...`）；`tvdapi` 用户对 `/opt/twitter-video-api` 代码目录只读即可（缓存全在内存，无需写代码目录）。启用：`sudo systemctl daemon-reload && sudo systemctl enable --now twitter-video-api`。

#### 12.6.3 服务端上游回源并发收敛补丁（防止并发 miss 打爆上游）

**源码风险**：`client.py:405–426` 的 `parse()` 里 `_cache_lock` 只包住 `self._cache.get()` 和写回字典，耗时的 `self._post_download(tweet_url)` 在锁外执行。如果客户端重试、设置页多个请求或脚本报错重试同时打到同一个未缓存 URL（或不同 URL 同时回源），会并发请求上游 `twittervideodownloader.com` 触发 Cloudflare 429/403。虽然 App 端已有全局 ≥1s 限流（§7.3），服务端再加一道**服务端自我保护闸**更稳妥（防止局域网调试多端同时点或外部异常调用）：

在 `client.py` 的 `TVDClient.__init__` 中新增三个属性，并把 `parse()` 核心回源段包一层（`refresh=True` 也走同一闸）：

```python
# client.py 顶部常量区新增
MIN_UPSTREAM_INTERVAL = 1.1   # 服务端回源上游站的最小间隔（秒），略大于 1s 防抖

# TVDClient.__init__ 末尾新增（保持原有 self._cache_lock 等初始化不动）：
self._upstream_gate_lock = threading.Lock()   # 保护回源节流时间戳与 single-flight 字典
self._last_upstream_at = 0.0
self._inflight_parses: dict[str, threading.Event] = {}
self._inflight_results: dict[str, ParseResult | Exception] = {}
```

将 `parse()` 拆成「外层去重闸 + 原 `_parse_uncached` 私有方法」：
1. 先查缓存（命中且非 `refresh` 直接 `replace(hit[1], cached=True)` 返回，**不排队**，保证缓存命中秒回）。
2. 未命中：以 `tweet_id` 为键登记 `Event` 成为「领头请求」；若发现已有同 `tweet_id` 在途事件，则当前线程 `event.wait(timeout=45)` 等待领头者完成后直接读结果（single-flight 合并），避免并发重复回源。
3. 领头者回源前在 `_upstream_gate_lock` 内计算 `sleep_s = max(0.0, MIN_UPSTREAM_INTERVAL - (now - self._last_upstream_at))` 并立即把 `_last_upstream_at` 更新为 `now + sleep_s`（预约时间槽模式），释放锁后 `time.sleep(sleep_s)` 再执行 `_post_download`——**所有回源请求严格错开 ≥1.1s**，且不长时间持有互斥锁阻塞其他缓存命中查询。
4. 完成后在 `finally` 中把结果或异常放入 `_inflight_results[tweet_id]` 并 `event.set()`、清理 `_inflight_parses`；等待方读取后立即从 `_inflight_results` 删除自己的引用防内存泄漏（或用短 TTL 字典 + `threading.Condition` 更简洁，单账号自用量级下前者即可）。

> 该补丁只调整回源并发调度，不改 `_post_download` 与 `_parse_download_page` 任何解析逻辑，回归风险极低；可用 `pytest` 开 5 个线程并发 `parse()` 同一 URL 断言 mock 的 `_post_download` **只被调用 1 次**来验收。

#### 12.6.4 每 10 分钟上游真实解析拨测（监控上游改版）

`/api/health` 只证明进程活着，**上游改 HTML 结构或封 Cloudflare 时 `/api/health` 依然是 200**！必须按 `development.md` §6.5 与 PRD §10.2 部署「每 10 分钟真实解析一次公开视频推文」的拨测：

`/opt/twitter-video-api/monitor/probe.py`（标准库 + `requests`）：
```python
#!/usr/bin/env python3
"""每 10 分钟由 cron / systemd timer 调用一次：探测上游解析链路是否可用。"""
import json
import os
import sys
import time
import requests

# 选一条长期公开、含高清视频的固定推文作为拨测样本（建议换成你自己测试过稳定存在的一条公开推文 ID）
PROBE_TWEET_URL = os.environ.get("PROBE_TWEET_URL", "https://x.com/i/status/2079276059250270240")
API_BASE = os.environ.get("PROBE_API_BASE", "http://127.0.0.1:8000")  # 本机回环直连或走 https://域名 二选一
API_KEY = os.environ.get("TVD_API_KEY", "")
# 可选：失败告警 Webhook（Server酱 / 飞书 / Telegram Bot 自定义格式，空则只写日志和退出码）
ALERT_WEBHOOK = os.environ.get("PROBE_ALERT_WEBHOOK", "")
STATE_FILE = "/tmp/tvd_probe_state.json"

def notify(text: str) -> None:
    if ALERT_WEBHOOK:
        try:
            requests.post(ALERT_WEBHOOK, json={"text": text, "msg_type": "text",
                          "content": {"text": text}}, timeout=8)
        except Exception:
            pass

def main() -> int:
    started = time.perf_counter()
    headers = {"X-API-Key": API_KEY} if API_KEY else {}
    ok, detail = False, ""
    try:
        r = requests.post(API_BASE + "/api/parse",
                          json={"url": PROBE_TWEET_URL, "refresh": False},
                          headers=headers, timeout=(5, 45))
        ms = int((time.perf_counter() - started) * 1000)
        data = r.json() if r.headers.get("content-type", "").startswith("application/json") else {}
        if r.status_code == 200 and data.get("ok") and data.get("videos"):
            ok = True
            detail = f"ok {ms}ms videos={data.get('media_count')} cached={data.get('cached')}"
        else:
            code = (data.get("error") or {}).get("code", f"http_{r.status_code}")
            detail = f"FAIL {ms}ms code={code}"
    except Exception as exc:
        detail = f"EXCEPTION {type(exc).__name__}: {str(exc)[:120]}"

    # 只在「由正常变为失败」或「连续失败第 3 次」时发告警，避免拨测脚本故障刷屏
    prev_fail = 0
    if os.path.exists(STATE_FILE):
        try:
            prev_fail = json.load(open(STATE_FILE)).get("fail_count", 0)
        except Exception:
            pass
    fail_count = 0 if ok else prev_fail + 1
    with open(STATE_FILE, "w") as f:
        json.dump({"fail_count": fail_count, "last_ok": ok, "detail": detail, "ts": int(time.time())}, f)

    print(time.strftime("%Y-%m-%d %H:%M:%S"), detail, flush=True)
    if (fail_count == 1 or fail_count == 3 or (fail_count > 3 and fail_count % 6 == 0)):
        notify(f"[X媒体解析服务] 上游拨测异常（连续 {fail_count} 次）：{detail}，请检查 twittervideodownloader.com 是否改版或触发风控。")
    return 0 if ok else 1

if __name__ == "__main__":
    sys.exit(main())
```

crontab（`sudo crontab -e`，每 10 分钟一次，凭据从受限文件读取）：
```cron
*/10 * * * * set -a; . /etc/twitter-video-api/tvd.env; set +a; /opt/twitter-video-api/.venv/bin/python /opt/twitter-video-api/monitor/probe.py >> /var/log/tvd-probe.log 2>&1
```
（或用 systemd timer `OnCalendar=*:0/10` 替代 cron，`EnvironmentFile` 直接复用，更干净。）

#### 12.6.5 后端改动验收与发布清单

- `tests/test_api_contract.py` 全绿（§15.3.3 给出完整 pytest 代码）。
- 手工 `curl` 验证 `401 unauthorized`、`422 no_video`、`422 detail`（传空 `url` 或非字符串类型，如 `{"url": 123}` 触发 Pydantic 422 `detail`）、`400 invalid_url`（传 `https://example.com/a`）四种错误体均符合 §7.7 矩阵预期。
- 确认公网 `https://video-api.example.com/docs` 与 `/` 返回 404，`http://<服务器公网IP>:8000/api/health` 在公网不可达（连接超时或被拒绝，证明 8000 端口没有暴露公网）。

---

## 13. 安全、隐私与许可证合规设计

### 13.1 凭证与敏感数据流向矩阵

| 数据类别 | 产生位置 | 允许存放位置 | 允许发送给谁 | **绝对禁止** |
| --- | --- | --- | --- | --- |
| X 登录密码、邮箱验证码、2FA 验证码 | X 登录页（P-05）用户输入 | **仅网页输入框与 X 官方服务器**，App 原生层不读取、不备份、不记录 | 仅 X 登录域名（`x.com` / `twitter.com` 官方登录流程，TLS 加密） | 写入 Keychain/DB/快照/日志；注入 JS 读取密码框 `value`；发送给解析后端 |
| `auth_token` / `ct0` Cookie | X 登录成功后 `Set-Cookie` 写入 WebView Cookie 存储 | WebView 持久 DataStore（`WKWebsiteDataStore.default()` / ArkWeb 默认 Cookie 管理器）+ Keychain / Asset Store 核心三键加密备份 | 仅发往 `x.com` / `twitter.com` 域（由 WebView 网络栈按 Cookie Domain 规则自动携带） | 发给 `twittervideodownloader.com`、自建解析后端、`video.twimg.com`、`pbs.twimg.com`；出现在 Bridge `params` 明文里（原生从 `SessionManager` 自取 `ownerUserId`，不让 JS 传 Cookie） |
| `twid` Cookie（含账号数字 ID `u=`） | 登录成功后 Cookie | 同上；解析出的纯数字 `accountUserId` 存于内存、`snapshot_index.owner_user_id`、`web_session_state` | 仅 X 域 Cookie 自动携带 | `accountUserId` 本身非密码但属于用户标识，日志与导出诊断包中**脱敏为前 3 位 + `***`**（如 `123***`）或不导出完整值 |
| GraphQL Bearer Token（X 网页前端公共 Web Token） | X 网页 JS 运行时内部持有 | 仅页面 JS 内存 | 仅 X 自身 GraphQL 请求（页面原生行为） | 原生层抓取后缓存落盘或转发给后端（原生回放只用本地 JSON 喂给页面，不需要替页面向 X 发请求！） |
| 后端 `X-API-Key`（可选开启） | 用户在「开发者设置」输入或构建配置预置 | Keychain / Asset Store | 仅发往当前配置的 `parseBaseUrl` 对应 Host 的 `/api/parse` 与 `/api/download`（**同源校验**：若重定向到其他域绝不携带该 Header） | 拼在 URL query；发往 `x.com` / `video.twimg.com` / `pbs.twimg.com`；显示在设置页明文 Label（默认掩码 `••••••••` + 眼睛按钮临时查看） |
| 视频/图片 CDN 直链 `variant.url` | `/api/parse` 响应 | 任务表 `remote_url`（沙箱私有 DB）、解析内存缓存 | 仅 `video.twimg.com` 下载/拉流使用 | 写入明文日志全文（日志只保留域名与路径尾部的 hash 前 8 位，见 §13.4）；上传到任何第三方服务 |
| 快照 JSON 原文 | X GraphQL 响应（含用户可见的时间线推文，**可能包含私密账号/关注者可见内容**） | 应用沙箱加密/文件保护目录 `Snapshots/<ownerUserId>/` | 仅回放到本机当前登录且 `ownerUserId` 匹配的 WebView | 随 iCloud/云备份上传（已排除备份）；跨账号复用（退出登录物理删除）；通过网络发送 |

### 13.2 单账号隔离与退出登录数据擦除边界（AC-31 / D7）

1. **账号身份判定唯一依据**：从 `twid` Cookie（`u%3D123456` URL decode 后为 `u=123456`）提取纯数字 `accountUserId`；若 Cookie 中有 `auth_token` 但 `twid` 暂未下发（极小概率），允许临时以 `auth_token` 的 SHA256 前 16 位作为临时隔离键，一旦 `twid` 到达立即迁移到正式 `accountUserId`（或提示刷新后重绑定）。
2. **回放前强制比对**：冷启动开启 `setSnapshotReplay(true, ctx)` 之前，`SnapshotStore` 检查 `当前 accountUserId == 快照索引 owner_user_id`；不相等（例如用户上次在 A 账号退出但清理残留了某个文件，或换了账号）→ **直接丢弃回放上下文，走正常联网加载，绝不可把 A 的私密时间线快照喂给 B 的页面**。
3. **退出登录（M-04 确认后）保留与删除清单**（对齐 AC-31「清空快照与 Cookie 但已下载文件和记录完整保留」）：

| 数据项 | 退出登录时处理 | 理由 |
| --- | --- | --- |
| WebView Cookie / 网站本地存储（`localStorage` IndexedDB 中 X 会话） | **全部清空**：iOS `WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)`；鸿蒙 `WebCookieManager` 清 Cookie + 清 Web 缓存存储 + 销毁旧业务 WebView 重建 | 防止下一个账号看到上一账号的草稿、登录态残留 |
| Keychain / Asset Store 中的 Cookie 备份与 `apiKey` | Cookie 备份**立即删除**；**`apiKey` 保留**（API Key 属于自建后端凭证，不属于 X 账号，换 X 号后依然要解析下载） | 职责分离 |
| 浏览快照 `Snapshots/` 目录、`snapshot_index` 全表、`web_session_state` 全表 | **物理删除文件与表数据**，清空内存快照索引和回放状态机 | D8 / AC-31 防串号红线 |
| 已下载到相册 `x download` / `Download/` 的文件 | **完整保留**（不动外部文件） | 属于用户资产 |
| `download_tasks` 中 `status == completed` 的已下载记录 | **完整保留**（AC-31 明确要求） | 外部文件还在，删记录会让用户找不到管理入口 |
| `download_tasks` 中**未完成的活跃任务**（`queued`/`downloading`/`paused` 等）及其 `.part` | **默认保留并转为 `paused`（`pauseReason = system`）不自动继续**：这些任务的直链是公开 CDN MP4/pbs 图片 URL（下载本身不需要 Cookie），保留已完成字节；下次用户点「继续」时若直链 403 过期需要 `refresh=true` 重新解析（公开接口，依然不需要 X Cookie！图片 URL 也是公开 CDN 直链） | 已完成一半的几百 MB 视频不能因退出 X 账号就报废用户已耗流量；公开 CDN 与公开解析 API 均不依赖 X 会话（除私密推文上游本身无法解析外）。若用户想清空，可在「正在下载」里手动删除 |
| 本地缩略图缓存、内存图片缓存 | 清空（或仅清理含 `thumbRemoteUrl` 的浏览缩略图缓存） | 释放与账号相关的缓存图片 |

4. **执行顺序保证原子感**：先弹出全屏遮罩「正在退出登录…」→ 关闭快照回放开关并暂停所有下载 worker（仅暂停不清字节）→ 清 Cookie 与网站数据并等待异步回调完成 → 删 Keychain Cookie 备份 → 删快照目录与相关 DB 行（同一事务）→ 销毁并重建两个业务 WebView（**注意：「销毁重建」只允许出现在登录态切换/退出这种会话重置场景，日常切 Tab/返回/关播放器严禁执行**，与 §1.3 红线 1 不冲突）→ 关闭遮罩回到未登录首页占位状态。

### 13.3 网络安全、明文 HTTP 边界与 JSBridge 攻击面收敛

#### 13.3.1 传输层安全
- **公网强制 HTTPS**：`parseBaseUrl` 在正式配置下必须为 `https://`，证书链与主机名走系统默认严格校验，**禁止**写 `URLSessionDelegate` 的 `didReceive challenge` 无条件 `serverTrust` 放行（禁用自签证书绕过；个人自签证书场景也应通过系统描述文件信任根 CA 而非代码跳过校验）。
- **局域网调试例外**：O1 允许开发者设置填 `http://192.168.x.x:8000`。iOS 侧通过 `NSAllowsLocalNetworking = true`（仅放行 RFC1918 私网段、`.local` 等本地地址，公网 IP 的 HTTP 依然被 ATS 拦截！）实现，**绝不开 `NSAllowsArbitraryLoads = true`**（见 §16.2）。鸿蒙侧 `module.json5` 的 `network` 安全配置（`cleartextTraffic`）默认 `false`，Debug 构建变体（`buildMode == debug`）可通过 `networkSecurityConfig` 指定仅允许本地私网地址段明文，Release 签名包强制 HTTPS（个人侧载调试包可用 Debug/开发者配置开启局域网 HTTP，并在开发者设置页顶部明确提示「当前使用局域网明文连接，仅限家庭可信 Wi-Fi」）。
- **HTTP 明文下的额外风险提醒**：局域网 HTTP 传输的是**公开推文 URL** 和**公开 MP4 视频流**，本身不含 X Cookie，因此风险仅为同一 Wi-Fi 下他人可窥探你在解析哪条公开链接或篡改视频字节流（个人家庭 Wi-Fi 可接受，正式服务器一律 HTTPS）。API Key 若开启且走局域网 HTTP 也有被同网段嗅探风险，开发者设置 UI 在填 `http://` Base URL 时给出一句轻提示「局域网 HTTP 下请勿使用重要密码作为 API Key」。

#### 13.3.2 JSBridge 防滥用补充规则（在 §5.7.3 四道防线基础上）
- **域名白名单精确化**：仅 `x.com` 及其子域（排除非业务子域若需，实际 `host == "x.com" || host.hasSuffix(".x.com")`）、`twitter.com` 同理；**拒绝 `x.com.evil.com`、`evilx.com`**（`hasSuffix(".x.com")` 带点号前缀天然挡住 `evilx.com`，写法正确）。`t.co` 短链域**不开放** Bridge（`t.co` 跳转若落在 `x.com` 则由导航策略拉回源业务容器打开）。
- **Frame 限制**：只响应 `isMainFrame == true`（主 frame）消息；外部广告/嵌入 iframe（第三方播放器嵌入框、支付框）一律不响应（iOS `message.frameInfo.isMainFrame` 强校验；鸿蒙在桥入口结合当前主文档 URL 与注入脚本运行 frame 限制，JS 只在主文档 `document` 注入桥监听）。
- **方法级域与上下文授权表**：`media.downloadTapped` / `media.videoTapped` / `media.imageTapped` 只在**已登录或访客可见的 X 业务页面**（`home`/`explore`/`search`/`status`/`notifications`/用户主页）响应；`/i/flow/login` 登录流路径下 `window.__XDL__.loginDomainActive == true`，原生收到 login 路径来的 `media.*` 请求直接拒绝并记安全日志（纵深防御，防登录页被注入恶意第三方脚本调用桥）。
- **频率与配额限制（防被攻破的 X 页面或 XSS 脚本疯狂弹窗/刷解析）**：
  - `media.downloadTapped`：单容器滑动窗口 **每秒最多 4 次**，超出直接丢弃不弹窗（同时按钮端已有 `data-xdl-parsing="1"` 防连点）。
  - `media.videoTapped` / `media.imageTapped`：**500ms 内重复调用忽略**（防双击穿透打开两个播放器模态）。
  - `snapshot.record`：单容器每分钟最多 120 次调用，单 `transferId` 声明的 `totalChunks` ≤ 64（最多约 15MB 文本，超过拒绝），单 `bodyChunk` 字符长度 ≤ **393,216（384KB，与 §5.7.3 Schema 上限完全一致）**（录制实际切片大小为 240KB，留有余量）。
  - 所有删除类、清缓存类、退出登录类操作**根本没有暴露给 JSBridge 的方法名**——下载管理页的删除只存在于原生 SwiftUI/ArkUI 视图，JS 世界物理上无法发起「删除已下载文件」请求！这是 AC-31「外部非 X 网页无法调用 App 的下载/删除 JSBridge」最彻底的结构保证：**把高危方法从桥上拿掉，比校验来源更可靠**。

### 13.4 日志脱敏规范与诊断导出（`DiagnosticsKit`）

PRD §13 NFR 要求：本地保留最近 200 条脱敏诊断日志，默认不上传，设置里可由用户主动「导出诊断日志」分享。实现一个**内存环形缓冲 + 脱敏在写入前完成（Raw 敏感串从不进缓冲区）**的 `DiagnosticsKit`：

**脱敏规则管线（按顺序执行，每条字符串日志入库/入缓冲前必过）**：

| 顺序 | 规则名称 | 匹配模式（Regex / 字符串扫描） | 替换为 | 示例效果 |
| --- | --- | --- | --- | --- |
| 1 | Cookie 整段脱敏 | `(?i)(cookie\|set-cookie)\s*[:=]\s*[^\r\n;]+` 及键值片段 `(auth_token\|ct0\|twid\|kdt)\s*=\s*[^;\s&]+` | `$1=<redacted>` 或对应键 `=<redacted>` | `auth_token=<redacted>` |
| 2 | Authorization / API Key | `(?i)(authorization\s*:\s*bearer\s+\|x-api-key\s*[:=]\s*)[^\s,;"']+` 以及独立 32 位以上疑似 Key 常量（若已知当前配置 `apiKey` 非空，**直接做字符串字面量替换 `log.replace(configuredApiKey, "***")`**——已知密钥直接精确替换最可靠！） | `***` | `X-API-Key: ***` |
| 3 | URL Query 敏感参数 | 解析文本中的 URL，若 query 参数名匹配 `(?i)^(sig\|signature\|token\|auth\|key\|api_key\|expires\|exp\|x-amz-.*\|key-pair-id\|policy)$` 或所有非白名单 query（`name`、`format`、`cursor` 中 cursor 属于用户浏览游标也做截断掩码，只留前 8 字符） | 参数值替换为 `***` 或前 8 位 + `…` | `.../vid.mp4?tag=1`（去签名后） |
| 4 | 账号 ID 掩码 | `twid` 解析出的 `accountUserId` 以及 JSON 里的 `"owner_user_id":"(\d{6,})"` | 前 3 位 + `***` | `"owner_user_id":"123***"` |
| 5 | 推文 URL 保留策略 | 推文 URL `https://x.com/<user>/status/<id>` 本身用于排查用户反馈「某条推文下不了」很有价值，保留 **status ID**（公开内容 ID），作者用户名若非本人可保留（推文链接本身就含作者名；若涉及私密账号，给用户导出确认弹窗提示「诊断日志将包含最近出错的推文链接，请仅发送给你信任的开发者」） | 保留可读 URL path（去 query） | `https://x.com/i/status/2079276059250270240` |
| 6 | 邮箱 / 手机号 / 验证码 | `(?i)[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}`；`\b1[3-9]\d{9}\b`；6 位数字验证码上下文（`(code\|验证码)\s*[:=是]?\s*\d{4,8}`） | 邮箱首字母 + `***@` + 域名；手机号前 3 后 2；验证码 `<redacted>` | `a***@example.com` |

`DiagnosticsKit` 数据结构设计：
- 单条日志结构：`{ ts: Int64(epochMs), level: "I"|"W"|"E", tag: String（如 "parse"/"download"/"snapshot"/"player"/"bridge"/"auth"）, msg: String（已脱敏，长度截断 ≤ 600 字符） }`。
- 存储：内存固定容量环形数组（容量 200，写满覆盖最旧）；同时落一份沙箱滚动日志文件 `Library/Caches/diagnostics/ring.log`（最大 256KB 滚动覆盖），用于进程被系统杀掉后下次启动仍能导出「崩溃前最后 200 条状态迁移记录」（对排查 S1 快照白屏与播放器闪退极有用！注意沙箱文件仍只存脱敏后文本）。
- 导出内容（用户在设置页主动点击「导出诊断日志」并确认提示弹窗后）：
  1. `diagnostics.log`（脱敏日志全文）；
  2. `summary.json`（App 版本与构建号、系统版本与设备型号、当前后端 Base URL 的 Host（不含路径 query）、签名到期日、存储占用统计、各状态任务数量统计 `status_counts`、播放器最近一次会话的非敏感元数据如分辨率/引擎/方向）；
  3. 打包为 zip（iOS `NSFileCoordinator` 或系统分享面板直接多文件分享 `.log`+`.json`；鸿蒙用系统 `ShareExtension`/分享 picker 或先打包 zip），调起系统分享面板由用户决定发给谁（AirDrop / 微信文件助手 / 邮件），**绝不配置任何自动上传后台接口**。

### 13.5 开源许可证合规清单与编译红线

尽管 O1 已定「个人侧载自用、不上公开 App Store、不公开分发」，不触发 App Store 5.2.2/5.2.3 审核问题，但**遵守开源许可证是法律义务与工程基本素养**，而且若未来改用企业证书分发或给亲友安装同样受用。设置页第 12 项「开源许可证」必须能逐个点开查看对应组件的**许可证全文与版权声明**。

| 组件 | 用途 | 许可证（以实际锁定版本附带 LICENSE 文件为准） | 集成方式要求与合规义务 | 设置页第 12 项展示要点 |
| --- | --- | --- | --- | --- |
| **MobileVLCKit**（iOS） | 第三方视频播放器首选引擎（O6） | **LGPL-2.1（或更高版本，LGPL-2.1+）**（VLC 核心与 VLCKit 框架本体；部分内置第三方编解码库有各自 LGPL/BSD 等许可） | **必须动态链接**（CocoaPods 默认生成动态 framework `MobileVLCKit.framework` 嵌入 App 即可；**禁止**把 VLC 源码静态编进闭源主二进制并修改其内部符号）。若未修改 VLC 源码，闭源 App 通过公开 API 调用动态 framework 符合 LGPL；需随 App 提供 LGPL-2.1 许可证全文与 MobileVLCKit 版本号，并说明用户可重新链接替换兼容版本的 LGPL 库。若自行编译修改过 VLC 源码，修改部分的源码需按 LGPL 提供 | 名称 `MobileVLCKit`、精确版本号（如 `3.6.x`，构建时从 framework Info.plist 读取）、`LGPL-2.1+`、查看许可证全文（内置 HTML/文本资源离线可看，不依赖联网） |
| **VideoLAN / FFmpeg 内置解码组件**（随 MobileVLCKit 分发） | 解码器后端 | 随 MobileVLCKit 官方预编译包附带 `COPYING` / 第三方声明（包含 LGPL、BSD 等） | 使用 VideoLAN 官方发布的预编译 `MobileVLCKit` 二进制即可保留其自带声明文件；**不要自行开启 `--enable-gpl`** 编译进自定义版本（否则传播时触发 GPL） | 在 MobileVLCKit 详情页底部附「包含第三方解码库声明」全文 |
| **`@seagazer/ccplayer`**（鸿蒙） | 鸿蒙播放器封装 UI/状态层框架（O6 选用） | 以实际 ohpm 拉取版本的包内 `LICENSE` / 仓库声明为准（S3 预研阶段归档进 `THIRD_PARTY_NOTICES/`；ohpm 开源库常见为 Apache-2.0 或 MIT） | 遵守对应许可证：若 Apache-2.0，保留 `LICENSE` 与 `NOTICE`（若有）文件、标注修改；若 MIT，保留版权与许可声明 | 展示真实包版本（读 `oh-package-lock.json5` 锁定版本）与完整 LICENSE 文本 |
| **ijkplayer**（Bilibili，CcPlayer Ijk 插件底层）+ **FFmpeg** | 鸿蒙实际解码与拉流核心 | ijkplayer 主体为 **LGPL-2.1+**（`--enable-gpl` 关闭时）；FFmpeg 库本身默认 LGPL-2.1+（取决于 `configure`） | **编译红线**：编译 ijkplayer/FFmpeg `.so` 时**严禁 `--enable-gpl`、`--enable-version3`（非 LGPLv3 预期时）与 `--enable-nonfree`**，**严禁链接 x264 / x265（GPL）编码库**（本项目只播放不编码，完全不需要 x264/x265！）。采用**动态 `.so` 共享库**形式随 HAP 打包并由系统 `dlopen` 加载（满足 LGPL 动态链接要求），保留 LGPL-2.1 文本与源码获取说明（可使用 Bilibili 官方未改源码构建，或自行从官方源码用纯 LGPL 配置编译以便提供对应源码地址） | 分别列出 `ijkplayer`（版本/commit）与 `FFmpeg`（版本）及 `LGPL-2.1+` 许可证全文，附一句编译配置说明（「未启用 GPL 组件」） |
| **KSPlayer**（备选未选） | 曾被评估的 iOS 播放器 | 默认开源许可证为 **GPL-3.0**（闭源商用需向其作者购买商业授权） | 本项目个人侧载虽不开源分发商用风险低，但 GPL-3.0 的强 copyleft 对闭源项目侵入性强；PRD 与本文**已明确排除 KSPlayer，统一用 MobileVLCKit**（若未来团队想换 KSPlayer，必须先评估购买商业授权或接受开源条款，不得默默集成） | 设置页不列未集成的 KSPlayer（PRD §10.1 写「KSPlayer 授权说明」是指「若选用 KSPlayer 才说明」，既然定稿 MobileVLCKit，第 12 项主展示 MobileVLCKit 即可，无需展示未使用的组件以免误导） |
| **GRDB.swift**（若选用） | iOS SQLite 封装 | MIT License | 保留版权与 MIT 许可文本 | 若引入则一并列出（自封装 `libsqlite3` 则无需此项） |
| 字体 / 图标 / X 商标 | UI 图标与 App 名称 | SF Symbols（Apple 系统字体符号许可，随系统渲染合规）；鸿蒙 SymbolGlyph / 系统图标 | 自制下载箭头 SVG 为项目原创代码无版权问题；**App 图标、名称与启动页避免直接使用官方 X Logo 或用近似官方图标误导用户以为这是 X 官方出品**（PRD §16.2 风险表已明确） | 「使用与版权说明」页（第 13 项）写明：「本应用为个人自用的第三方网页辅助工具，与 X Corp. 无隶属或官方背书关系。请仅下载您有权保存的内容，遵守著作权法律与平台服务条款。Cookie 与账号密码仅保存在您的本机设备上。」 |

**工程落地物**：在 Monorepo `shared/licenses/` 存放各依赖官方 LICENSE 原文文件，iOS 构建脚本与鸿蒙 `rawfile` 构建任务把这些文件拷入 App Bundle，设置页第 12 项点击后 push 一个原生离线文本查看页（`Text` 滚动展示），**不依赖外部网页链接**，断网也能打开查验。

---

## 14. 性能优化、内存治理、可观测性与功耗（NFR）

### 14.1 性能预算（SLO）与测量口径

所有性能指标以**真机 Release 配置（或接近 Release 优化级别的 SideStore/调试签名包，关闭 Debug 日志刷屏）**在常规家用 Wi-Fi / 5G 下测量；Debug 构建仅用于功能调试，不作为性能验收依据。

| 指标项 | 目标值（PRD §13 NFR 对齐） | **精确起止测量口径（避免开发自测与 QA 掐表不一致）** | 对应实现与优化手段 |
| --- | --- | --- | --- |
| 底部 Tab 热切换原生响应 | **< 150 ms**（目标 P95 ≤ 120 ms） | 起点：原生 Tab 点击回调入口 `t0`；终点：目标 Pane 完成可见性切换（`alpha = 1` / `visibility = Visible` 且下一帧渲染完成回调）`t1` | 两个 WebView 常驻保活只切 `display` / `visibility`（L1），不销毁不 reload；下载/设置页用缓存的 ViewModel 状态立即出列表（§3.1、§10.2） |
| 下载/设置原生列表滚动 | **60 fps**（卡顿帧比例 < 1%，单帧 ≤ 16.7ms 为主） | 连续快速上下滑动 10s，统计 Instruments / DevEco Profiler Frame 轨道 hitch 时长与帧率 | 进度 UI 刷新节流 **500ms**、DB 落库节流 **1000ms**（内存高频推进、UI 定时拉取，不每个字节刷 SwiftUI state）；缩略图磁盘+内存二级缓存、固定尺寸缩略图框防 cell 高度跳动（§8.7、§10.2） |
| 播放器 / 图片查看器**容器弹出** | **≤ 100 ms**（点击到原生容器 UI 可见） | 起点：`media.videoTapped` / `media.imageTapped` 在原生桥入口收到的时间戳；终点：`PlayerViewController.viewDidAppear` / ArkUI 播放器 `onAppear` 且海报图或底色首帧已上屏 | **先弹容器、后异步解析**（§9.2.2）：首帧立刻展示 DOM 传来的 `posterUrl` / `previewUrl` + loading 态；绝不把「容器弹出 ≤100ms」与「解码出画面首帧」混为一谈 |
| 视频解码首帧（直链就绪时） | **< 2 s**（网络正常、直链有效、已有解析结果缓存或本地源） | 起点：`engine.play()` 调用时刻；终点：解码器首帧渲染回调（VLC `ESAdded`/画面渲染回调或播放器 `firstFrameRendered` / Ijk `onVideoSizeChanged` 后首帧上屏回调） | `network-caching: 1200ms` 短预缓存、无跨站 Referer 一次连通 CDN；**注意**：首次冷解析需走 `/api/parse`（上游三步实测通常 **2–7 秒**，受第三方站与 Cloudflare 影响不可控），此期间容器已 ≤100ms 弹出并展示海报 + 可取消 loading，解析完成后立即起播（§9.2.2） |
| 冷启动快照恢复首屏渲染 | **≤ 3 s**（常规 ≤200 条记录规模的快照索引） | 起点：App 进程启动 `main()` 首行；终点：回放的首屏 GraphQL 被 X 消费且 `snapshot.markFirstScreenReady` 到达时页面已渲染出 `article` 节点 | 启动预加载当前 `contextKey` 索引与首屏正文到内存、Cookie 回填并发 TaskGroup 完成后立即 `loadUrl`、锚点恢复窗口 3s（§6.4、§6.6） |
| 锚点恢复位置精度 | 恢复后误差 **≤ 2 px**（3s 超时内） | 恢复完成后 `window.scrollY` 与目标计算 `scrollY` 差值；或目标锚点 `<article>` 的 `getBoundingClientRect().top - anchorOffsetY` 绝对值 | `anchorTweetId + anchorOffsetY` 主锚点 + `scrollTop` 兜底；图片未加载完高度变化用 3s 内低频重试修正（§6.6）；关闭播放器返回要求误差 **≤ 2px**（§9.6） |
| 手动一键刷新 | 正常网络 **15s 内出结果**；异常硬上限 **18s** 回滚 | 点击刷新按钮到首屏 GraphQL 200 有效 timeline 到达并提交快照；超时触发回滚后 **≤ 3s** 内恢复原快照渲染 | 18s `Task` 超时取消、刷新前 manifest 备份、断网直接保留/回滚快照（§6.7） |
| 快照查询桥超时兜底 | `snapshot.lookup` **1.5s** 超时放行网络；分片读取总预算 **4s** | JS `Promise.race` 计时 | 原生查询超时绝不让 X 前端永远卡在骨架屏（§6.4.1 `snapshot-hook.js`） |
| 快照存储配额 | 默认 **200 MB**（可选 100/200/500MB） | `enforceQuota()` 后当前 `owner_user_id` 下快照文件总字节数 | LRU `last_accessed_at` 淘汰、当前回放链 `protected_until` 保护（§6.3、§11.2） |

### 14.2 性能埋点与测量工具链

#### 14.2.1 iOS `os_signpost` 区间埋点（代码示例）

用 `OSSignposter` 打点的好处：Instruments 的 **Points of Interest / os_signpost** 轨道会把耗时区间与 CPU、内存、网络时间轴对齐显示，一眼看出「100ms 内弹窗了但为什么首帧慢」是卡在网络还是卡在主线程。

```swift
import OSLog

enum PerfTrace {
    static let subsystem = "com.xmediadownloader.perf"
    private static let signposter = OSSignposter(subsystem: subsystem, category: "UserFlow")

    static func measure<T>(_ name: StaticString, _ body: () async throws -> T) async rethrows -> T {
        let id = signposter.makeSignpostID()
        let state = signposter.beginInterval(name, id: id)
        defer { signposter.endInterval(name, state) }
        return try await body()
    }

    // 手动区间（跨异步回调场景，如点击播放器到首帧回调）：start 返回 token，回调里调 end
    static func start(_ name: StaticString) -> OSSignpostIntervalState {
        let id = signposter.makeSignpostID()
        return signposter.beginInterval(name, id: id)
    }
    static func end(_ name: StaticString, _ state: OSSignpostIntervalState) {
        signposter.endInterval(name, state)
    }
}
```

**标准测量点清单**（符号名统一，方便 QA 在 Instruments 里搜名字）：
- `tab_switch`（切 Tab 起止）、`enqueue_to_task_visible`（点下载按钮到下载页出现卡片）。
- `parse_api_roundtrip`（`POST /api/parse` 网络起止，附带 `forceNetwork` / 是否命中缓存标记，命中缓存的不混进上游解析耗时统计）。
- `player_container_open`（桥入口收到 `videoTapped` → `viewDidAppear`）、`player_first_frame`（`play()` → 首帧渲染回调）。
- `cold_snapshot_replay`（冷启动 `application(_:didFinishLaunchingWithOptions:)` → 收到 `snapshot.markFirstScreenReady`）、`anchor_restore`（开始恢复 → `tryOnce` 报告 `abs(deltaY) <= 2` 的那一帧）。
- `export_phase`（阶段 B 导出耗时，用于区分大视频拷贝耗时与下载耗时）。

**Instruments / 工具使用模板**：
- iOS：Xcode Instruments 同时勾选 **Points of Interest + Time Profiler + Allocations + Network**（ Network 模块看每个请求有没有带 `Referer` 与响应耗时）；用 **Energy Log** 跑 30 分钟连续浏览，确认退后台后无持续 CPU 唤醒（后台偷跑轮询/心跳是功耗异常的主要来源）。
- HarmonyOS：代码侧用 `@ohos.hiTraceMeter` 的 `hiTraceMeter.startTrace("player_container_open", 1001)` / `finishTrace("player_container_open", 1001)` 打同名 trace，配合 **DevEco Studio Profiler（Frame / Launch / Memory / CPU / Network）** 采集真机泳道图与丢帧定位。

### 14.3 内存预算与分级回收策略

#### 14.3.1 各模块内存预算表

| 资源类别 | 上限 / 预算口径 | 超限治理手段 |
| --- | --- | --- |
| 常驻重型 WebView 数量 | **最多 2 个**（`HomeWebView`、`SearchWebView`） | P-05 登录完成即释放；P-07 通知返回设置即销毁；P-08 外链 pop 即销毁（`nonPersistent`）；绝不为每个详情页新建一个 WebView（详情跳转在源 WebView 内 SPA 进行） |
| 图片查看器解码内存（P-10） | 单屏当前页 + 预取相邻 2 页，**同时驻留解码后位图 ≤ 3 张**；单张解码按屏幕长边采样（iPhone 长边约 2532px、按 `targetLongSide` 上限如 **2560px** 下采样） | 先 `CGImageSourceCopyPropertiesAtIndex` / `ImageSource.getImageInfo` 只读尺寸再按采样率解码，**绝不把 6000×4000 原图一次性解成完整 RGBA 位图（约 96MB/张）塞进内存**（§10.1.2）；切离当前页超过 ±1 范围立即释放 `CGImage` / PixelMap 引用 |
| 缩略图内存缓存（下载页/弹窗/海报） | `NSCache` `totalCostLimit = 32MB`、`countLimit = 200`（鸿蒙用带字节计数的 LruCache ≤ 32MB） | 缩略图磁盘缓存尺寸统一压到长边 320px JPEG（质量 0.8，单张 15–35KB），列表只解码 320px 小图而非 4000px 原图；超出内存上限由 `NSCache` 自动逐出（磁盘缓存还在，重读很快） |
| 快照正文内存缓存 | **最近访问 8 页** LRU，总字节上限 **12 MB**（超限两者取先触发者） | 冷启动只预读当前 `contextKey` 首屏 1 页；翻页正文按需读文件（SSD 读取 500KB < 3ms），读完只留 8 页热数据；单次回放响应字符串用完释放引用 |
| 在线播放器缓冲 | MobileVLCKit `network-caching = 1200`（ms）；CcPlayer/Ijk 默认缓冲参数控制在 **2–4 秒**量级（具体键名 S3 预研确认） | 第三方播放器按需流式缓冲，不预下载整部视频；关闭播放器 Step 2 立即 `stop` + `release` 释放解码器、surface 与网络 socket，不驻留后台保活实例 |
| 下载分块拷贝 / 流式写入缓冲 | 每个活跃任务固定复用 **256KB**（网络块）～ **512KB**（导出拷贝块）`ArrayBuffer` | 并发上限默认 2（最多 4）→ 网络缓冲区总计 < 2MB；导出阶段同样固定 512KB 循环读写，绝不 `readDataToEndOfFile` 或一次性读整个视频文件到内存（§8.4、§8.5.2） |

#### 14.3.2 内存压力分级响应

```mermaid
flowchart TD
    M["收到系统内存警告 / ArkUI onMemoryLevel"] --> L{"级别"}
    L -->|"常规警告（Warning / Moderate）"| A1["立即清理 NSCache 非当前可视图片缓存、缩略图内存缓存减半<br/>释放图片查看器预取页、取消非必要后台预取任务"]
    L -->|"严重警告（Critical / Low）"| A2["执行 A1 全部动作<br/>+ 清理播放临时副本 PlaybackTemp 中未被当前播放器占用的旧文件<br/>+ 释放解析结果大字典中超 10 分钟的非在途缓存"]
    A2 --> W{"非当前 Tab 的常驻 WebView<br/>是否已被系统杀死渲染进程？"}
    W -->|"已被杀死（webViewWebContentProcessDidTerminate /<br/>ArkWeb onRenderExited）"| R1["切回该 Tab 时走 L4 快照恢复 lastUrl + 锚点（§6.8）<br/>不白屏、不卡死"]
    W -->|"健康存活"| R2["不主动销毁健康 WebView！<br/>X 网页本身重，主动重载会导致用户当前上下文丢失；<br/>把回收交给系统渲染进程 jetsam 机制与上面的快照恢复兜底"]
```

> **鸿蒙对应补充**：在 `EntryAbility` 重写 `onMemoryLevel(level: AbilityConstant.MemoryLevel)`：`level === AbilityConstant.MemoryLevel.MEMORY_LEVEL_MODERATE` 时清图片内存缓存；`MEMORY_LEVEL_CRITICAL` 时执行 A2 清理。若某 Tab 的 Web 渲染进程已异常退出（`onRenderExited` / `onRenderProcessNotResponding` 收到退出原因码，先 `onRenderProcessNotResponding` 尝试重载避免 ANR 误杀），按 §6.8 流程用 `lastUrl` + 快照 + 锚点恢复并轻提示「已为你恢复页面」。

### 14.4 可观测性指标、事件与本地诊断面板

个人侧载应用**不接第三方埋点 SDK**（避免数据外传与隐私合规负担），所有观测数据只留在本地（环形日志 200 条 + 设置页存储统计）。定义以下统一事件名与字段（写入 `DiagnosticsKit.log(tag, code, fields)`）：

| 事件 / 指标键 | 关键字段（全部先过 §13.4 脱敏管线） | 触发时机 | 用于排查什么问题 |
| --- | --- | --- | --- |
| `parse.result` | `tweetId`、`refresh`、`fromCache`、`inflightMerged`、`httpStatus`、`errorCode`、`durationMs` | 每次解析流程结束（含 4 分钟缓存命中记录，`durationMs < 1`） | 判断为什么点下载慢/失败、是否真的没调 API（AC-04 辅助核对）、上游是否 502 频发 |
| `queue.enqueue` | `batchId`、`requestedCount`、`insertedCount`、`skippedCount`、`autoDownload` | 每次入队事务完成 | 追踪 D6 开关行为与去重是否符合预期（AC-03/05/29） |
| `download.state_change` | `taskId` 前 8 位、`fromStatus`、`toStatus`、`pauseReason`、`downloadedBytes`、`totalBytes`、`errorCode` | 每次任务状态迁移 | 排查状态卡住、`pendingSave` 不重下是否生效（AC-22/25） |
| `download.export` | `taskId` 前 8 位、`destType`（`iosPhotos`/`harmonyFile`）、`usingSubDir`、`result`（`success`/`denied`/`mkdir_fallback`/`io_error`/`user_cancel`）、`bytes`、`durationMs` | 阶段 B 导出结束 | 排查相簿权限、鸿蒙 D1 降级路径与用户取消删除一致性（AC-06/07/27） |
| `snapshot.replay` | `contextKey`、`ownerMatch`、`hitFirstScreen`、`replayedPages`、`networkFallbackPages`、`anchorRestored`、`anchorDeltaY` | 冷启动回放结束或退出回放态时汇总一条 | 判断 D8 快照命中率、游标链在第几页断链、锚点误差是否 ≤2px（AC-16） |
| `snapshot.refresh_rollback` | `contextKey`、`reason`（`timeout`/`network`/`error_page`）、`restored` | 手动刷新失败触发回滚时 | 验证 AC-17 断网刷新不白屏 |
| `player.session` | `engine`（`MobileVLCKit`/`CcPlayerIjk`）、`source`（`online`/`local`）、`w`、`h`、`autoOrientation`、`manualOverride`、`firstFrameMs`、`closeMethod` | 每次播放会话关闭汇总一条 | 验证 O6 方向判定与首帧校正日志、首帧耗时分布（AC-36/37） |
| `web.process_recovered` | `tabId`、`reason`、`usedSnapshot` | WebContent 进程终止后完成恢复 | 验证 PRD §13 白屏防线 |
| `bridge.security_reject` | `method`、`reason`（`forbidden_origin`/`iframe_blocked`/`schema_invalid`/`rate_limited`）、`host`（仅域名） | BridgeGateway 拦截非法调用时 | 安全审计与误杀排查（若 X 自身功能被误拦能第一时间从日志看出） |

**开发者设置里的实时状态卡（默认隐藏，连点版本号 5 次开启开发者设置后可见）**：
- 当前解析 Base URL（Host 部分）、`autoDownload` 当前值、当前解析限流器下次可发时间倒计时；
- 内存中快照索引条数与占用 MB、最近一次冷启动回放 `replayedPages` 与 `anchorDeltaY`；
- 下载 worker 运行数 / 并发上限、`queue` 各状态计数；
- 最近 20 条 `E`/`W` 级日志滚动预览（便于现场不导文件也能快速看一眼错误码）。

### 14.5 功耗、前后台切换与弱网治理

#### 14.5.1 前后台生命周期动作矩阵（与 D8「不自动刷新」严格一致）

| 生命周期事件 | WebView / 快照与 Cookie | 下载引擎 | 播放器 / 看图 | 禁止事项 |
| --- | --- | --- | --- | --- |
| App 退到后台（`scenePhase == .background` / `onBackground()`） | ① 若距上次 Cookie 备份 ≥5s，触发一次节流 Cookie 备份（§4.2）；② 立即发 JS 请求 `capturePositionAnchor()`（限时 1.5s，超时则用最近一次 500ms 节流缓存的锚点值）写入 `web_session_state`；③ **不 reload、不暂停加载中的静态图片（系统自会冻结进程）、不自动刷新** | **网络传输任务**：给 5s 宽限期后主动取消在途 socket，落盘已收字节，若 `pauseReason == nil` 则置 `status = paused, pauseReason = system`（或保持 `queued` 但 worker 停止，回前台时恢复），保证回前台 Range 续传干净可靠不挂死半开连接。<br/>**导出阶段 `saving` 任务**：iOS 调 `beginBackgroundTask(withName: "ExportFinalize")` 申请系统短时后台执行时间完成导出落库；`expirationHandler` 里安全收尾关闭句柄并置 `pending_save = true`，下次前台继续导出（**0 网络重下**）。鸿蒙同理在导出协程内优先完成小文件落盘，未完成则保留完整 `.part` | 播放器若正在播放：按 PRD §8.3 常规媒体逻辑暂停（来电/退后台不继续大声外放，保存当前进度）；屏幕常亮标志恢复为 `false` | 后台绝不发 X GraphQL 请求刷时间线；绝不使用 `BGTaskScheduler` 定时唤醒刷 feed（既违背 D8 静止展示，又费电） |
| App 回前台（`scenePhase == .active` / `onForeground()`） | 检查 Cookie 是否仍有效（本地 `twid` 存在性检查即可，不发校验请求）；**不触发 reload**；若之前非当前 Tab WebView 的渲染进程已被系统杀掉，只在**用户切到该 Tab 时**按需恢复快照（后台不抢着重建两个 WebView 浪费内存） | 对 `pauseReason` 属于 `.system` / `.network` / `.wifi`（Wi-Fi 已恢复）且非 `.user` 的任务按调度器规则恢复 Range 续传（自动恢复是否受 `autoDownload` 影响严格按 §8.3 代码中 `autoDownload` 或 `manuallyStartedSessionIds.contains(taskId)` 的或运算逻辑执行）；重新读取网络类型 `NWPathMonitor` 判断是否仍仅 Wi-Fi | 不自动恢复已暂停的网页视频；播放器若仍在模态栈且未关闭，界面保持暂停态由用户点播放（或按 §9.4 电话中断恢复策略处理） | 回前台绝不自动 `reload()` 推文或搜索 WebView（AC-15 重点考查：切后台 10 分钟再回来也不能自己刷新） |

#### 14.5.2 网络切换与弱网退避

- **网络监听**：iOS `NWPathMonitor`（监听 `path.status` 与 `path.isExpensive` / 接口类型 `.wifi` vs `.cellular`）回调投递到 `DownloadScheduler` actor；鸿蒙用 `@ohos.net.connection` 的 `connection.createNetConnection()` 订阅 `netAvailable` / `netLost` / `netCapabilitiesChange`。
- **Wi-Fi → 蜂窝切换且 `wifiOnly = true`**：非手动强制任务转 `waitingWifi`（`pauseReason = wifi`），保留 `.part` 字节；用户手动点「继续」若处于蜂窝且 `wifiOnly` 开 → 弹一次轻确认「当前为移动数据网络，确定本次使用移动数据继续下载吗？」确认后把 `taskId` 加入 `ignoreWifiOnce` 集合并调 `resumeManual`（仅本次有效，下次暂停后再继续仍需确认，防止用户忘了关 Wi-Fi 下载耗光流量套餐——该规则与 §8.3.2 `ignoreWifiOnce` 代码一致）。
- **断网与重连**：断网时正在下载的任务进入 `paused` / 网络等待，`pauseReason = network`；网络恢复后若满足自动恢复条件（非 `.user` 手动暂停，且 `autoDownload` 或本会话手动启动过），延迟 1s 统一唤醒 `kick()` 并重新读取 `.part` 磁盘字节发 `Range: bytes=<diskBytes>-`。若 `pauseReason == .user`（用户明确手动暂停过），**网络恢复绝不自动启动它**。
- **HTTP 重试退避**：非直链过期类错误（5xx、网络超时）指数退避 **2s → 5s** 最多 2 次（每次仍经过 ≥1s 限流器）；HTTP **429** 尊重响应 `Retry-After` Header，无该 Header 时退避 **8s** 起；重试期间用户点「暂停/取消」立即取消退避 Task，不残留幽灵定时器。

---

## 15. 测试策略、Mock 契约与 AC-01～AC-37 全量验收映射

### 15.1 测试金字塔与四层测试分工

> **核心原则**：原型不做真实接口/数据库测试（前期原型阶段约定）；**正式研发阶段**必须建立真实可运行的自动化测试与**真机**验收体系。其中 S1–S4 预研与标记「真机」的 AC **模拟器/预览器结果一律不算通过**（模拟器无法真实模拟 PhotoKit 相簿权限弹窗、鸿蒙 DOWNLOAD Picker 目录限制与蜂窝网络切换）。

| 层级 | 工具链 | 覆盖目标 | 依赖环境 | 运行频率 |
| --- | --- | --- | --- | --- |
| L1 单元测试 | iOS `XCTest`（Swift Testing 或 XCTest 断言均可，工程统一选一种）；鸿蒙 `Hypium`（`@ohos/hypium`）+ `uitest`；后端 `pytest` | 纯函数与状态机：`FileNamer`、`PlayerOrientationPolicy`、`bestVariant`、图片 URL 降级构造、`bizParamsCanonical` 规范化、`extractBottomCursor` BFS、`BatchSummary` 批量二次确认文案计算、Range `Content-Range` 解析与 200 truncate 分支、`enqueueBatch` 事务查重、D6 setter 不改存量、`mobileprovision` `ExpirationDate` 解析（含前 3 天提醒日期计算） | **零外部网络、零真机权限依赖**（文件 IO 用临时目录） | 每次提交（CI）必跑，全量 < 60s；核心纯函数行覆盖率目标 ≥ 90%、领域模块整体 ≥ 80% |
| L2 接口与解析契约测试 | 后端 `pytest` + FastAPI `TestClient`；客户端用自定义 `URLProtocol`（iOS）/ Mock `http` 适配器（鸿蒙）返回固件 JSON | `/api/parse` 正常/异常字段解析（`width`/`height` 为 `null`、`is_best` 缺省、`media_items` 缺省时的 DOM 兜底、`422 detail` vs `422 no_video`、401 `unauthorized`、502 `upstream_error`、非 JSON 429 页面）；`snapshot-hook.js` 用 Node + 轻量 DOM 沙箱或 WebView 单测宿主跑 fetch/XHR hook 单元用例 | 本地 Mock / 静态 fixture，不外连 `twittervideodownloader.com` | 每次提交必跑 |
| L3 真机集成测试 | iOS XCUITest 真机 Target / 手工脚本辅助；鸿蒙 `uitest` 真机套件 + `hdc` 命令驱动 | PhotoKit `x download` 相簿读写/删除确认；鸿蒙 DOWNLOAD Picker 授权与 `X download` 子目录读写/降级；MobileVLCKit / CcPlayer+Ijk 真实拉流与方向控制；WKWebView / ArkWeb 脚本注入与桥消息 | 真机 + 局域网 Mock Server（§15.2，可控故障注入）或预录公开样本 | 每日构建 / 里程碑集成时 |
| L4 E2E 验收测试（AC-01～AC-37） | XCUITest / 鸿蒙 `uitest` 自动化优先，体验与视觉类人工复核辅助 | §15.4 表格全部 37 条 AC（AC-35 按 P1 交付节点执行） | **指定真机矩阵** + 可控测试账号（QA 专用 X 测试号，不用个人主号跑自动化防风控）+ Mock Server / 指定公开测试推文清单 | 每个 Release 候选版（RC）全量回归并留测试报告 |

**测试环境安全纪律**：
- 自动化 E2E 使用专门的**测试用 X 小号**，登录测试脚本只在 P-05 登录页正常输入（不绕过 CAPTCHA、不用脚本硬撞风控——遇到邮箱验证码/人机验证暂停脚本由测试员手动完成后继续后续断言）。
- 测试推文优先使用 **Mock Server 提供的本地 HTML 固件页面**（把 `x.com` 替换为本地测试域名注入测试 WebView 或以 `evaluateJavaScript` 注入固件 DOM 到 `x.com` 沙箱测试页）做按钮归属与 DOM 解析测试；涉及真实 `/api/parse` 上游能力的少量测试用固定的公开测试推文 ID（避开频繁失效的私密/易删推文）。

### 15.2 本地 Mock Server（可控故障注入 + 客观请求计数）

为了客观验证 **AC-04「纯图零 `/api/parse` 调用」**、**AC-22「Range 起点正确、200 覆盖不拼坏」**、**AC-30「解析间隔 ≥1s 且在途合并」**、**AC-34「局域网 Base URL 健康检查」** 等，端内自报日志不够，必须有**服务端侧独立视角**记录收到了几次请求、每次间隔多少毫秒、Range 头是多少。

下面的 `tools/mock_server.py` **只依赖 Python 3 标准库**，保存后执行 `python3 tools/mock_server.py --port 18080 --media-dir ./testdata/media` 即可在电脑局域网启动，App 开发者设置把 Base URL 填为 `http://<电脑局域网IP>:18080`（同时也可把 `remote_url` 指向 `http://<电脑局域网IP>:18080/cdn/...` 配合测试；注意 ATS `NSAllowsLocalNetworking` 已放行局域网 IP HTTP）。

```python
#!/usr/bin/env python3
"""X 媒体 App 本地 Mock Server（纯标准库，用于契约/集成测试，不访问任何外网）。"""
import argparse
import base64
import json
import os
import re
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PNG_BYTES = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
)

class MockState:
    def __init__(self, media_dir):
        self.media_dir = media_dir
        self.lock = threading.Lock()
        self.parse_calls = []          # [{ts_ms, url, refresh, has_key}] —— 客观判定 AC-04 / AC-30
        self.media_requests = []       # [{ts_ms, path, range, status}] —— 客观判定 AC-22 Range 起点
        self.expired_tokens = set()    # 已过期的直链 token 集合（模拟 CDN 403）
        self.ver = 1                   # 过期直链版本号：refresh=false 固定用 v1，每次 refresh=true 递增为 v2、v3...
        self.fake_cache = {}

    def fake_bytes(self, size):
        if size not in self.fake_cache:
            # 生成确定性的伪随机序列（同一 size 任意分段拼接都等于完整序列）
            self.fake_cache[size] = bytes(((i * 131) ^ (i >> 5) ^ 0x5A) & 0xFF for i in range(size))
        return self.fake_cache[size]

STATE = None

def build_parse_payload(tweet_id, kind, host, refresh):
    def v(mi, w, h, tok, best):
        return {
            "media_index": mi, "label": f"{w}x{h}: mp4", "quality": f"{w}x{h}",
            "width": w, "height": h, "format": "mp4",
            "url": f"http://{host}/cdn/video.mp4?tok={tok}",
            "is_best": best,
        }

    # 元组格式：(media_index, 最佳宽 bw, 最佳高 bh, 各档位高度列表)
    specs = {
        "landscape": [(1, 1920, 1080, [1080, 720, 480])],
        "vertical": [(1, 1080, 1920, [1920, 1280])],
        "square": [(1, 720, 720, [720, 480])],
        "multi2": [(1, 1920, 1080, [1080, 720]), (2, 1080, 1920, [1920, 1280])],  # 第1横、第2竖混排测 O6
    }.get(kind, [(1, 1920, 1080, [1080, 720])])

    videos, media_items = [], []
    for mi, bw, bh, heights in specs:
        group = []
        for h in heights:
            w = int(round(bw * h / bh))
            w += w % 2  # 保持偶数宽（1920x1080 -> 1280x720 -> 854x480）
            # tok 带 v 版本号：expire 场景 refresh=false 给 v1（已失效），refresh=true 发当前递增版本 tok（未失效）
            tok = f"{kind}_m{mi}_h{h}_v{STATE.ver if (kind == 'expire' and refresh) else (1 if kind == 'expire' else 2)}"
            if kind == "expire" and not refresh:
                STATE.expired_tokens.add(tok)
            group.append(v(mi, w, h, tok, False))
        # 按面积降序排，与后端一致
        group.sort(key=lambda x: -(x["width"] or 0) * (x["height"] or 0))
        best_d = dict(group[0], is_best=True)
        for g in group:
            g["is_best"] = (g["url"] == best_d["url"])
        thumb = f"http://{host}/cdn/thumb.jpg?m={mi}"
        videos.extend(group)
        media_items.append({"media_index": mi, "thumbnail": thumb, "best": best_d, "variants": group})

    videos.sort(key=lambda x: (x["media_index"], -(x["width"] or 0) * (x["height"] or 0)))
    first_best = dict(media_items[0]["best"])
    return {
        "ok": True,
        "tweet": {"id": tweet_id, "url": f"https://x.com/i/status/{tweet_id}"},
        "thumbnail": media_items[0]["thumbnail"],
        "media_count": len(media_items),
        "best": first_best,
        "videos": videos,
        "media_items": media_items,
        "cached": False,
        "elapsed_ms": 25,
    }

class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):  # 保持控制台安静
        pass

    def _send_json(self, code, obj, extra_headers=None):
        body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        for k, v in (extra_headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, X-API-Key, Range")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        q = urllib.parse.parse_qs(u.query)
        if u.path == "/api/health":
            if q.get("fail") == ["1"]:
                return self._send_json(502, {"ok": False, "error": {"code": "upstream_error", "message": "mock health down"}})
            return self._send_json(200, {"ok": True, "service": "twitter-video-api", "mock": True})

        if u.path == "/__test/calls":  # 测试断言读取口：返回累计解析与媒体请求明细
            with STATE.lock:
                return self._send_json(200, {"parse_calls": STATE.parse_calls, "media_requests": STATE.media_requests[-200:]})

        if u.path == "/__test/reset":
            with STATE.lock:
                STATE.parse_calls.clear()
                STATE.media_requests.clear()
                STATE.expired_tokens.clear()
            return self._send_json(200, {"ok": True})

        if u.path == "/api/parse":
            url = q.get("url", [""])[0]
            refresh = q.get("refresh", ["false"])[0].lower() == "true"
            return self._handle_parse(url, refresh)

        if u.path in ("/cdn/video.mp4", "/cdn/fake.bin"):
            return self._handle_binary(u.path, q)

        if u.path == "/cdn/thumb.jpg":
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(PNG_BYTES)))
            self.end_headers()
            self.wfile.write(PNG_BYTES)
            return

        if u.path == "/cdn/image_test.jpg":
            # 原图降级测试：name=orig 与 name=4096x4096 返回 404，name=large 返回 200 合法图片
            name = q.get("name", ["orig"])[0]
            if name in ("orig", "4096x4096"):
                return self._send_json(404, {"error": "not found"})
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(PNG_BYTES)))
            self.end_headers()
            self.wfile.write(PNG_BYTES)
            return

        self._send_json(404, {"ok": False, "error": {"code": "not_found", "message": u.path}})

    def do_POST(self):
        u = urllib.parse.urlparse(self.path)
        length = int(self.headers.get("Content-Length", "0") or 0)
        raw = self.rfile.read(length) if length else b"{}"
        if u.path == "/api/parse":
            try:
                body = json.loads(raw.decode("utf-8"))
            except Exception:
                return self._send_json(422, {"detail": [{"loc": ["body"], "msg": "JSON decode error", "type": "value_error"}]})
            url = body.get("url")
            if not isinstance(url, str) or not url:
                return self._send_json(422, {"detail": [{"loc": ["body", "url"], "msg": "Input should be a valid string", "type": "string_type"}]})
            return self._handle_parse(url, bool(body.get("refresh", False)))
        self._send_json(404, {"ok": False, "error": {"code": "not_found", "message": u.path}})

    def _handle_parse(self, url, refresh):
        with STATE.lock:
            STATE.parse_calls.append({
                "ts_ms": int(time.time() * 1000),
                "url": url,
                "refresh": refresh,
                "has_key": bool(self.headers.get("X-API-Key")),
            })
        if "novideo" in url:
            return self._send_json(422, {"ok": False, "error": {"code": "no_video", "message": "mock: 推文不含视频"}})
        if "badparam" in url:
            return self._send_json(422, {"detail": [{"loc": ["query", "url"], "msg": "field required", "type": "value_error.missing"}]})
        if "unauth" in url and not self.headers.get("X-API-Key"):
            return self._send_json(401, {"ok": False, "error": {"code": "unauthorized", "message": "mock unauthorized"}})
        if "upstreamfail" in url:
            return self._send_json(502, {"ok": False, "error": {"code": "upstream_error", "message": "mock upstream 502"}})
        if "ratelimit" in url:
            return self._send_json(429, {"detail": "Too Many Requests"}, {"Retry-After": "8"})
        if "invalid" in url:
            return self._send_json(400, {"ok": False, "error": {"code": "invalid_url", "message": "mock invalid url"}})

        m = re.search(r"/status/(\d+)", url)
        tweet_id = m.group(1) if m else "2079276059250270240"
        kind = "default"
        for k in ("multi2", "landscape", "vertical", "square", "expire"):
            if k in url:
                kind = k
                break
        if kind == "expire" and refresh:
            with STATE.lock:
                STATE.ver += 1  # 推进版本号使 refresh=true 返回全新未过期 tok
        with STATE.lock:
            payload = build_parse_payload(tweet_id, kind, self.headers.get("Host", "127.0.0.1:18080"), refresh)
        return self._send_json(200, payload)

    def _handle_binary(self, path, q):
        # 优先模式：若指定 ?file=landscape.mp4 且 media_dir 下存在该文件，则返回真实 MP4 字节用于播放器首帧测试
        filename = q.get("file", [None])[0]
        data = None
        if filename and STATE.media_dir:
            fp = os.path.join(STATE.media_dir, os.path.basename(filename))
            if os.path.isfile(fp):
                with open(fp, "rb") as f:
                    data = f.read()
        if data is None:
            size = min(int(q.get("size", ["2097152"])[0]), 50 * 1024 * 1024)
            data = STATE.fake_bytes(size)  # 伪随机字节（用于下载字节级哈希比对）

        tok = q.get("tok", [""])[0]
        range_header = self.headers.get("Range")
        with STATE.lock:
            is_expired = tok in STATE.expired_tokens

        total = len(data)
        if is_expired:
            with STATE.lock:
                STATE.media_requests.append({"ts_ms": int(time.time() * 1000), "range": range_header, "status": 403})
            self.send_response(403)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return

        # mode=ignore_range 强制忽略 Range 返回 200 全量（测 truncate 防拼坏）
        ignore_range = (q.get("mode", [""])[0] == "ignore_range")
        if range_header and not ignore_range:
            m = re.match(r"bytes=(\d+)-(\d+)?", range_header)
            start = int(m.group(1)) if m else 0
            end = int(m.group(2)) if (m and m.group(2)) else total - 1
            end = min(end, total - 1)
            if start >= total or start < 0:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{total}")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            chunk = data[start:end + 1]
            with STATE.lock:
                STATE.media_requests.append({"ts_ms": int(time.time() * 1000), "range": range_header, "status": 206})
            self.send_response(206)
            self.send_header("Content-Type", "video/mp4")
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Range", f"bytes {start}-{end}/{total}")
            self.send_header("Content-Length", str(len(chunk)))
            self.end_headers()
            self.wfile.write(chunk)
            return

        with STATE.lock:
            STATE.media_requests.append({"ts_ms": int(time.time() * 1000), "range": range_header, "status": 200})
        self.send_response(200)
        self.send_header("Content-Type", "video/mp4")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(total))
        self.end_headers()
        self.wfile.write(data)

def main():
    global STATE
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="0.0.0.0")   # 监听局域网供真机访问（本机测试可传 127.0.0.1）
    ap.add_argument("--port", type=int, default=18080)
    ap.add_argument("--media-dir", default=None, help="可选：存放 landscape.mp4 / portrait.mp4 / square.mp4 真实测试片的目录")
    args = ap.parse_args()
    STATE = MockState(args.media_dir)
    srv = ThreadingHTTPServer((args.host, args.port), Handler)
    print(f"Mock server listening on http://{args.host}:{args.port} (LAN IP accessible)", flush=True)
    srv.serve_forever()

if __name__ == "__main__":
    main()
```

**使用 Mock Server 测试的几条「黄金断言」示例**（测试脚本读取 `GET http://<MockIP>:18080/__test/calls`）：
1. **AC-04 纯图零解析**：先 `GET /__test/reset` 清空计数 → 在测试推文容器注入 4 张图的固件卡片（或 `videoDomCount = 0`）→ App 点击下载并确认入队 → 读 `/__test/calls` 断言 `parse_calls` **长度为 0**。
2. **AC-30 限流与在途合并**：连续快速对 5 条不同的含视频测试推文点下载（间隔 <100ms）→ 读 `parse_calls` 计算相邻两条 `ts_ms` 差值，断言**全部 ≥ 1000ms**；同时对同一个 `tweetUrl` 并发触发 3 次下载/解析请求，断言指向该 URL 的 `parse_calls` **恰好 1 条**（在途合并生效）。
3. **AC-22 Range 起点与 200 覆盖**：
   - 正常续传：开始下载 `/cdn/fake.bin?size=2097152` → 在下载到 300KB～800KB 之间点「暂停」→ 读取 App 本地 `.part` 真实大小 `S`（>0）→ 点「继续」→ 读 `media_requests` 断言恢复后的第一条请求 `range == "bytes=<S>-"`（或起点等于发起请求那一刻已落盘字节数）且响应 `206`，最终文件 SHA256 等于 `fake_bytes(size)` 的 SHA256。
   - 200 覆盖：预置一个 100KB 的半截 `.part`（内容故意填 `0xFF`）→ 触发下载 `?mode=ignore_range`（返回 200 全量 2MB）→ 断言最终文件长度 == **2097152**（**绝不是 100KB + 2MB**）且前 100KB 不是 `0xFF`（被正确清空重写），SHA256 完全匹配。
4. **403 过期直链自动重取不重头**：
   - 用含 `expire` 标记的测试推文 URL 解析 → 拿到 `v=1` 的 `tok`（Mock 已将其标记进 `expired_tokens`）→ App 下载发起带 `Range` 请求收到 **403** → App 自动调 `POST /api/parse {"refresh": true}`（Mock 此时 `STATE.ver + 1` 返回新 `v` 的新 `tok`）→ App 用新 URL 从**原偏移** `Range` 续传收到 206 → 断言：`parse_calls` 中出现了一条 `refresh == true` 的记录，最终文件字节 SHA256 与完整序列一致，没有从头重下已有字节（从 `media_requests` 恢复后请求 `range` 起点等于暂停/失败前已下载字节数可证！）。

> 注意：Mock Server 的 `/cdn/video.mp4` 返回的是伪随机字节（**不可解码播放**，专门给下载器测字节与 Range 用）；给**播放器**测试时，务必用 `--media-dir` 指向存有真实编码 MP4（`landscape.mp4` 16:9、`portrait.mp4` 9:16、`square.mp4` 1:1）的目录，并用 `?file=landscape.mp4` 形式 URL 播放，或用真实解析出的 `video.twimg.com` 直链测播放器。

**测试固件（Fixtures）清单**（放 `shared/fixtures/` 纳入 Git 版本管理，X 改版后更新固件并跑回归）：

| 固件文件 | 内容构造要点 | 服务的 AC / 决策 |
| --- | --- | --- |
| `tweets/pure_image_4.html` | `<article>` 含 4 个 `data-testid="tweetPhoto"`，`pbs.twimg.com/media/...?format=jpg&name=small` 图片，`<time>` 在 `/User/status/123` 链接内，底部 `reply/retweet/like` 操作栏 | AC-02、AC-04、AC-05、D2、O3 |
| `tweets/single_video.html` | 1 个 `data-testid="videoPlayer"` 内含 `<video poster="...">`，点击视频区域不应跳转 `/<user>/status/` | AC-03、AC-08 |
| `tweets/mixed_1video_2img.html` | 视觉 2×2 网格中第 1 格是视频、第 2/3 格是图片（CSS grid 与 DOM 顺序故意打乱以测 `visualOrderSort`）；验证图片查看器只在 2 张图片间滑（AC-11）、下载解析后视频 `videoIndex = 1` 对应 `media_index = 1` | AC-02、AC-05、AC-11、O3 |
| `tweets/multi_video_3.html` | 3 个视频容器（第 1 横、第 2 竖、第 3 横）+ 1 张图；验证 `videoIndex` 分别为 1、2、3 而非图文混合序号 2、3、4；顶层 `best` 只属于第 1 个视频 | AC-02、AC-36、AC-37 |
| `tweets/quote_self_has_image.html` | 外层自身有 1 张图 + 引用卡里有 1 个视频（引用卡含独立 `<time>` 链接指向另一个 status ID） | **O3 关键用例**：只取外层自身那 1 张图，`isQuote == false`，不混入引用视频；点自身图时 `extractOwnStatusUrl` 返回外层 status 而非引用 status |
| `tweets/quote_self_text_only.html` | 外层纯文字（无媒体）+ 第一层引用卡含 2 个视频（引用卡里再嵌套第二层引用卡含 1 张图，用于验证「只取第一层直接引用，不递归第二层」） | O3 兜底：`items` 只含第一层 2 个视频，`isQuote == true`、`sourceKind == "quoted"` |
| `tweets/ad_card.html` | 带「推广 / Promoted」标识的推广卡片；另备 `spaces_card.html`（含 `/spaces/` 链接或 Spaces testid）与 `who_to_follow.html`（无 `<time>` 推荐关注模块） | **不注入下载按钮**（AC-02「非广告普通推文卡片」与 PRD §4.3「排除对象」规则对齐） |
| `graphql/home_p1.json`、`home_p2.json`、`home_p3.json` | 含 `timeline.instructions` → `entries` → `entryId: "cursor-bottom-..."` 的三页连续游标响应，其中嵌套包含 `user_results` 模拟 BFS 不会拿错深层 cursor | S1、AC-16、游标链回放与尾部衔接 |

### 15.3 关键自动化单测示例（可直接落地到工程测试 Target）

#### 15.3.1 O6 方向判定纯函数与会话状态迁移（Swift XCTest）

```swift
import XCTest
@testable import XMediaDownloader

final class PlayerOrientationPolicyTests: XCTestCase {

    func testDecideSizeMatrix() {
        let cases: [(w: Int, h: Int, expectLandscape: Bool, label: String)] = [
            (1920, 1080, true,  "16:9 横版自动横屏"),
            (3840, 2160, true,  "4K 横版自动横屏"),
            (1080, 1920, false, "9:16 竖版自动竖屏"),
            (720, 1280,  false, "720P 竖版自动竖屏"),
            (720, 720,   false, "1:1 方形默认竖屏"),
            (1000, 1000, false, "任意方形默认竖屏"),
            (0, 1080,    false, "宽未知默认竖屏不崩溃"),
            (1920, 0,    false, "高未知默认竖屏不崩溃"),
            (0, 0,       false, "全 0 未知默认竖屏"),
            (-100, 200,  false, "异常负值安全兜底竖屏")
        ]
        for c in cases {
            let d = PlayerOrientationPolicy.decide(manual: nil, width: c.w, height: c.h)
            XCTAssertEqual(d.landscapeMode, c.expectLandscape, "失败用例：\(c.label) (\(c.w)x\(c.h))")
            XCTAssertFalse(d.reasonText.isEmpty)
        }
    }

    func testManualOverrideWinsRegardlessOfAspectRatio() {
        // 横版 1920x1080 手动强制竖屏 → 必须竖屏
        XCTAssertFalse(PlayerOrientationPolicy.decide(manual: .portrait, width: 1920, height: 1080).landscapeMode)
        // 竖版 1080x1920 手动强制横屏 → 必须横屏
        XCTAssertTrue(PlayerOrientationPolicy.decide(manual: .landscape, width: 1080, height: 1920).landscapeMode)
        // 方形 720x720 手动横屏 → 横屏
        XCTAssertTrue(PlayerOrientationPolicy.decide(manual: .landscape, width: 720, height: 720).landscapeMode)
    }

    // 会话级行为测试：构造不挂载真实解码器的 PlayerSession（工程测试入口：engine = nil 时 loadCurrentItemIntoEngine 直接 return）
    func testMultiVideoSwitchClearsManualOverrideAndFirstFrameCorrectsOnlyOnce() {
        let item1 = PlayableItem.testFixture(mediaIndex: 1, estimatedWidth: 1080, estimatedHeight: 1920) // 初始竖版机位
        let item2 = PlayableItem.testFixture(mediaIndex: 2, estimatedWidth: 1920, estimatedHeight: 1080) // 第 2 机位横版
        let session = PlayerSession.testSession(items: [item1, item2]) // 无 engine 的测试构造器，不联网不解码

        session.applyAutoOrientation()
        XCTAssertFalse(session.landscapeMode, "第 1 个竖版应自动竖屏")

        // 手动切成横屏（覆盖当次）
        session.toggleManualOrientation()
        XCTAssertTrue(session.landscapeMode)
        XCTAssertEqual(session.manualOrientation, .landscape)

        // 切到第 2 个横版机位 → 清空手动覆盖，按横版自动横屏（即便第 2 个原本是竖版，只要给了横版尺寸就应横屏）
        session.switchToVideo(at: 1)
        XCTAssertNil(session.manualOrientation, "O6：切换视频必须清空手动覆盖")
        XCTAssertTrue(session.landscapeMode)

        // 首帧尺寸与预估不同（例如预估横版 1920x1080，解码器首帧报 1080x1920）→ 允许校正一次
        session.onDecoderReportedSize(width: 1080, height: 1920)
        XCTAssertFalse(session.landscapeMode, "首帧尺寸与预估形状不一致时应校正为竖屏")

        // 解码器随后因流信息抖动又报回 1920x1080 → firstFrameCorrected 已为 true，不再二次翻转方向！
        session.onDecoderReportedSize(width: 1920, height: 1080)
        XCTAssertFalse(session.landscapeMode, "首帧只允许校正一次，禁止后续元数据抖动导致屏幕反复横竖跳")

        // 切回第 1 个机位 → 重新按第 1 个机位尺寸判定（同时重置新机位的 firstFrameCorrected）
        session.switchToVideo(at: 0)
        XCTAssertFalse(session.landscapeMode)
    }

    func testBestVariantPerMediaIndexNotTopLevelBest() throws {
        let json = """
        {"ok":true,"media_count":2,
         "best":{"media_index":1,"quality":"1920x1080","width":1920,"height":1080,"format":"mp4","url":"u1_1080","is_best":true},
         "videos":[
           {"media_index":1,"quality":"1920x1080","width":1920,"height":1080,"format":"mp4","url":"u1_1080","is_best":true},
           {"media_index":1,"quality":"1280x720","width":1280,"height":720,"format":"mp4","url":"u1_720","is_best":false},
           {"media_index":2,"quality":"1080x1920","width":1080,"height":1920,"format":"mp4","url":"u2_1920","is_best":true},
           {"media_index":2,"quality":"720x1280","width":720,"height":1280,"format":"mp4","url":"u2_720","is_best":false}
         ]}
        """.data(using: .utf8)!
        let resp = try JSONDecoder().decode(ParseResultDTO.self, from: json)
        let v1 = bestVariant(for: 1, from: resp, qualityPref: "best")
        let v2 = bestVariant(for: 2, from: resp, qualityPref: "best")
        XCTAssertEqual(v1?.url, "u1_1080")
        XCTAssertEqual(v2?.url, "u2_1920", "第 2 个视频绝不能返回顶层 best 的 u1_1080！")
        // 清晰度偏好 720p：第 1 组映射到 1280x720，第 2 组映射到 720x1280（面积和高度都不超过目标语义由 §7.4.1 保证）
        XCTAssertNotNil(bestVariant(for: 2, from: resp, qualityPref: "720p"))
    }
}
```
（注：`PlayableItem.testFixture` 与 `PlayerSession.testSession` 是工程为测试提供的便利构造器，放在 `XMediaDownloaderTests` 测试 Target 内的 `extension` 中实现：前者按 `PlayableItem` 真实属性填默认值，后者 `engine` 传 `nil`；`loadCurrentItemIntoEngine` 内部对 `engine == nil` 做空安全返回，即可在纯逻辑测试里覆盖 `switchToVideo` 和 `onDecoderReportedSize` 全部状态迁移。鸿蒙端用同一组 JSON 与测试表格写对应 Hypium 用例，测试向量直接放 `shared/fixtures/orientation-cases.json` 两端共读。）

#### 15.3.2 Range 续传 206 与 200 truncate 单测（`URLProtocol` 拦截法）

不依赖任何外部服务器即可测 `TransferEngine` 的网络分支（把下载器使用的 `URLSessionConfiguration.ephemeral` 的 `protocolClasses` 在测试时注入 `MockURLProtocol.self`）：

```swift
final class MockURLProtocol: URLProtocol {
    /// 测试用例注册的请求处理器：(URLRequest) throws -> (HTTPURLResponse, Data)
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    static var lastRequests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequests.append(request)
        do {
            let (resp, data) = try Self.handler?(request) ?? { throw URLError(.badServerResponse) }()
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}

// 测试核心断言（放在 TransferEngineTests 中）：
func testResumeWith200TruncatesHalfFileAnd200206ByteOffsets() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let part = dir.appendingPathComponent("task-1.part")
    let full = Data((0..<10000).map { UInt8($0 % 251) })   // 10,000 字节完整文件基准

    // 场景 A：本地已有 4,000 字节，服务端支持 Range → 返回 206，Content-Range: bytes 4000-9999/10000
    try Data(full.prefix(4000)).write(to: part)
    MockURLProtocol.lastRequests.removeAll()
    MockURLProtocol.handler = { req in
        XCTAssertEqual(req.value(forHTTPHeaderField: "Range"), "bytes=4000-")
        XCTAssertNil(req.value(forHTTPHeaderField: "Referer"), "CDN 请求严禁带 Referer！")
        let r = HTTPURLResponse(url: req.url!, statusCode: 206, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Range": "bytes 4000-9999/10000", "Content-Length": "6000"])!
        return (r, Data(full.dropFirst(4000)))
    }
    try runTransferBlocking(url: URL(string: "https://video.twimg.com/mock.mp4")!, partURL: part)
    let dataA = try Data(contentsOf: part)
    XCTAssertEqual(dataA.count, 10000)
    XCTAssertEqual(dataA, full, "206 追加后必须与完整原文件逐字节相等")

    // 场景 B：本地有 4,000 字节「脏前缀」（全 0xFF），服务端忽略 Range 返回 200 全量
    try Data(repeating: 0xFF, count: 4000).write(to: part)
    MockURLProtocol.handler = { req in
        let r = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Length": "10000"])!
        return (r, full)
    }
    try runTransferBlocking(url: URL(string: "https://video.twimg.com/mock.mp4")!, partURL: part)
    let dataB = try Data(contentsOf: part)
    XCTAssertEqual(dataB.count, 10000, "200 响应必须清空重写，不能变成 14000 字节")
    XCTAssertEqual(dataB, full, "旧半文件的 0xFF 脏字节必须被完全覆盖清除")

    // 场景 C：服务端返回的 Content-Range start 与请求不符（如回了 bytes 0-.../10000）→ 必须抛错拒绝追加，不能写坏文件
    try Data(full.prefix(4000)).write(to: part)
    MockURLProtocol.handler = { req in
        let r = HTTPURLResponse(url: req.url!, statusCode: 206, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Range": "bytes 0-9999/10000", "Content-Length": "10000"])!
        return (r, full)
    }
    XCTAssertThrowsError(try runTransferBlocking(url: URL(string: "https://video.twimg.com/mock.mp4")!, partURL: part))
    XCTAssertEqual(try Data(contentsOf: part).count, 4000, "非法 Content-Range 校验失败时绝不往文件里写入一个字节")
}
```

#### 15.3.3 后端 pytest 契约测试（`tests/test_api_contract.py`）

使用 FastAPI 自带 `TestClient`（基于 `httpx`/`starlette.testclient`），用 `monkeypatch` 替换全局 `client.parse` 避免真实请求上游：

```python
import importlib
import pytest
from fastapi.testclient import TestClient

import client as client_mod
import main as main_mod


def make_fake_parse_result():
    """构造含 2 个视频的 ParseResult（第 1 个横版、第 2 个竖版且带各自独立 thumbnail）。"""
    v1_hi = client_mod.VideoVariant("1920x1080: mp4", "1920x1080", 1920, 1080, "mp4", "https://video.twimg.com/v1_1080.mp4")
    v1_lo = client_mod.VideoVariant("1280x720: mp4", "1280x720", 1280, 720, "mp4", "https://video.twimg.com/v1_720.mp4")
    v2_hi = client_mod.VideoVariant("1080x1920: mp4", "1080x1920", 1080, 1920, "mp4", "https://video.twimg.com/v2_1920.mp4")
    m1 = client_mod.MediaItem(index=1, thumbnail="https://pbs.twimg.com/media/thumb1.jpg", variants=(v1_hi, v1_lo))
    m2 = client_mod.MediaItem(index=2, thumbnail="https://pbs.twimg.com/media/thumb2.jpg", variants=(v2_hi,))
    return client_mod.ParseResult(
        tweet_id="2079276059250270555",
        tweet_url="https://x.com/i/status/2079276059250270555",
        medias=(m1, m2),
        fetched_at=1700000000.0,
    )


@pytest.fixture
def fake_client(monkeypatch):
    def _fake_parse(url, refresh=False):
        return make_fake_parse_result()
    monkeypatch.setattr(main_mod.client, "parse", _fake_parse)
    return _fake_parse


def test_parse_media_items_and_backward_compatible_fields(fake_client):
    with TestClient(main_mod.app) as c:
        r = c.post("/api/parse", json={"url": "https://x.com/i/status/2079276059250270555", "refresh": False})
    assert r.status_code == 200
    data = r.json()
    # 1) 旧字段一个不删
    for key in ("ok", "tweet", "thumbnail", "media_count", "best", "videos", "cached"):
        assert key in data, f"缺失向后兼容字段 {key}"
    assert data["media_count"] == 2
    assert data["best"]["media_index"] == 1
    assert data["thumbnail"] == "https://pbs.twimg.com/media/thumb1.jpg"
    assert len(data["videos"]) == 3  # 组1两个档位 + 组2一个档位

    # 2) 新增 media_items 分组完全正确
    assert len(data["media_items"]) == 2
    m1, m2 = data["media_items"]
    assert m1["media_index"] == 1 and m1["thumbnail"] == "https://pbs.twimg.com/media/thumb1.jpg"
    assert m1["best"]["quality"] == "1920x1080" and m1["best"]["is_best"] is True
    assert m2["media_index"] == 2 and m2["thumbnail"] == "https://pbs.twimg.com/media/thumb2.jpg"
    assert m2["best"]["quality"] == "1080x1920" and m2["best"]["width"] == 1080 and m2["best"]["height"] == 1920
    assert m2["best"]["url"] != data["best"]["url"], "第 2 个视频的 best 绝不能等于顶层 best"


def test_api_key_disabled_by_default(monkeypatch, fake_client):
    monkeypatch.setattr(main_mod, "_CONFIGURED_API_KEY", "")
    with TestClient(main_mod.app) as c:
        assert c.post("/api/parse", json={"url": "https://x.com/i/status/123"}).status_code == 200
        assert c.get("/api/health").json()["ok"] is True


def test_api_key_enabled_enforces_401_unauthorized_and_health_open(monkeypatch, fake_client):
    monkeypatch.setattr(main_mod, "_CONFIGURED_API_KEY", "secret-test-key-123456")
    with TestClient(main_mod.app) as c:
        # /api/health 免 Key
        h = c.get("/api/health")
        assert h.status_code == 200

        # 无 Key → 401 + 统一业务错误结构（非默认 HTTPException 的 {"detail": ...}）
        r1 = c.post("/api/parse", json={"url": "https://x.com/i/status/123"})
        assert r1.status_code == 401
        body = r1.json()
        assert body["ok"] is False and body["error"]["code"] == "unauthorized"
        assert "detail" not in body

        # 错 Key → 401；download 端点同样受保护
        assert c.post("/api/parse", json={"url": "https://x.com/i/status/123"}, headers={"X-API-Key": "wrong"}).status_code == 401
        rd = c.get("/api/download", params={"url": "https://x.com/i/status/123"})
        assert rd.status_code == 401 and rd.json()["error"]["code"] == "unauthorized"

        # 带正确 Key → 200 且 body 含 media_items
        ok = c.post("/api/parse", json={"url": "https://x.com/i/status/123"}, headers={"X-API-Key": "secret-test-key-123456"})
        assert ok.status_code == 200 and "media_items" in ok.json()


def test_error_codes_and_fastapi_422_shapes(monkeypatch):
    def raise_no_video(url, refresh=False):
        raise client_mod.NoVideoError("没有视频")
    monkeypatch.setattr(main_mod.client, "parse", raise_no_video)
    with TestClient(main_mod.app) as c:
        r = c.post("/api/parse", json={"url": "https://x.com/i/status/123"})
        assert r.status_code == 422 and r.json()["error"]["code"] == "no_video"

        # 参数类型不合法（url 传整数）→ FastAPI 原生 422 detail 数组
        r2 = c.post("/api/parse", json={"url": 12345})
        assert r2.status_code == 422 and isinstance(r2.json()["detail"], list)

        # /api/download 的 media=0 → FastAPI 422 detail
        r3 = c.get("/api/download", params={"url": "https://x.com/i/status/123", "media": 0})
        assert r3.status_code == 422 and "detail" in r3.json()
```

> **注**：上述 `VideoVariant` 与 `MediaItem` 均为 `@dataclass(frozen=True)`（`client.py:89`、`:105`），上面用位置参数顺序 `label, quality, width, height, format, url` 和 `index, thumbnail, variants` 与源码字段顺序（`client.py:91–96`、`:108–110`）严格一致；`ParseResult` 构造字段顺序为 `tweet_id, tweet_url, medias, fetched_at`（若 `ParseResult` 还有默认值字段如 `cached` 不影响，关键字参数传参不会错位）。`parse_get` / `parse_post` 为同步 `def` 路由，FastAPI 会在线程池执行，`monkeypatch.setattr(main_mod.client, "parse", ...)` 在线程池内同样生效。

### 15.4 AC-01～AC-37 全量验收映射表（逐条可执行，无遗漏）

> 执行标记说明：**【单测】** 自动化单测必过；**【契约】** Mock/契约测试必过；**【真机】** 必须在指定真机执行（iOS 与 HarmonyOS NEXT 双端都要跑对应平台项，除非条目本身只针对单一平台）；**【P1】** O4 等已确认保留但优先级为 P1 的功能，交付该 P1 项时验收，未交付时不计入首期核心阻塞项（见 O4 定义）。

| AC 编号 | 验收主题（来源） | 测试层级 | 操作步骤 / 场景设计 | 通过判据（可量化断言） | 负责模块 / 本文章节 |
| --- | --- | --- | --- | --- | --- |
| **AC-01** | 底部固定 4 菜单（原2） | 【单测】【真机】 | 未登录与已登录两种状态分别启动 App；依次点「推文、搜索、下载、设置」；检查任意原生弹窗收起后底栏 | 屏幕底部原生栏有且仅有 **4 项**，顺序严格为「推文、搜索、下载、设置」；四个按钮点击切换正常；正式包无原型左侧 Axure 导航栏 | `AppShell` / §3.1–3.2 |
| **AC-02** | 下载按钮与按组最高清（原3(1)） | 【单测】【契约】【真机】 | 用 `multi_video_3.html`（3 视频）与 `quote_self_has_image.html` 固件注入卡片；解析返回第 1 组 best=`1920x1080`、第 2 组 best=`1080x1920` 样本；在首页、详情回复、搜索结果、个人主页、通知列表核对按钮 | 非广告普通推文卡片各**恰好 1 个**下载按钮（虚拟列表复用 `<article>` 10 次后仍只有 1 个且不串号）；多视频每个 `media_index` 只产出该组 `is_best=true` 的 1 项，第 2 个视频清晰度绝不等于第 1 个的 `best`；推广（Promoted/推广）广告卡、Spaces 语音直播卡与推荐关注等非标准模块均**不注入**下载按钮（用 `ad_card.html` / `spaces_card.html` 断言注入数为 0） | `tweet-dom.js`、`MediaAssembler` / §5.4–5.5、§7.4.1 |
| **AC-03** | 单媒体默认最高清直加入队（原3(1)） | 【契约】【真机】 | 准备仅 1 个视频的推文（或 Mock `landscape` 样本），分别在 `autoDownload = ON` 和 `OFF` 下点下载按钮 | 全程**不弹** M-01 选择窗；按最高清创建且仅创建 **1 条**下载任务；`autoDownload=ON` → 立即进入 `queued` 并调度下载，`autoDownload=OFF` → 以 `paused`（`pauseReason=autoStartOff`）入队 | `MediaAssembler`、`DownloadScheduler` / §7.2、§7.6、§8.3 |
| **AC-04** | 纯图零 `/api/parse` 调用（原3(1)） | 【契约】【真机】 | 调 `GET /__test/reset` 清零 Mock 请求日志 → 点一条 **4 张纯图**推文的下载按钮（单图也测一次）→ 完成确认入队或单图直加 → 读 `/__test/calls` | Mock 记录的 `/api/parse` 调用次数 **严格为 0**；无任何 `no_video` 报错弹窗；图片任务以 `name=orig` 原图直链构建并入队 | `MediaAssembler`（纯图快速路径） / §7.2、D2 |
| **AC-05** | 多媒体默认全选与取消（原3(2)） | 【单测】【真机】 | 点含 ≥2 个可下载媒体的推文（混合 2 图 2 视频、多图 4 图、引用兜底 2 视频）→ 弹出 M-01；手动取消勾选至 1 项、再取消至 0 项；分别测试「取消按钮」「下滑关闭（若启用）」「系统返回/Esc」三种关闭方式 | M-01 弹出时所有可选项**默认全部选中**；勾选数为 **0** 时确认按钮置灰不可点；三种非确认关闭方式结束后查询 DB 与 Mock 解析/下载调用，**新增任务数为 0**（注意：若解析已在打开 M-01 前完成，只是查询用缓存，关闭后绝不产生新入队记录） | M-01 ViewModel、`DownloadStore` / §7.6 |
| **AC-06** | iOS 保存到 `x download`（原3(3)） | 【真机】 | iOS 真机首次下载 1 个视频 + 1 张图片 → 查看系统「照片」App 相簿列表 → 再下载第 2 批 → 检查相簿数量与名称大小写 | 文件出现在系统照片 App 自定义相簿 **`x download`（小写 x，一个空格）** 中；多次下载后名为 `x download` 的相簿**只有 1 个**，不重复创建 `x download 2` 之类相簿 | `IOSAlbumExporter`、`app_kv.ios_album_local_id` / §8.5.1、§11.3 |
| **AC-07** | 鸿蒙保存到 `X download`（原3(3)、D1） | 【真机】 | 鸿蒙真机首次触发下载完成导出（前台触发 DOWNLOAD 模式授权）→ 用系统「文件管理」App 进入 `Download/` → 检查子目录与文件；重启手机/杀进程后再次下载 | 文件位于 `Download/<应用包名>/X download/`（**大写 X**，含一个空格）内；首次授权后跨重启写入不再重复弹目录授权框；若 S2 真机验证系统禁止建子目录触发 D1 降级，则文件在 `Download/<包名>/` 且**下载页与设置第 8 项显示的路径文案与实际完全一致**（如实标明未在 `X download` 子目录） | Harmony `resolveTargetDirUri`、`StorageExporter` / §8.5.2 |
| **AC-08** | 视频点击拦截（原-播放器） | 【真机】 | 在推文卡片依次点击第 1、2 个视频的**画面中央、缩略图封面、网页自带播放按钮图标、自定义进度条附近**；在详情页同样测试 | 均拦截在 `window` capture 阶段：URL **不变成** `/status/<id>`（不进详情），网页 `<video>` 不开始正片播放、不出现 X 网页全屏播放器；进入原生第三方播放器，点第 2 个视频时 `items[index].mediaIndex == 2` 播第 2 个；点正文文字、`<time>`、头像、点赞/回复按钮仍正常跳转/交互不被误拦 | `media-hook.js`、`BridgeGateway` / §5.6、§9.2 |
| **AC-09** | 在线/离线播放与去 Referer（原-播放器） | 【契约】【真机】 | ① 未下载视频在线播放，用 Charles/mitmproxy/抓包或 `os_signpost`/请求日志检查发往 `video.twimg.com` 的请求头；② 手动在测试环境给请求注入 `Referer: https://x.com` 观察对照组；③ 把已下载完成的视频切飞行模式后点播放 | 正常播放请求**不带跨站 `Referer`**，CDN 返回 200/206 不报 403（对照组若带错误 Referer 可能 403，证明参数控制有效）；已下载视频在**飞行模式断网**下点击能从本地源正常起播第三方播放器 | `PlayerKit`、`TransferEngine`、VLC/CcPlayer headers / §2.1、§9.4–9.5 |
| **AC-10** | 播放器一键关闭不刷新（原-播放器） | 【真机】 | 列表下滑约 10 屏，记录 `window.__probeMarker`（JS 随机标记）、`webView` 实例地址、`location.href`、首屏 GraphQL 请求计数、`scrollY` → 打开视频播放器 → 在播放中点左上 ✕、再打开测试系统返回（含横屏态）→ 关闭后立即读取上述值 | 均一次动作直接关闭回列表：`__probeMarker` **完全不变**（证明页面未 reload）、WebView 实例指针不变、`location.href` 不变、首屏 GraphQL 请求增量 **0**、`abs(scrollY_after - scrollY_before) <= 2px`；无重新拉首屏 loading | `PlayerSession.closeOnce()`、`RouterCoordinator` / §9.6 |
| **AC-11** | 图片放大滑动（原-播放器） | 【单测】【真机】 | ① 点一条 4 图推文的**第 2 张图** → 左右滑动检查页码；② 点 1 图推文；③ 点 `mixed_1video_2img.html`（1 视频 + 2 图）里的图片并左右滑 | 打开初始即第 2 张（显示 `2/4` 或对应页码样式）；4 图从 1 滑到 4 边界后**不循环**（继续右滑停在第 4 张）；支持双指捏合放大缩小（1x–5x）；混合媒体只在 **2 张静态图**之间滑（序列长度 == 2，绝不出现视频页或黑屏页） | `ImageViewerKit`（P-10） / §10.1.1–10.1.3 |
| **AC-12** | 看图一键关闭（原-播放器） | 【真机】 | 打开图片查看器滑到第 3 张（或双指放大状态下），分别点左上 ✕、系统返回、iOS 侧滑返回（若支持）/ 下滑关闭手势 | 全部**一次直接关闭**回列表原位；底层 WebView 不刷新、`__probeMarker` 不变、`scrollY` 误差 ≤2px；关闭动作**不穿透触发**下层的推文跳转、点赞或图片二次打开（手势 `cancelsTouchesInView` / 模态拦截正确） | `ImageViewerKit`、`RouterCoordinator` / §10.1 |
| **AC-13** | 登录与自动登录（原3(1)-推文Tab，D7） | 【真机】 | 全新安装首次打开 → 点推文 Tab 引导登录 → 在 P-05 输入测试账号密码并完成邮箱验证码/2FA（如有）→ 成功进入首页；随后**杀进程冷启动 3 次**（含间隔 2 小时后一次），观察是否要求重新输密码 | 首次成功登录后展示 `https://x.com/home`（为你推荐/正在关注时间线）；杀进程冷启动能凭本地持久 Cookie 自动恢复会话进入已登录时间线（备份 Cookie 回填 + DataStore 持久化双通道），**不重复要求输入账号密码**；Cookie 备份在 Keychain/Asset Store 加密存储 | `SessionManager`、`CookieVault` / 第 4 章 |
| **AC-14** | 详情返回保活（原3(2)，D8） | 【真机】 | 首页向下滑动约 **20 屏**（记录当前屏幕顶部推文 ID 与 `scrollY`）→ 点击该推文进详情 → 分别用三种方式返回：① 原生顶栏返回按钮；② X 网页内左上角返回箭头；③ iOS 侧滑手势 / 鸿蒙系统侧滑返回手势 → 每次返回后读取列表与 URL | 三种返回方式均**不触发整页 reload**（`__probeMarker` 不变）、不重新拉取首屏 `HomeTimeline`（首屏请求增量为 0）；返回后仍停留在原列表位置（目标锚点可见，`abs(scrollY - 离开前 scrollY) <= 2px`，或视觉容差 2px 内） | `RouterCoordinator`、`WebContainerManager` / §3.3、§6.1 |
| **AC-15** | 切 Tab 与前后台保活（原3(2)） | 【真机】 | ① 推文下滑 15 屏、搜索输入关键词出结果并下滑 5 屏；② 在「推文 ↔ 下载 ↔ 设置 ↔ 搜索」之间反复切换 20 次；③ 切到系统其他 App 5 分钟后切回 → 检查两个 WebView 的内容、关键词与滚动位置 | 两个 WebView 实例**从未重建或 reload**，搜索框关键词、搜索结果 DOM 与两个页面的滚动偏移均保持（`scrollY` 误差 ≤2px，DOM 实例标记不变）；底栏切换原生响应 <150ms | `WebContainerManager` / §3.1、§6.1 L1 |
| **AC-16** | 冷启动快照恢复（原3(2)，D8） | 【真机】 | 浏览推文时间线到非顶部（如第 30 屏）并确保浏览过几页让快照录制落盘 → **杀掉 App 进程** → 重新冷启动 → 在首屏渲染后读取推文内容集合与锚点 → 静置 10 秒不动 | 冷启动在 **≤3s** 目标内先用本地快照恢复出离开时的列表内容与位置（锚点推文位于屏幕原位置，误差 ≤2px；显示轻量「已恢复上次浏览内容 · HH:mm」提示）；在手动点刷新前**不被网络最新首页自动替换**（前 10s 内不自动请求新首屏 GraphQL 替换当前列表） | `SnapshotStore`、`snapshot-hook.js` / 第 6 章 |
| **AC-17** | 手动一键刷新（原3(3)） | 【真机】 | ① 正常联网状态下滑 20 屏，点原生顶栏刷新按钮 → 等待完成；② 开启飞行模式（或 Mock 将首屏置为失败）下滑若干位置点刷新 → 观察界面 | 顶栏刷新按钮在任意滚动深度一键可点；正常刷新重新加载当前页并用新响应更新快照（根时间线页回顶部，详情页刷新当前详情）；断网/超时失败时 **18s 内**触发回滚，恢复原快照/原内容展示，**不出现白屏**并 Toast「刷新失败，已为你保留原内容」 | `ManualRefreshCoordinator`、`SnapshotStore` / §6.7 |
| **AC-18** | 去除 X 网页自带底栏（原3(4)/原4） | 【真机】 | 在推文页（含 forYou/following 顶部子 Tab 切换）、搜索 `explore` 页、搜索结果页（Top/Latest/Media 子 Tab）、通知页 P-07 分别截图并滚动到最后一条内容 | 四个页面均看不到 X 网页自带的底层导航 tab；App 原生 4 Tab 完好显示；X 顶部「为你推荐/正在关注」切换、搜索框及搜索结果子 Tab **全部保留且可正常点击**；最后一条推文能完整滚出不被原生底栏遮挡（底部留白 = 原生底栏高 + 安全区） | `css-guard.js` / §5.3 |
| **AC-19** | 搜索根页探索页（原4） | 【真机】 | ① 已登录状态点击底部「搜索」Tab；② 退出登录后（未登录状态）点击底部「搜索」Tab → 在引导登录页完成登录（中途也可测一次取消登录） | 已登录点搜索直接展示 `https://x.com/explore` 探索页且已隐藏 X 底栏；未登录点搜索触发 P-05 登录引导，登录成功后**直达 `x.com/explore`**（`loginTarget = .explore` 精确恢复）；取消登录则留在搜索未登录占位卡，不闪退不跳错页 | `SessionManager`、`loginTarget` / §4.3、§5.8 |
| **AC-20** | 下载页分段卡片切换（原5(1)） | 【真机】 | 准备正在下载若干条、已下载若干条 → 切到「已下载」勾选 2 项 → 切回「正在下载」 → 杀掉 App 重启再进下载页 | 顶部「正在下载 (N)」「已下载 (M)」分段可切换且数量与各自列表真实行数一致；**记忆上次停留分段**（重启 App 后仍停在上次选择的分段）；每次切换分段时**自动清空批量勾选**（批量模式取消勾选或勾选集合置空，防误删） | 下载页 ViewModel / §10.2.1 |
| **AC-21** | 正在下载字段完整（原5(2)） | 【真机】 | 构造排队中、下载中、已暂停、失败（注入 502）四种状态的卡片 → 逐项肉眼与 UI 无障碍树检查字段存在性 | 每张正在下载卡片同时可见：**缩略图、下载名称（含时间）、下载时间、已下载大小/总大小（如 `12.4 MB / 85.0 MB`）、进度条与百分比、暂停按钮、删除按钮**；暂停态按钮变为「继续」，失败态可点「重试」且显示可读错误原因；进度文字 500ms–1000ms 节流刷新不闪烁 | 下载页卡片 View / §8.2、§10.2.1 |
| **AC-22** | 暂停/继续/Range 续传（原5(2)） | 【单测】【契约】【真机】 | 使用 §15.3.2 `MockURLProtocol` 单测 + Mock Server `media_requests` 日志做真机下载中暂停与恢复；分别测正常 206 分支与忽略 Range 的 200 分支 | 暂停后本地 `.part` 已下载字节**完整保留**（不被清零）；点继续发出的请求 Header `Range: bytes=<本地已落盘字节>-` 起点正确；206 响应校验 `Content-Range` start 后追加写且总大小取分母；返回 **200 时自动截断覆盖**最终文件哈希与源完全一致，不出现拼接损坏无法播放 | `TransferEngine` / §8.4.1 |
| **AC-23** | 批量操作二次确认（原5(3)，O2） | 【单测】【真机】 | 在「正在下载」进入批量管理，分别勾选混合状态任务（如下载中 2 个、已暂停 1 个、失败 1 个），依次触发「批量暂停」「批量下载」「批量删除」：每个弹窗先点「取消」，再重新触发点「确认」；另测**单条删除**也弹确认 | 四种操作（批量暂停/批量下载/批量删除/单条删除）**全部弹二次确认弹窗**；弹窗文案中「本次选中 N 项，其中 X 个将执行…，其余 Y 个跳过」与实际合法目标数完全一致（单测对 `BatchSummary` 纯函数穷举断言）；点「取消」后任务状态与记录**0 变化**；点「确认」后仅作用于合法目标状态并更新 UI | `DownloadScheduler`、`BatchSummary` / §8.2、§10.2.2 |
| **AC-24** | 批量下载不受开关限制（原5(3)，D6） | 【单测】【真机】 | 将「是否立即下载」设为 **OFF**；准备若干 `paused`（含 `autoStartOff` 与 `user` 原因）和 `failed` 任务 → 全选后点「批量下载」并在确认弹窗点「确认」 | 所有选中且合法的未完成任务**立即开始或进入排队下载**（`status = queued`，`pauseReason` 清空），绝不因为开关 OFF 而停留在暂停态；超出并发上限（默认 2）的任务在槽位空出后依次自动接续下载 | `DownloadScheduler.resumeManual` / §8.3.1–8.3.2 |
| **AC-25** | 完成迁移时机（原5(4)） | 【契约】【真机】 | 用 Mock 限速或慢速大文件下载至 100%，并在导出前人为制造权限拦截（iOS 在系统设置里先关闭照片权限/鸿蒙使目录 URI 授权失效）→ 观察任务是否进入「已下载」→ 然后恢复权限点「授权并保存」完成导出 → 观察迁移与网络字节 | 仅字节下载 100% 但**未成功导出**到目标位置时，任务**仍留在「正在下载」**（显示 `saving` 或 `pendingAuth`「待保存授权」/保存失败可重试）；恢复权限点击保存后**直接从沙箱 `.part` 导出，网络下载字节增量为 0**；导出成功并拿到 `destRef` 那一刻，DB 事务提交 → 卡片从「正在下载」消失、出现在「已下载」并带准确完成时间（当前不在下载页时按设置轻提示） | `StorageExporter`、`completeExportTransaction` / §8.1、§8.5、§11.4 |
| **AC-26** | 已下载展示与播放（原5(5)） | 【真机】 | 查看「已下载」卡片字段；点击视频（本地播放）→ 退出播放器（横屏或竖屏状态）→ 点击单条删除并确认/取消 | 已下载卡片完整显示缩略图、名称、完成时间、文件大小、删除入口；点击视频用第三方播放器（MobileVLCKit / CcPlayer+Ijk）播放**本地文件**（断网可播，尺寸为横版则自动横屏），关闭后列表不刷新且 `lastPlayPositionMs` 正确记忆；点删除弹二次确认 | 下载页已下载 ViewModel、`PlayerKit` / §9.5、§10.2 |
| **AC-27** | 删除外部原文件一致性 | 【真机】 | 场景 1：删除已下载视频并**勾选**「同时删除原文件」→ 弹出系统照片删除确认时**点「取消」**。场景 2：同样勾选后系统弹窗点「删除」。场景 3：删除时**不勾选**删除原文件 | 场景 1：系统取消后 App 记录**保留**，UI 提示已取消，相册原文件仍在。场景 2：外部原文件从相册 `x download` 移除，App 记录同步删除。场景 3：App 记录移除，但相册/公共目录里的原文件**依然完整存在**；全程不崩溃 | `StorageExporter.delete` / §8.5、§11.4.3 |
| **AC-28** | 设置通知入口（原6(1)） | 【真机】 | 打开设置 Tab 查看列表第一项；在已登录和未登录两种状态下点击「X 通知」→ 登录成功后进入通知页 → 在通知里点某条推文进详情 → 按返回 → 再按原生返回回设置 | 设置列表**第一项就是「X 通知」**（铃铛图标 + 标题，无伪造红点）；已登录直达 `https://x.com/notifications` 且隐藏 X 底栏；未登录先走 P-05 登录、成功后直达通知页；通知内详情用 `goBack` 保活返回通知列表，回设置时设置页滚动位置不变 | 设置页 View、`RouterCoordinator` / §4.3、§10.3 |
| **AC-29** | 立即下载默认与边界（原6(2)，D6） | 【单测】【真机】 | 全新安装（清除 App 数据）查看设置开关；开关 OFF 时入队 2 个新任务 → 不切开关点「继续」其中 1 个 → 切换开关 OFF→ON→OFF 多次，观察所有旧任务状态 | 全新安装默认 **OFF**；OFF 时新任务一律以 `paused`（`pauseReason = autoStartOff`）入队不偷跑网速；运行期反复切换开关，已存在的下载中/暂停中任务状态**一个都不变**（setter 零副作用，单测断言前后 DB 快照完全一致）；手动「继续」永远生效 | `SettingsStore`、`DownloadScheduler` / §8.3.1、§10.3 |
| **AC-30** | 错误兼容与上游限流 | 【单测】【契约】【真机】 | ① 用 Mock 分别返回：`400 invalid_url`、`400 quality_not_found`、`400 media_not_found`、`422 no_video`、FastAPI 格式 `422 {"detail":[...]}`、`401 {"error":{"code":"unauthorized"}}`、`502 upstream_error`、`500 tvd_error`、非 JSON 的 `429` HTML 页与断网超时；② 连续快速点击 10 条不同视频下载 + 对同一 URL 并发点 3 次 | 全部响应**零闪退**、JSON 解析不抛未捕获异常，每种情况展示符合 §7.7 矩阵的用户可读文案与重试按钮；带 `media_not_found` 字段名识别正确；读 Mock `parse_calls` 断言真实上游回源解析请求相邻启动间隔 **≥ 1000ms**（命中本地 4 分钟缓存的请求不发网络，若连本地缓存也强制请求同样过限流器）、同 URL 在途**合并为 1 个网络请求** | `ParseClient`、`ParseRateLimiter` / §7.3、§7.7 |
| **AC-31** | 外链与下载安全、退出保留 | 【契约】【真机】 | ① 在业务容器打开一个非 X 外链进 P-08（或本地搭一个 `http://局域网IP:18080/evil.html` 外部网页测试页，尝试 JS 调用 `window.webkit.messageHandlers.xdlBridge.postMessage(...)` 与 `window.xdlBridge` 调 `media.downloadTapped` 及任意伪造方法名删除任务）；② 在 X 页 iframe 内尝试调用桥；③ 已登录且有已下载文件时执行退出登录（M-04 确认） | 外部网页容器 **物理上无桥 handler 或桥调用返回拒绝**，无任何下载弹窗、无任何任务被删除/新增；iframe 子 frame 调用被拒绝并记 `bridge.security_reject`；退出登录后快照目录与 Cookie 已物理清除、重新进推文要求登录，但**已下载到相册/目录的文件与「已下载」列表记录 100% 完整保留** | `BridgeGateway`、P-08 隔离配置、`SessionManager.logout` / §5.7.3、§13.2–13.3 |
| **AC-32** | 手动刷新不受快照劫持（原3B(3)） | 【单测】【真机】 | 在冷启动快照回放状态（列表是旧快照内容）下点顶栏「手动刷新」，观察发出的 `HomeTimeline` 网络请求与服务端返回 | 手动刷新触发后**立即关闭快照回放开关**（`setSnapshotReplay(false, ctx)`），发出的首屏请求**真实到达网络层**（抓包或 Mock/网络计数可见请求发出且未被 `X-XDL-Snapshot: 1` 本地 Response 替代）；成功返回后新数据替换旧快照并更新锚点；失败则按 AC-17 回滚到备份快照 | `ManualRefreshCoordinator`、`snapshot-hook.js` / §6.7 |
| **AC-33** | O5 文件名含时间（O5） | 【单测】【真机】 | 1) 同一批次选 1 个视频、1 个视频+多张图、2 个视频+2 张图分别入队；2) 固定 `Date` 测试时钟断言字符串；3) 任务暂停后续传、失败后重试，检查文件名是否变化；4) 连续下载两条同名同质量视频到鸿蒙同一目标目录 | 所有任务「下载名称」与落盘文件名**均含 `yyyyMMdd_HHmmss`**（如 `twitter_2079276059250270240_1920x1080_20261225_194530.mp4`、多图 `..._img2_orig_20261225_194530.png`）；**同一批次共享同一个时间字符串**且编号后缀规则严格符合 PRD §6.6；暂停/续传/重试全程文件名**不变**（除了导出遇同名按规则加 `_1` 并同步 `fileName`）；目标位置已有同名文件时自动加 `_1`、`_2` 绝不覆盖旧文件 | `FileNamer`、导出器命名冲突处理 / §7.5、§8.5 |
| **AC-34** | O1 个人侧载与签名展示（O1） | 【真机】 | ① 免费 Apple ID 签名 iOS 16+ 真机（开启开发者模式）安装并运行；② 设置页第 15 项核对签名到期日，并用构造测试的 `mobileprovision`（过期日为 2 天后与 10 天后）单测/注入验证提醒逻辑；③ 用同一 Apple ID 同一 Bundle ID 重签覆盖安装（AltStore/SideStore 或 Xcode，不卸载）；④ 在开发者设置填写局域网 Mock `http://192.168.x.x:18080` 点检测并发起解析 | 侧载包可正常安装运行；设置页正确显示 `ExpirationDate` 对应日期（格式 `YYYY-MM-DD`），到期前 **3 天**出现黄色续签提醒与说明弹层（不足 3 天和已过期也显示，10 天后则不显示）；覆盖重签后 **登录 Cookie 免重新登录、下载记录与已下载文件完整保留**（测试证明未丢 Keychain/DB）；开发者设置填局域网 Base URL 点「检测」在 1–5s 内显示在线毫秒数，保存后真实联通 `/api/parse` | 签名解析、`SettingsView`、ATS 配置 / §10.3、§16.2–16.3 |
| **AC-35** | O4 两个增强按钮【P1】（O4） | 【真机】 | （交付 P1 时执行）打开 3 视频推文播放器查看顶部/控制区「视频 x / N」与「上一个/下一个视频」；打开 4 图推文图片查看器，滑到第 2 张点右上「下载当前原图」；分别在 `autoDownload` ON/OFF 下测试该按钮 | 多视频播放器正确显示 `视频 x / N`（非 3 视频时按 PRD §8.3 显示规则执行），点切换只换播放源并更新页码，底层 WebView 列表不动；图片查看器点「下载当前原图」**只把当前这一页原图入队 1 个任务**（遵守 D6 `autoDownload` 开关决定开始还是暂停），入队后查看器**不关闭**、**页码不变**（仍在第 2 张）、底层推文列表**不刷新**；若该媒体已在队列中则去重并轻提示「已在下载队列中」 | `PlayerKit`（O4）、`ImageViewerKit`（O4） / §9.3、§10.1 |
| **AC-36** | O6 强制第三方播放器（O6） | 【真机】 | 在**全部 6 类入口**逐一点击视频：① 首页时间线；② 推文详情页（含回复中的视频）；③ 搜索结果 / 探索页；④ 通知页 P-07 中的推文视频；⑤ 纯文字外层引用推文里的「引用视频」；⑥ 「已下载」里的本地视频（以及 MP4 动图 `kind=gif` 若归入视频播放）；每个页面均尝试点击网页播放器区域与控制条 | 6 类入口**全部**进入 **MobileVLCKit（iOS）/ CcPlayer+Ijk（鸿蒙）** 原生播放器界面，底部或副标题位置**可见第三方引擎标识**（与原型 `.player-engine-pill` 对应的线上标识文案）；全程（含打开前后）**绝不出现**网页 `<video>` 原生控制条、X 网页内联全屏播放器、浏览器 `requestFullscreen` 弹层（`media.fullscreenBlocked` 桥日志可佐证拦截次数）；播放器打开期间网页视频 `play()` 被 `__xdlNativePlayerActive` 拦截 | `media-hook.js`、`PlayerKit` / §5.6、§9.1–9.5 |
| **AC-37** | O6 按尺寸自动横竖屏（O6） | 【单测】【真机】 | 准备 4 类已知尺寸素材（用真实 MP4 或解析结果）：A `1920×1080` 横版、B `1080×1920` 竖版、C `720×720` 方形、D 多视频推文（机位 1 竖 `1080×1920`、机位 2 横 `1920×1080`、机位 3 竖）→ 逐条执行：① 分别点开 A/B/C 观察自动方向；② 打开 D 从机位 1 手动切成横屏后再切到机位 2、再切回机位 1，观察方向与手动标记；③ 打开 A 自动横屏后点手动切竖屏再切回横屏（或关掉重开），验证手动覆盖当次有效、重开恢复自动；④ 在**横屏播放态**分别按系统返回手势/按键（或 XCUITest 触发返回）与点左上 ✕ | ① A 自动横屏全屏、B 自动竖屏全屏、C 方形默认竖屏（判定误差 0）；② D 初始机位 1 自动竖屏，手动覆盖不污染切机位——切到机位 2 清空手动覆盖并自动转**横屏**，切回机位 1 自动回**竖屏**；③ 手动按钮覆盖**仅当次会话有效**，重新打开该视频恢复按宽高自动判定；④ 横屏态按一次系统返回或点一次 ✕ **一次动作直接关闭整个播放器并恢复竖屏列表**，**不存在「先退成竖屏播放器再按一次才关」的中间态**，关闭后 `scrollY` 误差 **≤2px**、无 reload（与 AC-10 同断言） | `PlayerOrientationPolicy`、`PlayerSession.closeOnce()`、方向控制器 / §3.4、§9.3、§9.6 |

> **AC 执行覆盖率核对**：上表从 **AC-01 连续编号到 AC-37 共 37 条**，与 PRD §14（含第 807–808 行 AC-36、AC-37）一一对应，无跳号、无遗漏。验收报告模板直接以本表 37 行为骨架，每条记录：测试设备型号、系统版本、执行人、日期、结果（Pass/Fail/Blocked）、证据附件链接（录屏/抓包截图/`__test/calls` 导出 JSON）。

### 15.5 真机专项回归矩阵（发版前必跑）

| 维度 | iOS 侧载包测试矩阵 | HarmonyOS NEXT 测试矩阵 |
| --- | --- | --- |
| 系统版本覆盖 | 至少 2 台真机：最低支持线 **iOS 16.x** 真机 1 台（验证 `requestGeometryUpdate`、`WKScriptMessageHandlerWithReply` 与开发者模式）+ 主流新版（iOS 17 / 18 较新小版本）1 台 | 至少 2 台真机：API 12 基线机型（如 Mate 60 / Mate 60 Pro 系列 HarmonyOS 4.x 升 NEXT 后的 HarmonyOS 5.0.0 对应 API 12 环境）+ 更新版本 HarmonyOS（API 13/14+ 向下兼容）机型 1 台；确认不含鸿蒙 4.x 安卓包逻辑 |
| 设备屏幕形态 | 刘海屏 + 带 Home Indicator 机型（安全区）；小屏 iPhone SE/13 mini（若有，验证弹窗按钮不溢出）与大屏 Pro Max；支持打开「竖排方向锁定」后测试 O6 横屏能否正常进入与退出 | 直板全面屏（挖孔避让、手势导航条安全区）；如手头有折叠屏，折叠态外屏与展开态内屏各测一次方向切换与弹窗布局（不支持的内屏自由窗口尺寸按手机竖屏策略锁定说明） |
| 系统状态与权限 | 开启系统「竖排锁定」测试横屏；低电量模式开启后跑下载与播放；深色/浅色主题切换后检查底栏、顶栏、M-01、M-02 确认框对比度；相册权限设为「完全访问」与「受限/添加照片（Add Only）」对比（Add Only 下按 §8.5 引导升级 `readWrite` 或走导出降级说明，不闪退）；锁屏 5 分钟期间退后台任务恢复 | 深色/浅色模式切换；文件管理 App 检查 `Download/<包名>/X download` 可见性与「系统相册默认看不到公共目录下载文件」说明是否已在设置第 8 项告知用户；系统权限弹窗拒绝后再进入引导恢复 |
| 中断与破坏场景 | 播放中来电（或模拟电话中断音频 Session 通知）、耳机拔插/蓝牙断连、闹钟响铃；下载中途锁屏、切后台 10 分钟、杀 App 进程 50 次随机暴力测试（`pkill` 时机随机落在下载中/导出中/写快照分片中） | 播放中来电/短信横幅打断、切后台被系统回收渲染进程（开发者选项模拟后台进程限制或内存压力测试工具）、`hdc shell aa force-stop <bundle>` 强杀 50 次后对账无损坏文件 |
| 网络环境 | 公司/家庭 Wi-Fi、5G 蜂窝、Wi-Fi 助手（Wi-Fi 差自动切蜂窝）开启、弱网限速（Network Link Conditioner 3G/丢包 10% 档）、飞行模式往返；后端填局域网 IP 在跨网段下健康检查应明确报「连接失败」而非卡死 | Wi-Fi / 移动数据切换（`wifiOnly` 开/关各测）、弱网限速（DevEco 网络模拟或路由器限速）、后端填局域网 IP 明文调试与公网 HTTPS 域名切换 |

---

## 16. 构建、个人侧载签名续期与部署运维（O1）

### 16.1 工具链与第三方依赖版本基线

| 端 / 项 | 版本与工具要求 | 依赖集成方式与锁定原则 |
| --- | --- | --- |
| iOS 开发工具链 | macOS（Apple Silicon / Intel 均可）、Xcode 16 及以上（安装对应 iOS SDK）；**工程 `IPHONEOS_DEPLOYMENT_TARGET = 16.0`** | 若未来升级 Xcode 版本发现其支持的最低部署目标高于 iOS 16.0（如某些新版 Xcode 提高最低部署线），需保留一个支持 iOS 16 部署目标的 Xcode 版本打包，或回产品与用户对齐最低系统版本（当前 O1 明确 **iOS 16.0**） |
| iOS 语言与 UI | Swift 5.9+（开启 Swift 5 语言模式避免 Swift 6 严格并发模式对早期代码大面积报错，新项目可在模块边界逐步开启严格并发）；SwiftUI 负责下载页/设置页/弹窗，UIKit 负责 `WKWebView` 容器桥接、`PlayerViewController` 与 `ImageViewerViewController`（精细手势仲裁需要） | 尽量减少第三方依赖：持久层直接用系统 `libsqlite3` 或可选 `GRDB.swift`（MIT）；**网络层用系统 `URLSession` 自封装**（不引 Alamofire，便于精确控制 Cookie 隔离、Header 与 Range 回调） |
| MobileVLCKit（iOS 播放器） | **CocoaPods 集成 VideoLAN 官方源** `pod 'MobileVLCKit'`（锁定具体稳定版本到 `Podfile.lock`，如 `3.6.x` 系列，以集成时 VideoLAN trunk 官方稳定版为准）；不使用来源不明的第三方重打包 `.a` 静态包 | 每次 `pod update` 升级 MobileVLCKit 后必跑 S3 与 AC-09/36/37 回归；保留 `Pods/MobileVLCKit/LICENSE` 到 `shared/licenses/` |
| HarmonyOS 开发工具链 | DevEco Studio 5.0+（支持 HarmonyOS NEXT / HarmonyOS 5.0 API 12 SDK）；Stage 模型；`compileSdkVersion` 与 `compatibleSdkVersion` 设 **12**（或按团队当前 DevEco 支持填写 API 12 对应版本号，`compatibleSdkVersion` 不低于 12） | ArkTS 语言（开启严格模式检查 `arkts-no-any-unknown` 等工程规范，业务核心模型避免 `any`）；网络用 `@ohos.net.http` 自封装；持久层 `@ohos.data.relationalStore`；安全存储 `@ohos.security.asset` |
| `@seagazer/ccplayer` + Ijk（鸿蒙播放器） | 通过 ohpm 安装 `@seagazer/ccplayer` 与其对应 Ijk 插件包（在 S3 预研时核对 ohpm 仓库当前可用版本号、配套 Ijk 插件版本与支持的 API 版本，锁定在 `oh-package.json5` / `oh-package-lock.json5`） | S3 预研产出《CcPlayer+Ijk 集成参数备忘》：自定义 headers 设置方法、`XComponent` surface 绑定/释放时序、本地 URI / fd 播放方式、尺寸变化回调 API 名——全部以实测可运行的版本为准归档 |

### 16.2 iOS `Info.plist` 权限、ATS 与方向配置全表

**配置原则**：最小权限、不开全局明文、只为播放器临时开放横屏方向、**不声明后台音频播放权限**（防止关掉播放器后网页在后台偷放声音）。

| `Info.plist` Key | 建议值 | 用途与工程注意事项 |
| --- | --- | --- |
| `CFBundleDisplayName` | 示例 `XDL 浏览器`（个人可自定中文名，**避免直接叫「X」或模仿官方图标**） | 桌面图标下方名称 |
| `CFBundleIdentifier` | 固定值，例如 `com.<你的专属后缀>.xdlbrowser` | **从首次安装起终身固定不变**（覆盖续签保住 Keychain/沙箱数据的前提，见 §16.3） |
| `NSPhotoLibraryUsageDescription` | 「需要读取相册权限以查找并维护 `x download` 相簿、播放已下载视频与管理已保存文件。」 | **必须配置**！代码申请的是 `PHAccessLevel.readWrite`，iOS 系统强制要求存在此 key，缺失会直接闪退（`NSInternalInconsistencyException` / TCC crash） |
| `NSPhotoLibraryAddUsageDescription` | 「需要向照片图库添加已下载的图片和视频到 `x download` 相簿。」 | 兼容保留声明；代码**不要**只请求 `.addOnly`（因为 `.addOnly` 无法枚举自建相簿列表判断是否已存在、也无法取 `PHAsset` 记录 `localIdentifier` 做本地播放与删除一致性，见 §8.5.1） |
| `NSLocalNetworkUsageDescription` | 「用于连接你家庭局域网内自己部署的解析服务进行联调。」 | iOS 14+ 访问局域网 IP（Bonjour/组播之外直接 TCP 访问私网 IP 在部分系统版本触发本地网络权限弹窗）时显示该说明 |
| `NSAppTransportSecurity` | 字典：`NSAllowsLocalNetworking = YES`、`NSAllowsArbitraryLoads` **不写或设为 `NO`** | **红线**：`NSAllowsLocalNetworking=YES` 只放行 RFC1918 局域网地址与本机回环，公网 HTTP 依然会被 ATS 拦截；公网后端必须 HTTPS |
| `UISupportedInterfaceOrientations` | 数组只含 `UIInterfaceOrientationPortrait` | 全局静态默认只声明竖屏；播放器动态横屏靠 AppDelegate 返回掩码 + `windowScene.requestGeometryUpdate`（§3.4），**不靠把全局静态声明改成横竖都支持**（否则 Safari 式横屏残影或图片查看器跟着乱转） |
| `UISupportedInterfaceOrientations~ipad` | 若兼容 iPad 安装，同样只写 `UIInterfaceOrientationPortrait`（配 `UIRequiresFullScreen` 按需在工程勾选） | 保证 iPad 若安装默认竖屏；主测试目标为手机 |
| `UIBackgroundModes` | **不添加**（尤其不添加 `audio`、`fetch`） | 前台视频播放不需要后台音频权限；退后台网络下载按 §14.5.1 优雅暂停，导出阶段用临时 `beginBackgroundTask` 无需 `UIBackgroundModes` |
| `UIUserInterfaceStyle` | 不强制写死（默认跟随系统，App 内按 PRD §11.2 `theme` 设置与 PRD §13 深色/浅色适配要求用 `overrideUserInterfaceStyle` 控制） | 原生界面深浅色适配与 X 网页底色协调 |

可直接放进 `Info.plist` 校验过的 XML 核心片段（完整文件还需保留 `CFBundleExecutable`、`CFBundlePackageType`、`CFBundleShortVersionString`、`CFBundleVersion` 等 Xcode 自动生成的标准键）：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDisplayName</key>
	<string>XDL 浏览器</string>
	<key>CFBundleIdentifier</key>
	<string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
	<key>CFBundleShortVersionString</key>
	<string>$(MARKETING_VERSION)</string>
	<key>CFBundleVersion</key>
	<string>$(CURRENT_PROJECT_VERSION)</string>
	<key>NSPhotoLibraryUsageDescription</key>
	<string>需要读取相册权限以查找并维护 x download 相簿、播放已下载视频与管理已保存文件。</string>
	<key>NSPhotoLibraryAddUsageDescription</key>
	<string>需要向照片图库添加已下载的图片和视频到 x download 相簿。</string>
	<key>NSLocalNetworkUsageDescription</key>
	<string>用于连接你家庭局域网内自己部署的解析服务进行联调。</string>
	<key>NSAppTransportSecurity</key>
	<dict>
		<key>NSAllowsLocalNetworking</key>
		<true/>
	</dict>
	<key>UISupportedInterfaceOrientations</key>
	<array>
		<string>UIInterfaceOrientationPortrait</string>
	</array>
</dict>
</plist>
```

**AppDelegate 动态方向配合代码（对齐 §3.4 `PlayerOrientationGate`）**：

```swift
final class PlayerOrientationGate {
    static let shared = PlayerOrientationGate()
    var allowsLandscape: Bool = false   // 只有第三方播放器会话中才可能为 true；closeOnce Step 4 必先置回 false
}

// 在 UIApplicationDelegate（或 SceneDelegate 对应 WindowScene 体系配合 UIApplicationDelegate 回调）中：
extension AppDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        // 只有播放器窗口/模态在展示且允许横屏时才放行 landscape；根列表恒为 portrait
        return PlayerOrientationGate.shared.allowsLandscape ? [.portrait, .landscape] : [.portrait]
    }
}
```
> **iOS 16 方向切换实测要点**：`PlayerViewController` 覆写 `supportedInterfaceOrientations` 返回 `.allButUpsideDown`（当 `allowsLandscape` 为 true 时）或 `.portrait`，并调用 `windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))` 后紧跟 `setNeedsUpdateOfSupportedInterfaceOrientations()`。若用户在控制中心开了「竖排方向锁定」，部分 iOS 16 小版本对非全屏 VC 的 geometryUpdate 有限制——因此播放器 VC **必须 `modalPresentationStyle = .fullScreen`**（§3.4 表格已明确），并在 S3 预研中专门开着「竖排方向锁定」测试一遍横竖切换。

### 16.3 iOS 个人签名机制与覆盖续签 SOP（O1）

#### 16.3.1 免费 Apple ID 与付费开发者账号差异

| 对比项 | 免费 Apple ID（Personal Team 个人签名） | 付费 Apple Developer Program（$99/年，个人开发者账号） |
| --- | --- | --- |
| 描述文件有效期（`ExpirationDate`） | **约 7 天**（每次重签顺延） | **最长 1 年**（以 `embedded.mobileprovision` 的 `ExpirationDate` 实际值为准，设置页如实显示，不硬编码 7 天或 365 天） |
| 单台设备同时侧载 App 数上限 | 免费签名最多同时运行 **3 个**侧载 App | 不受免费 3 个限制（Development 设备数按账号每年 100 台额度管理） |
| App ID / 扩展额度 | 免费账号每 7 天最多注册 **10 个 App ID**，且**每个 App Extension（Widget、分享扩展等）都要单独占用一个 App ID**！ | 额度宽裕 |
| 对本项目的工程结论 | **本项目零 App Extension**（不做小组件、不做分享扩展、不做通知服务扩展——本地通知是 App 本体直接发 `UNUserNotificationCenter` 本地通知，不需要推送证书也不占 App ID）→ 只占 **1 个主 App ID**、只算 **1 个侧载 App 名额**，7 天续签成本最低！ | 省心首选：若用户有付费开发者账号，优先用付费账号签名，一年只需覆盖续签一两次 |
| 开启开发者模式 | iOS 16+ 需在「设置 → 隐私与安全性 → 开发者模式」开启并重启设备（Xcode 或侧载工具安装后引导开启） | 同样需要开启开发者模式（真机运行调试/Ad-hoc 安装规则一致） |

#### 16.3.2 覆盖续签黄金三原则（每次续签前必读）

1. **绝不先卸载 App、绝不点「删除 App」**：卸载会清空应用沙箱（SQLite 下载记录、未导出 `.part` 文件、Cookie 备份）与设备级 Keychain 绑定项（`ThisDeviceOnly` 项随 App 卸载删除）——虽然已导出到系统照片 `x download` 相簿的文件还在相册里，但未导出任务和记录全没了。设置页提醒文案必须原样突出「**请用相同 Bundle ID 覆盖重签，切勿先卸载 App**」（PRD §10.1 第 15 项定稿文案）。
2. **始终使用同一个 Apple ID（同一个 Team ID）+ 同一个 Bundle ID**：
   - iOS 覆盖安装机制要求新包的签名 Team ID 与设备上已安装 App 的签名 Team ID **一致**才能保留数据覆盖。如果这次用 A 的 Apple ID 装、下次换成 B 的 Apple ID 签，iOS 会报签名冲突要求先删除旧 App → 丢数据！
   - 同样，`Product Bundle Identifier` 在 Xcode / 侧载工具里一旦选定（例如 AltStore 默认会用自己的前缀拼接或原样保留 Bundle ID，注意 AltStore 免费账号有时会改写 Bundle ID 为 `你的前缀.BundleID` 格式）——**如果发现 AltStore 改写了 Bundle ID，必须在 AltStore 设置里固定自定义 Bundle ID（或后续每次都保持它改写后的同一个结果）**，确保新包与手机现有包字符串**逐字符相等**（可在设备「设置 → 通用 → VPN与设备管理」或侧载工具「My Apps」里查看当前已安装包的 Bundle ID 核对）。
3. **覆盖完成后当场验证三件事**：打开 App → ① 推文 Tab 仍免密登录（Keychain 与 DataStore 保留）；② 下载页「已下载」记录完整且点击能播本地文件；③ 设置第 15 项显示的「签名有效期至 YYYY-MM-DD」已经更新为新的未来日期（免费号应顺延约 7 天），且 App 内重新排程了到期提醒。

#### 16.3.3 三种常用工具的具体操作 SOP

| 方式 | 适用场景与前置条件 | 详细操作步骤 | 常见坑与解决 |
| --- | --- | --- | --- |
| **SideStore（推荐无线自续签，无需电脑常驻）** | 免费/付费 Apple ID；初次需电脑安装一次 SideStore；开启系统「开发者模式」；保持 SideStore 自带的 **LocalDevVPN**（或对应内置 VPN 配置）开启以提供本地 loopback 签名网络环境 | 1. 首次在电脑用 SideStore 安装工具侧载 SideStore 本体到手机（此后 SideStore 自身也要在 7 天内续签）。<br/>2. 把打包好的 `XMediaDownloader.ipa` 通过 AirDrop 发到手机 → 分享选「在 SideStore 中打开」，或在 SideStore「My Apps」点 `+` 选择该 `.ipa`。<br/>3. **若设备已有旧版**：在弹出的提示中选择「覆盖/更新（Update / Overwrite）」而非删除重装。<br/>4. 后续每 5–6 天打开 SideStore → **My Apps** → 找到本 App 点击左侧「到期天数 / Expired in X days」→ 点 **Refresh**（或开启 SideStore 的自动后台刷新，定期打开一次 App 让它触发刷新） | 刷新失败报 `Unable to launch ... AltServer` / 网络错误：确认 **LocalDevVPN 已连接**、手机与互联网可达 Apple 开发者服务（Apple ID 双重认证可能需在设置里重新登录一次 SideStore 账号）；不要为省事卸载重装 |
| **AltStore（经典方案，配合电脑 AltServer 自动续签最稳）** | 手机与安装 AltServer 的电脑处于**同一 Wi-Fi**（且电脑 AltServer 在运行）可无线自动续签；或用数据线连电脑刷新 | 1. 电脑端运行 AltServer → 给手机安装 AltStore（首次用同一 Apple ID 登录）。<br/>2. AltStore「Settings → Advanced」里核对签名 Apple ID 固定；若 AltStore 自动给 Bundle ID 加了前缀，固定使用同一个结果不再改。<br/>3. 通过 AirDrop 分享 `.ipa` 到 AltStore 安装（覆盖旧版直接弹更新），或直接在 AltStore「My Apps」下拉刷新让它用已缓存的原包重签（注意：用缓存重签适用于未改代码只续期；**如果代码更新了必须导入新 `.ipa` 覆盖安装**）。<br/>4. 开 AltServer 常驻电脑 + 同一 Wi-Fi 时 AltStore 会尝试在后台自动续签，但仍建议在到期前 3 天收到本 App 提醒时手动打开 AltStore 下拉检查一次「7 天」已重置 | 免费 Apple ID 在 AltStore 里最多 3 个 active App：如果手机里已有其他 2 个侧载工具占了名额导致本 App 刷新失败，先手动 deactivate 一个暂时不用的其他侧载 App（不是本 App），腾出名额再 Refresh 本 App |
| **Xcode 直接数据线覆盖（开发者手头最可靠兜底）** | 有一台 Mac 安装了 Xcode、数据线、同一个 Apple ID 已登录 Xcode | 1. 在 Xcode 打开工程，`Signing & Capabilities` 勾选 **Automatically manage signing**，Team 选**第一次安装时用的同一个 Apple ID 的 Personal Team**，Bundle Identifier 填**设备上现有的同一个 Bundle ID**。<br/>2. 手机数据线连 Mac 解锁并信任 → Xcode 顶部选中该真机 → 直接点 **Run（▶️）**（或 Product → Build 生成 `.app` 后用 Devices and Simulators 窗口 `+` 安装）。<br/>3. Xcode 直接把新构建覆盖安装到设备，保留沙箱与 Keychain；安装完看手机设置页到期日已更新 | 若报 `A bundle identifier ... is already in use by a different team` → 说明 Team 选错了（比如误选成了公司的付费 Team 而手机上是个人免费 Team）：切回原来的 Personal Team 重新 Run 即可，**不要去点删除 App**！若免费 Apple ID 的 App ID 7 天额度被其他新测试项目占满导致注册失败 → 等额度窗口重置或去掉不必要的测试扩展 target |

#### 16.3.4 App 内「到期提醒本地通知」闭环（不依赖推送服务器）

利用 `UNUserNotificationCenter` 本地通知（个人侧载完全可用，无需 APNs 证书）：
1. 首次启动或设置页展示第 15 项时，请求 `.alert` 本地通知权限（用户拒绝也仍在 App 内显示黄色横幅提醒）。
2. 每次读取 `ExpirationDate`（记为 `E`）后：先 `removePendingNotificationRequests(withIdentifiers: ["signing_expire_3d", "signing_expire_1d"])` 清掉旧排程 → 计算提醒时刻：
   - `T1 = E - 3天`（若 `T1` 早于当前时间，则安排 **1 小时内**立即发一次提醒，前提是当前还没过期）；
   - `T2 = E - 1天`（若 `T2` 早于当前时间且当前未过期，安排次日早上 9:00 或 2 小时后补提醒一次）；
   - `T3`：若当前已过期无法打开 App，本地通知自然来不及发——这正是为什么要提前 3 天提醒并在每次启动都重新校准！
3. 通知 `body` 写：「你的侧载签名将于 M月d日 到期，请用相同 Bundle ID 覆盖重签，切勿先卸载 App。」点击通知打开 App 直达设置 Tab（`userInfo: ["route": "settings_signing"]`，在 `RouterCoordinator` 中解析路由切到设置页）。

### 16.4 HarmonyOS NEXT 开发者调试签名与覆盖安装 SOP

#### 16.4.1 签名文件准备（两种方式二选一）

| 方式 | 适用人群 | 流程要点 |
| --- | --- | --- |
| **DevEco Studio 自动化签名（最省事）** | 个人开发者本机开发自装 | DevEco Studio 登录已实名认证的华为开发者账号 → **File → Project Structure → Project → Signing Configs** → 勾选 **Automatically generate signature**（自动签名）→ 确保测试手机通过 USB 连接且已登录同一华为账号或已开启 USB 调试（DevEco 会自动拉取调试证书并注册该设备 UDID 到调试 Profile）→ Apply/OK。`build-profile.json5` 会生成 `signingConfigs` 配置（含 `.p12`、`.cer`、`.p7b` 路径） |
| **手动申请调试证书与 Profile（固定长期复用，便于命令行打包）** | 希望固定签名文件分发给自己多台设备 / 用命令行 `hdc` 安装 | 1. DevEco 或 Keychain 工具生成密钥库 `.p12`（设置密码妥善保存）并导出 `.csr`。<br/>2. 登录 **AppGallery Connect** → 用户与访问 / 证书管理 → 新增**调试证书**（上传 CSR 得到 `.cer`）。<br/>3. 添加**调试设备**：在真机上开启「开发者选项 → USB 调试」并连电脑执行 `hdc shell bm get --udid` 拿到设备 **UDID**（64 位字符串），填入 AGC 调试设备列表。<br/>4. 在「应用/服务 → 应用签名/Profile 管理」创建 **调试（Debug）Profile**：选择应用包名（`bundleName`，例如 `com.example.xdlbrowser`，必须与 `AppScope/app.json5` 中完全一致）、选刚创建的调试证书、勾选包含上述 UDID 的调试设备 → 下载得到 `.p7b` 文件。<br/>5. 把 `.p12`、`.cer`、`.p7b` 放到工程的 `signature/`（或用户目录非仓库目录，**密码不要明文提交 Git**，可在 DevEco UI 里配置后只将结构保留在本地 `build-profile.json5`）并在 Project Structure 里手动指定 | 

> **调试 Profile 有效期**：华为调试证书/Profile 同样有有效期（通常与证书有效期绑定，远长于 iOS 免费 7 天，具体日期可在 AGC 证书管理页查看；若过期重新下载新 Profile 并用同一证书重签覆盖即可）。若将来调试设备重装系统导致 UDID 变化，需把新 UDID 加进 Profile 重新签发，或用 `hdc install -r` 覆盖前先确认签名链兼容。

#### 16.4.2 命令行构建、覆盖安装与数据保留验证

在 DevEco Studio 构建出已签名 HAP 包（菜单 **Build → Build Hap(s)/APP(s) → Build Hap(s)**，产物默认位于 `entry/build/default/outputs/default/entry-default-signed.hap`），或直接用命令行 `hvigorw assembleHap --mode module -p product=default --no-daemon`。

安装与覆盖安装（保留应用数据的关键参数是 **`-r`**）：
```bash
# 1. 查看连接设备
hdc list targets

# 2. 首次安装 / 同签名覆盖升级（-r = replace existing application，保留应用沙箱数据）
hdc install -r "entry/build/default/outputs/default/entry-default-signed.hap"

# 3. 启动 App 验证（bundleName 换成 app.json5 里的实际值）
hdc shell aa start -a EntryAbility -b com.example.xdlbrowser

# 4. 验证覆盖安装后数据保留：查看沙箱数据库是否仍在（debug 包可用）
hdc shell "ls -la /data/app/el2/100/base/com.example.xdlbrowser/rdb" 2>/dev/null || echo "按实际沙箱路径检查或直接在 App 设置页检查下载记录"
```

**签名不一致报错处理（最常见的覆盖安装失败原因）**：
- 若执行 `hdc install -r` 报 `code:9568322`（signature verification failed）或 `code:9568344`（install parse profile error / 证书指纹不一致）→ 说明手机上现有 App 是用**另一份 `.p12` 证书**签的（例如之前在别的 Mac 上自动签名过，证书文件不同，即便登录同一个华为账号也可能生成了不同的调试证书）。
- **正确处理顺序**：
  1. 优先找回并改用**原来签名的同一份 `.p12` 证书 + 同一 `bundleName`** 重新签名打包，再 `hdc install -r`（保留数据）。
  2. 若原 `.p12` 已彻底丢失无法找回：此时 iOS/鸿蒙安全机制都不允许跨密钥直接覆盖（强制覆盖会破坏沙箱加密密钥归属）。只能在卸载前**手动抢救能抢救的数据**：已导出到公共 `Download/<包名>/X download` 的文件**在公共目录里，卸载 App 不会删它们**！用电脑 `hdc file recv` 把重要文件备份到电脑（可选双保险），并在 App 还能打开时去设置页截图保存下载记录清单 → 然后才卸载旧包、安装新证书签的新包 → 用户手动重新登录 X（Cookie 没了）→ 已下载记录表清空但外部文件仍在文件管理目录可见（如实告知用户这是换证书导致的最后一次数据重置，此后固定用这份新 `.p12` 备份好，不再发生）。
- **工程备份纪律**：把最终固定使用的签名三件套（`.p12`、`.cer`、`.p7b`）与密码记录保存在个人密码管理器里，**项目换电脑也能用同一证书打包覆盖**，根除换机重签丢数据风险。

### 16.5 后端升级、备份与回滚 Runbook（无状态优势）

**后端架构的重要运维优势**：本后端 `twitter-video-api` **无数据库、无磁盘持久态**——解析缓存（`CACHE_TTL = 300s`）和上游会话（`SESSION_TTL = 1200s`）全部在内存里，用户下载任务与媒体文件都在手机上。因此后端升级/回滚**不存在数据库迁移兼容问题**，可随时安全回滚到旧镜像，重启最多损失几分钟的解析缓存（自动重新回源即可），用户已下载文件与任务进度完全不受影响！

**唯一需要持久备份的东西**：
- `deploy/tvd.env`（含 `TVD_API_KEY`）与域名 HTTPS 证书配置（`/etc/letsencrypt/`）；
- 当前线上运行的镜像 tag 号（部署记录写进运维日志或 `deploy/RELEASES.md`）；
- 定制过的源码分支 commit hash（`client.py`、`main.py` 改动提交 Git，不要直接在生产服务器上手改代码不留记录）。

**标准升级流程（预计停机 2–5 秒，建议选择自己不用手机下载的时段）**：
```bash
cd /opt/twitter-video-api-deploy   # 包含 docker-compose.yml、deploy/tvd.env、源码目录或 git 仓库

# 1. 记录当前正在运行的镜像 ID / tag（用于秒级回滚）
docker inspect --format='{{.Config.Image}}' twitter-video-api > /tmp/rollback_image.txt
cat /tmp/rollback_image.txt

# 2. 构建新版本镜像（带明确版本号 tag）
NEW_TAG="twitter-video-api:1.0.2-patched"
docker build -t "$NEW_TAG" ./server-src

# 3. 先在本地临时端口 18001 冒烟测试新容器，不影响线上 8000！（蓝绿式预检）
docker run -d --name tvd-canary -p 127.0.0.1:18001:8000 --env-file ./deploy/tvd.env "$NEW_TAG"
sleep 3
curl -fsS http://127.0.0.1:18001/api/health
# 带 API Key 真实解析一条测试公开推文，确认 ok==true 且包含 media_items：
set -a; . ./deploy/tvd.env; set +a
curl -fsS http://127.0.0.1:18001/api/parse -H "Content-Type: application/json" \
  -H "X-API-Key: $TVD_API_KEY" -d '{"url":"https://x.com/i/status/2079276059250270240"}' | python3 -c 'import sys,json; d=json.load(sys.stdin); assert d.get("ok") and d.get("media_items"), d; print("canary parse OK")'
# 预检通过后关掉金丝雀容器
docker rm -f tvd-canary

# 4. 预检通过后切换正式容器（把 docker-compose.yml 的 image 改为 $NEW_TAG）
sed -i "s|image: twitter-video-api:.*|image: $NEW_TAG|" docker-compose.yml
docker compose up -d
sleep 2
curl -fsS http://127.0.0.1:8000/api/health
```

**回滚（当发现线上解析报错率飙升或容器异常时）**：
```bash
OLD_IMAGE=$(cat /tmp/rollback_image.txt)
sed -i "s|image: twitter-video-api:.*|image: $OLD_IMAGE|" docker-compose.yml
docker compose up -d
sleep 2
curl -fsS http://127.0.0.1:8000/api/health
```
> 若金丝雀解析预检失败但 `/api/health` 200（典型的上游 `twittervideodownloader.com` 改版症状，新代码没问题是上游变了）：不要回滚代码（旧版同样解析不了），而应立即查看拨测日志与上游页面结构，修复 `client.py` 的解析选择器后再走本流程。

---

## 17. P0 预研门禁（S1–S4）、里程碑排期与交付 DoD

### 17.1 S1–S4 P0 预研执行方案（建议 3–5 个工作日，先于主体开发）

> PRD §16.1 规定 S1–S4 必须在正式排期前用最小 Demo 验证。预研代码放在独立分支 `spike/s1-s4`（或独立最小工程 `spikes/`），不直接堆进主工程；验证通过后把验证过的核心类/脚本原样迁入正式工程。所有预研结论都要写一页《预研结论记录》附真机录屏与数据。

| 编号与预研项 | 最小 Demo 范围与真机要求 | 必做验证步骤（包含 O6 与边界） | **量化通过门禁（Pass Criteria，全过才算过）** | 失败预案（触发后必须执行，涉及 D8 核心体验降级须重新找用户确认） |
| --- | --- | --- | --- | --- |
| **S1：冷启动快照拦截与回放**（WKWebView / ArkWeb，D8 核心） | 最小 App 壳：一个全屏 WebView（加载真实 `x.com` 登录后的首页），注入 `snapshot-hook.js` + 本地落盘与桥查询；iOS 必须确认 hook 在 **`WKContentWorld.page`** 页面世界执行；鸿蒙同时验证 `onInterceptRequest` 能否读到 POST `variables`（不能则以共用 JS hook 为准） | 1. 登录后浏览 5 屏（触发至少 3 次翻页游标请求）→ 核对本地是否完整捕获首屏 + ≥3 页游标 JSON 且每页 `nextCursor` 提取非空；<br/>2. 杀掉 App 进程冷启动 → 开启 `setSnapshotReplay(true, "home:foryou")` 后 `loadUrl("https://x.com/home")` → 观察是否从快照渲染且无首屏 GraphQL 真实网络请求；<br/>3. 回放状态下点击某条推文进详情 → 再 `goBack()` 返回；<br/>4. 点击快照外游标模拟下滑到快照链尽头；<br/>5. 在回放态点手动刷新并同时测试断网刷新回滚；<br/>6. 检查 Service Worker 禁用后 X 页面功能（关注流切换、点赞等交互是否报错） | ① 首屏 + ≥3 页游标捕获完整率 **100%**（JSON 可解析、`cursor-bottom` 可提取）；<br/>② 冷启动回放时 X React **正常渲染非白屏**，首屏 `HomeTimeline` 真实网络请求数 **0**；<br/>③ 回放态点详情再返回**不整页重载**，返回后回到原快照流；<br/>④ 锚点恢复误差 **≤ 2px**，首屏恢复 ≤ 3s；<br/>⑤ 手动刷新抓包确认发出真实网络请求（未被快照劫持）；断网刷新能回滚旧快照且不白屏；<br/>⑥ Service Worker 禁用不影响核心浏览与点击（仅 PWA 离线/推送不可用，本项目本来就不需要 PWA） | - **局部预案（无需改 PRD）**：X 响应压缩/流式或签名头校验导致个别接口异常 → 调整 hook 注入时机、补充 `Response` headers（`content-type`）、改用 XHR/合成 Response 或 ArkWeb `onInterceptRequest` 兜底；锚点 3s 未收敛则退 `scrollTop`。<br/>- **结构性预案（必须上报用户重新确认 D8 体验边界，不得研发自行拍板降级）**：若 X 前端改版对响应做不可绕过的完整性校验导致任何回放均白屏 → 准备备选方案 A（快照同时存一份「离线只读时间线 HTML 骨架/DOM 结构 + 本地图片 + 点击走联网详情」）或方案 B（冷启动只恢复最后 URL 与联网加载，放弃内容离线快照），**拿真机对比数据找用户做明确决策** |
| **S2：鸿蒙 DOWNLOAD 模式子目录与持久权限**（D1 核心） | HarmonyOS API 12+ 真机（至少 1 台 Mate 60/Pura 70 级别主力机型；如有不同 API 版本再覆盖 1 台）最小 Demo：一个按钮拉起 `DocumentViewPicker`（`DocumentPickerMode.DOWNLOAD`），拿到 URI 后做 `mkdir`、写文件、跨重启再写、删除 | 1. 前台首次调用 DOWNLOAD 模式，记录返回 URI 字符串形态（确认系统是否自动创建 `Download/<包名>` 目录且跳过文件选择弹窗）；<br/>2. 在该 URI 下 `fileIo.mkdirSync` 创建 `X download`（大写 X、带空格）子目录 → 写 50MB 测试 MP4 → 读回校验字节；<br/>3. **彻底杀掉 App 进程重新启动**，不重新拉起 Picker，直接用持久化的 URI 再写/删文件（验证跨进程持久权限是否生效；若报错则测试持久化授权 API `ohos.fileshare.persistPermission` 的必要性与效果）；<br/>4. 若 `mkdir` 失败或返回 139000xx 权限/不支持错误码，验证降级直接写入 `rootUri`（`Download/<包名>/` 根）是否成功；<br/>5. 用系统「文件管理」App 肉眼确认文件位置与相册隔离情况 | ① 确认 DOWNLOAD 模式自动得到 `Download/<包名>` 目录 URI；<br/>② 明确 `X download` 子目录 `mkdir` 与免弹窗写入在目标主力真机上**可行或不可行**的确定结论（不能「大概可以」）；<br/>③ 跨杀进程重启后使用持久 URI 写文件**无需再次弹窗授权**（若系统要求 `persistPermission` 持久化调用，记录该 API 在 API 12 手机端的确切行为与调用时机——必须在**用户前台交互授权回调现场**同步/紧接调用 `persistPermission`，事后补调可能失败）；<br/>④ 记录系统「文件管理」可见路径与图库不可见现象截图 | 按 **D1 已定稿预案**直接执行：若 `X download` 子目录创建/写入受系统限制，则落盘到 `Download/<包名>/`，并持久化 `harmony_effective_subdir = "0"` 标志，UI 保存位置与设置第 8 项如实显示 `Download/<包名>/`，不伪造 `X download` 文案（AC-07 降级条款明确允许） |
| **S3：网页视频点击拦截与第三方播放器拉流 + O6 方向** | iOS：WKWebView + `media-hook.js` + **MobileVLCKit** Demo；鸿蒙：ArkWeb + 注入脚本 + **CcPlayer + Ijk** Demo；准备真实 CDN 测试视频（或本地局域网真实 MP4 HTTP 服务模拟无 Referer CDN）+ 实测 `video.twimg.com` 直链 | 1. 注入真实 X 推文卡片 DOM：验证点视频中央、播放按钮、封面、进度条不误跳详情、不触发网页 `<video>` 播放；点正文、点赞、头像不误拦；<br/>2. MobileVLCKit 与 CcPlayer+Ijk 分别用**仅 `User-Agent` + `Accept: */*`（无 Referer）**拉流 `video.twimg.com` 高清 MP4，并抓包确认请求头；<br/>3. 播放 `1920×1080`、`1080×1920`、`720×720` 三个尺寸视频各 10 次：测自动方向准确率、手动覆盖、切机位重判；开着系统「竖排锁定」也测一遍；<br/>4. 播放中途多次快速开关（连开连关 50 次）：测解码器释放、内存是否回落、有无串音与内存泄漏；<br/>5. 播放器任何状态下按系统返回 / 点 ✕：检查是否一次关闭且不刷新下方 WebView；<br/>6. 验证鸿蒙 CcPlayer 自定义控制层隐藏、本地 URI / fd 播放、license 包内容（LICENSE 文件类型） | ① 媒体点击拦截准确率 **100%**（测试点击矩阵零误伤、零穿透跳详情），网页 `requestFullscreen`/`webkitEnterFullscreen` 调用被拦截；<br/>② 两种引擎自定义 Header 均无 `Referer` 字段（抓包证明），`video.twimg.com` 直链返回 200/206 不 403；<br/>③ 直链就绪后首帧 **< 2s**（正常 Wi-Fi 下 P90）；<br/>④ O6 方向三档（宽>高横屏、高>宽竖屏、相等竖屏）准确率 **100%**（20/20 次无一次错向）；手动覆盖生效，切机位清覆盖重判；<br/>⑤ 任意方向一键关闭恢复竖屏，连续开关 50 次无崩溃、无网页声音残留、无持续内存线性增长（RSS 增幅稳定在引擎正常缓存池水位内）；<br/>⑥ 归档 `@seagazer/ccplayer` 与 ijkplayer 的真实 LICENSE 与版本号 | - 若 CcPlayer 自带控制层无法隐藏或定制不符合 P-09 规范 → **只用 CcPlayer 的 Ijk 播放内核（`XComponent` 自绘控制层）**（架构上我们本来就自绘 `PlayerControlsOverlay`、不用默认控制栏，§9.5 已按此设计，风险天然隔离）。<br/>- 若 iOS `requestGeometryUpdate` 在特定机型开启「竖排锁定」时横屏失败 → 播放器 VC 全屏化 + `supportedInterfaceOrientations` 正确覆写重试，最后备选 `UIDevice` orientation 触发（仅 S3 验证有效且私有 API 风险可控时才评估——**优先使用公开 geometryUpdate API，不用私有 KVC 改 orientation**，因为个人侧载虽不上架也不建议依赖随时会崩的私有接口） |
| **S4：iOS 保存到 `x download` 相簿与导出本地播放** | iOS 16+ 与较新 iOS 真机各至少 1 台：PhotoKit 最小 Demo（申请权限 → 查/建相簿 → 保存图片与 MP4 → 记录 localIdentifier → 导出临时文件给 VLCKit 播 → 删除带系统确认） | 1. 请求 `PHAccessLevel.readWrite`（测试先拒绝一次看 App 是否走系统设置跳转引导，再允许）；<br/>2. 查找标题精确为 `x download` 的 `PHAssetCollection`（用户手动在相册预先同名建一个再测一次，验证不重复建）；不存在时创建并持久化 `localIdentifier`；<br/>3. `PHAssetCreationRequest` 添加 `.video`（MP4）与 `.photo`（JPG/PNG），在变更块里通过 `placeholderForCreatedAsset` 取出 `localIdentifier` 存 DB；<br/>4. 杀掉 App 重启后用 `localIdentifier` 找回 `PHAsset` → `PHAssetResourceManager` 导出到 `PlaybackTemp/` → 给 MobileVLCKit 播放并拖动进度；<br/>5. 测 `PHAssetChangeRequest.deleteAssets`：用户在系统弹窗点「允许删除」与「取消」各 3 次，检查 `success` 回调布尔值与 App 记录一致性；<br/>6. 测试用户在系统相册里**手动删掉了** `x download` 里某个视频后，回 App 点该已下载记录的行为 | ① `readWrite` 权限下 `x download` 查找/创建/幂等复用 100% 通过（预建同名相簿时集合数量仍为 **1**）；<br/>② 图片与 MP4 均出现在系统照片 App 的 `x download` 相簿内，`localIdentifier` 跨重启有效；<br/>③ `PHAssetResourceManager` 导出临时文件给 MobileVLCKit 可正常播放、可拖进度；<br/>④ 用户取消系统删除弹窗时 completion `success == false` 捕获准确，App 记录保留率 **100%**（AC-27）；确认删除时原资产消失且 DB 记录删除；<br/>⑤ 外部被手动删除时 `PHAsset.fetchAssets` 返回 count=0，App 提示「原文件已不存在」并提供移除记录/重下，不崩溃 | - 若用户坚持只给 Add-Only 权限（系统新版本弹窗选项）导致无法枚举相簿 → App 在保存位置第 8 项明确提示「需要完整照片访问权限以管理 x download 相簿」并提供跳系统设置按钮；在获得完整权限前下载完成文件保留在沙箱标 `pendingAuth`（**0 流量重下**，符合 AC-25），不闪退不丢文件 |

**预研门禁治理规则**：S1–S4 全部出具通过结论（或 S2 触发 D1 明文降级条款且有真机证据）后才进入 M1 主体开发；S1 若触发结构性降级预案，**必须回到用户处确认变更后的冷启动体验定义并更新 PRD/技术文档版本记录**，绝不暗改 D8。

### 17.2 参考里程碑排期与人力假设

> **排期性质说明**：以下为**工程参考估算，非承诺交付日期**。实际周期取决于 X 网页当时版本结构、S1/S2 真机预研结果与人力投入。给出两种典型配置供参考：
> - **方案 A（并行团队：1 名 iOS 开发 + 1 名 HarmonyOS 开发 + 0.5 名后端/全栈支持 + 0.5 名测试，后期集中投入）**：总计约 **6.5 周（约 33 个工作日）**。
> - **方案 B（单人全栈串行开发 iOS + 鸿蒙 + 后端 + 自测）**：由于双端 Web 注入脚本可共享、领域纯函数与状态机逻辑可一比一翻译，存在约 30% 复用率，但平台能力（PhotoKit vs DOWNLOAD Picker、MobileVLCKit vs CcPlayer）仍需分别真机调通，总计约 **11–13 周**。关键路径是 **S1 快照回放 → 双端注入/桥 → 下载与导出 → O6 播放器 → D8 完整联调 → AC 全量回归**。

**方案 A 周次排期与里程碑退出标准**：

| 阶段 / 周次 | iOS 开发主线 | HarmonyOS 开发主线 | 后端 / 共享契约 / QA 主线 | 里程碑交付物与退出标准（Gate） |
| --- | --- | --- | --- | --- |
| **M0 · 预研与契约基建（第 1 周，3–5 天预研 + 2 天契约）** | S1（iOS 侧）+ S3（MobileVLCKit 拉流、O6 方向、无 Referer）+ S4（PhotoKit 相簿闭环） | S1（ArkWeb 侧）+ S2（DOWNLOAD Picker 与子目录权限）+ S3（CcPlayer+Ijk 拉流与方向） | 第 1–2 天先产出 `shared/specs`（`constants.json`、`bridge-methods.json`、`db-schema-v1.sql`）与 **Mock Server（§15.2）+ fixtures** → 立即交付双端并行开发！后端完成 §12.2 `media_items` 补丁与 §12.3 `X-API-Key` 鉴权补丁并部署到测试服务器 + Nginx HTTPS 限流隐藏文档 | **G0 门禁**：S1–S4 预研报告签字确认通过（或 S2 走 D1 降级有证据）；后端测试环境 HTTPS 接口可从公网调通；`shared/specs` 冻结 v1 基线 |
| **M1 · 外壳、导航与单账号登录（第 2 周）** | `AppShell` 4 Tab、`RouterCoordinator` 返回优先级、`WKWebView` 常驻容器、`css-guard.js`、`SessionManager` + Keychain Cookie 备份回填、P-05 登录与 `loginTarget` 恢复、M-04 退出清理 | `Index.ets` 4 Tab 主壳、`RouterCoordinator`、`Web` 常驻容器、`css-guard.js`、`SessionManager` + Asset Store Cookie 备份回填、`WebCookieManager.saveCookieAsync` 持久化、P-05 与退出清理 | 双端共用注入脚本打包同步脚本与 `BridgeGateway` 安全四道防线落地；QA 编写登录与导航自动化用例 | **G1 门禁**：AC-01、AC-13、AC-19（登录链路）、AC-28（登录后链路）与 AC-31 桥安全部分预验收通过；去底栏样式接入但 AC-18 待完整页面回归 |
| **M2 · 媒体解析、下载引擎与存储导出（第 3 周～第 4 周上半周，约 1.5 周）** | `tweet-dom.js` 下载按钮（虚拟列表幂等）+ `MediaAssembler`（纯图零 API、O3 归属）+ M-01 选择弹窗 + `ParseClient`/限流/缓存 + `DownloadScheduler` + Range `TransferEngine` + PhotoKit 两阶段导出 | 同一套 JS 脚本在 ArkWeb 联调 + 对应 ArkTS `MediaAssembler` / `ParseClient` / `DownloadScheduler` / `TransferEngine`（`http` `dataReceive`）+ DOWNLOAD Picker 导出与 D1 降级显示 | 下载页 ViewModel（正在下载/已下载、批量二次确认、完成迁移、删除一致性）；QA 跑 Mock Server 全部 Range/403/429/422 故障注入脚本 | **G2 门禁**：AC-02～AC-07、AC-20～AC-25、AC-27、AC-29、AC-30、AC-33 在双端真机 + Mock 环境全过；D6 开关边界单测全绿 |
| **M3 · 第三方播放器 O6、图片查看器与 P1 按钮（第 4 周下半周～第 5 周上半周，约 1 周）** | `PlayerKit` 集成 MobileVLCKit、`PlayerOrientationPolicy`、首帧一次校正、`closeOnce` 7 步序列；P-10 图片查看器手势仲裁与采样解码；P1「上一个/下一个视频」与「下载当前原图」 | `PlayerKit` 集成 CcPlayer+Ijk（自绘控制层与引擎标识）、同一套 O6 纯函数与方向 API、`setPreferredOrientation` 恢复；P-10 `Swiper` + 手势矩阵实现；对应 P1 按钮 | 播放器引擎标识与设置第 12 项许可证全文页；QA 执行 AC-08～AC-12、AC-35、AC-36、AC-37 与 S3 补充极端方向场景 | **G3 门禁**：AC-08～AC-12、AC-36、AC-37 双端全过（含横屏一次直接关闭、`scrollY ≤ 2px`、零网页播放）；P1 项若本里程碑交付则 AC-35 同步通过 |
| **M4 · D8 冷启动快照回放完整接入与设置页 15 项收尾（第 5 周下半周～第 6 周上半周，约 1 周）** | `snapshot-hook.js` 完整录制分片/LRU/游标链接入、`SnapshotStore`（`snapshot_index` + 加密保护文件）、`web_session_state` 锚点、手动刷新 18s 备份回滚、WebContent 进程被杀恢复；设置页 15 项完整接通 | 同一套 `snapshot-hook.js` 在 ArkWeb 联调（Bridge 异步回包 Promise 包装或 `onInterceptRequest` 加速补充）、RDB `encrypt: true` 索引与沙箱保护、`web_session_state`、手动刷新回滚、ArkWeb 渲染退出恢复；设置页 15 项 | 移动端 local 通知权限与签名到期提醒排程（`mobileprovision` 解析与鸿蒙证书读取/不显示规则）；QA 执行 AC-14～AC-18、AC-19、AC-26、AC-28、AC-32 与 50 次随机杀进程稳定性测试 | **G4 门禁**：AC-14～AC-19、AC-26、AC-28、AC-31（退出保留）、AC-32 全过；设置页 15 项逐一按 §10.3 表核对无遗漏 |
| **M5 · 全量 AC 回归、性能治理、侧载续签演练与发布（第 6 周下半周～第 7 周，约 1 周）** | Instruments 性能/内存/功耗调优；免费与付费证书各做一次完整「到期前 3 天提醒 + 同 Bundle ID 覆盖续签」全流程演练 | DevEco Profiler 调优；同一 `.p12` 证书 `hdc install -r` 覆盖升级演练与换证书错误场景预案验证；后端 10 分钟拨测告警联调 | 部署 §12 生产后端正式域名（HTTPS + 限流 + API Key + 拨测）；QA 按 §15.4 跑 **AC-01～AC-37 全量验收表**并出正式测试报告；构建 Release 侧载包（剥离所有原型演示元素）与运维文档交接 | **G5 发布门禁（DoD 见 §17.4 全勾）**：AC-01～AC-37（按交付范围含 AC-35）全部 Pass、红线零违反、续签覆盖数据保留实测通过、正式包验收交付 |

> **跨端协同加速点**：`ScriptPack` 里的 4 个 JS 文件（`css-guard.js`、`tweet-dom.js`、`media-hook.js`、`snapshot-hook.js`）与纯算法 JSON 测试向量是**双端共享的同一份代码**，因此 M1–M4 中 iOS 端验证通过的 DOM 选择器、解析字段兼容与快照 hook 修复，鸿蒙端通过同步脚本即时受益——两端每周固定做一次 `ScriptPack` 同步合并与 fixture 回归，避免两端各写一套 JS 导致后期行为漂移。

### 17.3 WBS 任务分解与并行解锁关系

| WBS 包 | 工作内容 | 前置依赖 | 解锁谁（下游） | 可交付验收物 |
| --- | --- | --- | --- | --- |
| `WBS-0` 契约与工具底座 | `constants.json`、`bridge-methods.json`、`db-schema-v1.sql`、fixture 8+ 组、Mock Server、常量代码生成脚本 `gen_constants.py` | 无（第 1 天开工） | 解锁全部 iOS / 鸿蒙客户端模块并行开发 | 生成后的 `AppConstants.swift` 与 `AppConstants.ets` + Mock Server 自测脚本通过 |
| `WBS-1` 持久层与数据模型 | `SQLite` / `RDB` 建库与迁移框架、`download_tasks`、`snapshot_index`、`web_session_state`、`app_kv` DAO、事务封装、文件保护与备份排除配置 | `WBS-0` DDL | `DownloadScheduler`、`SnapshotStore`、下载页/设置页 | DAO 单测（并发 `enqueueBatch` 100 线程模拟无重复活跃行）通过 |
| `WBS-2` 会话与容器基座 | `SessionManager` / `CookieVault`、业务 WebView 常驻池、`css-guard.js`、`BridgeGateway` 安全网关、统一返回栈 `RouterCoordinator` | `WBS-0` | 注入媒体模块、登录流程、快照回放 | AC-01、AC-13、AC-18、AC-19、AC-31 集成自测通过 |
| `WBS-3` 解析与媒体组装 | `ParseClient`（双错误格式）、`ParseRateLimiter`、`ParseCache` 与 in-flight 合并、`MediaAssembler`、`FileNamer`、M-01 弹窗 | `WBS-0`、后端测试环境就绪（Mock 先行） | `DownloadScheduler`、播放器在线片源加载 | AC-02～AC-05、AC-30、AC-33 单测与契约全绿 |
| `WBS-4` 下载与导出闭环 | `DownloadScheduler`（D6）、`TransferEngine`（Range/200/403）、iOS PhotoKit 导出器 / 鸿蒙 DOWNLOAD Picker 导出器、下载 Tab 页面与批量确认、重启对账 | `WBS-1`、`WBS-3`、S2/S4 结论 | 已下载本地播放数据源 | AC-06、AC-07、AC-20～AC-25、AC-27、AC-29 真机全过 |
| `WBS-5` 播放与看图引擎 | `PlayerSession`（O6 状态机）、MobileVLCKit 封装 / CcPlayer+Ijk 封装、方向控制器、`closeOnce` 7 步、P-10 图片查看器、O4 P1 按钮 | `WBS-3`（在线解析片源）、S3 结论（本地播放可先用临时文件桩） | 全部视频/图片点击入口 | AC-08～AC-12、AC-35（若交付）、AC-36、AC-37 真机全过 |
| `WBS-6` D8 快照回放 | `snapshot-hook.js` 分片录制/回放、`SnapshotStore`（索引 + 游标 BFS + LRU）、锚点记录恢复、手动刷新备份与回滚、进程被杀恢复 | `WBS-1`（`snapshot_index`）、`WBS-2`（容器与桥）、S1 结论 | D8 冷启动完整体验 | AC-16、AC-17、AC-32 与 50 次随机强杀对账测试通过 |
| `WBS-7` 设置与合规收尾 | 设置页 15 项、`mobileprovision` 解析与本地提醒、许可证离线全文页、脱敏日志与导出、开发者设置局域网联通与鉴权 Key 管理 | `WBS-1`、`WBS-2`、`WBS-4`（清理与占用统计接口） | 侧载日常运维闭环 | AC-28、AC-34 与 §13.4 脱敏正则单测通过 |

### 17.4 交付 DoD（Definition of Done）发布准入清单

任何版本标记为「可交付个人使用正式包」前，项目负责人与测试负责人必须共同核对以下清单并**全部打勾**（未交付的 P1 项按下方 P1 专门条款处理）：

**A. 范围与十条工程红线（§1.3）**
- [ ] 底部只有「推文、搜索、下载、设置」4 个原生菜单且顺序一致；无通用可编辑地址栏、无多窗口标签页。
- [ ] **正式安装包中完全不含原型演示外壳**：不含原型左侧 Axure 页面导航树（`NAV_TREE`）、不含右侧演示流程卡（`f1`–`f6`）、不含「节点自检 / 节点信息 / 模拟状态切换」等演示面板代码与 UI；正式 App 页面跳转只来自真实业务交互。
- [ ] 全局代码审查确认：切 Tab、详情返回、开关播放器/看图、前后台切换路径中**没有任何**对业务 WebView 的 `reload()` / `reloadFromOrigin()` / 重新 `loadUrl(根URL)` / 销毁重建调用（注销登录的会话重置清理除外，§4.4）。
- [ ] 所有视频播放入口只走 `PlayerKit`（MobileVLCKit / CcPlayer+Ijk），没有任何分支退回到网页 `<video>` 播放正片作为默认方案；`window.__xdlNativePlayerActive` 在 `closeOnce` 中可靠复位。

**B. 验收用例（AC）全量通过**
- [ ] `AC-01～AC-34`、`AC-36`、`AC-37` 在 §15.5 规定的双平台真机矩阵上全部 Pass，测试报告附录屏与日志证据。
- [ ] P1 范围确认：若本次交付包含 O4 两个增强按钮（图片查看器「下载当前原图」与多视频「上一个/下一个视频」）以及 P1 偏好项（默认清晰度、并发数、仅 Wi-Fi），则 **`AC-35` 必须 Pass** 且对应设置项全部按 §10.3 生效；若某 P1 按钮选择延后交付，则对应 UI 入口在正式包中做完整隐藏（不显示一个点了没反应的灰按钮，且设置项描述与实际状态一致），并在发布说明中写明「P1 项已于下一小版本计划交付」——绝不留半成品的假按钮。O4 定义（PRD §0.1）明确 P1「不作为首期阻塞验收项」。
- [ ] S1–S4 预研遗留风险项全部有验证结论，无未关闭的 P0 阻断缺陷（白屏、闪退、丢数据、串号、重复扣流量下载）。

**C. 安全、隐私与抓包审计**
- [ ] 真机抓包审计 30 分钟：发往自建后端 `/api/parse`、`/api/download` 的请求中**没有任何** `Cookie`、`auth_token`、`ct0`；`X-API-Key`（若开启）只出现在自建后端域名请求中，跟随重定向也不会外泄到 `video.twimg.com`。
- [ ] 抓包审计 `video.twimg.com` 与 `pbs.twimg.com` 的原生下载/播放请求**不携带跨站 `Referer`**（不带 `x.com` 也不带 `twittervideodownloader.com`）。
- [ ] 公网后端 HTTPS 生效；`http://<公网IP>:8000` 直连不通；`/docs`、`/openapi.json`、`/` 公网返回 404；`limit_req` 生效（短时打 20 个并发请求能看到 429 或排队平滑）；设置 `TVD_API_KEY` 后裸调接口返回 401 `unauthorized` JSON；`/api/health` 免 Key 可通。
- [ ] 在 P-08 打开含恶意脚本的测试网页尝试调用桥：无任何下载/删除/弹窗响应；导出一次诊断日志并用正则全文扫描，确认不含真实 `auth_token`、`ct0`、完整 `X-API-Key` 值。
- [ ] 退出登录后重新用第二个测试账号登录：列表、快照、通知里**看不到任何上一账号的时间线残留内容**。

**D. 数据一致性与崩溃恢复演练**
- [ ] 连续 50 次随机时机强制杀进程（覆盖 `downloading` 收包中、`saving` 导出拷贝中、快照分片 `record` 写入中）：重启后无崩溃，DB 无「幽灵 completed」（未完成导出却进了已下载），`.part` 字节与 DB `downloadedBytes` 对账一致，孤儿 `.part` 已清理，冷启动快照可正常回放或干净降级联网。
- [ ] 用户取消 iOS 系统删除弹窗测试（AC-27）在 iOS 16 与当前主流 iOS 版本各跑 3 次，记录保留准确率 100%。

**E. 侧载签名续期与后端运维演练**
- [ ] 在测试真机上完整演练过一次「同 Apple ID / 同 Team、同 Bundle ID 覆盖续签（AltStore/SideStore/Xcode 至少一种日常工具）不卸载」：覆盖后 Cookie 自动登录保留、下载记录保留、已下载视频点击仍可播、设置页签名到期日已更新。
- [ ] 鸿蒙真机演练 `hdc install -r` 同证书覆盖安装：沙箱 RDB（加密库能正常打开读取）与下载记录保留。
- [ ] 后端完成一次「新镜像金丝雀预检 → 切换 → 模拟故障回滚旧 tag」演练，确认回滚命令在 2 分钟内可执行成功；10 分钟拨测任务已在服务器 crontab/systemd timer 生效，故意把拨测 URL 改坏验证一次能收到告警通知（测完改回）。

**F. 许可证与文档归档**
- [ ] App 设置页第 12 项「开源许可证」在飞行模式断网下也能点开查看 MobileVLCKit（LGPL-2.1+）或 CcPlayer / ijkplayer / FFmpeg 的完整许可证全文与实际版本号；解码库未自行开启 GPL 编译（iOS 使用 VideoLAN 官方预编译 MobileVLCKit；鸿蒙 ijkplayer/FFmpeg `.so` 按 §13.5 纯 LGPL 配置编译，未启用 `--enable-gpl`）。
- [ ] 源码仓库包含 `README.md`（构建步骤、签名要求、后端环境变量）、`THIRD_PARTY_NOTICES`、锁定的依赖文件（`Podfile.lock`、`oh-package-lock.json5`）与本文档、PRD 的最新版本；签名私钥 `.p12` 与密码、`tvd.env` 真实密钥**未提交进 Git 仓库**（`git grep` 扫描确认无 `TVD_API_KEY=<真实值>` 与私钥文件）。

---

## 18. 附录：决策映射、常量总表与源码索引

### 18.1 D1–D8、O1–O6 → 本文章节与验收 AC 映射速查表

| 决策编号 | 定稿结论一句话摘要 | 本文核心实现章节 | 对应验收 AC |
| --- | --- | --- | --- |
| **D1** | 鸿蒙落盘 `Download/<包名>/X download/`（大写 X），通过 DOWNLOAD 模式授权并建子目录，系统限制时降级 `Download/<包名>/` 并如实显示 | §8.1、§8.5.2、§11.3（`harmony_effective_subdir`）、§17.1 S2 | AC-07 |
| **D2** | 图片端内从 DOM 提取原图直链（纯图不调 `/api/parse`）；视频调 `/api/parse`，后端补 `media_items` 每组缩略图，端上 DOM 封面兜底 | §5.4–5.5、§7.2、§7.4.2、§12.2 | AC-02、AC-04 |
| **D3** | 登录后「X 账号主页面」= X 网页版首页时间线 `https://x.com/home`（为你推荐/正在关注） | §3.1、§4.3 | AC-13、AC-16、AC-17 |
| **D4** | X 专用网页容器：不做地址栏编辑和多标签，站内 SPA 跳转保活返回，外链走 P-08 只读页或系统浏览器 | §3.2–3.3、§5.8、§13.3.2 | AC-01、AC-14、AC-31 |
| **D5** | 后端为手机可达 HTTPS 服务；视频默认 `/api/parse` 取直链后 App 直连 `video.twimg.com` Range 下载，403 用 `refresh=true`，预留 `/api/download?mode=proxy` 兜底 | §2.1、§7.3、§8.4、§12.4–12.6 | AC-09、AC-22、AC-30 |
| **D6** | 「是否立即下载」默认 OFF；只约束新入队任务初始状态（关则 `paused(autoStartOff)`）；切换开关绝不改存量任务；手动继续/批量下载永远生效 | §8.3.1、§8.3.2、§10.3 | AC-24、AC-29（另关联 AC-03、AC-35） |
| **D7** | 单账号按需登录；Cookie 本地加密持久化与自动恢复；推文/搜索/通知未登录引导登录后回 `loginTarget`；下载与设置免登录；退出可换号（覆盖式单槽位） | 第 4 章（§4.1–4.4）、§13.2 | AC-13、AC-19、AC-28、AC-31 |
| **D8** | 会话内严格保活；杀进程冷启动也从本地时间线响应快照恢复离开时的列表内容与位置，恢复后静止展示不自动替换，仅手动刷新拉新 | 第 3 章（§3.1–3.4）、第 6 章全章、§11.2–11.3 | AC-10、AC-14、AC-15、AC-16、AC-17、AC-32 |
| **O1** | 个人侧载：iOS 最低 16.0 开开发者模式，个人签名续期（显示到期日 + 提前 3 天提醒 + 同 Bundle ID 覆盖续签勿卸载）；鸿蒙开发者调试签名；支持局域网 Base URL 联调 | §10.3、第 16 章全章、§17.4 | AC-34 |
| **O2** | 批量暂停、批量下载、批量删除均二次确认，单条删除同样二次确认 | §8.2（`BatchSummary`）、§10.2.2、§11.4.3 | AC-23、AC-26、AC-27 |
| **O3** | 自身有媒体只取自身媒体；自身纯文字时才取第一层直接引用媒体并标注「引用媒体」（`sourceKind=quoted`），不无限递归嵌套引用 | §5.5、§7.1、§7.2 | AC-02、AC-05（并影响 AC-08、AC-36 引用入口） |
| **O4** | 保留图片查看器「下载当前原图」与多视频「上一个/下一个视频」两个按钮，完整纳入 UI 与交互，标记 **P1**（不阻塞首期核心验收） | §9.2–9.3、§10.1、§17.4 B 项 | AC-35（交付 P1 时验收） |
| **O5** | 文件名末尾扩展名前加入入队本地时间 `yyyyMMdd_HHmmss`，列表展示名与落盘文件名一致；重试续传不改名；同名加 `_1` | §7.5（`FileNamer`）、§8.5、§11.1 | AC-33 |
| **O6** | 所有视频强制第三方开源播放器（MobileVLCKit / CcPlayer+Ijk），禁网页 `<video>` 与全屏 API；按 `width/height` 自动横竖屏（宽>高横、高>宽竖、相等竖），多视频切换重判清覆盖，手动按钮覆盖当次，任意方向一键直接关回竖屏原列表不刷新 | §3.4、§5.6、§7.1、§9.1–9.6（及原型 7 状态映射） | AC-08、AC-26、AC-36、AC-37（并联动 AC-09、AC-10） |

### 18.2 全局常量唯一事实源（`shared/specs/constants.json`）

以下文件直接作为 `shared/specs/constants.json` 提交到仓库（**标准 JSON、无注释、可直接被 `JSON.parse` / `json.loads` 解析**），通过 `scripts/gen_constants.py` 生成 Swift `AppConstants.swift` 与 ArkTS `AppConstants.ets`。**修改任何数值都必须先改这个文件并同步两端重新生成，严禁在 Swift 或 ArkTS 代码里散落硬编码同名常量**（例如相簿名 `x download` 与 `X download` 的大小写差异就靠生成代码杜绝写错）：

```json
{
  "schemaVersion": 1,
  "constantsVersion": "1.0.0",
  "urls": {
    "homeRoot": "https://x.com/home",
    "exploreRoot": "https://x.com/explore",
    "notifications": "https://x.com/notifications",
    "defaultParseBaseUrl": "https://video-api.example.com"
  },
  "storage": {
    "iosAlbumName": "x download",
    "harmonySubDirName": "X download",
    "harmonyPickerMode": "DOWNLOAD",
    "partialFileSuffix": ".part",
    "iosPartialRelativeDir": "Application Support/Downloads/.partial",
    "harmonyPartialRelativeDir": "download_partial",
    "iosPlaybackTempRelativeDir": "Caches/PlaybackTemp"
  },
  "network": {
    "userAgent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
    "acceptHeaderValue": "*/*",
    "sendCrossSiteReferer": false,
    "parseTimeoutSec": 60,
    "parseConnectTimeoutSec": 10,
    "parseCacheTtlSec": 240,
    "backendParseCacheTtlSec": 300,
    "backendSessionTtlSec": 1200,
    "parseMinIntervalMs": 1000,
    "serverMinUpstreamIntervalSec": 1.1,
    "httpRetryBackoffMs": [2000, 5000],
    "httpRetryMaxCount": 2,
    "http429DefaultBackoffMs": 8000,
    "directUrlRefreshMaxRetries": 2,
    "downloadChunkSizeBytes": 262144,
    "exportCopyChunkSizeBytes": 524288
  },
  "download": {
    "autoDownloadDefault": false,
    "defaultQualityDefault": "best",
    "defaultQualityOptions": ["best", "1080p", "720p", "480p"],
    "maxConcurrentDownloadsDefault": 2,
    "maxConcurrentDownloadsOptions": [1, 2, 3, 4],
    "wifiOnlyDefault": false,
    "progressUiThrottleMs": 500,
    "progressDbFlushMs": 1000,
    "backgroundGraceMsBeforeSuspendDownload": 5000,
    "activeStatuses": ["queued", "downloading", "paused", "waitingWifi", "preparing", "saving", "pendingAuth"],
    "allStatuses": ["queued", "downloading", "paused", "waitingWifi", "preparing", "saving", "pendingAuth", "failed", "completed"]
  },
  "snapshot": {
    "snapshotSchemaVersion": 1,
    "snapshotDefaultMaxBytes": 209715200,
    "snapshotMaxOptionsMb": [100, 200, 500],
    "bridgeInlineMaxBytes": 1200000,
    "recordChunkChars": 245760,
    "readChunkChars": 262144,
    "lookupTimeoutMs": 1500,
    "readChunkTotalTimeoutMs": 4000,
    "maxChunksPerTransfer": 64,
    "maxActiveTransferHandles": 4,
    "transferHandleTtlSec": 60,
    "memoryLruMaxPages": 8,
    "memoryLruMaxBytes": 12582912,
    "protectedChainTtlSec": 1800,
    "maxRecordBodyBytes": 8388608,
    "disableServiceWorker": true
  },
  "timing": {
    "anchorRestoreTimeoutMs": 3000,
    "anchorLockExtraMs": 500,
    "anchorRecordThrottleMs": 500,
    "anchorNotifyDelayMs": 300,
    "manualRefreshTimeoutMs": 18000,
    "cookieBackupThrottleMs": 5000,
    "backgroundAnchorJsTimeoutMs": 1500
  },
  "player": {
    "containerOpenTargetMs": 100,
    "firstFrameTargetMs": 2000,
    "networkCachingMs": 1200,
    "scrollOffsetTolerancePx": 2,
    "iosEngineName": "MobileVLCKit",
    "harmonyEngineName": "CcPlayer + Ijk",
    "squareDefaultOrientation": "portrait"
  },
  "performance": {
    "tabSwitchTargetMs": 150,
    "coldSnapshotFirstScreenTargetMs": 3000,
    "imageViewerDecodeTargetLongSide": 2560,
    "thumbnailMemoryCacheBytes": 33554432,
    "thumbnailMaxDimensionPx": 320
  },
  "bridge": {
    "protocolVersion": 1,
    "handlerName": "xdlBridge",
    "recordChunkSchemaMaxChars": 393216,
    "tweetUrlMaxChars": 1024,
    "tweetIdMaxDigits": 25,
    "itemsArrayMaxCount": 64,
    "downloadTappedRatePerSec": 4,
    "mediaTapDedupeWindowMs": 500
  },
  "diagnosticsAndSigning": {
    "diagnosticLogRingSize": 200,
    "diagnosticLogMaxFileBytes": 262144,
    "diagnosticSingleMessageMaxChars": 600,
    "signingWarnAheadDays": 3,
    "freeAppleIdSigningDays": 7,
    "signingReminderIdentifiers": ["signing_expire_3d", "signing_expire_1d"]
  },
  "platform": {
    "iosMinimumVersion": "16.0",
    "harmonyMinApiVersion": 12
  }
}
```

> 核对说明：
> - `userAgent`：上面 JSON 给了一个基准移动 Safari UA 用于**原生 CDN 下载请求**（`video.twimg.com` / `pbs.twimg.com` 只校验不带 Referer，常规 UA 即可）。**WKWebView / ArkWeb 自身浏览网页时不要强行改这个 UA 覆盖默认 UA**，让 WKWebView/ArkWeb 使用各自原生 UA 以便 X 下发匹配的移动网页结构；`PlayerKit`（MobileVLCKit / CcPlayer+Ijk）拉流时设置常规 UA 且不设 Referer 即可，后端 `client.py` 自带桌面 Chrome UA 用于它自己的上游三步解析，两者互不干扰。
> - `network.parseCacheTtlSec = 240`（4 分钟）与 `backendParseCacheTtlSec = 300`（5 分钟）的差值关系已在 §7.3 说明：端内缓存更短，保证端内命中时服务端大概率也还在缓存期内（回源快），同时直链地址不至于太陈旧。
> - `snapshot.recordChunkChars = 245760` 对应 `240 * 1024` 字符切片（与 §6.4.1 `snapshot-hook.js` 中 `CHUNK = 240 * 1024` 一致）；`bridge.recordChunkSchemaMaxChars = 393216` 是桥入口 Schema 校验的硬上限（384KB 字符，与 §5.7.3 一致）。

### 18.3 Bridge 响应与本地错误码统一字典

JSBridge 返回信封统一为 `{ "ok": true, "data": ... }` 或 `{ "ok": false, "error": { "code": "...", "message": "..." } }`（与后端 `/api/parse` 错误结构刻意保持同一风格，JS 侧写一套 `if (res.ok) ... else ...` 即可处理网络与桥两类响应）。

| 错误码 `code` | 来源层 | 触发条件 | JS / 原生调用方处理策略 |
| --- | --- | --- | --- |
| `BRIDGE_FORBIDDEN_ORIGIN` | 原生 `BridgeGateway` | 非白名单域、非主 frame、P-08 外部页、登录流路径调用受限方法 | JS 忽略（正常业务页面不会触发）；原生记一条 `bridge.security_reject` 脱敏日志 |
| `METHOD_NOT_ALLOWED` | 原生 `BridgeGateway` | `method` 不在 §5.7.2 白名单表中，或在当前容器类型（如 P-05 登录容器）不允许该方法 | 返回错误不执行任何动作；JS catch 后静默忽略 |
| `INVALID_PARAMS` | 原生 `BridgeGateway` | 参数缺失、类型不符、超长、越界（如 `videoIndex < 1`、`totalChunks > 64`） | 返回错误并记诊断日志；JS `media-hook` 回调已 `.catch` 兜底不抛未捕获 Promise rejection |
| `PAYLOAD_TOO_LARGE` | 原生 `BridgeGateway` | 单次 Bridge 消息超过安全上限或分片总字节超限 | 录制场景直接丢弃本次快照录制（不影响用户正常浏览）；图片列表超限由原生分页拉取兜底（正常推文最多 4 图或几十图，受 `itemsArrayMaxCount = 64` 保护） |
| `RATE_LIMITED` | 原生 `BridgeGateway` | 触发 §13.3.2 的调用频率限制（如 `downloadTapped` 超 4 次/秒） | 直接忽略多余调用，不弹重复弹窗；必要时 Toast 一次轻提示「操作太频繁，请稍候」（节流 2s 一次） |
| `INTERNAL_ERROR` | 原生各模块 | 未预期的内部异常被顶层 `try/catch` 捕获 | **绝不让异常逃逸导致 WebContent 进程或 App 闪退**；返回 `ok:false` 并记录脱敏异常类型与消息 |

> **快照未命中不是错误**：`snapshot.lookup` 未找到对应游标时返回的是 **`{ ok: true, data: { hit: false } }`**，而不是 `error`！这样 `snapshot-hook.js` 走 `if (res.ok && res.data.hit) ... else 放行网络` 的正常分支，语义清晰（未命中是正常业务状态，尤其下滑翻页链走到尽头时必然未命中）。

### 18.4 参考文件、后端源码行号与原型节点索引

#### 18.4.1 项目交付基线文件

| 文件 | 位置（工作区绝对路径） | 版本与用途 |
| --- | --- | --- |
| 需求文档 PRD | `/Users/quhao/WorkBuddy/spaces/2026_12_25_18-44-35/PRD-X媒体浏览器与下载器-v1.0.md` | **v1.0 修订定稿**（含 D1–D8、O1–O6，AC-01～AC-37，共 879 行）；一切产品规则最高依据 |
| 交互原型 HTML | `/Users/quhao/WorkBuddy/spaces/2026_12_25_18-44-35/X媒体下载浏览器_交互原型_v1.0.html` | 文件名为 v1.0，**内部已升级至原型 v1.1（共 70 个节点）**，覆盖 O6 第三方播放器标识与自动横竖屏、手动覆盖、多视频重判、横屏一次直接关闭。仅作 UI/交互/流程对照用 |
| 本文（研发技术文档） | `/Users/quhao/WorkBuddy/spaces/2026_12_25_18-44-35/研发技术文档-X媒体浏览器与下载器-v1.0.md` | v1.0 总体研发定稿，指导工程落地 |

#### 18.4.2 后端参考源码精确索引（只读基线，未改动原目录文件）

后端源码根目录：`/Users/quhao/WorkBuddy AI/2026-12-25-16-49-57/twitter-video-api/`
建议在 Monorepo `server/` 下基于该目录做 Git 分支改造（`client.py` 与 `main.py` 按本文 §12 打补丁，`Dockerfile` / `run.sh` 基线复用）。

| 文件与精确行号 | 符号 / 内容 | 本文引用位置 |
| --- | --- | --- |
| `client.py:28–44` | `BASE_URL = "https://twittervideodownloader.com"`、`HOME_PATH`、`DOWNLOAD_PATH`、`USER_AGENT`（桌面 Chrome）、`SESSION_TTL=1200`、`CACHE_TTL=300`、`PARSE_TIMEOUT=(10,30)`、`STREAM_TIMEOUT=(10,60)` | §12.1.1 |
| `client.py:50–84` | `TVDError`（`code="tvd_error"`）、`InvalidTweetURLError`（`invalid_url`）、`NoVideoError`（`no_video`）、`QualityNotFoundError`（`quality_not_found`）、`MediaIndexError`（**`media_not_found`**）、`UpstreamError`（`upstream_error`） | §7.7、§12.1.1、§12.3 |
| `client.py:89–135` | `VideoVariant`（`score` 在 `:99`：`(面积, height, width)`）、`MediaItem`（`best` 在 `:113`）、`ParseResult`（顶层 `best` 在 `:126`、`thumbnail` 在 `:130`） | §7.4.1、§12.1.1 |
| `client.py:137–205` | `_ALLOWED_HOSTS`（`:137`）、`_STATUS_PATH_RE`（`:150`）、`normalize_tweet_url`（`:172–205`） | §5.4、§12.1.1 |
| `client.py:211–273` | `_ANCHOR_RE`（匹配 `video.twimg.com` 直链）、`_THUMB_RE`、`_LABEL_RE`（`(\d+)x(\d+): (fmt)`）、`_parse_download_page`（按 `<div class="card-header">` 切分多个视频卡片） | §12.1.1、风险登记（上游 HTML 结构依赖点） |
| `client.py:274` 起 | `pick_variant(variants, quality)` | §12.1.1、§12.4 |
| `client.py:314` 起 | `class TVDClient`（`:405` `parse`、`:428` `open_video`） | §12.1.1、§12.6.3 |
| `client.py:405–426` | `TVDClient.parse(url, refresh=False)`：`_cache_lock` 仅锁字典，`refresh=True` 跳过缓存读，缓存上限 500 条清理过期项 | §7.3、§12.6.3（single-flight 改造点） |
| `client.py:428–444` | `open_video`：Header 仅 `User-Agent` / `Accept: */*` + 可选 `Range`；非 200/206 抛 `UpstreamError` | §12.1.1、§12.4（proxy 把 CDN 403 包成 502 的根因） |
| `client.py:450–484` | `variant_to_dict`（`:450`）、`result_to_dict`（`:463`，原文件漏输出每组 `thumbnail`） | §12.2 补丁替换目标 |
| `main.py:40–58` | FastAPI 实例（`version="1.0.0"`）与 CORS `allow_origins=["*"]` | §12.1.1、§12.3 |
| `main.py:60–77` | `client = TVDClient()`、`_ERROR_STATUS`（`:62`）、`tvd_error_handler`（`:71–77`） | §12.3 鉴权补丁 |
| `main.py:83–90` | `ParseBody`（`url: str`、`refresh: bool = False`） | §12.1.2 |
| `main.py:95–102` | `index`（返回 `static/index.html`）、`health`（`:100`） | §12.1.1、§12.5 |
| `main.py:108–135` | `_do_parse`（`:108`）、`parse_get`（`:122`）、`parse_post`（`:134`） | §12.3 `Depends` 插入点 |
| `main.py:141–210` | `_build_filename`（`:141`，不含 O5 时间）、`download`（`:168`，参数校验在 `:170–174`，`media > len` 抛 `MediaIndexError` 在 `:178`，`mode=redirect` 在 `:185`，`open_video` 在 `:189`，`StreamingResponse` 在 `:204`） | §12.1.1、§12.3、§12.4 |
| `deploy/nginx-twitter-video-api.conf:1–26` | 原 Nginx 模板：`listen 80`、注释的 `limit_req`（`:3,10`）、`proxy_buffering off`（`:20`）、`proxy_request_buffering off`（`:21`）、`proxy_read_timeout 300s`（`:22`） | §12.5 完整生产替换模板 |
| `Dockerfile:1–20` | `python:3.12-slim`、复制 `client.py main.py` 与 `static/`、HEALTHCHECK `/api/health`、CMD `uvicorn main:app --host 0.0.0.0 --port 8000` | §12.6.1（注意配 `ports: 127.0.0.1:8000:8000`） |
| `run.sh`、`requirements.txt` | `run.sh` 默认 `HOST=127.0.0.1` `PORT=8000`、自动建 `.venv`（脚本里用 `uv`）；依赖为 `fastapi>=0.110`、`uvicorn[standard]>=0.29`、`requests>=2.31` | 本地开发启动与测试环境依赖基线（pytest 需额外安装开发依赖 `pip install pytest httpx`） |

#### 18.4.3 原型 v1.1 关键节点与线上模块映射

原型中 O6 升级后的 **7 个播放器节点**（左侧导航树第 6.1 组「第三方视频播放器（MobileVLCKit / CcPlayer · O6）」）对应线上**同一个持久 `PlayerSession` 的不同状态投影**（线上切机位或手动切方向时只更新 `PlayerSession` 状态与 UI 属性，**不销毁重建播放器 VC，也不把页面跳转当成原型切模板**）：

| 原型节点 ID | 原型演示的特定场景 | 线上对应的 `PlayerSession` 状态判定条件（详见 §9.3 / §9.6 状态映射表） |
| --- | --- | --- |
| `N-PLAYER-LOADING` | 点击后先弹原生容器、片源解析/加载中 | `session.phase == .loading` |
| `N-PLAYER-ERROR` | 解析失败、403 重取失败或网络异常 | `session.phase == .error`（左上角恒为 ✕，提供「重试」与关闭） |
| `N-PLAYER-LOCAL` | 「已下载」本地视频播放（原型示例为横版素材自动横屏） | `session.source == .local`（线上按本地文件自身宽高执行同一 `applyAutoOrientation()`，横版横屏、竖版竖屏、方形竖屏，标识引擎不变） |
| `N-PLAYER-LANDSCAPE` | 横版视频（或手动覆盖为横屏）的横屏全屏布局 | `phase == .playing/.paused` 且 `landscapeMode == true`（非 loading/error/local 的常规命名区分，线上直接由同一布局控制器按 `landscapeMode` 渲染） |
| `N-PLAYER-PORTRAIT`【O6 新增节点】 | 竖版视频（9:16 `1080×1920`）自动竖屏全屏布局 | `phase` 播放/暂停中、`landscapeMode == false`、`manualOrientation == nil` 且当前项为竖版比例 |
| `N-PLAYER-ONLINE` | 在线视频手动覆盖方向态（原型示例：横版手动覆盖为竖屏播放） | `manualOrientation != nil`（手动覆盖当次有效，重开或换视频清空） |
| `N-PLAYER-MULTI` | 多视频 `视频 x / N` 与上/下一个机位切换（O4 P1 布局，原型示例 idx=1 为竖版机位） | `totalVideos > 1` 的 `PlayerSession` 多源播放态（展示 `视频 \(index+1) / \(totalVideos)` 切换控件，`switchToVideo` 逻辑见 §9.3） |

**其他核心原型交互映射提醒**：
- 原型左侧页面导航栏与「`goNode(...)` 跳节点」只是满足 Axure 式原型评审与全页面覆盖验收的**演示机制**；正式 App 里页面跳转全部来自真实用户动作（点底部 4 Tab、点下载按钮弹 M-01、点视频开 `PlayerSession`、点图开 P-10、点设置第 1 项开 P-07、点外链开 P-08），返回走 §3.3 的 `handleBack()` 优先级栈。
- 原型里「已恢复上次浏览内容」提示、M-01 默认全选与 0 项禁用、批量二次确认弹窗文案、D6 开关副标题、设置 15 项分组顺序均以原型 v1.1 + PRD v1.0 为视觉与交互验收参照；像素级视觉细节（间距、圆角、字号）在研发阶段出正式 UI 视觉稿时可在不改变布局结构与信息层级的前提下微调。

### 18.5 CI 契约一致性校验脚本（防双端跑偏）

建议在仓库放 `scripts/verify_contracts.py` 接入 CI（或提交前手动运行），自动检查最容易出现「一端改了另一端忘改」的问题：

```python
#!/usr/bin/env python3
"""跨端契约一致性静态校验（CI 必跑，退出码非 0 即阻断合并）。"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
errors = []

# 1. 校验 constants.json 是合法 JSON 且关键值正确（大小写红线！）
const = json.loads((ROOT / "shared/specs/constants.json").read_text(encoding="utf-8"))
assert const["storage"]["iosAlbumName"] == "x download", "iOS 相簿名必须是小写 x 的 'x download'"
assert const["storage"]["harmonySubDirName"] == "X download", "鸿蒙目录名必须是大写 X 的 'X download'"
assert const["download"]["autoDownloadDefault"] is False, "D6 立即下载默认必须为 false"
assert const["network"]["sendCrossSiteReferer"] is False, "红线：禁止向 CDN 发跨站 Referer"
assert const["player"]["squareDefaultOrientation"] == "portrait", "O6 方形视频默认竖屏"

# 2. 生成的常量代码与 constants.json 同步性校验（先把 gen_constants.py 产出的文件读出来比对）
swift_const = (ROOT / "apps/ios/XMediaDownloader/Core/AppConstants.swift").read_text(encoding="utf-8")
ark_const = (ROOT / "apps/harmony/entry/src/main/ets/core/AppConstants.ets").read_text(encoding="utf-8")
for label, txt in (("Swift", swift_const), ("ArkTS", ark_const)):
    if '"x download"' not in txt or '"X download"' not in txt:
        errors.append(f"{label} AppConstants 未同步包含正确大小写的相簿/目录名，请重新运行 scripts/gen_constants.py")
    if "parseCacheTtlSec" not in txt and "ParseCacheTtlSec" not in txt and "parseCacheTtl" not in txt:
        errors.append(f"{label} 缺少 parseCacheTtl 常量生成字段")

# 3. Info.plist 红线检查（不允许开全局 NSAllowsArbitraryLoads）
plist_text = (ROOT / "apps/ios/XMediaDownloader/Info.plist").read_text(encoding="utf-8")
m = re.search(r"<key>NSAllowsArbitraryLoads</key>\s*<(true|false)/>", plist_text)
if m and m.group(1) == "true":
    errors.append("Info.plist 禁止设置 NSAllowsArbitraryLoads = true（只允许 NSAllowsLocalNetworking）")

# 4. JS 脚本语法检查（调用 node --check）
import subprocess, tempfile
scripts_dir = ROOT / "shared/scripts"
if scripts_dir.is_dir():
    for js in scripts_dir.glob("*.js"):
        r = subprocess.run(["node", "--check", str(js)], capture_output=True, text=True)
        if r.returncode != 0:
            errors.append(f"注入脚本语法错误 {js.name}: {r.stderr[:300]}")

# 5. 后端关键契约单测快检提示（完整单测由 pytest 步骤跑）
if errors:
    print("契约一致性校验未通过：")
    for e in errors:
        print("  -", e)
    sys.exit(1)
print("契约一致性校验全部通过（constants 同步、目录大小写、ATS、JS 语法）。")
```

---

> **全文结语与下一步执行顺序建议**
> 1. 本文已与 **PRD v1.0 修订定稿（D1–D8、O1–O6、AC-01～AC-37）**、**交互原型 v1.1（70 节点）** 和 **本机 `twitter-video-api` 真实后端源码**逐项对齐，需求侧 14 项决策全部闭环，无遗留开放项。
> 2. 开工第一周先做两件事：**① 花 1–2 天把 `shared/specs`（常量、DDL、Bridge Schema）与本地 Mock Server 搭出来**（这样后端和双端客户端立刻可以并行开发，不必互相等接口）；**② 同时用最小 Demo 在真机上冲刺 S1–S4 预研门禁**，重点拿下 S1（冷启动快照回放）与 S2（鸿蒙 `X download` 子目录权限）这两个平台级最大不确定性。
> 3. 后端改动仅两处小补丁即可与 App 完整配合：`client.py` 的 `result_to_dict` 补 `media_items`（向后兼容）与 `main.py` 的可选 `TVD_API_KEY` 鉴权（`401 unauthorized` 统一格式），配套 Nginx HTTPS + 限流 + 隐藏文档页 + 回环端口绑定 + 10 分钟真实拨测。一切准备就绪后即可按第 17 章里程碑与 DoD 推进到真机交付。

