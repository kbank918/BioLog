package com.noop.testcentre

import org.junit.Assert.assertEquals
import org.junit.Test

class AutoDetectStateLineTest {
    @Test
    fun `a failed dismissal query is not reported as zero`() {
        assertEquals(
            "Auto-detect: on · stored detected=41 · dismissed markers=5",
            AndroidDiagnostics.autoDetectStateLine(true, 41, 5),
        )
        assertEquals(
            "Auto-detect: off · stored detected=0 · dismissed markers=n/a",
            AndroidDiagnostics.autoDetectStateLine(false, 0, null),
        )
    }
}
