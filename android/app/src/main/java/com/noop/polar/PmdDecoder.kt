package com.noop.polar

// MARK: - Polar Measurement Data (PMD) decode — clean-room, pure, no android.bluetooth
//
// Faithful Kotlin twin of Packages/PolarProtocol/Sources/PolarProtocol/PmdDecoder.swift. Polar's PMD
// service is proprietary but PUBLICLY DOCUMENTED (Polar's official BLE SDK); this is NOOP's own clean
// parser of the documented byte layout — no Polar code, no firmware, nothing fabricated.
//
// PMD data notifications share a 10-byte header: byte 0 = measurement type, bytes 1..8 = timestamp
// (uint64 LE ns since 2000-01-01 UTC — the PMD epoch, NOT Unix — of the last sample), byte 9 = frame type
// (bit 7 = compressed flag; bits 0..6 = format).
// This decodes the PPI stream (0x03): heart rate + peak-to-peak (inter-beat) interval per beat — NOOP's
// HRV input, the same signal WHOOP R-R gives — so a Polar H10 / OH1 / Verity Sense needs no ECG peak
// detection. PPI is never compressed: each sample is a fixed 6-byte record (hr u8, ppi u16 LE, error u16
// LE, flags u8 [bit0 blocker, bit1 skinContact, bit2 skinContactSupported]).

/** A PMD measurement type (the subset NOOP recognises); an unrecognised type decodes to null (no guess). */
enum class PolarPmdMeasurement(val raw: Int) {
    ECG(0x00),
    PPG(0x01),
    ACC(0x02),
    PPI(0x03),
    GYRO(0x05),
    MAGNETOMETER(0x06);

    /** Short lower-case token for diagnostics / the debug strap log (e.g. "ecg", "ppi"). Engineer-facing,
     *  not localised. Twin of Swift PolarPmdMeasurement.label. */
    val label: String
        get() = when (this) {
            ECG -> "ecg"
            PPG -> "ppg"
            ACC -> "acc"
            PPI -> "ppi"
            GYRO -> "gyro"
            MAGNETOMETER -> "mag"
        }

    companion object {
        fun fromRaw(raw: Int): PolarPmdMeasurement? = entries.firstOrNull { it.raw == raw }
    }
}
