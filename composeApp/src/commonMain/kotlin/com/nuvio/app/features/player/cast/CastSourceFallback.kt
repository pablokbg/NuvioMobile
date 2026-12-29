package com.nuvio.app.features.player.cast

import com.nuvio.app.features.streams.StreamItem

private const val FULL_HD_HEIGHT = 1080
private const val LIGHT_BITS_PER_SECOND = 25_000_000L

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

internal data class CastSourceLimits(
    val aboveFullHdBytes: Long? = null,
    val aboveFullHdTargetBytes: Long? = null,
    val maxBytes: Long? = null,
    val targetBytes: Long? = null,
)

internal fun castSourceLimits(
    failedHeight: Int?,
    failedBytes: Long?,
    receiverBitsPerSecond: Long,
    durationMs: Long,
    isTooSlow: Boolean,
    allowsAboveFullHd: Boolean,
): CastSourceLimits {
    val lighterBytes = failedBytes?.let { it * 6 / 10 }
    val measuredBytes = castTargetSizeBytes(receiverBitsPerSecond, durationMs)
    val lightBytes = castTargetSizeBytes(LIGHT_BITS_PER_SECOND, durationMs)
    val isAboveFullHd = (failedHeight ?: 0) > FULL_HD_HEIGHT
    return CastSourceLimits(
        aboveFullHdBytes = if (allowsAboveFullHd && isAboveFullHd) {
            listOfNotNull(failedBytes?.let { it * 9 / 10 }, measuredBytes).minOrNull()
        } else {
            null
        },
        aboveFullHdTargetBytes = lighterBytes,
        maxBytes = lighterBytes.takeIf { isTooSlow },
        targetBytes = listOfNotNull(measuredBytes, lightBytes).minOrNull(),
    )
}

internal val StreamItem.isAboveFullHd: Boolean get() = (castVideoHeight ?: 0) > FULL_HD_HEIGHT

private fun CastSourceLimits.accepts(stream: StreamItem): Boolean {
    val size = stream.castSizeBytes
    if (stream.isAboveFullHd) return aboveFullHdBytes != null && size != null && size <= aboveFullHdBytes
    return maxBytes == null || (size ?: 0L) <= maxBytes
}

internal val StreamItem.canBeCast: Boolean
    get() = !needsServerPreparation && !isUsenet &&
        (playableDirectUrl != null || isDirectDebridStream || isCachedDebridTorrentStream)

internal fun nextCastSource(
    streams: List<StreamItem>,
    isTried: (StreamItem) -> Boolean,
    failedAddonId: String?,
    limits: CastSourceLimits = CastSourceLimits(),
): StreamItem? = streams
    .filter { it.canBeCast && !isTried(it) && limits.accepts(it) }
    .minWithOrNull(
        compareBy(
            { stream -> if (stream.isAboveFullHd) 0 else 1 },
            { stream ->
                val size = stream.castSizeBytes ?: 0L
                val target = if (stream.isAboveFullHd) limits.aboveFullHdTargetBytes else limits.targetBytes
                if (target == null || size <= target) 0L else size
            },
            { stream ->
                when (stream.castVideoHeight) {
                    2160, FULL_HD_HEIGHT -> 0
                    1440, 720 -> 1
                    null -> 3
                    else -> 2
                }
            },
            { stream -> if (stream.addonId == failedAddonId) 0 else 1 },
        ),
    )
