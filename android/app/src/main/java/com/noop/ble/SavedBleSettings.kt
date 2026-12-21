package com.noop.ble

import android.content.Context
import com.noop.ui.NoopPrefs

/**
 * The persisted BLE settings, pushed to the client by whoever starts the process: AppViewModel when the app is
 * opened, [WhoopConnectionService] when the OS restarts it with no UI. The client itself starts with all of
 * them off, so a restart that skipped this silently stopped continuous HRV capture for the rest of the night.
 */
internal fun WhoopBleClient.applySavedSettings(context: Context) {
    setKeepStreamForData(continuousHrvEffective(context))
    applyPowerSaving(context)
    if (NoopPrefs.detailedCapture(context)) setDetailedCapture(true)
}

/** Continuous capture needs the background link that carries it, so both switches must be on. */
internal fun continuousHrvEffective(context: Context): Boolean =
    NoopPrefs.continuousHrv(context) && NoopPrefs.backgroundConnection(context)

/** The Power-saving levers plus the independent sync-speed ones; see AppViewModel.applyPowerSaving. */
internal fun WhoopBleClient.applyPowerSaving(context: Context) {
    val on = NoopPrefs.powerSaving(context)
    // #533: the SAFE half of #477's connection-priority management shipped fully implemented but
    // DORMANT — nothing ever called this, so refreshConnectionPriority early-returned and EVERY
    // historical offload ran at the stack default. Behind the experimental toggle it escalates to HIGH
    // for the bounded offload burst (faster backlog drain). The RISKY idle→LOW_POWER half stays at 0
    // (still dormant, #478), and live-HR does not escalate (see WhoopBleClient.escalateForLiveHr) —
    // realtimeArmed covers the overnight capture window, which would otherwise hold HIGH for hours.
    // #477/#1005: the RISKY idle->LOW_POWER half was hard-coded to 0 here, so it was dormant for
    // everyone and its own validation plan could never run. Reads the pref now; still 0 by default,
    // so this changes nothing for anyone who has not deliberately set it.
    setConnectionPriorityManagement(
        enabled = NoopPrefs.fastHistorySync(context),
        idleThrottleBatteryPct = NoopPrefs.idleThrottleBatteryPct(context),
    )
    // #533: the second, orthogonal sync-speed lever — prefer LE 2M around the offload burst. Also
    // independent of the Power-saving master, and its own toggle so a field report can tell the two
    // apart (they have opposite battery profiles). No-op unless on.
    setFastLinkPhy(NoopPrefs.fastLinkPhy(context))
    // Low refresh is a sub-option too: only in effect while the master is on. Unlike the levers
    // around it, it is NOT battery-gated once chosen — it moves the BASE cadence to hourly.
    setLowRefreshMode(on && NoopPrefs.lowRefresh(context))
    setLowBatteryOffloadThrottle(if (on) NoopPrefs.powerSavingBatteryPct(context) else 0)
    // HRV pause is a sub-option: only effective while the master is on (defaults on when it is), and
    // now battery-%-aware like the offload lever — pass the same threshold.
    setPauseCaptureOnPowerSave(
        on && NoopPrefs.pauseHrvOnPowerSave(context),
        NoopPrefs.powerSavingBatteryPct(context),
    )
}
