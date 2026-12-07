package app.melo.music;

import static org.junit.Assert.*;
import androidx.media3.common.C;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.common.audio.AudioProcessingPipeline;
import androidx.media3.common.audio.ToInt16PcmAudioProcessor;
import androidx.media3.exoplayer.audio.DefaultAudioSink;
import com.google.common.collect.ImmutableList;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import android.app.Application;

@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class)
public final class VolumeNormalizerTest {
    private VolumeNormalizer processor() throws Exception {
        VolumeNormalizer p=new VolumeNormalizer();p.configure(new AudioProcessor.AudioFormat(48000,2,C.ENCODING_PCM_16BIT));p.flush();return p;
    }
    private ByteBuffer tone(double amplitude,int frames) {
        ByteBuffer b=ByteBuffer.allocateDirect(frames*4).order(ByteOrder.LITTLE_ENDIAN);
        for(int i=0;i<frames;i++){short sample=(short)Math.round(Math.sin(i*2*Math.PI*1000/48000)*32767*amplitude);b.putShort(sample).putShort(sample);}b.flip();return b;
    }
    private double settled(double amplitude,boolean enabled) throws Exception {
        VolumeNormalizer p=processor();p.enabled=enabled;double squares=0;int count=0;
        for(int block=0;block<400;block++){p.queueInput(tone(amplitude,480));ByteBuffer out=p.getOutput().order(ByteOrder.LITTLE_ENDIAN);while(out.hasRemaining()){double value=out.getShort()/32768.0;if(block>=350){squares+=value*value;count++;}}}
        return Math.sqrt(squares/count);
    }
    @Test public void defaultOnReducesDifferenceBetweenQuietAndLoudAudio() throws Exception {
        assertTrue(processor().enabled);
        double quiet=settled(.10,true),loud=settled(.8,true);assertTrue(quiet>.09);assertTrue(loud/quiet<1.6);
        assertTrue(settled(.8,false)/settled(.10,false)>7.5);
    }
    @Test public void disablingIsByteExactAndStereoRemainsAligned() throws Exception {
        VolumeNormalizer p=processor();p.enabled=false;ByteBuffer input=tone(.8,480);byte[] expected=new byte[input.remaining()];input.duplicate().get(expected);p.queueInput(input);ByteBuffer result=p.getOutput();byte[] actual=new byte[result.remaining()];result.get(actual);assertArrayEquals(expected,actual);
    }
    @Test public void outputNeverClipsAndSilenceStaysSilent() throws Exception {
        VolumeNormalizer p=processor();p.queueInput(tone(1,480));ByteBuffer out=p.getOutput().order(ByteOrder.LITTLE_ENDIAN);while(out.hasRemaining())assertTrue(Math.abs((int)out.getShort())<=31785);
        p.queueInput(tone(0,480));out=p.getOutput();while(out.hasRemaining())assertEquals(0,out.get());
    }
    @Test public void unsupportedFormatsBypassInsteadOfFailingPlayback() throws Exception {
        VolumeNormalizer p=new VolumeNormalizer();
        for(int encoding:new int[]{C.ENCODING_PCM_FLOAT,C.ENCODING_PCM_24BIT,C.ENCODING_PCM_32BIT}){
            assertEquals(AudioProcessor.AudioFormat.NOT_SET,p.configure(new AudioProcessor.AudioFormat(48000,2,encoding)));
            assertFalse(p.isActive());p.flush();assertFalse(p.processingPcm);
        }
        p.configure(new AudioProcessor.AudioFormat(44100,1,C.ENCODING_PCM_16BIT));p.flush();
        assertTrue(p.isActive());assertTrue(p.processingPcm);
    }
    @Test public void liveToggleRetainsPipelineAndBypassIsExact() throws Exception {
        VolumeNormalizer p=processor();p.queueInput(tone(.8,480));p.getOutput();
        long processed=p.processedFrames;assertEquals(480,processed);
        p.enabled=false;assertTrue(p.isActive());
        ByteBuffer input=tone(.8,480);byte[] expected=new byte[input.remaining()];input.duplicate().get(expected);
        p.queueInput(input);byte[] actual=new byte[expected.length];p.getOutput().get(actual);
        assertArrayEquals(expected,actual);assertEquals(processed,p.processedFrames);assertEquals(1,p.appliedGain,0);
        p.enabled=true;p.queueInput(tone(.8,480));p.getOutput();
        assertEquals(processed+480,p.processedFrames);assertTrue(p.appliedGain<1);
    }
    @Test public void normalizesThroughMedia3DefaultChainAndPcmConversion() throws Exception {
        VolumeNormalizer p=new VolumeNormalizer();
        AudioProcessor[] chain=new DefaultAudioSink.DefaultAudioProcessorChain(p).getAudioProcessors();
        AudioProcessingPipeline pipeline=new AudioProcessingPipeline(ImmutableList.<AudioProcessor>builder()
                .add(new ToInt16PcmAudioProcessor()).add(chain).build());
        AudioProcessor.AudioFormat output=pipeline.configure(new AudioProcessor.AudioFormat(48000,2,C.ENCODING_PCM_FLOAT));
        assertEquals(C.ENCODING_PCM_16BIT,output.encoding);pipeline.flush();
        ByteBuffer input=ByteBuffer.allocateDirect(480*8).order(ByteOrder.nativeOrder());
        for(int i=0;i<480;i++)input.putFloat(.8f).putFloat(.4f);input.flip();
        pipeline.queueInput(input);ByteBuffer result=pipeline.getOutput().order(ByteOrder.nativeOrder());
        assertFalse(input.hasRemaining());assertEquals(480*4,result.remaining());
        while(result.hasRemaining()){
            int left=result.getShort(),right=result.getShort();assertEquals(left,right*2,2);
        }
        assertTrue(p.processingPcm);assertEquals(480,p.processedFrames);
        pipeline.queueEndOfStream();pipeline.getOutput();assertTrue(pipeline.isEnded());pipeline.reset();
    }
    @Test public void malformedFrameBypassAndSeekFlushStaySafe() throws Exception {
        VolumeNormalizer p=processor();
        ByteBuffer partial=ByteBuffer.allocateDirect(3);partial.put(new byte[]{12,34,56});partial.flip();
        p.queueInput(partial);byte[] actual=new byte[3];p.getOutput().get(actual);
        assertArrayEquals(new byte[]{12,34,56},actual);assertEquals(0,p.processedFrames);
        ByteBuffer input=tone(.8,480).order(ByteOrder.BIG_ENDIAN);p.queueInput(input);p.getOutput();
        assertEquals(ByteOrder.BIG_ENDIAN,input.order());assertEquals(480,p.processedFrames);
        p.flush();assertEquals(0,p.processedFrames);assertEquals(1,p.appliedGain,0);
        p.queueInput(tone(.8,480));assertEquals(480*4,p.getOutput().remaining());
    }
}
