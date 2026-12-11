plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "art.monitorapp.gpu_store"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "art.monitorapp.gpu_store"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // One lasting throwaway key for this test app only (never Monitor App's
    // key). CI made a new debug key on every run, so Android refused each new
    // spike build as an update of the last one. CI keeps the key in its cache
    // and passes it in SPIKE_KEYSTORE; without it, the debug key is used.
    val spikeKey = System.getenv("SPIKE_KEYSTORE")
    if (spikeKey != null) {
        signingConfigs {
            create("spike") {
                storeFile = file(spikeKey)
                storePassword = "spiketest"
                keyAlias = "spike"
                keyPassword = "spiketest"
            }
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (spikeKey != null) "spike" else "debug")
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
