import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keyHome = File(System.getProperty("user.home"), ".dayloom")
val externalStore = System.getenv("DAYLOOM_KEYSTORE")
val signingStore = externalStore?.let { file(it) } ?: File(keyHome, "dayloom.p12")
val passphrase = if (externalStore != null) {
    System.getenv("DAYLOOM_KEY_PASSWORD")
} else {
    val credentials = File(keyHome, "signing.properties")
    if (credentials.isFile) {
        Properties().apply { credentials.inputStream().use { load(it) } }.getProperty("keyPassword")
    } else null
}
val canSign = signingStore.isFile && !passphrase.isNullOrBlank()

android {
    namespace = "io.github.qianyuan1437.dayloom"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "io.github.qianyuan1437.dayloom"
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("distribution") {
            storeFile = signingStore
            storePassword = passphrase
            keyAlias = "dayloom"
            keyPassword = passphrase
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("distribution")
        }
    }
}

tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    doFirst {
        check(canSign) {
            "Dayloom release signing requires ~/.dayloom/dayloom.p12 and signing.properties " +
                "(keyPassword), or DAYLOOM_KEYSTORE and DAYLOOM_KEY_PASSWORD. Use debug for development."
        }
    }
}

flutter {
    source = "../.."
}
