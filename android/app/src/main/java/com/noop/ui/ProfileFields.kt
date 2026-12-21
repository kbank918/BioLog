package com.noop.ui

import android.app.DatePickerDialog
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Visibility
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

/** The birthday, tappable to change, over the age it gives today. Shared by Settings and onboarding. */
@Composable
internal fun BirthdayField(profile: ProfileStore, onPick: (LocalDate) -> Unit) {
    val context = LocalContext.current
    val birthday = profile.birthday
    val date = birthday.format(DateTimeFormatter.ofPattern("d MMM yyyy", Locale.getDefault()))
    val age = uiString(R.string.profile_years_old, profile.age)
    val label = "${uiString(R.string.profile_birthday)}, $date, $age"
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
        Text(age, style = NoopType.caption, color = Palette.textSecondary)
    }
}

/** One eye's lens as written on a prescription; null is a blank box. */
internal data class EyeLens(val sph: Double? = null, val cyl: Double? = null, val axis: Int? = null)

internal data class EyePrescription(val right: EyeLens = EyeLens(), val left: EyeLens = EyeLens()) {

    /** "sph,cyl,axis;sph,cyl,axis", right eye first, blanks left empty. */
    fun encode(): String = listOf(right, left).joinToString(";") { eye ->
        listOf(eye.sph, eye.cyl, eye.axis).joinToString(",") { it?.toString().orEmpty() }
    }

    companion object {
        val SPH = quarterSteps(20.0)
        val CYL = quarterSteps(10.0)
        val AXIS = (1..180).toList()

        private fun quarterSteps(limit: Double): List<Double> =
            (-(limit * 4).toInt()..(limit * 4).toInt()).map { it / 4.0 }

        /** Anything the pickers could not have produced reads as blank. */
        fun decode(raw: String?): EyePrescription {
            val eyes = raw.orEmpty().split(";").map { part ->
                val v = part.split(",")
                EyeLens(
                    sph = v.getOrNull(0)?.toDoubleOrNull()?.takeIf { it in SPH },
                    cyl = v.getOrNull(1)?.toDoubleOrNull()?.takeIf { it in CYL },
                    axis = v.getOrNull(2)?.toIntOrNull()?.takeIf { it in AXIS },
                )
            }
            return EyePrescription(eyes.getOrElse(0) { EyeLens() }, eyes.getOrElse(1) { EyeLens() })
        }
    }
}

internal fun dioptres(value: Double): String =
    if (value == 0.0) "0.00" else String.format(Locale.US, "%+.2f", value)

@Composable
internal fun EyePrescriptionCard(value: EyePrescription, onChange: (EyePrescription) -> Unit) {
    SettingsCard(
        icon = Icons.Outlined.Visibility,
        title = uiString(R.string.profile_eye_title),
        blurb = uiString(R.string.profile_eye_blurb),
    ) {
        Column {
            EyeRow(uiString(R.string.profile_eye_right), value.right) { onChange(value.copy(right = it)) }
            SettingsRowDivider()
            EyeRow(uiString(R.string.profile_eye_left), value.left) { onChange(value.copy(left = it)) }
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

/** One box of the prescription. The wheel's first option clears it; a blank box opens at [start]. */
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
    val blank = uiString(R.string.profile_eye_not_set)
    val options = remember(blank) { listOf(blank) + steps.map(format) }
    Column {
        Text(name, style = NoopType.caption, color = Palette.textSecondary)
        WheelPickerField(
            value = value?.let(format) ?: "–",
            accessibility = "$eye $name, ${value?.let(format) ?: blank}",
            options = options,
            selectedIndex = steps.indexOf(value ?: start) + 1,
            dialogTitle = "$eye · $name",
            onSelected = { onChange(steps.getOrNull(it - 1)) },
        )
    }
}
