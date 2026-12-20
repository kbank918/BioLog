package com.noop.data

import org.junit.Assert.assertEquals
import org.junit.Test

/** Guards the additive v42 -> v43 migration that adds `workout.routeSplits` (per-km splits + elevation). */
class WorkoutRouteSplitsMigrationTest {
    @Test fun addsOneNullableTextColumn_andIsRegistered() {
        assertEquals(listOf("ALTER TABLE `workout` ADD COLUMN `routeSplits` TEXT"), WhoopDatabase.WORKOUT_ROUTE_SPLITS_MIGRATION_SQL)
        assertEquals(42, WhoopDatabase.MIGRATION_42_43.startVersion)
        assertEquals(43, WhoopDatabase.MIGRATION_42_43.endVersion)
        assert(WhoopDatabase.MIGRATION_42_43 in WhoopDatabase.ALL_MIGRATIONS)
    }
}
