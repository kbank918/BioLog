import SwiftUI
import StrandDesign
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Smart alarm (#207) — the iOS/macOS surface.
///
/// HONEST by design: a sideloaded, backgrounded app on iOS can't fire a dependable LOUD wake alarm
/// (that needs the critical-alert entitlement, which a non-App-Store build doesn't have), so this
/// platform deliberately does NOT offer a wake alarm. The dependable phone wake lives on Android,
/// which has the exact-alarm primitive. Here we offer the cross-platform WIND-DOWN nudge — a gentle
/// evening reminder — and we say plainly why there's no wake alarm, rather than promising one we
/// can't keep.
struct SmartAlarmView: View {
    // #766: this is now the ONE alarm surface. The strap's silent firmware wake-alarm used to live in a
    // separate card over in Automations, which let users conflate it with the wind-down reminder; it's
    // moved here so every wake/wind-down control sits together. Needs the model (to arm/disarm the strap
    // alarm over BLE) and the behavior store (the alarm's persisted on/time/weekdays).
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var behavior: BehaviorStore

    @State private var windDownOn = WindDownNudge.isEnabled
    /// Shown when the user flips the nudge on but notifications are denied at the OS level — the reminder
    /// can never fire, so we revert the switch and point them to Settings instead of failing silently.
    @State private var showNotifDeniedAlert = false
    /// Earliest wake time the nudge is derived from (minutes since midnight). Seeded from the store.
    @State private var wakeMinutes = WindDownNudge.wakeMinutes

    // PR#554 (MumiZed) — per-day wake overrides. `perDayOn` reflects whether ANY override is set; the
    // `overrides` map mirrors the store so the pickers stay in sync. Additive: with none set, the nudge
    // behaves exactly as before (one wake time for every evening).
    @State private var perDayOn = WindDownNudge.hasPerDayOverrides
    @State private var overrides: [Int: Int] = WindDownNudge.perDayWakeOverrides

    // #34: consecutive times the strap reported back a DIFFERENT alarm time than we sent (set in
    // FrameRouter). ≥2 = the strap is persistently refusing the alarm (a corrupted clock/alarm register),
    // which the strapRejectedCard surfaces with reset guidance. @AppStorage so it updates live.
    @AppStorage("alarm.rejectStreak") private var alarmRejectStreak = 0
    /// Calendar weekday numbers laid out Monday-first (Mon…Sun → 2,3,4,5,6,7,1), matching AutomationsView.
    private static let weekdayOrder = [2, 3, 4, 5, 6, 7, 1]

    var body: some View {
        ScreenScaffold(title: "Alarms") {
            VStack(alignment: .leading, spacing: NoopMetrics.gap) {
                nextAlarmCard
                strapAlarmCard
                windDownCard
                if behavior.smartAlarmEnabled || windDownOn { perDayCard }
            }
        }
        .alert(String(localized: "Notifications are off"), isPresented: $showNotifDeniedAlert) {
            Button(String(localized: "Open Settings")) { Self.openNotificationSettings() }
            Button(String(localized: "Not now"), role: .cancel) {}
        } message: {
            Text("Turn on notifications for BioLog in Settings to get your wind-down reminder.")
        }
    }

    /// Deep-link to the OS notification settings so a user who denied can flip it back on — the system
    /// permission dialog only appears once, so Settings is the only recovery path.
    private static func openNotificationSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #elseif os(macOS)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
            NSWorkspace.shared.open(url)
        }
        #endif
    }

    /// The next buzz, counting down. Nothing here while no alarm is set, or the strap will not take it.
    private var nextAlarmCard: some View {
        TimelineView(.periodic(from: .now, by: 60)) { tick in
            if let countdown = strapAlarmCountdown(from: tick.date) {
                NoopCard {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Next alarm").strandOverline()
                        Text(verbatim: countdown)
                            .font(StrandFont.number(22)).foregroundStyle(StrandPalette.accent)
                            .fixedSize(horizontal: false, vertical: true)
                        if let stamp = nextStrapAlarmStamp(from: tick.date) {
                            Text(verbatim: stamp).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var strapAlarmInfo: String {
        #if os(iOS)
        let backup = String(localized: "BioLog also schedules a backup notification at your wake time, but a sideloaded app can't sound a guaranteed wake on this device (that needs a critical-alert permission this build doesn't have), so Focus or silent mode can still mute it.")
        #else
        let backup = String(localized: "BioLog on a Mac schedules no backup notification, so nothing else goes off at your wake time.")
        #endif
        return [
            String(localized: "Arms the strap to buzz at your wake time, even if BioLog is closed. Sends the exact alarm command the official app sends, confirmed buzzing on a real WHOOP 4.0 (community wire capture + on-device test, #535). On a WHOOP 5/MG this is experimental and only arms while Protocol probes is on (Test Centre → 5/MG protocol diagnostics). Keep a backup alarm for anything you truly can't miss."),
            backup,
        ].joined(separator: "\n\n")
    }

    private var strapAlarmCard: some View {
        NoopCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                cardTitle("Strap wake-alarm", icon: "alarm.fill")
                SettingsToggleRow("Wake me with a strap buzz", info: strapAlarmInfo, isOn: $behavior.smartAlarmEnabled)
                if behavior.smartAlarmEnabled {
                    Divider().overlay(StrandPalette.hairline)
                    SettingsFormRow("Wake at") {
                        DatePicker("", selection: alarmTimeBinding, displayedComponents: .hourAndMinute)
                            .labelsHidden().datePickerStyle(.compact)
                            .accessibilityLabel("Strap alarm wake time")
                    }
                    if !overrides.isEmpty {
                        Text("Some days have a time of their own, set below.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    }
                    Divider().overlay(StrandPalette.hairline)
                    alarmWeekdayPicker
                    Divider().overlay(StrandPalette.hairline)
                    if !strapAlarmWillArm {
                        warning("WHOOP 5/MG strap alarms require Protocol probes (Test Centre → 5/MG protocol diagnostics). Your wake time is saved, but BioLog does not send it to the strap while Protocol probes is off. An alarm sent earlier may still be set on the strap. Keep a backup alarm.")
                    } else if alarmRejectStreak >= 2 {
                        // The strap answered with another time twice in a row, so it will not buzz when asked.
                        warning("Your strap isn't accepting the alarm: it keeps reporting a different time than BioLog sends. Reset the strap in the official WHOOP app (or fully charge it and reconnect), and use your phone's Clock alarm until it takes.")
                    } else {
                        // Stays on the page: someone who sleeps through a buzz has to know this before the night.
                        Text("A silent buzz, not a sound. Keep your phone's Clock alarm as your backup.")
                            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !model.whoop5Detected {
                        HStack(spacing: 0) {
                            NoopButton("Check what the strap has stored", kind: .secondary, fullWidth: true) {
                                model.ble.getStrapAlarm()
                            }
                            InfoButton("Check what the strap has stored",
                                       info: String(localized: "The answer from the strap appears in your strap log and debug export, with the raw bytes it replied with."))
                        }
                    }
                }
            }
            .onChangeCompat(of: behavior.smartAlarmEnabled) { _ in model.applySmartAlarm() }
            .onChangeCompat(of: behavior.smartAlarmMinutes) { _ in model.applySmartAlarm() }
            .onChangeCompat(of: behavior.smartAlarmWeekdays) { _ in model.applySmartAlarm() }
        }
    }

    private var windDownCard: some View {
        NoopCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                SettingsToggleRow("Remind me to wind down",
                                  info: String(localized: "A calm evening reminder, timed from your wake time and usual sleep need. It's a suggestion, not an alarm."),
                                  isOn: $windDownOn)
                    .onChangeCompat(of: windDownOn) { on in
                        WindDownNudge.setEnabled(on) { outcome in
                            // Notifications refused: the switch goes back, so it never claims a reminder that cannot fire.
                            if outcome == .denied {
                                windDownOn = false
                                showNotifDeniedAlert = true
                            }
                        }
                    }
                if windDownOn {
                    Divider().overlay(StrandPalette.hairline)
                    SettingsFormRow("Your usual wake time",
                                    info: String(localized: "The reminder comes \(WindDownNudge.offsetHoursMinutes.hours)h \(WindDownNudge.offsetHoursMinutes.minutes)m before this. This time does not wake you.")) {
                        DatePicker("", selection: wakeBinding, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .accessibilityLabel("Your usual wake time")
                    }
                    Text("You'll be reminded around \(timeLabel(WindDownNudge.nudgeMinuteOfDay())).")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                }
            }
        }
    }

    /// One set of times for both the alarm and the reminder, so it has a card of its own.
    private var perDayCard: some View {
        NoopCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                SettingsToggleRow("Different wake time per day",
                                  info: String(localized: "Set a wake time for specific days (a lie-in at the weekend, say). These times move your strap alarm AND the evening reminder on those days.") + "\n\n" + untouchedDayExplainer,
                                  isOn: $perDayOn)
                    .onChangeCompat(of: perDayOn) { on in
                        if !on {
                            for weekday in 1...7 { WindDownNudge.setWakeOverride(weekday: weekday, minutes: nil) }
                            overrides = [:]
                            model.applySmartAlarm()
                        }
                    }
                if perDayOn {
                    VStack(spacing: 8) {
                        ForEach(Self.weekdayOrder, id: \.self) { weekdayOverrideRow($0) }
                    }
                }
            }
        }
    }

    private func cardTitle(_ title: LocalizedStringKey, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(StrandPalette.accent).accessibilityHidden(true)
            Text(title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
        }
    }

    private func warning(_ text: LocalizedStringKey) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(StrandFont.footnote).foregroundStyle(StrandPalette.statusWarning)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// False while a WHOOP 5/MG is connected with Protocol probes off: BioLog then sends it nothing.
    private var strapAlarmWillArm: Bool {
        !(model.whoop5Detected && !PuffinExperiment.isEnabled)
    }

    /// The one moment every alarm readout on this screen is derived from, or nil when nothing will fire.
    ///
    /// Single funnel on purpose. This resolver was called from three places, each repeating the gate and
    /// the argument list, which is three chances for one of them to drift from what the strap is actually
    /// armed with. `nextSmartAlarmDate` is the same pure function `applySmartAlarm` arms from, and the
    /// overrides go in so a day with its own time resolves to THAT time.
    ///
    /// `from` is a parameter so the ticking countdown re-resolves against the clock it is given rather
    /// than a `Date()` captured somewhere else.
    private func nextStrapAlarm(from now: Date = Date()) -> Date? {
        guard behavior.smartAlarmEnabled, strapAlarmWillArm else { return nil }
        return AppModel.nextSmartAlarmDate(minutes: behavior.smartAlarmMinutes,
                                           weekdays: behavior.smartAlarmWeekdays,
                                           overrides: overrides,
                                           from: now)
    }

    /// The next alarm as a weekday, date and time: "Mon 21 Sep 10:28".
    ///
    /// The absolute companion to the countdown, the way a phone's clock app pairs them. "In 17 hours" is
    /// what you want at a glance; the stamp underneath is what you check when the answer matters, and it
    /// carries the DATE, which is what actually settles "tonight or tomorrow".
    ///
    /// Takes the SAME clock the countdown was resolved from. Reading `Date()` here instead would give the
    /// two lines two clocks up to a tick apart, and `nextSmartAlarmDate` returns the next strictly-future
    /// fire: straddle that moment and the countdown says "less than a minute" while the stamp names
    /// tomorrow. Two lines disagreeing about one fact is the exact defect this screen exists to remove.
    private func nextStrapAlarmStamp(from now: Date = Date()) -> String? {
        nextStrapAlarm(from: now).map { date in
            let formatter = DateFormatter()
            formatter.locale = AppLanguage.activeLocale
            formatter.setLocalizedDateFormatFromTemplate("EEE d MMM jj:mm")
            return formatter.string(from: date)
        }
    }

    /// How long until the strap alarm next buzzes, as "18 hours, 6 minutes", or nil when no alarm is set.
    ///
    /// A wall-clock time answers "when", but not "is that tonight or tomorrow", which is the question an
    /// alarm actually raises when you are looking at it in the evening. Resolved through the same
    /// `nextSmartAlarmDate` the strap is armed from, so a per-day override counts down to ITS time.
    ///
    /// `DateComponentsFormatter` rather than hand-built text because the unit words pluralise differently
    /// per language, and an app that ships nine of them should not be writing "1 hours".
    private func strapAlarmCountdown(from now: Date) -> String? {
        guard let next = nextStrapAlarm(from: now) else { return nil }
        let seconds = next.timeIntervalSince(now)
        // Under a minute there is no useful number left, and "in 0 minutes" reads like a bug.
        guard seconds >= 60 else { return String(localized: "Alarm in less than a minute") }
        let formatter = DateComponentsFormatter()
        formatter.calendar = {
            var cal = Calendar.current
            cal.locale = AppLanguage.activeLocale
            return cal
        }()
        formatter.unitsStyle = .full
        // Days included because a weekday-restricted alarm can be up to a week out, and "151 hours" is
        // not an answer. Leading zero units are dropped, so a same-day alarm stays "18 hours, 6 minutes".
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.zeroFormattingBehavior = .dropAll
        formatter.maximumUnitCount = 3
        guard let span = formatter.string(from: seconds), !span.isEmpty else { return nil }
        return String(localized: "Alarm in \(span)")
    }

    /// What a day with no override of its own actually does.
    ///
    /// There is no single fallback to show: the strap alarm falls back to its OWN time while the reminder
    /// falls back to the usual wake time above, and a row can only display one number. It displays the
    /// reminder's, so a day the alarm will fire at 10:00 can sit in this list reading 13:00. Naming both
    /// beats picking one and being wrong half the time. Hoisted out of the view body to keep this screen
    /// clear of the iOS type-check budget.
    ///
    /// Both base times are real settings, so `timeLabel` is right here and matches the "You'll be reminded
    /// around ..." line directly above.
    private var untouchedDayExplainer: String {
        guard behavior.smartAlarmEnabled else {
            return String(localized: "Days you leave alone use the usual wake time above.")
        }
        let alarm = timeLabel(behavior.smartAlarmMinutes)
        let usual = timeLabel(wakeMinutes)
        return String(localized: "Days you leave alone keep your strap alarm at \(alarm), and time the reminder from \(usual).")
    }

    /// One weekday's override row: the day name, the effective wake time (override or default), a picker to
    /// set it, and a clear control shown only when an override exists for that day.
    private func weekdayOverrideRow(_ weekday: Int) -> some View {
        let effective = overrides[weekday] ?? wakeMinutes
        let hasOverride = overrides[weekday] != nil
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.weekdayName(weekday))
                    .font(StrandFont.subhead)
                    .foregroundStyle(hasOverride ? StrandPalette.textPrimary : StrandPalette.textSecondary)
                // Without this a row reading 13:00 looks like a decision someone made for that day,
                // when it is just the usual wake time showing through. The strap alarm may well fire
                // at a different hour on exactly these days.
                if !hasOverride {
                    Text("no time of its own")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
            .frame(width: 120, alignment: .leading)
            Spacer(minLength: 0)
            if hasOverride {
                Button {
                    WindDownNudge.setWakeOverride(weekday: weekday, minutes: nil)
                    overrides[weekday] = nil
                    // #1864: re-arm so clearing an override reverts that day's wake to the default time
                    // on the strap alarm + backup notification too, not just the wind-down nudge.
                    model.applySmartAlarm()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StrandPalette.textTertiary)
                        .padding(6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear \(Self.weekdayName(weekday)) override, use the default wake time")
            }
            DatePicker("", selection: overrideBinding(weekday, effective: effective),
                       displayedComponents: .hourAndMinute)
                .labelsHidden()
                .accessibilityLabel("\(Self.weekdayName(weekday)) wake time")
        }
    }

    /// A binding for one weekday's wake override — reads the effective minute, writes a NEW override (a pick
    /// always sets that day's override) into both the store and the local mirror, rescheduling via the store.
    private func overrideBinding(_ weekday: Int, effective: Int) -> Binding<Date> {
        Binding(
            get: {
                var c = DateComponents()
                c.hour = effective / 60
                c.minute = effective % 60
                return Calendar.current.date(from: c) ?? Date()
            },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                let m = (c.hour ?? 7) * 60 + (c.minute ?? 0)
                WindDownNudge.setWakeOverride(weekday: weekday, minutes: m)
                overrides[weekday] = m
                // #1864: re-arm the strap alarm + backup notification so the new per-day time takes
                // effect immediately, not just the wind-down reminder. Without this the override moved
                // only the evening nudge and left the wake on the default time.
                model.applySmartAlarm()
            }
        )
    }

    /// Full weekday name for a Calendar weekday number (1=Sun…7=Sat).
    private static func weekdayName(_ dow: Int) -> String {
        let names = [String(localized: "Sunday"), String(localized: "Monday"), String(localized: "Tuesday"),
                     String(localized: "Wednesday"), String(localized: "Thursday"), String(localized: "Friday"),
                     String(localized: "Saturday")]
        return (1...7).contains(dow) ? names[dow - 1] : String(localized: "Day \(dow)")
    }

    // Bridges the minutes-since-midnight store to a DatePicker's Date, persisting + rescheduling.
    private var wakeBinding: Binding<Date> {
        Binding(
            get: {
                var c = DateComponents()
                c.hour = wakeMinutes / 60
                c.minute = wakeMinutes % 60
                return Calendar.current.date(from: c) ?? Date()
            },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                let m = (c.hour ?? 7) * 60 + (c.minute ?? 0)
                wakeMinutes = m
                WindDownNudge.setWakeMinutes(m)
            }
        )
    }

    private func timeLabel(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    // MARK: - Strap alarm weekday picker (#766, moved here from Automations, behaviour intact)

    private var alarmWeekdayPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(Self.weekdayOrder, id: \.self) { dow in
                    let selected = Self.alarmWeekdayIsSelected(dow, in: behavior.smartAlarmWeekdays)
                    Text(Self.alarmWeekdayInitial(dow))
                        .font(StrandFont.caption)
                        .foregroundStyle(selected ? StrandPalette.surfaceBase : StrandPalette.textSecondary)
                        .frame(width: 30, height: 30)
                        .background(selected ? StrandPalette.accent : StrandPalette.surfaceInset, in: Circle())
                        .contentShape(Circle())
                        .onTapGesture { behavior.smartAlarmWeekdays = Self.alarmToggledWeekday(dow, in: behavior.smartAlarmWeekdays) }
                        .accessibilityLabel(Self.weekdayName(dow))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Text(Self.alarmWeekdaySummary(behavior.smartAlarmWeekdays))
                .font(StrandFont.caption)
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Bridges the strap alarm's minutes-since-midnight store to a DatePicker's Date.
    private var alarmTimeBinding: Binding<Date> {
        Binding(
            get: {
                var c = DateComponents()
                c.hour = behavior.smartAlarmMinutes / 60
                c.minute = behavior.smartAlarmMinutes % 60
                return Calendar.current.date(from: c) ?? Date()
            },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                behavior.smartAlarmMinutes = (c.hour ?? 7) * 60 + (c.minute ?? 0)
            }
        )
    }

    // The strap-alarm weekday rules: pure + nonisolated so they stay unit-testable. Kept byte-identical
    // to the originals in AutomationsView (only renamed with an `alarm` prefix to avoid colliding with
    // this view's full-name `weekdayName`).

    /// A day reads as "on" when the set is empty (= every day) or explicitly contains it.
    nonisolated static func alarmWeekdayIsSelected(_ dow: Int, in days: Set<Int>) -> Bool {
        days.isEmpty || days.contains(dow)
    }

    /// Toggle one weekday, normalising "every day" at both ends so the empty set always means every day.
    nonisolated static func alarmToggledWeekday(_ dow: Int, in days: Set<Int>) -> Set<Int> {
        var next: Set<Int>
        if days.isEmpty {
            next = Set(1...7)
            next.remove(dow)
        } else if days.contains(dow) {
            next = days
            next.remove(dow)
        } else {
            next = days
            next.insert(dow)
        }
        return next.count == 7 ? [] : next
    }

    /// Human-readable summary of the selection.
    nonisolated static func alarmWeekdaySummary(_ days: Set<Int>) -> String {
        if days.isEmpty || days.count == 7 { return String(localized: "Every day") }
        if days == Set(2...6) { return String(localized: "Weekdays") }
        if days == Set([1, 7]) { return String(localized: "Weekends") }
        return weekdayOrder.filter { days.contains($0) }.map { alarmWeekdayShort($0) }.joined(separator: ", ")
    }

    /// One-letter day chip. Derived from the localized short name so the initials follow the
    /// language (and Tue/Thu or Sat/Sun never share a single collision-prone key). English output
    /// is byte-identical to the old hardcoded initials.
    private static func alarmWeekdayInitial(_ dow: Int) -> String {
        let short = alarmWeekdayShort(dow)
        return short == "?" ? "?" : String(short.prefix(1))
    }

    nonisolated private static func alarmWeekdayShort(_ dow: Int) -> String {
        switch dow {
        case 1: return String(localized: "Sun")
        case 2: return String(localized: "Mon")
        case 3: return String(localized: "Tue")
        case 4: return String(localized: "Wed")
        case 5: return String(localized: "Thu")
        case 6: return String(localized: "Fri")
        case 7: return String(localized: "Sat")
        default: return "?"
        }
    }
}
