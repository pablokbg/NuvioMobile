package com.nuvio.app.features.player.cast

import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class CastFailureOwnerTest {
    @Test
    fun playerKeepsFailuresUntilEveryPlayerIsClosed() {
        assertFalse(CastFailureOwner.isPlayer)
        CastFailureOwner.playerOpened()
        CastFailureOwner.playerOpened()
        CastFailureOwner.playerClosed()
        assertTrue(CastFailureOwner.isPlayer)
        CastFailureOwner.playerClosed()
        assertFalse(CastFailureOwner.isPlayer)
    }
}
