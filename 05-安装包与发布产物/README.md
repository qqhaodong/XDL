# 安装包与发布产物

[v1.1.1 发布页](https://github.com/qqhaodong/XDL/releases/tag/v1.1.1) 提供以下安装包和 SHA-256 校验值。

| 平台 | 版本 | 下载 | 安装说明 |
| --- | --- | --- | --- |
| iOS 16+ | 1.1.1（202612282054） | [未签名 IPA](https://github.com/qqhaodong/XDL/releases/download/v1.1.1/XMediaDownloader-iOS16-unsigned-latest.ipa) | 使用自己的证书签名后安装。 |
| HarmonyOS NEXT API 12+ | 1.1.1（202612282054） | [未签名 HAP](https://github.com/qqhaodong/XDL/releases/download/v1.1.1/XMediaDownloader-HarmonyOS-unsigned-latest.hap) | 在 DevEco Studio 中配置自己的签名后安装。 |
| Android 10+ · 64 位 | 1.0.0（202612282056） | [可安装测试版 APK](https://github.com/qqhaodong/XDL/releases/download/v1.1.1/XMediaDownloader-Android-1.0.0-202612282056-preview.apk) | 使用调试签名，可直接安装测试。 |
| Android 10+ · 64 位 | 1.0.0（202612282056） | [未签名 APK](https://github.com/qqhaodong/XDL/releases/download/v1.1.1/XMediaDownloader-Android-1.0.0-202612282056-unsigned.apk) | 供开发者自行签名。 |

## 侧载安装方式

### iOS 未签名包
用你自己的签名工具（如 Sideloadly、AltStore、轻松签、全能签等）导入 `XMediaDownloader-iOS16-unsigned-latest.ipa`，配置你自己的 Apple 开发者证书签名后安装到 iPhone。

### HarmonyOS 未签名包
HAP 必须通过签名后才能安装到 HarmonyOS 设备：
1. 若你有华为开发者账号：下载 `XMediaDownloader-HarmonyOS-unsigned-latest.hap`，在 DevEco Studio 的签名工具/配置中为你的调试证书与 Profile 签名后，执行 `hdc install -r <签名后的.hap>`。
2. 若直接用源码最省心：切到 [`harmony` 分支](https://github.com/qqhaodong/XDL/tree/harmony) 用 DevEco Studio 打开并开启自动签名，一键构建安装到连接设备。

### Android 64 位

普通测试请选择文件名以 `-preview.apk` 结尾的版本。它使用调试签名，支持 `arm64-v8a` 和 `x86_64`。以 `-unsigned.apk` 结尾的版本需要开发者自行签名。覆盖安装须与已安装版本保持相同签名。详情见 [Android 分支](https://github.com/qqhaodong/XDL/tree/android)。

## 版本与校验

2026-12-28 的 [v1.1.1 发布页](https://github.com/qqhaodong/XDL/releases/tag/v1.1.1) 同时提供三个独立工程的安装包。iOS 和鸿蒙是 1.1.1（202612282054），Android 是 1.0.0（202612282056）。同名版本里带 `previous` 的附件供历史对照。当前源码提交分别为 `2c3e2a2`、`4836243`、`76e0f33`。详见 [研发技术文档](../02-技术方案与研发文档/研发技术文档-X媒体浏览器与下载器-v1.1.1.md)。

下表是重新签名之前的 SHA-256。下载后可在 macOS 使用 `shasum -a 256 文件名` 比对。

| 当前附件 | SHA-256 |
| --- | --- |
| `XMediaDownloader-iOS16-unsigned-latest.ipa` | `38aad82d53a75d1287b40ca7997839e168e97321bd08302c140a8d2018e6f713` |
| `XMediaDownloader-HarmonyOS-unsigned-latest.hap` | `1205a72dc5faf8bce7eec88209fb157e53fc1e173a01ec06e544e6a07d69ae83` |
| `XMediaDownloader-Android-1.0.0-202612282056-preview.apk` | `d85c1c44fd0db63acc8c5da63a5a84b9f797e1ccdb41899e98535f59c4f91d1c` |
| `XMediaDownloader-Android-1.0.0-202612282056-unsigned.apk` | `3bd6a109081f08de8be998358ca8b12295d34133cc1fd5e1fd3bdaa955e5b922` |
