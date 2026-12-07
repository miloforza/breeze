package app.melo.music;

import static org.junit.Assert.*;
import android.app.Activity;
import android.app.Instrumentation;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.os.ParcelFileDescriptor;
import android.os.SystemClock;
import android.util.Log;
import androidx.media3.common.Player;
import androidx.media3.session.MediaController;
import androidx.media3.session.SessionToken;
import androidx.test.platform.app.InstrumentationRegistry;
import java.io.ByteArrayOutputStream;
import java.io.FileInputStream;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

/** Native service and IPC controller; no WebView is alive during screen-off Next. */
public final class PlaybackBackgroundIntegrationTest {
    private final Instrumentation instrument=InstrumentationRegistry.getInstrumentation();
    private void main(Runnable task) { instrument.runOnMainSync(task); }
    private JSONObject snapshot()throws Exception { AtomicReference<JSONObject> result=new AtomicReference<>();main(()->{PlaybackService.instance.emit();try{result.set(new JSONObject(PlaybackService.latestSnapshot));}catch(Exception e){throw new RuntimeException(e);}});return result.get(); }
    private String shell(String command)throws Exception {try(ParcelFileDescriptor fd=instrument.getUiAutomation().executeShellCommand(command);FileInputStream in=new FileInputStream(fd.getFileDescriptor());ByteArrayOutputStream out=new ByteArrayOutputStream()){in.transferTo(out);return out.toString(StandardCharsets.UTF_8.name());}}
    @Test public void screenOffNextUsesRelatedNativeAutoplayAndStaleUiCannotEraseIt()throws Exception {
        Context context=instrument.getTargetContext();Activity activity=instrument.startActivitySync(new Intent(context,MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        for(int i=0;i<100&&PlaybackService.instance==null;i++)SystemClock.sleep(100);PlaybackService service=PlaybackService.instance;assertNotNull(service);
        CountDownLatch lookup=new CountDownLatch(1),release=new CountDownLatch(1);AtomicReference<String> failure=new AtomicReference<>();MediaController controller=null;
        try {
            main(()->{service.stopPlayback();service.player.setVolume(.01f);service.autoplayProvider=(seed,policy)->{lookup.countDown();if(!release.await(30,TimeUnit.SECONDS))throw new IllegalStateException("Test lookup gate timed out");return NativeAutoplay.load(context,seed,policy);};});
            JSONObject seed=MusicCatalog.search("Rick Astley Never Gonna Give You Up","songs",null,"standard").getJSONArray("tracks").getJSONObject(0);String originalId=seed.getString("id");CountDownLatch ready=new CountDownLatch(1);
            main(()->service.play(PlaybackService.object("id",originalId,"track",seed,"queue",new JSONArray().put(seed),"index",0,"quality","low","autoplay",true,"repeat","off"),ready::countDown,error->{failure.set(error);ready.countDown();}));assertTrue(ready.await(45,TimeUnit.SECONDS));assertNull(failure.get());
            JSONObject before=null;for(int i=0;i<150;i++){before=snapshot();if(before.optBoolean("playing")&&before.optDouble("currentTime")>3)break;SystemClock.sleep(100);}assertTrue("Native seed did not decode",before.getBoolean("playing"));assertTrue(lookup.await(5,TimeUnit.SECONDS));long oldRevision=before.getLong("queueRevision");assertEquals(1,before.getJSONArray("queue").length());
            controller=new MediaController.Builder(context,new SessionToken(context,new ComponentName(context,PlaybackService.class))).buildAsync().get(15,TimeUnit.SECONDS);final MediaController media=controller;AtomicReference<Boolean> nextAvailable=new AtomicReference<>();main(()->nextAvailable.set(media.isCommandAvailable(Player.COMMAND_SEEK_TO_NEXT)));assertTrue("One-item autoplay session does not advertise Next",nextAvailable.get());
            main(activity::finish);shell("input keyevent 223");SystemClock.sleep(6000);JSONObject off=snapshot();assertTrue("Audio stopped after Activity/WebView destruction and screen off",off.getBoolean("playing"));assertTrue(off.getDouble("currentTime")>before.getDouble("currentTime")+3);
            assertTrue("Playing service lost foreground status",shell("dumpsys activity services app.melo.music").contains("isForeground=true"));
            main(media::seekToNext);SystemClock.sleep(200);assertTrue("Pending native Next is not buffering",service.awaitingNativeAudio());assertTrue("Related lookup dropped foreground service",shell("dumpsys activity services app.melo.music").contains("isForeground=true"));release.countDown();
            JSONObject after=null;for(int i=0;i<600;i++){after=snapshot();if(!after.optString("trackId").equals(originalId)&&after.optBoolean("playing")&&after.optDouble("currentTime")>2)break;SystemClock.sleep(100);}
            assertNotEquals("System Next did not select a related recording",originalId,after.getString("trackId"));assertTrue("Related recording did not decode with screen off",after.getBoolean("playing"));assertTrue(after.getDouble("currentTime")>2);assertEquals("music",after.getJSONObject("track").getString("kind"));
            double relatedPosition=after.getDouble("currentTime");String relatedId=after.getString("trackId");for(int i=0;i<35;i++){SystemClock.sleep(1000);JSONObject ongoing=snapshot();assertFalse("Background service cleared its queue mid-track",ongoing.getJSONArray("queue").length()==0);assertFalse("Background service lost current recording",ongoing.getString("trackId").isEmpty());}after=snapshot();assertTrue("Related audio stopped mid-track with screen off",after.getBoolean("playing"));assertTrue("Screen-off audio did not keep advancing",!relatedId.equals(after.getString("trackId"))||after.getDouble("currentTime")>relatedPosition+30);
            String selectedId=after.getString("trackId");int count=after.getJSONArray("queue").length();main(()->service.setQueue(PlaybackService.object("sync",true,"baseQueueRevision",oldRevision,"tracks",new JSONArray(),"index",-1,"autoplay",false)));JSONObject guarded=snapshot();assertEquals(selectedId,guarded.getString("trackId"));assertEquals(count,guarded.getJSONArray("queue").length());assertTrue(guarded.getBoolean("playing"));
            main(media::pause);SystemClock.sleep(500);JSONObject paused=snapshot();SystemClock.sleep(1200);assertFalse(snapshot().getBoolean("playing"));assertEquals(paused.getDouble("currentTime"),snapshot().getDouble("currentTime"),.2);
            Log.i("BreezeBackgroundQA",PlaybackService.object("passed",true,"activityDestroyed",true,"screenOffDecoder",true,"sustainedRelatedScreenOffSeconds",35,"oneItemNextAdvertised",true,"nativeRelatedNext",true,"foregroundDuringLookup",true,"staleSyncRejected",true,"explicitPauseHonored",true,"seedId",originalId,"relatedId",selectedId,"queueEntries",count).toString());
        } finally {release.countDown();if(controller!=null){MediaController media=controller;main(media::release);}main(service::stopPlayback);shell("input keyevent 224");}
    }
}
