package com.noop.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import com.noop.R

// MARK: - Section card (ports SettingsView's private SettingsSection)

/** A group of settings: one row until it is tapped, then its options below. [blurb] is behind the "i". */
@Composable
internal fun SettingsCard(
    icon: ImageVector,
    title: String,
    blurb: String = "",
    startsOpen: Boolean = false,
    status: String? = null,
    content: @Composable () -> Unit,
) {
    var open by rememberSaveable(title) { mutableStateOf(startsOpen) }
    val chevron by animateFloatAsState(if (open) 180f else 0f, label = "settingsCard")
    NoopCard(padding = 0.dp) {
        Column {
            SettingsRowHeader(
                icon, title,
                info = blurb.takeIf { open && it.isNotEmpty() },
                status = status,
                trailing = Icons.Filled.KeyboardArrowDown,
                trailingRotation = chevron,
                modifier = Modifier
                    .clickable { open = !open }
                    .semantics { stateDescription = if (open) "Open" else "Closed" },
            )
            if (open) {
                Column(
                    modifier = Modifier.padding(start = 20.dp, end = 20.dp, bottom = 20.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                ) { content() }
            }
        }
    }
}

/** A quiet button under a page's cards that opens the sheet to arrange or hide them. */
@Composable
internal fun CustomizeFooter(label: String, onClick: () -> Unit) {
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        TextButton(onClick = onClick, colors = ButtonDefaults.textButtonColors(contentColor = Palette.textTertiary)) {
            Icon(Icons.Filled.Tune, contentDescription = label, modifier = Modifier.size(Metrics.iconSmall))
            Spacer(Modifier.width(Metrics.space4))
            Text(uiString(R.string.today_customize_action), style = NoopType.footnote)
        }
    }
}

/** A settings row that opens another page. */
@Composable
internal fun SettingsLinkCard(icon: ImageVector, title: String, onClick: () -> Unit) {
    NoopCard(padding = 0.dp) {
        SettingsRowHeader(
            icon, title,
            trailing = Icons.AutoMirrored.Filled.KeyboardArrowRight,
            modifier = Modifier.clickable(onClick = onClick),
        )
    }
}

@Composable
private fun SettingsRowHeader(
    icon: ImageVector,
    title: String,
    trailing: ImageVector,
    modifier: Modifier = Modifier,
    info: String? = null,
    status: String? = null,
    trailingRotation: Float = 0f,
) {
    Row(
        modifier = modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 20.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(icon, contentDescription = null, tint = Palette.accent, modifier = Modifier.size(20.dp))
        TitleWithInfo(title, info = info, style = NoopType.headline, modifier = Modifier.weight(1f))
        if (status != null) Text(status, style = NoopType.subhead, color = Palette.textSecondary)
        Icon(trailing, contentDescription = null, tint = Palette.textTertiary, modifier = Modifier.size(22.dp).rotate(trailingRotation))
    }
}

// MARK: - Explanation behind an "i"

/** Small "i" that opens [text] in a dialog, so option lists stay short. Warnings and live status stay on screen. */
@Composable
internal fun InfoButton(title: String, text: String) {
    var open by rememberSaveable { mutableStateOf(false) }
    IconButton(onClick = { open = true }, modifier = Modifier.size(44.dp)) {
        Icon(
            Icons.Outlined.Info,
            contentDescription = uiString(R.string.option_info_about, title),
            tint = Palette.textTertiary,
            modifier = Modifier.size(18.dp),
        )
    }
    if (open) {
        AlertDialog(
            onDismissRequest = { open = false },
            containerColor = Palette.surfaceOverlay,
            title = { Text(title, style = NoopType.title2, color = Palette.textPrimary) },
            text = {
                Text(
                    text,
                    style = NoopType.body,
                    color = Palette.textSecondary,
                    modifier = Modifier.verticalScroll(rememberScrollState()),
                )
            },
            confirmButton = {
                TextButton(onClick = { open = false }) {
                    Text(uiString(R.string.l10n_components_close_bbfa773e), style = NoopType.body, color = Palette.accent)
                }
            },
        )
    }
}

/** An option or card title with its explanation behind an [InfoButton]. */
@Composable
internal fun TitleWithInfo(
    title: String,
    info: String?,
    modifier: Modifier = Modifier,
    style: TextStyle = NoopType.subhead,
    color: Color = Palette.textPrimary,
) {
    Row(modifier = modifier, verticalAlignment = Alignment.CenterVertically) {
        Text(title, style = style, color = color, modifier = Modifier.weight(1f, fill = false))
        if (info != null) InfoButton(title, info)
    }
}

// MARK: - Labelled toggle row (title + detail + trailing Switch)

/**
 * A title + explanatory detail on the left with a trailing [Switch], matching the in-section toggle idiom
 * the Strap/Health Connect sections already use. Used by the v5 Health & wellness group so every opt-in
 * reads consistently. The switch colours mirror the rest of Settings (gold track when on).
 */
@Composable
internal fun SettingsToggleRow(
    title: String,
    detail: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        TitleWithInfo(title, info = detail, modifier = Modifier.weight(1f))
        Switch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            colors = SwitchDefaults.colors(
                checkedThumbColor = Palette.surfaceBase,
                checkedTrackColor = Palette.accent,
                uncheckedThumbColor = Palette.textSecondary,
                uncheckedTrackColor = Palette.surfaceInset,
                uncheckedBorderColor = Palette.hairline,
            ),
        )
    }
}

// MARK: - Two-column form row (ports SettingsView's private FormRow)

/**
 * Label on the left, control on the right — the two-column form feel.
 *
 * KEEP THE CONTROL NARROW. Only the label is weighted, so Compose measures [control] FIRST against the
 * full row width and the label gets whatever is left. A control that wants the whole width (e.g. a
 * full-sentence helper text stacked under a stepper) starves the label to ~0 width, where it wraps one
 * character per line — rendering blank while inflating the row into a screen of dead space. Put
 * sentence-length copy in [info] instead; a SHORT right-aligned sub-value under the control (e.g. "Auto · 173 bpm") is
 * fine.
 */
@Composable
internal fun SettingsFormRow(label: String, info: String? = null, control: @Composable () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 44.dp)
            .padding(vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        TitleWithInfo(label, info = info, style = NoopType.body, modifier = Modifier.weight(1f))
        control()
    }
}

// MARK: - Shared bits

@Composable
internal fun SettingsRowDivider() {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 4.dp)
            .height(1.dp)
            .background(Palette.hairline),
    )
}

@Composable
internal fun SettingsNoteRow(icon: ImageVector, iconTint: Color, text: String) {
    Row(
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Icon(icon, contentDescription = null, tint = iconTint, modifier = Modifier.size(16.dp))
        Text(text, style = NoopType.footnote, color = Palette.textSecondary)
    }
}

@Composable
internal fun SettingsAttributionRow(repo: String, note: String) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier.semantics {
            contentDescription = uiString(R.string.l10n_settings_screen_repo_note_0a694b50, repo, note)
        },
    ) {
        Text("›", style = NoopType.headline, color = Palette.accent)
        Text(repo, style = NoopType.mono(12f), color = Palette.textPrimary)
        Text(
            uiString(R.string.l10n_settings_screen_note_a2481d6c, note),
            style = NoopType.footnote,
            color = Palette.textTertiary,
        )
    }
}
