package app.melo.music.host

import android.content.Context
import android.content.res.Configuration
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import java.util.Locale

/** What Dart last reported about playback. Immutable, so surfaces can compare and keep it. */
data class Snapshot(
    val id: String = "", val queueId: String = "", val title: String = "", val artist: String = "", val album: String = "",
    val artwork: String = "", val podcast: Boolean = false,
    /** The listener wants audio, even while the next stream is still being looked up. */
    val intent: Boolean = false, val playing: Boolean = false, val loading: Boolean = false,
    val positionMs: Long = 0, val durationMs: Long = 0, val at: Long = 0,
    val canNext: Boolean = false, val canPrevious: Boolean = false,
    val nextTitle: String = "", val nextArtist: String = "",
    val liked: Boolean = false, val mode: String = "off", val speed: Float = 1f, val deadline: Long = 0,
) {
    val hasTrack get() = id.isNotEmpty()

    fun positionNow(now: Long = SystemClock.elapsedRealtime()): Long {
        val p = if (playing && at > 0) positionMs + ((now - at) * speed).toLong() else positionMs
        return if (durationMs > 0) p.coerceIn(0, durationMs) else maxOf(0, p)
    }

    companion object {
        fun of(m: Map<*, *>, now: Long): Snapshot {
            fun s(k: String) = m[k] as? String ?: ""
            fun b(k: String) = m[k] == true
            fun l(k: String) = (m[k] as? Number)?.toLong() ?: 0L
            return Snapshot(
                s("id"), s("queueId"), s("title"), s("artist"), s("album"), s("artwork"), b("podcast"),
                b("intent"), b("playing"), b("loading"), l("position"), l("duration"), now,
                b("canNext"), b("canPrevious"), s("nextTitle"), s("nextArtist"),
                b("liked"), s("mode").ifEmpty { "off" }, (m["speed"] as? Number)?.toFloat() ?: 1f, l("deadline"),
            )
        }
    }
}

/** Process-wide meeting point: Dart publishes here; notification, widgets and lock screen read and send commands back. */
object PlaybackHub {
    private val main = Handler(Looper.getMainLooper())
    private val listeners = LinkedHashSet<() -> Unit>()

    var snapshot = Snapshot()
        private set

    /** Set while a Flutter engine is running; commands without it are dropped. */
    var commands: ((String, Map<String, Any?>) -> Unit)? = null
    val live get() = commands != null

    fun publish(value: Snapshot) {
        snapshot = value
        listeners.toList().forEach { it() }
    }

    fun listen(f: () -> Unit) { listeners += f }
    fun unlisten(f: () -> Unit) { listeners -= f }

    fun command(name: String, args: Map<String, Any?> = emptyMap()): Boolean {
        val target = commands ?: return false
        main.post { target(name, args) }
        // Show the new intent at once; Dart's own report follows and is authoritative.
        when (name) {
            "pause" -> publish(snapshot.copy(positionMs = snapshot.positionNow(), at = SystemClock.elapsedRealtime(), intent = false, playing = false, loading = false))
            "resume" -> publish(snapshot.copy(at = SystemClock.elapsedRealtime(), intent = true))
        }
        return true
    }
}

/** Notification, widget and lock-screen texts follow Breeze's own language setting. */
object BreezeLocale {
    private const val PREFS = "breeze-host"
    fun save(context: Context, language: String) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString("language", language).apply()

    fun localized(context: Context): Context {
        val tag = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("language", null) ?: return context
        val config = Configuration(context.resources.configuration)
        config.setLocale(Locale.forLanguageTag(tag))
        return context.createConfigurationContext(config)
    }
}
