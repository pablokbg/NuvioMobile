package com.nuvio.app.features.player

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.snapshotFlow
import com.nuvio.app.core.sync.AppForegroundMonitor
import com.nuvio.app.core.sync.AppVisibility
import com.nuvio.app.features.player.cast.CastConnectionState
import com.nuvio.app.features.player.cast.CastController
import com.nuvio.app.features.player.cast.CastFailure
import com.nuvio.app.features.player.cast.CastPlayerReturn
import com.nuvio.app.features.player.cast.OwnCastFailures
import com.nuvio.app.features.player.cast.showCastFailure
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource

private const val CAST_END_MARGIN_MS = 10_000L
private const val DURATION_TIMEOUT_MS = 6_000L
private val SEEK_SETTLING = 3.seconds

@Composable
internal fun PlayerScreenRuntime.BindCastEffects() {
    val cast = castController ?: return

    OwnCastFailures()

    val launch = remember(this) { args.launchId?.let(PlayerLaunchStore::get) }
    DisposableEffect(this, launch) {
        onDispose { launch?.let(::rememberCastReturn) }
    }

    LaunchedEffect(cast) {
        val attempts = CastSourceAttempts()
        launch {
            snapshotFlow { cast.connectionState }.collect { attempts.forgetReceiver() }
        }
        launch {
            snapshotFlow { activeSourceUrl }.collect { attempts.reset() }
        }
        cast.failures.collect { failure ->
            when (failure) {
                CastFailure.SourceTooSlow -> {
                    if (castNextSource(cast, attempts, isTooSlow = true) || castThroughOtherProtocol(cast)) return@collect
                }
                CastFailure.SourceRejected -> {
                    val isReplaced = try {
                        castNextSource(cast, attempts) || castThroughOtherProtocol(cast)
                    } catch (e: CancellationException) {
                        cast.disconnect()
                        throw e
                    }
                    if (isReplaced) return@collect
                    cast.disconnect()
                }
                else -> Unit
            }
            showCastFailure(failure)
        }
    }

    // When a receiver connects, hand it the current stream at the local position and pause locally
    // so playback doesn't run in two places at once.
    LaunchedEffect(cast) {
        var sentSourceUrl: String? = null
        snapshotFlow { CastTarget(cast.connectionState, cast.isCasting, activeSourceUrl, receiverSourceUrl) }
            .collect { (state, casting, sourceUrl, receiverUrl) ->
                if (state != CastConnectionState.Connected) {
                    sentSourceUrl = null
                    return@collect
                }
                if (receiverUrl.isNullOrBlank()) return@collect
                val alreadyOnReceiver = casting && when (sentSourceUrl) {
                    null -> cast.isPlayingSource(playbackSession.videoId, sourceUrl)
                    else -> sentSourceUrl == sourceUrl
                }
                val isNewSource = sentSourceUrl != sourceUrl
                sentSourceUrl = sourceUrl
                if (!alreadyOnReceiver) {
                    awaitCastSubtitleSelection(cast)
                    val positionMs = remotePositionMs(cast) ?: castHandoff.startPositionMs(awaitCastStartPositionMs())
                    if (cast.connectionState != CastConnectionState.Connected || activeSourceUrl != sourceUrl) {
                        sentSourceUrl = null
                        return@collect
                    }
                    cast.loadMedia(
                        castMediaRequest(
                            url = receiverUrl,
                            streamTitle = activeStreamTitle,
                            headers = activeSourceHeaders,
                            positionMs = positionMs,
                            audioTrackIndex = selectedCastAudio?.let(audioTracks::indexOf) ?: -1,
                        ),
                    )
                }
                if (isNewSource || !alreadyOnReceiver) {
                    shouldPlay = false
                    playerController?.pause()
                }
            }
    }

    LaunchedEffect(cast) { followCastSubtitleChanges(cast) }

    LaunchedEffect(cast, playerController) {
        val source = playerController as? PlayerSystemControlSource ?: return@LaunchedEffect
        snapshotFlow { cast.playbackSnapshot.takeIf { cast.isCasting } }
            .collect { source.setRemotePlayback(it) }
    }

    // While casting, mirror the receiver's progress into the local controls; when casting stops,
    // resume local playback from where the TV left off.
    LaunchedEffect(cast) {
        var wasMirroring = false
        var remotePositionMs = 0L
        var remoteDurationMs = 0L
        var mirroredContentId: String? = null
        snapshotFlow { Triple(cast.isCasting, cast.isPlayingContent(playbackSession.videoId), cast.playbackSnapshot) }
            .collect { (casting, mirrors, snap) ->
                if (mirrors) {
                    playbackSnapshot = playbackSnapshot.copy(
                        isPlaying = snap.isPlaying,
                        isLoading = snap.isBuffering,
                        positionMs = snap.positionMs,
                        durationMs = if (snap.durationMs > 0L) snap.durationMs else playbackSnapshot.durationMs,
                    )
                    playbackSnapshotKey = activePlaybackKey
                    playbackSnapshotMark = TimeSource.Monotonic.markNow()
                    initialLoadCompleted = true
                    initialSeekApplied = true
                    remotePositionMs = snap.positionMs
                    if (snap.durationMs > 0L) remoteDurationMs = snap.durationMs
                    if (mirroredContentId != playbackSession.videoId) remoteDurationMs = snap.durationMs
                    mirroredContentId = playbackSession.videoId
                    wasMirroring = true
                } else if (!casting && wasMirroring) {
                    wasMirroring = false
                    if (mirroredContentId == playbackSession.videoId) {
                        resumeLocally(remotePositionMs.coerceAtLeast(0L), remoteDurationMs)
                    }
                }
            }
    }
}

