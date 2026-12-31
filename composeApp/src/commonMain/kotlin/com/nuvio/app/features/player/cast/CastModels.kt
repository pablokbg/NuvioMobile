package com.nuvio.app.features.player.cast

/** A discoverable cast receiver (e.g. a Chromecast or Cast-enabled TV). */
data class CastDevice(
    val id: String,
    val name: String,
    val modelName: String? = null,
    val opensSystemPicker: Boolean = false,
    val address: String? = null,
)

internal fun List<CastDevice>.atAddress(address: String?): CastDevice? =
    if (address.isNullOrBlank()) null else firstOrNull { it.address == address }

enum class CastFailure(val code: Int) {
    Connection(1),
    Unsupported(2),
    Playback(3),
    NoVideo(4),
    SourceRejected(5),
    Subtitles(6),
    SourceTooSlow(7),
    ;

    companion object {
        fun fromCode(code: Int): CastFailure = entries.firstOrNull { it.code == code } ?: Playback
    }
}

/** Lifecycle of the connection to a cast receiver. */
enum class CastConnectionState {
    /** Casting is not supported on this platform/build, or no receivers are reachable. */
    Unavailable,

    /** Casting is supported and receivers may be available, but none is connected. */
    NotConnected,

    /** A connection to a receiver is being established. */
    Connecting,

    /** Connected to a receiver and ready to load/control media. */
    Connected,
}

/**
 * Everything a receiver needs to start playing a stream.
 *
 * Receivers fetch [url] themselves, so they can't natively send [headers]. On Android the cast
 * controller works around this by routing header-authenticated streams through a local proxy that
 * re-fetches the stream with the headers (see CastProxyServer), so [headers]-protected streams play
 * on both Chromecast and DLNA. On platforms without that proxy, [headers] are best-effort and only
 * streams whose authorization lives in the URL (debrid/tokenized links) are guaranteed to play.
 */
data class CastMediaRequest(
    val url: String,
    val title: String,
    val subtitle: String? = null,
    val posterUrl: String? = null,
    /** MIME type, e.g. "video/mp4", "application/x-mpegURL" (HLS), "application/dash+xml" (DASH). */
    val contentType: String? = null,
    val headers: Map<String, String> = emptyMap(),
    val startPositionMs: Long = 0L,
    val audioTrackIndex: Int = -1,
    val audioLanguage: String? = null,
    val contentId: String? = null,
    val sourceKey: String? = null,
    val subtitles: CastSubtitles? = null,
    val isAlternateSource: Boolean = false,
    val seasonNumber: Int? = null,
    val episodeNumber: Int? = null,
    val episodeTitle: String? = null,
)

data class CastSubtitles(
    val url: String? = null,
    val trackIndex: Int = -1,
    val language: String? = null,
    val delayMs: Int = 0,
    val usesAssStyle: Boolean = false,
)

/** Snapshot of remote playback on the connected receiver, mirrored back to the local UI. */
data class CastPlaybackSnapshot(
    val isPlaying: Boolean = false,
    val isBuffering: Boolean = false,
    val positionMs: Long = 0L,
    val durationMs: Long = 0L,
)

/**
 * Guess a Cast-friendly MIME type from a stream URL. The default receiver keys playback off the
 * content type, so getting this right matters more than for local players that sniff the container.
 */
fun guessCastContentType(url: String): String {
    val path = url.substringBefore('?').substringBefore('#').lowercase()
    return when {
        path.endsWith(".m3u8") -> "application/x-mpegURL"
        path.endsWith(".mpd") -> "application/dash+xml"
        path.endsWith(".mkv") -> "video/x-matroska"
        path.endsWith(".webm") -> "video/webm"
        path.endsWith(".mov") -> "video/quicktime"
        path.endsWith(".ts") -> "video/mp2t"
        else -> "video/mp4"
    }
}
