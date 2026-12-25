package app.melo.music.audio

import android.content.Context
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import java.io.File

/**
 * Two ExoPlayers that alternate so a crossfade can overlap tracks. The shared Dart `Player` stays in
 * charge (queue, stream lookup, retries); every event carries the generation Dart passed to [open].
 * Main thread only.
 */
class BreezeAudioEngine(private val context: Context, private val emit: (Map<String, Any?>) -> Unit) : AudioFocus.Listener {
    private inner class Deck : Player.Listener {
        val fx = FxAudioProcessor()
        val next = NextUp()
        var generation = 0
        var loaded = false

        /** A radio station: what it says it plays goes to Dart. */
        var station = false
        var opened: ((String) -> Unit)? = null
        val player: ExoPlayer = ExoPlayer.Builder(context, renderers(fx))
            .setMediaSourceFactory(DefaultMediaSourceFactory(context))
            .setAudioAttributes(MUSIC, /* handleAudioFocus = */ false)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build().also { it.addListener(this) }

        fun live() = loaded && this === active

        override fun onPlaybackStateChanged(state: Int) {
            when (state) {
                Player.STATE_READY -> {
                    finishOpen("ready")
                    if (!live()) return
                    if (player.duration > 0) signal(this, "duration", player.duration)
                    signal(this, "ready")
                }
                Player.STATE_BUFFERING -> if (live() && opened == null) signal(this, "buffering")
                Player.STATE_ENDED -> if (live()) signal(this, "ended")
            }
        }

        override fun onMediaMetadataChanged(metadata: MediaMetadata) {
            if (!station || !live()) return
            val said = listOfNotNull(metadata.artist, metadata.title).map { it.toString().trim() }.filter { it.isNotEmpty() }
            emit(mapOf("generation" to generation, "title" to said.joinToString(" - ")))
        }

        /** The queued track took over without a gap; the finished one leaves the playlist. */
        override fun onMediaItemTransition(item: MediaItem?, reason: Int) {
            val started = next.started(reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO) ?: return
            generation = started
            if (live()) {
                signal(this, "next")
                if (player.duration > 0) signal(this, "duration", player.duration)
            }
            main.post { if (generation == started && player.currentMediaItemIndex > 0) player.removeMediaItems(0, player.currentMediaItemIndex) }
        }

        fun queue(source: MediaSource?, id: Int) {
            if (next.drop()) dropQueued()
            if (source != null && next.queue(id, loaded && opened == null, outgoing != null)) player.addMediaSource(source)
        }

        private fun dropQueued() {
            val from = player.currentMediaItemIndex + 1
            if (from < player.mediaItemCount) player.removeMediaItems(from, player.mediaItemCount)
        }

        override fun onPlayerError(error: PlaybackException) {
            android.util.Log.w(TAG, "player error ${error.errorCodeName}")
            // The queued track could not be opened: this one is over, and Dart looks the next one up again.
            if (next.drop() && live() && opened == null && player.duration - player.currentPosition < 1000) {
                return signal(this, "ended")
            }
            if (opened != null) finishOpen("failed") else if (live()) signal(this, "failed")
        }

        fun finishOpen(result: String) { opened?.also { opened = null }?.invoke(result) }

        fun unload() {
            loaded = false
            station = false
            next.drop()
            finishOpen("cancelled")
            player.playWhenReady = false
            player.stop()
            player.clearMediaItems()
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private val decks = listOf(Deck(), Deck())
    private var active = decks[0]
    private var outgoing: Deck? = null
    private var pendingFadeMs = 0L
    private var volume = 1f
    private var speed = 1f
    private val focus = AudioFocus(context, this)

    /** Interruptions go to Dart, which owns the play intent. */
    var onInterrupt: (String) -> Unit = {}

    val positionMs get() = if (active.loaded) active.player.currentPosition else 0L
    val bufferedMs get() = if (active.loaded) active.player.bufferedPosition else 0L

    private val tick = object : Runnable {
        override fun run() {
            if (active.loaded && active.player.isPlaying) signal(active, "position", active.player.currentPosition)
            main.postDelayed(this, 200)
        }
    }

    private fun signal(deck: Deck, name: String, ms: Long? = null) =
        emit(mapOf("generation" to deck.generation, "signal" to name, "ms" to ms))

    fun open(
        url: String, headers: Map<String, String>, cacheKey: String?, generation: Int, crossfadeMs: Long,
        live: Boolean = false, mimeType: String? = null, done: (String) -> Unit,
    ) {
        cancelFade()
        val overlap = crossfadeMs > 0 && active.loaded && active.player.isPlaying
        if (overlap) {
            outgoing = active
            active = decks.first { it !== active }
            pendingFadeMs = crossfadeMs
        }
        val deck = active
        deck.finishOpen("cancelled")
        deck.next.drop()
        deck.generation = generation
        deck.loaded = true
        deck.station = live
        deck.opened = done
        deck.player.volume = if (overlap) 0f else volume
        deck.player.playbackParameters = PlaybackParameters(speed)
        deck.player.playWhenReady = false
        deck.player.setMediaSource(source(url, headers, cacheKey, mimeType))
        deck.player.prepare()
        // Same cap as desktop: a stalled stream must not hang startup, the Dart watchdog recovers it.
        main.postDelayed({ if (deck.generation == generation) deck.finishOpen("timeout") }, 5000)
    }

    private fun source(url: String, headers: Map<String, String>, cacheKey: String?, mimeType: String? = null) =
        sources(headers, cacheKey != null).createMediaSource(
            MediaItem.Builder().setUri(Uri.parse(url)).setCustomCacheKey(cacheKey).setMimeType(mimeType).build(),
        )

    /** Queues the track that follows the current one without a gap; a null [url] takes it out again. */
    fun next(url: String?, headers: Map<String, String>, cacheKey: String?, generation: Int) =
        active.queue(url?.let { source(it, headers, cacheKey) }, generation)

    /** What ExoPlayer really decodes, for Stats for Nerds. */
    fun stats(): Map<String, Any?> {
        val format = active.player.audioFormat ?: return emptyMap()
        return mapOf(
            "codec" to format.sampleMimeType, "bitrate" to format.bitrate.coerceAtLeast(0),
            "sampleRate" to format.sampleRate.coerceAtLeast(0), "channels" to format.channelCount.coerceAtLeast(0),
        )
    }

    fun play(): Boolean {
        if (!active.loaded) return false
        main.removeCallbacks(idleRelease)
        if (!focus.acquire()) {
            main.post { onInterrupt("pause") }
            return false
        }
        active.player.play()
        main.removeCallbacks(tick); main.post(tick)
        val fade = pendingFadeMs
        pendingFadeMs = 0
        if (fade > 0 && outgoing != null) startFade(fade)
        return true
    }

    /** [interrupted]: this pause echoes a focus loss, so the pending auto-resume must survive it. */
    fun pause(interrupted: Boolean) {
        if (!interrupted) focus.release()
        pendingFadeMs = 0
        cancelFade()
        active.player.pause()
        main.removeCallbacks(tick)
    }

    fun seek(ms: Long) { if (active.loaded) active.player.seekTo(ms) }

    private val idleRelease = Runnable { focus.release() }

    /** Dart also stops between tracks while it looks up the next stream, so focus is only given up after a while. */
    fun stop() {
        pendingFadeMs = 0
        main.removeCallbacks(fade)
        outgoing = null
        main.removeCallbacks(tick)
        decks.forEach { it.unload() }
        active.player.volume = volume
        main.removeCallbacks(idleRelease)
        main.postDelayed(idleRelease, 30_000)
    }

    fun setVolume(value: Float) { volume = value.coerceIn(0f, 1f); if (outgoing == null) active.player.volume = volume }
    fun setSpeed(value: Float) { speed = value.coerceIn(0.5f, 3f); decks.forEach { it.player.playbackParameters = PlaybackParameters(speed) } }
    fun setFx(settings: FxSettings) { decks.forEach { it.fx.settings = settings } }

    private var fadeStart = 0L
    private var fadeLength = 1L
    private val fade = object : Runnable {
        override fun run() {
            val out = outgoing ?: return
            val p = (SystemClock.elapsedRealtime() - fadeStart).toFloat() / fadeLength
            active.player.volume = Crossfade.incoming(p, volume)
            out.player.volume = Crossfade.outgoing(p, volume)
            if (p >= 1f) { outgoing = null; out.unload(); active.player.volume = volume } else main.postDelayed(this, 30)
        }
    }

    private fun startFade(ms: Long) { fadeStart = SystemClock.elapsedRealtime(); fadeLength = ms; main.post(fade) }

    private fun cancelFade() {
        main.removeCallbacks(fade)
        outgoing?.unload()
        outgoing = null
        active.player.volume = volume
    }

    override fun onInterrupted(resumable: Boolean) {
        cancelFade()
        active.player.pause()
        onInterrupt(if (resumable) "interrupted" else "pause")
    }

    override fun onResume() = onInterrupt("resume")

    // ---- Output devices ----
    private fun outputs(): List<AudioDeviceInfo> {
        return audioManager().getDevices(AudioManager.GET_DEVICES_OUTPUTS).filter { it.type in OUTPUT_TYPES }
    }

    fun outputNames(): List<String> = outputs().map { it.productName.toString() }.filter { it.isNotBlank() }.distinct()

    fun selectOutput(name: String?) {
        val device = name?.let { n -> outputs().firstOrNull { it.productName.toString() == n } }
        decks.forEach { it.player.setPreferredAudioDevice(device) }
        preferred = device
        publishOutput()
    }

    private var preferred: AudioDeviceInfo? = null
    private var watching = false
    private val publish = Runnable { emit(mapOf("output" to describe(currentOutput()))) }
    private val deviceWatch = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) = publishOutput()
        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) = publishOutput()
    }

    /** Android moves the sound a moment after it reports a new device. */
    private fun publishOutput() {
        if (!watching) return
        main.removeCallbacks(publish)
        main.postDelayed(publish, 400)
    }

    /** Reports where music plays, now and whenever headphones come or go. */
    fun watchOutput() {
        if (!watching) {
            watching = true
            audioManager().registerAudioDeviceCallback(deviceWatch, main)
        }
        main.removeCallbacks(publish)
        publish.run()
    }

    private fun audioManager() = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    private fun currentOutput(): AudioDeviceInfo? {
        val all = audioManager().getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        preferred?.let { p -> all.firstOrNull { it.id == p.id }?.let { return it } }
        if (Build.VERSION.SDK_INT >= 33) {
            val music = android.media.AudioAttributes.Builder().setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MUSIC).build()
            audioManager().getAudioDevicesForAttributes(music).firstOrNull()?.let { return it }
        }
        return all.filter { it.type in OUTPUT_TYPES }.minByOrNull { ROUTE_ORDER.indexOf(it.type).let { i -> if (i < 0) 99 else i } }
            ?: all.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
    }

    private fun describe(device: AudioDeviceInfo?): Map<String, String>? = device?.let {
        mapOf("name" to it.productName.toString(), "kind" to outputKind(it.type))
    }

    fun release() { audioManager().unregisterAudioDeviceCallback(deviceWatch); main.removeCallbacks(publish); stop(); main.removeCallbacks(idleRelease); focus.release(); decks.forEach { it.player.release() } }

    private fun sources(headers: Map<String, String>, cached: Boolean): DefaultMediaSourceFactory {
        val http = DefaultHttpDataSource.Factory().setConnectTimeoutMs(15_000).setReadTimeoutMs(20_000)
            .setAllowCrossProtocolRedirects(false).setDefaultRequestProperties(headers)
        headers.entries.firstOrNull { it.key.equals("user-agent", true) }?.let { http.setUserAgent(it.value) }
        val upstream = DefaultDataSource.Factory(context, http)
        val factory = if (!cached || !cacheEnabled) upstream else CacheDataSource.Factory()
            .setCache(cache(context)).setUpstreamDataSourceFactory(upstream)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
        return DefaultMediaSourceFactory(context).setDataSourceFactory(factory)
    }

    private fun renderers(fx: FxAudioProcessor) = object : DefaultRenderersFactory(context) {
        override fun buildAudioSink(context: Context, enableFloatOutput: Boolean, enableAudioTrackPlaybackParams: Boolean): AudioSink =
            DefaultAudioSink.Builder(context).setAudioProcessors(arrayOf(fx)).build()
    }

    companion object {
        const val TAG = "BreezePlayback"
        private const val CACHE_BYTES = 512L * 1024 * 1024
        private var cache: SimpleCache? = null

        @Volatile var cacheEnabled = true

        private val MUSIC = AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build()
        private val OUTPUT_TYPES = setOf(
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_HDMI, 26, // BLE headset
        )

        /** Where Android sends music when several are connected. */
        private val ROUTE_ORDER = listOf(
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, 26, AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE,
            AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_HDMI,
        )

        fun outputKind(type: Int) = when (type) {
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, AudioDeviceInfo.TYPE_BUILTIN_EARPIECE, 24 -> "speaker" // 24: speaker, safe volume
            AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_LINE_ANALOG -> "jack"
            else -> "device"
        }

        @Synchronized fun cache(context: Context): SimpleCache = cache ?: SimpleCache(
            File(context.applicationContext.cacheDir, "playback-audio"),
            LeastRecentlyUsedCacheEvictor(CACHE_BYTES), StandaloneDatabaseProvider(context.applicationContext),
        ).also { cache = it }
    }
}
