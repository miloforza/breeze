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
import java.io.File;
import java.io.FileInputStream;
import java.nio.charset.StandardCharsets;
import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

/** Short isolated-emulator policy test: actual offline decoding, controlled candidate metadata. */
public final class AutoplayPolicyIntegrationTest {
    private final Instrumentation instrument=InstrumentationRegistry.getInstrumentation();
    private void main(Runnable task){instrument.runOnMainSync(task);}
    private JSONObject track(int number){return PlaybackService.object("id",String.format(java.util.Locale.ROOT,"breezeqa%03d",number),"title","Native policy fixture "+number,"artist","Native QA Artist","source","youtube","kind","music","duration",36,"catalog",PlaybackService.object("provider","youtube-music","recordingType","audio","evidence","catalog-song","artists",new JSONArray().put(PlaybackService.object("id","UCaaaaaaaaaaaaaaaaaaaaaa","name","Native QA Artist"))));}
    private JSONObject snapshot()throws Exception{AtomicReference<JSONObject> output=new AtomicReference<>();main(()->{PlaybackService.instance.emit();try{output.set(new JSONObject(PlaybackService.latestSnapshot));}catch(Exception invalid){throw new RuntimeException(invalid);}});return output.get();}
    private String shell(String command)throws Exception{try(ParcelFileDescriptor descriptor=instrument.getUiAutomation().executeShellCommand(command);FileInputStream input=new FileInputStream(descriptor.getFileDescriptor());ByteArrayOutputStream bytes=new ByteArrayOutputStream()){input.transferTo(bytes);return bytes.toString(StandardCharsets.UTF_8.name());}}
    private JSONObject awaitAudio(String id)throws Exception{JSONObject value=null;for(int i=0;i<150;i++){value=snapshot();if(value.optString("trackId").equals(id)&&value.optBoolean("playing")&&value.optDouble("currentTime")>.25)return value;SystemClock.sleep(100);}fail("Fixture did not decode: "+id+" "+value);return value;}
    @Test public void repeatedScreenOffNextKeepsCatalogSongsAndFeedbackPolicy()throws Exception{
        Context context=instrument.getTargetContext();Activity activity=instrument.startActivitySync(new Intent(context,MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));for(int i=0;i<100&&PlaybackService.instance==null;i++)SystemClock.sleep(100);PlaybackService service=PlaybackService.instance;assertNotNull(service);
        DownloadStore store=DownloadStore.get(context);JSONObject settings=new JSONObject(store.snapshot().getJSONObject("settings").toString());Set<String> created=new HashSet<>();MediaController controller=null;NativeAutoplay.Provider previous=service.autoplayProvider;
        try{
            main(()->{service.stopPlayback();service.player.setVolume(.01f);});store.command(PlaybackService.object("action","configure","settings",PlaybackService.object("cacheEnabled",true)));
            byte[] audio;try(java.io.InputStream input=context.getAssets().open("audio/first-light.wav")){audio=input.readAllBytes();}
            for(int i=0;i<4;i++){JSONObject item=track(i);String id=item.getString("id");assertNull("Fixture id already exists",store.local(id));File file=new File(context.getCacheDir(),id+".wav");java.nio.file.Files.write(file.toPath(),audio);assertTrue(store.importPlayback(item,"high","Fixture WAV",file,audio.length));created.add(id);}
            JSONObject generic=track(4),dismissed=track(5),other=track(6),video=track(7);generic.remove("catalog");other.put("artist","Other creator");other.getJSONObject("catalog").put("artists",new JSONArray().put(PlaybackService.object("id","UCbbbbbbbbbbbbbbbbbbbbbb","name","Other creator")));video.getJSONObject("catalog").put("recordingType","video").put("evidence","catalog-video");JSONArray candidates=new JSONArray().put(generic).put(dismissed).put(other).put(video).put(track(1)).put(track(1)).put(track(2)).put(track(3)).put(track(0));
            main(()->service.autoplayProvider=(seed,policy)->new JSONArray(candidates.toString()));JSONObject seed=track(0);CountDownLatch ready=new CountDownLatch(1);AtomicReference<String> failure=new AtomicReference<>();
            main(()->service.play(PlaybackService.object("id",seed.optString("id"),"track",seed,"queue",new JSONArray().put(seed),"index",0,"quality","high","autoplay",false,"repeat","off"),ready::countDown,error->{failure.set(error);ready.countDown();}));assertTrue(ready.await(10,TimeUnit.SECONDS));assertNull(failure.get());awaitAudio(seed.getString("id"));
            controller=new MediaController.Builder(context,new SessionToken(context,new ComponentName(context,PlaybackService.class))).buildAsync().get(15,TimeUnit.SECONDS);MediaController media=controller;
            main(()->{service.sessionPlayer.addListener(new Player.Listener(){@Override public void onAvailableCommandsChanged(Player.Commands commands){Log.i("BreezeAutoplayPolicyQA","native-command-event Next="+commands.contains(Player.COMMAND_SEEK_TO_NEXT)+" ownerNext="+service.canNext());}});media.addListener(new Player.Listener(){@Override public void onAvailableCommandsChanged(Player.Commands commands){Log.i("BreezeAutoplayPolicyQA","controller-command-event Next="+commands.contains(Player.COMMAND_SEEK_TO_NEXT));}});});
            main(activity::finish);instrument.waitForIdleSync();long revision=snapshot().getLong("queueRevision");AtomicReference<Boolean> accepted=new AtomicReference<>();main(()->accepted.set(service.setQueue(PlaybackService.object("sync",true,"baseQueueRevision",revision,"autoplay",true,"autoplayContext",PlaybackService.object("dismissedIds",new JSONArray().put(dismissed.optString("id"))))).optBoolean("accepted")));assertTrue(accepted.get());shell("input keyevent 223");
            for(int i=1;i<4;i++){
                AtomicReference<Boolean> available=new AtomicReference<>();AtomicReference<String> commandState=new AtomicReference<>();
                for(int poll=0;poll<50;poll++){main(()->{available.set(media.isCommandAvailable(Player.COMMAND_SEEK_TO_NEXT));commandState.set("owner="+service.canNext()+" native="+service.sessionPlayer.isCommandAvailable(Player.COMMAND_SEEK_TO_NEXT)+" controller="+media.getAvailableCommands()+" connected="+media.isConnected());});if(Boolean.TRUE.equals(available.get()))break;if(poll==0)Log.i("BreezeAutoplayPolicyQA","Waiting for Next command propagation "+commandState.get()+" snapshot="+snapshot());SystemClock.sleep(100);}
                assertTrue("Next unavailable at transition "+i+" "+commandState.get()+" snapshot="+snapshot(),Boolean.TRUE.equals(available.get()));main(media::seekToNext);JSONObject played=awaitAudio(track(i).getString("id"));assertTrue(NativeAutoplay.musicSong(played.getJSONObject("track")));JSONArray queue=played.getJSONArray("queue");Set<String> unique=new HashSet<>();for(int j=0;j<queue.length();j++){JSONObject item=queue.getJSONObject(j);assertTrue(item.toString(),NativeAutoplay.musicSong(item));assertTrue("Duplicate automatic recording",unique.add(item.getString("id")));assertFalse(item.getString("id").equals(dismissed.getString("id")));}SystemClock.sleep(1000);assertTrue(snapshot().getBoolean("playing"));
            }
            assertTrue(shell("dumpsys activity services app.melo.music").contains("isForeground=true"));Log.i("BreezeAutoplayPolicyQA",PlaybackService.object("passed",true,"controlledCatalogCandidates",true,"screenOffTransitions",3,"actualOfflineDecode",true,"genericVideoRejected",true,"wrongCreatorRejected",true,"dismissalHonored",true,"queueDuplicatesExcluded",true).toString());
        }finally{if(controller!=null){MediaController media=controller;main(media::release);}main(()->{service.autoplayProvider=previous;service.stopPlayback();});for(String id:created)store.command(PlaybackService.object("action","remove","id",id));store.command(PlaybackService.object("action","configure","settings",settings));shell("input keyevent 224");}
    }
}
