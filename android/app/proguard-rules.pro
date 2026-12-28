# 存档解密 release R8 规则。
# 引擎为纯 Java 计算、无反射入口；整体保留防误裁，体积影响可忽略。
-keep class ci.kz.kotiya.savedecrypt.engine.** { *; }
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile
# glasmio-icons 已在 gradle 排除（SF 字形约 71MB+版权）；GlassSurface
# 运行期无条件读 SfSymbolKt.getLocalSfToolbarSymbols()，由同签名空桩
# SfSymbolStub.kt（@file:JvmName 对齐类名，dex 核对定义类名）补齐。
# 不整份贴 R8 生成的 -dontwarn：运行期真会走到的符号靠空桩，
# -dontwarn 只留给永不运行的类（须看构建日志 referenced from 逐条判）。
-keep class io.github.neoruaa.glasmio.icons.SfSymbolKt { *; }
