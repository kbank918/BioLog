import Foundation
import WhoopProtocol

public enum PhysiologicalSteps {
    public enum SleepKind: Sendable { case mainSleep, nap, unclassified }
    public struct SleepBlock: Sendable {
        public let onset: Int
        public let end: Int
        public let id: String
        public let editedOnset: Int?
        public let kind: SleepKind
        public var effectiveOnset: Int { editedOnset ?? onset }
        public init(onset: Int, end: Int, id: String? = nil, editedOnset: Int? = nil,
                    kind: SleepKind = .unclassified) {
            self.onset = onset; self.end = end; self.id = id ?? String(onset)
            self.editedOnset = editedOnset; self.kind = kind
        }
    }
    public struct CycleBoundary: Equatable, Sendable {
        public let sleepId: String
        public let onset: Int
        public init(sleepId: String, onset: Int) { self.sleepId = sleepId; self.onset = onset }
    }
    public struct CycleWindow: Equatable, Sendable {
        public let sleepId: String; public let onset: Int; public let endExclusive: Int
        public init(sleepId: String, onset: Int, endExclusive: Int) {
            self.sleepId = sleepId; self.onset = onset; self.endExclusive = endExclusive
        }
    }
    public struct OwnerSegment: Equatable, Sendable {
        public let owner: String; public let onset: Int; public let endExclusive: Int
        public init(owner: String, onset: Int, endExclusive: Int) {
            self.owner = owner; self.onset = onset; self.endExclusive = endExclusive
        }
    }
    public struct OwnerCoverage: Equatable, Sendable {
        public let owner: String; public let onset: Int; public let endExclusive: Int; public let priority: Int
        public init(owner: String, onset: Int, endExclusive: Int, priority: Int) {
            self.owner = owner; self.onset = onset; self.endExclusive = endExclusive; self.priority = priority
        }
    }
    public static let minMainSleepSeconds = 3 * 3_600
    /// Today keeps showing yesterday until 04:00, so an open day splits then too.
    private static let missedNightRolloverSeconds = 4 * 3_600

    /// Kotlin twin: `PhysiologicalSteps.classifyForCycle`.
    public static func classifyForCycle(_ blocks: [SleepBlock], offsetSec: Int,
                                        habitualMidsleepSec: Int?) -> [SleepBlock] {
        guard !blocks.isEmpty else { return [] }
        let explicit = blocks.indices.filter { blocks[$0].kind == .mainSleep }
        let selectable = blocks.indices.filter { blocks[$0].kind != .nap }
        let selected: Set<Int>
        if !explicit.isEmpty {
            selected = Set(explicit)
        } else {
            let nightBlocks = selectable.map { SleepStageTotals.NightBlock(start: blocks[$0].effectiveOnset,
                                                                            end: blocks[$0].end) }
            let eligible = SleepStageTotals.bridgedNightGroups(nightBlocks, offsetSec: offsetSec)
                .filter { group in
                    let total = group.indices.reduce(0) { $0 + max(0, nightBlocks[$1].durationS) }
                    let onset = group.indices.map { nightBlocks[$0].start }.min()
                    return total >= minMainSleepSeconds && onset.map {
                        SleepStageTotals.isOvernightOnset($0, offsetSec: offsetSec)
                    } == true
                }
                .flatMap { $0.indices }
            let candidates = eligible.map { index in
                SleepStageTotals.NightBlock(start: blocks[selectable[index]].effectiveOnset,
                                            end: blocks[selectable[index]].end)
            }
            let picked = SleepStageTotals.mainNightGroupIndices(candidates, offsetSec: offsetSec,
                                                                habitualMidsleepSec: habitualMidsleepSec) ?? []
            selected = Set(picked.map { selectable[eligible[$0]] })
        }
        return blocks.indices.map { index in
            let block = blocks[index]
            return SleepBlock(onset: block.onset, end: block.end, id: block.id,
                              editedOnset: block.editedOnset,
                              kind: selected.contains(index) ? .mainSleep : .nap)
        }
    }

