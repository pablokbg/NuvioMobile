package com.nuvio.app.features.player.cast

import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeMark
import kotlin.time.TimeSource

internal class CastHandoff(private val timeSource: TimeSource = TimeSource.Monotonic) {
    private var positionMs = 0L
    private var leftAt: TimeMark? = null

    fun leave(positionMs: Long) {
        this.positionMs = positionMs
        leftAt = timeSource.markNow()
    }

    fun clear() {
        leftAt = null
    }

    fun startPositionMs(localPositionMs: Long): Long {
        val elapsed = leftAt?.elapsedNow()?.takeIf { it < WINDOW } ?: return localPositionMs
        val reached = positionMs - TOLERANCE_MS..positionMs + elapsed.inWholeMilliseconds + TOLERANCE_MS
        return if (localPositionMs in reached) localPositionMs else positionMs
    }

    private companion object {
        val WINDOW = 15.seconds
        const val TOLERANCE_MS = 3_000L
    }
}
