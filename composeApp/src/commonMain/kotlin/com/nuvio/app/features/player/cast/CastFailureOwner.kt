package com.nuvio.app.features.player.cast

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect

internal object CastFailureOwner {
    private var players = 0

    val isPlayer: Boolean get() = players > 0

    fun playerOpened() {
        players++
    }

    fun playerClosed() {
        players--
    }
}

@Composable
internal fun OwnCastFailures() {
    DisposableEffect(Unit) {
        CastFailureOwner.playerOpened()
        onDispose { CastFailureOwner.playerClosed() }
    }
}
