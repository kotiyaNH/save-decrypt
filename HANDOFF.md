# 存档解密交接（倒序）

- 2026-12-28：kotiya 定 Groundbox 只剩 $1.95 不付费省着用，公开仓 iOS 切 GitHub macOS 免费通道，Groundbox 只留私有仓/急构建；构建攒批、本地先验一次成功。本仓 build-ipa 已改 runs-on: macos-26。安卓 vc8 打开闪退根因：SfSymbolStub.kt 类名 SfSymbolStubKt 与引用 SfSymbolKt 对不上，已加 @file:JvmName 对齐升 vc9；验包须核对 dex 定义类名=引用类名。

- 2026-12-28：重建首编双端失败已修（iOS run #6：闭包 self.state、
  List(selection:) iOS 不可用改按钮行、inboxDirectory 主 actor 隔离；
  安卓 run #8：animateColorAsState 导入包名应为
  androidx.compose.animation）。失败记录删除后重建。
- 2026-12-28：双端外观全部推掉重建（v2.0.1，kotiya 已批准预览）。
  引擎不动：iOS DecryptEngine.swift / ZipArchive.swift、安卓
  SaveDecryptEngine.java 三文件哈希锁定，重建前后须一致。旧外观全拆，
  按 140 条功能清单逐项对照重建，功能一项不少、不留旧残留；橙线钥匙齿
  设计（陶土橙、奶油纸/暖黑、衬线大标题、深浅双版、无圆点），手机
  模块化单栏全原生、平板多栏，开屏引导首次一遍、设置可重看。系统下限
  升 iOS 26 / 安卓 12，安卓引入 Mochi Compose 0.7.0 + Glasmio 0.1.7
  （排除 glasmio-icons 传递依赖）。配套同步：README×2、第三方声明、
  发布横幅与说明草稿（docs/）、workflow（删 groundbox-trial 试跑；
  build-ipa 保持 Groundbox；build-android 改只手动触发、JDK 21；
  模拟器验收保持 macos-26 手动触发）。待双端构建验包，正式版发布
  等 kotiya 点头，未发布。
- 2026-12-28：iOS 模拟器验收接入（simrig 落地试跑）。project.yml 加
  SaveDecryptUITests（bundle.ui-testing）+ 显式 scheme；ContentView 加
  无障碍标识（homeRoot/tabDecrypt/tabHistory/tabSettings/外壳按钮/statusBar/
  restorePanel，只加标识不改逻辑）；UITests/SimAcceptanceUITests.swift
  （等开屏→首屏断言→三页逐个点+画面变化断言→外壳死按钮扫描→横屏明说
  未验分支）；.github/workflows/ios-simulator-acceptance.yml 手动触发
  （macos-26、XcodeGen 生成、深浅双轮、崩溃日志 artifact）。
  双端版本号已统一 v2.0.1 并入库，横幅 docs/release-banner-v2.0.1.svg
  随重建批次按橙线重做。
