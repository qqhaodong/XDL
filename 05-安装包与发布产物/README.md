# 安装包与发布产物

[v1.1.1 发布页](https://github.com/qqhaodong/XDL/releases/tag/v1.1.1) 提供以下安装包和 SHA-256 校验值。

| 平台 | 版本 | 下载 | 安装说明 |
| --- | --- | --- | --- |
| iOS 16+ | 1.1.1（202612282054） | [未签名 IPA](https://github.com/qqhaodong/XDL/releases/download/v1.1.1/XMediaDownloader-iOS16-unsigned-latest.ipa) | 使用自己的证书签名后安装。 |
| HarmonyOS NEXT API 12+ | 1.1.1（202612282054） | [未签名 HAP](https://github.com/qqhaodong/XDL/releases/download/v1.1.1/XMediaDownloader-HarmonyOS-unsigned-latest.hap) | 在 DevEco Studio 中配置自己的签名后安装。 |
| Android 10+ · ARM64 | 1.0.0（202612282056） | [已签名兼容测试版 APK](https://github.com/qqhaodong/XDL/releases/download/v1.1.1/XDL-1.0.0-arm64-compat.apk) | 使用调试签名，支持 arm64-v8a。 |

## 侧载安装方式

### iOS 未签名包
用你自己的签名工具（如 Sideloadly、AltStore、轻松签、全能签等）导入 `XMediaDownloader-iOS16-unsigned-latest.ipa`，配置你自己的 Apple 开发者证书签名后安装到 iPhone。

### HarmonyOS 未签名包
HAP 必须通过签名后才能安装到 HarmonyOS 设备：
1. 若你有华为开发者账号：下载 `XMediaDownloader-HarmonyOS-unsigned-latest.hap`，在 DevEco Studio 的签名工具/配置中为你的调试证书与 Profile 签名后，执行 `hdc install -r <签名后的.hap>`。
2. 若直接用源码最省心：切到 [`harmony` 分支](https://github.com/qqhaodong/XDL/tree/harmony) 用 DevEco Studio 打开并开启自动签名，一键构建安装到连接设备。

### Android ARM64

下载 `XDL-1.0.0-arm64-compat.apk`（27,282,381 字节）。它使用与原测试版相同的调试证书，包含 v1、v2、v3 签名。已在 Android 15 ARM64 模拟器验证全新安装和覆盖安装。鸿蒙上的卓易通仍待真机验证。

如需 x86_64 支持，可在 [Android 分支](https://github.com/qqhaodong/XDL/tree/17a24acd7e812068ef5546962a4670827783ddbb) 运行 `./gradlew assemblePreview`。需要自行签名时，运行 `./gradlew assembleRelease` 获取未签名 APK。

## 版本与校验

2026-12-28 的 [v1.1.1 发布页](https://github.com/qqhaodong/XDL/releases/tag/v1.1.1) 同时提供三个独立工程的安装包。iOS 和鸿蒙是 1.1.1（202612282054），Android 是 1.0.0（202612282056）。当前源码提交分别为 `2c3e2a2`、`4836243`、`17a24ac`。详见 [研发技术文档](../02-技术方案与研发文档/研发技术文档-X媒体浏览器与下载器-v1.1.1.md)。

下表列出 GitHub 上三个附件的原始 SHA-256。下载后可在 macOS 使用 `shasum -a 256 文件名` 比对。

| 当前附件 | SHA-256 |
| --- | --- |
| `XMediaDownloader-iOS16-unsigned-latest.ipa` | `38aad82d53a75d1287b40ca7997839e168e97321bd08302c140a8d2018e6f713` |
| `XMediaDownloader-HarmonyOS-unsigned-latest.hap` | `1205a72dc5faf8bce7eec88209fb157e53fc1e173a01ec06e544e6a07d69ae83` |
| `XDL-1.0.0-arm64-compat.apk` | `4df7be062d3159c86b2a8b7a494e69ad31146f9fc8d119227b50f578d4f8c498` |
