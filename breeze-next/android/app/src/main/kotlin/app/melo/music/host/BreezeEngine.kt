package app.melo.music.host

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Exactly one Dart isolate runs Breeze at a time. The UI engine outlives the activity, so music and
 * downloads continue in the background, until Breeze is swiped away. After that, or after process
 * death, a UI-less engine finishes downloads, and steps aside as soon as the app is opened.
 */
object BreezeEngine {
    private var ui: FlutterEngine? = null
    private var headless: FlutterEngine? = null
    var bridge: HostBridge? = null
        private set

    private val handler = Handler(Looper.getMainLooper())
    private var closing = false
    private var saved = false
    private val giveUp = Runnable { finishClose() }

    fun main(context: Context): FlutterEngine {
        // Opened again while still closing: that start is a new one.
        if (closing) finishClose()
        ui?.let { return it }
        closeHeadless()
        val app = context.applicationContext
        return FlutterEngine(app).also { ui = it; bridge = HostBridge(app, it) }
    }

    /** Runs Breeze without a screen, for [AlexaService]. An activity opened later joins this engine. */
    fun start(context: Context) {
        val dart = main(context).dartExecutor
        if (!dart.isExecutingDart) dart.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
    }

    /** Breeze was swiped away: silence now, then Dart saves, and nothing of it stays behind. */
    fun close(context: Context) {
        if (ui == null || closing) return
        if (AlexaService.running) {
            // The music ends as always, but an Echo can still ask for a song.
            SleepTimer.schedule(context.applicationContext, 0)
            PlaybackHub.command("pause")
            PlaybackService.stop()
            return
        }
        closing = true
        saved = false
        SleepTimer.schedule(context.applicationContext, 0)
        bridge?.close { saved = true; closeWhenReady() }
        handler.postDelayed(giveUp, 4_000)
    }

    /** The activity lets go of the engine first; [giveUp] covers the one that never does. */
    fun closeWhenReady() { if (closing && saved && bridge?.screen == null) finishClose() }

    private fun finishClose() {
        handler.removeCallbacks(giveUp)
        closing = false
        val engine = ui ?: return
        ui = null
        bridge?.dispose()
        bridge = null
        // Without a track the notification and the widgets have nothing to show.
        PlaybackHub.publish(Snapshot())
        PlaybackService.stop()
        engine.destroy()
    }

    /** The running bridge, or a headless one started for [DownloadWorker]. */
    fun forDownloads(context: Context): HostBridge {
        bridge?.let { return it }
        val app = context.applicationContext
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(app)
        loader.ensureInitializationComplete(app, null)
        val engine = FlutterEngine(app)
        headless = engine
        val created = HostBridge(app, engine)
        bridge = created
        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "package:breeze_next/main.dart", "breezeDownloadWorker"),
        )
        return created
    }

    fun closeHeadless() {
        val engine = headless ?: return
        headless = null
        bridge?.dispose()
        bridge = null
        engine.destroy()
    }

    /** Destroys the worker's engine once its reply has been delivered. */
    fun finishHeadless() { handler.post { closeHeadless() } }
}
