plugins {
    id("com.android.application") apply false
    id("org.jetbrains.kotlin.android") apply false
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()

rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory =
        newBuildDir.dir(project.name)

    project.layout.buildDirectory.value(newSubprojectBuildDir)
}

// Compatibility fix for file_picker only.
subprojects {
    if (project.name == "file_picker") {

        plugins.withId("com.android.library") {
            extensions.getByType<
                com.android.build.api.variant.LibraryAndroidComponentsExtension
            >().finalizeDsl { android ->
                android.compileSdk = 36
            }
        }

        tasks.withType<
            org.jetbrains.kotlin.gradle.tasks.KotlinJvmCompile
        >().configureEach {
            compilerOptions.jvmTarget.set(
                org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11
            )
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}