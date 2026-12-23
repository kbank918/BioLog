package com.noop.analytics

/** One body-weight reading: the ISO `yyyy-MM-dd` day it belongs to, in kilograms. */
data class WeightReading(val day: String, val kg: Double)

/** The single resolver behind the profile weight and the Today Weight tile, so the two cannot differ. */
object ProfileWeightSync {

    /**
     * The newest reading, or null when there is none. ISO days sort chronologically, so no date parsing is
     * needed. On the same day `maxByOrNull` keeps the FIRST one, so the caller's order decides the tie.
     */
    fun newest(readings: List<WeightReading>): WeightReading? = readings.maxByOrNull { it.day }
}
