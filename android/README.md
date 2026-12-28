# 存档解密（安卓版）

网易版 Minecraft 存档解密/加密，安卓原生（Kotlin + Jetpack Compose），
与 iOS 版同仓，当前版本 v2.0.1，最低安卓 12。

- 包名 `ci.kz.kotiya.savedecrypt`，固定签名（密钥只经 GitHub Actions
  Secrets 注入，不入仓库；每版同一把，覆盖安装不冲突）。
- v2.0.1 外观全部推掉重建，引擎不动：橙线设计，陶土橙钥匙齿线穿过
  存档行、勾出锁扣弧；浅色奶油纸、深色暖黑，衬线大标题、深浅双版。
  手机模块化单栏、全原生控件，平板多栏。开屏引导首次只看一遍，
  设置里可重看。
- 界面双库：Mochi Compose 0.7.0 管主题令牌与正文实色卡/列表/设置，
  Glasmio 0.1.7 管主按钮与底栏液态玻璃（菜单自研、非 Glasmio，
  其图标模块已排除传递依赖、未使用）。
- 功能与 iOS 版一致：解密/加密双模式、加密扫描、密钥提取与复制分享、
  自定义/默认密钥、存档损坏检测（只读）、批量队列、记录搜索与详情、
  设置与存储清理、完成后通知、从文件管理器/分享打开、完成后保存到
  指定位置与分享。
- 引擎 `SaveDecryptEngine.java` 与 iOS 版同逻辑：魔数头 0x801D3001 +
  8 字节循环 XOR，默认密钥 `88329851`，自定义密钥从 CURRENT 已知明文
  反推；旧版加密魔数 0x901D3001 只识别报错；解密导出剥网易 config 与
  外层文件夹。大存档逐文件流式处理，ZIP 路径穿越与解压上限有防护。

## 构建

正式包走 GitHub Actions 工作流 `.github/workflows/build-android.yml`
（仓库根目录），只手动触发（push 不自动触发）：先跑
`engine-test/EngineTest.java` 引擎自检，再构建带固定签名的 APK。
签名密钥只在 GitHub Secrets 里，所以正式包只能在这条通道出。

Colab 与本地构建只作编译和界面验证：没有签名密钥时产出的是 debug
签名包，不能覆盖升级正式包，不可当正式包分发。

图标与 iOS 版同源：1024 原图 + 草方块/锁分层以 base64 文本入库
（`app/src/main/icon-*.png.b64`），构建时解码生成各密度 mipmap 与
自适应图标 foreground，background 纯黑。

## 致谢

- 解密原理与上游工具：Jerbvsjhs / NeteaseMcDencrypter（GPL-3.0）。
  本应用为独立实现，不是其分支，未复制其代码。
- 安卓原版作者：重炮林杰。

## 许可证

本项目以 PolyForm Noncommercial License 1.0.0 并附带排除 Anthropic
条款提供，见仓库根目录 [LICENSE](../LICENSE)；第三方组件声明见
[THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)。此前版本曾以
GPL-3.0 提供，已按 GPL-3.0 取得的副本仍按 GPL-3.0 授权。
