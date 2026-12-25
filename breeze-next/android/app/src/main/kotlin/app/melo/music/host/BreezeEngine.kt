package app.melo.music.host

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Exactly one Dart isolate runs Breeze at a time. The UI engine outlives the activity, so music and
 * downloads continue in the background. After process death a UI-less engine finishes downloads, and
 * steps aside as soon as the app is opened.
 */
object BreezeEngine {
    private var ui: FlutterEngine? = null
    private var headless: FlutterEngine? = null
    var bridge: HostBridge? = null
        private set

    fun main(context: Context): FlutterEngine {
        ui?.let { return it }
        closeHeadless()
        val app = context.applicationContext
        return FlutterEngine(app).also { ui = it; bridge = HostBridge(app, it) }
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
    fun finishHeadless() { Handler(Looper.getMainLooper()).post { closeHeadless() } }
}
