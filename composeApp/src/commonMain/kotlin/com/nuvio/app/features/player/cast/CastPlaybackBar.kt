package com.nuvio.app.features.player.cast

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.nuvio.app.core.ui.LocalNuvioBottomNavigationOverlayPadding
import com.nuvio.app.core.ui.NuvioPromptCard
import com.nuvio.app.core.ui.NuvioPromptCardButton
import com.nuvio.app.core.ui.localizedPlaybackSubtitle
import com.nuvio.app.core.ui.nuvio
import com.nuvio.app.core.ui.nuvioBottomNavigationBarInsets
import nuvio.composeapp.generated.resources.Res
import nuvio.composeapp.generated.resources.action_play
import nuvio.composeapp.generated.resources.cast_status_casting_to
import nuvio.composeapp.generated.resources.compose_action_pause
import org.jetbrains.compose.resources.stringResource

internal val CastPlaybackBarSpace = 136.dp

@Composable
internal fun isCastPlaybackBarVisible(): Boolean {
    val controller = rememberSharedCastController() ?: return false
    return controller.isCasting && controller.currentRequest != null
}

@Composable
private fun bottomNavigationHeight(): Dp {
    val inset = nuvioBottomNavigationBarInsets().asPaddingValues().calculateBottomPadding()
    val overlay = LocalNuvioBottomNavigationOverlayPadding.current
    return if (inset > overlay) inset else inset + overlay
}

@Composable
internal fun CastPlaybackBar(modifier: Modifier = Modifier) {
    val controller = rememberSharedCastController() ?: return
    AnimatedVisibility(
        visible = isCastPlaybackBarVisible(),
        modifier = modifier,
        enter = fadeIn() + slideInVertically { it },
        exit = fadeOut() + slideOutVertically { it },
    ) {
        val request = controller.currentRequest ?: return@AnimatedVisibility
        val snapshot = controller.playbackSnapshot
        NuvioPromptCard(
            imageUrl = request.posterUrl,
            eyebrow = stringResource(Res.string.cast_status_casting_to, controller.connectedDeviceName.orEmpty()),
            title = request.title,
            subtitle = localizedPlaybackSubtitle(request.seasonNumber, request.episodeNumber, request.episodeTitle),
            progressFraction = snapshot.progressFraction,
            modifier = Modifier
                .padding(bottom = bottomNavigationHeight() + 8.dp)
                .padding(horizontal = MaterialTheme.nuvio.spacing.screenHorizontal)
                .widthIn(max = 480.dp),
            onClick = { CastPlayerReturn.open(controller) },
        ) {
            NuvioPromptCardButton(
                icon = if (snapshot.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                contentDescription = stringResource(
                    if (snapshot.isPlaying) Res.string.compose_action_pause else Res.string.action_play,
                ),
                isLoading = snapshot.isBuffering,
                onClick = {
                    when {
                        snapshot.isBuffering -> Unit
                        snapshot.isPlaying -> controller.pause()
                        else -> controller.play()
                    }
                },
            )
        }
    }
}

private val CastPlaybackSnapshot.progressFraction: Float
    get() = if (durationMs > 0L) positionMs.toFloat() / durationMs else 0f
