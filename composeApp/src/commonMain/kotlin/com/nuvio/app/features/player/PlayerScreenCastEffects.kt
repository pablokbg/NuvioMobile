package com.nuvio.app.features.player

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.snapshotFlow
import com.nuvio.app.core.ui.NuvioToastController
import com.nuvio.app.features.player.cast.CastConnectionState
import com.nuvio.app.features.player.cast.CastFailure
import com.nuvio.app.features.player.cast.CastMediaRequest
import nuvio.composeapp.generated.resources.Res
import nuvio.composeapp.generated.resources.cast_error_connection
import nuvio.composeapp.generated.resources.cast_error_no_video
import nuvio.composeapp.generated.resources.cast_error_playback
import nuvio.composeapp.generated.resources.cast_error_unsupported
import org.jetbrains.compose.resources.getString
import kotlin.time.TimeSource

@Composable
internal fun PlayerScreenRuntime.BindCastEffects() {
    val cast = castController ?: return

    LaunchedEffect(cast) {
        cast.failures.collect { failure ->
            NuvioToastController.show(
                getString(
                    when (failure) {
                        CastFailure.Connection -> Res.string.cast_error_connection
                        CastFailure.Unsupported -> Res.string.cast_error_unsupported
                        CastFailure.Playback -> Res.string.cast_error_playback
                        CastFailure.NoVideo -> Res.string.cast_error_no_video
                    },
                ),
            )
        }
    }

    // When a receiver connects, hand it the current stream at the local position and pause locally
    // so playback doesn't run in two places at once.
    LaunchedEffect(cast) {
        snapshotFlow { cast.connectionState to cast.isCasting }
            .collect { (state, casting) ->
                if (state == CastConnectionState.Connected && !casting) {
                    cast.loadMedia(
                        CastMediaRequest(
                            url = activeSourceUrl,
                            title = title,
                            subtitle = activeStreamTitle,
                            posterUrl = poster ?: background,
                            headers = activeSourceHeaders,
                            startPositionMs = playbackSnapshot.positionMs.coerceAtLeast(0L),
                        ),
                    )
                    shouldPlay = false
                    playerController?.pause()
                }
            }
    }

    LaunchedEffect(cast, playerController) {
        val source = playerController as? PlayerSystemControlSource ?: return@LaunchedEffect
        snapshotFlow { cast.playbackSnapshot.takeIf { cast.isCasting } }
            .collect { source.setRemotePlayback(it) }
    }

    // While casting, mirror the receiver's progress into the local controls; when casting stops,
    // resume local playback from where the TV left off.
    LaunchedEffect(cast) {
        var previouslyCasting = false
        snapshotFlow { cast.isCasting to cast.playbackSnapshot }
            .collect { (casting, snap) ->
                if (casting) {
                    playbackSnapshot = playbackSnapshot.copy(
                        isPlaying = snap.isPlaying,
                        isLoading = snap.isBuffering,
                        positionMs = snap.positionMs,
                        durationMs = if (snap.durationMs > 0L) snap.durationMs else playbackSnapshot.durationMs,
                    )
                    playbackSnapshotMark = TimeSource.Monotonic.markNow()
                } else if (previouslyCasting) {
                    val resumeMs = playbackSnapshot.positionMs.coerceAtLeast(0L)
                    playerController?.seekTo(resumeMs)
                    shouldPlay = true
                    playerController?.play()
                }
                previouslyCasting = casting
            }
    }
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
    if (!seekCastTo(positionMs)) playerController?.seekTo(positionMs)
}

internal fun PlayerScreenRuntime.seekCastBy(offsetMs: Long): Boolean {
    val cast = castController?.takeIf { it.isCasting } ?: return false
    seekCastTo(cast.playbackSnapshot.positionMs + offsetMs)
    controlsVisible = true
    showSeekByFeedback(offsetMs)
    return true
}
