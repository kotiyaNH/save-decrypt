import java.awt.image.BufferedImage
import java.io.File
import java.util.Base64
import javax.imageio.ImageIO

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

// 图标与 iOS 版同源（1024 原图 + 草方块/锁分层），base64 文本入库，
// 构建时解码：各密度 mipmap 由原图缩放，自适应 foreground 只放主体
// 并缩进安全区（主体占可见区域约 62%，与 iOS 一致），background 纯黑。
val generatedIconDir = layout.buildDirectory.dir("generated/icon-res").get().asFile
val decodeIcon by tasks.registering {
    val fullSource = layout.projectDirectory.file("src/main/icon-1024.png.b64")
    val fgSource = layout.projectDirectory.file("src/main/icon-foreground.png.b64")
    val grassSource = layout.projectDirectory.file("src/main/icon-grass.png.b64")
    val lockSource = layout.projectDirectory.file("src/main/icon-lock.png.b64")
    inputs.files(fullSource, fgSource, grassSource, lockSource)
    outputs.dir(generatedIconDir)
    doLast {
        fun decode(file: File): ByteArray =
            Base64.getDecoder().decode(file.readText().replace(Regex("\\s"), ""))
        fun write(rel: String, bytes: ByteArray) {
            val out = generatedIconDir.resolve(rel)
            out.parentFile.mkdirs()
            out.writeBytes(bytes)
        }
        val fullBytes = decode(fullSource.asFile)
        val fullImage = ImageIO.read(fullBytes.inputStream())
        // 各密度 mipmap：48/72/96/144/192
        val densities = mapOf(
            "mipmap-mdpi" to 48, "mipmap-hdpi" to 72, "mipmap-xhdpi" to 96,
            "mipmap-xxhdpi" to 144, "mipmap-xxxhdpi" to 192,
        )
        for ((dir, size) in densities) {
            val scaled = BufferedImage(size, size, BufferedImage.TYPE_INT_RGB)
            val g = scaled.createGraphics()
            g.drawImage(fullImage, 0, 0, size, size, null)
            g.dispose()
            val out = generatedIconDir.resolve("$dir/ic_launcher.png")
            out.parentFile.mkdirs()
            ImageIO.write(scaled, "png", out)
        }
        write("drawable-nodpi/ic_launcher_foreground.png", decode(fgSource.asFile))
        write("drawable-nodpi/ic_app_icon.png", fullBytes)
        write("drawable-nodpi/ic_grass_layer.png", decode(grassSource.asFile))
        write("drawable-nodpi/ic_lock_layer.png", decode(lockSource.asFile))
    }
}

// 固定签名：密钥与密码只从环境变量注入（CI 里来自 GitHub Actions Secrets），
// 仓库内不存放密钥文件与明文密码。每版同一把钥匙，覆盖安装不冲突。
// 本地无环境变量时回退默认 debug 签名，仅供本地调试，不可交付。
val signingDir = layout.buildDirectory.dir("signing").get().asFile
val keystoreFile = signingDir.resolve("save-decrypt.p12")
val keystoreB64Env = System.getenv("SIGNING_KEYSTORE_B64")?.takeIf { it.isNotBlank() }
val storePasswordEnv = System.getenv("SIGNING_STORE_PASSWORD")?.takeIf { it.isNotBlank() }
val keyPasswordEnv = System.getenv("SIGNING_KEY_PASSWORD")?.takeIf { it.isNotBlank() }
val hasFixedSigning = keystoreB64Env != null && storePasswordEnv != null
if (hasFixedSigning) {
    signingDir.mkdirs()
    keystoreFile.writeBytes(
        Base64.getDecoder().decode(keystoreB64Env!!.replace(Regex("\\s"), ""))
    )
}

android {
    namespace = "ci.kz.kotiya.savedecrypt"
    compileSdk {
        version = release(37) {
            minorApiLevel = 2
        }
    }

    signingConfigs {
        if (hasFixedSigning) {
            create("fixed") {
                storeFile = keystoreFile
                storePassword = storePasswordEnv
                keyAlias = "savedecrypt"
                keyPassword = keyPasswordEnv ?: storePasswordEnv
                storeType = "PKCS12"
            }
        }
    }

    defaultConfig {
        applicationId = "ci.kz.kotiya.savedecrypt"
        minSdk = 26
        targetSdk = 37
        versionCode = 4
        versionName = "0.1.3"
        if (hasFixedSigning) signingConfig = signingConfigs.getByName("fixed")
    }

    buildTypes {
        debug {
            if (hasFixedSigning) signingConfig = signingConfigs.getByName("fixed")
        }
        release {
            isMinifyEnabled = false
            if (hasFixedSigning) signingConfig = signingConfigs.getByName("fixed")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
    }

    sourceSets {
        getByName("main") {
            res.srcDir(generatedIconDir)
        }
    }
}

tasks.named("preBuild") {
    dependsOn(decodeIcon)
}

dependencies {
    val bom = platform("androidx.compose:compose-bom:2024.12.01")
    implementation(bom)
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-graphics")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.core:core:1.13.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
}
