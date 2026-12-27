package com.nuvio.app.features.player.cast

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import com.nuvio.app.core.ui.NuvioToastController
import nuvio.composeapp.generated.resources.Res
import nuvio.composeapp.generated.resources.cast_error_connection
import nuvio.composeapp.generated.resources.cast_error_no_video
import nuvio.composeapp.generated.resources.cast_error_playback
import nuvio.composeapp.generated.resources.cast_error_slow
import nuvio.composeapp.generated.resources.cast_error_subtitles
import nuvio.composeapp.generated.resources.cast_error_unsupported
import org.jetbrains.compose.resources.getString

internal suspend fun showCastFailure(failure: CastFailure) {
    NuvioToastController.show(
        getString(
            when (failure) {
                CastFailure.Connection -> Res.string.cast_error_connection
                CastFailure.Unsupported -> Res.string.cast_error_unsupported
                CastFailure.Playback, CastFailure.SourceRejected -> Res.string.cast_error_playback
                CastFailure.NoVideo -> Res.string.cast_error_no_video
                CastFailure.Subtitles -> Res.string.cast_error_subtitles
                CastFailure.SourceTooSlow -> Res.string.cast_error_slow
            },
        ),
    )
}

@Composable
internal fun CastFailuresOutsidePlayer() {
    val controller = rememberSharedCastController() ?: return
    LaunchedEffect(controller) {
        controller.failures.collect { failure ->
            if (CastFailureOwner.isPlayer) return@collect
            if (failure == CastFailure.SourceRejected) controller.disconnect()
            showCastFailure(failure)
        }
    }
}
