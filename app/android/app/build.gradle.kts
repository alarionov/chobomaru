plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.chobo.chobo_poc"
    // android-36 platform is not installed (and must not be): use the installed 36.1
    compileSdk = 36
    compileSdkMinor = 1
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.chobo.chobo_poc"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 28
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Only the two ABIs we ship (the ORT / OpenCV AARs bring armeabi-v7a and x86 too). Release builds
    // use --split-per-abi (which sets its own filters), so this applies when splits are off.
    packaging { jniLibs { excludes += listOf("lib/armeabi-v7a/**", "lib/x86/**") } }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // On-device OCR until it moves into the core (chobo_ocr): PP-OCRv6 on ONNX Runtime + OpenCV geometry.
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.32.0")
    implementation("org.opencv:opencv:4.14.0")
    implementation("androidx.exifinterface:exifinterface:1.4.2")
    // Flutter 3.50 lists the dev-only integration_test plugin in GeneratedPluginRegistrant for every
    // build mode but links it only into debug: link it into release too (no permissions, inert there).
    "releaseImplementation"(project(":integration_test"))
}
