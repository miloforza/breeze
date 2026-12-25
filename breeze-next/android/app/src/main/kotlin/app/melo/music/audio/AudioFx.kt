package app.melo.music.audio

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/** Sound settings sent by the shared Dart UI. Immutable, so the audio thread can swap them atomically. */
data class FxSettings(
    val bands: List<Int> = List(10) { 0 },
    val enabled: Boolean = false,
    val bass: Int = 0,
    val spatial: Spatial = Spatial.OFF,
    val normalize: Boolean = true,
) {
    val eqActive get() = enabled && bands.any { it != 0 }
    val effectsActive get() = eqActive || bass > 0 || spatial != Spatial.OFF
}

enum class Spatial {
    OFF, WIDE, IMMERSIVE, SURROUND;

    companion object {
        fun of(name: String?) = entries.firstOrNull { it.name.equals(name, ignoreCase = true) } ?: OFF
    }
}

/** Direct form I biquad with separate state per channel. */
class Biquad(b0: Double, b1: Double, b2: Double, a0: Double, a1: Double, a2: Double, channels: Int) {
    private val b0 = b0 / a0
    private val b1 = b1 / a0
    private val b2 = b2 / a0
    private val a1 = a1 / a0
    private val a2 = a2 / a0
    private val z = Array(channels) { DoubleArray(4) }

    fun step(channel: Int, x: Double): Double {
        val s = z[channel]
        val y = b0 * x + b1 * s[0] + b2 * s[1] - a1 * s[2] - a2 * s[3]
        s[1] = s[0]; s[0] = x; s[3] = s[2]; s[2] = if (abs(y) < 1e-20) 0.0 else y
        return y
    }

    fun gainDb(hz: Double, rate: Int): Double {
        val w = 2 * PI * hz / rate
        fun mag(c0: Double, c1: Double, c2: Double): Double {
            val re = c0 + c1 * cos(w) + c2 * cos(2 * w)
            val im = c1 * sin(w) + c2 * sin(2 * w)
            return re * re + im * im
        }
        return 10 * log10(mag(b0, b1, b2) / mag(1.0, a1, a2))
    }

