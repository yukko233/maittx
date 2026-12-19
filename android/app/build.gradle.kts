import java.util.Properties
import java.io.FileInputStream
import java.util.zip.ZipFile

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android Gradle plugin.
    id("dev.flutter.flutter-gradle-plugin")
}

val keyPropertiesFile = rootProject.file("key.properties")
val keyProperties = Properties()
if (keyPropertiesFile.exists()) {
    keyProperties.load(FileInputStream(keyPropertiesFile))
}

android {
    namespace = "yunanexus.maittx"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "yunanexus.maittx"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            keyAlias = keyProperties.getProperty("keyAlias")
            keyPassword = keyProperties.getProperty("keyPassword")
            storeFile = keyProperties.getProperty("storeFile")?.let { file(it) }
            storePassword = keyProperties.getProperty("storePassword")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
        debug {
            signingConfig = signingConfigs.getByName("release")
        }
    }

    packaging {
        resources {
            excludes += "META-INF/versions/9/OSGI-INF/MANIFEST.MF"
        }
    }

    // 不在 APK/AAB 中嵌入依赖信息清单（com.android.tools 块），
    // 减少向逆向者暴露的构建依赖元数据。
    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
    }
}

flutter {
    source = "../.."
}

// AGP 9 移除了 android.kotlinOptions，改用 kotlin.compilerOptions。
kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("org.bouncycastle:bcprov-jdk18on:1.78.1")
    implementation("org.bouncycastle:bcpkix-jdk18on:1.78.1")
    implementation("com.google.mlkit:text-recognition-japanese:16.0.1")
}

// ============================================================
// Dart 混淆检查：release 构建结束后扫描 APK 内的 libapp.so，
// 若检测到未混淆的 Dart 标识符（类名哨兵），打印醒目警告。
//
// 背景：`flutter build apk` 默认不带 --obfuscate，Dart AOT 快照中
// 保留全部类名/函数名，可被 blutter 等工具完整还原业务逻辑。
// 加固构建请使用 tool/build_release.ps1（或手动附加
// --obfuscate --split-debug-info=symbols）。
//
// 仅警告不失败：避免影响 `flutter run --release` 等本地调试流程。
// ============================================================
val warnDartNotObfuscated by tasks.registering {
    doLast {
        // Dart 类名哨兵：未混淆时这些标识符会明文出现在 libapp.so 中，
        // --obfuscate 后会被改写为短名从而全部消失。
        val sentinels = listOf(
            "MusicPlaybackController",
            "SongParserService",
        ).map { it.toByteArray(Charsets.UTF_8) }

        val apkRoots = listOf(
            layout.buildDirectory.dir("outputs/flutter-apk").get().asFile,
            layout.buildDirectory.dir("outputs/apk/release").get().asFile,
        )
        val apks = apkRoots
            .filter { it.isDirectory }
            .flatMap { it.listFiles { f -> f.extension == "apk" }?.toList() ?: emptyList() }
            .distinct()
        if (apks.isEmpty()) {
            return@doLast
        }

        for (apk in apks) {
            try {
                ZipFile(apk).use { zip ->
                    val libEntries = zip.entries().toList()
                        .filter { it.name.endsWith("/libapp.so") }
                    for (entry in libEntries) {
                        val bytes = zip.getInputStream(entry).use { it.readBytes() }
                        val hit = sentinels.firstOrNull { s ->
                            // 朴素子串查找，libapp.so 约 20MB，仅 release 构建时执行一次
                            bytes.indexOf(s) >= 0
                        }
                        if (hit != null) {
                            // 注意：flutter build 以 -q（quiet）模式调用 gradle，
                            // logger.warn 会被过滤，必须用 println 才能确保警告可见。
                            println(
                                "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n" +
                                "!! [maittx] 检测到 ${apk.name} 的 libapp.so 未经过 Dart 混淆！\n" +
                                "!! 未混淆的 Dart 快照可被 blutter 等工具直接还原核心业务逻辑。\n" +
                                "!! 请改用加固构建：tool/build_release.ps1\n" +
                                "!! 或手动附加参数：flutter build apk --release --obfuscate " +
                                "--split-debug-info=symbols\n" +
                                "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
                            )
                            return@doLast
                        }
                    }
                }
            } catch (e: Exception) {
                // 检查本身不允许影响构建
                logger.info("Dart 混淆检查跳过 ${apk.name}: ${e.message}")
            }
        }
    }
}

// 用 matching+configureEach 惰性挂接：AGP 9 中 assembleRelease
// 注册时机晚于本脚本执行点，tasks.named() 会直接找不到任务。
tasks.matching { it.name == "assembleRelease" }.configureEach {
    finalizedBy(warnDartNotObfuscated)
}

// ByteArray 子串查找辅助
fun ByteArray.indexOf(pattern: ByteArray): Int {
    if (pattern.isEmpty() || size < pattern.size) return -1
    outer@ for (i in 0..size - pattern.size) {
        for (j in pattern.indices) {
            if (this[i + j] != pattern[j]) continue@outer
        }
        return i
    }
    return -1
}
