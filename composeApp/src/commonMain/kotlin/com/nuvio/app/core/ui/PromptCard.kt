package com.nuvio.app.core.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage

@Composable
internal fun NuvioPromptCard(
    imageUrl: String?,
    eyebrow: String,
    title: String,
    subtitle: String,
    progressFraction: Float,
    modifier: Modifier = Modifier,
    onClick: (() -> Unit)? = null,
    action: @Composable () -> Unit,
) {
    val tokens = MaterialTheme.nuvio
    Surface(
        modifier = modifier,
        shape = tokens.shapes.card,
        color = tokens.colors.surfacePopover,
        tonalElevation = tokens.elevation.playerControls,
        shadowElevation = tokens.elevation.modal,
    ) {
        Column(
            modifier = Modifier
                .then(if (onClick != null) Modifier.clickable(role = Role.Button, onClick = onClick) else Modifier)
                .padding(tokens.spacing.cardPaddingCompact),
            verticalArrangement = Arrangement.spacedBy(tokens.spacing.listGap),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = NuvioTokens.Space.s2),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(tokens.spacing.listGap),
            ) {
                Box(
                    modifier = Modifier
                        .size(width = NuvioTokens.Space.s56 - NuvioTokens.Space.s2, height = NuvioTokens.Space.s80 - NuvioTokens.Space.s2)
                        .clip(tokens.shapes.compactCard)
                        .background(tokens.colors.surfaceCard),
                    contentAlignment = Alignment.Center,
                ) {
                    if (imageUrl != null) {
                        AsyncImage(
                            model = imageUrl,
                            contentDescription = null,
                            modifier = Modifier.matchParentSize(),
                            contentScale = ContentScale.Crop,
                        )
                    }
                }

                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = eyebrow,
                        style = MaterialTheme.typography.labelSmall,
                        color = tokens.colors.textMuted,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = title,
                        style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.SemiBold),
                        color = tokens.colors.textPrimary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = subtitle,
                        style = MaterialTheme.typography.bodySmall,
                        color = tokens.colors.textMuted,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }

                action()
            }

            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(tokens.shapes.chip)
                    .background(tokens.colors.playerTimelineTrack)
                    .height(NuvioTokens.Space.s8)
                    .padding(tokens.borders.thin),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth(progressFraction.coerceIn(0f, 1f))
                        .height(NuvioTokens.Space.s6)
                        .clip(tokens.shapes.chip),
                ) {
                    Box(
                        modifier = Modifier
                            .matchParentSize()
                            .background(tokens.colors.playerTimelineFill),
                    )
                }
            }
        }
    }
}

@Composable
internal fun NuvioPromptCardButton(
    icon: ImageVector,
    contentDescription: String,
    isLoading: Boolean = false,
    onClick: () -> Unit,
) {
    val tokens = MaterialTheme.nuvio
    FilledIconButton(
        onClick = onClick,
        modifier = Modifier.size(NuvioTokens.Space.s40 + NuvioTokens.Space.s2),
        shape = tokens.shapes.avatar,
    ) {
        if (isLoading) {
            CircularProgressIndicator(
                modifier = Modifier.size(tokens.icons.md),
                color = LocalContentColor.current,
                strokeWidth = 2.dp,
            )
        } else {
            Icon(imageVector = icon, contentDescription = contentDescription, modifier = Modifier.size(tokens.icons.md))
        }
    }
}
