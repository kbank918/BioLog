package com.noop.ui

import com.noop.R
import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle

/**
 * In-app connection walkthrough. The number-one reason a strap won't connect is the official
 * WHOOP app holding it (a strap only pairs with ONE app at a time), followed by Bluetooth being
 * off or the runtime permission not granted. This card detects each blocker and gives a one-tap
 * fix, including deep-linking straight to the WHOOP app's info screen so the user can Force stop it.
 *
 * Shown on the Live screen whenever the strap isn't bonded yet; it disappears once connected.
 */
@Composable
fun ConnectionHelp(viewModel: AppViewModel, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    // Re-read the live state so the checks below re-evaluate after the user fixes something.
    val live by viewModel.live.collectAsStateWithLifecycle()

    val perms = remember {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
            arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
        else
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
    }
    val btOn = (context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)
        ?.adapter?.isEnabled == true
    val permGranted = perms.all {
        ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED
    }
    val whoopInstalled = remember { packageInstalled(context, WHOOP_PACKAGE) }

    val permLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) { viewModel.connect() }
    val enableBtLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) { /* user toggled Bluetooth; recomposition re-reads btOn */ }

    // A WHOOP 5/MG strap is a different situation: it DID connect (battery reads), so the generic
    // "is it on / is the WHOOP app holding it" checklist is misleading. Tell the user the honest
    // truth instead — the strap and their setup are fine; the live-data handshake just isn't ready.
    if (live.whoop5Detected) {
        NoopCard(modifier = modifier) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(uiString(R.string.l10n_connection_help_whoop_5_mg_experimental_109076ae), style = NoopType.headline, color = Palette.textPrimary)
                Text(
                    uiString(R.string.l10n_connection_help_your_strap_is_connected_and_we_8ab98ac6),
                    style = NoopType.footnote,
                    color = Palette.textSecondary,
                )
            }
        }
        return
    }

    NoopCard(modifier = modifier) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(uiString(R.string.l10n_connection_help_won_t_connect_run_through_these_cfef82f3), style = NoopType.headline, color = Palette.textPrimary)

            HelpStep(
                done = !whoopInstalled,
                title = uiString(R.string.l10n_connection_help_close_the_official_whoop_app_768d7d17),
                body = "The strap talks to one app at a time. Force stop the WHOOP app: swiping it away isn't enough.",
                actionLabel = "Open WHOOP app info",
                onAction = { openAppInfo(context, WHOOP_PACKAGE) },
            )
            HelpStep(
                done = btOn,
                title = uiString(R.string.l10n_connection_help_turn_bluetooth_on_75868e97),
                actionLabel = "Turn on Bluetooth",
                onAction = {
                    runCatching { enableBtLauncher.launch(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE)) }
                },
            )
            HelpStep(
                done = permGranted,
                title = uiString(R.string.l10n_connection_help_allow_nearby_devices_f7c74880),
                body = "BioLog needs this Bluetooth permission to find your strap.",
                actionLabel = "Grant permission",
                onAction = { permLauncher.launch(perms) },
            )
            HelpStep(
                done = false,
                title = uiString(R.string.l10n_connection_help_charge_it_and_put_it_on_31b04814),
                body = "A flat strap, or one that is off your wrist, can't be found.",
            )
        }
    }
}

/** One thing that can hold the strap back. A step that is done shows its name only. */
@Composable
private fun HelpStep(done: Boolean, title: String, body: String? = null, actionLabel: String? = null, onAction: () -> Unit = {}) {
    Row(horizontalArrangement = Arrangement.spacedBy(Metrics.space12)) {
        Icon(
            if (done) Icons.Filled.CheckCircle else Icons.Filled.RadioButtonUnchecked,
            contentDescription = if (done) "Done" else "To do",
            tint = if (done) Palette.accent else Palette.textTertiary,
            modifier = Modifier.size(20.dp),
        )
        Column(verticalArrangement = Arrangement.spacedBy(Metrics.space4)) {
            Text(title, style = NoopType.subhead, color = if (done) Palette.textSecondary else Palette.textPrimary)
            if (!done && body != null) Text(body, style = NoopType.footnote, color = Palette.textSecondary)
            if (!done && actionLabel != null) NoopButton(actionLabel, kind = NoopButtonKind.Secondary, onClick = onAction)
        }
    }
}

private const val WHOOP_PACKAGE = "com.whoop.android"

/** True if [pkg] is installed (used to detect the official WHOOP app). */
private fun packageInstalled(ctx: Context, pkg: String): Boolean =
    try { ctx.packageManager.getPackageInfo(pkg, 0); true } catch (e: Exception) { false }

/** Open an installed app's info screen (where the user can tap Force stop). */
private fun openAppInfo(ctx: Context, pkg: String) {
    runCatching {
        ctx.startActivity(
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", pkg, null))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }
}
