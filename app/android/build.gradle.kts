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
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// The SDK platform android-36 is not installed on the trial machine (and may not be installed);
// plugins (camera_android_camerax, image_picker_android, ...) declare compileSdk = 36, so point
// them at the installed android-36.1 platform. Registered before the plugin scripts run, so this
// afterEvaluate hook runs before AGP finalises the DSL.
subprojects {
    if (project.name != "app") {
        afterEvaluate {
            extensions.findByType(com.android.build.gradle.LibraryExtension::class.java)?.let { ext ->
                val v = ext.compileSdkVersion
                if (v != null && v != "android-36.1") ext.compileSdkVersion("android-36.1")
            }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
