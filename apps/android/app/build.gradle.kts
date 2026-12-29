plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

// Versionsnummer: 0.9.<Laufnummer des Baus> (Kai 13.12.2026: Richtung 1.0, 1.0 zum Start bei den Kollegen).
val buildNumber = (System.getenv("MAIL42_BUILD") ?: "1").toInt()

// Signatur: Ein fester Schlüssel, damit sich neue Testversionen über alte installieren lassen.
// Der Bau auf GitHub legt ihn bereit (siehe .github/workflows/android.yml); er liegt nie im Repo.
// Ohne Schlüssel (lokaler Bau) wird mit dem Entwicklungsschlüssel von Android signiert.
val keystoreFile = System.getenv("MAIL42_KEYSTORE")?.let { file(it) }?.takeIf { it.exists() }

// Play Store: Das AAB wird mit dem Upload-Schlüssel signiert (Repo-Geheimnisse PLAY_UPLOAD_KEYSTORE und
// PLAY_UPLOAD_KEYSTORE_PASSWORD). Google signiert die App danach mit dem eigenen App-Signaturschlüssel neu.
// Nur wenn MAIL42_USE_UPLOAD_KEY=1 gesetzt ist (Schritt "Play-Paket bauen"); die Test-APK bleibt beim festen
// Schlüssel oben, sonst ließe sie sich nicht mehr über bestehende Installationen spielen.
val uploadKeystoreFile = System.getenv("MAIL42_UPLOAD_KEYSTORE")?.let { file(it) }?.takeIf { it.exists() }
val useUploadKey = System.getenv("MAIL42_USE_UPLOAD_KEY") == "1"

android {
    namespace = "de.klug.mail42"
    compileSdk = 36

    defaultConfig {
        applicationId = "de.klug.mail42"
        minSdk = 26
        targetSdk = 36
        versionCode = buildNumber
        versionName = "0.9.$buildNumber"
        // Den Kern gibt es nur für diese beiden: Auf 32-Bit-Geräten soll Play die App gar nicht erst anbieten.
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }

    signingConfigs {
        if (keystoreFile != null) {
            create("testversion") {
                storeFile = keystoreFile
                storePassword = System.getenv("MAIL42_KEYSTORE_PASSWORD")
                keyAlias = "mail42"
                keyPassword = System.getenv("MAIL42_KEYSTORE_PASSWORD")
            }
        }
        if (uploadKeystoreFile != null) {
            create("upload") {
                storeFile = uploadKeystoreFile
                storePassword = System.getenv("MAIL42_UPLOAD_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("MAIL42_UPLOAD_KEY_ALIAS") ?: "upload"
                keyPassword = System.getenv("MAIL42_UPLOAD_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = (if (useUploadKey) signingConfigs.findByName("upload") else null)
                ?: signingConfigs.findByName("testversion") ?: signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
    buildFeatures {
        compose = true
    }
    packaging {
        jniLibs {
            useLegacyPackaging = false
        }
    }
}

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2024.12.01")
    implementation(composeBom)
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.7")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.7")
    implementation("androidx.work:work-runtime-ktx:2.10.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    // Sorgt dafür, dass die mitgelieferten Baseline-Profile von Compose beim Installieren vorab übersetzt
    // werden: weniger Ruckeln beim ersten Scrollen, weil der Code nicht erst zur Laufzeit übersetzt wird.
    implementation("androidx.profileinstaller:profileinstaller:1.4.1")
    // Die Kotlin-Brücke zum Rust-Kern spricht über JNA mit der Bibliothek.
    implementation("net.java.dev.jna:jna:5.15.0@aar")
}
