package app.melo.music.host

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import app.melo.music.BuildConfig
import app.melo.music.audio.BreezeAudioEngine
import app.melo.music.audio.FxSettings
import app.melo.music.audio.Spatial
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedReader
import java.io.File
import java.util.Locale
import java.util.concurrent.Executors

/** Method channels between the shared Dart app and Android. All handlers run on the main thread. */
class HostBridge(private val app: Context, private val engine: FlutterEngine) : MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private val messenger = engine.dartExecutor.binaryMessenger
    private val host = MethodChannel(messenger, "app.melo.music/host").also { it.setMethodCallHandler(this) }
    private val audio = MethodChannel(messenger, "app.melo.music/audio").also { it.setMethodCallHandler(::onAudio) }
    private var sink: EventChannel.EventSink? = null
    private var player: BreezeAudioEngine? = null
    private var clip: ClipPlayer? = null
    private val covers = mutableMapOf<Long, CoverPlayer>()
    private var ready = false
    private var drain: ((Boolean) -> Unit)? = null

    /** The visible activity, for pickers and permission prompts. */
    var screen: Screen? = null

    interface Screen {
        fun request(call: MethodCall, result: MethodChannel.Result)
        fun moveToBack()
        fun splash(theme: String)
    }

    private val connectivity = app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) = changed()
        override fun onLost(network: Network) = changed()
        private fun changed() { main.post { if (ready) host.invokeMethod("network", network()) } }
    }

    init {
        EventChannel(messenger, "app.melo.music/audio-events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) { sink = events }
            override fun onCancel(arguments: Any?) { sink = null }
        })
        connectivity.registerDefaultNetworkCallback(networkCallback)
    }

    fun dispose() {
        ready = false
        PlaybackHub.commands = null
        Updates.onChange = null
        connectivity.unregisterNetworkCallback(networkCallback)
        player?.release()
        player = null
        clip?.close()
        clip = null
        covers.values.forEach(CoverPlayer::close)
        covers.clear()
        host.setMethodCallHandler(null)
        audio.setMethodCallHandler(null)
        drain?.also { drain = null }?.invoke(true)
        io.shutdown()
    }

    /** Stops the sound at once and answers when Dart has saved everything. */
    fun close(done: () -> Unit) {
        player?.pause(false)
        if (!ready) return done()
        host.invokeMethod("close", null, object : MethodChannel.Result {
            override fun success(result: Any?) = done()
            override fun error(code: String, message: String?, details: Any?) = done()
            override fun notImplemented() = done()
        })
    }

    // ---- Downloads: WorkManager asks Dart to drain its queue ----
    fun drainDownloads(done: (Boolean) -> Unit) {
        drain?.invoke(true)
        drain = done
        if (ready) requestDrain()
    }

    private fun requestDrain() {
        host.invokeMethod("downloads.drain", null, object : MethodChannel.Result {
            override fun success(result: Any?) = finish(result == true)
            override fun error(code: String, message: String?, details: Any?) = finish(true)
            override fun notImplemented() = finish(true)
            private fun finish(pending: Boolean) { drain?.also { drain = null }?.invoke(pending) }
        })
    }

    fun pauseDownloads() { if (ready) host.invokeMethod("downloads.pause", null) }

    fun link(url: String) { if (ready) host.invokeMethod("link", url) else pendingLink = url }
    private var pendingLink: String? = null

    // ---- Audio ----
    private fun engine() = player ?: BreezeAudioEngine(app) { event -> sink?.success(event) }.also {
        player = it
        it.onInterrupt = { action -> host.invokeMethod("interrupt", action) }
    }

    private fun onAudio(call: MethodCall, result: MethodChannel.Result) {
        val e = engine()
        when (call.method) {
            "open" -> {
                val headers = (call.argument<Map<String, String>>("headers") ?: emptyMap())
                e.open(
                    call.argument<String>("url")!!, headers, call.argument("cacheKey"), call.argument<Int>("generation")!!,
                    call.argument<Number>("crossfadeMs")!!.toLong(), call.argument<Boolean>("live") == true, call.argument("mimeType"),
                    result::success,
                )
                return
            }
            "next" -> e.next(
                call.argument("url"), call.argument<Map<String, String>>("headers") ?: emptyMap(),
                call.argument("cacheKey"), call.argument<Int>("generation")!!,
            )
            "stats" -> return result.success(e.stats())
            "play" -> return result.success(e.play())
            "pause" -> e.pause(call.argument<Boolean>("interrupted") == true)
            "seek" -> e.seek(call.argument<Number>("ms")!!.toLong())
            "stop" -> e.stop()
            "volume" -> e.setVolume(call.argument<Double>("value")!!.toFloat())
            "speed" -> e.setSpeed(call.argument<Double>("value")!!.toFloat())
            "fx" -> e.setFx(
                FxSettings(
                    call.argument<List<Int>>("bands")!!, call.argument<Boolean>("enabled")!!, call.argument<Int>("bass")!!,
                    Spatial.of(call.argument("spatial")), call.argument<Boolean>("normalize")!!,
                ),
            )
            "clip" -> {
                clip?.close()
                clip = ClipPlayer(call.argument<ByteArray>("sound")!!, call.argument<Double>("volume")!!.toFloat()) { result.success(null) }
                return
            }
            "clipStop" -> { clip?.close(); clip = null }
            "outputs" -> return result.success(e.outputNames())
            "output" -> e.selectOutput(call.argument("name"))
            "watchOutput" -> e.watchOutput()
            "cache" -> {
                BreezeAudioEngine.cacheEnabled = call.argument<Boolean>("enabled") == true
                if (!BreezeAudioEngine.cacheEnabled) clearCache()
            }
            "cacheSize" -> return io.execute {
                val bytes = runCatching { BreezeAudioEngine.cache(app).cacheSpace }.getOrDefault(0L)
                main.post { result.success(bytes) }
            }
            "cacheClear" -> return io.execute {
                clearCacheNow()
                main.post { result.success(null) }
            }
            "dispose" -> { e.release(); player = null }
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    private fun clearCache() = io.execute(::clearCacheNow)

    private fun clearCacheNow() {
        val cache = BreezeAudioEngine.cache(app)
        cache.keys.toList().forEach(cache::removeResource)
    }

    // ---- Host ----
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "ready" -> {
                ready = true
                if (call.argument<Boolean>("controls") == true) {
                    PlaybackHub.commands = { name, args -> host.invokeMethod("command", mapOf("name" to name, "args" to args)) }
                    Updates.onChange = { main.post { if (ready) host.invokeMethod("update", Updates.state(app)) } }
                }
                result.success(status())
                pendingLink?.let { pendingLink = null; link(it) }
                if (drain != null) requestDrain()
            }
            "status" -> result.success(status())
            "oldApp.present" -> result.success(OldApp.present(app))
            "oldApp.read" -> OldApp.read(app, result::success)
            "oldApp.done" -> background(result) { OldApp.done(app) }
            "publish" -> {
                val s = Snapshot.of(call.arguments as Map<*, *>, SystemClock.elapsedRealtime())
                PlaybackHub.publish(s)
                if (s.hasTrack && s.intent) PlaybackService.ensure(app)
                if (PlaybackService.running) HomeWidgets.onSnapshot(app, s)
                result.success(null)
            }
            "language" -> {
                BreezeLocale.save(app, call.arguments as String)
                HomeWidgets.refresh(app)
                result.success(null)
            }
            "sleep" -> { SleepTimer.schedule(app, (call.arguments as Number).toLong()); result.success(null) }
            "lockScreenPlayer" -> {
                app.getSharedPreferences("breeze-host", Context.MODE_PRIVATE).edit().putBoolean("lockScreenPlayer", call.arguments == true).apply()
                if (call.arguments != true) LockScreenPlayerActivity.dismiss()
                result.success(null)
            }
            "previewLockScreen" -> {
                if (!Television.of(app)) app.startActivity(Intent(app, LockScreenPlayerActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                result.success(null)
            }
            "openSettings" -> { openSettings(call.arguments as String); result.success(null) }
            "openExternal" -> {
                val uri = Uri.parse(call.arguments as String)
                if (uri.scheme == "https") app.startActivity(Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                result.success(null)
            }
            "network" -> result.success(network())
            "cover.open" -> openCover(File(call.arguments as String), result)
            "cover.play" -> {
                covers[call.argument<Number>("id")?.toLong()]?.play(call.argument<Boolean>("on") == true)
                result.success(null)
            }
            "cover.close" -> { covers.remove((call.arguments as Number).toLong())?.close(); result.success(null) }
            "downloads.schedule" -> {
                DownloadWorker.schedule(app, call.argument<Boolean>("wifiOnly") == true, call.argument<Boolean>("restart") == true)
                result.success(null)
            }
            "downloads.cancel" -> { DownloadWorker.cancel(app); result.success(null) }
            "downloads.progress" -> { DownloadWorker.progress(call.argument("title") ?: "", call.argument<Int>("percent") ?: -1); result.success(null) }
            "logs" -> background(result) { logs() }
            "backupPdf" -> background(result) { BackupSheet.pdf(call.arguments<List<String>>()!!) }
            "update.state" -> result.success(Updates.state(app))
            "update.start" -> background(result) {
                Updates.start(app, UpdateAsset(
                    call.argument<String>("version")!!, call.argument<Int>("code")!!, call.argument<String>("url")!!,
                    call.argument<String>("sha256")!!, call.argument<Number>("size")!!.toLong(),
                ))
            }
            "update.cancel" -> background(result) { Updates.cancel(app) }
            "update.install" -> background(result) { Updates.install(app) }
            "alexa.keep" -> { AlexaService.keep(app, call.arguments == true); result.success(null) }
            "alexa.status" -> background(result) { AlexaService.status(app) }
            "alexa.settings" -> { AlexaService.openSettings(app, call.arguments as String); result.success(null) }
            "theme" -> { screen?.splash(call.arguments as String); result.success(null) }
            "moveToBack" -> { screen?.moveToBack(); result.success(null) }
            // These need a visible activity.
            "scanQr", "openDocument", "saveDocument", "pickImage", "shareText", "shareImage", "requestNotifications", "authenticate" ->
                screen?.request(call, result) ?: result.error("no_activity", "Open Breeze first.", null)
            else -> result.notImplemented()
        }
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) = io.execute {
        val value = runCatching(work)
        main.post { value.fold({ result.success(it.takeIf { v -> v != Unit }) }) { result.error("failed", it.message, null) } }
    }

    /** Answers with the texture once there is a picture on it, or null when the clip cannot be played. */
    private fun openCover(file: File, result: MethodChannel.Result) {
        if (!CoverPlayer.allowed(file, app.dataDir)) return result.success(null)
        val texture = engine.renderer.createSurfaceProducer()
        val id = texture.id()
        covers[id] = CoverPlayer(app, texture, file) { ok ->
            if (!ok) main.post { covers.remove(id)?.close() }
            result.success(if (ok) id else null)
        }
    }

    private fun status() = mapOf(
        "version" to BuildConfig.VERSION_NAME, "versionCode" to BuildConfig.VERSION_CODE, "package" to BuildConfig.APPLICATION_ID, "beta" to BuildConfig.BETA,
        "sdk" to Build.VERSION.SDK_INT, "tv" to Television.of(app),
        "device" to "${Build.MANUFACTURER} ${Build.MODEL}".trim() + " · Android ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT})",
        "deviceName" to "${Build.MANUFACTURER.replaceFirstChar { it.titlecase(Locale.ROOT) }} ${Build.MODEL}".trim(),
        "country" to app.resources.configuration.locales[0].country,
        "overlay" to Settings.canDrawOverlays(app),
        "lockScreenPlayer" to PlaybackService.lockScreenEnabled(app),
        "canInstall" to app.packageManager.canRequestPackageInstalls(),
    )

    private fun network(): Map<String, Any> {
        val caps = connectivity.activeNetwork?.let(connectivity::getNetworkCapabilities)
        return mapOf(
            "connected" to (caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true),
            "metered" to (caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) != true),
        )
    }

    private fun openSettings(which: String) {
        val uri = Uri.parse("package:${app.packageName}")
        val intent = when (which) {
            "overlay" -> Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, uri)
            "install" -> Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, uri)
            else -> Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, uri)
        }
        app.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** This process's own recent log lines; warnings and errors only outside Breeze's tags. Dart redacts them. */
    private fun logs(): String {
        val command = listOf(
            "logcat", "-d", "-v", "threadtime", "-t", "3000", "--pid", android.os.Process.myPid().toString(),
            "BreezePlayback:V", "BreezeDownloads:V", "flutter:V", "*:W",
        )
        val process = ProcessBuilder(command).redirectErrorStream(true).start()
        return process.inputStream.bufferedReader().use(BufferedReader::readText).takeLast(240_000)
    }
}
