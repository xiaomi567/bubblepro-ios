group = "com.ryanheise.just_audio"
version = "1.0"
val args = listOf("-Xlint:deprecation", "-Xlint:unchecked")

buildscript {
    // AppleMusic 客户端解密（坤音 temari 内核）用 Kotlin 编写
    val kotlinVersion = "2.1.0"
    val agpVersion = "9.0.1"
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:$agpVersion")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:$kotlinVersion")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

tasks.withType<JavaCompile>().configureEach {
    options.compilerArgs.addAll(args)
}

val agpMajor = com.android.Version.ANDROID_GRADLE_PLUGIN_VERSION.substringBefore('.').toInt()
if (agpMajor < 9) {
    apply(plugin = "org.jetbrains.kotlin.android")
}

android {
    namespace = "com.ryanheise.just_audio"
    compileSdk = 35

    defaultConfig {
        minSdk = 16
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
        getByName("test") {
            java.srcDirs("src/test/kotlin")
        }
    }

    lint {
        disable += listOf("AndroidGradlePluginVersion", "InvalidPackage", "GradleDependency", "NewerVersionAvailable")
    }
}

dependencies {
    val exoplayerVersion = "1.4.1"
    // 改成 api：HxEqProcessor 继承自 media3 的 BaseAudioProcessor，
    // app 模块（MainActivity 通过 MethodChannel 调用它）在编译期需要看到
    // media3-common，implementation 不会传递，会报 supertype 不可访问。
    api("androidx.media3:media3-exoplayer:$exoplayerVersion")
    api("androidx.media3:media3-exoplayer-dash:$exoplayerVersion")
    api("androidx.media3:media3-exoplayer-hls:$exoplayerVersion")
    api("androidx.media3:media3-exoplayer-smoothstreaming:$exoplayerVersion")
    // AppleMusic 客户端解密（坤音 temari 内核）所需
    implementation("com.google.code.gson:gson:2.11.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
}
