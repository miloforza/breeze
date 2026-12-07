package app.melo.music;

import static org.junit.Assert.*;
import android.app.Application;
import android.content.Context;
import android.util.AtomicFile;
import androidx.work.Configuration;
import androidx.work.testing.WorkManagerTestInitHelper;
import java.io.File;
import java.io.FileOutputStream;
import java.net.InetAddress;
import java.nio.charset.StandardCharsets;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class,shadows=OfflineLibraryTest.PosixAtomicFileShadow.class)
public final class PodcastProfileTest {
    @Test public void servicePersistsYoutubeEpisodeProgressThroughTheRealNativeHook() throws Exception {
        PlaybackService service=org.robolectric.Robolectric.buildService(PlaybackService.class).create().get();
        try {
            JSONObject episode=PlaybackService.object("id","abcdefghijk","source","youtube","kind","podcasts","title","Episode","duration",600,"podcast",PlaybackService.object("provider","youtube-music","evidence","catalog-episode"));
            java.lang.reflect.Field field=PlaybackService.class.getDeclaredField("track");field.setAccessible(true);field.set(service,episode);
            service.player.setMediaItem(new androidx.media3.common.MediaItem.Builder().setMediaId("abcdefghijk").setUri("asset:///audio/first-light.wav").build());service.player.seekTo(42500);
            java.lang.reflect.Method persist=PlaybackService.class.getDeclaredMethod("persistProfileProgress",boolean.class);persist.setAccessible(true);persist.invoke(service,false);
            java.lang.reflect.Field writes=PlaybackService.class.getDeclaredField("profileWrites");writes.setAccessible(true);((java.util.concurrent.ExecutorService)writes.get(service)).submit(()->{}).get();
            assertEquals(42500,PodcastProgress.get(context).resumeAtMs(episode));assertFalse(ProfileSyncStore.get(context).read().getBoolean("enabled"));
        } finally { service.onDestroy(); }
    }
    @Test public void youtubeCatalogueEpisodesRetainLocalResumeAlongsideRss() throws Exception {
        PodcastProgress manager=new PodcastProgress(context);
        JSONObject track=PlaybackService.object("id","abcdefghijk","source","youtube","kind","podcasts","title","Episode","podcast",PlaybackService.object("provider","youtube-music","evidence","catalog-episode","show",PlaybackService.object("id","MPSPPLrAXtmErZgOdP_8GztsuKi9nrraNbKKp4","title","Show")));
        manager.playbackProgress(track,123,600,false);assertEquals(123000,manager.resumeAtMs(track));
        PodcastProgress restarted=new PodcastProgress(context);assertEquals(123000,restarted.resumeAtMs(track));assertEquals("youtube-music",restarted.localPlaybackProgress().getJSONArray("tracks").getJSONObject(0).getJSONObject("podcast").getString("provider"));
        restarted.playbackProgress(track,600,600,true);assertEquals(0,restarted.resumeAtMs(track));assertTrue(restarted.localPlaybackProgress().getJSONObject("completedEpisodes").has("abcdefghijk"));assertFalse(ProfileSyncStore.get(context).read().getBoolean("enabled"));
    }
    private Context context;
    private static final String FEED="https://example.com/feed.xml";
    static final String RSS="<?xml version='1.0'?><rss version='2.0' xmlns:itunes='http://www.itunes.com/dtds/podcast-1.0.dtd'><channel><title>Example show</title><itunes:author>Presenter</itunes:author><item><title>Episode one</title><guid>episode-1</guid><pubDate>Mon, 26 Oct 2026 12:00:00 GMT</pubDate><itunes:duration>01:02:03</itunes:duration><enclosure url='https://example.com/one.mp3' type='audio/mpeg' length='12000'/></item><item><title>Unsafe</title><enclosure url='http://127.0.0.1/private.mp3' type='audio/mpeg'/></item></channel></rss>";
    @Before public void setup()throws Exception {
        context=RuntimeEnvironment.getApplication();
        java.util.concurrent.Executor held=task->{};WorkManagerTestInitHelper.initializeTestWorkManager(context,new Configuration.Builder().setExecutor(held).setTaskExecutor(held).build());
        for(String name:new String[]{"profile-sync.json","podcast-feeds.json"})new AtomicFile(new File(context.getFilesDir(),name)).delete();
        for(Class<?> type:new Class<?>[]{ProfileSyncStore.class,PodcastProgress.class,DownloadStore.class}){java.lang.reflect.Field field=type.getDeclaredField("instance");field.setAccessible(true);field.set(null,null);}
        File directory=new File(context.getFilesDir(),"offline-audio");if(directory.exists())for(File f:directory.listFiles())f.delete();
        context.getSharedPreferences("device-identity",Context.MODE_PRIVATE).edit().clear().commit();
    }
    private JSONObject episode()throws Exception{return PodcastFeeds.parse(RSS,FEED).getJSONArray("episodes").getJSONObject(0);}
    private JSONObject doc(long clock,String actor,String key,Object value) {return PlaybackService.object("version",1,"clock",clock,"records",PlaybackService.object(key,PlaybackService.object("clock",new JSONArray().put(clock).put(actor),"value",value)));}
    @Test public void rssAndAtomUseStableTypedIdentityAndRejectEntities()throws Exception {
        JSONObject feed=PodcastFeeds.parse(RSS,FEED+"#ignored");JSONObject track=feed.getJSONArray("episodes").getJSONObject(0);
        assertEquals(1,feed.getInt("episodeCount"));assertEquals("pod-"+MediaTracks.hash(FEED+"\nepisode-1").substring(0,32),track.getString("id"));assertEquals(3723,track.getInt("duration"));assertEquals("2026-10-26T12:00:00Z",track.getJSONObject("podcast").getString("publishedAt"));
        JSONObject atom=PodcastFeeds.parse("<feed xmlns='http://www.w3.org/2005/Atom'><title>Atom show</title><author><name>Alice</name></author><entry><id>urn:episode:2</id><title>Second</title><published>2026-10-26T09:00:00-03:00</published><link rel='enclosure' href='https://example.com/second.m4a' type='audio/mp4'/></entry></feed>",FEED);
        assertEquals("Alice",atom.getString("author"));assertEquals("audio/mp4",atom.getJSONArray("episodes").getJSONObject(0).getJSONObject("podcast").getString("mimeType"));
        for(String xml:new String[]{"<!DOCTYPE rss [<!ENTITY x SYSTEM 'file:///private'>]>"+RSS,"<!DOCTYPE rss [<!ENTITY x 'EXPAND'>]>"+RSS})try{PodcastFeeds.parse(xml,FEED);fail();}catch(IllegalArgumentException expected){}
    }
    @Test public void podcastNetworkRulesRejectPrivateDnsAndUnsafeRedirectTargets()throws Exception {
        for(String url:new String[]{"http://example.com/feed","https://127.0.0.1/a","https://192.168.1.2/a","https://[::1]/a","https://100.64.0.1/a","https://localhost/a","https://user:pass@example.com/a","https://example.com:444/a"})try{PodcastHttp.canonical(url);fail(url);}catch(IllegalArgumentException expected){}
        for(String address:new String[]{"127.0.0.1","10.1.2.3","172.16.0.1","192.168.0.1","169.254.2.3","100.64.0.1","::1","fc00::1","fe80::1","2001:db8::1"})assertFalse(address,PodcastHttp.publicAddress(InetAddress.getByName(address)));
        assertTrue(PodcastHttp.publicAddress(InetAddress.getByName("8.8.8.8")));
    }
    @Test public void originalAudioCacheAndSavedDownloadsPreserveEpisodeMetadata()throws Exception {
        JSONObject track=episode();YouTubeRepository.Resolved low=MediaTracks.resolve(track,"low"),ultra=MediaTracks.resolve(track,"ultra");
        assertEquals(low.url,ultra.url);assertEquals(low.cacheKey(track.getString("id"),"low"),ultra.cacheKey(track.getString("id"),"ultra"));assertTrue(low.qualityLabel.startsWith("Original podcast audio"));
        DownloadStore store=DownloadStore.get(context);JSONObject queued=store.command(PlaybackService.object("action","add","track",track));String id=track.getString("id");JSONObject item=queued.getJSONArray("items").getJSONObject(0);
        byte[] mp3=new byte[12000];mp3[0]='I';mp3[1]='D';mp3[2]='3';try(FileOutputStream out=new FileOutputStream(store.part(id))){out.write(mp3);}
        java.lang.reflect.Field entries=DownloadStore.class.getDeclaredField("entries");entries.setAccessible(true);JSONObject internal=((java.util.Map<String,JSONObject>)entries.get(store)).get(id);
        assertTrue(AudioDownloadWorker.audioSignature(store.part(id)));assertTrue(store.complete(id,internal.getString("task"),mp3.length));
        JSONObject offline=store.local(id);assertTrue(offline.getBoolean("saved"));assertEquals(track.getJSONObject("podcast").toString(),offline.getJSONObject("track").getJSONObject("podcast").toString());
        store.command(PlaybackService.object("action","clearCache"));assertNotNull(store.local(id));
    }
    @Test public void durablePendingMergesPerDeviceCountersWithoutInflation()throws Exception {
        ProfileSyncStore store=ProfileSyncStore.get(context);JSONObject a=doc(2,"a","stats/recording/a",PlaybackService.object("plays",2,"seconds",12));JSONObject b=doc(3,"b","stats/recording/b",PlaybackService.object("plays",4,"seconds",20));
        store.pending(a);store.pending(b);JSONObject merged=store.pending(a).getJSONObject("document");assertEquals(2,merged.getJSONObject("records").length());assertEquals(2,merged.getJSONObject("records").getJSONObject("stats/recording/a").getJSONObject("value").getInt("plays"));
        ProfileSyncStore restarted=new ProfileSyncStore(context);assertEquals(merged.toString(),restarted.read().getJSONObject("document").toString());assertFalse(restarted.read().getBoolean("enabled"));
        JSONObject left=doc(7,"same","setting/autoplay",false),right=doc(7,"same","setting/autoplay",true);
        assertEquals(ProfileSyncStore.merge(left,right).toString(),ProfileSyncStore.merge(right,left).toString());
        assertEquals(ProfileSyncStore.merge(left,right).toString(),ProfileSyncStore.merge(ProfileSyncStore.merge(left,right),right).toString());
    }
    @Test public void backgroundPlaybackResumeAndCompletionPersistWithoutLearningCounters()throws Exception {
        PodcastProgress manager=new PodcastProgress(context);JSONObject track=episode();String id=track.getString("id");manager.playbackProgress(track,42.5,3723,false);
        assertEquals(42500,manager.resumeAtMs(track));JSONObject first=ProfileSyncStore.get(context).read().getJSONObject("document");assertTrue(first.getJSONObject("records").has("track/"+id));
        PodcastProgress restarted=new PodcastProgress(context);assertEquals(42500,restarted.resumeAtMs(track));JSONObject local=restarted.localPlaybackProgress();assertEquals(42.5,local.getJSONObject("resume").getJSONObject(id).getDouble("position"),0.001);assertEquals(1,local.getJSONArray("tracks").length());assertEquals(0,local.getJSONObject("completedEpisodes").length());assertFalse(local.has("document"));restarted.playbackProgress(track,3723,3723,true);
        JSONObject records=ProfileSyncStore.get(context).read().getJSONObject("document").getJSONObject("records");assertTrue(records.getJSONObject("resume/"+id).getBoolean("deleted"));assertTrue(records.getJSONObject("completed/"+id).getLong("value")>0);assertEquals(0,restarted.resumeAtMs(track));JSONObject completed=restarted.localPlaybackProgress();assertEquals(0,completed.getJSONObject("resume").length());assertTrue(completed.getJSONObject("completedEpisodes").has(id));assertFalse(ProfileSyncStore.get(context).read().getBoolean("enabled"));
        java.util.Iterator<String> keys=records.keys();while(keys.hasNext())assertFalse(keys.next().startsWith("stats/"));
    }
    @Test public void upgradeCancelsRetiredSyncWorkOnceWithoutTouchingAudioDownloads()throws Exception {
        java.util.concurrent.Executor direct=Runnable::run;WorkManagerTestInitHelper.initializeTestWorkManager(context,new Configuration.Builder().setExecutor(direct).setTaskExecutor(direct).build());
        context.getSharedPreferences("breeze-retired",Context.MODE_PRIVATE).edit().clear().commit();
        androidx.work.WorkManager wm=androidx.work.WorkManager.getInstance(context);
        // Stand-ins for work an older release scheduled under the archived profile worker's names.
        androidx.work.OneTimeWorkRequest old=new androidx.work.OneTimeWorkRequest.Builder(AudioDownloadWorker.class).setInitialDelay(1,java.util.concurrent.TimeUnit.DAYS).build();
        androidx.work.PeriodicWorkRequest periodic=new androidx.work.PeriodicWorkRequest.Builder(AudioDownloadWorker.class,15,java.util.concurrent.TimeUnit.MINUTES).setInitialDelay(1,java.util.concurrent.TimeUnit.DAYS).build();
        androidx.work.OneTimeWorkRequest download=new androidx.work.OneTimeWorkRequest.Builder(AudioDownloadWorker.class).setInitialDelay(1,java.util.concurrent.TimeUnit.DAYS).build();
        wm.enqueueUniqueWork("breeze-profile-immediate",androidx.work.ExistingWorkPolicy.REPLACE,old).getResult().get();wm.enqueueUniquePeriodicWork("breeze-profile-periodic",androidx.work.ExistingPeriodicWorkPolicy.UPDATE,periodic).getResult().get();wm.enqueueUniqueWork("download-gate-test",androidx.work.ExistingWorkPolicy.REPLACE,download).getResult().get();
        PodcastProgress.retireDeviceSync(context);assertEquals(androidx.work.WorkInfo.State.CANCELLED,wm.getWorkInfoById(old.getId()).get().getState());assertEquals(androidx.work.WorkInfo.State.CANCELLED,wm.getWorkInfoById(periodic.getId()).get().getState());assertEquals(androidx.work.WorkInfo.State.ENQUEUED,wm.getWorkInfoById(download.getId()).get().getState());
        androidx.work.OneTimeWorkRequest later=new androidx.work.OneTimeWorkRequest.Builder(AudioDownloadWorker.class).setInitialDelay(1,java.util.concurrent.TimeUnit.DAYS).build();
        wm.enqueueUniqueWork("breeze-profile-immediate",androidx.work.ExistingWorkPolicy.REPLACE,later).getResult().get();
        PodcastProgress.retireDeviceSync(context);assertEquals("runs once",androidx.work.WorkInfo.State.ENQUEUED,wm.getWorkInfoById(later.getId()).get().getState());
    }
}
