package app.melo.music.host

import android.app.Activity
import android.app.KeyguardManager
import android.content.Intent
import android.graphics.Color
import androidx.core.graphics.drawable.RoundedBitmapDrawableFactory
import android.graphics.drawable.GradientDrawable
import android.graphics.Bitmap
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.SpannableString
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import android.view.MotionEvent
import android.view.View
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.ProgressBar
import android.widget.SeekBar
import android.widget.TextView
import app.melo.music.R
import java.lang.ref.WeakReference
import java.util.Locale
import kotlin.math.max

/** Full-screen lock-screen player over the current artwork (LockScreenPlayerActivity.java, v0.6.89). */
class LockScreenPlayerActivity : Activity() {
    private val main = Handler(Looper.getMainLooper())
    private val update = { render() }
    private val clock = object : Runnable {
        override fun run() { renderClock(); main.postDelayed(this, 1000) }
    }
    private var seeking = false
    private var artKey: String? = null
    private var swipeFrom = 0f
    private var swiping = false

    private fun <T : View> v(id: Int): T = findViewById(id)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        current = WeakReference(this)
        if (Build.VERSION.SDK_INT >= 27) setShowWhenLocked(true)
        else @Suppress("DEPRECATION") window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED)
        if (Build.VERSION.SDK_INT >= 28) window.attributes = window.attributes.apply {
            layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
            View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        setContentView(R.layout.activity_lock_screen_player)

        val overlay = v<View>(R.id.lock_overlay)
        val base = intArrayOf(overlay.paddingLeft, overlay.paddingTop, overlay.paddingRight, overlay.paddingBottom)
        overlay.setOnApplyWindowInsetsListener { view, insets ->
            @Suppress("DEPRECATION")
            val bars = if (Build.VERSION.SDK_INT >= 30) {
                insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()).let { intArrayOf(it.left, it.top, it.right, it.bottom) }
            } else intArrayOf(insets.systemWindowInsetLeft, insets.systemWindowInsetTop, insets.systemWindowInsetRight, insets.systemWindowInsetBottom)
            view.setPadding(base[0] + bars[0], base[1] + bars[1], base[2] + bars[2], base[3] + bars[3])
            insets
        }

        fun tap(id: Int, action: () -> Unit) = v<View>(id).setOnClickListener { action() }
        tap(R.id.lock_close) { finish() }
        tap(R.id.lock_open_app) { openApp() }
        tap(R.id.lock_play_pause) { PlaybackHub.command(if (PlaybackHub.snapshot.intent) "pause" else "resume") }
        tap(R.id.lock_prev) { PlaybackHub.command("previous") }
        tap(R.id.lock_next) { PlaybackHub.command("next") }
        tap(R.id.lock_back_15) { PlaybackHub.command("seekDelta", mapOf("seconds" to -15)) }
        tap(R.id.lock_forward_30) { PlaybackHub.command("seekDelta", mapOf("seconds" to 30)) }
        tap(R.id.lock_podcast_speed) { PlaybackHub.command("cycleSpeed") }
        tap(R.id.lock_like) { PlaybackHub.command("like") }
        tap(R.id.lock_mode_button) { PlaybackHub.command("cycleMode") }
        tap(R.id.lock_dislike) { PlaybackHub.command("dislikeSkip") }

        v<SeekBar>(R.id.lock_seek).setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onStartTrackingTouch(bar: SeekBar) { seeking = true }
            override fun onProgressChanged(bar: SeekBar, progress: Int, fromUser: Boolean) {
                if (fromUser) v<TextView>(R.id.lock_elapsed).text = time(target(progress))
            }
            override fun onStopTrackingTouch(bar: SeekBar) {
                seeking = false
                PlaybackHub.command("seek", mapOf("ms" to target(bar.progress)))
            }
            private fun target(progress: Int) = PlaybackHub.snapshot.durationMs * progress / 1000
        })
        bindSwipe()
        render()
    }

    @Suppress("ClickableViewAccessibility")
    private fun bindSwipe() {
        val density = resources.displayMetrics.density
        val root = v<View>(R.id.lock_root)
        root.setOnTouchListener { _, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { swipeFrom = e.rawY; swiping = false; true }
                MotionEvent.ACTION_MOVE -> {
                    val dy = e.rawY - swipeFrom
                    if (dy > 24 * density) swiping = true
                    if (swiping) {
                        root.translationY = max(0f, dy)
                        root.alpha = max(0.35f, 1f - max(0f, dy) / (root.height * 0.7f))
                    }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (swiping && e.rawY - swipeFrom >= 96 * density) finish()
                    else root.animate().translationY(0f).alpha(1f).setDuration(180).start()
                    true
                }
                else -> false
            }
        }
    }

    private fun openApp() {
        val keyguard = getSystemService(KEYGUARD_SERVICE) as KeyguardManager
        val go = { startActivity(HomeWidgets.openAppIntent(this)); finish() }
        if (!keyguard.isKeyguardLocked) return go()
        keyguard.requestDismissKeyguard(this, object : KeyguardManager.KeyguardDismissCallback() {
            override fun onDismissSucceeded() = go()
        })
    }

    override fun onStart() { super.onStart(); PlaybackHub.listen(update); main.post(clock); render() }
    override fun onStop() { PlaybackHub.unlisten(update); main.removeCallbacks(clock); super.onStop() }
    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); render() }

    private fun render() {
        val s = PlaybackHub.snapshot
        if (!s.hasTrack || !PlaybackHub.live) return finish()
        val text = BreezeLocale.localized(this)
        fun line(id: Int, value: String) = v<TextView>(id).run { this.text = value; visibility = if (value.isEmpty()) View.GONE else View.VISIBLE }
        line(R.id.lock_title, s.title.ifEmpty { "Breeze" })
        line(R.id.lock_artist, s.artist)
        line(R.id.lock_album, s.album)

        val word = SpannableString("breeze.")
        val dot = if (s.playing || s.intent) HomeWidgets.ACTIVE else HomeWidgets.PAUSED
        word.setSpan(ForegroundColorSpan(dot), word.length - 1, word.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        v<TextView>(R.id.lock_brand).text = word

        val waiting = s.loading && !s.playing
        v<ImageButton>(R.id.lock_play_pause).run {
            setImageResource(if (s.intent) R.drawable.ic_lock_pause else R.drawable.ic_lock_play)
            contentDescription = text.getString(if (s.intent) R.string.lock_screen_pause else R.string.lock_screen_play)
            alpha = if (waiting) 0.55f else 1f
        }
        v<ProgressBar>(R.id.lock_loading).visibility = if (waiting) View.VISIBLE else View.GONE
        v<View>(R.id.lock_next).run { isEnabled = s.canNext; alpha = if (s.canNext) 1f else 0.4f }
        for ((id, name) in listOf(
            R.id.lock_close to R.string.lock_screen_close, R.id.lock_open_app to R.string.lock_screen_open_app,
            R.id.lock_prev to R.string.lock_screen_previous, R.id.lock_next to R.string.lock_screen_next,
            R.id.lock_dislike to R.string.action_dislike, R.id.lock_seek to R.string.lock_screen_seek,
            R.id.lock_like to if (s.liked) R.string.action_unlike else R.string.action_like,
            R.id.lock_back_15 to R.string.lock_screen_back_15, R.id.lock_forward_30 to R.string.lock_screen_forward_30,
        )) v<View>(id).contentDescription = text.getString(name)

        v<View>(R.id.lock_podcast_controls).visibility = if (s.podcast) View.VISIBLE else View.GONE
        v<TextView>(R.id.lock_podcast_speed).text = PlaybackService.speedLabel(s.speed)
        v<ImageButton>(R.id.lock_like).setImageResource(if (s.liked) R.drawable.ic_lock_heart_filled else R.drawable.ic_lock_heart_outline)
        val (icon, label) = when (s.mode) {
            "one" -> R.drawable.ic_lock_repeat_one to R.string.lock_screen_mode_repeat_one
            "all" -> R.drawable.ic_lock_repeat_all to R.string.lock_screen_mode_repeat_all
            "shuffle" -> R.drawable.ic_lock_shuffle to R.string.lock_screen_mode_shuffle
            else -> R.drawable.ic_lock_repeat_off to R.string.lock_screen_mode_off
        }
        v<ImageView>(R.id.lock_mode_icon).setImageResource(icon)
        v<TextView>(R.id.lock_mode_label).text = text.getString(label)
        v<View>(R.id.lock_mode_button).contentDescription = text.getString(label)
        renderClock()

        val key = "${s.id}|${s.artwork}"
        if (key != artKey) {
            artKey = key
            v<View>(R.id.lock_artwork).visibility = View.INVISIBLE
            v<View>(R.id.lock_fallback_mark).visibility = View.VISIBLE
            v<View>(R.id.lock_root).setBackgroundResource(R.drawable.bg_lock_fallback)
            Artwork.load(s.artwork, 1080) { bitmap ->
                if (bitmap == null || key != artKey || isDestroyed) return@load
                showCover(bitmap)
                v<View>(R.id.lock_fallback_mark).visibility = View.GONE
            }
        }
    }

    /** A rounded square cover, on a background tinted with its colours. */
    private fun showCover(bitmap: Bitmap) {
        val side = minOf(bitmap.width, bitmap.height)
        val square = Bitmap.createBitmap(bitmap, (bitmap.width - side) / 2, (bitmap.height - side) / 2, side, side)
        v<ImageView>(R.id.lock_artwork).run {
            setImageDrawable(RoundedBitmapDrawableFactory.create(resources, square).apply {
                cornerRadius = side * 0.06f
                setAntiAlias(true)
            })
            visibility = View.VISIBLE
        }
        v<View>(R.id.lock_root).background = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, tints(square))
    }

    /** The cover's strongest colour, dark enough for white text on it. */
    private fun tints(cover: Bitmap): IntArray {
        val small = Bitmap.createScaledBitmap(cover, 24, 24, true)
        var red = 0f
        var green = 0f
        var blue = 0f
        var total = 0f
        val hsv = FloatArray(3)
        for (x in 0 until small.width) for (y in 0 until small.height) {
            val c = small.getPixel(x, y)
            Color.colorToHSV(c, hsv)
            // Colourful pixels count for far more than greys and blacks.
            val weight = 0.02f + hsv[1] * hsv[1] * hsv[2]
            red += Color.red(c) * weight
            green += Color.green(c) * weight
            blue += Color.blue(c) * weight
            total += weight
        }
        Color.RGBToHSV((red / total).toInt(), (green / total).toInt(), (blue / total).toInt(), hsv)
        val saturation = minOf(0.75f, hsv[1] * 1.2f)
        fun shade(value: Float) = Color.HSVToColor(floatArrayOf(hsv[0], saturation, value))
        return intArrayOf(shade(0.46f), shade(0.24f), shade(0.08f))
    }

    private fun renderClock() {
        val s = PlaybackHub.snapshot
        val position = s.positionNow()
        if (!seeking) {
            v<SeekBar>(R.id.lock_seek).run {
                isEnabled = s.durationMs > 0
                progress = if (s.durationMs > 0) (position * 1000 / s.durationMs).toInt() else 0
            }
            v<TextView>(R.id.lock_elapsed).text = time(position)
        }
        v<TextView>(R.id.lock_duration).text = time(s.durationMs)
        val left = s.deadline - System.currentTimeMillis()
        v<TextView>(R.id.lock_timer).run {
            visibility = if (s.deadline > 0 && left > 0) View.VISIBLE else View.GONE
            text = BreezeLocale.localized(context).getString(R.string.lock_screen_timer_label, time(left))
        }
    }

    companion object {
        private var current = WeakReference<LockScreenPlayerActivity>(null)
        fun dismiss() { current.get()?.takeIf { !it.isDestroyed }?.finish() }

        fun time(ms: Long): String {
            val sec = max(0L, ms / 1000)
            val h = sec / 3600
            return if (h > 0) String.format(Locale.ROOT, "%d:%02d:%02d", h, sec % 3600 / 60, sec % 60)
            else String.format(Locale.ROOT, "%d:%02d", sec / 60, sec % 60)
        }
    }
}
