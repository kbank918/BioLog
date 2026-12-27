import Foundation
import WhoopProtocol

// AutoWorkoutDetector+Trace.swift - the Workouts & GPS test-mode auto-detect trace + line formatters.
//
// detectTrace(...) is the side-effect-free twin of AutoWorkoutDetector.detect(...): it returns the SAME
// [DetectedWorkout] detect would (it reuses detect verbatim), plus a trace that names the detector's inputs
// (HR sample count, resting floor), the thresholds it applied (elevated margin, sustained minutes, dip /
// merge / motion-confirm constants), and WHY each candidate window was offered or dropped (too short,
// motion-not-confirmed, overlaps a saved session). So a "my workout went missing / auto-detect didn't fire"
// report shows exactly which gate kept or dropped each window.
//
// WorkoutsTrace adds the line formatters the app-target emitters use for the session lifecycle, the GPS-fix
// count and the cross-source dedup decisions (the app layer owns the live state, this owns the line shape so
// the two platforms read identically and a fixture pins them). Everything here is pure, no clock, no I/O, no
// PII (counts / bpm / seconds / sport keys only). The Workouts test mode gates each call behind
// TestCentre.active(.workouts) at the call site; when the mode is off it is never called, so there is zero
// cost. No em-dashes. The Kotlin twin is AutoWorkoutDetectorTrace / WorkoutsTrace.

extension AutoWorkoutDetector {

    /// Side-effect-free diagnostic twin of `detect(...)`: returns the SAME `[DetectedWorkout]` detect would,
    /// plus the trace. The returned windows ARE `detect(...)`'s verbatim, so the trace can never disagree
    /// with what the Today card actually suggests. The trace logs the inputs + the thresholds, then walks the
    /// detector's own gates (sustained-minutes, motion-confirm, saved-overlap) to name why each merged window
    /// survived or dropped, mirroring the algorithm exactly. The Kotlin twin is
    /// `AutoWorkoutDetectorTrace.detectTrace`.
    ///
    /// - Parameters mirror `detect(...)` exactly. `path` tags the call ("autoDetect" / "manualReview") so a report shows which entry point produced it.
    public static func detectTrace(hr: [(ts: Int, bpm: Int)],
                                   restingBpm: Int?,
                                   motion: [MotionPoint]? = nil,
                                   savedSpans: [SavedWorkoutSpan] = [],
                                   minimumSustainedMinutes: Double = minSustainedMin,
                                   elevatedMargin: Int = elevatedMarginBPM,
                                   path: String = "autoDetect")
        -> (results: [DetectedWorkout], trace: [String]) {

        // The result the Today card reads, verbatim, so the trace cannot diverge from it.
        let results = detect(hr: hr, restingBpm: restingBpm, motion: motion,
                             savedSpans: savedSpans,
                             minimumSustainedMinutes: minimumSustainedMinutes,
                             elevatedMargin: elevatedMargin)

        var lines: [String] = []
        let floor = (restingBpm ?? defaultRestingHR) + elevatedMargin
        let hasMotion = !(motion?.isEmpty ?? true)

        // Inputs the detector saw.
        lines.append("autoDetect path=\(path) hrSamples=\(hr.count) "
            + "restingBpm=\(restingBpm.map(String.init) ?? "default(\(defaultRestingHR))") "
            + "elevatedFloor=\(floor)bpm motion=\(hasMotion ? "supplied" : "hrOnly") savedSpans=\(savedSpans.count)")

        // Thresholds applied (the autoDetectThresholds capture). Stated once so a report carries the
        // calibration the windows were judged against.
        lines.append("autoDetect thresholds elevatedMargin=\(elevatedMargin)bpm "
            + "minSustainedMin=\(minimumSustainedMinutes) maxDipS=\(maxDipS) "
            + "motionConfirmMean=\(motionConfirmMean)")

        // The SAME windows the detector forms, so we can name why each survived or dropped WITHOUT changing
        // the returned `results`. The per-window verdict below mirrors detect(...)'s steps 5-6.
        let seg = hr.sorted { $0.ts < $1.ts }
        if seg.isEmpty {
            lines.append("autoDetect result windows=0 (no HR samples)")
            return (results, lines)
        }

        let spans = sustainedSpans(seg, floor: floor, minimumMin: minimumSustainedMinutes)

        if spans.isEmpty {
            lines.append("autoDetect why=noSustainedSpan "
                + "(no contiguous run held >=\(minimumSustainedMinutes)min above \(floor)bpm)")
            lines.append("autoDetect result windows=0")
            return (results, lines)
        }

        // Per-window verdict (the autoDetectWhy capture), mirroring detect steps 5-6.
        let motionSeries = hasMotion ? motion : nil
        for (start, end) in spans {
            let durMin = (end - start) / 60
            let overlapping = savedSpans.filter { overlaps(start, end, $0.startSec, $0.endSec) }
                .sorted { $0.startSec == $1.startSec ? $0.endSec < $1.endSec : $0.startSec < $1.startSec }
            if !overlapping.isEmpty {
                // #2527: measure each suppression before choosing a duration-aware policy. The exact
                // saved/candidate ratio avoids rounding away short recordings; intersection seconds
                // distinguish a contained recording from one mostly outside the candidate. Endpoint-only
                // contact still suppresses under the current policy and is honestly reported as zero.
                let candidateSec = end - start
                for saved in overlapping {
                    let savedSec = max(0, saved.endSec - saved.startSec)
                    let overlapSec = max(0, min(end, saved.endSec) - max(start, saved.startSec))
                    lines.append("autoDetect savedOverlap candidateSec=\(candidateSec) savedSec=\(savedSec) "
                        + "overlapSec=\(overlapSec) savedToCandidate=\(savedSec)/\(candidateSec)")
                }
                lines.append("autoDetect window durMin=\(durMin) verdict=dropped why=overlapsSavedWorkout")
                continue
            }
            if let motionSeries {
                let inWin = motionSeries.filter { $0.ts >= start && $0.ts <= end }.map { $0.intensity }
                let meanMotion = inWin.isEmpty ? 0.0 : inWin.reduce(0.0, +) / Double(inWin.count)
                if meanMotion < motionConfirmMean {
                    lines.append("autoDetect window durMin=\(durMin) verdict=dropped why=motionNotConfirmed "
                        + "(mean=\((meanMotion * 1000).rounded() / 1000) < \(motionConfirmMean))")
                    continue
                }
            }
            lines.append("autoDetect window durMin=\(durMin) verdict=offered")
        }
        lines.append("autoDetect result windows=\(results.count) "
            + "(offered the most recent that is not saved or dismissed)")
        return (results, lines)
    }
}

