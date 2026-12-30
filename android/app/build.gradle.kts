import java.util.Properties
import java.io.FileInputStream
import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Upload-key signing. key.properties is machine-local (git-ignored); generate
// the keystore with tool/generate_upload_keystore.ps1.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        FileInputStream(keystorePropertiesFile).use { load(it) }
    }
}

// The app's --dart-define values, which Flutter hands over base64-encoded.
fun dartDefine(name: String): String? =
    (project.findProperty("dart-defines") as String?)
        ?.split(",")
        ?.map { String(Base64.getDecoder().decode(it)) }
        ?.firstOrNull { it.startsWith("$name=") }
        ?.substringAfter("=")

android {
    namespace = "ro.speosilex.speleoloc"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Required by flutter_local_notifications (java.time backport).
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // Permanent Play/App Store identity — must never change after the
        // first store upload.
        applicationId = "ro.speosilex.speleoloc"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // For running the integration tests as an instrumentation on cloud
        // devices (tool/android/cloud_ftl.sh); unused by ordinary builds.
        // The runner and rules come with Flutter's integration_test plugin,
        // which pins their versions for the app's debug build already.
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    testOptions {
        // The JVM tests in src/test see android.jar's stubs, which throw
        // unless told to return defaults.
        unitTests.isReturnDefaultValues = true
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    // The Dart side reads the same define and does not ask for the type then.
    if (dartDefine("BEACON_SERVICE_LOCATION") == "false") {
        sourceSets.getByName("release") {
            manifest.srcFile("src/releaseWithoutLocationService/AndroidManifest.xml")
        }
    }

    buildTypes {
        release {
            // Store builds sign with the upload key from key.properties.
            // Without it, fall back to the debug key so `flutter run --release`
            // still works on dev machines; tool/build_store_release.sh refuses
            // to build a store artifact in that state.
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.mockito:mockito-core:5.20.0")
}
