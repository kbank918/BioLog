package com.noop.ui

import androidx.annotation.StringRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FileUpload
import androidx.compose.material.icons.filled.MonitorHeart
import androidx.compose.material.icons.filled.MonitorWeight
import androidx.compose.material.icons.filled.Sensors
import androidx.compose.material.icons.filled.Straighten
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import com.noop.R
import com.noop.analytics.LabBookProjection
import com.noop.analytics.MarkerCatalog
import com.noop.data.LabMarkerRow
import java.util.UUID

/** The user's own devices, each with the Lab Book markers one measurement on it gives. */
internal enum class DeviceForm(
    @StringRes val titleRes: Int,
    @StringRes val detailRes: Int,
    val icon: ImageVector,
    val keys: List<String>,
) {
    BLOOD_PRESSURE(
        R.string.device_bp, R.string.device_bp_detail, Icons.Filled.Favorite,
        listOf(LabBookProjection.BP_SYSTOLIC_KEY, LabBookProjection.BP_DIASTOLIC_KEY, "resting_pulse"),
    ),
    SCALE(
        R.string.device_scale, R.string.device_scale_detail, Icons.Filled.MonitorWeight,
        listOf("weight", "body_fat", "muscle_mass", "body_water", "visceral_fat", "bone_mass"),
    ),
    TAPE(
        R.string.device_tape, R.string.device_tape_detail, Icons.Filled.Straighten,
        listOf("bicep", "chest", "waist"),
    ),
    ECG(
        R.string.device_ecg, R.string.device_ecg_detail, Icons.Filled.MonitorHeart,
        listOf("ecg_heart_rate", MarkerCatalog.ECG_RESULT_KEY),
    ),
    NERVE(
        R.string.device_nerve, R.string.device_nerve_detail, Icons.Filled.Sensors,
        listOf("nerve_score"),
    ),
}

/**
 * The rows one filled-in form saves. Blank boxes are skipped. Empty (nothing to save) while a number does
 * not parse, or while a blood pressure has only one of its two numbers.
 */
internal fun deviceReadingRows(
    form: DeviceForm,
    entries: Map<String, String>,
    takenAtMillis: Long,
    note: String,
): List<LabMarkerRow> {
    val epoch = takenAtMillis / 1000L
    val rows = form.keys.mapNotNull { key ->
        val raw = entries[key]?.trim().orEmpty()
        if (raw.isEmpty()) return@mapNotNull null
        val isText = key == MarkerCatalog.ECG_RESULT_KEY
        val number = if (isText) null else {
            raw.replace(',', '.').toDoubleOrNull()?.takeIf { it.isFinite() && it >= 0 } ?: return emptyList()
        }
        val marker = MarkerCatalog.definition(key) ?: return@mapNotNull null
        LabMarkerRow(
            id = "$key-$epoch-${UUID.randomUUID().toString().take(8)}",
            deviceId = EDITOR_STRAP_DEVICE_ID,
            markerKey = key,
            category = marker.category.raw,
            day = labDayKey(takenAtMillis),
            takenAt = epoch,
            value = number,
            valueText = if (isText) raw else null,
            unit = marker.canonicalUnit,
            source = "manual",
            note = note.trim().ifEmpty { null },
        )
    }
    val keys = rows.map { it.markerKey }
    val halfPressure = (LabBookProjection.BP_SYSTOLIC_KEY in keys) != (LabBookProjection.BP_DIASTOLIC_KEY in keys)
    return if (halfPressure) emptyList() else rows
}

/** What to add: one row per device, any other marker, or a file. */
@Composable
internal fun AddReadingSheet(
    onDismiss: () -> Unit,
    onDevice: (DeviceForm) -> Unit,
    onOther: () -> Unit,
    onImport: () -> Unit,
) {
    NoopBottomSheet(onDismiss = onDismiss) {
        Column {
            Text(
                uiString(R.string.l10n_marker_editor_screen_add_a_reading_ed7708ee),
                style = NoopType.title2, color = Palette.textPrimary, modifier = Modifier.padding(bottom = Metrics.space8),
            )
            DeviceForm.entries.forEach { form ->
                AddRow(form.icon, uiString(form.titleRes), uiString(form.detailRes)) { onDevice(form) }
                HorizontalDivider(color = Palette.hairline)
            }
            AddRow(Icons.Filled.Add, uiString(R.string.device_other), uiString(R.string.device_other_detail), onOther)
            HorizontalDivider(color = Palette.hairline)
            AddRow(
                Icons.Filled.FileUpload, uiString(R.string.l10n_lab_book_screen_import_readings_7ad0d28f),
                "CSV: date, marker, value, unit", onImport,
            )
        }
    }
}

@Composable
private fun AddRow(icon: ImageVector, title: String, detail: String, onClick: () -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth().clickable(onClick = onClick).heightIn(min = 60.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Metrics.space12),
    ) {
        Icon(icon, contentDescription = null, tint = Palette.accent, modifier = Modifier.size(22.dp))
        Column(modifier = Modifier.weight(1f)) {
            Text(title, style = NoopType.headline, color = Palette.textPrimary)
            Text(detail, style = NoopType.caption, color = Palette.textSecondary)
        }
        Icon(Icons.Filled.ChevronRight, contentDescription = null, tint = Palette.textTertiary, modifier = Modifier.size(16.dp))
    }
}

@Composable
internal fun DeviceReadingSheet(form: DeviceForm, onDismiss: () -> Unit, onSave: (List<LabMarkerRow>) -> Unit) {
    var entries by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    var takenAt by remember { mutableLongStateOf(System.currentTimeMillis()) }
    var note by remember { mutableStateOf("") }
    val rows = remember(entries, takenAt, note) { deviceReadingRows(form, entries, takenAt, note) }

    NoopBottomSheet(onDismiss = onDismiss) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(uiString(form.titleRes), style = NoopType.title2, color = Palette.textPrimary)
            Text(uiString(R.string.device_sheet_hint), style = NoopType.subhead, color = Palette.textSecondary)
            form.keys.mapNotNull(MarkerCatalog::definition).forEach { marker ->
                val text = entries[marker.key].orEmpty()
                val set = { value: String -> entries = entries + (marker.key to value) }
                EditorField(marker.displayName) {
                    if (marker.key == MarkerCatalog.ECG_RESULT_KEY) {
                        EditorTextField(text, set, uiString(R.string.device_ecg_result_hint))
                    } else {
                        NumberBox(text, set, "", marker.canonicalUnit)
                    }
                }
            }
            EditorField(uiString(R.string.device_date)) { DateRow(takenAt) { takenAt = it } }
            EditorField(uiString(R.string.device_note)) { EditorTextField(note, { note = it }, "") }
            NoopButton(uiString(R.string.device_save), Icons.Filled.Check, fullWidth = true, enabled = rows.isNotEmpty()) { onSave(rows) }
        }
    }
}
