# X 媒体浏览器与下载器（iOS / HarmonyOS 原生工程）

> 平台：iOS 16.0+（个人侧载）｜ HarmonyOS NEXT，API 12+（开发者调试签名）
> Bundle ID / bundleName 双端统一：`com.personal.xdlbrowser`
> 架构基线：**内置解析引擎（App 进程内原生直接运行）—— 无自建后台网络服务、无服务器 Base URL 配置、无 API Key**。

本目录为两端**真实可编译的原生工程源码**（不是原型代码）。两端共用同一套业务注入脚本、数据库建表 SQL、常量规范与测试夹具，保证业务规则、错误码、文件命名、去重语义与交互流程完全一致。

---

## 1. 整体架构与 Monorepo 目录

```
x-media-downloader/
├── README.md                         # 本文件：架构、构建、侧载签名、续签与验收说明
├── shared/                           # 双端共享单一事实源（Single Source of Truth）
│   ├── specs/
│   │   ├── constants.json            # 全部共享常量（阈值、TTL、URL、状态枚举、默认开关）
│   │   └── db-schema-v1.sql          # 4 张表 DDL：download_tasks(34列) / snapshot_index / web_session_state / app_kv
│   ├── scripts/                      # 注入 X 网页的 7 个 JS 脚本（桥适配、样式守卫、DOM 采集、媒体 Hook、快照、锚点、路由守卫）
│   ├── licenses/                     # 第三方库许可证与声明（MobileVLCKit、CcPlayer、IjkPlayer）
│   └── fixtures/                     # 解析与快照测试夹具
├── scripts/
│   ├── gen_constants.py              # 由 constants.json 生成双端常量文件（AppConstants.swift / AppConstants.ets）
│   ├── sync_web_scripts.py           # 同步 7 个 JS、建表 SQL、许可证文件到 iOS 与鸿蒙资源目录
│   ├── generate_xcodeproj.py         # 生成 Xcode 工程（输出 XML plist，含 Embed Frameworks + CodeSignOnCopy）
│   ├── run_core_tests_macos.py       # iOS 核心生产 Swift 代码 macOS 原生编译与测试执行器（无需模拟器运行时）
│   └── run_harmony_core_tests_node.py# 鸿蒙生产 ArkTS 代码 Node 实跑测试器（含真实上游解析与 CDN Range 206 集成测试）
├── apps/
│   ├── ios/                          # iOS 原生工程（Swift + SwiftUI + UIKit 桥接，MVVM / 单一状态源）
│   │   ├── XMediaDownloader.xcodeproj
│   │   ├── Vendor/MobileVLCKit.xcframework  # VideoLAN 官方 3.7.3 动态框架（含设备 arm64 与模拟器切片）
│   │   ├── XMediaDownloader/         # 35 个生产 Swift 源文件
│   │   └── XMediaDownloaderTests/    # XCTest 单测与 Fixtures
│   └── harmony/                      # HarmonyOS 原生工程（ArkTS + ArkUI，API 12 基线）
│       ├── AppScope/                 # bundleName = com.personal.xdlbrowser
│       ├── entry/src/main/ets/       # 全部 ArkTS 生产源码
│       ├── entry/src/ohosTest/       # Hypium 单元测试（含 TestAbility / OpenHarmonyTestRunner）
│       └── build-profile.json5       # compatibleSdkVersion / targetSdkVersion 均为 5.0.0(12)
```

### 内置解析引擎（两端进程内一致）

`ParseEngine` 原生实现在各 App 进程内部，不启动任何本地 HTTP 服务，也不请求任何自建后端。每次视频解析按以下三步直连上游公开解析站 `https://twittervideodownloader.com`：

1. **`GET /en/`**：使用独立隔离的 Cookie Jar（绝不附带 X 的 Cookie），读取 `Set-Cookie` 中的 `csrftoken`，从 HTML 提取隐藏字段 `csrfmiddlewaretoken` 与 `gql`。
2. **`POST /download`**：携带上游 Cookie（追加 `cloudflares=<当前秒级时间戳>`）与同域 `Referer: https://twittervideodownloader.com/en/`、`Origin: https://twittervideodownloader.com`，表单提交 `csrfmiddlewaretoken` / `tweet`（规范化后的推文 URL）/ `gql`。
3. **解析结果 HTML**：从 `id="download-section"` 起按 `<div class="card-header">` 切分为若干组（第 `i` 组对应 `media_index = i`），从 `<a href="https://video.twimg.com/..." data-filename="宽x高:mp4">` 提取各档位直链与尺寸（不依赖属性书写顺序），提取组内 `pbs.twimg.com` 封面缩略图；组内按像素面积 `(w*h, h, w)` 选出 `best`。

