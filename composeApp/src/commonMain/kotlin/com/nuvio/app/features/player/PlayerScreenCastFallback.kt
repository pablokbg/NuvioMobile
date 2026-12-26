package com.nuvio.app.features.player

import com.nuvio.app.core.ui.NuvioToastController
import com.nuvio.app.features.debrid.DirectDebridPlayableResult
import com.nuvio.app.features.debrid.DirectDebridPlaybackResolver
import com.nuvio.app.features.player.cast.CastConnectionState
import com.nuvio.app.features.player.cast.CastController
import com.nuvio.app.features.player.cast.CastMediaRequest
import com.nuvio.app.features.player.cast.nextCastSource
import com.nuvio.app.features.streams.StreamItem
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull
import nuvio.composeapp.generated.resources.Res
import nuvio.composeapp.generated.resources.cast_trying_other_source
import org.jetbrains.compose.resources.getString

private const val MAX_CAST_SOURCES = 3
private const val CAST_SOURCE_SEARCH_TIMEOUT_MS = 20_000L
private const val CAST_SOURCE_POLL_INTERVAL_MS = 250L

internal class CastSourceAttempts {
    private val triedKeys = mutableSetOf<String>()
    private val triedUrls = mutableSetOf<String>()
    private var fallbacks = 0

    val isExhausted: Boolean get() = fallbacks >= MAX_CAST_SOURCES

    fun reset() {
        triedKeys.clear()
        triedUrls.clear()
        fallbacks = 0
    }

    fun markTried(key: String?, url: String?) {
        key?.let(triedKeys::add)
        url?.let(triedUrls::add)
    }

    fun isTried(stream: StreamItem): Boolean =
        stream.playerSourceIdentityKey() in triedKeys || stream.playableDirectUrl in triedUrls

    fun countFallback() {
        fallbacks++
    }
}

internal suspend fun PlayerScreenRuntime.castNextSource(
    cast: CastController,
    attempts: CastSourceAttempts,
): Boolean {
    attempts.markTried(activeStream?.playerSourceIdentityKey(), activeSourceUrl)
    if (attempts.isExhausted) return false
    val failedUrl = activeSourceUrl
    val positionMs = playbackSnapshot.positionMs.coerceAtLeast(0L)
    val replacement = withTimeoutOrNull(CAST_SOURCE_SEARCH_TIMEOUT_MS) { findCastSource(attempts) }
    if (cast.connectionState != CastConnectionState.Connected) return true
    if (activeSourceUrl != failedUrl) {
        cast.loadMedia(castMediaRequest(activeSourceUrl, activeStreamTitle, activeSourceHeaders, positionMs))
        return true
    }
    val url = replacement?.playableDirectUrl ?: return false

    attempts.countFallback()
    NuvioToastController.show(getString(Res.string.cast_trying_other_source))
    val headers = sanitizePlaybackHeaders(replacement.behaviorHints.proxyHeaders?.request)
    cast.loadMedia(
        castMediaRequest(url, replacement.streamLabel, headers, positionMs).copy(isAlternateSource = true),
    )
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
    subtitles = selectedCastSubtitles,
    seasonNumber = activeSeasonNumber,
    episodeNumber = activeEpisodeNumber,
    episodeTitle = activeEpisodeTitle,
)

internal val PlayerScreenRuntime.selectedCastAudio: AudioTrack?
    get() = audioTracks.firstOrNull { it.isSelected } ?: audioTracks.firstOrNull { it.index == selectedAudioIndex }

private suspend fun PlayerScreenRuntime.findCastSource(attempts: CastSourceAttempts): StreamItem? {
    val videoId = activeVideoId ?: return null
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
            val next = nextCastSource(state.groups.flatMap { it.streams }, attempts::isTried, activeProviderAddonId)
            if (next == null) {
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
