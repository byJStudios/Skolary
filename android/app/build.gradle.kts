import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "de.julian.schulmanager.schul_manager_2"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
    }

    val defines = providers.gradleProperty("dart-defines").orNull
        ?.split(",")
        ?.filter { it.isNotEmpty() }
        ?.map { String(Base64.getDecoder().decode(it), Charsets.UTF_8) }
        ?: emptyList()
    // Tester authorization and the display label are independent.
    val betaBuild = defines.contains("SKOLARY_TESTER_BUILD=true")
    val betaBranding = betaBuild && !defines.contains("SKOLARY_STABLE_BRANDING=true")
    // Keep the native release gate aligned with SkolaryCandidateConfig and
    // OtaNativeConfiguration. Owner OTA is a distinct, authenticated channel.
    val ownerOta = !betaBuild &&
        defines.contains("SKOLARY_OWNER_OTA_ENABLED=true") &&
        defines.contains("SKOLARY_OTA_CHANNEL=owner") &&
        defines.contains("SKOLARY_OTA_GITHUB_RELEASES=false")
    val testerOta = betaBuild &&
        !defines.contains("SKOLARY_OWNER_OTA_ENABLED=true") &&
        defines.contains("SKOLARY_OTA_GITHUB_RELEASES=true") &&
        (defines.contains("SKOLARY_OTA_CHANNEL=pilot") ||
            defines.contains("SKOLARY_OTA_CHANNEL=stable"))
    val handoffRequested = defines.contains("SKOLARY_OTA_INSTALL_HANDOFF=true")
    val otaHandoff = (ownerOta || testerOta) &&
        defines.contains("SKOLARY_OTA_ENABLED=true") && handoffRequested &&
        !defines.contains("SKOLARY_NATIVE_PILOT_INSPECTION=true")
    require(!handoffRequested || otaHandoff) {
        "Android OTA handoff requested without an authorized native channel"
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        // Production identity is fixed. The standalone installer stages the
        // isolated diagnostics identity only for a verified diagnostic build.
        applicationId = "de.julian.schulmanager.schul_manager_2"
        // Match the Dart tester-build flag; never change applicationId or signer.
        buildConfigField("boolean", "SKOLARY_OTA_INSTALL_HANDOFF", "false")
        manifestPlaceholders["jstudiosAppLabel"] = if (betaBranding) "Skolary (Beta)" else "Skolary"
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

    if (otaHandoff) {
        sourceSets.getByName("release").manifest.srcFile("src/ota/AndroidManifest.xml")
    }

    buildTypes {
        release {
            buildConfigField("boolean", "SKOLARY_OTA_INSTALL_HANDOFF", otaHandoff.toString())
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
