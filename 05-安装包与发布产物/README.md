# XDL 安装包与发布产物

[v1.1.2 发布页](https://github.com/qqhaodong/XDL/releases/tag/v1.1.2) 提供以下三个安装包和 [SHA-256 校验清单](https://github.com/qqhaodong/XDL/releases/download/v1.1.2/SHA256SUMS.txt)。

| 平台 | 版本 | 源码 | 安装包 |
| --- | --- | --- | --- |
| iOS 16+ | 1.1.2（202612300948） | [a5c3ccc](https://github.com/qqhaodong/XDL/tree/a5c3ccc25fd950bc503f88c38c5cc9593401976e) | [未签名 IPA](https://github.com/qqhaodong/XDL/releases/download/v1.1.2/XMediaDownloader-iOS16-unsigned-latest.ipa) |
| HarmonyOS NEXT API 12+ | 1.1.2（202612300948） | [89fa0a3](https://github.com/qqhaodong/XDL/tree/89fa0a3c23e4a131954de2bf503ebf684e46feb6) | [未签名 HAP](https://github.com/qqhaodong/XDL/releases/download/v1.1.2/XMediaDownloader-HarmonyOS-unsigned-latest.hap) |
| Android 10+ · ARM64 | 1.1.2（202612300948） | [6ee8103](https://github.com/qqhaodong/XDL/tree/6ee81039a177751b2936cb7c453727eef5f1f6a6) | [已签名兼容测试版 APK](https://github.com/qqhaodong/XDL/releases/download/v1.1.2/XDL-1.1.2-arm64-compat.apk) |

## 安装说明

### iOS

将未签名 IPA 导入 AltStore、Sideloadly 或其他签名工具，用自己的 Apple 开发者证书和描述文件签名后安装。支持 iOS 16 及以上。

### HarmonyOS NEXT

用 DevEco Studio 配置适用于 `com.personal.xdlbrowser` 和目标设备的签名证书及描述文件，签名后使用 `hdc install -r <已签名的.hap>` 安装。也可直接打开 [鸿蒙工程](https://github.com/qqhaodong/XDL/tree/89fa0a3c23e4a131954de2bf503ebf684e46feb6)，配置自动签名后运行。

### Android

兼容测试版仅含 ARM64 原生库，适用于 Android 10 及以上。APK 已通过 v1、v2、v3 验签，证书与 v1.1.1 发布页中的 Android 1.0.0 兼容包一致。安装其他来源或自行编译的版本时，覆盖安装要求证书一致。需要 x86_64 支持时，可在 [Android 工程](https://github.com/qqhaodong/XDL/tree/6ee81039a177751b2936cb7c453727eef5f1f6a6) 中执行 `./gradlew assemblePreview`。

## 下载校验

下载后在 macOS 运行 `shasum -a 256 文件名`，核对对应的值。若三个安装包和校验清单都在同一目录，运行 `shasum -a 256 -c SHA256SUMS.txt` 即可一次核对。

| 文件名 | SHA-256 |
| --- | --- |
| `XMediaDownloader-iOS16-unsigned-latest.ipa` | `bcdeb62f31ed629845c57b9d197045f8c3442abce43b4597d36baa810180993f` |
| `XMediaDownloader-HarmonyOS-unsigned-latest.hap` | `6a9a2ed81df9783eaf55058a4fd4ea81e2f958c53a41a004b58ce33d255e3a3a` |
| `XDL-1.1.2-arm64-compat.apk` | `ef5aae1247bdb7be8b204603233ee566158108892db638770f7863ea92a42361` |

iOS 模拟器通过 31 项测试，Android 通过 11 项单元测试。鸿蒙发布包和测试包均编译成功，下载逻辑通过模拟系统接口的本地测试。本版尚未在三端真机上验证。

[查看本次更新](https://github.com/qqhaodong/XDL/releases/tag/v1.1.2) · [上一版安装包](https://github.com/qqhaodong/XDL/releases/tag/v1.1.1)
