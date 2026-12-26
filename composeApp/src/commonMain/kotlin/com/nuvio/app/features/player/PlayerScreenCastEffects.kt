package com.nuvio.app.features.player

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.snapshotFlow
import com.nuvio.app.features.player.cast.CastConnectionState
import com.nuvio.app.features.player.cast.CastController
import com.nuvio.app.features.player.cast.CastFailure
import com.nuvio.app.features.player.cast.CastPlayerReturn
import com.nuvio.app.features.player.cast.OwnCastFailures
import com.nuvio.app.features.player.cast.showCastFailure
import kotlinx.coroutines.launch
import kotlin.time.TimeSource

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
            snapshotFlow { cast.connectionState to activeSourceUrl }.collect { attempts.reset() }
        }
        cast.failures.collect { failure ->
            if (failure == CastFailure.SourceRejected) {
                if (castNextSource(cast, attempts)) return@collect
                cast.disconnect()
            }
            showCastFailure(failure)
        }
    }

    // When a receiver connects, hand it the current stream at the local position and pause locally
    // so playback doesn't run in two places at once.
    LaunchedEffect(cast) {
        var sentSourceUrl: String? = null
        snapshotFlow { Triple(cast.connectionState, cast.isCasting, activeSourceUrl) }
            .collect { (state, casting, sourceUrl) ->
                if (state != CastConnectionState.Connected) {
                    sentSourceUrl = null
                    return@collect
                }
                if (sourceUrl.isBlank()) return@collect
                val alreadyOnReceiver = casting && when (sentSourceUrl) {
                    null -> cast.isPlayingSource(playbackSession.videoId, sourceUrl)
                    else -> sentSourceUrl == sourceUrl
                }
                val isNewSource = sentSourceUrl != sourceUrl
                sentSourceUrl = sourceUrl
                if (!alreadyOnReceiver) {
                    awaitCastSubtitleSelection()
                    if (cast.connectionState != CastConnectionState.Connected || activeSourceUrl != sourceUrl) {
                        sentSourceUrl = null
                        return@collect
                    }
                    cast.loadMedia(
                        castMediaRequest(
                            url = sourceUrl,
                            streamTitle = activeStreamTitle,
                            headers = activeSourceHeaders,
                            positionMs = remotePositionMs(cast) ?: castHandoff.startPositionMs(castStartPositionMs),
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
                    wasMirroring = true
                } else if (!casting && wasMirroring) {
                    val resumeMs = remotePositionMs.coerceAtLeast(0L)
                    castHandoff.leave(resumeMs)
                    playerController?.seekTo(resumeMs)
                    shouldPlay = true
                    playerController?.play()
                    wasMirroring = false
                }
            }
    }
}

private fun PlayerScreenRuntime.rememberCastReturn(launch: PlayerLaunch) {
    val contentId = playbackSession.videoId
    if (castController?.isPlayingContent(contentId) == true) {
        CastPlayerReturn.remember(contentId, currentLaunch(launch))
    }
}

private fun PlayerScreenRuntime.remotePositionMs(cast: CastController): Long? =
    cast.playbackSnapshot.positionMs.takeIf { it > 0L && cast.isPlayingContent(playbackSession.videoId) }

private val PlayerScreenRuntime.castStartPositionMs: Long
    get() = playbackSnapshot.positionMs.takeIf { it > 0L && initialSeekApplied && playbackSnapshotKey == activePlaybackKey }
        ?: activeInitialPositionMs.coerceAtLeast(0L)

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
