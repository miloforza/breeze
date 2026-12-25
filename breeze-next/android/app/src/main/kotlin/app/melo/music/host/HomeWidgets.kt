package app.melo.music.host

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.view.View
import android.widget.RemoteViews
import app.melo.music.MainActivity
import app.melo.music.R

/** 4x1 and 4x2 home screen widgets. Redrawn only when what they show changes, never by the playback clock. */
object HomeWidgets {
    const val TOGGLE = "app.melo.music.widget.TOGGLE"
    const val NEXT = "app.melo.music.widget.NEXT"
    const val ACTIVE = 0xFF92D3BB.toInt()
    const val PAUSED = 0xFFF27480.toInt()
    const val IDLE = 0xFF78A2AB.toInt()

    /** A TV has nowhere to put widgets. The manifest cannot say so: its values may not differ between devices. */
    fun offer(context: Context, wanted: Boolean) {
        val state = if (wanted) PackageManager.COMPONENT_ENABLED_STATE_DEFAULT else PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        for (type in listOf(BreezeWidgetProvider::class.java, BreezeWidgetLargeProvider::class.java)) {
            val name = ComponentName(context, type)
            val pm = context.packageManager
            if (pm.getComponentEnabledSetting(name) != state) pm.setComponentEnabledSetting(name, state, PackageManager.DONT_KILL_APP)
        }
    }

    private var signature: String? = null
    private var art: Pair<String, Bitmap?> = "" to null

    fun dot(s: Snapshot) = if (!s.hasTrack) IDLE else if (s.playing || s.intent) ACTIVE else PAUSED

    fun signature(s: Snapshot) =
        if (!s.hasTrack) "idle" else listOf(s.id, s.title, s.artist, s.artwork, dot(s), s.loading, s.canNext).joinToString("\u0001")

    fun onSnapshot(context: Context, s: Snapshot) {
        val next = signature(s)
        if (next == signature) return
        signature = next
        render(context.applicationContext, s)
    }

    /** The service is gone: show idle, so no widget keeps a stale green dot. */
    fun onStopped(context: Context) { signature = null; render(context.applicationContext, Snapshot()) }

    fun refresh(context: Context) {
        val s = if (PlaybackHub.live) PlaybackHub.snapshot else Snapshot()
        signature = signature(s)
        render(context.applicationContext, s)
    }

    private fun render(app: Context, s: Snapshot) {
        if (Television.of(app)) return
        if (art.first != s.artwork) {
            art = s.artwork to null
            if (s.artwork.isNotEmpty()) Artwork.load(s.artwork, 256) { bitmap ->
                if (bitmap != null && art.first == s.artwork) { art = s.artwork to bitmap; push(app, PlaybackHub.snapshot.takeIf { it.artwork == s.artwork } ?: s) }
            }
        }
        push(app, s)
    }

    private fun push(app: Context, s: Snapshot) {
        val manager = AppWidgetManager.getInstance(app) ?: return
        for ((provider, layout) in listOf(
            BreezeWidgetProvider::class.java to R.layout.widget_breeze_small,
            BreezeWidgetLargeProvider::class.java to R.layout.widget_breeze_large,
        )) {
            val ids = manager.getAppWidgetIds(ComponentName(app, provider))
            if (ids.isNotEmpty()) manager.updateAppWidget(ids, views(app, layout, s))
        }
    }

    private fun views(app: Context, layout: Int, s: Snapshot): RemoteViews {
        val text = BreezeLocale.localized(app)
        val v = RemoteViews(app.packageName, layout)
        v.setInt(R.id.widget_dot, "setColorFilter", dot(s))
        v.setTextViewText(R.id.widget_title, s.title.ifEmpty { text.getString(R.string.widget_idle_title) })
        val subtitle = when {
            !s.hasTrack -> text.getString(R.string.widget_idle_subtitle)
            s.loading && !s.playing -> text.getString(R.string.widget_loading)
            else -> s.artist
        }
        v.setTextViewText(R.id.widget_artist, subtitle)
        v.setViewVisibility(R.id.widget_artist, if (subtitle.isEmpty()) View.GONE else View.VISIBLE)
        val bitmap = art.takeIf { s.hasTrack && it.first == s.artwork }?.second
        if (bitmap != null) v.setImageViewBitmap(R.id.widget_art, bitmap)
        v.setViewVisibility(R.id.widget_art, if (bitmap != null) View.VISIBLE else View.GONE)
        v.setViewVisibility(R.id.widget_fallback, if (bitmap != null) View.GONE else View.VISIBLE)
        val pause = s.hasTrack && s.intent
        v.setImageViewResource(R.id.widget_play_pause, if (pause) R.drawable.ic_lock_pause else R.drawable.ic_lock_play)
        v.setContentDescription(R.id.widget_play_pause, text.getString(if (pause) R.string.lock_screen_pause else R.string.lock_screen_play))
        v.setContentDescription(R.id.widget_next, text.getString(R.string.lock_screen_next))
        v.setInt(R.id.widget_next, "setImageAlpha", if (!s.hasTrack || s.canNext) 255 else 90)
        val open = PendingIntent.getActivity(app, 0, openAppIntent(app), FLAGS)
        v.setOnClickPendingIntent(R.id.widget_root, open)
        v.setOnClickPendingIntent(R.id.widget_play_pause, if (s.hasTrack) command(app, TOGGLE, 1) else open)
        v.setOnClickPendingIntent(R.id.widget_next, if (s.hasTrack) command(app, NEXT, 2) else open)
        return v
    }

    fun openAppIntent(context: Context): Intent = Intent(context, MainActivity::class.java).setAction(Intent.ACTION_MAIN)
        .addCategory(Intent.CATEGORY_LAUNCHER).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)

    private fun command(app: Context, action: String, code: Int) =
        PendingIntent.getBroadcast(app, code, Intent(app, BreezeWidgetProvider::class.java).setAction(action), FLAGS)

    private const val FLAGS = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
}

open class BreezeWidgetProvider : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action
        if (action != HomeWidgets.TOGGLE && action != HomeWidgets.NEXT) return super.onReceive(context, intent)
        val s = PlaybackHub.snapshot
        val sent = s.hasTrack && PlaybackHub.command(if (action == HomeWidgets.NEXT) "next" else if (s.intent) "pause" else "resume")
        // Process restarted since the last draw: nothing to control, so show that.
        if (!sent) HomeWidgets.refresh(context)
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = HomeWidgets.refresh(context)
}

class BreezeWidgetLargeProvider : BreezeWidgetProvider()
