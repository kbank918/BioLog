package com.noop.ui

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class StressRawReadScopeTest {
    private fun source(path: String): String {
        var dir: File? = File(System.getProperty("user.dir"))
        repeat(5) {
            val current = dir ?: return@repeat
            val candidate = File(current, "app/src/main/java/com/noop/$path")
            if (candidate.isFile) return candidate.readText()
            dir = current.parentFile
        }
        error("$path not found from ${System.getProperty("user.dir")}")
    }

    @Test
    fun theCurveReadsThroughTheDeviceAwareUnions() {
        val text = source("widget/StressWidgetProducer.kt")
        val reads = Regex("repo\\.(\\w+)\\(").findAll(text).map { it.groupValues[1] }.toSet()
        assertEquals(
            setOf(
                "sleepSessionsUnion", "computedSleepSessionsUnion", "hrUnionFingerprint",
                "hrSamplesUnion", "gravitySamplesUnion", "hrBucketsUnion", "workoutsAllSources",
            ),
            reads,
        )
    }

    @Test
    fun storedDailyStressRemainsCanonical() {
        assertTrue(source("ui/StressScreen.kt").contains("metricSeries(\"my-whoop\", \"stress\""))
    }
}
