package com.nuvio.app.features.player.cast

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.snapshotFlow
import com.nuvio.app.features.player.PlaybackProgressPersistIntervalMs
import com.nuvio.app.features.player.PlayerPlaybackSnapshot
import com.nuvio.app.features.watchprogress.WatchProgressRepository
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.TimeMark
import kotlin.time.TimeSource

internal fun CastPlaybackSnapshot.toProgressSnapshot() = PlayerPlaybackSnapshot(
    isLoading = isBuffering,
    isPlaying = isPlaying,
    positionMs = positionMs,
    durationMs = durationMs,
)

@Composable
internal fun CastProgressOutsidePlayer(onCastEnded: (sourceUrl: String) -> Unit) {
    val controller = rememberSharedCastController() ?: return
    LaunchedEffect(controller) {
        var kept: CastProgress? = null
        var latest = CastPlaybackSnapshot()
        var savedAt: TimeMark? = null
        snapshotFlow { controller.currentRequest?.contentId.takeIf { controller.isCasting } to controller.playbackSnapshot }
            .collect { (contentId, snapshot) ->
                val progress = CastPlayerReturn.progress
                    ?.takeIf { !CastFailureOwner.isPlayer && it.session.videoId == contentId }
                if (progress != null) {
                    if (kept != progress) savedAt = null
                    kept = progress
                    if (snapshot.durationMs <= 0L || snapshot.positionMs <= 0L) return@collect
                    latest = snapshot
                    if (savedAt?.let { it.elapsedNow() < PlaybackProgressPersistIntervalMs.milliseconds } == true) return@collect
                    savedAt = TimeSource.Monotonic.markNow()
                    WatchProgressRepository.upsertPlaybackProgress(
                        session = progress.session,
                        snapshot = snapshot.toProgressSnapshot(),
                        syncRemote = false,
                        contentEndPercent = progress.contentEndPercent,
                    )
                    return@collect
                }
                val ended = kept ?: return@collect
                kept = null
                if (CastFailureOwner.isPlayer) return@collect
                if (latest.durationMs > 0L) {
                    WatchProgressRepository.flushPlaybackProgress(
                        session = ended.session,
                        snapshot = latest.toProgressSnapshot(),
                        contentEndPercent = ended.contentEndPercent,
                    )
                }
                latest = CastPlaybackSnapshot()
                onCastEnded(ended.sourceUrl)
            }
    }
}
