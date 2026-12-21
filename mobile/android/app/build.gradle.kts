import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The same compile-time define is used by Dart and Android's verified links.
val oauthHosts = providers.gradleProperty("dart-defines").orNull.orEmpty()
    .split(",")
    .filter { it.isNotBlank() }
    .map { String(Base64.getDecoder().decode(it), Charsets.UTF_8) }
    .filter { it.startsWith("OAUTH_APP_LINK_HOST=") }
    .map { it.substringAfter("=") }
require(oauthHosts.size <= 1) { "Duplicate OAUTH_APP_LINK_HOST" }
val oauthHost = oauthHosts.singleOrNull().orEmpty()
val oauthHostPattern = Regex("""^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?$""")
require(oauthHost.isEmpty() || (oauthHost.length <= 253 &&
        !oauthHost.endsWith(".invalid") && oauthHostPattern.matches(oauthHost))) {
    "OAUTH_APP_LINK_HOST must be a public DNS hostname"
}

// Keep signing secrets outside source control. Never sign a public release
// with the Android SDK's shared debug key. A QA-only opt-in is available.
val releaseKeyFile = rootProject.file("key.properties")
val releaseKeys = Properties()
if (releaseKeyFile.isFile) {
    releaseKeyFile.inputStream().use { releaseKeys.load(it) }
    require(listOf("storeFile", "storePassword", "keyAlias", "keyPassword").all {
        !releaseKeys.getProperty(it).isNullOrBlank()
    }) { "android/key.properties is missing release signing settings" }
}
val allowDebugReleaseSigning = providers.environmentVariable("SYNTRACE_ALLOW_DEBUG_RELEASE_SIGNING")
    .orNull == "1"

android {
    namespace = "com.example.mobile"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.mobile"
        // Empty configuration cannot claim a real domain.
        manifestPlaceholders["oauthAppLinkHost"] = oauthHost.ifEmpty { "oauth-unconfigured.invalid" }
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseKeyFile.isFile) {
            create("syntraceRelease") {
                storeFile = rootProject.file(releaseKeys.getProperty("storeFile"))
                storePassword = releaseKeys.getProperty("storePassword")
                keyAlias = releaseKeys.getProperty("keyAlias")
                keyPassword = releaseKeys.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = when {
                releaseKeyFile.isFile -> signingConfigs.getByName("syntraceRelease")
                allowDebugReleaseSigning -> signingConfigs.getByName("debug")
                else -> null // Unsigned artifact until actual release credentials exist.
            }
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
