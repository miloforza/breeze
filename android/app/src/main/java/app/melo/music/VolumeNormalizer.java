package app.melo.music;

import androidx.media3.common.C;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.common.audio.BaseAudioProcessor;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** Streaming PCM level control; no file downloads, metadata dependence or volume-slider changes. */
final class VolumeNormalizer extends BaseAudioProcessor {
    volatile boolean enabled = true;
    volatile boolean processingPcm;
    volatile long processedFrames;
    volatile double appliedGain = 1;
    private double gain = 1;

    @Override protected AudioProcessor.AudioFormat onConfigure(AudioProcessor.AudioFormat format) {
        // An optional effect must never reject a decoder/output format. NOT_SET makes
        // Media3 skip this processor while preserving the rest of its audio pipeline.
        return supports(format) ? format : AudioProcessor.AudioFormat.NOT_SET;
    }

    private static boolean supports(AudioProcessor.AudioFormat format) {
        return format.encoding == C.ENCODING_PCM_16BIT && format.channelCount > 0
                && format.channelCount <= 32 && format.sampleRate > 0;
    }

    @Override public void queueInput(ByteBuffer input) {
        int bytes = input.remaining();
        if (bytes == 0) return;
        ByteBuffer output = replaceOutputBuffer(bytes).order(ByteOrder.nativeOrder());
        int channels = inputAudioFormat.channelCount, frameBytes = channels * 2;
        // Stay in the configured chain even when switched off, so enabling during
        // playback takes effect without rebuilding the sink or interrupting audio.
        // Unexpected/non-frame-aligned data is copied intact, never interpreted.
        if (!enabled || !supports(inputAudioFormat) || bytes % frameBytes != 0) {
            output.put(input).flip(); gain = appliedGain = 1; return;
        }
        ByteBuffer probe = input.duplicate().order(ByteOrder.nativeOrder());
        double squares = 0; int samples = 0;
        while (probe.remaining() >= 2) { double value = probe.getShort() / 32768.0; squares += value * value; samples++; }
        double rms = Math.sqrt(squares / Math.max(1, samples));
        // A silence gate avoids lifting silence/noise. Gain is bounded to protect dynamics.
        double target = rms < 0.003 ? 1 : Math.max(0.25, Math.min(4, 0.126 / rms));
        double coefficient = 1 - Math.exp(-1.0 / (inputAudioFormat.sampleRate * (target < gain ? 0.02 : 1.5)));
        // Read a view so the codec/sink's buffer byte order stays untouched.
        ByteBuffer pcm = input.duplicate().order(ByteOrder.nativeOrder());
        double lastFrameGain = gain;
        while (pcm.remaining() >= frameBytes) {
            gain += (target - gain) * coefficient;
            int position = pcm.position(); double peak = 0;
            for (int channel = 0; channel < channels; channel++) peak = Math.max(peak, Math.abs(pcm.getShort(position + channel * 2) / 32768.0));
            double frameGain = peak > 0 ? Math.min(gain, 0.97 / peak) : gain;
            for (int channel = 0; channel < channels; channel++) output.putShort((short)Math.max(-32768, Math.min(32767, Math.round(pcm.getShort() * frameGain))));
            lastFrameGain = frameGain;
        }
        input.position(input.limit());
        processedFrames += bytes / frameBytes;
        appliedGain = lastFrameGain;
        output.flip();
    }
    @Override protected void onFlush() {
        gain = appliedGain = 1; processedFrames = 0; processingPcm = supports(inputAudioFormat);
    }
    @Override protected void onReset() {
        gain = appliedGain = 1; processedFrames = 0; processingPcm = false;
    }
}
