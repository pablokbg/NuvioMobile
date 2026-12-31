package com.nuvio.app.features.player.cast

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.graphics.toArgb
import com.nuvio.app.features.player.PlayerSettingsRepository
import com.nuvio.app.features.player.PlayerSettingsUiState
import com.nuvio.app.features.player.SubtitleStyleState
import com.nuvio.app.features.player.sanitizePlaybackHeaders
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json

/**
 * Bridge to the Swift Google Cast implementation. Swift implements [NuvioCastBridge] (backed by the
 * google-cast-sdk) and registers a factory at app startup, mirroring
 * [com.nuvio.app.features.player.NuvioPlayerBridge].
 *
 * Collections are exposed via count/index accessors (like the player bridge) to keep the Kotlin↔Swift
 * surface free of complex generic marshalling. The Swift side pushes change notifications through
 * [CastBridgeListener]; the Kotlin controller then re-reads the getters and republishes Compose state.
 */
interface NuvioCastBridge {
    fun setListener(listener: CastBridgeListener?)

    fun startDiscovery()
    fun stopDiscovery()
    fun getDeviceCount(): Int
    fun getDeviceId(at: Int): String
    fun getDeviceName(at: Int): String
    fun getDeviceModel(at: Int): String
    fun getDeviceAddress(at: Int): String

    fun watchReceivers(enabled: Boolean)

    fun connect(deviceId: String)
    fun disconnect()

    /** 0 = Unavailable, 1 = NotConnected, 2 = Connecting, 3 = Connected. */
    fun getConnectionState(): Int
    fun getConnectedDeviceId(): String
    fun getConnectedDeviceName(): String
    fun getConnectedDeviceAddress(): String

    fun loadMedia(
        url: String,
        title: String,
        subtitle: String,
        posterUrl: String,
        contentType: String,
        startPositionMs: Long,
        headersJson: String,
        audioTrackIndex: Int,
        audioLanguage: String,
        subtitleUrl: String,
        subtitleTrackIndex: Int,
        subtitleLanguage: String,
        subtitleDelayMs: Int,
    )

    fun setSubtitleStyle(
        textColor: Int,
        backgroundColor: Int,
        outlineColor: Int,
        fontSizeSp: Int,
        bold: Boolean,
        bottomOffset: Int,
    )

    fun play()
    fun pause()
    fun seekTo(positionMs: Long)

    fun isCasting(): Boolean
    fun getPositionMs(): Long
    fun getDurationMs(): Long
    fun getIsPlaying(): Boolean
    fun getIsBuffering(): Boolean
    fun getReceiverBitsPerSecond(): Long

    fun destroy()
}

/** Swift calls [onCastStateChanged] whenever discovery, session, or remote playback state changes. */
interface CastBridgeListener {
    fun onCastStateChanged()
    fun onCastFailure(code: Int)
}

/** Registry for the cast bridge factory; Swift registers during app startup before Compose starts. */
object NuvioCastBridgeFactory {
    private var factoryRef: NuvioCastBridgeCreator? = null

    fun registerFactory(creator: NuvioCastBridgeCreator) {
        this.factoryRef = creator
    }

    fun create(): NuvioCastBridge? = factoryRef?.createBridge()

    val isRegistered: Boolean get() = factoryRef != null
}

interface NuvioCastBridgeCreator {
    fun createBridge(): NuvioCastBridge
}

/**
 * Separate registry for the DLNA/UPnP bridge. The DLNA Swift implementation conforms to the same
 * [NuvioCastBridge] shape (discovery + AVTransport control map cleanly onto it), so it reuses
 * [NuvioCastBridgeCreator]; only the factory is distinct so Cast and DLNA register independently.
 */
object NuvioDlnaBridgeFactory {
    private var factoryRef: NuvioCastBridgeCreator? = null

    fun registerFactory(creator: NuvioCastBridgeCreator) {
        this.factoryRef = creator
    }

    fun create(): NuvioCastBridge? = factoryRef?.createBridge()

    val isRegistered: Boolean get() = factoryRef != null
}

object NuvioAirPlayBridgeFactory {
    private var factoryRef: NuvioCastBridgeCreator? = null

    fun registerFactory(creator: NuvioCastBridgeCreator) {
        this.factoryRef = creator
    }

    fun create(): NuvioCastBridge? = factoryRef?.createBridge()
}

private fun encodeCastHeaders(headers: Map<String, String>): String {
    val sanitized = sanitizePlaybackHeaders(headers)
    if (sanitized.isEmpty()) return ""
    return runCatching { Json.encodeToString(sanitized) }.getOrDefault("")
}