关键保护机制：
- **会话与缓存**：上游会话 TTL 20 分钟；解析结果缓存 4 分钟（240s）；上游请求最小间隔 ≥ 1.1s（节流）；**同一规范化推文 URL 的在途请求自动合并（单飞）**，无论是否 `refresh=true` 均只发一次上游 POST。
- **错误码统一**：`invalid_url`（非法/非白名单域名，本地拦截不调上游）、`no_video`（推文无视频/已删除/上游 `/error` 页）、`quality_not_found`、`media_not_found`、`upstream_error`（含超时、HTTP 403/419/429/5xx 换会话重试后仍失败、开发者模拟故障）。
- **CDN 直链直连与续传**：下载与播放直连 `video.twimg.com` / `pbs.twimg.com`，**仅带常规 User-Agent 与 `Accept: */*`，绝不携带跨站 Referer 或 Cookie**。
  - 收到 `206`：严格校验 `Content-Range` 起点等于本地 `.part` 字节数，总大小取 `Content-Range` 的分母（绝不用分片长度 `Content-Length`），从偏移处追加写入。
  - 收到 `200`（忽略 Range）：截断清空 `.part` 从 0 重下。
  - 收到 `403`（直链过期）：视频自动调用 `ParseEngine.refreshedURL` 重新解析最多 2 次后从**原字节偏移**继续下载（不清零已下进度）；图片按 `name=orig` → `name=4096x4096` → `name=large` 三档阶梯降级，换档时清空 `.part` 重下（内容已变不能拼接）。
- **t.co 短链**：支持 `t.co` 短链先展开再规范化；域名白名单严格后缀匹配（`x.com` / `.x.com` / `twitter.com` / `.twitter.com`，拦截 `x.com.evil.com` 钓鱼域名）。

---

## 2. 本次已完成的编译与运行验证结果（如实记录）

验证时间：2026-12-26，验证机器：本机 macOS（Apple Silicon）。

| 验证项 | 命令 / 方式 | 结果 |
|---|---|---|
| iOS 模拟器 SDK 编译 | `xcodebuild -project apps/ios/XMediaDownloader.xcodeproj -scheme XMediaDownloader -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build` | **`BUILD SUCCEEDED`** |
| iOS 真机 SDK 编译 | 同上，`-sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` | **`BUILD SUCCEEDED`** |
| iOS XCTest 测试包构建 | `xcodebuild ... -sdk iphonesimulator CODE_SIGNING_ALLOWED=NO build-for-testing` | **`TEST BUILD SUCCEEDED`** |
| iOS 核心生产代码运行测试 | `python3 scripts/run_core_tests_macos.py`（直接编译未改动的 15 个生产 Swift 文件为 macOS 原生可执行程序并运行断言与 SQLite 对账） | **59/59 通过，`ALL_CORE_TESTS_PASSED`** |
| iOS `.app` 产物检查 | 检查 DerivedData 中编译出的 `XMediaDownloader.app` | `MobileVLCKit.framework` 已嵌入 `Frameworks/`（带 `CodeSignOnCopy`）、7 个注入脚本与 `db-schema-v1.sql` 均在包内；`Info.plist` 仅竖屏、相册读写与添加权限文案、ATS 禁任意 HTTP、无后台模式 |
| 鸿蒙主包 HAP 构建 | DevEco `hvigorw.js --mode module -p module=entry@default assembleHap --no-daemon` | **`BUILD SUCCESSFUL`**，产出 `entry-default-unsigned.hap`（约 59 MB，含 Ijk 原生 `.so`） |
| 鸿蒙测试包构建 | 同上，`-p module=entry@ohosTest assembleHap --no-daemon` | **`BUILD SUCCESSFUL`**，产出 `entry-ohosTest-unsigned.hap`（包含全部 Hypium 单测） |
| 鸿蒙 API 12 兼容性检查 | 全量编译时 hvigor 会扫描所有调用的 `@since` 版本是否超出 `compatibleSdkVersion` | **0 条超出 API 12 的版本警告**（已剔除所有 API 14/15/24/26 才引入的同步接口，统一使用 API 9–12 接口） |
| 鸿蒙核心代码与实网集成测试 | `python3 scripts/run_harmony_core_tests_node.py`（原样转译生产 `.ets` 代码，用 Node HTTPS 桥接 `http.createHttp` 跑真实上游） | **61/61 通过，`ALL_HARMONY_CORE_AND_NETWORK_TESTS_PASSED`** |

