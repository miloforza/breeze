package app.melo.music.audio

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt
import kotlin.math.sqrt

/** Runs [Normalizer] and [FxChain] on ExoPlayer's PCM. Settings apply mid-song without rebuilding the sink. */
class FxAudioProcessor : BaseAudioProcessor() {
    @Volatile var settings = FxSettings()
    private var normalizer: Normalizer? = null
    private var chain: FxChain? = null
    private var frame = DoubleArray(2)

    override fun onConfigure(format: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        // An optional effect must never reject a decoder format: NOT_SET makes Media3 skip it.
        val ok = format.encoding == C.ENCODING_PCM_16BIT && format.channelCount in 1..8 && format.sampleRate > 0
        return if (ok) format else AudioProcessor.AudioFormat.NOT_SET
    }

    override fun queueInput(input: ByteBuffer) {
        val bytes = input.remaining()
        if (bytes == 0) return
        val channels = inputAudioFormat.channelCount
        val rate = inputAudioFormat.sampleRate
        val output = replaceOutputBuffer(bytes).order(ByteOrder.nativeOrder())
        val s = settings
        if ((!s.normalize && !s.effectsActive) || bytes % (channels * 2) != 0) {
            normalizer = null; chain = null
            output.put(input).flip()
            return
        }
        val norm = if (s.normalize) normalizer ?: Normalizer(rate).also { normalizer = it } else null.also { normalizer = null }
        if (chain?.settings != s) chain = if (s.effectsActive) FxChain(s, rate, channels) else null
        val fx = chain
        if (frame.size != channels) frame = DoubleArray(channels)

        if (norm != null) {
            val probe = input.duplicate().order(ByteOrder.nativeOrder())
            var squares = 0.0
            val samples = bytes / 2
            while (probe.remaining() >= 2) { val v = probe.short / 32768.0; squares += v * v }
            norm.begin(sqrt(squares / samples))
        }
        val pcm = input.duplicate().order(ByteOrder.nativeOrder())
        while (pcm.hasRemaining()) {
            for (c in 0 until channels) frame[c] = pcm.short / 32768.0
            norm?.process(frame)
            fx?.process(frame)
            for (c in 0 until channels) output.putShort((frame[c] * 32768.0).roundToInt().coerceIn(-32768, 32767).toShort())
        }
        input.position(input.limit())
        output.flip()
    }

    override fun onFlush(streamMetadata: AudioProcessor.StreamMetadata) { normalizer = null; chain = null }
    override fun onReset() { normalizer = null; chain = null }
}
