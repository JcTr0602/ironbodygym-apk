plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    // F0 (frente push/Firebase): google-services procesa
    // google-services.json (proyecto ironbody-gym-app).
    id("com.google.gms.google-services")
    // Crashlytics: genera e inyecta el build ID que el SDK valida
    // en el arranque (FirebaseInitProvider). Declarado en
    // settings.gradle.kts con versión 3.0.8.
    id("com.google.firebase.crashlytics")
}

import java.util.Properties
import java.io.FileInputStream

android {
    namespace = "com.ironbodygym.ironbody_gym"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    // Firma release: lee android/key.properties (generado en CI desde secretos).
    // Sin ese archivo se usa la llave debug (comportamiento anterior).
    val keystoreProperties = Properties().apply {
        val f = rootProject.file("key.properties")
        if (f.exists()) load(FileInputStream(f))
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = (keystoreProperties["storeFile"] as String?)?.let { rootProject.file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // Excluye LICENSE.txt duplicado de room-common (room-common vs room-common-jvm).
    packaging {
        resources {
            excludes += "META-INF/androidx/room/room-common/LICENSE.txt"
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.ironbodygym.ironbody_gym"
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

    buildTypes {
        release {
            // Con key.properties (CI) firma con la llave release persistente;
            // sin él, cae a debug como antes.
            signingConfig = if (keystoreProperties.containsKey("storeFile"))
                signingConfigs.getByName("release")
            else
                signingConfigs.getByName("debug")
            // G-INT-17 · AVISO antes de activar minify: hoy el
            // release NO minifica (sin isMinifyEnabled) y no
            // hay impacto. El plugin de Crashlytics —
            // id("com.google.firebase.crashlytics") — YA está
            // declarado en android/settings.gradle.kts y
            // aplicado en el bloque plugins de este archivo
            // (fix 144b15a: sin él, el SDK moría al arrancar
            // por el build ID ausente). El día que se active
            // `isMinifyEnabled = true` hay que revisar EN EL
            // MISMO CAMBIO la subida del mapping (abajo queda
            // desactivada por el build offline de la casa):
            // con R8 activo y sin mapping subido, las pilas
            // de Crashlytics serían ilegibles en la consola.
            // Build offline de la casa (medición SYNC R2, 2026-11-30):
            // la tarea uploadCrashlyticsMappingFileRelease intenta
            // subir el mapping a Firebase por red y el proxy la corta
            // (Connection reset) — el assembleRelease entero moría
            // ahí con el plugin ya aplicado. Se desactiva la subida:
            // no afecta al build ID ni al arranque, solo a la
            // desofuscación en la consola (hoy el release ni minifica).
            configure<com.google.firebase.crashlytics.buildtools.gradle.CrashlyticsExtension> {
                mappingFileUploadEnabled = false
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // F0 (frente push/Firebase): Firebase NATIVO en Kotlin,
    // sin plugin Flutter de Firebase (el receptor push del
    // staff es nativo y el mensaje es solo-datos: Dart no
    // necesita SDK en segundo plano). El BOM fija las
    // versiones de messaging y crashlytics.
    implementation(platform("com.google.firebase:firebase-bom:35.2.0"))
    implementation("com.google.firebase:firebase-messaging")
    implementation("com.google.firebase:firebase-crashlytics")
    // 1.45 · §6 Paso 1 (porte de la canónica): la pila de
    // red del DescargadorServicio nativo.
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    // F4 (censo GMS): GoogleApiAvailability vive en
    // play-services-base, que NO entra con
    // firebase-messaging (hallazgo del spike de Clientes).
    implementation("com.google.android.gms:play-services-base:18.7.2")
    // ACTUALIZADOR DELTA (1.43): bzip2 del formato
    // BSDIFF40 para el aplicador Kotlin. Resuelta desde
    // el repo Maven local de la casa (offline).
    implementation("org.apache.commons:commons-compress:1.27.1")
    // Tests JVM de la lógica pura nativa del frente push
    // (parseo de la pila de Dart de CrashNativa, claves
    // del registro de push). Solo JUnit: lo que necesita
    // Context/Robolectric queda para el banco.
    testImplementation("junit:junit:4.13.2")
}

flutter {
    source = "../.."
}
