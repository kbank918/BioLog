package com.noop.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Where a small number box leads: the `vital_detail/{key}` route, or a screen of its own. */
class VitalRowKeyTest {

    /** Pinned so a rename surfaces here, not on a blank screen. */
    @Test fun `the weekly scores and steps use the vital_detail keys`() {
        assertEquals("fitness_age", dashboardCardMetricKey(DashboardCard.FITNESS_AGE))
        assertEquals("vo2max_est", dashboardCardMetricKey(DashboardCard.VO2MAX))
        assertEquals("vitality", dashboardCardMetricKey(DashboardCard.VITALITY))
        assertEquals("steps_est", dashboardCardMetricKey(DashboardCard.STEPS))
    }

    @Test fun `a card with its own screen yields no metric key`() {
        assertNull(dashboardCardMetricKey(DashboardCard.STRESS))
        assertNull(dashboardCardMetricKey(DashboardCard.COACH))
    }
}
