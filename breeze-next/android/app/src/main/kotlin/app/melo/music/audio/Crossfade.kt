package app.melo.music.audio

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/** Equal-power gains (CrossfadePolicy.java, v0.6.89). Eligibility rules live in the shared Dart host. */
object Crossfade {
    private fun clamp(v: Float) = if (v.isFinite()) v.coerceIn(0f, 1f) else 0f
    fun outgoing(progress: Float, volume: Float) = (cos(clamp(progress) * PI * 0.5) * clamp(volume)).toFloat()
    fun incoming(progress: Float, volume: Float) = (sin(clamp(progress) * PI * 0.5) * clamp(volume)).toFloat()
}
