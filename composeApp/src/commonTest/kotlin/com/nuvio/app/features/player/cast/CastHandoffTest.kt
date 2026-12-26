package com.nuvio.app.features.player.cast

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TestTimeSource

class CastHandoffTest {
    private val time = TestTimeSource()
    private val handoff = CastHandoff(time)

    @Test
    fun usesTheLocalPositionWithoutAPreviousReceiver() {
        assertEquals(86_000L, handoff.startPositionMs(86_000L))
    }

    @Test
    fun keepsTheReceiverPositionUntilTheLocalPlayerCatchesUp() {
        handoff.leave(3_600_000L)
        time += 1.seconds
        assertEquals(3_600_000L, handoff.startPositionMs(86_000L))
        assertEquals(3_601_000L, handoff.startPositionMs(3_601_000L))
    }

    @Test
    fun forgetsTheReceiverAfterAWhileOrAManualSeek() {
        handoff.leave(3_600_000L)
        time += 16.seconds
        assertEquals(86_000L, handoff.startPositionMs(86_000L))
        handoff.leave(3_600_000L)
        handoff.clear()
        assertEquals(86_000L, handoff.startPositionMs(86_000L))
    }
}
