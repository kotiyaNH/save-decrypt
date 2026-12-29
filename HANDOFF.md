# 存档解密交接（倒序）

- 2026-12-29：2.0.8 方案B钥匙齿线双端落地（kotiya 批旧UI难看选B，本地未推送）：左竖齿线脊柱贯穿三页+引导，砍卡片胶囊平铺发丝线，零悬浮（主按钮进内容流黑白反色方角右箭头、状态并入进度下、底栏贴底发丝线+选中短线），大字页签+衬线大数字，设置七预设色带+选中短线，开关保留原生融入主题色，平板/横屏齿线另排。安卓 vc16 NATIVE真渲染35测88图对照预览过；iOS build10 parse13/13+对比度294项过。引擎三文件未动。未验：iOS完整编译/模拟器、真机玻璃与字宽。
- 2026-12-29：iOS 2.0.7/build9 批（night207 ios-audit+theme-perf iOS 项全修，未推送未构建，安卓/引擎未动）：Max 横屏判档加 iPad 设备+非 compact 高不误入三栏；去 12% 假进度（只按完成项算）；队列行补 button trait+accessibilityAction 可 VoiceOver 选中；派生芯片底补 selected、muted 走芯片兜底（七预设芯片@选中底 4.02–4.25→≥4.75，扫色 15122 色复算过）；删 glassTint/raised/input 死字段；取色拖动不挂整壳弹簧；弹簧三处触发（状态进度条 isRunning、检测条目/记录行入场 stagger、ModePicker 入场）；文案 6 条对齐（记录空状态/导入说明按扩展名、加密副标题、清理标题含副本、引导第三页、去 en 本地化声明）+后台通知大存档如实文案双处；清理删文件移后台线程（pending 主线程冻结快照）；钥匙齿线深浅混到对画布/卡 ≥3:1；主题派生按线条色缓存+设置色块直用 lineHex；进度发布节流（阶段变或 ≥0.005）。Swift parse 全过，类型检查/真机未验。
- 2026-12-29：安卓 2.0.7/vc15（night207 安卓审计+主题性能真问题全修，未推送未构建正式包，引擎/iOS未动）：状态行/信任行实底胶囊防压字；页内主/次按钮改实底派生色（空backdrop中灰像禁用、禁用白字3.4一并根治，删除类danger字）；横屏悬浮层压缩（inset124→104、底栏64→56、主按钮48、信任行隐藏）；引导标题手动断行、游荡线alpha0.95→0.38齿15dp、横屏继续/跳过并排、返回回上一帧；假进度12%改真值0%；主题/深浅切换整套表面色320ms渐变；分段传高52命中48；编辑态去箭头+复选框清语义整行承载；360详情紧凑间距删除钮首屏露出；muted芯片派生补芯片合成底（含选中底）自定义浅黄绿不再<4.5；文案处理成功/结果文件占用/清理全部结果与副本、加密副题随模式；搜索框改派生色占位深色可读；rememberReducedMotion真缓存；stagger带键不重播。
- 2026-12-29：2.0.6 修打开闪退。根因安卓玻璃自采样递归：sampled层内玻璃控件采host backdrop把录制中layer画回自己native崩；引导页在host外读不到backdrop抛异常。修：sampled与引导覆盖emptyBackdrop，overlay底栏保真模糊。Robolectric NATIVE复现exit139→修后出图。iOS主题派生审计无崩点。vc14/build8。
- 2026-12-28：2.0.5 批（kotiya 真机报选睡莲背景不变）：双端加黑白灰预设真中性、全部预设+自定义背景配套派生（画布/卡/侧栏/底栏玻璃/文字/选中随色相轻染单源公式、状态色保留）、对比度全表≥4.75、设置文案同步。安卓 vc13/iOS build7，未推送未构建。
- 2026-12-28：2.0.3 批（23条全仓审计）：芯片/深卡对比度派生下限补全部承载底≥4.7、iOS横屏放开+紧凑版式、zoom转场、全仓扫修色块勾/滑杆/禁用态/tint/命中区。安卓vc11/iOS build5。签名旧钥仓库外备份待kotiya确认。
- 2026-12-28：iOS 2.0.3/build5 批（在 2.0.2 未提交改动上叠加，未推送未构建）：强调文字色四类底（纸/卡/选中/芯片14%合成底）全部≥4.7 重算六预设+derived 多背景迭代，warning 浅色加深；全仓同类扫修选中标签/tint/进度/虚线框/破坏性按钮/节标题/LabeledContent 值/占位符对比，命中区补 44（检测汇总行/跳过/分段控件等）；iPhone 横屏解锁方向+compact 紧凑版式三页限宽640；记录行 zoom 转场（减少动态降级）。
- 2026-12-28：安卓 2.0.3/vc11 批（在 2.0.2 未提交改动上叠加，未推送
  未构建，iOS/引擎未动）：对比度根治——派生 deep 白字阈值 4.5→4.8
  （与 iOS 同口径），textLight/textDark 下限补芯片合成底（文字色
  alpha0.14 叠白卡/奶油纸/内容行底与深卡/暖黑/内容行底）≥4.7；
  陶土写死 Deep B9552F→B5532E（白字 4.948）、DeepText A84A28→9C4525
  （芯片奶油底原 4.453）；浅色 danger B03A2E→A8372C（芯片行底原
  4.486）；色块白勾改 sdOnColor 取对比高者；滑杆轨道改 accentText/
  controlBorder；主按钮禁用白字 alpha0.72、禁用行文字降 muted。
  记录详情 AnimatedContent 弹簧缩放+淡入模拟 zoom（不用实验性
  SharedTransitionLayout，理由见 RecordsModule 注释），减少动态只淡入。
  引导游荡线封 30fps（帧间隔≥33ms 才推进）。
