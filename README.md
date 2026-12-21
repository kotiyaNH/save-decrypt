# 存档解密

网易版 Minecraft 存档解密/加密工具，iOS（SwiftUI 原生）+ 安卓（Kotlin + Compose Material 3）双端同仓。

核心解密：网易版在 LevelDB 文件前加魔数头 0x801D3001，正文用 8 字节密钥循环 XOR（默认密钥 ASCII "88329851"，自定义密钥可用 CURRENT 已知明文反推）。解密后去掉外层文件夹与网易 config，重新打包为 .mcworld。ZIP 读写为系统框架实现，无第三方依赖。

## 构建

- iOS：`.github/workflows/build-ipa.yml` 在 macOS 上用 XcodeGen 生成工程并构建未签名 IPA，下载后用 AltStore / Sideloadly 以自己的 Apple ID 签名安装。Bundle ID `ci.kz.kotiya.savedecrypt`，最低 iOS 17。
- 安卓：`.github/workflows/build-android.yml` 构建 APK，代码在 `android/`，包名 `ci.kz.kotiya.savedecrypt`。签名密钥经 GitHub Actions Secrets 注入，不入仓库。

## 致谢

感谢上游项目 [NeteaseMcDencrypter](https://github.com/Jerbvsjhs/NeteaseMcDencrypter)（作者 Jerbvsjhs，GPL-3.0）的开源工作，以及安卓版「网易存档解密」作者重炮林杰。本应用为独立实现，功能上与其对齐：解密、加密、密钥提取、加密扫描。
