plugins {
    id("com.android.application")
}

android {
    namespace = "com.local.remotephonelink.host"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.local.remotephonelink.host"
        // Accessibility gesture injection starts at API 24. Android 5–6
        // devices continue to use the bundled scrcpy/ADB compatibility path.
        minSdk = 24
        targetSdk = 35
        versionCode = 13
        versionName = "0.4.0"

        testInstrumentationRunner = "android.app.Instrumentation"
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
}
