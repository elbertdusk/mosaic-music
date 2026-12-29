plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

// Unconfigured debug builds work without embedding any Firebase credentials.
if (file("src/debug/google-services.json").isFile) {
    apply(plugin = "com.google.gms.google-services")
}

android {
    namespace = "app.elbertdusk.mosaic"
    // permission_handler_android requires API 37. Keep runtime targets independent.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "app.elbertdusk.mosaic"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Android supplies a local debug key. Never reuse it for distribution.
    buildTypes {
        release {
            signingConfig = null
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
