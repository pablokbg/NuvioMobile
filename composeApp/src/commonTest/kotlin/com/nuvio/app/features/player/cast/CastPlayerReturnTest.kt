package com.nuvio.app.features.player.cast

import com.nuvio.app.features.player.PlayerLaunch
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class CastPlayerReturnTest {
    private val launch = PlayerLaunch(
        profileId = 1,
        title = "Title",
        sourceUrl = "https://example.com/video.mkv",
        streamTitle = "Stream",
        providerName = "Provider",
        parentMetaId = "meta",
        parentMetaType = "movie",
        initialPositionMs = 5L,
        initialProgressFraction = 0.4f,
    )

    @Test
    fun returnsToTheReceiverPosition() {
        CastPlayerReturn.remember("one", launch)
        val result = CastPlayerReturn.launchFor("one", 90_000L)
        assertEquals(90_000L, result?.initialPositionMs)
        assertNull(result?.initialProgressFraction)
    }

    @Test
    fun keepsTheKnownPositionWhileTheReceiverHasNone() {
        CastPlayerReturn.remember("one", launch)
        assertEquals(launch, CastPlayerReturn.launchFor("one", 0L))
    }

    @Test
    fun ignoresOtherContent() {
        CastPlayerReturn.remember("one", launch)
        assertNull(CastPlayerReturn.launchFor("two", 1L))
        assertNull(CastPlayerReturn.launchFor(null, 1L))
    }
}
