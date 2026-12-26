package com.nuvio.app.features.player.cast

import com.nuvio.app.features.player.PlayerLaunch
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow

internal object CastPlayerReturn {
    private var contentId: String? = null
    private var launch: PlayerLaunch? = null
    private val requestFlow =
        MutableSharedFlow<PlayerLaunch>(extraBufferCapacity = 1, onBufferOverflow = BufferOverflow.DROP_OLDEST)

    val requests: SharedFlow<PlayerLaunch> = requestFlow.asSharedFlow()

    fun remember(contentId: String, launch: PlayerLaunch) {
        this.contentId = contentId
        this.launch = launch
    }

    fun launchFor(contentId: String?, positionMs: Long): PlayerLaunch? {
        val known = launch?.takeIf { contentId != null && contentId == this.contentId } ?: return null
        if (positionMs <= 0L) return known
        return known.copy(initialPositionMs = positionMs, initialProgressFraction = null)
    }

    fun open(controller: CastController) {
        launchFor(controller.currentRequest?.contentId, controller.playbackSnapshot.positionMs)?.let(requestFlow::tryEmit)
    }
}
