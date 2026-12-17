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
// AGP 9 checks every plugin module's compileSdk against its AndroidX
// dependencies, not only the app's. device_info_plus 9.x (held there by
// pdfx 2.6's constraint; pdfx 2.7+ drops it but needs photo_view 0.15)
// still declares 33 while its AndroidX libraries need 34, so plugins that
// declare less than the app's SDK level (Flutter 3.50: 36) are lifted to it.
subprojects {
    afterEvaluate {
        extensions.findByType<com.android.build.gradle.LibraryExtension>()?.let { android ->
            val minPluginCompileSdk = 36
            if ((android.compileSdk ?: 0) < minPluginCompileSdk) {
                android.compileSdk = minPluginCompileSdk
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