- 2026-12-28：v2.0.1 正式版已发布 Latest（双包 build3/vc9，头图）。2.0.2 批：双端外观颜色自定义（陶土橙默认+五套莫奈+自定义选色，持久化全应用跟随）、安卓手机适配全改（页边单层24/横屏不误判平板/限宽居中/底栏悬浮安全区/大字体换行，simrig 17 张真渲染验收）、双端弹簧动画、引擎 CRC 漏验根治（kotiya 解禁一处，21/21 复测，iOS 本就验 CRC）、proguard 删整包 -dontwarn 只保空桩类。引擎 Java 新哈希 4016e68c。
- 2026-12-28：安卓手机适配全面重做+弹簧动画（2.0.2/vc10 批次，未推送
  未构建）：手机内容双层边距 40dp 改单层页边 24dp；横屏手机不再误判
  平板（判档加高≥600dp），横屏内容限宽 640dp 居中、底栏限宽 560dp；
  底栏改悬浮胶囊（安全区内、底部留 12dp，内容底部预留 116dp、大字体
  自动加大），状态行大字体 FlowRow 换行不截断。弹簧动画统一
  spring(dampingRatio=0.8, stiffness=500)：页面切换 AnimatedContent
  位移+淡入、底栏选中块滑动+图标放大、卡片展开 SdExpand/animateContentSize、
  弹窗弹簧缩放、列表 stagger、进度/芯片/色块/引导帧与进度条；
  减少动态开启降级淡入。simrig 安卓线本地真渲染改前（vc9）/改后各
  17 张四档截图（K20 393×873/小屏 360×640/大字体 1.3/横屏 873×393）
  全过，本地 Kotlin 编译通过；截图在
  ~/workspace/save-decrypt-rebuild/phone-adapt/{before,after}/screenshots/。
  本地坑：Java 网络全 reset，依赖走 file:// 本地仓补齐；Gradle worker
  daemon 连不上 localhost，javac 排除后手动编译引擎类；graphics.path
  原生库 bionic 版在 JVM 加载不了，本地截图用空 stub .so（不入仓）。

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
