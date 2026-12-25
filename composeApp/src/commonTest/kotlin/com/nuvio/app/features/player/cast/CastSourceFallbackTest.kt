package com.nuvio.app.features.player.cast

import com.nuvio.app.features.streams.StreamBehaviorHints
import com.nuvio.app.features.streams.StreamItem
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class CastSourceFallbackTest {
    private fun stream(
        label: String,
        addon: String = "a",
        url: String? = "https://example.com/$addon/${label.hashCode()}",
        filename: String? = null,
    ) = StreamItem(
        name = label,
        url = url,
        addonName = addon,
        addonId = addon,
        behaviorHints = StreamBehaviorHints(filename = filename),
    )

    private fun next(vararg streams: StreamItem, tried: Set<StreamItem> = emptySet()) =
        nextCastSource(streams.toList(), { it in tried }, failedAddonId = "a")

    @Test
    fun readsTheHeightFromLabelsAndFilenames() {
        assertEquals(2160, stream("Addon [4K DV]").castVideoHeight)
        assertEquals(2160, stream("Film.2160p.HEVC").castVideoHeight)
        assertEquals(1080, stream("Addon [1080p]").castVideoHeight)
        assertEquals(1080, stream("Addon", filename = "Film.1920x1080.mkv").castVideoHeight)
        assertEquals(720, stream("HD 720p").castVideoHeight)
        assertNull(stream("Addon 14K").castVideoHeight)
    }

    @Test
    fun skipsSourcesAbove1080p() {
        val uhd = stream("4K")
        val fhd = stream("1080p")
        assertEquals(fhd, next(uhd, fhd))
        assertNull(next(uhd))
    }

    @Test
    fun prefersTheBestHeightAndThenTheSameAddon() {
        val hd = stream("720p")
        val other = stream("1080p", addon = "b")
        val same = stream("1080p")
        assertEquals(same, next(hd, other, same))
        assertEquals(other, next(hd, other, same, tried = setOf(same)))
        assertEquals(hd, next(stream("sin datos"), hd))
    }

    @Test
    fun ignoresSourcesWithoutADirectLink() {
        val torrent = stream("1080p", url = "magnet:?xt=urn:btih:abc")
        assertNull(next(torrent))
    }
}
