import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
    id("org.jetbrains.kotlin.plugin.serialization")
}

// Upload-Schlüssel für Google Play. Die Zugangsdaten liegen außerhalb des Repos (Pfad in der Umgebungsvariable
// ELYRA_SIGNING_PROPERTIES, sonst ~/Documents/Schluessel/Android/signing.properties). Fehlt die Datei, etwa in der CI,
// wird die Release-Variante unsigniert gebaut.
val signingFile = File(System.getenv("ELYRA_SIGNING_PROPERTIES") ?: "${System.getProperty("user.home")}/Documents/Schluessel/Android/signing.properties")
val signingProperties = Properties().apply { if (signingFile.exists()) signingFile.inputStream().use { load(it) } }

android {
    namespace = "de.pasukistudio.elyrabudget"
    compileSdk = 36

    defaultConfig {
        applicationId = "de.pasukistudio.elyrabudget"
        minSdk = 26
        targetSdk = 36
        // Muss bei jedem Upload zu Google Play steigen (1.6.2 = 2, 1.7.2 = 3).
        versionCode = 3
        versionName = "1.7.2"
        // Eigene Schemata für die Anmeldung per Browser.
        manifestPlaceholders["authScheme"] = "elyrabudget"
    }

    signingConfigs {
        if (signingProperties.containsKey("storeFile")) {
            create("upload") {
                storeFile = file(signingProperties.getProperty("storeFile"))
                storePassword = signingProperties.getProperty("storePassword")
                keyAlias = signingProperties.getProperty("keyAlias")
                keyPassword = signingProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfigs.findByName("upload")?.let { signingConfig = it }
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    testOptions {
        unitTests.isReturnDefaultValues = true
    }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2026.02.01"))
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.9.0")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.0")
    implementation("androidx.browser:browser:1.8.0")
    implementation("androidx.core:core-ktx:1.16.0")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.8.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("com.android.billingclient:billing-ktx:9.1.0")
    implementation("com.google.android.play:review-ktx:2.0.2")
    // Texterkennung für geteilte Belege, gebündelt: läuft ohne Netz auf dem Gerät.
    implementation("com.google.mlkit:text-recognition:16.0.1")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.10.2")
    testImplementation("org.json:json:20240303")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
