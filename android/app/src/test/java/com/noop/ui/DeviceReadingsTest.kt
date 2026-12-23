package com.noop.ui

import com.noop.analytics.MarkerCatalog
import com.noop.ingest.HealthConnectImporter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DeviceReadingsTest {
    private fun rows(form: DeviceForm, vararg entries: Pair<String, String>) =
        deviceReadingRows(form, mapOf(*entries), takenAtMillis = 1_766_000_000_000L, note = " ")

    @Test
    fun everyBoxHasAMarker() {
        DeviceForm.entries.flatMap { it.keys }.forEach { assertNotNull(it, MarkerCatalog.definition(it)) }
    }

    @Test
    fun blankBoxesAreSkipped_andACommaDecimalIsRead() {
        val saved = rows(DeviceForm.SCALE, "weight" to "72,4", "body_fat" to "", "muscle_mass" to "55.1")
        assertEquals(listOf("weight" to 72.4, "muscle_mass" to 55.1), saved.map { it.markerKey to it.value })
        assertEquals(null, saved[0].note)
    }

    @Test
    fun aBadNumberOrHalfABloodPressureSavesNothing() {
        assertTrue(rows(DeviceForm.SCALE, "weight" to "72.4", "body_fat" to "1.2.3").isEmpty())
        assertTrue(rows(DeviceForm.BLOOD_PRESSURE, "bp_systolic" to "120", "resting_pulse" to "60").isEmpty())
        assertEquals(2, rows(DeviceForm.BLOOD_PRESSURE, "bp_systolic" to "120", "bp_diastolic" to "78").size)
    }

    @Test
    fun aTapeMeasureSavesOnlyWhatWasMeasured() {
        val saved = rows(DeviceForm.TAPE, "bicep" to "35.5", "waist" to "84")
        assertEquals(listOf("bicep" to 35.5, "waist" to 84.0), saved.map { it.markerKey to it.value })
        assertTrue(saved.all { it.unit == "cm" })
    }

    @Test
    fun theEcgResultIsKeptAsWords() {
        val row = rows(DeviceForm.ECG, "ecg_result" to "Normal sinus rhythm").single()
        assertEquals("Normal sinus rhythm", row.valueText)
        assertEquals(null, row.value)
    }

    @Test
    fun reimportingACuffReadingGivesTheSameRows() {
        val read = { HealthConnectImporter.bloodPressureRows(1_766_000_000L, "2025-12-17", 121.0, 79.0) }
        assertEquals(read(), read())
        assertEquals(listOf("bp_systolic" to 121.0, "bp_diastolic" to 79.0), read().map { it.markerKey to it.value })
    }
}