    /// Give every day after a missed night its own cycle. Where `DayCycleResolver.absoluteMaxOpenSeconds` or
    /// more pass between a sleep and the next one (or `now`), the fallback midnight and each local midnight
    /// after it become boundaries, except on a day that already has its own sleep. Kotlin twin:
    /// `PhysiologicalStepCycleEngine.addMissedNights`.
    public static func addMissedNights(_ boundaries: inout [CycleBoundary], dayById: inout [String: String],
                                       ownerById: inout [String: String], now: Int, offsetSec: Int) {
        let sleeps = boundaries.sorted { $0.onset < $1.onset }
        let sleepDays = Set(dayById.values)
        for (index, sleep) in sleeps.enumerated() {
            guard let owner = ownerById[sleep.sleepId] else { continue }
            let gapEnd = index + 1 < sleeps.count ? sleeps[index + 1].onset : now
            guard gapEnd - sleep.onset >= DayCycleResolver.absoluteMaxOpenSeconds else { continue }
            var midnight = DayCycleResolver.fallbackMidnight(after: sleep.onset, offsetSec: offsetSec)
            while midnight + missedNightRolloverSeconds <= gapEnd {
                let day = AnalyticsEngine.dayString(midnight, offsetSec: offsetSec)
                if !sleepDays.contains(day) {
                    let id = "synthetic:\(day)"
                    boundaries.append(CycleBoundary(sleepId: id, onset: midnight))
                    dayById[id] = day
                    ownerById[id] = owner
                }
                midnight += SleepStageTotals.secondsPerDay
            }
        }
    }

    /// Days saved before a time-zone change, up to `lastKeptDay`, keep the cycle start they were saved with. In
    /// the new zone their night may begin outside the overnight hours and give no start at all, and then the
    /// first day after a flight would count from an older one. `markers`: each owner's saved starts by day, best
    /// owner first. Kotlin twin: `PhysiologicalStepCycleEngine.addSavedCycles`.
    public static func addSavedCycles(_ boundaries: inout [CycleBoundary], dayById: inout [String: String],
                                      ownerById: inout [String: String],
                                      markers: [(owner: String, onsets: [String: Int])], lastKeptDay: String) {
        var claimed = Set(dayById.values)
        for (owner, onsets) in markers {
            for (day, onset) in onsets where day <= lastKeptDay && claimed.insert(day).inserted {
                let id = "saved:\(day)"
                boundaries.append(CycleBoundary(sleepId: id, onset: onset))
                dayById[id] = day
                ownerById[id] = owner
            }
        }
    }

    /// Kotlin twin: `PhysiologicalSteps.cycleWindows`.
    public static func cycleWindows(_ boundaries: [CycleBoundary], now: Int) -> [CycleWindow] {
        var ids = Set<String>()
        let ordered = boundaries.filter { $0.onset <= now && ids.insert($0.sleepId).inserted }
            .sorted { $0.onset < $1.onset }
        return ordered.indices.compactMap { index in
            let end = index + 1 < ordered.count ? ordered[index + 1].onset : now
            return end > ordered[index].onset
                ? CycleWindow(sleepId: ordered[index].sleepId, onset: ordered[index].onset, endExclusive: end)
                : nil
        }
    }

    /// Kotlin twin: `PhysiologicalSteps.ownerSegmentsFromCoverage`.
    public static func ownerSegmentsFromCoverage(_ window: CycleWindow, coverage: [OwnerCoverage],
                                                 fallbackOwner: String) -> [OwnerSegment] {
        guard window.endExclusive > window.onset else { return [] }
        let clipped = coverage.compactMap { item -> OwnerCoverage? in
            let start = max(window.onset, item.onset), end = min(window.endExclusive, item.endExclusive)
            return end > start ? OwnerCoverage(owner: item.owner, onset: start,
                endExclusive: end, priority: item.priority) : nil
        }
        let seams = Set([window.onset, window.endExclusive] + clipped.flatMap { [$0.onset, $0.endExclusive] }).sorted()
        var result: [OwnerSegment] = [], lastOwner = fallbackOwner
        for index in 0..<(seams.count - 1) {
            let start = seams[index], end = seams[index + 1]
            let owner = clipped.filter { start >= $0.onset && start < $0.endExclusive }
                .sorted { $0.priority == $1.priority ? $0.owner < $1.owner : $0.priority < $1.priority }
                .first?.owner ?? lastOwner
            if let last = result.last, last.owner == owner, last.endExclusive == start {
                result[result.count - 1] = OwnerSegment(owner: owner, onset: last.onset, endExclusive: end)
            } else {
                result.append(OwnerSegment(owner: owner, onset: start, endExclusive: end))
            }
            lastOwner = owner
        }
        return result
    }

}
