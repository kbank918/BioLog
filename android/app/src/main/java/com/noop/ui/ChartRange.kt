package com.noop.ui

import androidx.annotation.StringRes
import com.noop.R
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.temporal.TemporalAdjusters
import java.util.Locale

/**
 * The one set of chart scopes. [DAY] and [MONTH] plot one point per day; [WEEK] plots the average of each
 * of the last eight Monday weeks and [YEAR] of each of the last twelve months. [HOURS] is offered only
 * where the strap records through the day (heart rate).
 */
internal enum class ChartRange(@StringRes val labelRes: Int, @StringRes val longRes: Int) {
    HOURS(R.string.chart_range_hours, R.string.chart_range_hours_long),
    DAY(R.string.chart_range_day, R.string.chart_range_day_long),
    WEEK(R.string.chart_range_week, R.string.chart_range_week_long),
    MONTH(R.string.chart_range_month, R.string.chart_range_month_long),
    YEAR(R.string.chart_range_year, R.string.chart_range_year_long),
    ;

    /** First day of the window that ends on [latest]. */
    fun start(latest: LocalDate): LocalDate = when (this) {
        HOURS -> latest
        DAY -> latest.minusDays(6)
        WEEK -> bucketStart(latest).minusWeeks(7)
        MONTH -> latest.minusDays(29)
        YEAR -> bucketStart(latest).minusMonths(11)
    }

    private fun bucketStart(day: LocalDate): LocalDate = when (this) {
        WEEK -> day.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))
        YEAR -> day.withDayOfMonth(1)
        else -> day
    }

    /** Average [daily] (ISO day, value; oldest first) into this scope's points, each keyed by its first day. */
    fun points(daily: List<Pair<String, Double>>): List<Pair<String, Double>> {
        if (this != WEEK && this != YEAR) return daily
        return daily
            .mapNotNull { (day, value) -> parseDay(day)?.let { bucketStart(it).toString() to value } }
            .groupBy({ it.first }, { it.second })
            .map { (day, values) -> day to values.average() }
    }

    fun axisLabel(day: String): String =
        parseDay(day)?.format(DateTimeFormatter.ofPattern(if (this == YEAR) "MMM yy" else "d MMM", Locale.getDefault())) ?: day
}

internal fun parseDay(day: String): LocalDate? = runCatching { LocalDate.parse(day) }.getOrNull()