鸿蒙 Node 实跑集成测试中的真实网络结果（非模拟数据）：
- `ParseEngine.selfCheck()`：真实请求上游首页与令牌提取成功（约 1.1s）。
- 真实 2 视频推文（SpaceX `2131794819584491979`）：解析出 **2 个独立视频分组**（约 800ms），两组封面缩略图互不串号；第二次调用命中 4 分钟缓存（`cached=true`）。
- 并发单飞合并：同时发起两个 `parse(refresh=true)` 请求，`totalRequests` 计数只增加 **1**（此测试在开发过程中发现并修复了鸿蒙版在途合并条件写错分支的真实 Bug）。
- CDN 无 Referer Range 下载：直连返回 **HTTP 206**，`Content-Range: bytes 0-1023/65171547` 起点与分母校验通过。
- 开发者「模拟上游故障」开关：开启后本地直接抛出 `upstream_error`，验证图片不被视频失败连累的降级链路。

### 本机工具链客观限制（需在你的真机环境完成最后一步）

1. **iOS 模拟器未安装 OS 运行时**：本机 Xcode 27.2 装有 `iPhoneOS` 与 `iPhoneSimulator` 编译 SDK，但 `xcrun simctl list runtimes` 为空，因此无法在本机启动模拟器运行 App 或执行 XCTest 测试宿主。已用「模拟器 + 真机 SDK 双编译链接通过 + 测试包 `build-for-testing` 通过 + macOS 原生运行未改动的生产 Swift 核心代码 59/59 通过」替代验证核心逻辑。**真机侧载安装与真机 S1–S4 验收需在你的 iPhone 上执行**。
2. **鸿蒙交付为未签名 HAP**：本机 DevEco 未配置你的华为开发者调试证书（`.p12`）与调试 Profile（`.p7b`），hvigor 编译提示 `No signingConfig found for product default`，产物为 `*-unsigned.hap`。请按第 4 节在 DevEco 中勾选「Automatically generate signature」自动签名后用 `hdc install -r` 安装到真机。同时本机未连接鸿蒙真机/模拟器，Hypium `entry-ohosTest-unsigned.hap` 已完成编译打包，在真机上的执行命令见第 6 节。

---

## 3. 双端工程构建命令速查

### 3.1 同步共享资源（修改 `shared/` 后执行）

```bash
cd x-media-downloader
python3 scripts/gen_constants.py        # 重新生成 AppConstants.swift / AppConstants.ets
python3 scripts/sync_web_scripts.py     # 同步 JS 脚本、db-schema-v1.sql、许可证文本到两端
```

> 平时直接开发不需要重跑 `generate_xcodeproj.py`，它已生成好工程文件；如果新增了 Swift 文件需要自动加入 Xcode 工程，可重新运行 `python3 scripts/generate_xcodeproj.py`（输出 XML plist，自动包含 MobileVLCKit 的 `Embed Frameworks` 与 `CodeSignOnCopy`）。

### 3.2 iOS 命令行构建

```bash
cd x-media-downloader/apps/ios

# 模拟器 SDK 编译（免签名）
xcodebuild -project XMediaDownloader.xcodeproj -scheme XMediaDownloader \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build

# 真机 SDK 编译（免签名验证编译链接）
xcodebuild -project XMediaDownloader.xcodeproj -scheme XMediaDownloader \
  -sdk iphoneos -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build

# 核心逻辑测试（无需模拟器运行时，直接执行生产 Swift 核心代码）
cd ../.. && python3 scripts/run_core_tests_macos.py
```

> 说明：工程构建参数中 `OTHER_SWIFT_FLAGS` 已包含 `-Xfrontend -disable-sandbox`（本机沙箱环境编译 Swift 宏如 `@State` 必需）、`ENABLE_DEBUG_DYLIB = NO`（代码在主二进制中便于测试宿主加载）。在本机终端直接 `xcodebuild` 同样兼容。

### 3.3 HarmonyOS 命令行构建

