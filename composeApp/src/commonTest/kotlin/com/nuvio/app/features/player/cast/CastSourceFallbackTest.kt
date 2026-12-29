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
    fun readsTheSizeFromTheLabel() {
        assertEquals(110_600_000_000L, stream("4K 110.6 GB").castSizeBytes)
        assertEquals(7_500_000_000L, stream("1080p 💾 7,5 GiB").castSizeBytes)
        assertEquals(900_000_000L, stream("720p 900MB").castSizeBytes)
        assertNull(stream("1080p 24 Mb/s").castSizeBytes)
    }

    @Test
    fun aSlowSourceIsReplacedByALighterOne() {
        val heavy = stream("1080p 33.1 GB")
        val light = stream("1080p 7.5 GB")
        assertEquals(light, nextCastSource(listOf(heavy, light), { false }, "a", CastSourceLimits(maxBytes = 20_000_000_000L)))
    }

    @Test
    fun aMeasuredReceiverGetsTheFirstSourceItCanFollow() {
        val target = castTargetSizeBytes(bitsPerSecond = 25_000_000L, durationMs = 9_141_000L)
        val sources = listOf(stream("1080p 33.1 GB"), stream("1080p 7.5 GB"), stream("1080p 3.2 GB"))
        assertEquals(19_995_937_500L, target)
        assertEquals(sources[1], nextCastSource(sources, { false }, "a", CastSourceLimits(targetBytes = target)))
        assertEquals(sources[2], nextCastSource(sources, { false }, "a", CastSourceLimits(targetBytes = 1_000_000_000L)))
        assertNull(castTargetSizeBytes(bitsPerSecond = 0L, durationMs = 9_141_000L))
    }

    private fun limits(
        failed: StreamItem,
        bitsPerSecond: Long = 0L,
        isTooSlow: Boolean = false,
        allowsAboveFullHd: Boolean = true,
    ) = castSourceLimits(failed.castVideoHeight, failed.castSizeBytes, bitsPerSecond, 9_141_000L, isTooSlow, allowsAboveFullHd)

    @Test
    fun a4kThatFailsIsReplacedByALighter4kAndThenByALight1080p() {
        val failed = stream("4K 80.4 GB")
        val sources = listOf(stream("1080p 33.1 GB"), stream("4K 69.9 GB"), stream("1080p 12 GB"), stream("4K 24.5 GB"), stream("4K"))
        for (isTooSlow in listOf(true, false)) {
            assertEquals(sources[3], nextCastSource(sources, { false }, "a", limits(failed, isTooSlow = isTooSlow)))
            val second = limits(sources[3], isTooSlow = isTooSlow, allowsAboveFullHd = false)
            assertEquals(sources[2], nextCastSource(sources, { false }, "a", second))
        }
    }

    @Test
    fun theLightest4kIsChosenWhenNoneIsMuchLighter() {
        val sources = listOf(stream("4K 110.6 GB"), stream("4K 80.4 GB"), stream("4K 69.9 GB"), stream("1080p 7.5 GB"))
        assertEquals(sources[2], nextCastSource(sources, { false }, "a", limits(sources[0])))
        assertEquals(sources[2], nextCastSource(sources, { false }, "a", limits(sources[0], bitsPerSecond = 93_000_000L, isTooSlow = true)))
        assertEquals(sources[2], nextCastSource(sources, { false }, "a", limits(sources[1])))
        assertEquals(sources[3], nextCastSource(sources, { false }, "a", limits(sources[2])))
    }

    @Test
    fun aLighter4kHasToFitTheMeasuredReceiver() {
        val failed = stream("4K 80.4 GB")
        val sources = listOf(stream("4K 40 GB"), stream("4K 15 GB"), stream("1080p 7.5 GB"))
        assertEquals(sources[1], nextCastSource(sources, { false }, "a", limits(failed, bitsPerSecond = 25_000_000L, isTooSlow = true)))
        assertEquals(sources[2], nextCastSource(sources, { false }, "a", limits(failed, bitsPerSecond = 12_000_000L, isTooSlow = true)))
    }

    @Test
    fun a1080pThatFailsIsNeverReplacedByA4k() {
        val sources = listOf(stream("4K 5 GB"), stream("1080p 7.5 GB"))
        assertEquals(sources[1], nextCastSource(sources, { false }, "a", limits(stream("1080p 33.1 GB"))))
        assertEquals(sources[1], nextCastSource(sources, { false }, "a", limits(stream("4K"))))
    }

    @Test
    fun ignoresSourcesWithoutADirectLink() {
        val torrent = stream("1080p", url = "magnet:?xt=urn:btih:abc")
        assertNull(next(torrent))
    }
}
