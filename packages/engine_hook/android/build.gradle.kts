group = "opendash.companion.enginehook"
version = "1.0"

plugins {
    id("com.android.library")
}

android {
    namespace = "opendash.companion.enginehook"
    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        minSdk = 29
    }
}
