package com.noop.ble

import android.app.Service
import org.junit.Assert.assertEquals
import org.junit.Test

/** Fork: the service asks to be restarted after an OS kill whenever the background link is wanted, even before a strap is saved. */
class WhoopConnectionServiceRestartTest {
    @Test
    fun `sticky whenever background connection is on`() {
        assertEquals(Service.START_STICKY, WhoopConnectionService.restartMode(true))
        assertEquals(Service.START_NOT_STICKY, WhoopConnectionService.restartMode(false))
    }
}
