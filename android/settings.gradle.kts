pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.1.0" apply false
    id("org.jetbrains.kotlin.android") version "2.4.0" apply false
    // F0 (frente push/Firebase): plugin de google-services
    // ≥ 4.4.2 — procesa android/app/google-services.json.
    id("com.google.gms.google-services") version "4.6.0" apply false
    // Plugin de Crashlytics 3.0.8 (pareja oficial del BOM 35.2.0 y de
    // google-services 4.6.0 según la doc de Firebase): inyecta el
    // Crashlytics build ID que el SDK exige al arrancar. Sin él,
    // FirebaseInitProvider mata la app con IllegalStateException
    // (medición SYNC ronda 1, 2026-11-30).
    id("com.google.firebase.crashlytics") version "3.0.8" apply false
}

include(":app")
