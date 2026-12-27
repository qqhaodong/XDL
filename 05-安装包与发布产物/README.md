# 安装包与发布产物

为避免 Git 主分支历史膨胀以及第三方打包二进制附带本机证书私钥材料，**打包好的安装包统一发布在本仓库的 GitHub Releases**，不在 `main` 分支直接存放 IPA/HAP 二进制文件。

## 最新版本下载（v1.0.0）

发布页：**[GitHub Releases · v1.0.0](https://github.com/qqhaodong/XDL/releases/tag/v1.0.0)**

| 文件 | 说明 |
| --- | --- |
| `XMediaDownloader-iOS16-unsigned-latest.ipa` | **纯无签名 iOS 包**（已去除主程序与 `MobileVLCKit` 签名、移除 `embedded.mobileprovision` 与 `_CodeSignature`），适合任意用户用自有 P12/描述文件或全能签、AltStore 等工具自签安装 |
| `XMediaDownloader-iOS16-AdHoc-signed.ipa` | 已签名 Ad Hoc 包（`app.purple8165.xigua1981`），仅授权发布时绑定的指定 iPhone UDID |
| `XMediaDownloader-HarmonyOS-signed-com.personal.xdlbrowser.hap` | HarmonyOS 调试签名包（`com.personal.xdlbrowser`），仅授权指定华为真机 UDID；其他设备安装请下载源码用 DevEco 自行签名 |
| `xdl-project-overview.mp4` | 14 分 36 秒 1080p 完整项目讲解视频（仓库内 `03-方案汇报与演示/` 亦保留同名源视频） |
| `xdl-ios-demo.mp4` | iOS 真机功能演示短片（README 内嵌） |
| `xdl-harmony-demo.mp4` | HarmonyOS 真机功能演示短片（README 内嵌） |

## 侧载安装方式

### iOS 无签名包
用你自己的签名工具（如 Sideloadly、AltStore、轻松签、全能签等）导入 `XMediaDownloader-iOS16-unsigned-latest.ipa` 签名后安装到 iPhone。要求系统 **iOS 16.0+**。

### HarmonyOS 调试包（仅限已授权 UDID 的本测试机）
```bash
hdc install -r XMediaDownloader-HarmonyOS-signed-com.personal.xdlbrowser.hap
```
其他华为设备安装：请切换到 `harmony` 分支（或在主分支 `04-源码工程/x-media-downloader/apps/harmony`），用 DevEco Studio 配置你自己的调试签名后构建安装。
