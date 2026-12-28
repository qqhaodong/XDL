# XDL 安卓客户端

当前版本为 **1.0.0（202612282056）**。请在 Android 10 及以上的 ARM64 设备上安装 [已签名的兼容测试版 APK](https://github.com/qqhaodong/XDL/releases/download/v1.1.1/XDL-1.0.0-arm64-compat.apk)。x86_64 设备可从源码构建 Preview 版。工程使用 Java、Android Views、AndroidX WebKit 和 LibVLC。

## 浏览和下载

- 底部四个页签依次为「推文」「搜索」「下载」「设置」。推文和搜索各自保留网页状态。通知入口在「设置」的「消息与账号」中。
- 搜索页右上角的「重置」会直接打开 [X 探索页](https://x.com/explore)，退出当前快照回放。推文首页保留普通刷新。
- 点网页中的视频进入原生播放器。轻点画面可隐藏或恢复控件，隐藏时连续点击只唤出控件。控件可见时双击画面左侧或右侧可后退或前进 10 秒。播放器支持手动旋转、倍速、静音、切换清晰度和下载。图片可缩放和左右切换。
- 在推文中选择媒体和清晰度后，默认暂停入队。开启「是否立即下载」后，新任务直接进入下载队列。播放器内的下载按钮会立即发起下载。
- 「正在下载」右上角的「开始下载」会恢复所有暂停任务、重试下载失败的任务。「全部暂停」保留文件进度。「管理」用于选择部分任务并批量操作。若已开启「仅 Wi-Fi 下载」，使用移动网络需要单独确认。
- 已完成的相同媒体再次下载时需要确认，确认后保留原文件。视频和图片分别写入系统相册的 `Movies/x download` 和 `Pictures/x download`。删除记录时可选择是否同时删除原文件。

## 构建

使用 JDK 17 和 Android SDK 35，在分支根目录运行以下命令。首次构建需要访问 Gradle、Google Maven 和 Maven Central。

```sh
./gradlew testDebugUnitTest
./gradlew assemblePreview
./gradlew assembleCompat
./gradlew assembleRelease
```

| 产物 | 用途 |
| --- | --- |
| `app/build/outputs/apk/preview/app-preview.apk` | 供本地安装测试，使用当前机器的 Android 调试签名 |
| `app/build/outputs/apk/compat/app-compat.apk` | ARM64 兼容测试包，使用与 Preview 相同的调试证书，包含 v1、v2、v3 签名 |
| `app/build/outputs/apk/release/app-release-unsigned.apk` | 未签名，不能直接安装。发布前使用自己的长期证书签名 |

同一个包名覆盖安装时需要保持签名一致。版本名、构建号和支持的架构可在 [app/build.gradle](app/build.gradle) 查看。

### 出现「安装包解析异常」时

下载后先核对文件大小和[发布页](https://github.com/qqhaodong/XDL/releases/tag/v1.1.1)的 SHA-256。兼容包仅包含 ARM64 库，并提供传统 JAR 签名信息。已在 Android 15 ARM64 模拟器验证全新安装和从原测试版覆盖安装。鸿蒙上的卓易通仍需真机验证。

使用 Android SDK Build Tools 验证兼容包时，可执行以下命令。参数 `23` 用来额外检查 v1 签名，不改变应用的最低系统版本。输出中 v1、v2、v3 都应为 `true`，`native-code` 应仅列出 `arm64-v8a`。

```sh
apk=app/build/outputs/apk/compat/app-compat.apk
apksigner verify --verbose --print-certs --min-sdk-version 23 "$apk"
aapt2 dump badging "$apk" | grep '^native-code:'
```

## 运行与测试范围

登录使用 X 官方网页。应用不会从登录表单读取密码。网页会话由系统 WebView 管理，登录窗口没有媒体桥接。视频解析会将公开推文的规范链接传给 `twittervideodownloader.com`，不会发送 X 网页的 Cookie。请仅下载自有或已获授权的媒体。

单元测试覆盖任务状态、恢复记录、媒体标识、横竖视频清晰度选择和大小显示。模拟器测试使用本地网页和本地媒体验证操作流程。真实账号验证、不同厂商的后台任务限制及真机兼容性需要单独验证。

[项目文档与其他平台说明](PROJECT.md) · [依赖许可证](app/src/main/assets/licenses)
