package com.nuvio.app.features.player.cast

import com.nuvio.app.features.streams.StreamItem

private const val MAX_FALLBACK_HEIGHT = 1080

private val heightPatterns = listOf(
    2160 to Regex("""(?<![a-z0-9])(?:2160p?|4k|uhd|3840\s?x\s?\d{3,4})(?![a-z0-9])"""),
    1440 to Regex("""(?<![a-z0-9])(?:1440p|2k|qhd)(?![a-z0-9])"""),
    1080 to Regex("""(?<![a-z0-9])(?:1080[pi]?|fhd|full\s?hd|1920\s?x\s?\d{3,4})(?![a-z0-9])"""),
    720 to Regex("""(?<![a-z0-9])(?:720p?|1280\s?x\s?\d{3,4})(?![a-z0-9])"""),
    480 to Regex("""(?<![a-z0-9])(?:576p|480p|360p|sd)(?![a-z0-9])"""),
)

internal val StreamItem.castVideoHeight: Int?
    get() {
        val labels = listOfNotNull(
            clientResolve?.stream?.raw?.parsed?.resolution,
            name,
            behaviorHints.filename,
            title,
            description,
        )
        return labels.firstNotNullOfOrNull { label ->
            val text = label.lowercase()
            heightPatterns.firstOrNull { (_, pattern) -> pattern.containsMatchIn(text) }?.first
        }
    }

private val sizePattern = Regex("""(?<![\d.,])(\d{1,4}(?:[.,]\d{1,3})?)\s?(gi?b|mi?b)(?![a-z/])""")

internal val StreamItem.castSizeBytes: Long?
    get() = behaviorHints.videoSize ?: listOfNotNull(name, title, description).firstNotNullOfOrNull { label ->
        sizePattern.find(label.lowercase())?.let { match ->
            val unit = if (match.groupValues[2].startsWith("g")) 1_000_000_000L else 1_000_000L
            match.groupValues[1].replace(',', '.').toDoubleOrNull()?.let { (it * unit).toLong() }
        }
    }

internal fun castTargetSizeBytes(bitsPerSecond: Long, durationMs: Long): Long? =
    if (bitsPerSecond > 0L && durationMs > 0L) bitsPerSecond / 8 * (durationMs / 1000) * 7 / 10 else null

internal val StreamItem.canBeCast: Boolean
    get() = !needsServerPreparation && !isUsenet &&
        (playableDirectUrl != null || isDirectDebridStream || isCachedDebridTorrentStream)

internal fun nextCastSource(
    streams: List<StreamItem>,
    isTried: (StreamItem) -> Boolean,
    failedAddonId: String?,
    maxSizeBytes: Long? = null,
    targetSizeBytes: Long? = null,
): StreamItem? = streams
    .filter { stream ->
        stream.canBeCast && !isTried(stream) && (stream.castVideoHeight ?: 0) <= MAX_FALLBACK_HEIGHT &&
            (maxSizeBytes == null || (stream.castSizeBytes ?: 0L) <= maxSizeBytes)
    }
    .minWithOrNull(
        compareBy(
            { stream ->
                val size = stream.castSizeBytes ?: 0L
                if (targetSizeBytes == null || size <= targetSizeBytes) 0L else size
            },
            { stream ->
                when (stream.castVideoHeight) {
                    1080 -> 0
                    720 -> 1
                    null -> 3
                    else -> 2
                }
            },
            { stream -> if (stream.addonId == failedAddonId) 0 else 1 },
        ),
    )
