plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.vayulink.vayu"
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.vayulink.vayu"
        minSdk = 26
        ndk { abiFilters.clear(); abiFilters.add("arm64-v8a") }
        targetSdk = 36
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Default builds load the native libraries directly from the APK.
    // Opt into compression for smaller downloads at the cost of extraction.
    packaging.jniLibs.useLegacyPackaging = providers.gradleProperty("compactApk").orNull == "true"

    val signingPath = System.getenv("VAYU_KEYSTORE")
    if (!signingPath.isNullOrBlank()) {
        signingConfigs.create("distribution") {
            storeFile = file(signingPath)
            storePassword = System.getenv("VAYU_STORE_PASSWORD")
            keyAlias = System.getenv("VAYU_KEY_ALIAS")
            keyPassword = System.getenv("VAYU_KEY_PASSWORD")
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("distribution") ?: signingConfigs.getByName("debug")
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
dependencies { implementation(files("libs/libXray.aar")) }
