package com.noop.data

import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test
import java.lang.reflect.Proxy

/**
 * #1304 / #512-class: the read-path resolvers that every multi-WHOOP-safe read threads. A user's SECOND
 * strap banks its data under a fresh id ("whoop-<uuid>"), while the canonical import bucket stays
 * "my-whoop". What shows or exports history (`sleepSessionsUnion`, `daysMerged`, `recentDaysMergedFlow`,
 * `resolvedSeries`, …) reads every registered WHOOP; today's cycle, the 21-day baselines and the scoring
 * pass's writes keep to [WhoopRepository.importedSourceIdsFor] / [WhoopRepository.computedSourceIdsFor].
 *
 * The trap this pins (the bug fixed across CoupledScreen / TodayScreen hero+battery / AiCoach /
 * WhoopConnectionService): passing the LITERAL "my-whoop" into a union-aware method collapses the union
 * to the canonical id alone and RE-DROPS the 2nd strap. Callers must pass the ACTIVE strap id instead —
 * which is exactly what these assertions lock. Pure companion functions, no DB (twin of
 * [WorkoutHrDeviceKeyTest]).
 */
class MultiWhoopSourceUnionTest {

    private val second = "whoop-aabbcc"   // a 2nd strap's live id

    @Test fun `a 2nd strap's active id unions active first then canonical`() {
        assertEquals(listOf(second, "my-whoop"), WhoopRepository.importedSourceIdsFor(second))
        assertEquals(
            listOf("$second-biolog", "my-whoop-biolog"),
            WhoopRepository.computedSourceIdsFor(second),
        )
    }

    @Test fun `the canonical literal collapses to a single id -- the caller bug this fixes`() {
        // Passing "my-whoop" (what the fixed callers used to hardcode) yields ONLY the canonical bucket,
        // so a union-aware method fed this literal never reads the 2nd strap. This is why callers must
        // thread the active strap id, not the literal.
        assertEquals(listOf("my-whoop"), WhoopRepository.importedSourceIdsFor("my-whoop"))
        assertEquals(listOf("my-whoop-biolog"), WhoopRepository.computedSourceIdsFor("my-whoop"))
    }

    @Test fun `an import-only install is byte-identical whichever way it is threaded`() {
        // Single-WHOOP / import-only users have activeStrapId == "my-whoop", so the fix is a no-op for them.
        assertEquals(
            WhoopRepository.importedSourceIdsFor("my-whoop"),
            WhoopRepository.importedSourceIdsFor(WhoopRepository.WHOOP_SOURCE),
        )
    }

    // ── Data Sources badge union counts (#1304) — dao-backed via a fake WhoopDao ──────

    /** A fake [WhoopDao] returning canned `latestHrSampleTs` per source id; every other method throws
     *  (the union HR read must touch only this). Same Proxy technique as AiCoachContextTest. The days
     *  badge uses [WhoopRepository.daysMerged] (already tested — the Swift `repo.days` twin), so it needs
     *  no bespoke fake here. */
    private fun fakeDao(latestHrById: Map<String, Long?> = emptyMap()): WhoopDao = Proxy.newProxyInstance(
        WhoopDao::class.java.classLoader, arrayOf(WhoopDao::class.java),
    ) { _, method, args ->
        val id = args?.getOrNull(0) as? String
        when (method.name) {
            "latestHrSampleTs" -> latestHrById[id]
            else -> throw UnsupportedOperationException(method.name)
        }
    } as WhoopDao

    @Test fun `latestHrSampleTsUnion takes the newest across straps`() = runBlocking {
        val repo = WhoopRepository(fakeDao(latestHrById = mapOf("my-whoop" to 100L, second to 200L)))
        assertEquals(200L, repo.latestHrSampleTsUnion(second))       // newest across the union
        assertEquals(100L, repo.latestHrSampleTsUnion("my-whoop"))   // canonical only
        // No HR under any union id → null (the "has HR" badge reads false).
        assertEquals(null, WhoopRepository(fakeDao()).latestHrSampleTsUnion(second))
    }

    // ── A strap that was replaced and archived: its saved scores stay readable ──────

    private val earlier = "whoop-old"

    private fun score(id: String, day: String, recovery: Double) =
        DailyMetric(deviceId = "$id-biolog", day = day, recovery = recovery)

    /** A database holding [scores] as daily rows and as a "vitality" series; [asked] collects the ids read. */
    private fun scoredRepo(
        registered: List<String>,
        scores: List<DailyMetric>,
        asked: MutableSet<String> = mutableSetOf(),
    ) = WhoopRepository(Proxy.newProxyInstance(
        WhoopDao::class.java.classLoader, arrayOf(WhoopDao::class.java),
    ) { _, method, args ->
        fun rows() = scores.filter { it.deviceId == args[0] }.also { asked += args[0] as String }
        when (method.name) {
            "pairedDevices" -> registered.mapIndexed { i, id ->
                PairedDeviceRow(
                    id = id, brand = "WHOOP", model = "Test", nickname = null, sourceKind = "whoop",
                    capabilities = "hr", status = "archived", addedAt = i.toLong(), lastSeenAt = i.toLong(),
                )
            }
            "days", "dailyMetricsRange" -> rows()
            "daysFlow" -> flowOf(rows())
            "editedSleepSessions" -> emptyList<SleepSession>()
            "editedSleepSessionsFlow" -> flowOf(emptyList<SleepSession>())
            "metricSeries" -> rows().map { MetricSeriesRow(it.deviceId, it.day, args[1] as String, it.recovery!!) }
            else -> throw UnsupportedOperationException(method.name)
        }
    } as WhoopDao)

    @Test fun `the scores of an archived strap stay in the history and the active strap wins a shared day`() = runBlocking {
        val repo = scoredRepo(
            registered = listOf("my-whoop", earlier, second),
            scores = listOf(
                score("my-whoop", "2026-01-01", 40.0),
                score(earlier, "2026-02-01", 50.0),
                score(earlier, "2026-03-01", 60.0),
                score(second, "2026-03-01", 70.0),
            ),
        )
        val expected = mapOf("2026-01-01" to 40.0, "2026-02-01" to 50.0, "2026-03-01" to 70.0)

        assertEquals(expected, repo.daysMerged(second).associate { it.day to it.recovery })
        assertEquals(expected, repo.daysMergedFlow(second).first().associate { it.day to it.recovery })
        assertEquals(
            expected,
            repo.metricSeriesComputedUnion(second, "vitality", "2026-01-01", "2026-12-31").associate { it.day to it.value },
        )
        assertEquals(
            expected,
            repo.resolvedSeries("vitality", "my-whoop", "2026-01-01", "2026-12-31", strapDeviceId = second)
                .values.toMap(),
        )
    }

    @Test fun `one strap reads the same ids as before`() = runBlocking {
        val asked = mutableSetOf<String>()
        scoredRepo(listOf("my-whoop"), emptyList(), asked).daysMerged("my-whoop")
        assertEquals(setOf("my-whoop", "my-whoop-biolog", "activity-file"), asked)
        asked.clear()
        scoredRepo(listOf("my-whoop", second), emptyList(), asked).daysMerged(second)
        assertEquals(setOf(second, "$second-biolog", "my-whoop", "my-whoop-biolog", "activity-file"), asked)
    }
}