private data class CastTarget(
    val state: CastConnectionState,
    val isCasting: Boolean,
    val sourceUrl: String,
    val receiverUrl: String?,
)

private val PlayerScreenRuntime.receiverSourceUrl: String?
    get() = if (activeTorrentInfoHash != null) p2pResolvedSourceUrl else activeSourceUrl

private suspend fun PlayerScreenRuntime.resumeLocally(positionMs: Long, durationMs: Long) {
    castHandoff.leave(positionMs)
    val hasEnded = durationMs > 0L && positionMs >= durationMs - CAST_END_MARGIN_MS
    val plays = !hasEnded && AppForegroundMonitor.events().first() == AppVisibility.Foreground
    shouldPlay = plays
    if (hasLocalErrorWhileCasting) {
        hasLocalErrorWhileCasting = false
        activeInitialPositionMs = positionMs
        initialSeekApplied = false
        playerController?.retry()
    } else {
        playerController?.seekTo(positionMs)
    }
    if (plays) playerController?.play() else playerController?.pause()
    if (hasEnded) {
        playbackSnapshot = playbackSnapshot.copy(
            isPlaying = false,
            isLoading = false,
            isEnded = true,
            positionMs = durationMs,
            durationMs = durationMs,
        )
    }
}

internal fun PlayerScreenRuntime.castSelectedAudio() {
    val cast = castController ?: return
    val request = cast.currentRequest ?: return
    if (!cast.isPlayingSource(playbackSession.videoId, activeSourceUrl)) return
    val track = selectedCastAudio ?: return
    cast.loadMedia(
        request.copy(
            audioTrackIndex = if (request.isAlternateSource) -1 else audioTracks.indexOf(track),
            audioLanguage = track.language,
            startPositionMs = remotePositionMs(cast) ?: request.startPositionMs,
        ),
    )
}

private fun PlayerScreenRuntime.rememberCastReturn(launch: PlayerLaunch) {
    val contentId = playbackSession.videoId
    if (castController?.isPlayingContent(contentId) == true) {
        CastPlayerReturn.remember(contentId, currentLaunch(launch), playbackSession, currentContentEndPercent())
    }
}

internal fun PlayerScreenRuntime.remotePositionMs(cast: CastController): Long? =
    cast.playbackSnapshot.positionMs.takeIf { it > 0L && cast.isPlayingContent(playbackSession.videoId) }

private suspend fun PlayerScreenRuntime.awaitCastStartPositionMs(): Long {
    val fraction = activeInitialProgressFraction?.takeIf { it > 0f && activeInitialPositionMs <= 0L && !initialSeekApplied }
        ?: return castStartPositionMs
    val durationMs = withTimeoutOrNull(DURATION_TIMEOUT_MS) {
        snapshotFlow { playbackSnapshot.durationMs.takeIf { playbackSnapshotKey == activePlaybackKey } ?: 0L }.first { it > 0L }
    } ?: return castStartPositionMs
    return (durationMs * fraction.coerceIn(0f, 1f).toDouble()).toLong()
}

private val PlayerScreenRuntime.castStartPositionMs: Long
    get() {
        val initialMs = activeInitialPositionMs.coerceAtLeast(0L)
        val isSettling = initialSeekMark?.let { it.elapsedNow() < SEEK_SETTLING } == true
        val positionMs = playbackSnapshot.positionMs.takeIf {
            it > 0L && initialSeekApplied && playbackSnapshotKey == activePlaybackKey
        } ?: return initialMs
        return if (isSettling && positionMs < initialMs) initialMs else positionMs
    }

internal fun PlayerScreenRuntime.toggleCastPlayback(): Boolean {
    val cast = castController?.takeIf { it.isCasting } ?: return false
    setCastPlaying(!cast.playbackSnapshot.isPlaying)
    controlsVisible = true
    return true
}

internal fun PlayerScreenRuntime.setCastPlaying(playing: Boolean): Boolean {
    val cast = castController?.takeIf { it.isCasting } ?: return false
    if (playing) cast.play() else cast.pause()
    return true
}

internal fun PlayerScreenRuntime.seekCastTo(positionMs: Long): Boolean {
    val cast = castController?.takeIf { it.isCasting } ?: return false
    cast.seekTo(positionMs.coerceAtLeast(0L))
    return true
}

internal fun PlayerScreenRuntime.seekActivePlayerTo(positionMs: Long) {
    castHandoff.clear()
    if (!seekCastTo(positionMs)) playerController?.seekTo(positionMs)
}

internal fun PlayerScreenRuntime.seekCastBy(offsetMs: Long): Boolean {
    val cast = castController?.takeIf { it.isCasting } ?: return false
    seekCastTo(cast.playbackSnapshot.positionMs + offsetMs)
    controlsVisible = true
    showSeekByFeedback(offsetMs)
    return true
}
