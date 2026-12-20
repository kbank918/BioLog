package com.noop.analytics

import com.noop.analytics.RouteMath.LatLng
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RouteSplitsTest {
    // Points every 10 m due north at a steady 3 m/s, so every full kilometre takes 333.3 s.
    private fun run(meters: Int, alt: (Int) -> Double?): Triple<List<LatLng>, List<Long>, List<Double?>> {
        val degPer10m = 10.0 / RouteMath.haversineMeters(LatLng(0.0, 0.0), LatLng(1.0, 0.0))
        val n = meters / 10 + 1
        return Triple(
            List(n) { LatLng(51.5 + it * degPer10m, -0.1) },
            List(n) { (it * 10 / 3.0 * 1000).toLong() },
            List(n) { alt(it) },
        )
    }

    @Test fun fullKilometresAndAPartialTail() {
        val (t, e, a) = run(2500) { null }
        val s = RouteSplits.compute(t, e, a)!!
        assertEquals(3, s.splits.size)
        assertEquals(1000.0, s.splits[0].distanceM, 1e-6)
        assertEquals(333.3, s.splits[0].seconds, 1.0)
        assertEquals(333.3, s.splits[1].paceSecPerKm, 1.0)
        assertEquals(500.0, s.splits[2].distanceM, 5.0)
        assertEquals(333.3, s.splits[2].paceSecPerKm, 2.0)
        assertNull(s.gainM)
    }

    @Test fun steadyClimbCountsAsGain_noisyFlatDoesNot() {
        val (t, e, climb) = run(2000) { it * 0.1 } // +1 m every 100 m -> ~20 m over 2 km
        val up = RouteSplits.compute(t, e, climb)!!
        assertEquals(20.0, up.gainM!!, 3.0)
        assertEquals(0.0, up.lossM!!, 0.5)
        assertEquals(10.0, up.splits[0].elevDeltaM!!, 1.5)

        val (t2, e2, flat) = run(2000) { if (it % 2 == 0) 50.0 else 52.0 } // ±1 m GPS jitter
        val level = RouteSplits.compute(t2, e2, flat)!!
        assertTrue("jitter must not read as climbing: ${level.gainM}", level.gainM!! < 3.0)
    }

    @Test fun encodeDecodeRoundTrips_andBadTextIsIgnored() {
        val (t, e, a) = run(1500) { 40.0 + it * 0.05 }
        val s = RouteSplits.compute(t, e, a)!!
        val back = RouteSplits.decode(RouteSplits.encode(s))!!
        assertEquals(s.splits.size, back.splits.size)
        assertEquals(s.splits[0].seconds, back.splits[0].seconds, 0.05)
        assertEquals(s.gainM!!, back.gainM!!, 0.05)
        assertNull(RouteSplits.decode(null))
        assertNull(RouteSplits.decode("not a split"))
        assertNull(RouteSplits.decode("v1;1,2,3;0:0:"))
    }

    @Test fun tooFewFixesGiveNothing() {
        assertNull(RouteSplits.compute(listOf(LatLng(0.0, 0.0)), listOf(0L), listOf(null)))
    }
}
