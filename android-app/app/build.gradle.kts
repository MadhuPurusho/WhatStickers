import org.gradle.api.tasks.Sync
import org.gradle.api.tasks.Exec

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

val nodeRuntimeDir = rootProject.file("node-runtime")
val generatedNodeAssets = layout.buildDirectory.dir("generated/nodejs-assets")
val installNodeDependencies by tasks.registering(Exec::class) {
    workingDir(nodeRuntimeDir)
    commandLine("npm", "ci", "--ignore-scripts", "--omit=dev", "--no-audit", "--no-fund")
    inputs.files(nodeRuntimeDir.resolve("package.json"), nodeRuntimeDir.resolve("package-lock.json"))
    outputs.dir(nodeRuntimeDir.resolve("node_modules"))
}

val stageNodeAssets by tasks.registering(Sync::class) {
    dependsOn(installNodeDependencies)
    into(generatedNodeAssets.map { it.dir("node-runtime") })
    from(nodeRuntimeDir) {
        include("package.json", "main.mjs", "mobile-crypto.mjs")
    }
    from(nodeRuntimeDir.resolve("node_modules")) {
        exclude(".bin/**", "**/.bin/**", ".package-lock.json", "sharp/**", "jimp/**", "@img/**")
        into("node_modules")
    }
    from(rootProject.projectDir.parentFile) {
        include("whatsapp.mjs", "system-session.mjs", "session-store.mjs", "sound-message.mjs", "sticker-constants.mjs")
    }
}

android {
    namespace = "org.whatstickers.studio"
    compileSdk = 36
    ndkVersion = "27.3.13750724"

    defaultConfig {
        applicationId = "org.whatstickers.studio"
        minSdk = 28
        targetSdk = 36
        versionCode = 1
        versionName = "1.0.0"
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
        externalNativeBuild {
            cmake {
                cppFlags += "-std=c++17"
                arguments += "-DANDROID_STL=c++_shared"
            }
        }
    }

    buildFeatures { compose = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    sourceSets {
        getByName("main") {
            assets.srcDir(generatedNodeAssets)
            jniLibs.srcDir("src/main/jniLibs")
        }
    }
    externalNativeBuild {
        cmake { path = file("src/main/cpp/CMakeLists.txt"); version = "3.22.1" }
    }
    packaging {
        jniLibs {
            useLegacyPackaging = false
            pickFirsts += "**/libc++_shared.so"
        }
    }
}

tasks.configureEach {
    if (name.startsWith("merge") && name.endsWith("Assets")) dependsOn(stageNodeAssets)
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2026.06.01"))
    implementation("androidx.activity:activity-compose:1.12.4")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.material3:material3")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    implementation("androidx.documentfile:documentfile:1.1.0")
    implementation("com.google.zxing:core:3.5.3")
    implementation("dev.ffmpegkit-maintained:ffmpeg-kit-full:8.1.9")
}