```bash
export DEVECO_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk
export NODE=/Applications/DevEco-Studio.app/Contents/tools/node/bin/node
export HVIGOR=/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw.js

cd x-media-downloader/apps/harmony

# 首次拉取依赖（@seagazer/ccplayer@1.1.2 与 @ohos/ijkplayer@2.0.13）
./oh_modules/.bin/ohpm --version 2>/dev/null || /Applications/DevEco-Studio.app/Contents/tools/ohpm/bin/ohpm install --all

# 构建主包 HAP（未配置签名证书时输出 unsigned HAP）
$NODE $HVIGOR --mode module -p module=entry@default assembleHap --no-daemon

# 构建 Hypium 测试包 HAP
$NODE $HVIGOR --mode module -p module=entry@ohosTest assembleHap --no-daemon
```

产物路径：
- 主包：`apps/harmony/entry/build/default/outputs/default/entry-default-unsigned.hap`（签名后为 `entry-default-signed.hap`）
- 测试包：`apps/harmony/entry/build/default/outputs/ohosTest/entry-ohosTest-unsigned.hap`（签名后为 `entry-ohosTest-signed.hap`）

鸿蒙核心逻辑测试（在本机直接实跑生产 `.ets` 代码，含真实网络集成测试）：

```bash
python3 scripts/run_harmony_core_tests_node.py
```

---

## 4. 侧载安装、开发者签名与覆盖续签 SOP（红线：固定 Bundle ID、绝不先卸载）

### 4.1 iOS：Xcode 真机直装与免费个人证书 7 天续签

1. **环境**：Xcode 15+（已在 Xcode 27.2 验证编译），iPhone 系统 **iOS 16.0 及以上**，手机开启「设置 → 隐私与安全性 → 开发者模式」。
2. **打开工程**：双击 `apps/ios/XMediaDownloader.xcodeproj`。
3. **配置个人签名**：
   - 选中 Project → Target `XMediaDownloader` → **Signing & Capabilities**。
   - 勾选 **Automatically manage signing**，在 Team 下拉选择你的 Apple ID（没有团队列表则先在 Xcode → Settings → Accounts 添加 Apple ID）。
   - **Bundle Identifier 保持 `com.personal.xdlbrowser`**。若你的 Apple ID 个人团队提示该 ID 已被占用（默认 ID 可能与他人冲突），改成你自己的专属固定 ID（例如 `com.你的名字.xdlbrowser`），**改定之后永远不要再改，也不要卸载重装**。
   - 确认 **Deployment Target = 16.0**（工程已预置，Xcode 建议值列表支持）。
4. **真机运行**：用数据线连接 iPhone 并信任电脑，顶部选择你的 iPhone，点击 Run（▶︎）。首次安装若提示「不受信任的开发者」，到 iPhone「设置 → 通用 → VPN 与设备管理」中信任你的开发者证书。
5. **导出 IPA 用侧载工具安装（可选）**：
   - 用 Xcode 连接手机 Run 一次生成签名包，或 `Product → Archive` 后 Distribute App → Custom → Development 导出 `.ipa`。
   - 也可使用 **Sideloadly / AltStore / SideStore** 选择该 `.ipa` 并用你的 Apple ID 签名安装。
6. **第三方框架签名检查（已预置）**：`MobileVLCKit.xcframework` 以 Embed Frameworks 方式嵌入，并设置了 `CodeSignOnCopy`——Xcode 自动签名时会自动用你选择的 Team 证书重新签名该动态框架，不会出现嵌套框架证书不匹配问题。
7. **7 天到期覆盖续签（核心 SOP）**：
   - 免费 Apple ID 个人证书有效期 **7 天**。App 内置了读取安装包内 `embedded.mobileprovision` 中 `ExpirationDate` 的检查（设置第 15 项展示有效期；到期前 3 天在首页显示提醒横幅并发送一次本地提醒通知）。
   - **续签方法**：到期前（或到期后打不开 App 时），直接用**同一个 Bundle ID + 同一个 Apple ID**，通过 Xcode 连接手机点 Run，或在 AltStore / Sideloadly / SideStore 里点 Refresh / 导入原 IPA 覆盖安装。
   - **绝对不要先长按删除/卸载 App**：卸载会清空本地数据库（所有下载记录）、沙箱内尚未导出的 `.part` 临时文件以及浏览快照。覆盖安装后所有下载记录与已下载文件完整保留。

### 4.2 HarmonyOS：DevEco 自动调试签名与 `hdc install -r` 覆盖安装

