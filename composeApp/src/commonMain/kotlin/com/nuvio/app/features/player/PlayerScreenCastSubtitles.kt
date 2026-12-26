package com.nuvio.app.features.player

import androidx.compose.runtime.snapshotFlow
import com.nuvio.app.features.player.cast.CastController
import com.nuvio.app.features.player.cast.CastSubtitles
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull

private const val SELECTION_TIMEOUT_MS = 5_000L
private const val CHANGE_DEBOUNCE_MS = 1_000L

internal val PlayerScreenRuntime.selectedCastSubtitles: CastSubtitles?
    get() {
        selectedAddonSubtitle?.let {
            return CastSubtitles(url = it.url, language = it.language, delayMs = subtitleDelayMs, usesAssStyle = isAssSubtitleStyleActive)
        }
        val track = subtitleTracks.firstOrNull { it.index == selectedSubtitleIndex } ?: return null
        return CastSubtitles(
            trackIndex = subtitleTracks.indexOf(track),
            language = track.language,
            delayMs = subtitleDelayMs,
            usesAssStyle = isAssSubtitleStyleActive,
        )
    }

private val PlayerScreenRuntime.isSubtitleSelectionSettled: Boolean
    get() = preferredSubtitleSelectionApplied || isUserExplicitSubtitleSelection

private val PlayerScreenRuntime.mayUseSubtitles: Boolean
    get() = playerSettingsUiState.preferredSubtitleLanguage != SubtitleLanguageOption.NONE ||
        when (PlayerTrackPreferenceStorage.load(parentMetaId)?.subtitleType) {
            PersistedSubtitleSelectionType.INTERNAL, PersistedSubtitleSelectionType.ADDON -> true
            else -> false
        }

internal suspend fun PlayerScreenRuntime.awaitCastSubtitleSelection() {
    if (isSubtitleSelectionSettled || !mayUseSubtitles) return
    withTimeoutOrNull(SELECTION_TIMEOUT_MS) { snapshotFlow { isSubtitleSelectionSettled }.first { it } }
}

internal suspend fun PlayerScreenRuntime.followCastSubtitleChanges(cast: CastController) {
    snapshotFlow { selectedCastSubtitles.takeIf { isSubtitleSelectionSettled } to isSubtitleSelectionSettled }
        .collectLatest { (selection, isSettled) ->
            if (!isSettled) return@collectLatest
            delay(CHANGE_DEBOUNCE_MS)
            val request = cast.currentRequest ?: return@collectLatest
            if (!cast.isPlayingSource(playbackSession.videoId, activeSourceUrl) || request.subtitles == selection) {
                return@collectLatest
            }
            val positionMs = cast.playbackSnapshot.positionMs.takeIf { it > 0L } ?: request.startPositionMs
            cast.loadMedia(request.copy(subtitles = selection, startPositionMs = positionMs))
        }
}
