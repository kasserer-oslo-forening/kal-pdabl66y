plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

// Samme signeringsnøkkel som Hjem (GitHub-hemmelighetene, alias «hjem»). Se .github/workflows/jobb-android.yml.
val nokkelFil = System.getenv("JOBB_KEYSTORE")
val nokkelPassord = System.getenv("JOBB_KEYSTORE_PASSWORD")

android {
    namespace = "no.sparhell.jobb"
    compileSdk = 35

    defaultConfig {
        applicationId = "no.sparhell.jobb"
        minSdk = 26
        targetSdk = 35
        versionCode = (System.getenv("GITHUB_RUN_NUMBER") ?: "1").toInt()
        versionName = "0.1"
    }

    // Skriptene deles med iPhone-appen: de hentes rett fra jobb-ios/Jobb/Scripts.
    sourceSets["main"].assets.srcDirs("../../jobb-ios/Jobb/Scripts")

    signingConfigs {
        if (nokkelFil != null && nokkelPassord != null) {
            create("release") {
                storeFile = file(nokkelFil)
                storePassword = nokkelPassord
                keyAlias = "hjem"
                keyPassword = nokkelPassord
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            if (nokkelFil != null && nokkelPassord != null) signingConfig = signingConfigs.getByName("release")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures { compose = true }
}

dependencies {
    val bom = platform("androidx.compose:compose-bom:2024.12.01")
    implementation(bom)
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.webkit:webkit:1.12.1")
}