private class IosCastController(
    private val bridge: NuvioCastBridge,
) : CastController {

    override var currentRequest by mutableStateOf<CastMediaRequest?>(null)
        private set

    private val failureFlow = MutableSharedFlow<CastFailure>(extraBufferCapacity = 4)
    override val failures: Flow<CastFailure> = failureFlow

    override var connectionState by mutableStateOf(mapState(bridge.getConnectionState()))
        private set

    private val deviceList = mutableStateListOf<CastDevice>()
    override val devices: List<CastDevice> get() = deviceList

    override var connectedDeviceName by mutableStateOf<String?>(null)
        private set

    private var connectedDeviceId by mutableStateOf<String?>(null)

    val connectedAddress: String? get() = bridge.getConnectedDeviceAddress().ifBlank { null }

    override var isCasting by mutableStateOf(false)
        private set

    override var playbackSnapshot by mutableStateOf(CastPlaybackSnapshot())
        private set

    private val listener = object : CastBridgeListener {
        override fun onCastStateChanged() = sync()
        override fun onCastFailure(code: Int) {
            failureFlow.tryEmit(CastFailure.fromCode(code))
        }
    }

    init {
        bridge.setListener(listener)
        sync()
    }

    override fun isConnectedTo(device: CastDevice): Boolean = device.id == connectedDeviceId

    override fun isPlayingContent(contentId: String): Boolean = isCasting && currentRequest?.contentId == contentId

    override fun isPlayingSource(contentId: String, sourceKey: String): Boolean =
        isPlayingContent(contentId) && currentRequest?.sourceKey == sourceKey

    override val receiverBitsPerSecond: Long
        get() = bridge.getReceiverBitsPerSecond()

    override fun watchReceivers(enabled: Boolean) = bridge.watchReceivers(enabled)

    override fun startDiscovery() {
        bridge.startDiscovery()
        refreshDevices()
    }

    override fun stopDiscovery() {
        bridge.stopDiscovery()
    }

    override fun connect(device: CastDevice) {
        bridge.connect(device.id)
    }

    override fun disconnect() {
        bridge.disconnect()
    }

    override fun loadMedia(request: CastMediaRequest) {
        currentRequest = request
        playbackSnapshot = CastPlaybackSnapshot(isBuffering = true, positionMs = request.startPositionMs)
        bridge.loadMedia(
            url = request.url,
            title = request.title,
            subtitle = request.subtitle ?: "",
            posterUrl = request.posterUrl ?: "",
            contentType = request.contentType ?: guessCastContentType(request.url),
            startPositionMs = request.startPositionMs,
            headersJson = encodeCastHeaders(request.headers),
            audioTrackIndex = request.audioTrackIndex,
            audioLanguage = request.audioLanguage.orEmpty(),
            subtitleUrl = request.subtitles?.url.orEmpty(),
            subtitleTrackIndex = request.subtitles?.trackIndex?.takeUnless { request.isAlternateSource } ?: -1,
            subtitleLanguage = request.subtitles?.language.orEmpty(),
            subtitleDelayMs = request.subtitles?.delayMs ?: 0,
        )
    }

    fun setSubtitleStyle(style: SubtitleStyleState) = bridge.setSubtitleStyle(
        textColor = style.textColor.toArgb(),
        backgroundColor = style.backgroundColor.toArgb(),
        outlineColor = if (style.outlineEnabled) style.outlineColor.toArgb() else 0,
        fontSizeSp = style.fontSizeSp,
        bold = style.bold,
        bottomOffset = style.bottomOffset,
    )

    override fun play() = bridge.play()
    override fun pause() = bridge.pause()
    override fun seekTo(positionMs: Long) = bridge.seekTo(positionMs)

    private fun sync() {
        connectionState = mapState(bridge.getConnectionState())
        connectedDeviceId = bridge.getConnectedDeviceId().ifBlank { null }
        connectedDeviceName = bridge.getConnectedDeviceName().ifBlank { null }
        isCasting = bridge.isCasting()
        playbackSnapshot = CastPlaybackSnapshot(
            isPlaying = bridge.getIsPlaying(),
            isBuffering = bridge.getIsBuffering(),
            positionMs = bridge.getPositionMs(),
            durationMs = bridge.getDurationMs(),
        )
        refreshDevices()
    }

    private fun refreshDevices() {
        deviceList.clear()
        val count = bridge.getDeviceCount()
        for (i in 0 until count) {
            deviceList.add(
                CastDevice(
                    id = bridge.getDeviceId(i),
                    name = bridge.getDeviceName(i),
                    modelName = bridge.getDeviceModel(i).ifBlank { null },
                    opensSystemPicker = bridge.getDeviceId(i).startsWith(AIRPLAY_ID_PREFIX),
                    address = bridge.getDeviceAddress(i).ifBlank { null },
                ),
            )
        }
    }

    private companion object {
        fun mapState(raw: Int): CastConnectionState = when (raw) {
            0 -> CastConnectionState.Unavailable
            2 -> CastConnectionState.Connecting
            3 -> CastConnectionState.Connected
            else -> CastConnectionState.NotConnected
        }
    }
}

/** Device ids are namespaced so the combined controller can route control calls by backend. */
private const val DLNA_ID_PREFIX = "dlna::"
private const val AIRPLAY_ID_PREFIX = "airplay::"
private const val STYLE_DEBOUNCE_MS = 900L
private const val OTHER_PROTOCOL_TIMEOUT_MS = 12_000L

