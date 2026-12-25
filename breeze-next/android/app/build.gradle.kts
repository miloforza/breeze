import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val versions = Properties().apply {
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
        applicationId = "app.melo.music"
        minSdk = 26
        targetSdk = 35
    }

    flavorDimensions += "channel"
    productFlavors {
        create("beta") {
            dimension = "channel"
            applicationIdSuffix = ".beta"
            versionCode = versions.getProperty("versionCode").toInt()
            versionName = versions.getProperty("versionName")
            resValue("string", "app_name", "Breeze Beta")
            buildConfigField("boolean", "BETA", "true")
            manifestPlaceholders["linkScheme"] = "breeze-beta"
            manifestPlaceholders["widgets"] = "app.melo.music.host"
        }
        // The app people have: same ID as Breeze 0.6, so it installs over it and takes over its data.
        create("stable") {
            dimension = "channel"
            applicationIdSuffix = ".next"
            versionCode = versions.getProperty("stableVersionCode").toInt()
            versionName = versions.getProperty("stableVersionName")
            resValue("string", "app_name", "Breeze")
            buildConfigField("boolean", "BETA", "false")
            manifestPlaceholders["linkScheme"] = "breeze"
            manifestPlaceholders["widgets"] = "app.melo.music"
        }
    }

    buildTypes {
        release {
            signingConfig = if (unsigned) null else signingConfigs.getByName("debug")
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }

    // Plug-ins bring libraries for processors Breeze is not built for. A device that finds
    // its own kind picks those, and then Breeze itself is missing.
    val built = providers.gradleProperty("target-platform").orNull?.split(",")
    if (built != null) {
        val folders = mapOf(
            "android-arm" to "armeabi-v7a", "android-arm64" to "arm64-v8a",
            "android-x64" to "x86_64", "android-x86" to "x86",
        )
        packaging.jniLibs.excludes += folders.filterKeys { it !in built }.values.map { "lib/$it/**" }
    }

    testOptions { unitTests.isReturnDefaultValues = true }
}

androidComponents {
    onVariants { variant ->
        val expected = if (variant.flavorName == "beta") "app.melo.music.beta" else "app.melo.music.next"
        val check = tasks.register("check${variant.name.replaceFirstChar(Char::uppercase)}Id") {
            val value = variant.applicationId
            doLast {
                if (value.get() != expected) {
                    throw GradleException("Refusing to build ${value.get()} instead of $expected.")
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
