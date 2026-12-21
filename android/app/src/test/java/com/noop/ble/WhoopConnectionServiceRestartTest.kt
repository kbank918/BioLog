package com.noop.ble

import android.app.Service
import org.junit.Assert.assertEquals
import org.junit.Test

/** Fork: the service asks to be restarted after an OS kill only when it can actually redial a saved strap. */
class WhoopConnectionServiceRestartTest {
    @Test
    fun `sticky only with background connection and a saved strap`() {
        assertEquals(Service.START_STICKY, WhoopConnectionService.restartMode(true, true))
        assertEquals(Service.START_NOT_STICKY, WhoopConnectionService.restartMode(true, false))
        assertEquals(Service.START_NOT_STICKY, WhoopConnectionService.restartMode(false, true))
        assertEquals(Service.START_NOT_STICKY, WhoopConnectionService.restartMode(false, false))
    }
}
