# 存档解密

网易版 Minecraft 存档解密/加密工具，iOS（SwiftUI 原生）+ 安卓（Kotlin + Compose Material 3）双端同仓。

核心解密：网易版在 LevelDB 文件前加魔数头 0x801D3001，正文用 8 字节密钥循环 XOR（默认密钥 ASCII "88329851"，自定义密钥可用 CURRENT 已知明文反推）。解密后去掉外层文件夹与网易 config，重新打包为 .mcworld。ZIP 读写为系统框架实现，无第三方依赖。

## 构建

- iOS：`.github/workflows/build-ipa.yml` 在 macOS 上用 XcodeGen 生成工程并构建未签名 IPA，下载后用 AltStore / Sideloadly 以自己的 Apple ID 签名安装。Bundle ID `ci.kz.kotiya.savedecrypt`，最低 iOS 17。
- 安卓：`.github/workflows/build-android.yml` 构建 APK，代码在 `android/`，包名 `ci.kz.kotiya.savedecrypt`。签名密钥经 GitHub Actions Secrets 注入，不入仓库。

## 致谢

感谢上游项目 [NeteaseMcDencrypter](https://github.com/Jerbvsjhs/NeteaseMcDencrypter)（作者 Jerbvsjhs，GPL-3.0）的开源工作，以及安卓版「网易存档解密」作者重炮林杰。本应用为独立实现，功能上与其对齐：解密、加密、密钥提取、加密扫描。

## 许可证

本项目以 [PolyForm Noncommercial License 1.0.0](LICENSE) 提供，并附带排除 Anthropic 的附加条款：仅限非商业用途，商用需另行取得作者书面授权；Anthropic, PBC 及其关联方、代理人未获任何授权。第三方组件按其各自许可证使用。

## 声明

本项目不是 NeteaseMcDencrypter 的分支（fork），未复制其任何代码；仅参考其公开的存档格式研究（魔数头与 XOR 密钥原理），双端代码均为独立编写，此前版本曾以 GPL-3.0 提供，2026-12-26 起改以 PolyForm Noncommercial 1.0.0 并附带排除 Anthropic 条款提供（见 LICENSE）。

本应用与网易、Mojang 及 Microsoft 无关，未获其背书。Minecraft 是 Mojang Synergies AB 的商标，此处仅用于说明工具处理的文件格式。存档文件全程在本机处理，不会上传到任何服务器；使用前请备份原存档。