1. **环境**：DevEco Studio（已在 DevEco 自带 SDK 26.0.1 工具链 + `compatibleSdkVersion: 5.0.0(12)` 下编译通过），真机为 HarmonyOS NEXT（API 12 及以上），手机开启开发者模式与 USB 调试，电脑配置好 `hdc`（位于 DevEco `sdk/default/openharmony/toolchains/` 下）。
2. **打开工程**：DevEco → Open → 选择 `apps/harmony` 目录，等待 ohpm 依赖同步完成（依赖已锁定为 API 12 兼容版本：`@seagazer/ccplayer@1.1.2`、`@ohos/ijkplayer@2.0.13`，切勿升级到要求 API 13/14 的 1.1.3+/1.2.x 版本）。
3. **配置调试签名**：
   - 菜单 **File → Project Structure → Project → Signing Configs**。
   - 勾选 **Automatically generate signature**（自动签名），登录你的华为开发者账号，工具会自动生成调试证书与 Profile 并写入 `build-profile.json5` 的 `signingConfigs`。
   - **bundleName 固定 `com.personal.xdlbrowser`**（与 `AppScope/app.json5` 一致）。
4. **签名构建与覆盖安装**：
   - 可直接在 DevEco 点 Run 真机运行；或用命令行构建后用 `hdc` 覆盖安装：

```bash
export DEVECO_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk
/Applications/DevEco-Studio.app/Contents/tools/node/bin/node \
  /Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw.js \
  --mode module -p module=entry@default assembleHap --no-daemon

# 找到签名后的 HAP（DevEco 自动签名后默认生成带 -signed 的产物）
HAP=entry/build/default/outputs/default/entry-default-signed.hap
# 覆盖安装（-r = replace，保留沙箱数据库、未完成任务和浏览快照！）
hdc install -r "$HAP"

# 若输出文件名为默认位置，亦可指定路径：
hdc list targets    # 确认识别到真机
```

5. **调试 Profile 到期续签**：
   - 华为开发者调试证书/Profile 到期后应用无法启动。重新在 DevEco **Project Structure → Signing Configs** 点自动签名刷新 Profile，重新构建后用 **`hdc install -r`** 覆盖安装。
   - **切勿执行 `hdc uninstall com.personal.xdlbrowser` 再安装**：`hdc uninstall` 会清空应用全部沙箱数据，导致下载记录和未完成 `.part` 丢失。
6. **在真机上运行 Hypium 测试包（可选）**：
   - 在 DevEco 中右键 `entry/src/ohosTest/ets/test/List.test.ets` → **Run**，DevEco 会自动构建签名测试包并在真机执行 8 组核心测试用例并输出到控制台。
   - 或手动对测试包签名后执行 `hdc shell aa test -b com.personal.xdlbrowser -m entry_test -s unittest OpenHarmonyTestRunner`（测试模块需在设备上保持安装状态）。

---

## 5. 十条工程红线与实现对照

