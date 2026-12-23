package com.noop.ui

import android.content.Context
import com.noop.analytics.ProfileWeightSync
import com.noop.analytics.WeightReading
import com.noop.data.AppleDaily
import com.noop.data.LabMarkerRow
import com.noop.data.WhoopRepository
import com.noop.ingest.HealthConnectImporter

/**
 * Keeps the profile's weight and waist on the newest measurement, typed in the Lab Book or imported, so
 * every estimate that reads [ProfileStore.toUserProfile] (calories, workout energy, BMR, VO₂max) uses what
 * was last measured. The profile keeps its own number while there is no measurement.
 */
object MeasuredProfile {

    /** Both lists oldest first, as the Lab Book stores them. */
    internal fun apply(profile: ProfileStore, weights: List<WeightReading>, waists: List<LabMarkerRow>) {
        ProfileWeightSync.newest(weights)?.let { profile.weightKg = it.kg }
        waists.lastOrNull { it.value != null }?.value?.let { profile.waistCm = it }
    }

    /** Runs after every Health Connect import and whenever the Lab Book is read. */
    suspend fun sync(context: Context, repo: WhoopRepository) =
        apply(ProfileStore.from(context), weights(repo), repo.labMarkersByKey(LAB_STRAP_DEVICE_ID, "waist"))

    /** Every known body weight. [ProfileWeightSync.newest] keeps the first of a day, so a typed one leads. */
    suspend fun weights(repo: WhoopRepository): List<WeightReading> = weights(
        typed = repo.labMarkersByKey(LAB_STRAP_DEVICE_ID, "weight"),
        imported = listOf(WhoopRepository.APPLE_HEALTH_SOURCE, HealthConnectImporter.HC_DEVICE)
            .flatMap { repo.appleDaily(it, "0000-01-01", "9999-12-31") },
    )

    internal fun weights(typed: List<LabMarkerRow>, imported: List<AppleDaily>): List<WeightReading> =
        typed.asReversed().mapNotNull { row -> row.value?.let { WeightReading(row.day, it) } } +
            imported.mapNotNull { row -> row.weightKg?.let { WeightReading(row.day, it) } }
}
