package app.melo.music.audio

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.core.content.ContextCompat

/**
 * One focus request for both crossfading players (each ExoPlayer holding its own would make them
 * steal focus from one another), plus unplugged-headphone handling. Main thread only.
 */
class AudioFocus(context: Context, private val listener: Listener) {
    interface Listener {
        /** Another app took the audio: pause now. [resumable] when Breeze may continue by itself. */
        fun onInterrupted(resumable: Boolean)
        fun onResume()
    }

    private val app = context.applicationContext
    private val audio = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val main = Handler(Looper.getMainLooper())
    private val policy = InterruptionResume()
    private var held = false
    private var noisyRegistered = false

    private val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
        .setAudioAttributes(
            AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build(),
        )
        .setOnAudioFocusChangeListener({ change -> onChange(change) }, main)
        .build()

    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != AudioManager.ACTION_AUDIO_BECOMING_NOISY) return
            release()
            listener.onInterrupted(false)
        }
    }

    private val poll = object : Runnable {
        override fun run() {
            val now = SystemClock.elapsedRealtime()
            when (policy.check(now, audio.isMusicActive, inCall())) {
                InterruptionResume.Action.RESUME -> { listener.onResume(); return }
                InterruptionResume.Action.GIVE_UP -> return
                InterruptionResume.Action.WAIT -> Unit
            }
            if (policy.suppressionTooLong(now)) { release(); return }
            if (policy.waitingToResume || policy.suppressed) main.postDelayed(this, 1000)
        }
    }

    private fun inCall() = audio.mode != AudioManager.MODE_NORMAL

    private fun onChange(change: Int) {
        val now = SystemClock.elapsedRealtime()
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS -> {
                held = false
                // A second loss while already paused by an interruption keeps the original clock.
                if (!policy.waitingToResume) policy.focusLost(now)
                listener.onInterrupted(true)
                schedule()
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                policy.suppressionStarted(now)
                listener.onInterrupted(true)
                schedule()
            }
            AudioManager.AUDIOFOCUS_GAIN -> if (policy.focusReturned(now)) listener.onResume()
            // LOSS_TRANSIENT_CAN_DUCK: Android 8+ lowers the volume itself.
        }
    }

    private fun schedule() { main.removeCallbacks(poll); main.postDelayed(poll, 1000) }

    /** Playback is starting. False when a call currently owns the audio. */
    fun acquire(): Boolean {
        policy.clear()
        main.removeCallbacks(poll)
        if (!held) held = audio.requestAudioFocus(request) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        if (held && !noisyRegistered) {
            ContextCompat.registerReceiver(
                app, noisy, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY), ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            noisyRegistered = true
        }
        return held
    }

    /** The listener paused or stopped: never resume on our own afterwards. */
    fun release() {
        policy.clear()
        main.removeCallbacks(poll)
        if (held) audio.abandonAudioFocusRequest(request)
        held = false
        if (noisyRegistered) { app.unregisterReceiver(noisy); noisyRegistered = false }
    }
}
