package com.noop.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.noop.R
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.time.temporal.WeekFields
import java.util.Locale
import kotlin.math.abs

/** What a day's cell shows: a value short enough for a seventh of the screen, on a wash of [color]. */
internal data class DayMark(val text: String, val color: Color)

/** [month] as weeks of seven, blank where a cell belongs to the month either side. */
internal fun monthGrid(month: YearMonth, firstDay: DayOfWeek): List<List<LocalDate?>> {
    val lead = (month.atDay(1).dayOfWeek.value - firstDay.value + 7) % 7
    val cells = List<LocalDate?>(lead) { null } + (1..month.lengthOfMonth()).map { month.atDay(it) }
    return cells.chunked(7) { week -> week + List(7 - week.size) { null } }
}

/** The last recorded day of the nearest month before or after [day]'s that has any, skipping empty months. */
internal fun adjacentMonthDay(days: Collection<String>, day: String, forward: Boolean): String? {
    val byMonth = days.groupBy { it.take(7) }
    val month = day.take(7)
    val target = if (forward) byMonth.keys.filter { it > month }.minOrNull()
    else byMonth.keys.filter { it < month }.maxOrNull()
    return byMonth[target]?.max()
}

/** A metric's value cut to fit a cell: 12,345 steps read "12.3k", anything under a thousand is unchanged. */
internal fun dayCellValue(value: Double, format: (Double) -> String): String =
    if (abs(value) >= 1000) String.format(Locale.US, "%.1fk", value / 1000) else format(value)

/**
 * One month of recorded days, with [detail] for the chosen day under it, in place of a list that grows
 * for as long as the app is worn. [marks] is keyed by "yyyy-MM-dd"; it opens on the newest.
 */
@Composable
internal fun MonthCalendar(marks: Map<String, DayMark>, detail: @Composable (String) -> Unit) {
    val days = remember(marks) { marks.keys.filter { runCatching { LocalDate.parse(it) }.isSuccess } }
    var picked by rememberSaveable { mutableStateOf<String?>(null) }
    val day = picked?.takeIf { it in days } ?: days.maxOrNull() ?: return
    val locale = Locale.getDefault()
    val month = YearMonth.parse(day.take(7))
    val firstDay = WeekFields.of(locale).firstDayOfWeek

    Column(verticalArrangement = Arrangement.spacedBy(Metrics.gap)) {
        NoopCard(padding = 12.dp) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    MonthArrow(
                        Icons.AutoMirrored.Filled.KeyboardArrowLeft, uiString(R.string.calendar_previous_month),
                        adjacentMonthDay(days, day, forward = false),
                    ) { picked = it }
                    Text(
                        month.format(DateTimeFormatter.ofPattern("LLLL yyyy", locale)),
                        style = NoopType.headline,
                        color = Palette.textPrimary,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.weight(1f),
                    )
                    MonthArrow(
                        Icons.AutoMirrored.Filled.KeyboardArrowRight, uiString(R.string.calendar_next_month),
                        adjacentMonthDay(days, day, forward = true),
                    ) { picked = it }
                }
                // Each cell's own description already says its weekday.
                Row(Modifier.clearAndSetSemantics {}, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    for (i in 0L..6L) {
                        Text(
                            firstDay.plus(i).getDisplayName(TextStyle.SHORT, locale),
                            style = NoopType.footnote,
                            color = Palette.textTertiary,
                            textAlign = TextAlign.Center,
                            maxLines = 1,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
                monthGrid(month, firstDay).forEach { week ->
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        week.forEach { date ->
                            DayCell(date, marks[date.toString()], date.toString() == day, Modifier.weight(1f)) {
                                picked = date.toString()
                            }
                        }
                    }
                }
            }
        }
        detail(day)
    }
}

@Composable
private fun MonthArrow(icon: ImageVector, label: String, target: String?, onGo: (String) -> Unit) {
    Box(
        modifier = Modifier
            .size(44.dp)
            .clip(RoundedCornerShape(12.dp))
            .clickable(enabled = target != null, role = Role.Button) { target?.let(onGo) }
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = null, tint = Palette.textPrimary.copy(alpha = if (target != null) 1f else 0.3f))
    }
}

/** A day with no [mark] is only a number: there is nothing to open. */
@Composable
private fun DayCell(date: LocalDate?, mark: DayMark?, chosen: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val shape = RoundedCornerShape(10.dp)
    val spoken = if (date != null && mark != null) "${vitalReadingDateLabel(date.toString())}, ${mark.text}" else null
    Column(
        modifier = modifier
            .heightIn(min = 46.dp)
            .clip(shape)
            .then(
                if (spoken == null) Modifier
                else Modifier
                    .background(mark!!.color.copy(alpha = 0.18f))
                    .then(if (chosen) Modifier.border(2.dp, mark.color, shape) else Modifier)
                    .clickable(onClick = onClick)
                    .clearAndSetSemantics {
                        contentDescription = spoken
                        role = Role.Button
                        selected = chosen
                    },
            ),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        if (date == null) return@Column
        Text(
            date.dayOfMonth.toString(),
            style = NoopType.footnote,
            color = if (mark != null) Palette.textSecondary else Palette.textTertiary,
        )
        if (mark != null) {
            Text(mark.text, style = NoopType.number(12f), color = Palette.textPrimary, maxLines = 1, softWrap = false)
        }
    }
}
