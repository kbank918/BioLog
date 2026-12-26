package com.noop.ui

import android.app.DatePickerDialog
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.noop.R
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs

/** What calories, heart rate zones and Fitness Age start from. First-run setup needs all four. */
internal enum class ProfileBasic(val labelRes: Int) {
    BIRTHDAY(R.string.profile_birthday),
    SEX(R.string.onboarding_sex),
    WEIGHT(R.string.l10n_onboarding_screen_weight_69c0b815),
    HEIGHT(R.string.l10n_onboarding_screen_height_3f608b49),
}

/** The birthday, tappable to change, over the age it gives today. Shared by the Lab Book and onboarding. */
@Composable
internal fun BirthdayField(profile: ProfileStore, onPick: (LocalDate) -> Unit) {
    val context = LocalContext.current
    val birthday = profile.birthday
    val unset = ProfileBasic.BIRTHDAY in profile.missing
    val date = if (unset) uiString(R.string.profile_eye_not_set)
    else birthday.format(DateTimeFormatter.ofPattern("d MMM yyyy", Locale.getDefault()))
    val age = if (unset) null else uiString(R.string.profile_years_old, profile.age)
    val label = listOfNotNull(uiString(R.string.profile_birthday), date, age).joinToString()
    Column(
        horizontalAlignment = Alignment.End,
        verticalArrangement = Arrangement.Center,
        modifier = Modifier
            .heightIn(min = 44.dp)
            .clickable {
                val today = LocalDate.now()
                fun millis(d: LocalDate) = d.atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
                DatePickerDialog(
                    context,
                    { _, y, m, d -> onPick(LocalDate.of(y, m + 1, d)) },
                    birthday.year, birthday.monthValue - 1, birthday.dayOfMonth,
                ).apply {
                    datePicker.minDate = millis(today.minusYears(ProfileStore.AGE_MAX.toLong()))
                    datePicker.maxDate = millis(today.minusYears(ProfileStore.AGE_MIN.toLong()))
                }.show()
            }
            .semantics(mergeDescendants = true) { contentDescription = label },
    ) {
        Text(date, style = NoopType.bodyNumber, color = Palette.accent)
        if (age != null) Text(age, style = NoopType.caption, color = Palette.textSecondary)
    }
}

/** The profile's own weight, used until there is a weighing. Stored in kg; [units] only labels it. */
@Composable
internal fun WeightField(profile: ProfileStore, units: UnitSystem, onPick: (Double) -> Unit) {
    val steps = remember { generateSequence(30.0) { it + 0.5 }.takeWhile { it <= 250.0001 }.toList() }
    val label = uiString(R.string.l10n_onboarding_screen_weight_69c0b815)
    WheelPickerField(
        value = if (ProfileBasic.WEIGHT in profile.missing) uiString(R.string.profile_eye_not_set)
        else UnitFormatter.massFromKilograms(profile.weightKg, units),
        accessibility = label,
        options = remember(units) { steps.map { UnitFormatter.massFromKilograms(it, units) } },
        selectedIndex = steps.indices.minBy { abs(steps[it] - profile.weightKg) },
        dialogTitle = label,
        onSelected = { onPick(steps[it]) },
    )
}

@Composable
internal fun HeightField(profile: ProfileStore, units: UnitSystem, onPick: (Double) -> Unit) {
    val steps = remember { (120..230).map(Int::toDouble) }
    val label = uiString(R.string.l10n_onboarding_screen_height_3f608b49)
    WheelPickerField(
        value = if (ProfileBasic.HEIGHT in profile.missing) uiString(R.string.profile_eye_not_set)
        else UnitFormatter.heightFromCentimeters(profile.heightCm, units),
        accessibility = label,
        options = remember(units) { steps.map { UnitFormatter.heightFromCentimeters(it, units) } },
        selectedIndex = steps.indices.minBy { abs(steps[it] - profile.heightCm) },
        dialogTitle = label,
        onSelected = { onPick(steps[it]) },
    )
}

/** One eye's lens as written on a prescription; null is a blank box. */
internal data class EyeLens(val sph: Double? = null, val cyl: Double? = null, val axis: Int? = null)