/// Pure line formatters + the live-readout parser for the Workouts & GPS test mode. The app-target emitters
/// (AppModel session lifecycle, GpsWorkoutRecorder fixes, Repository cross-source dedup) own the live state;
/// these own the line SHAPE so both platforms read identically and a fixture pins them. WorkoutsReadout
/// parses the `.workouts`-tagged log tail back into the `lastSessionSummary` id the panel binds. No state,
/// no side effects, no PII (counts / seconds / sport keys only). No em-dashes. The Kotlin twin is WorkoutsTrace.
public enum WorkoutsTrace {

    /// A session-lifecycle line. `event` is "start" / "end" / "discarded"; the counts are the captured HR
    /// window size and (for an end) the duration + whether a GPS route landed, so the lifecycle of a missing
    /// workout is visible end to end. Sport is the normalised key, never free text.
    public static func sessionLine(event: String,
                                   sportKey: String,
                                   hrSamples: Int,
                                   durationSec: Int? = nil,
                                   gpsPoints: Int? = nil) -> String {
        var line = "session event=\(event) sport=\(sportKey) hrSamples=\(hrSamples)"
        if let durationSec { line += " durationSec=\(durationSec)" }
        if let gpsPoints { line += " gpsPoints=\(gpsPoints)" }
        return line
    }

    /// A GPS-fix-progress line: the raw fixes seen, how many the accuracy / speed filter accepted, and the
    /// running distance. So a route that under-records (a weak signal, a denied permission) is visible.
    ///
    /// `rawFixes` is OPTIONAL: macOS sees the pre-filter raw stream and passes a real count, so the line can
    /// show a true accept rate. Android's LocationTracker pre-filters upstream, so the raw count is NOT
    /// available at the GpsSession seam (every fix here is already accepted); it passes nil and the line
    /// renders `rawFixes=n/a` rather than implying an accept rate the platform cannot actually measure.
    public static func gpsLine(rawFixes: Int?, acceptedPoints: Int, distanceM: Double) -> String {
        "gps rawFixes=\(rawFixes.map(String.init) ?? "n/a") accepted=\(acceptedPoints) "
            + "distanceM=\(Int(distanceM.rounded())) (filter: accuracy+speed gate)"
    }

    /// An analytics detected-bout decision line. IntelligenceEngine derives a bout from raw HR/motion for
    /// scoring and enrichment, but never creates or reconciles a visible generic workout from it. A bout
    /// with no real overlap is `analyticsOnly`; one overlapping a manual/imported row is either
    /// `droppedOverlapBackfilled` when it supplied missing metrics, or `droppedOverlap` when that row was
    /// already complete. On an overlap, `overlapSource` names the real row. `durMin` is the whole-minute bout
    /// length. No PII (a source label + minutes + bpm only). Mirrors Kotlin `WorkoutsTrace.detectedBoutLine`.
    public static func detectedBoutLine(verdict: String,
                                        durMin: Int,
                                        avgBpm: Int,
                                        overlapSource: String? = nil) -> String {
        var line = "detectedBout verdict=\(verdict) durMin=\(durMin) avgBpm=\(avgBpm)"
        if let overlapSource { line += " overlapSource=\(overlapSource)" }
        return line
    }

    /// A cross-source dedup decision line: two same-activity rows from different sources were collapsed to
    /// the richer one. Reports the sources, the kept richness, and the overlap, so a "my workout shows twice"
    /// or "the richer one disappeared" report shows exactly which pair merged and which won.
    public static func dedupLine(sportKey: String,
                                 keptSource: String,
                                 droppedSource: String,
                                 keptRichness: Int,
                                 droppedRichness: Int) -> String {
        "dedup sport=\(sportKey) kept=\(keptSource)(richness=\(keptRichness)) "
            + "dropped=\(droppedSource)(richness=\(droppedRichness)) (same activity, richer kept)"
    }
}

/// Pure values for the Workouts & GPS live-readout panel. Parses the `.workouts`-tagged log tail the
/// emitters write, so the panel reflects exactly the last session without the app layer exposing new
/// published properties. No state, no side effects, no em-dashes. The Kotlin twin is the WorkoutsReadout object.
public enum WorkoutsReadout {

    /// The last session summary for the `lastSessionSummary` id: the most recent session-lifecycle line's
    /// fragment (event + sport + counts), or nil when none is present. So the panel reads the same outcome
    /// the lifecycle emitter wrote.
    public static func lastSessionSummary(taggedTail: [String]) -> String? {
        for line in taggedTail.reversed() {
            if let r = line.range(of: "session ") {
                let frag = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !frag.isEmpty { return frag }
            }
        }
        return nil
    }
}
