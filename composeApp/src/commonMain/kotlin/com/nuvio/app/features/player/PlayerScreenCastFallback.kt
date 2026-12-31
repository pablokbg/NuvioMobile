package com.nuvio.app.features.player

import com.nuvio.app.core.ui.NuvioToastController
import com.nuvio.app.features.debrid.DirectDebridPlayableResult
import com.nuvio.app.features.debrid.DirectDebridPlaybackResolver
import com.nuvio.app.features.player.cast.CastConnectionState
import com.nuvio.app.features.player.cast.CastController
import com.nuvio.app.features.player.cast.CastMediaRequest
import com.nuvio.app.features.player.cast.CastSourceLimits
import com.nuvio.app.features.player.cast.castSizeBytes
import com.nuvio.app.features.player.cast.castSourceLimits
import com.nuvio.app.features.player.cast.castVideoHeight
import com.nuvio.app.features.player.cast.isAboveFullHd
import com.nuvio.app.features.player.cast.nextCastSource
import com.nuvio.app.features.streams.StreamItem
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull
import nuvio.composeapp.generated.resources.Res
import nuvio.composeapp.generated.resources.cast_trying_lighter_source
import nuvio.composeapp.generated.resources.cast_trying_other_protocol
import nuvio.composeapp.generated.resources.cast_trying_other_source
import org.jetbrains.compose.resources.getString

private const val MAX_CAST_SOURCES = 4
private const val CAST_SOURCE_SEARCH_TIMEOUT_MS = 20_000L
private const val CAST_SOURCE_POLL_INTERVAL_MS = 250L
private val ABOVE_FULL_HD_WAIT = 5.seconds

internal class CastSourceAttempts {
    private val triedKeys = mutableSetOf<String>()
    private val triedUrls = mutableSetOf<String>()
    private var fallbacks = 0
    private var hasTriedAboveFullHd = false
    private var isLimitedToFullHd = false
    var current: StreamItem? = null
        private set

    val allowsAboveFullHd: Boolean get() = !hasTriedAboveFullHd && !isLimitedToFullHd

    val isExhausted: Boolean get() = fallbacks >= MAX_CAST_SOURCES

    fun reset() {
        triedKeys.clear()
        triedUrls.clear()
        fallbacks = 0
        hasTriedAboveFullHd = false
        current = null
    }

    fun forgetReceiver() {
        reset()
        isLimitedToFullHd = false
    }

    fun markRejected() {
        if (current?.isAboveFullHd == true) isLimitedToFullHd = true
    }

    fun markTried(key: String?, url: String?) {
        key?.let(triedKeys::add)
        url?.let(triedUrls::add)
    }

    fun isTried(stream: StreamItem): Boolean =
        stream.playerSourceIdentityKey() in triedKeys || stream.playableDirectUrl in triedUrls

    fun moveTo(stream: StreamItem) {
        fallbacks++
        current = stream
        if (stream.isAboveFullHd) hasTriedAboveFullHd = true
    }
}

internal suspend fun PlayerScreenRuntime.castNextSource(
    cast: CastController,
    attempts: CastSourceAttempts,
    isTooSlow: Boolean = false,
): Boolean {
    attempts.markTried(activeStream?.playerSourceIdentityKey(), activeSourceUrl)
    if (!isTooSlow) attempts.markRejected()
    if (attempts.isExhausted) return false
    val failed = attempts.current ?: activeStream
    val durationMs = cast.playbackSnapshot.durationMs.takeIf { it > 0L } ?: playbackSnapshot.durationMs
    val limits = castSourceLimits(
        failedHeight = failed?.castVideoHeight,
        failedBytes = failed?.castSizeBytes,
        receiverBitsPerSecond = cast.receiverBitsPerSecond,
        durationMs = durationMs,
        isTooSlow = isTooSlow,
        allowsAboveFullHd = attempts.allowsAboveFullHd,
    )
    val failedUrl = activeSourceUrl
    val replacement = withTimeoutOrNull(CAST_SOURCE_SEARCH_TIMEOUT_MS) { findCastSource(attempts, limits) }
    if (cast.connectionState != CastConnectionState.Connected) return true
    if (activeSourceUrl != failedUrl) return true
    val url = replacement?.playableDirectUrl ?: return false

    attempts.moveTo(replacement)
    val message = if (isTooSlow) Res.string.cast_trying_lighter_source else Res.string.cast_trying_other_source
    NuvioToastController.show(getString(message))
    val positionMs = remotePositionMs(cast) ?: playbackSnapshot.positionMs.coerceAtLeast(0L)
    val headers = sanitizePlaybackHeaders(replacement.behaviorHints.proxyHeaders?.request)
    cast.loadMedia(
        castMediaRequest(url, replacement.streamLabel, headers, positionMs).copy(isAlternateSource = true),
    )
    return true
}

