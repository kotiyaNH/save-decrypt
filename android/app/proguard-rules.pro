# 存档解密 release R8 规则。
# 引擎为纯 Java 计算、无反射入口；整体保留防误裁，体积影响可忽略。
-keep class ci.kz.kotiya.savedecrypt.engine.** { *; }
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile
# glasmio-icons 已在 gradle 排除（SF 字形约 71MB+版权）；GlassSurface
# 字节码引用 SfSymbolKt，由同签名空桩 SfSymbolStub.kt 补齐。
-dontwarn io.github.neoruaa.glasmio.icons.**
-keep class io.github.neoruaa.glasmio.icons.SfSymbolStubKt { *; }
-keep class io.github.neoruaa.glasmio.icons.** { *; }
