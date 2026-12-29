package com.nuvio.app.features.player

import androidx.compose.runtime.snapshotFlow
import com.nuvio.app.features.player.cast.CastController
import com.nuvio.app.features.player.cast.CastSubtitles
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull

private const val SELECTION_TIMEOUT_MS = 10_000L
private const val SWITCHABLE_SELECTION_TIMEOUT_MS = 2_000L
private const val CHANGE_DEBOUNCE_MS = 1_000L
private const val JOIN_TIMEOUT_MS = 20_000L
private const val TRACK_POLL_MS = 250L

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

internal val PlayerScreenRuntime.isSubtitleSelectionSettled: Boolean
    get() = (preferredSubtitleSelectionApplied || isUserExplicitSubtitleSelection) &&
        lastResetPlaybackIdentity == activePlaybackKey

private val PlayerScreenRuntime.mayUseSubtitles: Boolean
    get() = playerSettingsUiState.preferredSubtitleLanguage != SubtitleLanguageOption.NONE ||
        when (PlayerTrackPreferenceStorage.load(parentMetaId)?.subtitleType) {
            PersistedSubtitleSelectionType.INTERNAL, PersistedSubtitleSelectionType.ADDON -> true
            else -> false
        }

private val PlayerScreenRuntime.hasReadTracks: Boolean
    get() = tracksPlaybackKey == activePlaybackKey && (audioTracks.isNotEmpty() || subtitleTracks.isNotEmpty())

internal suspend fun PlayerScreenRuntime.awaitCastSubtitleSelection(cast: CastController) {
    if (isUserExplicitSubtitleSelection || !mayUseSubtitles) return
    val timeoutMs = if (cast.switchesSubtitlesInPlace) SWITCHABLE_SELECTION_TIMEOUT_MS else SELECTION_TIMEOUT_MS
    withTimeoutOrNull(timeoutMs) {
        while (!hasReadTracks && errorMessage == null) {
            delay(TRACK_POLL_MS)
            refreshTracks()
        }
        snapshotFlow { isSubtitleSelectionSettled || errorMessage != null }.first { it }
    }
}

private fun PlayerScreenRuntime.adoptReceiverSubtitles(subtitles: CastSubtitles?) {
    val controller = playerController ?: return
    val addon = subtitles?.url?.let { url -> addonSubtitles.firstOrNull { it.url == url } }
    val track = subtitles?.takeIf { it.url == null }?.let { subtitleTracks.getOrNull(it.trackIndex) }
    if (subtitles != null && addon == null && track == null) return
    val trackIndex = track?.index ?: -1
    when {
        addon != null -> controller.setSubtitleUri(addon.url)
        useCustomSubtitles -> controller.clearExternalSubtitleAndSelect(trackIndex)
        else -> controller.selectSubtitleTrack(trackIndex)
    }
    selectedAddonSubtitleId = addon?.selectionKey
    selectedSubtitleIndex = trackIndex
    useCustomSubtitles = addon != null
    preferredSubtitleSelectionApplied = true
    isUserExplicitSubtitleSelection = true
}

internal suspend fun PlayerScreenRuntime.followCastSubtitleChanges(cast: CastController) {
    var isJoining = cast.isPlayingSource(playbackSession.videoId, activeSourceUrl)
    if (isJoining) {
        val needsTracks = cast.currentRequest?.subtitles?.let { it.url == null } == true
        withTimeoutOrNull(JOIN_TIMEOUT_MS) {
            snapshotFlow { isSubtitleSelectionSettled }.first { it }
            while (needsTracks && subtitleTracks.isEmpty()) {
                delay(TRACK_POLL_MS)
                refreshTracks()
            }
        }
        cast.currentRequest?.let { adoptReceiverSubtitles(it.subtitles) }
    }
    val joinedSelection = selectedCastSubtitles
    snapshotFlow { selectedCastSubtitles.takeIf { isSubtitleSelectionSettled } to isSubtitleSelectionSettled }
        .collectLatest { (selection, isSettled) ->
            if (!isSettled || (isJoining && selection == joinedSelection)) return@collectLatest
            isJoining = false
            delay(CHANGE_DEBOUNCE_MS)
            val request = cast.currentRequest ?: return@collectLatest
            if (!cast.isPlayingSource(playbackSession.videoId, activeSourceUrl) || request.subtitles == selection) {
                return@collectLatest
            }
            val positionMs = cast.playbackSnapshot.positionMs.takeIf { it > 0L } ?: request.startPositionMs
            cast.loadMedia(request.copy(subtitles = selection, startPositionMs = positionMs))
        }
}
