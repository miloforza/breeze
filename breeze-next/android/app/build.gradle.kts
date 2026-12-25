import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val betaVersion = Properties().apply {
    rootProject.file("version.properties").inputStream().use { load(it) }
}

// CI signs in a separate job with Breeze's own key; local builds use the debug key.
val unsigned = providers.environmentVariable("BREEZE_UNSIGNED").orNull == "1"

android {
    namespace = "app.melo.music"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
        resValues = true
    }

    defaultConfig {
        // Never shipped as is: the only flavor adds ".beta" (enforced below), so this
        // project cannot produce an APK that replaces the live app.melo.music.
        applicationId = "app.melo.music"
        minSdk = 26
        targetSdk = 35
        versionCode = betaVersion.getProperty("versionCode").toInt()
        versionName = betaVersion.getProperty("versionName")
    }

    flavorDimensions += "channel"
    productFlavors {
        create("beta") {
            dimension = "channel"
            applicationIdSuffix = ".beta"
            resValue("string", "app_name", "Breeze Beta")
        }
    }

    buildTypes {
        release {
            signingConfig = if (unsigned) null else signingConfigs.getByName("debug")
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }

    testOptions { unitTests.isReturnDefaultValues = true }
}

androidComponents {
    onVariants { variant ->
        val id = variant.applicationId
        val check = tasks.register("check${variant.name.replaceFirstChar(Char::uppercase)}BetaId") {
            val value = id
            doLast {
                if (value.get() != "app.melo.music.beta") {
                    throw GradleException("Refusing to build ${value.get()}: breeze-next only ships app.melo.music.beta.")
                }
            }
        }
        tasks.matching { it.name == "pre${variant.name.replaceFirstChar(Char::uppercase)}Build" }
            .configureEach { dependsOn(check) }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    val media3 = "1.11.1"
    implementation("androidx.media3:media3-exoplayer:$media3")
    implementation("androidx.media3:media3-exoplayer-hls:$media3")
    implementation("androidx.media3:media3-exoplayer-dash:$media3")
    implementation("androidx.media3:media3-session:$media3")
    implementation("androidx.work:work-runtime:2.10.1")
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
    testImplementation("junit:junit:4.13.2")
}

flutter {
    source = "../.."
}
