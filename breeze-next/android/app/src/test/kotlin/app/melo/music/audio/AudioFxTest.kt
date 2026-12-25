package app.melo.music.audio

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt

class AudioFxTest {
    private val rate = 48_000

    /** Steady-state level change in dB for a sine, left and right phase-shifted by [side]. */
    private fun levelDb(s: FxSettings, hz: Double, amplitude: Double = 0.05): Double {
        val chain = FxChain(s, rate, 2)
        var input = 0.0; var output = 0.0
        for (i in 0 until rate) {
            val x = amplitude * sin(2 * PI * hz * i / rate)
            val f = doubleArrayOf(x, x)
            chain.process(f)
            if (i > rate / 2) { input += x * x; output += f[0] * f[0] }
        }
        return 20 * log10(sqrt(output / input))
    }

    @Test fun graphicEqHitsEveryRequestedBand() {
        val bands = listOf(6, 5, 4, 2, 0, -1, 2, 4, 5, 6)
        for (r in listOf(44_100, 48_000)) {
            val eq = GraphicEq(bands, r, 2)
            GraphicEq.BANDS_HZ.forEachIndexed { i, hz -> assertEquals("$hz Hz @ $r", bands[i].toDouble(), eq.responseDb(hz.toDouble()), 0.25) }
        }
    }

    @Test fun chainAppliesTheCurveToRealAudio() {
        val s = FxSettings(bands = listOf(0, 0, 0, 0, 0, 6, 0, 0, 0, 0), enabled = true)
        val difference = levelDb(s, 1000.0) - FxChain(s, rate, 2).preampDb
        assertEquals(6.0, difference, 0.4)
    }

    @Test fun deepBassLiftsBassAndLeavesTrebleAlone() {
        val s = FxSettings(bass = 10)
        val preamp = FxChain(s, rate, 2).preampDb
        assertTrue(levelDb(s, 40.0, 0.01) - preamp > 6)
        assertEquals(0.0, levelDb(s, 4000.0, 0.01) - preamp, 0.5)
    }

    @Test fun spatialModesWidenStereoButKeepBassCentred() {
        fun sideDb(mode: Spatial, hz: Double): Double {
            val chain = FxChain(FxSettings(spatial = mode), rate, 2)
            var a = 0.0; var b = 0.0
            for (i in 0 until rate) {
                val x = 0.05 * sin(2 * PI * hz * i / rate)
                val f = doubleArrayOf(x, -x)
                chain.process(f)
                if (i > rate / 2) { a += 4 * x * x; b += (f[0] - f[1]) * (f[0] - f[1]) }
            }
            return 10 * log10(b / a)
        }
        assertTrue(sideDb(Spatial.WIDE, 2000.0) > 2)
        for (mode in listOf(Spatial.WIDE, Spatial.IMMERSIVE, Spatial.SURROUND)) assertTrue("$mode", abs(sideDb(mode, 40.0)) < 0.6)
    }

    @Test fun loudInputNeverClipsOrTurnsInvalid() {
        for (mode in Spatial.entries) {
            val chain = FxChain(FxSettings(List(10) { 12 }, true, 10, mode), rate, 2)
            var peak = 0.0
            for (i in 0 until rate) {
                val f = doubleArrayOf(sin(i * 0.02), sin(i * 0.31))
                chain.process(f)
                assertTrue(f.all { it.isFinite() })
                peak = max(peak, f.maxOf { abs(it) })
            }
            assertTrue("$mode $peak", peak <= FxChain.CEILING + 1e-9)
        }
    }

    @Test fun normalizerLiftsQuietAudioAndIgnoresSilence() {
        val quiet = Normalizer(rate).apply { begin(0.05) }
        repeat(rate * 8) { quiet.process(doubleArrayOf(0.05, 0.05)) }
        assertEquals(2.52, quiet.currentGain, 0.1)
        val silent = Normalizer(rate).apply { begin(0.001) }
        repeat(rate) { silent.process(doubleArrayOf(0.001, 0.001)) }
        assertEquals(1.0, silent.currentGain, 1e-6)
    }

    @Test fun crossfadeKeepsConstantPower() {
        for (i in 0..10) {
            val a = Crossfade.outgoing(i / 10f, 0.8f); val b = Crossfade.incoming(i / 10f, 0.8f)
            assertEquals(0.64f, a * a + b * b, 1e-4f)
        }
    }

    @Test fun interruptionResumesOnlyAfterQuietAndWithinTheLimit() {
        val r = InterruptionResume()
        r.focusLost(0)
        assertEquals(InterruptionResume.Action.WAIT, r.check(1_000, true, false))
        assertEquals(InterruptionResume.Action.WAIT, r.check(2_000, false, false))
        assertEquals(InterruptionResume.Action.RESUME, r.check(5_100, false, false))
        r.focusLost(0)
        assertEquals(InterruptionResume.Action.GIVE_UP, r.check(InterruptionResume.LIMIT_MS + 1, false, false))
        r.suppressionStarted(0)
        assertTrue(r.focusReturned(60_000))
        r.suppressionStarted(0)
        assertFalse(r.focusReturned(InterruptionResume.LIMIT_MS + 1))
    }
}
