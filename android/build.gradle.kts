import org.gradle.api.tasks.compile.JavaCompile

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")

    tasks.withType<JavaCompile>().configureEach {
        options.compilerArgs.add("-Xlint:-options")
        options.compilerArgs.add("-nowarn")
    }
}

// 部分第三方插件（如 sqflite）会在 gradle.projectsEvaluated 中重新开启
// -Xlint:deprecation / -Xlint:unchecked，这里在任务执行前移除，避免过时 API 警告刷屏。
gradle.taskGraph.whenReady {
    gradle.rootProject.allprojects {
        tasks.withType<JavaCompile>().configureEach {
            options.compilerArgs.removeAll(listOf("-Xlint:deprecation", "-Xlint:unchecked"))
        }
    }
}

// AGP 9 会按每个模块自身的 compileSdk 校验 AAR 元数据，部分 Flutter 插件把
// compileSdk 写死为 33/34/35，导致 checkReleaseAarMetadata 失败。
// 这里把 Android 库模块的 compileSdk 统一提升到应用使用的版本（flutter.compileSdkVersion）。
// 在项目评估前注册 afterEvaluate，确保早于 AGP 自身读取 compileSdk。
gradle.beforeProject {
    afterEvaluate {
        if (plugins.hasPlugin("com.android.library")) {
            extensions.configure<com.android.build.api.dsl.LibraryExtension> {
                compileSdk = 36
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