| # | 红线规则 | iOS 实现位置 | HarmonyOS 实现位置 |
|---|---|---|---|
| 1 | 切 Tab / 详情返回 / 关播放器看图**严禁 reload**；返回只走 `goBack` / `backward` | `RouterCoordinator.handleBack` / `WebContainerManager`（`ZStack` 常驻 `homeBox`/`searchBox`） | `AppRouter.handleBack`（C1→C7 优先级状态机）+ `Index.ets`（Home/Search 常驻挂载，`Visibility` 切换，`initialSrc` 挂载后不变） |
| 2 | 正片**禁止网页 `<video>` 播放**与网页 Fullscreen API；使用第三方播放器 | `PlayerViewController`（MobileVLCKit），`30-media-hook.js` 拦截 `requestFullscreen` / `webkitEnterFullscreen` | `PlayerPage` + `HybridPlayerEngine`（`CcPlayer.setPlayer(IjkIPlayerBridge)` 接管 Ijk 内核渲染至 XComponent），注入脚本拦截网页全屏 API |
| 3 | **纯图推文零解析请求**；图片不被视频解析失败连累 | `MediaAssembler.build`（`hasVideoDom == false` 走纯图直接装配） | `MediaAssembler.ets`（同一份业务逻辑） |
| 4 | 组内 `media_index` 取 `best`；`media_index` 只数视频 1..M | `ParseHTMLParser` / `VideoGroup.best`（像素面积最大） | `ParseHTMLParser.ets` / `VideoGroup.best()`（单测验证组间顺序与封面独立） |
| 5 | CDN 请求**仅常规 UA + Accept，不带跨站 Referer/Cookie** | `TransferEngine` 显式清空 Referer 与 Cookie，关闭 `httpCookieStorage` | `TransferEngine.ets` 不设置 Referer/Cookie；`IjkIPlayerBridge` 的 `setDataSourceHeader` 仅放入 `User-Agent` |
| 6 | `autoDownload`（是否立即下载）**默认 false**，仅在入队瞬间读取一次；开关切换绝不影响存量任务 | `SettingsStore.setAutoDownload` 只持久化标志；`DownloadDB.enqueueBatch` 在事务内读一次 `autoDownload` | `SettingsStore.setAutoDownload` 与 `DownloadDao.enqueueBatch`（D6 规则注释与实现一致，测试断言默认 false 与手动开始不受限） |
| 7 | Range `206` 校验起点且总大小取分母；`200` 截断重下；403 刷新续传不清偏移 | `RangeSupport.makePlan` + `TransferWorker` | `RangeSupport.ets` + `TransferWorker`（`fileIo.lseek` 定位写偏移）+ `DownloadScheduler` |
| 8 | X Cookie 只存安全存储（Keychain / Asset Store） | `CookieVault`（Keychain `SecItem`） | `CookieVault.ets`（`@kit.AssetStoreKit` `asset.addSync` / `querySync` / `removeSync`） |
| 9 | iOS 相簿精确小写 **`x download`**；鸿蒙子目录大写 **`X download`**（D1 不支持时降级并如实展示路径）；DB 提交成功后才删 `.part`；`pendingAuth` 零流量重导出 | `StorageExporter`（`.readWrite` 权限、绑定 `albumLocalId`、WebP 失败自动转 PNG 兜底、PhotoKit 删除被取消则一行记录不删） | `StorageExporter.ets`（`DocumentViewPicker` 选目录 + `fileShare.activatePermission` 授权 + 创建 `X download` 子目录失败自动落根目录并更新 `harmonyUsingSubDir` 标签，DB 提交后才 `unlinkSync` `.part`） |
| 10 | 固定 Bundle ID 覆盖续签勿卸载；JSBridge 域与方法白名单 | `SigningInspector` 读 `embedded.mobileprovision`；`BridgeGateway` + `BridgeValidator` 四道防线 | `SettingsView` 附续签说明入口与文档 SOP；`XdlBridgeProxy` 用原生 `controller.getUrl()` 校验域名（不信 JS 自报 origin）+ 15 个方法白名单 + 参数边界 + 4 次/秒限流与 500ms 去重 |

### JSBridge 双端协议（两端行为一致）

- JS 统一调用 `window.__xdlBridgeSend(method, params)` 返回 Promise（`00-bridge-adapter.js`）。
- iOS：通过 `WKScriptMessageHandlerWithReply` 异步回复信封字典 `{ ok: true, data: ... }`。
- 鸿蒙：通过 `javaScriptProxy` 将 `XdlBridgeProxy` 注册为 `window.xdlBridge`，`methodList: ['postMessage']` **同步返回 JSON 字符串信封**；`00-bridge-adapter.js` 检测到明确 `ok === true/false` 立即 resolve。
- **P-05 登录页容器**：只注入 `00-bridge-adapter.js` 且代理层只允许 `nav.*` 方法，不注入下载按钮与媒体采集脚本；登录态通过原生定时轮询 Cookie 判定（每 1.2s），登录成功自动关闭登录层并回到精确目标页。
- **P-08 外链页容器**：`ExternalWebHost` **完全不注册 `javaScriptProxy`、不注入任何业务脚本**（只保留纯只读浏览与系统外链协议拦截）。

---

## 6. 页面与设置项对照

### 底部固定 4 Tab
1. **推文（Home）**：常驻 `x.com/home` Web 容器，左上标题/右上「通知」入口（未登录引导登录）/「刷新」按钮，冷启动快照恢复提示条。
2. **搜索（Search）**：常驻 `x.com/explore` Web 容器，与推文容器隔离且切 Tab 零重载。
3. **下载（Downloads）**：双列表并存保留各自滚动位置，分段控件 `正在下载 (N)` / `已下载 (M)`；「管理」进入批量模式（全选/取消全选、批量暂停、批量下载二次确认含可执行/跳过数量统计与非 Wi-Fi 确认、批量删除二次确认带「同时删除已保存的原文件」开关）。
4. **设置（Settings）**：4 组结构如下。

