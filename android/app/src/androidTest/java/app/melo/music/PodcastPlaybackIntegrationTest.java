package app.melo.music;

import static org.junit.Assert.*;
import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.os.SystemClock;
import android.util.Log;
import androidx.media3.common.MediaItem;
import androidx.test.platform.app.InstrumentationRegistry;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

/** Real RSS, decoder, range seeking, background progress, and protected offline playback on emulator. */
public final class PodcastPlaybackIntegrationTest {
    private final Instrumentation instrumentation=InstrumentationRegistry.getInstrumentation();
    private PlaybackService service;
    private JSONObject playerState() {
        AtomicReference<JSONObject> state=new AtomicReference<>();instrumentation.runOnMainSync(()->{MediaItem item=service.player.getCurrentMediaItem();state.set(PlaybackService.object("playing",service.player.isPlaying(),"position",service.player.getCurrentPosition(),"duration",service.player.getDuration(),"uriScheme",item==null||item.localConfiguration==null?"":item.localConfiguration.uri.getScheme()));});return state.get();
    }
    private void play(JSONObject track,long resume)throws Exception {
        CountDownLatch ready=new CountDownLatch(1);AtomicReference<String> error=new AtomicReference<>();
        instrumentation.runOnMainSync(()->service.play(PlaybackService.object("id",track.optString("id"),"track",track,"quality","low","resumeAtMs",resume),ready::countDown,failure->{error.set(failure);ready.countDown();}));
        assertTrue("Podcast did not resolve",ready.await(45,TimeUnit.SECONDS));assertNull(error.get());
    }
    @Test public void realRssPodcastSeeksPersistsInBackgroundAndPlaysSavedFile()throws Exception {
        Context context=instrumentation.getTargetContext();Activity activity=instrumentation.startActivitySync(new Intent(context,MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        instrumentation.runOnMainSync(()->{try{java.lang.reflect.Field f=MainActivity.class.getDeclaredField("web");f.setAccessible(true);android.webkit.WebView web=(android.webkit.WebView)f.get(activity);web.stopLoading();web.getSettings().setJavaScriptEnabled(false);}catch(Exception error){throw new RuntimeException(error);}});
        for(int i=0;i<100&&service==null;i++){AtomicReference<PlaybackService> ref=new AtomicReference<>();instrumentation.runOnMainSync(()->ref.set(PlaybackService.instance));service=ref.get();if(service==null)SystemClock.sleep(100);}assertNotNull(service);
        DownloadStore store=DownloadStore.get(context);store.command(PlaybackService.object("action","configure","settings",PlaybackService.object("wifiOnly",false,"preparationEnabled",false)));
        String feedUrl=InstrumentationRegistry.getArguments().getString("podcastFeedUrl","https://feeds.npr.org/500005/podcast.xml");
        JSONObject feed=PodcastFeeds.get(context).command(PlaybackService.object("action","import","url",feedUrl)).getJSONObject("feed");JSONArray episodes=feed.getJSONArray("episodes");JSONObject track=episodes.getJSONObject(0);
        for(int i=1;i<episodes.length();i++){JSONObject item=episodes.getJSONObject(i);long n=item.getJSONObject("podcast").optLong("byteLength");if(n>0&&(track.getJSONObject("podcast").optLong("byteLength")<=0||n<track.getJSONObject("podcast").optLong("byteLength")))track=item;}
        String id=track.getString("id");final JSONObject selected=track;long began=SystemClock.elapsedRealtime();
        try {
            instrumentation.runOnMainSync(()->service.player.setVolume(0.05f));play(track,0);
            JSONObject online=null;for(int i=0;i<180;i++){online=playerState();if(online.optBoolean("playing")&&online.optLong("position")>3000)break;SystemClock.sleep(250);}assertTrue("Podcast audio did not decode: "+online,online.getBoolean("playing"));assertTrue(online.getLong("position")>3000);
            long seek=Math.min(35000,Math.max(5000,online.getLong("duration")/3)),closedAt=System.currentTimeMillis();instrumentation.runOnMainSync(()->{service.player.seekTo(seek);activity.finish();});
            boolean advancedInBackground=false;for(int i=0;i<140;i++){JSONObject record=ProfileSyncStore.get(context).read().getJSONObject("document").getJSONObject("records").optJSONObject("resume/"+id);JSONObject value=record==null?null:record.optJSONObject("value");if(value!=null&&value.optLong("updatedAt")>=closedAt+10_000&&value.optDouble("position")>=(seek+3000)/1000.0){advancedInBackground=true;break;}SystemClock.sleep(250);}assertTrue("Background service did not periodically advance podcast resume after activity closed",advancedInBackground);
            JSONObject afterSeek=null;for(int i=0;i<120;i++){afterSeek=playerState();if(afterSeek.optBoolean("playing")&&afterSeek.optLong("position")>=seek+1000)break;SystemClock.sleep(250);}assertTrue("Podcast seek did not advance: "+afterSeek,afterSeek.optLong("position")>=seek+1000);
            long duration=afterSeek.optLong("duration"),completionSeekAt=System.currentTimeMillis();assertTrue("Real podcast duration is unavailable",duration>seek+2000);instrumentation.runOnMainSync(()->service.player.seekTo(duration-1000));
            JSONObject completed=null;for(int i=0;i<120;i++){completed=ProfileSyncStore.get(context).read().getJSONObject("document").getJSONObject("records").optJSONObject("completed/"+id);if(completed!=null&&completed.optLong("value")>=completionSeekAt&&PodcastProgress.get(context).resumeAtMs(selected)==0)break;SystemClock.sleep(250);}assertNotNull("Natural end did not persist completed state",completed);assertTrue("Completion marker was stale",completed.optLong("value")>=completionSeekAt);assertEquals(0,PodcastProgress.get(context).resumeAtMs(track));
            store.command(PlaybackService.object("action","add","track",track,"quality","low"));JSONObject offline=null;
            for(int i=0;i<600;i++){offline=store.local(id);if(offline!=null)break;JSONObject status=store.snapshot();if(i%40==0)Log.i("BreezePodcastQA","download "+status);SystemClock.sleep(250);}assertNotNull("Podcast offline transfer did not complete: "+store.snapshot(),offline);assertTrue(offline.getBoolean("saved"));assertEquals("podcast",offline.getJSONObject("track").getString("source"));
            store.command(PlaybackService.object("action","clearCache"));assertNotNull("Cache clear removed saved podcast",store.local(id));play(track,20000);
            JSONObject local=null;for(int i=0;i<100;i++){local=playerState();if(local.optBoolean("playing")&&local.optLong("position")>22000)break;SystemClock.sleep(250);}assertEquals("file",local.getString("uriScheme"));assertTrue("Saved MP3 did not decode and advance",local.getBoolean("playing"));assertTrue(local.getLong("position")>22000);
            Log.i("BreezePodcastQA",PlaybackService.object("passed",true,"feed",feedUrl,"episodeId",id,"feedEpisodes",episodes.length(),"actualDecoder",online,"seekPosition",afterSeek.optLong("position"),"backgroundResume",true,"completionPersisted",true,"savedBytes",offline.optLong("bytes"),"offlineDecoder",local,"elapsedMs",SystemClock.elapsedRealtime()-began).toString());
        } finally {instrumentation.runOnMainSync(()->service.stopPlayback());}
    }
    @Test public void dormantSharingStaysOffAndLocalProgressSurvivesRestart()throws Exception {
        Context context=instrumentation.getTargetContext();
        assertFalse(BuildConfig.PROFILE_SYNC_ENABLED);assertFalse(BuildConfig.REMOTE_CONTROL_ENABLED);
        String xml="<rss><channel><title>Local QA</title><item><title>Episode</title><guid>gate-progress-qa</guid><enclosure url='https://example.com/local.mp3' type='audio/mpeg'/></item></channel></rss>";
        JSONObject track=PodcastFeeds.parse(xml,"https://example.com/gate.xml").getJSONArray("episodes").getJSONObject(0);String id=track.getString("id");
        PodcastProgress.get(context).playbackProgress(track,42.5,100,false);PodcastProgress restarted=new PodcastProgress(context);
        assertEquals(42500,restarted.resumeAtMs(track));assertEquals(42.5,restarted.localPlaybackProgress().getJSONObject("resume").getJSONObject(id).getDouble("position"),0.001);
        restarted.playbackProgress(track,100,100,true);PodcastProgress completed=new PodcastProgress(context);assertEquals(0,completed.resumeAtMs(track));assertTrue(completed.localPlaybackProgress().getJSONObject("completedEpisodes").has(id));
        assertFalse(ProfileSyncStore.get(context).read().getBoolean("enabled"));Log.i("BreezePodcastQA",PlaybackService.object("sharingDormantPassed",true,"localResumePersisted",true,"localCompletionPersisted",true).toString());
    }
    @Test public void retiredProfileWorkIsCancelledWithoutTouchingDownloads()throws Exception {
        Context context=instrumentation.getTargetContext();androidx.work.WorkManager wm=androidx.work.WorkManager.getInstance(context);
        context.getSharedPreferences("breeze-retired",Context.MODE_PRIVATE).edit().clear().commit();
        // Stand-ins for work an older release scheduled under the archived profile worker's unique names.
        androidx.work.OneTimeWorkRequest immediate=new androidx.work.OneTimeWorkRequest.Builder(AudioDownloadWorker.class).setInitialDelay(1,TimeUnit.DAYS).build();
        androidx.work.PeriodicWorkRequest periodic=new androidx.work.PeriodicWorkRequest.Builder(AudioDownloadWorker.class,15,TimeUnit.MINUTES).setInitialDelay(1,TimeUnit.DAYS).build();
        androidx.work.OneTimeWorkRequest download=new androidx.work.OneTimeWorkRequest.Builder(AudioDownloadWorker.class).setInitialDelay(1,TimeUnit.DAYS).build();
        wm.enqueueUniqueWork("breeze-profile-immediate",androidx.work.ExistingWorkPolicy.REPLACE,immediate).getResult().get(10,TimeUnit.SECONDS);
        wm.enqueueUniquePeriodicWork("breeze-profile-periodic",androidx.work.ExistingPeriodicWorkPolicy.UPDATE,periodic).getResult().get(10,TimeUnit.SECONDS);
        wm.enqueueUniqueWork("breeze-download-gate-instrumentation",androidx.work.ExistingWorkPolicy.REPLACE,download).getResult().get(10,TimeUnit.SECONDS);
        try {
            PodcastProgress.retireDeviceSync(context);
            androidx.work.WorkInfo old=null,repeating=null;
            for(int i=0;i<100;i++){old=wm.getWorkInfoById(immediate.getId()).get();repeating=wm.getWorkInfoById(periodic.getId()).get();if(old.getState()==androidx.work.WorkInfo.State.CANCELLED&&repeating.getState()==androidx.work.WorkInfo.State.CANCELLED)break;SystemClock.sleep(50);}
            assertEquals(androidx.work.WorkInfo.State.CANCELLED,old.getState());assertEquals(androidx.work.WorkInfo.State.CANCELLED,repeating.getState());assertEquals(androidx.work.WorkInfo.State.ENQUEUED,wm.getWorkInfoById(download.getId()).get().getState());
            Log.i("BreezePodcastQA",PlaybackService.object("legacyWorkGatePassed",true,"oldImmediateCancelled",true,"oldPeriodicCancelled",true,"downloadUntouched",true).toString());
        } finally {wm.cancelUniqueWork("breeze-download-gate-instrumentation").getResult().get(10,TimeUnit.SECONDS);}
    }
}
