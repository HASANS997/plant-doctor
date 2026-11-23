allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

// مكتبة tflite_flutter بتبني كود الـ Java لـ JVM 11 بس ما بتحدد نسخة الـ Kotlin،
// فالـ Kotlin بياخد نسخة الـ JDK (25) والبناء بيفشل بـ "Inconsistent JVM Target".
// هون منخلي الـ Kotlin يطابق الـ Java (11) لهالمكتبة بس.
subprojects {
    if (name == "tflite_flutter") {
        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
            compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11)
        }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