### 设置 4 组明细（与 iOS 对齐，鸿蒙第 15 项按规则处理）

- **第一组（账号与通知）**：X 通知入口、当前账号（@handle 与 UID / 未登录去登录）、退出登录 / 切换账号（二次确认明确提示清理 Cookie 与快照但保留下载记录和文件）。
- **第二组（下载与存储）**：是否立即下载（D6 开关，默认关闭）、默认下载清晰度（子页）、同时下载任务数（子页 1/2/3/4）、仅 Wi-Fi 下载、保存位置（iOS 固定相簿 `x download` 与相册权限检查；鸿蒙为选择目录按钮 + `X download` 子目录与 D1 降级路径如实展示）、存储占用明细（子页）、清理浏览快照（二次确认）、**第 11 项「内置解析引擎自检」**（检测按钮 + 实时返回延迟与状态文案）。
- **第三组（关于与法律）**：开源许可证（含许可证全文阅读子页）、使用与版权说明、侧载/续签说明入口、版本号（**第 14 项：2 秒内连点 5 次进入开发者设置**）。
- **第四组（第 15 项签名有效期）**：
  - **iOS**：能读取到 `embedded.mobileprovision` 的 `ExpirationDate` 时显示「侧载签名有效期」，并展示续签说明入口。
  - **鸿蒙**：系统未提供无需解析证书链即可直接读取调试 Profile 有效期的公开接口，按规则**读不到就不显示第 15 项有效期行**；续签说明入口（`renew` 子页）在第三组固定可见，提供完整覆盖安装续签 SOP。
- **开发者设置子页**（连点版本号进入）：内置解析引擎运行统计（请求数、缓存命中、失败次数、最近耗时、刷新按钮）、清空 4 分钟解析缓存、**模拟上游故障开关**（用于测试部分失败容错）、查看与导出**已脱敏诊断日志**（200 条环形缓冲，自动脱敏 `auth_token`/`ct0`/`csrftoken`/`cookie` 等敏感值）、清理本地临时缓存说明。**完全没有后端 Base URL 或 API Key 配置项**。

### 其他完整 UI / 弹窗层
- **M-01 媒体选择弹窗**：2 列网格卡片（封面、序号角标、清晰度、引用媒体标签、`队列中` 蓝标、`已下载过` 绿标）；全部不可选时的空态提示；单个可选媒体无失败占位时跳过弹窗直接入队并 Toast 提示；部分视频解析失败时展示失败占位卡（不可勾选）与「重试」按钮，**重试成功原位 1:1 替换槽位并自动勾选**，取消弹窗丢弃草稿零入库。
- **统一确认框**：所有危险或二次确认动作共用（含删除原文件开关与说明文案）。
- **P-05 登录覆盖层 / P-07 通知页 / P-08 外链只读页**：均带原生顶栏返回与刷新/关闭按钮，纳入统一返回优先级（通知子路由先在容器内后退一层）。
- **Toast 动作**：「查看」「去下载」「去登录」等按钮直接跳转对应页面。

---

## 7. 真机验收清单（S1–S4 建议核对项）

请在真机签名安装后按以下顺序验收：

### S1 架构与登录链路
1. 设置 → 内置解析引擎自检：点击「检测」显示「引擎就绪 · 上游首页与令牌获取成功 · xxx ms」；开发者设置中确认无 Base URL / API Key 输入项。
2. 未登录状态点击「推文」或「搜索」Tab：弹出 P-05 官方登录页（顶部提示原生不读取密码）；完成账号密码与两步验证后 1.2s 内自动关闭登录页并进入目标时间线。
3. 强杀 App 重新冷启动：自动免登录进入（Cookie 从 Keychain / Asset Store 回填）；顶部出现快照恢复提示，首屏从本地快照快速呈现后提示「已恢复上次浏览内容」。
4. 在推文详情页点击系统返回手势/返回键：只走 `goBack` 退回上一层，不重新加载首页、不回到顶部（搜索关键词场景同理）。