private class CombinedIosCastController(
    private val cast: IosCastController?,
    private val dlna: IosCastController?,
    private val airPlay: IosCastController?,
) : CastController {

    private val backends = listOfNotNull(airPlay, dlna, cast)

    private val active: IosCastController?
        get() = backends.firstOrNull { it.isCasting }
            ?: backends.firstOrNull { it.connectionState == CastConnectionState.Connected }

    override val connectionState: CastConnectionState
        get() {
            val states = backends.map { it.connectionState }
            return listOf(
                CastConnectionState.Connected,
                CastConnectionState.Connecting,
                CastConnectionState.NotConnected,
            ).firstOrNull { it in states } ?: CastConnectionState.Unavailable
        }

    override val devices: List<CastDevice>
        get() = backends.flatMap { it.devices }

    override val connectedDeviceName: String?
        get() = active?.connectedDeviceName

    override val isCasting: Boolean
        get() = backends.any { it.isCasting }

    override val playbackSnapshot: CastPlaybackSnapshot
        get() = active?.takeIf { it.isCasting }?.playbackSnapshot ?: CastPlaybackSnapshot()

    override val currentRequest: CastMediaRequest?
        get() = active?.currentRequest

    override val receiverBitsPerSecond: Long
        get() = active?.receiverBitsPerSecond ?: 0L

    override val failures: Flow<CastFailure> = backends.map { it.failures }.merge()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    init {
        scope.launch { followSubtitleStyle() }
    }

    private suspend fun followSubtitleStyle() {
        combine(
            PlayerSettingsRepository.uiState,
            snapshotFlow { currentRequest?.subtitles?.usesAssStyle == true },
            ::subtitleStyle,
        )
            .distinctUntilChanged()
            .collectLatest { style ->
                if (isCasting) delay(STYLE_DEBOUNCE_MS)
                backends.forEach { it.setSubtitleStyle(style) }
            }
    }

    override val switchesSubtitlesInPlace: Boolean
        get() = cast != null && active === cast

    override fun isConnectedTo(device: CastDevice): Boolean = active?.isConnectedTo(device) == true

    override fun isPlayingContent(contentId: String): Boolean = active?.isPlayingContent(contentId) == true

    override fun isPlayingSource(contentId: String, sourceKey: String): Boolean =
        active?.isPlayingSource(contentId, sourceKey) == true

    override fun watchReceivers(enabled: Boolean) = backends.forEach { it.watchReceivers(enabled) }

    override fun startDiscovery() = backends.forEach { it.startDiscovery() }

    override fun stopDiscovery() = backends.forEach { it.stopDiscovery() }

    override fun connect(device: CastDevice) {
        val target = when {
            device.id.startsWith(AIRPLAY_ID_PREFIX) -> airPlay
            device.id.startsWith(DLNA_ID_PREFIX) -> dlna
            else -> cast
        }
        backends.filter { it !== target && it.connectionState in setOf(CastConnectionState.Connected, CastConnectionState.Connecting) }
            .forEach { it.disconnect() }
        target?.connect(device)
    }

    override suspend fun moveToOtherProtocol(): Boolean {
        val address = cast?.takeIf { it === active }?.connectedAddress ?: return false
        val target = dlna ?: return false
        target.startDiscovery()
        try {
            val device = withTimeoutOrNull(OTHER_PROTOCOL_TIMEOUT_MS) {
                snapshotFlow { target.devices.atAddress(address) }.filterNotNull().first()
            }
            if (device == null || cast.connectedAddress != address) return false
            connect(device)
            return true
        } finally {
            target.stopDiscovery()
        }
    }

    override fun disconnect() = backends.forEach { it.disconnect() }

    override fun loadMedia(request: CastMediaRequest) {
        val target = active ?: return
        target.setSubtitleStyle(
            subtitleStyle(PlayerSettingsRepository.uiState.value, request.subtitles?.usesAssStyle == true),
        )
        target.loadMedia(request)
    }

    private fun subtitleStyle(settings: PlayerSettingsUiState, usesAssStyle: Boolean): SubtitleStyleState =
        if (usesAssStyle) settings.assSubtitleStyle else settings.subtitleStyle

    override fun play() {
        active?.play()
    }

    override fun pause() {
        active?.pause()
    }

    override fun seekTo(positionMs: Long) {
        active?.seekTo(positionMs)
    }
}

private val sharedCastController: CastController? by lazy {
    val cast = NuvioCastBridgeFactory.create()?.let(::IosCastController)
    val dlna = NuvioDlnaBridgeFactory.create()?.let(::IosCastController)
    val airPlay = NuvioAirPlayBridgeFactory.create()?.let(::IosCastController)
    if (cast == null && dlna == null && airPlay == null) null else CombinedIosCastController(cast, dlna, airPlay)
}

@Composable
actual fun rememberCastController(): CastController? = sharedCastController

@Composable
internal actual fun rememberSharedCastController(): CastController? = sharedCastController
