package com.noop.ui

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * #2430: on Apple, a selected personal daytime-stress lens must reach both foreground surfaces. Android has no
 * such switch any more: it always compares with the wearer's own earlier days.
 *
 * Source tripwires are appropriate here because SwiftUI call sites otherwise compile while
 * quietly omitting the preference, which is exactly how Today diverged from Stress detail.
 */
class StressPersonalBaselineSurfaceTest {
    private fun repoRoot(): File {
        val userDir = File(System.getProperty("user.dir") ?: ".")
        val candidates = listOf(userDir, File(userDir, ".."), File(userDir, "../.."))
        return candidates.firstOrNull { File(it, "Strand/Data/StressDayCurve.swift").isFile }
            ?: error("could not locate the repo root from ${userDir.absolutePath}")
    }

    private fun source(path: String): String = File(repoRoot(), path).readText()

    @Test
    fun `Apple detail and both Today implementations share the selected lens`() {
        val detail = source("Strand/Screens/StressView.swift")
        val producer = source("Strand/Data/StressDayCurve.swift")
        val today = source("Strand/Screens/TodayView.swift")
        val liquidToday = source("Strand/Liquid/LiquidTodayView.swift")
        val widget = source("StrandiOS/Widgets/WidgetPublish.swift")

        assertTrue(
            "Stress detail must pass the selected personal-baseline preference",
            Regex("DaytimeStressMode\\.selected\\([\\s\\S]*?personalBaseline:\\s*" +
                "PuffinExperiment\\.stressPersonalBaselineEnabled")
                .containsMatchIn(detail),
        )
        assertTrue(
            "Stress detail must analyze with the selected mode",
            Regex("DaytimeStress\\.analyze\\([\\s\\S]*?mode:\\s*mode,")
                .containsMatchIn(detail),
        )
        assertTrue(producer.contains("let mode = await DaytimeStressMode.selected("))
        assertTrue(
            "the shared Apple producer must analyze with the selected mode",
            Regex("DaytimeStress\\.analyze\\([\\s\\S]*?mode:\\s*mode,")
                .containsMatchIn(producer),
        )
        for ((name, body) in listOf("TodayView" to today, "LiquidTodayView" to liquidToday)) {
            assertTrue(
                "$name must pass the selected personal-baseline preference",
                Regex(
                    "StressDayCurve\\.today\\([\\s\\S]*?" +
                        "personalBaseline:\\s*PuffinExperiment\\.stressPersonalBaselineEnabled",
                ).containsMatchIn(body),
            )
        }
        assertTrue(
            "the Apple producer must keep a memo slot per lens, not one slot carrying the lens",
            producer.contains("memos[personalBaseline]"),
        )
        assertFalse(
            "the iOS widget publisher must retain StressDayCurve.today's day-relative default",
            widget.contains("personalBaseline:"),
        )
    }
}
