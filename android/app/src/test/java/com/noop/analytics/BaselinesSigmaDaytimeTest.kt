package com.noop.analytics

import org.junit.Assert.assertEquals
import org.junit.Test
import kotlin.math.max

/**
 * Kotlin twin of the sigma() addition in BaselinesTests.swift (PR #413).
 * Pure-function tests; no DB.
 */
class BaselinesSigmaDaytimeTest {

    /**
     * sigma() is a pure extraction of deviation()'s internal conversion — must match it exactly
     * and stay internally consistent (deviation at baseline + sigma is z == 1.0).
     */
    @Test
    fun sigmaMatchesDeviationsInternalConversion() {
        val s = Baselines.foldHistory(List(14) { 50.0 }, Baselines.hrvCfg)
        val sigma = Baselines.sigma(s)
        assertEquals(max(1.253 * s.spread, 1e-9), sigma, 1e-9)
        val dev = Baselines.deviation(s.baseline + sigma, s)
        assertEquals(1.0, dev.z, 1e-6)
    }


}