internal suspend fun castThroughOtherProtocol(cast: CastController): Boolean {
    if (!cast.moveToOtherProtocol()) return false
    NuvioToastController.show(getString(Res.string.cast_trying_other_protocol))
    return true
}

internal fun PlayerScreenRuntime.castMediaRequest(
    url: String,
    streamTitle: String,
    headers: Map<String, String>,
    positionMs: Long,
    audioTrackIndex: Int = -1,
) = CastMediaRequest(
    url = url,
    title = title,
    subtitle = streamTitle,
    posterUrl = poster ?: background,
    headers = headers,
    startPositionMs = positionMs,
    audioTrackIndex = audioTrackIndex,
    audioLanguage = selectedCastAudio?.language ?: preferredAudioLanguageTargets.firstOrNull(),
    contentId = playbackSession.videoId,
    sourceKey = activeSourceUrl,
    subtitles = selectedCastSubtitles.takeIf { isSubtitleSelectionSettled },
    seasonNumber = activeSeasonNumber,
    episodeNumber = activeEpisodeNumber,
    episodeTitle = activeEpisodeTitle,
)

internal val PlayerScreenRuntime.selectedCastAudio: AudioTrack?
    get() = audioTracks.takeIf { tracksPlaybackKey == activePlaybackKey }?.let { tracks ->
        tracks.firstOrNull { it.index == selectedAudioIndex } ?: tracks.firstOrNull { it.isSelected }
    }

private suspend fun PlayerScreenRuntime.findCastSource(
    attempts: CastSourceAttempts,
    limits: CastSourceLimits,
): StreamItem? {
    val videoId = activeVideoId ?: return null
    val start = TimeSource.Monotonic.markNow()
    try {
        PlayerStreamsRepository.loadSources(
            type = contentType ?: parentMetaType,
            parentMetaId = parentMetaId,
            videoId = videoId,
            season = activeSeasonNumber,
            episode = activeEpisodeNumber,
        )
        while (true) {
            val state = PlayerStreamsRepository.sourceState.value
            val searchDone = state.emptyStateReason != null || (!state.isAnyLoading && state.groups.isNotEmpty())
            val next = nextCastSource(
                streams = state.groups.flatMap { it.streams },
                isTried = attempts::isTried,
                failedAddonId = activeProviderAddonId,
                limits = limits,
            )
            val awaitsAboveFullHd = limits.aboveFullHdBytes != null && !searchDone &&
                next?.isAboveFullHd != true && start.elapsedNow() < ABOVE_FULL_HD_WAIT
            if (next == null || awaitsAboveFullHd) {
                if (searchDone) return null
                delay(CAST_SOURCE_POLL_INTERVAL_MS)
                continue
            }
            attempts.markTried(next.playerSourceIdentityKey(), next.playableDirectUrl)
            resolveCastSource(next)?.let { return it }
        }
    } finally {
        PlayerStreamsRepository.stopSourcesLoading()
    }
}

private suspend fun PlayerScreenRuntime.resolveCastSource(stream: StreamItem): StreamItem? = try {
    val resolved = DirectDebridPlaybackResolver.resolveToPlayableStream(
        stream,
        activeSeasonNumber,
        activeEpisodeNumber,
    )
    (resolved as? DirectDebridPlayableResult.Success)?.stream?.takeIf { !it.playableDirectUrl.isNullOrBlank() }
} catch (e: CancellationException) {
    throw e
} catch (_: Exception) {
    null
}
