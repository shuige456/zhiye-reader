import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ---- T5.3 release signing ----------------------------------------------------
// The keystore and its passwords live OUTSIDE the git repository (never commit them).
// Resolution order (first existing file wins):
//   1. environment variable READER_KEYSTORE_PROPERTIES = <path to key.properties>
//   2. Gradle property -Preader.keystore.properties=<path to key.properties>
//   3. app/android/key.properties (git-ignored; for other machines / CI)
//   4. default external location used on this machine:
//      <dsh-pet-electron-helper>/_reader_release/key.properties (four levels above app/android)
// When none exists, release falls back to the debug key so a fresh clone still builds.
val releaseSigningProperties = Properties()
val releaseSigningFile: File? = listOfNotNull(
    System.getenv("READER_KEYSTORE_PROPERTIES")?.takeIf { it.isNotBlank() },
    providers.gradleProperty("reader.keystore.properties").orNull?.takeIf { it.isNotBlank() },
    rootProject.file("key.properties").absolutePath,
    rootProject.projectDir.resolve("../../../../_reader_release/key.properties").canonicalPath,
).map { file(it) }.firstOrNull { it.isFile }

if (releaseSigningFile != null) {
    // Read as UTF-8: Properties.load(InputStream) assumes ISO-8859-1 and would
    // mangle the non-ASCII Windows user name in storeFile.
    releaseSigningFile.reader(Charsets.UTF_8).use { releaseSigningProperties.load(it) }
    val requiredKeys = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
    val missingKeys = requiredKeys.filter { releaseSigningProperties.getProperty(it).isNullOrBlank() }
    if (missingKeys.isNotEmpty()) {
        throw GradleException(
            "Release signing file ${releaseSigningFile.absolutePath} is missing: ${missingKeys.joinToString()}"
        )
    }
    val storeFile = file(releaseSigningProperties.getProperty("storeFile"))
    if (!storeFile.isFile) {
        throw GradleException(
            "Release keystore not found at ${storeFile.absolutePath} (from ${releaseSigningFile.absolutePath})"
        )
    }
} else {
    logger.warn(
        "WARNING: release keystore key.properties not found; release builds fall back to debug signing. " +
            "Set READER_KEYSTORE_PROPERTIES or create app/android/key.properties (see _reader_release/README-SIGNING.txt)."
    )
}

android {
    namespace = "com.example.reader_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.reader_app"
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

    signingConfigs {
        if (releaseSigningFile != null) {
            create("release") {
                storeFile = file(releaseSigningProperties.getProperty("storeFile"))
                storePassword = releaseSigningProperties.getProperty("storePassword")
                keyAlias = releaseSigningProperties.getProperty("keyAlias")
                keyPassword = releaseSigningProperties.getProperty("keyPassword")
                // minSdk is 24+, so APK Signature Scheme v2 + v3 are used (v1 JAR signing is
                // unnecessary on API 24+ and is skipped by AGP).
                enableV3Signing = true
                enableV2Signing = true
            }
        }
    }

    buildTypes {
        release {
            // T5.3: R8 shrinking + obfuscation with the Flutter-aware rules in proguard-rules.pro
            // (the Flutter Gradle plugin also contributes its own rules and this file).
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            // Signed with the upload key only when the external key.properties exists;
            // otherwise keep debug signing so the project stays buildable for everyone else.
            signingConfig = if (releaseSigningFile != null) {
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
