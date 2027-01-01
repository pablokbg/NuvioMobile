package com.nuvio.app.features.player.cast

import androidx.compose.runtime.Composable

@Composable
internal expect fun rememberCastLogSharer(): (onEmpty: () -> Unit) -> Unit
