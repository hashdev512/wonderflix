import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Firma di rilascio: key.properties (gitignored, lo crea create_release_key.sh o la CI dai
// Secrets). Senza, la release si firma con la chiave di debug (solo sviluppo): un APK firmato
// con una chiave diversa non può aggiornare quello installato.
val keyProperties = rootProject.file("key.properties").takeIf { it.exists() }?.let { file ->
    Properties().apply { file.inputStream().use { load(it) } }
}

// versionCode = major * 1_000_000 + minor * 1_000 + patch (0.33.0 -> 33000), così ogni
// release supera la precedente e l'installer di Android accetta l'aggiornamento.
fun versionCodeOf(versionName: String): Int {
    val match = Regex("""^(\d+)\.(\d+)\.(\d+)(?:[-+].*)?$""").matchEntire(versionName)
        ?: throw GradleException("versionName '$versionName' non è X.Y.Z: impossibile calcolare il versionCode")
    val (major, minor, patch) = match.destructured
    return major.toInt() * 1_000_000 + minor.toInt() * 1_000 + patch.toInt()
}

android {
    namespace = "it.wonderflix.tv"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    flavorDimensions += "device"
    productFlavors {
        create("tv") {
            dimension = "device"
            applicationId = "it.wonderflix.tv"
            buildConfigField("boolean", "IS_TV", "true")
        }
        create("mobile") {
            dimension = "device"
            applicationId = "it.wonderflix.app"
            buildConfigField("boolean", "IS_TV", "false")
        }
    }

    defaultConfig {
        applicationId = "it.wonderflix.tv"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = versionCodeOf(flutter.versionName)
        versionName = flutter.versionName
        // Niente --split-per-abi: Flutter aggiungerebbe ABI * 1000 al versionCode
        // (0.33.5 armeabi-v7a = 34005 > 0.34.0 = 34000) e gli aggiornamenti verrebbero rifiutati.
        // Gli abiFilters stanno nei buildTypes: debug include x86_64 per l'emulatore, profile e release solo ARM.
        if (project.hasProperty("split-per-abi")) {
            throw GradleException("Un solo APK: niente --split-per-abi, vedi CLAUDE.md")
        }
    }

    signingConfigs {
        if (keyProperties != null) {
            create("release") {
                storeFile = file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        getByName("debug") {
            ndk {
                abiFilters.clear()
                abiFilters.addAll(listOf("armeabi-v7a", "arm64-v8a", "x86_64"))
            }
        }
        // Creato dal plugin Flutter prima di questo blocco con initWith(debug).
        getByName("profile") {
            ndk {
                abiFilters.clear()
                abiFilters.addAll(listOf("armeabi-v7a", "arm64-v8a"))
            }
        }
        getByName("release") {
            ndk {
                abiFilters.clear()
                abiFilters.addAll(listOf("armeabi-v7a", "arm64-v8a"))
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            signingConfig = signingConfigs.getByName(if (keyProperties != null) "release" else "debug")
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
    implementation("androidx.media3:media3-exoplayer:1.11.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.11.1")
    implementation("androidx.media3:media3-ui:1.11.1")
    implementation("io.github.peerless2012:ass-media:0.5.1")
    // AssRender (scala dei caratteri ASS): ass-media lo dichiara solo a runtime.
    implementation("io.github.peerless2012:ass-kt:0.5.1")

    "mobileImplementation"("androidx.media3:media3-session:1.11.1")
    "mobileImplementation"(platform("com.google.firebase:firebase-bom:35.3.0"))
    "mobileImplementation"("com.google.firebase:firebase-messaging")
    // Già presente a runtime tramite firebase-messaging; dichiarato qui per GoogleApiAvailability.
    "mobileImplementation"("com.google.android.gms:play-services-base:18.9.0")
    "mobileImplementation"("androidx.core:core-ktx:1.15.0")
}

// Applica Google Services solo se il file di configurazione mobile è presente;
// in tal caso disattiva comunque i task del flavor TV.
if (file("src/mobile/google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
    tasks.matching { it.name.startsWith("processTv") && it.name.endsWith("GoogleServices") }
        .configureEach { enabled = false }
}
