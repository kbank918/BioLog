package com.noop.ingest

import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Health Connect silently drops a runtime request for a permission the manifest does not declare, so every
 * write permission the writer asks for must be in AndroidManifest.xml (#412; VO2 max was missing).
 */
class HealthConnectManifestPermissionsTest {
    @Test fun everyRequestedWritePermissionIsDeclared() {
        val manifest = listOf("src/main/AndroidManifest.xml", "app/src/main/AndroidManifest.xml")
            .map { File(System.getProperty("user.dir"), it) }.first { it.exists() }.readText()
        val requested = HealthConnectWriter.VO2MAX_PERMISSIONS + HealthConnectWriter.EXERCISE_PERMISSIONS
        for (p in requested) assertTrue("$p is requested but not declared in the manifest", "\"$p\"" in manifest)
    }
}
