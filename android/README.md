# 存档解密（安卓版）

网易版我的世界存档解密/加密，安卓原生（Kotlin + Compose Material 3），与 iOS 版同仓。

- 包名 `ci.kz.kotiya.savedecrypt`，固定签名（密钥经 GitHub Actions Secrets 注入，不入仓库；每版同一把，覆盖安装不冲突）
- 平板（≥840dp）三栏：左导航 / 中存档队列 / 右存档信息；手机单栏 + 底部导航
- 功能对齐 iOS v0.6.28：解密/加密双模式、批量多选队列、存档信息预览、加密扫描、
  密钥提取与复制、自定义/默认密钥加密回写、记录搜索、存储管理、
  从文件管理器/分享打开、完成后保存到指定位置与分享
- 引擎 `SaveDecryptEngine.java` 与 iOS 版同逻辑：魔数头 0x801D3001 + 8 字节循环 XOR，
  默认密钥 `88329851`，自定义密钥从 CURRENT 已知明文反推；
  旧版 AES 魔数 0x901D3001 只识别报错；解密导出剥网易 config 与外层文件夹
- 大存档逐文件流式处理；ZIP 路径穿越/zip bomb 有上限防护

## 构建

GitHub Actions 工作流 `.github/workflows/build-android.yml`（仓库根目录）：
push 到 `android/**` 或手动触发，先跑 `engine-test/EngineTest.java` 引擎自检，
再 `./gradlew assembleDebug`。

图标与 iOS 版同源：1024 原图 + 草方块/锁分层以 base64 文本入库
（`app/src/main/icon-*.png.b64`），构建时解码生成各密度 mipmap 与
自适应图标 foreground（主体缩进安全区，占比与 iOS 一致），background 纯黑。

v0.1.1 起界面与功能照 iOS v0.6.28 全搬：开屏动画、加密琥珀色、状态圆环、
存档内容清单、完成通知/自动分享、记录详情与批量删除、设置分组等；
平板三栏、取消处理、SAF 保存为安卓独有保留。

## 致谢

- 解密原理与上游工具：Jerbvsjhs / NeteaseMcDencrypter（GPL-3.0）
- 安卓原版作者：重炮林杰

## 许可证

GPL-3.0，见仓库根目录 [LICENSE](../LICENSE)；第三方组件声明见 [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)。
