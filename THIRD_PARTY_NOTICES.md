# 第三方声明

本项目自身代码以 PolyForm Noncommercial 1.0.0 并附带排除 Anthropic 条款
授权（见 LICENSE）；此前以 GPL-3.0 取得的副本仍按 GPL-3.0 授权，不追溯
收回。以下第三方组件归各自作者所有，按其许可证使用。

## 上游致谢

- [NeteaseMcDencrypter](https://github.com/Jerbvsjhs/NeteaseMcDencrypter)
  （作者 Jerbvsjhs，GPL-3.0）：网易版存档加密格式（魔数头、XOR 密钥）的
  公开研究。本应用为独立实现，不是其分支（fork），未复制其代码。
- 安卓版「网易存档解密」作者重炮林杰：功能对齐参考。

## 安卓界面库（Apache License 2.0）

安卓版界面使用以下第三方库，均按 Apache License 2.0 授权，
许可证全文见 https://www.apache.org/licenses/LICENSE-2.0 ：

- [Mochi Compose](https://github.com/feice11/mochi-compose) 0.7.0
  （作者 feice11）：主题令牌与正文组件。
- [Glasmio](https://github.com/NEORUAA/Glasmio) 0.1.7
  （作者 NEORUAA）：主按钮与底栏液态玻璃（菜单自研、非 Glasmio；
  未使用其图标模块 glasmio-icons，该模块已排除传递依赖，不随 APK 分发）。

## 安卓运行时依赖（Apache License 2.0）

以下库随 APK 分发，版权归 The Android Open Source Project、JetBrains
及各贡献者所有，许可证全文见 https://www.apache.org/licenses/LICENSE-2.0 ：

- AndroidX Compose（compose-bom 2026.09.00：ui、ui-graphics、material3）
- AndroidX Activity Compose 1.13.0
- AndroidX Core 1.13.0
- Kotlin 协程 kotlinx-coroutines-android 1.9.0（JetBrains）

## 构建工具（不随应用分发）

- Gradle Wrapper 脚本（Apache License 2.0，脚本内含许可证头）
- XcodeGen（MIT，仅 CI 生成工程）
- GitHub Actions 官方 actions（MIT，仅 CI）

## iOS

iOS 版仅使用 Apple 系统框架（SwiftUI、Foundation 等），无第三方依赖。

## 图标

应用图标为本项目自绘像素图（草方块造型 + 锁），非 Minecraft 原版贴图。
