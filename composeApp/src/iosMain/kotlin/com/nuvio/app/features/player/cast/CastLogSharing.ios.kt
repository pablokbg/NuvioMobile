package com.nuvio.app.features.player.cast

import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.uikit.LocalUIViewController
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.useContents
import platform.CoreGraphics.CGRectMake
import platform.Foundation.NSCachesDirectory
import platform.Foundation.NSFileManager
import platform.Foundation.NSSearchPathForDirectoriesInDomains
import platform.Foundation.NSTemporaryDirectory
import platform.Foundation.NSURL
import platform.Foundation.NSUserDomainMask
import platform.UIKit.UIActivityViewController
import platform.UIKit.popoverPresentationController

@OptIn(ExperimentalForeignApi::class)
@Composable
internal actual fun rememberCastLogSharer(): (onEmpty: () -> Unit) -> Unit {
    val presenter = LocalUIViewController.current
    return remember(presenter) {
        { onEmpty ->
            val copy = copyCastLog()
            if (copy == null) {
                onEmpty()
            } else {
                val sheet = UIActivityViewController(activityItems = listOf(copy), applicationActivities = null)
                sheet.popoverPresentationController?.let { popover ->
                    popover.sourceView = presenter.view
                    popover.sourceRect = presenter.view.bounds.useContents {
                        CGRectMake(size.width / 2, size.height / 2, 1.0, 1.0)
                    }
                }
                presenter.presentViewController(sheet, true, null)
            }
        }
    }
}

@OptIn(ExperimentalForeignApi::class)
private fun copyCastLog(): NSURL? {
    val caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, true).firstOrNull() as? String
    val source = "${caches ?: return null}/cast-diary.txt"
    val target = "${NSTemporaryDirectory()}nuvio-cast-log.txt"
    val files = NSFileManager.defaultManager
    if (!files.fileExistsAtPath(source)) return null
    files.removeItemAtPath(target, null)
    return NSURL.fileURLWithPath(target).takeIf { files.copyItemAtPath(source, target, null) }
}
