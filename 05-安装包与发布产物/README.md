# 安装包与发布产物

GitHub Releases（**[v1.1.0 发布页](https://github.com/qqhaodong/XDL/releases/tag/v1.1.0)**）中**只保留两个未签名客户端安装包**，方便任何人使用自己的开发者证书或第三方自签工具签名后安装：

| 文件 | 说明 |
| --- | --- |
| `XMediaDownloader-iOS16-unsigned-latest.ipa` | **未签名 iOS 1.1.0 客户端**：已剥离主程序与 `MobileVLCKit` 签名、移除 `embedded.mobileprovision` 与 `_CodeSignature`，支持 **iOS 16.0+** |
| `XMediaDownloader-HarmonyOS-unsigned-latest.hap` | **未签名 HarmonyOS 1.1.0 客户端**：由 harmony 分支最新源码构建（工程基线 API 12+），未经任何调试签名 |

## 侧载安装方式

### iOS 未签名包
用你自己的签名工具（如 Sideloadly、AltStore、轻松签、全能签等）导入 `XMediaDownloader-iOS16-unsigned-latest.ipa`，配置你自己的 Apple 开发者证书签名后安装到 iPhone。

### HarmonyOS 未签名包
HAP 必须通过签名后才能安装到 HarmonyOS 设备：
1. 若你有华为开发者账号：下载 `XMediaDownloader-HarmonyOS-unsigned-latest.hap`，在 DevEco Studio 的签名工具/配置中为你的调试证书与 Profile 签名后，执行 `hdc install -r <签名后的.hap>`。
2. 若直接用源码最省心：切到 [`harmony` 分支](https://github.com/qqhaodong/XDL/tree/harmony) 用 DevEco Studio 打开并开启自动签名，一键构建安装到连接设备。
