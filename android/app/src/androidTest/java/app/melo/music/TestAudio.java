package app.melo.music;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;

final class TestAudio {
    private TestAudio() {}

    static byte[] wav() {
        int sampleRate = 22050;
        int samples = sampleRate * 36;
        int pcmBytes = samples * Short.BYTES;
        ByteBuffer bytes = ByteBuffer.allocate(44 + pcmBytes).order(ByteOrder.LITTLE_ENDIAN);
        fourCC(bytes, "RIFF");
        bytes.putInt(36 + pcmBytes);
        fourCC(bytes, "WAVE");
        fourCC(bytes, "fmt ");
        bytes.putInt(16).putShort((short) 1).putShort((short) 1);
        bytes.putInt(sampleRate).putInt(sampleRate * Short.BYTES);
        bytes.putShort((short) Short.BYTES).putShort((short) 16);
        fourCC(bytes, "data");
        bytes.putInt(pcmBytes);
        for (int i = 0; i < samples; i++) {
            bytes.putShort((short) (400 * Math.sin(2 * Math.PI * 440 * i / sampleRate)));
        }
        return bytes.array();
    }

    private static void fourCC(ByteBuffer bytes, String name) {
        bytes.put(name.getBytes(StandardCharsets.US_ASCII));
    }
}