### S2 下载业务与 D6 规则
1. 默认「是否立即下载」为关闭状态：点击单图推文卡片下载按钮 → 直接入队为「已暂停（待手动开始）」并 Toast 提示「去下载」；去下载页点「继续」→ **不受总开关关闭影响**正常下载。
2. 打开「是否立即下载」：新入队任务立即开始下载；切换该开关确认**存量暂停任务不会被自动启动、存量下载任务不会被暂停**。
3. 纯图多图推文点击下载：弹出 M-01（不触发任何上游视频解析请求），默认勾选全部图片；图文混合推文与多视频推文（如 SpaceX 多视频）确认每个视频分组 `media_index` 对应正确的视频与各自封面。
4. 开发者设置打开「模拟上游故障」→ 点击图文混合推文下载：M-01 中图片正常可选、视频显示「视频解析失败」占位；关闭模拟故障后点占位卡「重试」，视频原位变成可选清晰度并自动勾选。下载图片与视频正常完成。
5. 暂停一个正在下载的视频 → 继续 → 文件从原偏移续传不重头；下载完成后再删除任务时取消勾选「同时删除已保存的原文件」→ 原文件保留、记录移除；勾选后原文件一并删除（iOS 会弹系统照片删除确认框，取消则记录也不删）。

### S3 第三方播放器 O6 与看图器
1. 点击视频卡片（或已下载视频点播放）：100ms 内打开原生全屏播放器（先显示封面模糊背景与 ✕），**网页视频不出声且关闭后也不自动恢复播放**；第三方播放器角标显示 MobileVLCKit（iOS）或 CcPlayer + Ijk（鸿蒙）。
2. 横屏视频（宽>高）自动横屏，竖屏视频（高>宽）自动竖屏，方形默认竖屏；点「⇄ 横屏/⇄ 竖屏」手动切换后尺寸回报不抢回手动选择。
3. 多视频推文播放时点「上一个/下一个」或左右滑切换：**切换后清除手动方向覆盖**，按新视频宽高自动判定方向，且不会关闭播放器窗口。
4. 双击快进（或 `+10s` 按钮）、倍速切换、静音切换可用；关闭播放器时恢复竖屏并释放解码资源（七步幂等关闭，连按两次返回或 `✕` 不会崩栈）。
5. 点击多图推文的图片：打开原生看图器，左右滑翻页（无循环回跳）、双指 1–5x 缩放、双击 2.5x、放大后拖动不翻页、未放大下滑关闭；右上角点「下载当前原图」为当前页自成单图批次入队，**查看器不关闭、页码不变**。

### S4 存储导出与数据安全
1. iOS 下载完成后打开系统「照片」App：确认存在精确小写相簿 **`x download`** 且文件在其中；鸿蒙在文件管理器所选目录下确认子目录 **`X download`**，若子目录不可用时设置页与提示如实展示降级目录路径。
2. 打开「仅 Wi-Fi 下载」并切到移动数据：进行中的任务变为「等待 Wi-Fi」并暂停；手动点「继续」会提示是否本次使用移动数据；切回 Wi-Fi 后自动继续（手动暂停的项不会被误拉起）。
3. 下载中杀进程再打开 App：启动对账后，手动暂停项保持暂停，其他运行中任务按规则恢复或标记系统重启暂停，`.part` 字节数与数据库对账一致。
4. 设置 → 退出并切换账号：二次确认后 X Cookie、Keychain/Asset Store 凭据、浏览快照全部清空并回到登录页；下载 Tab 中的**已下载记录与文件完整保留**。

---

## 8. 开源组件与许可证说明

| 组件 | 版本 | 许可证 | 用途 | 许可证全文位置 |
|---|---|---|---|---|
| MobileVLCKit | 3.7.3（VideoLAN 官方二进制） | LGPL-2.1 | iOS 原生第三方视频播放器（动态框架嵌入，随附 LICENSE 与 NEWS） | `shared/licenses/MobileVLCKit-*`（App 设置 → 开源许可证内可查看全文） |
| CcPlayer | 1.1.2（锁定最后一个 API 12 兼容版） | Apache-2.0 | HarmonyOS 播放器控制层/状态与媒体源接口 | `shared/licenses/CcPlayer-Apache2-LICENSE.txt` |
| IjkPlayer (`@ohos/ijkplayer`) | 2.0.13（API 12 兼容） | LGPLv2.1 or later | HarmonyOS 视频解码内核（绑定至 CcPlayer 驱动） | `shared/licenses/IjkPlayer-*` |

许可证文件已随 App 打包并在「设置 → 开源许可证」页面内提供全文阅读入口。
