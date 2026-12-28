# 存档解密

![存档解密 v2.0.1](docs/release-banner-v2.0.1.svg)

网易版 Minecraft 存档解密/加密工具，iOS 与安卓双端同仓，当前版本 v2.0.1。
双端包名同为 `ci.kz.kotiya.savedecrypt`，存档全程在本机处理，不上传服务器。

- iOS：SwiftUI 原生，最低 iOS 26，未签名 IPA，需用 AltStore / Sideloadly
  以自己的 Apple ID 签名安装。
- 安卓：Kotlin + Jetpack Compose，最低安卓 12，固定签名，覆盖安装不冲突。

## 设计

v2.0.1 双端外观全部推掉重建，引擎不动。橙线设计：陶土橙钥匙齿线穿过
存档行、勾出锁扣弧，线即钥匙轨迹；浅色奶油纸、深色暖黑，衬线大标题、
大留白，深浅双版。手机模块化单栏、全原生控件，平板多栏。开屏引导首次
只看一遍，设置里可重看。内容页线条静止克制，只作点缀。

安卓界面双库：Mochi Compose 0.7.0 管主题令牌与正文实色卡/列表/设置，
Glasmio 0.1.7 管主按钮与底栏液态玻璃（菜单自研、非 Glasmio，其图标模块
已排除传递依赖、未使用）。iOS 用系统原生 Liquid Glass，不引第三方 UI 库。

## 功能

- 解密 / 加密双模式：网易加密存档解密导出 .mcworld 或 .zip；
  明文存档加密回写 .zip，自定义密钥或默认密钥。
- 加密扫描：入队即扫描加密 / 旧版加密 / 明文计数，识别世界名。
- 密钥提取：从 CURRENT 已知明文反推存档密钥，可复制、可分享；
  加密时也可手填 8 字节或 16 位十六进制密钥，留空用默认密钥。
- 存档损坏检测：只读检测不修改原文件，给出结论、建议与逐项结果；
  可自动检测，也可手动重新检测。
- 批量队列：多选或从文件管理器 / 分享菜单打开多个存档，逐个串行处理，
  单个失败不中断整批，可取消、可重试；完成后分享或保存结果。
- 记录：处理历史列表、搜索、详情与删除，结果文件状态如实显示。
- 设置：默认导出格式、完成后通知、自动检测损坏、重看引导、
  存储占用与清理、检查更新与关于。

核心原理：网易版在 LevelDB 文件前加魔数头 0x801D3001，正文用 8 字节
密钥循环 XOR（默认密钥 ASCII "88329851"）。解密后去掉外层文件夹与网易
config，重新打包为 .mcworld。旧版加密魔数 0x901D3001 只识别并报错，
不做解密。ZIP 读写为双端各自的系统框架实现。

## 构建

| 端 | 路线 | 说明 |
|---|---|---|
| iOS | Groundbox | `.github/workflows/build-ipa.yml` 在 Groundbox macOS runner 上用 XcodeGen 生成工程，构建未签名 IPA |
| 安卓正式包 | GitHub Actions 手动触发 | `.github/workflows/build-android.yml` 只手动触发，先跑引擎自检再构建；固定签名密钥只经 GitHub Actions Secrets 注入，不入仓库 |
| 安卓编译验证 | Colab / 本地 | 只作编译与界面验证；无签名密钥时产出的是 debug 签名包，不能覆盖升级正式包，不可当正式包分发 |

iOS 模拟器验收走 `.github/workflows/ios-simulator-acceptance.yml`
（手动触发，macOS 模拟器深浅双轮截图与入口点击断言）。

## 致谢

感谢上游项目 [NeteaseMcDencrypter](https://github.com/Jerbvsjhs/NeteaseMcDencrypter)
（作者 Jerbvsjhs，GPL-3.0）的开源工作，以及安卓版「网易存档解密」作者
重炮林杰。本应用为独立实现，功能上与其对齐：解密、加密、密钥提取、
加密扫描、损坏检测。

## 许可证

本项目以 [PolyForm Noncommercial License 1.0.0](LICENSE) 提供，并附带
排除 Anthropic 的附加条款：仅限非商业用途，商用需另行取得作者书面授权；
Anthropic, PBC 及其关联方、代理人未获任何授权。第三方组件按其各自
许可证使用，见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
此前版本曾以 GPL-3.0 提供，已按 GPL-3.0 取得的副本仍按 GPL-3.0 授权，
不追溯收回。

## 声明

本项目不是 NeteaseMcDencrypter 的分支（fork），未复制其任何代码；仅参考
其公开的存档格式研究（魔数头与 XOR 密钥原理），双端引擎与界面均为独立
编写。

本应用与网易、Mojang 及 Microsoft 无关，未获其背书。Minecraft 是
Mojang Synergies AB 的商标，此处仅用于说明工具处理的文件格式。
使用前请备份原存档。
