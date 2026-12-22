package com.noop.ui

import com.noop.R
import com.noop.data.WhoopRepository
import java.time.LocalDate
import java.util.Locale
import kotlin.math.roundToInt
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * The chosen day under a vital detail's calendar: each raw source id resolves through the shared
 * [provenanceDisplayLabel] (strap → "Whoop", Health Connect → "Health Connect", Apple Health → "Apple
 * Health", the "-biolog" sibling → "On-device"), and each value reuses the model's own formatter + unit.
 * Blood Oxygen (SpO2) is the acceptance case.
 */
class VitalReadingsTableTest {

    private val strap = WhoopRepository.WHOOP_SOURCE            // "my-whoop"
    private val healthConnect = WhoopRepository.HEALTH_CONNECT_SOURCE  // "health-connect"
    private val appleHealth = WhoopRepository.APPLE_HEALTH_SOURCE      // "apple-health"

    // Blood Oxygen: %-formatted, ascending readings from three different sources — a strap reading, a
    // Health Connect import (e.g. a Galaxy Watch), and an Apple Health import.
    private val spo2Readings = listOf(
        VitalReading("2026-01-01", 96.0, strap),
        VitalReading("2026-01-02", 95.0, healthConnect),
        VitalReading("2026-01-03", 97.0, appleHealth),
    )
    private val spo2Format: (Double) -> String = { String.format(Locale.US, "%.0f", it) }

    @Test fun readingDatesShowWeekdaysIncludingTodayAndYesterday() {
        val today = LocalDate.parse("2026-09-30")
        assertEquals("Today · Wed", vitalReadingDateLabel("2026-09-30", today, Locale.US))
        assertEquals("Yesterday · Tue", vitalReadingDateLabel("2026-09-29", today, Locale.US))
        assertEquals("Sat 26 Sep", vitalReadingDateLabel("2026-09-26", today, Locale.US))
        assertEquals("bad-day", vitalReadingDateLabel("bad-day", today, Locale.US))
    }

    @Test fun sourceLabelsResolvePerSample() {
        assertEquals(
            listOf(
                DisplayText.Resource(R.string.today_source_whoop),
                DisplayText.Resource(R.string.today_source_health_connect),
                DisplayText.Resource(R.string.today_source_apple_health),
            ),
            spo2Readings.map { vitalReadingRow(it, "%", strap, spo2Format).source },
        )
    }

    @Test fun computedStrapSiblingReadsOnDevice() {
        val row = vitalReadingRow(
            VitalReading("2026-01-04", 55.0, "$strap-biolog"),
            "yrs",
            strap,
            { it.roundToInt().toString() },
        )
        assertEquals(DisplayText.Resource(R.string.today_source_on_device), row.source)
    }

    /**
     * #103/queue-11a follow-up: a spo2 candidate-fallback row (see [SPO2_CANDIDATE_ATTRIBUTION_SOURCE])
     * must resolve to "strap estimate (unverified)" — the SAME caption every other candidate-fallback
     * surface uses — never a device name, which would misrepresent an unvalidated estimate as a
     * calibrated reading.
     */
    @Test fun spo2CandidateSourceReadsStrapEstimateUnverified() {
        val row = vitalReadingRow(
            VitalReading("2026-08-24", 97.0, SPO2_CANDIDATE_ATTRIBUTION_SOURCE),
            "%",
            strap,
            spo2Format,
        )
        assertEquals(DisplayText.Resource(R.string.spo2_strap_estimate_caption), row.source)
    }

    @Test fun valueReusesModelFormatAndUnit() {
        // The row value is the model's own formatter applied to the reading, with the unit appended —
        // 41.7 ms rounds to "42 ms".
        val row = vitalReadingRow(
            VitalReading("2026-01-01", 41.7, strap),
            "ms",
            strap,
            { it.roundToInt().toString() },
        )
        assertEquals("42 ms", row.value)
    }

    @Test fun unitlessMetricLeavesNoTrailingSpace() {
        // Vitality has an empty unit; the value must not carry a dangling space.
        val row = vitalReadingRow(
            VitalReading("2026-01-01", 72.0, "$strap-biolog"),
            "",
            strap,
            { it.roundToInt().toString() },
        )
        assertEquals("72", row.value)
    }
}
