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

val hasNonAsciiBuildPath = newBuildDir.asFile.absolutePath.any { it.code > 127 }
val asciiSubprojectBuildRoot =
    layout.dir(
        provider {
            java.io.File(
                System.getProperty("java.io.tmpdir"),
                "pocketledger-gradle-subprojects",
            )
        },
    )

subprojects {
    if (hasNonAsciiBuildPath && project.name != "app") {
        project.layout.buildDirectory.value(
            asciiSubprojectBuildRoot.map { it.dir(project.name) },
        )
    } else {
        val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
        project.layout.buildDirectory.value(newSubprojectBuildDir)
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
    if (hasNonAsciiBuildPath) {
        delete(asciiSubprojectBuildRoot)
    }
}
