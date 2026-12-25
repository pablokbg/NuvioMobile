package com.nuvio.app.features.player.cast

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Cast
import androidx.compose.material.icons.rounded.CastConnected
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import com.nuvio.app.core.ui.nuvioStatusBarTopPadding
import nuvio.composeapp.generated.resources.Res
import nuvio.composeapp.generated.resources.player_action_cast
import org.jetbrains.compose.resources.stringResource

internal object CastHomePlacement {
    var isHomeAtTop by mutableStateOf(true)
}

@Composable
internal fun CastHomeControl(modifier: Modifier = Modifier) {
    val controller = rememberSharedCastController() ?: return
    val lifecycleState by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val isForeground = lifecycleState.isAtLeast(Lifecycle.State.STARTED)
    var showPicker by remember { mutableStateOf(false) }
    val connected = controller.connectionState == CastConnectionState.Connected

    DisposableEffect(controller, isForeground) {
        controller.watchReceivers(isForeground)
        onDispose { controller.watchReceivers(false) }
    }

    Box(modifier = modifier.fillMaxSize()) {
        AnimatedVisibility(
            visible = connected || (controller.hasReceivers && CastHomePlacement.isHomeAtTop),
            modifier = Modifier
                .align(Alignment.TopEnd)
                .padding(top = nuvioStatusBarTopPadding() + 4.dp, end = 12.dp),
            enter = fadeIn(),
            exit = fadeOut(),
        ) {
            CastButton(connected = connected, onClick = { showPicker = true })
        }

        if (showPicker) {
            CastDevicePicker(controller = controller, onDismiss = { showPicker = false })
        }
    }
}

@Composable
private fun CastButton(connected: Boolean, onClick: () -> Unit) {
    val icon = if (connected) Icons.Rounded.CastConnected else Icons.Rounded.Cast
    Box(
        modifier = Modifier
            .size(48.dp)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                role = Role.Button,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = Color.Black.copy(alpha = 0.6f),
            modifier = Modifier.size(26.dp).offset(y = 1.dp).blur(3.dp),
        )
        Icon(
            imageVector = icon,
            contentDescription = stringResource(Res.string.player_action_cast),
            tint = if (connected) MaterialTheme.colorScheme.primary else Color.White,
            modifier = Modifier.size(26.dp),
        )
    }
}
