package com.noop.ui

import android.content.Context
import androidx.annotation.StringRes
import com.noop.R
import org.json.JSONArray

/**
 * One box of Today's Health monitor. This is the only list of small numbers on the page, so a reading can
 * never show twice. The [raw] is the stable persisted identifier: never rename one.
 */
enum class DashboardCard(val raw: String, @StringRes val titleRes: Int, val unit: String = "") {
    HRV("hrv", R.string.today_card_hrv, "ms"),
    RESTING_HR("restingHr", R.string.today_card_resting_hr, "bpm"),
    RESPIRATORY("respiratory", R.string.today_card_respiratory, "rpm"),
    BLOOD_OXYGEN("bloodOxygen", R.string.l10n_health_screen_blood_o_9bf5ed9b),
    SKIN_TEMP("skinTemp", R.string.today_card_skin_temp),
    STRESS("stress", R.string.today_card_stress),
    STEPS("steps", R.string.today_card_steps),
    CALORIES("calories", R.string.today_card_calories, "kcal"),
    VITALITY("vitality", R.string.today_card_vitality),
    FITNESS_AGE("fitnessAge", R.string.today_card_fitness_age, "yrs"),
    VO2MAX("vo2max", R.string.today_card_vo2max),
    STEPS_AVERAGE_30("stepsAverage30", R.string.steps_average_30),
    SLEEP("sleep", R.string.today_card_sleep),
    WEIGHT("weight", R.string.today_metric_weight),
    HYDRATION("hydration", R.string.today_card_hydration),

    // Default-OFF (#1862): opens the Coach launcher sheet and carries no reading. Opening it makes no
    // provider request.
    COACH("coach", R.string.nav_coach);

    companion object {
        fun fromRaw(raw: String?): DashboardCard? = entries.firstOrNull { it.raw == raw }

        /** Three rows of three. The recovery, sleep and strain scores are the rings above; Fitness Age and
         *  VO₂ max move weekly and live on Vitals. */
        val defaultSelection: List<DashboardCard> =
            listOf(HRV, RESTING_HR, RESPIRATORY, BLOOD_OXYGEN, SKIN_TEMP, STRESS, STEPS, CALORIES, VITALITY)

        fun hiddenOptions(shown: List<DashboardCard>): List<DashboardCard> = entries.filter { it !in shown }
    }
}

/**
 * Display-only persistence for the Health monitor's boxes: an ORDERED JSON array of the shown ids; a card not
 * in the list is hidden. SharedPreferences isn't reactive, so Today reads this once into remembered state and
 * updates that state when the editor saves.
 */
object DashboardCardPrefs {
    // Not the older "today.dashboardCards": that list was saved when the vitals had a card of their own, so
    // reading it here would hide them.
    private const val KEY_SELECTION = "today.healthTiles"

    /** The enabled cards in display order. An empty/unset value yields the default selection. */
    fun enabled(context: Context): List<DashboardCard> =
        decodeEnabled(NoopPrefs.of(context).getString(KEY_SELECTION, null))

    /** Persist the enabled cards in order. Disabled cards are simply omitted from the stored string. */
    fun setEnabled(context: Context, cards: List<DashboardCard>) {
        NoopPrefs.of(context).edit().putString(KEY_SELECTION, encode(cards)).apply()
    }

    fun encode(cards: List<DashboardCard>): String = JSONArray(cards.map { it.raw }).toString()

    /** Unknown ids are dropped and duplicates collapsed; nothing usable falls back to the default, so the
     *  card is never blank. */
    fun decodeEnabled(raw: String?): List<DashboardCard> {
        val ids = runCatching { JSONArray(raw.orEmpty()) }.getOrNull() ?: return DashboardCard.defaultSelection
        return (0 until ids.length()).mapNotNull { DashboardCard.fromRaw(ids.optString(it)) }.distinct()
            .ifEmpty { DashboardCard.defaultSelection }
    }
}
