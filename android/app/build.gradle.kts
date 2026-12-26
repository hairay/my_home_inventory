plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.hairay.my_home_inventory"
    // flutter_local_notifications 23.2.0 以 compileSdk 37 編譯；Flutter 3.50.4
    // 預設的 flutter.compileSdkVersion 為 36，故需明確提高，否則建置時會出現
    // 「plugin requires Android SDK version 37 or higher」警告與編譯錯誤風險。
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications 23.2.0 的 plugin module 已啟用 core
        // library desugaring（java.time 等 API 供 minSdk < 26 裝置使用），
        // app module 必須一併啟用並提供 desugar_jdk_libs，否則合成會失敗
        // （依 plugin 範例 app 的 build.gradle.kts 設定）。
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Application ID 已於專案建立時指定（對應 docs/PRD_v1.3.md 與
        // README 的 com.hairay.my_home_inventory，無需範本式再指定）。
        applicationId = "com.hairay.my_home_inventory"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // flutter.minSdkVersion（24）已滿足 flutter_local_notifications 與
        // shared_preferences 的最低需求（皆為 24），維持預設即可。
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // minSdk 24（≥ 21）下原生多重 dex 並非必要；屬防禦性設定，避免
        // 通知排程等外掛的依賴在低端裝置觸發 dex 上限問題。
        multiDexEnabled = true
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // Release 目前沿用 debug signing，僅供本機 flutter run --release
            // 驗證；正式發布前必須改為正式的 signingConfig。
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

dependencies {
    // 與 flutter_local_notifications 23.2.0 的 plugin module 使用相同版本
    // （其 android/build.gradle.kts 為 desugar_jdk_libs 2.1.4）。
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // Bundle Google ML Kit Chinese OCR model for TextRecognitionScript.chinese.
    implementation("com.google.mlkit:text-recognition-chinese:16.0.1")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