/** [ipd] is the distance between the pupils, in mm. */
internal data class EyePrescription(
    val right: EyeLens = EyeLens(), val left: EyeLens = EyeLens(), val ipd: Double? = null,
) {

    /** "sph,cyl,axis;sph,cyl,axis;ipd", right eye first, blanks left empty. */
    fun encode(): String = listOf(right, left).joinToString(";") { eye ->
        listOf(eye.sph, eye.cyl, eye.axis).joinToString(",") { it?.toString().orEmpty() }
    } + ";" + ipd?.toString().orEmpty()

    companion object {
        val SPH = quarterSteps(20.0)
        val CYL = quarterSteps(10.0)
        val AXIS = (1..180).toList()
        val IPD = (80..160).map { it / 2.0 }

        private fun quarterSteps(limit: Double): List<Double> =
            (-(limit * 4).toInt()..(limit * 4).toInt()).map { it / 4.0 }

        /** Anything the pickers could not have produced reads as blank. */
        fun decode(raw: String?): EyePrescription {
            val parts = raw.orEmpty().split(";")
            val eyes = parts.take(2).map { part ->
                val v = part.split(",")
                EyeLens(
                    sph = v.getOrNull(0)?.toDoubleOrNull()?.takeIf { it in SPH },
                    cyl = v.getOrNull(1)?.toDoubleOrNull()?.takeIf { it in CYL },
                    axis = v.getOrNull(2)?.toIntOrNull()?.takeIf { it in AXIS },
                )
            }
            return EyePrescription(
                eyes.getOrElse(0) { EyeLens() }, eyes.getOrElse(1) { EyeLens() },
                ipd = parts.getOrNull(2)?.toDoubleOrNull()?.takeIf { it in IPD },
            )
        }
    }
}

internal fun dioptres(value: Double): String =
    if (value == 0.0) "0.00" else String.format(Locale.US, "%+.2f", value)

@Composable
internal fun EyePrescriptionCard(value: EyePrescription, onChange: (EyePrescription) -> Unit) {
    NoopCard(padding = Metrics.space16) {
        Column {
            EyeRow(uiString(R.string.profile_eye_right), value.right) { onChange(value.copy(right = it)) }
            SettingsRowDivider()
            EyeRow(uiString(R.string.profile_eye_left), value.left) { onChange(value.copy(left = it)) }
            SettingsRowDivider()
            val ipd = uiString(R.string.profile_eye_ipd)
            SettingsFormRow(ipd, info = uiString(R.string.profile_eye_ipd_info)) {
                OptionalWheel(ipd, ipd, EyePrescription.IPD, value.ipd, 63.0, { "$it mm" }) { onChange(value.copy(ipd = it)) }
            }
        }
    }
}

@Composable
private fun EyeRow(eye: String, lens: EyeLens, onChange: (EyeLens) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(eye, style = NoopType.body, color = Palette.textPrimary)
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            LensField(eye, "SPH", EyePrescription.SPH, lens.sph, 0.0, ::dioptres) { onChange(lens.copy(sph = it)) }
            LensField(eye, "CYL", EyePrescription.CYL, lens.cyl, 0.0, ::dioptres) { onChange(lens.copy(cyl = it)) }
            LensField(eye, "AXIS", EyePrescription.AXIS, lens.axis, 90, { "$it°" }) { onChange(lens.copy(axis = it)) }
        }
    }
}

@Composable
private fun <T : Any> LensField(
    eye: String,
    name: String,
    steps: List<T>,
    value: T?,
    start: T,
    format: (T) -> String,
    onChange: (T?) -> Unit,
) {
    Column {
        Text(name, style = NoopType.caption, color = Palette.textSecondary)
        OptionalWheel("$eye $name", "$eye · $name", steps, value, start, format, onChange)
    }
}

/** One box of the prescription. The wheel's first option clears it; a blank box opens at [start]. */
@Composable
private fun <T : Any> OptionalWheel(
    spokenName: String,
    title: String,
    steps: List<T>,
    value: T?,
    start: T,
    format: (T) -> String,
    onChange: (T?) -> Unit,
) {
    val blank = uiString(R.string.profile_eye_not_set)
    val options = remember(blank) { listOf(blank) + steps.map(format) }
    WheelPickerField(
        value = value?.let(format) ?: "–",
        accessibility = "$spokenName, ${value?.let(format) ?: blank}",
        options = options,
        selectedIndex = steps.indexOf(value ?: start) + 1,
        dialogTitle = title,
        onSelected = { onChange(steps.getOrNull(it - 1)) },
    )
}
