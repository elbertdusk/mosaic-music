plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

// Unconfigured debug builds work without embedding any Firebase credentials.
if (file("src/debug/google-services.json").isFile) {
    apply(plugin = "com.google.gms.google-services")
}

dependencies {
    // The FlutterFire dependency graph selects the compatible Firebase version.
    implementation("com.google.firebase:firebase-common:21.0.0")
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

    // Optional sideload build for testing OEM installers on Android 11.
    // AGP also sets extractNativeLibs for the compressed JNI payload.
    if (providers.gradleProperty("mosaicCompat").orNull == "true") {
        packaging {
            jniLibs.useLegacyPackaging = true
        }
    }

    // Android supplies a local debug key. Never reuse it for distribution.
    buildTypes {
        release {
            // This developer-only ARM build is verified and re-signed privately.
            signingConfig = if (providers.gradleProperty("mosaicInternal").orNull == "true") {
                signingConfigs.getByName("debug")
            } else null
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
