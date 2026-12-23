package com.noop.ui

import android.content.SharedPreferences
import com.noop.data.AppleDaily
import com.noop.data.LabMarkerRow
import org.junit.Assert.assertEquals
import org.junit.Test

/** The profile follows the newest measurement. The real [ProfileStore] over an in-memory [FakeSharedPreferences]. */
class MeasuredProfileTest {

    private fun hcDay(day: String, kg: Double?) = AppleDaily(deviceId = "health-connect", day = day, weightKg = kg)

    private fun typed(key: String, day: String, value: Double, at: Long = 0) = LabMarkerRow(
        id = "$key-$day-$at", deviceId = "my-whoop", markerKey = key, category = "bodyMeasurement",
        day = day, takenAt = at, value = value, unit = "", source = "manual",
    )

    private fun weightAfter(typed: List<LabMarkerRow>, imported: List<AppleDaily>): Double {
        val profile = ProfileStore(FakeSharedPreferences()).apply { weightKg = 80.0 }
        MeasuredProfile.apply(profile, MeasuredProfile.weights(typed, imported), emptyList())
        return profile.weightKg
    }

    @Test
    fun weightTakesTheNewestDay_typedOrImported() {
        val imported = listOf(hcDay("2026-09-20", 73.0), hcDay("2026-09-25", 72.4), hcDay("2026-09-26", null))
        assertEquals(72.4, weightAfter(emptyList(), imported), 1e-4)
        assertEquals(71.5, weightAfter(listOf(typed("weight", "2026-09-27", 71.5)), imported), 1e-4)
        assertEquals(72.4, weightAfter(listOf(typed("weight", "2026-09-21", 71.5)), imported), 1e-4)
    }

    @Test
    fun onTheSameDay_theLastTypedWeightWins() {
        val twice = listOf(typed("weight", "2026-09-25", 71.0, at = 1), typed("weight", "2026-09-25", 71.5, at = 2))
        assertEquals(71.5, weightAfter(twice, listOf(hcDay("2026-09-25", 72.4))), 1e-4)
    }

    @Test
    fun withoutAMeasurement_theProfileKeepsItsOwnNumbers() {
        val profile = ProfileStore(FakeSharedPreferences()).apply { weightKg = 80.0; waistCm = 90.0 }
        MeasuredProfile.apply(profile, MeasuredProfile.weights(emptyList(), listOf(hcDay("2026-09-25", null))), emptyList())
        assertEquals(80.0, profile.weightKg, 1e-4)
        assertEquals(90.0, profile.waistCm, 1e-4)
    }

    @Test
    fun waistTakesTheLastTypedOne() {
        val profile = ProfileStore(FakeSharedPreferences())
        MeasuredProfile.apply(profile, emptyList(), listOf(typed("waist", "2026-09-20", 86.0), typed("waist", "2026-09-25", 84.5)))
        assertEquals(84.5, profile.waistCm, 1e-4)
    }

    // In-memory SharedPreferences reproducing the read/write contract ProfileStore relies on.
    private class FakeSharedPreferences : SharedPreferences {
        private val map = HashMap<String, Any?>()
        override fun getInt(key: String, defValue: Int): Int = map[key] as? Int ?: defValue
        override fun getLong(key: String, defValue: Long): Long = map[key] as? Long ?: defValue
        override fun getFloat(key: String, defValue: Float): Float = map[key] as? Float ?: defValue
        override fun getBoolean(key: String, defValue: Boolean): Boolean = map[key] as? Boolean ?: defValue
        override fun getString(key: String, defValue: String?): String? = map[key] as? String ?: defValue
        @Suppress("UNCHECKED_CAST")
        override fun getStringSet(key: String, defValues: MutableSet<String>?): MutableSet<String>? =
            map[key] as? MutableSet<String> ?: defValues
        override fun getAll(): MutableMap<String, *> = HashMap(map)
        override fun contains(key: String): Boolean = map.containsKey(key)
        override fun registerOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
        override fun unregisterOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
        override fun edit(): SharedPreferences.Editor = FakeEditor()

        private inner class FakeEditor : SharedPreferences.Editor {
            private val pending = HashMap<String, Any?>()
            private val removed = HashSet<String>()
            override fun putString(key: String, value: String?): SharedPreferences.Editor { pending[key] = value; return this }
            override fun putStringSet(key: String, values: MutableSet<String>?): SharedPreferences.Editor { pending[key] = values; return this }
            override fun putInt(key: String, value: Int): SharedPreferences.Editor { pending[key] = value; return this }
            override fun putLong(key: String, value: Long): SharedPreferences.Editor { pending[key] = value; return this }
            override fun putFloat(key: String, value: Float): SharedPreferences.Editor { pending[key] = value; return this }
            override fun putBoolean(key: String, value: Boolean): SharedPreferences.Editor { pending[key] = value; return this }
            override fun remove(key: String): SharedPreferences.Editor { removed.add(key); return this }
            override fun clear(): SharedPreferences.Editor { map.clear(); return this }
            override fun commit(): Boolean { flush(); return true }
            override fun apply() { flush() }
            private fun flush() {
                for (k in removed) map.remove(k)
                map.putAll(pending)
                pending.clear(); removed.clear()
            }
        }
    }
}
