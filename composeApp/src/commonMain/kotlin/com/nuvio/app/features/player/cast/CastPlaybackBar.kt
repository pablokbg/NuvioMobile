package com.nuvio.app.features.player.cast

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import com.nuvio.app.core.ui.LocalNuvioBottomNavigationOverlayPadding
import com.nuvio.app.core.ui.nuvio
import com.nuvio.app.core.ui.nuvioBottomNavigationBarInsets
import nuvio.composeapp.generated.resources.Res
import nuvio.composeapp.generated.resources.action_play
import nuvio.composeapp.generated.resources.cast_status_casting_to
import nuvio.composeapp.generated.resources.compose_action_pause
import org.jetbrains.compose.resources.stringResource

internal val CastPlaybackBarSpace = 76.dp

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
        val tokens = MaterialTheme.nuvio
        Surface(
            modifier = Modifier
                .padding(bottom = bottomNavigationHeight() + 8.dp)
                .padding(horizontal = 12.dp)
                .widthIn(max = 480.dp),
            shape = tokens.shapes.card,
            color = tokens.colors.surfacePopover,
            shadowElevation = tokens.elevation.modal,
        ) {
            Column(
                modifier = Modifier.clickable(role = Role.Button) { CastPlayerReturn.open(controller) },
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(start = 8.dp, top = 8.dp, end = 4.dp, bottom = 6.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    AsyncImage(
                        model = request.posterUrl,
                        contentDescription = null,
                        modifier = Modifier
                            .size(width = 34.dp, height = 48.dp)
                            .clip(tokens.shapes.compactCard)
                            .background(tokens.colors.surfaceCard),
                        contentScale = ContentScale.Crop,
                    )
                    BarTexts(request.title, controller.connectedDeviceName, Modifier.weight(1f))
                    PlaybackButton(controller, snapshot)
                }
                Progress(snapshot)
            }
        }
    }
}

@Composable
private fun BarTexts(title: String, deviceName: String?, modifier: Modifier) {
    val colors = MaterialTheme.nuvio.colors
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(
            text = title,
            style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold),
            color = colors.textPrimary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (deviceName != null) {
            Text(
                text = stringResource(Res.string.cast_status_casting_to, deviceName),
                style = MaterialTheme.typography.bodySmall,
                color = colors.textMuted,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun PlaybackButton(controller: CastController, snapshot: CastPlaybackSnapshot) {
    val color = MaterialTheme.nuvio.colors.textPrimary
    Box(modifier = Modifier.size(48.dp), contentAlignment = Alignment.Center) {
        if (snapshot.isBuffering) {
            CircularProgressIndicator(modifier = Modifier.size(22.dp), color = color, strokeWidth = 2.dp)
        } else {
            IconButton(onClick = { if (snapshot.isPlaying) controller.pause() else controller.play() }) {
                Icon(
                    imageVector = if (snapshot.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                    contentDescription = stringResource(
                        if (snapshot.isPlaying) Res.string.compose_action_pause else Res.string.action_play,
                    ),
                    tint = color,
                    modifier = Modifier.size(28.dp),
                )
            }
        }
    }
}

@Composable
private fun Progress(snapshot: CastPlaybackSnapshot) {
    val colors = MaterialTheme.nuvio.colors
    val fraction = if (snapshot.durationMs > 0L) snapshot.positionMs.toFloat() / snapshot.durationMs else 0f
    Box(modifier = Modifier.fillMaxWidth().height(3.dp).background(colors.playerTimelineTrack)) {
        Box(
            modifier = Modifier
                .fillMaxWidth(fraction.coerceIn(0f, 1f))
                .height(3.dp)
                .background(colors.playerTimelineFill),
        )
    }
}