    companion object {
        fun peaking(hz: Double, q: Double, db: Double, rate: Int, channels: Int): Biquad {
            val a = 10.0.pow(db / 40); val w = 2 * PI * hz / rate; val alpha = sin(w) / (2 * q); val c = cos(w)
            return Biquad(1 + alpha * a, -2 * c, 1 - alpha * a, 1 + alpha / a, -2 * c, 1 - alpha / a, channels)
        }

        fun lowShelf(hz: Double, q: Double, db: Double, rate: Int, channels: Int): Biquad {
            val a = 10.0.pow(db / 40); val w = 2 * PI * hz / rate; val c = cos(w); val s = 2 * sqrt(a) * sin(w) / (2 * q)
            return Biquad(
                a * ((a + 1) - (a - 1) * c + s), 2 * a * ((a - 1) - (a + 1) * c), a * ((a + 1) - (a - 1) * c - s),
                (a + 1) + (a - 1) * c + s, -2 * ((a - 1) + (a + 1) * c), (a + 1) + (a - 1) * c - s, channels,
            )
        }

        fun highShelf(hz: Double, q: Double, db: Double, rate: Int, channels: Int): Biquad {
            val a = 10.0.pow(db / 40); val w = 2 * PI * hz / rate; val c = cos(w); val s = 2 * sqrt(a) * sin(w) / (2 * q)
            return Biquad(
                a * ((a + 1) + (a - 1) * c + s), -2 * a * ((a - 1) + (a + 1) * c), a * ((a + 1) + (a - 1) * c - s),
                (a + 1) - (a - 1) * c + s, 2 * ((a - 1) - (a + 1) * c), (a + 1) - (a - 1) * c - s, channels,
            )
        }

        fun lowPass(hz: Double, rate: Int, channels: Int): Biquad {
            val w = 2 * PI * hz / rate; val c = cos(w); val alpha = sin(w) / sqrt(2.0)
            return Biquad((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + alpha, -2 * c, 1 - alpha, channels)
        }

        fun highPass(hz: Double, rate: Int, channels: Int): Biquad {
            val w = 2 * PI * hz / rate; val c = cos(w); val alpha = sin(w) / sqrt(2.0)
            return Biquad((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + alpha, -2 * c, 1 - alpha, channels)
        }
    }
}

/** Ten octave-wide peaks whose gains are solved so the summed curve really hits each requested band. */
class GraphicEq(bands: List<Int>, private val rate: Int, channels: Int) {
    private val filters: List<Biquad>

    init {
        val centers = BANDS_HZ.withIndex().filter { it.value < rate * 0.45 }
        val target = centers.map { bands[it.index].coerceIn(-12, 12).toDouble() }
        val gains = target.toDoubleArray()
        fun build(n: Int) = gains.mapIndexed { i, g -> Biquad.peaking(centers[i].value.toDouble(), Q, g, rate, n) }
        // Neighbouring peaks overlap; a few correction rounds converge well below 0.1 dB.
        repeat(24) {
            val current = build(1)
            for (i in gains.indices) {
                val got = current.sumOf { f -> f.gainDb(centers[i].value.toDouble(), rate) }
                gains[i] = (gains[i] + (target[i] - got) * 0.7).coerceIn(-24.0, 24.0)
            }
        }
        filters = build(channels)
    }

    fun step(channel: Int, x: Double): Double {
        var y = x
        for (f in filters) y = f.step(channel, y)
        return y
    }

    fun responseDb(hz: Double) = filters.sumOf { it.gainDb(hz, rate) }

    companion object {
        val BANDS_HZ = intArrayOf(31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000)
        private const val Q = 1.41
    }
}

/**
 * The Android counterpart of the desktop libmpv chain (`mpvEqualizerFilter`): preamp, EQ + headset
 * profile curve, a 150 Hz crossover so Deep Bass and Spatial Sound never smear each other, then a
 * peak limiter. Android's bundled libmpv ships without these filters, hence this PCM version.
 */
class FxChain(val settings: FxSettings, private val rate: Int, private val channels: Int) {
    private val stereo = channels == 2
    private val spatial = if (stereo) settings.spatial else Spatial.OFF
    private val eq = if (settings.eqActive) GraphicEq(settings.bands, rate, channels) else null
    private val split = settings.bass > 0 || spatial != Spatial.OFF
    private val low = List(2) { Biquad.lowPass(CROSSOVER_HZ, rate, channels) }
    private val high = List(2) { Biquad.highPass(CROSSOVER_HZ, rate, channels) }
    private val shelf = if (settings.bass > 0) {
        Biquad.lowShelf(75.0, 0.707, settings.bass.coerceIn(0, 10).toDouble(), rate, channels)
    } else null
    private val air = when (spatial) {
        Spatial.OFF -> null
        Spatial.WIDE -> Biquad.highShelf(10_000.0, 0.8, 1.0, rate, channels)
        Spatial.IMMERSIVE -> Biquad.highShelf(10_000.0, 0.8, 1.5, rate, channels)
        Spatial.SURROUND -> Biquad.highShelf(10_000.0, 0.8, 2.0, rate, channels)
    }
    private val widen = when (spatial) {
        Spatial.IMMERSIVE -> Widen(rate * 12 / 1000, 0.12, 0.16, 0.94)
        Spatial.SURROUND -> Widen(rate * 17 / 1000, 0.16, 0.22, 0.91)
        else -> null
    }
    private val side = when (spatial) { Spatial.WIDE -> 1.35; Spatial.IMMERSIVE -> 1.38; Spatial.SURROUND -> 1.46; else -> 1.0 }
    private val mid = when (spatial) { Spatial.WIDE -> 0.98; Spatial.IMMERSIVE -> 0.97; Spatial.SURROUND -> 0.95; else -> 1.0 }
    private val room = if (spatial == Spatial.SURROUND) Echo(rate) else null

    val preampDb: Int = run {
        val boost = (if (settings.eqActive) max(0, settings.bands.max()) else 0) + settings.bass.coerceIn(0, 10)
        if (boost > 1) -((boost * 0.65).roundToInt().coerceIn(1, 9)) else 0
    }
    private val preamp = 10.0.pow(preampDb / 20.0)
    private var limiter = 1.0
    private val release = 1 - exp(-1.0 / (rate * 0.060))
    private val hi = DoubleArray(channels)

    /** Processes one interleaved frame in place. */
    fun process(frame: DoubleArray) {
        for (c in 0 until channels) {
            var x = frame[c] * preamp
            if (eq != null) x = eq.step(c, x)
            if (split) {
                var lo = low[1].step(c, low[0].step(c, x))
                hi[c] = high[1].step(c, high[0].step(c, x))
                if (shelf != null) lo = shelf.step(c, lo)
                x = lo
            }
            frame[c] = x
        }
        if (split) {
            if (spatial != Spatial.OFF) {
                widen?.step(hi)
                val m = (hi[0] + hi[1]) / 2 * mid
                val s = (hi[0] - hi[1]) / 2 * side
                hi[0] = m + s; hi[1] = m - s
                room?.step(hi)
                for (c in 0..1) hi[c] = air!!.step(c, hi[c])
            }
            for (c in 0 until channels) frame[c] += hi[c]
        }
        var peak = 0.0
        for (v in frame) peak = max(peak, abs(v))
        limiter += (1 - limiter) * release
        if (peak * limiter > CEILING) limiter = CEILING / peak
        for (c in 0 until channels) frame[c] *= limiter
    }

    /** ffmpeg `stereowiden`: opposite-channel delay feedback plus crossfeed. */
    private class Widen(length: Int, val feedback: Double, val crossfeed: Double, val dry: Double) {
        private val buffer = Array(max(1, length)) { DoubleArray(2) }
        private var at = 0
        fun step(f: DoubleArray) {
            val old = buffer[at]; val l = f[0]; val r = f[1]
            f[0] = dry * l - crossfeed * r - feedback * old[1]
            f[1] = dry * r - crossfeed * l - feedback * old[0]
            old[0] = l; old[1] = r
            at = (at + 1) % buffer.size
        }
    }

    /** ffmpeg `aecho=0.93:0.90:20|33:0.10|0.06`: two short early reflections. */
    private class Echo(rate: Int) {
        private val near = rate * 20 / 1000
        private val far = rate * 33 / 1000
        private val buffer = Array(far + 1) { DoubleArray(2) }
        private var at = 0
        fun step(f: DoubleArray) {
            val a = buffer[(at - near + buffer.size) % buffer.size]
            val b = buffer[(at - far + buffer.size) % buffer.size]
            for (c in 0..1) {
                val dry = f[c]
                f[c] = (dry * 0.93 + a[c] * 0.10 + b[c] * 0.06) * 0.90
                buffer[at][c] = dry
            }
            at = (at + 1) % buffer.size
        }
    }

    companion object {
        const val CROSSOVER_HZ = 150.0
        const val CEILING = 0.97
    }
}

/** Streaming loudness levelling, ported from VolumeNormalizer.java (v0.6.89). */
class Normalizer(rate: Int) {
    private var gain = 1.0
    private var target = 1.0
    // Worked out once: this runs for every sample of every song.
    private val down = 1 - exp(-1.0 / (rate * 0.02))
    private val up = 1 - exp(-1.0 / (rate * 1.5))

    fun begin(rms: Double) {
        // The silence gate avoids lifting noise; bounded gain protects dynamics.
        target = if (rms < 0.003) 1.0 else (0.126 / rms).coerceIn(0.25, 4.0)
    }

    fun process(frame: DoubleArray) {
        gain += (target - gain) * if (target < gain) down else up
        var peak = 0.0
        for (v in frame) peak = max(peak, abs(v))
        val g = if (peak > 0) min(gain, 0.97 / peak) else gain
        for (i in frame.indices) frame[i] *= g
    }

    val currentGain get() = gain
}
