package app.melo.music;

import static org.junit.Assert.*;
import android.app.Application;
import android.util.AtomicFile;
import androidx.media3.common.MediaItem;
import androidx.media3.common.Player;
import java.io.File;
import java.util.HashSet;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowLooper;

@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class,shadows=OfflineLibraryTest.PosixAtomicFileShadow.class)
public final class PlaybackReliabilityTest {
    @Before public void reset() { new AtomicFile(new File(RuntimeEnvironment.getApplication().getFilesDir(),"playback-state.json")).delete(); }
    private JSONObject track(String id,String kind,String title) { JSONObject track=PlaybackService.object("id",id,"source","youtube","kind",kind,"title",title,"artist","Creator","queueId",id+"-slot","queueOrigin","context","duration",60);if(kind.equals("music"))try{track.put("catalog",PlaybackService.object("provider","youtube-music","recordingType","audio","evidence","catalog-song","artists",new JSONArray().put(PlaybackService.object("id","UCaaaaaaaaaaaaaaaaaaaaaa","name","Creator"))));}catch(Exception ignored){}return track; }
    private void set(Object owner,String name,Object value)throws Exception { java.lang.reflect.Field field=owner.getClass().getDeclaredField(name);field.setAccessible(true);field.set(owner,value); }
    private JSONObject snapshot()throws Exception { return new JSONObject(PlaybackService.latestSnapshot); }
    private PlaybackService fixture()throws Exception {
        PlaybackService service=Robolectric.buildService(PlaybackService.class).create().get();JSONObject seed=track("aaaaaaaaaaa","music","Seed");
        service.setQueue(PlaybackService.object("tracks",new JSONArray().put(seed),"index",0,"autoplay",true));set(service,"track",seed);
        service.player.setMediaItem(new MediaItem.Builder().setMediaId(seed.getString("id")).setUri("asset:///audio/first-light.wav").build());service.player.seekTo(12345);service.player.setVolume(.37f);service.emit();return service;
    }
    private void settle()throws Exception { for(int i=0;i<60;i++){Thread.sleep(10);ShadowLooper.idleMainLooper();} }
    @Test public void systemNextIsAdvertisedForOneItemAndPendingNextKeepsBufferingUntilPaused()throws Exception {
        PlaybackService service=fixture();CountDownLatch started=new CountDownLatch(1),release=new CountDownLatch(1);
        try {
            service.autoplayProvider=(seed,context)->{started.countDown();release.await(3,TimeUnit.SECONDS);return new JSONArray().put(track("bbbbbbbbbbb","music","Related"));};
            assertTrue(service.sessionPlayer.getAvailableCommands().contains(Player.COMMAND_SEEK_TO_NEXT));service.sessionPlayer.seekToNext();assertTrue(started.await(2,TimeUnit.SECONDS));
            assertTrue(service.awaitingNativeAudio());assertEquals(Player.STATE_BUFFERING,service.sessionPlayer.getPlaybackState());assertTrue(service.sessionPlayer.getPlayWhenReady());
            service.sessionPlayer.pause();release.countDown();settle();assertFalse(service.awaitingNativeAudio());assertFalse(service.player.getPlayWhenReady());assertEquals(1,snapshot().getJSONArray("queue").length());
        } finally {release.countDown();service.onDestroy();}
    }
    @Test public void nativeFillSurvivesStaleWebviewSyncAndLeavesLoadedAudioUntouched()throws Exception {
        PlaybackService service=fixture();
        try {
            long revision=snapshot().getLong("queueRevision");MediaItem loaded=service.player.getCurrentMediaItem();long position=service.player.getCurrentPosition();
            service.autoplayProvider=(seed,context)->new JSONArray().put(track("bbbbbbbbbbb","music","Related")).put(track("bbbbbbbbbbb","music","Repeated")).put(track("aaaaaaaaaaa","music","Seed again"));
            set(service,"playRequested",true);service.ensureAutoplay(false);settle();JSONObject filled=snapshot();assertEquals(2,filled.getJSONArray("queue").length());assertTrue(filled.getLong("queueRevision")>revision);
            service.setQueue(PlaybackService.object("sync",true,"baseQueueRevision",revision,"tracks",new JSONArray().put(track("aaaaaaaaaaa","music","Old seed")),"index",0,"autoplay",false));
            assertEquals(2,snapshot().getJSONArray("queue").length());assertTrue(snapshot().getBoolean("autoplay"));assertSame(loaded,service.player.getCurrentMediaItem());assertEquals(position,service.player.getCurrentPosition());assertEquals(.37f,service.player.getVolume(),.0001f);
        } finally {service.onDestroy();}
    }
    @Test public void suggestionsFollowTheLastSongTheListenerQueued()throws Exception {
        PlaybackService service=fixture();java.util.List<String> seeds=new java.util.ArrayList<>();
        try {
            // Stand-in for YouTube Music radio: three songs by other artists, tagged as NativeAutoplay.load tags them.
            service.autoplayProvider=(seed,context)->{seeds.add(seed.getString("id"));String s=seed.getString("id").substring(0,1);JSONArray out=new JSONArray();
                for(int i=0;i<3;i++){JSONObject t=track(s+"radio"+i+"xxxx","music","Radio of "+s+" "+i);t.getJSONObject("catalog").getJSONArray("artists").getJSONObject(0).put("id","UCzzzzzzzzzzzzzzzzzzzzz"+i).put("name","Other "+i);t.put("artist","Other "+i).put("autoplayChain",NativeAutoplay.chain(seed));out.put(t);}return out;};
            set(service,"playRequested",true);service.ensureAutoplay(false);settle();
            assertEquals(java.util.List.of("aaaaaaaaaaa"),seeds);assertEquals(4,snapshot().getJSONArray("queue").length());
            JSONObject zeze=track("zzzzzzzzzzz","music","Zeze song");zeze.getJSONObject("catalog").getJSONArray("artists").getJSONObject(0).put("id","UCyyyyyyyyyyyyyyyyyyyyyy").put("name","Zeze");zeze.put("artist","Zeze");
            service.queueEdit(PlaybackService.object("action","enqueue","tracks",new JSONArray().put(zeze)));settle();
            // 0.6.66/0.6.68: the shown suggestions stay for RESTEER_DELAY_MS (10 s) after a song is added, then re-steer once.
            JSONArray waiting=snapshot().getJSONArray("queue");
            assertEquals(java.util.List.of("aaaaaaaaaaa"),seeds);assertEquals(5,waiting.length());
            for(int i=2;i<waiting.length();i++)assertEquals("aaaaaaaaaaa",waiting.getJSONObject(i).getString("autoplayChain"));
            org.robolectric.shadows.ShadowLooper.idleMainLooper(NativeAutoplay.RESTEER_DELAY_MS+1000,TimeUnit.MILLISECONDS);settle();
            JSONArray queue=snapshot().getJSONArray("queue");
            assertEquals("zzzzzzzzzzz",seeds.get(seeds.size()-1));
            assertEquals("zzzzzzzzzzz",queue.getJSONObject(1).getString("id"));
            // The next three suggestions stayed (now following Zeze's radio) and Zeze's radio was added after them.
            for(int i=2;i<queue.length();i++){assertEquals("autoplay",queue.getJSONObject(i).getString("queueOrigin"));assertEquals("zzzzzzzzzzz",queue.getJSONObject(i).getString("autoplayChain"));}
            assertEquals("aradio0xxxx",queue.getJSONObject(2).getString("id"));assertEquals("zradio0xxxx",queue.getJSONObject(5).getString("id"));
            assertEquals(8,queue.length());
        } finally {service.onDestroy();}
    }
    @Test public void queueAndPositionRestorePausedAfterServiceRecreationAndTimerDoesNotRestart()throws Exception {
        PlaybackService service=fixture();JSONObject before;
        try { service.queueEdit(PlaybackService.object("action","enqueue","tracks",new JSONArray().put(track("bbbbbbbbbbb","music","Manual")).put(track("bbbbbbbbbbb","music","Intentional repeat"))));set(service,"deadline",System.currentTimeMillis()+1000);service.expireTimer();service.pause();before=snapshot(); }
        finally {service.onDestroy();}
        PlaybackService restored=Robolectric.buildService(PlaybackService.class).create().get();
        try {restored.emit();JSONObject after=snapshot();assertEquals(before.getJSONArray("queue").toString(),after.getJSONArray("queue").toString());assertEquals(12.345,after.getDouble("currentTime"),.001);assertEquals(.37,after.getDouble("volume"),.0001);assertFalse(after.getBoolean("playing"));assertFalse(after.getBoolean("loading"));assertEquals(0,after.getLong("deadline"));assertFalse(restored.player.getPlayWhenReady());}
        finally {restored.onDestroy();}
    }
    @Test public void expiredTimerCancelsPendingNativeRelatedAdvance()throws Exception {
        PlaybackService service=fixture();CountDownLatch started=new CountDownLatch(1),release=new CountDownLatch(1);
        try {service.autoplayProvider=(seed,context)->{started.countDown();release.await(3,TimeUnit.SECONDS);return new JSONArray().put(track("bbbbbbbbbbb","music","Related"));};set(service,"deadline",System.currentTimeMillis()+1000);service.ensureAutoplay(true);assertTrue(started.await(2,TimeUnit.SECONDS));service.expireTimer();release.countDown();settle();assertEquals(1,snapshot().getJSONArray("queue").length());assertFalse(snapshot().getBoolean("autoplayLoading"));assertFalse(service.player.getPlayWhenReady());}
        finally {release.countDown();service.onDestroy();}
    }
    @Test public void reciterAndCategoryIdentityAreConservativeAndDismissalOnlyExcludesThatRecording()throws Exception {
        JSONObject seed=track("aaaaaaaaaaa","quran","Al-Husary Surah Al-Fatiha"),own=track("bbbbbbbbbbb","quran","Mahmoud Khalil Al Husary Surah Maryam"),other=track("ccccccccccc","quran","Muhammad Siddiq Al Minshawi Surah Maryam"),ambiguous=track("ddddddddddd","quran","Minshawi Surah Maryam");ambiguous.put("artist","Husary fan channel");
        JSONObject context=NativeAutoplay.context(PlaybackService.object("quran",PlaybackService.object("reciter","husary"),"dismissedIds",new JSONArray().put("eeeeeeeeeee")));
        JSONArray selected=NativeAutoplay.select(new JSONArray().put(other).put(ambiguous).put(track("fffffffffff","music","Husary remix")).put(own).put(track("eeeeeeeeeee","quran","Husary Surah Yasin")).put(track("ggggggggggg","quran","Husary Surah Yusuf")),seed,context,new HashSet<>());
        assertEquals(2,selected.length());assertEquals("bbbbbbbbbbb",selected.getJSONObject(0).getString("id"));assertEquals("ggggggggggg",selected.getJSONObject(1).getString("id"));assertEquals("husary",NativeAutoplay.reciter(own));assertEquals("",NativeAutoplay.reciter(ambiguous));
    }
    @Test public void systemNullRestartOnlyResumesPersistedActivePlayback()throws Exception {
        PlaybackService service=fixture();set(service,"playRequested",true);service.player.play();service.onDestroy();
        PlaybackService restored=Robolectric.buildService(PlaybackService.class).create().get();
        try {restored.emit();assertFalse(snapshot().getBoolean("loading"));assertEquals(.37f,restored.player.getVolume(),.0001f);restored.onStartCommand(null,0,1);assertTrue(snapshot().getBoolean("loading"));assertEquals(.37f,restored.player.getVolume(),.0001f);assertEquals(1,snapshot().getJSONArray("queue").length());restored.pause();}
        finally {restored.onDestroy();}
        PlaybackService paused=Robolectric.buildService(PlaybackService.class).create().get();try{paused.onStartCommand(null,0,1);paused.emit();assertFalse(snapshot().getBoolean("loading"));assertFalse(paused.player.getPlayWhenReady());}finally{paused.onDestroy();}
    }
    @Test public void deadlineReachedDuringResolutionCancelsInsteadOfStartingAudio()throws Exception {
        PlaybackService service=fixture();
        try {set(service,"deadline",System.currentTimeMillis()-1);JSONObject demo=PlaybackService.object("id","first-light","title","Local QA","source","local-demo","kind","music");service.play(PlaybackService.object("id","first-light","track",demo,"queue",new JSONArray().put(demo),"index",0),()->fail("Expired timer started audio"),error->{});settle();assertFalse(service.player.getPlayWhenReady());assertFalse(snapshot().getBoolean("loading"));assertEquals(0,snapshot().getLong("deadline"));assertEquals(1,snapshot().getJSONArray("queue").length());}
        finally{service.onDestroy();}
    }
    @Test public void musicAutoplayRejectsGenericVideosAndUnrelatedCreatorsAcrossTransitions()throws Exception {
        JSONObject seed=track("aaaaaaaaaaa","music","Seed"),valid=track("bbbbbbbbbbb","music","Related"),video=track("ccccccccccc","music","A general upload"),unrelated=track("ddddddddddd","music","Unrelated"),dismissed=track("eeeeeeeeeee","music","Dismissed");
        video.remove("catalog");unrelated.put("artist","Other");unrelated.getJSONObject("catalog").put("artists",new JSONArray().put(PlaybackService.object("id","UCbbbbbbbbbbbbbbbbbbbbbb","name","Other")));
        JSONObject context=NativeAutoplay.context(PlaybackService.object("dismissedIds",new JSONArray().put("eeeeeeeeeee")));JSONArray candidates=new JSONArray().put(video).put(unrelated).put(dismissed).put(valid).put(valid);
        JSONArray selected=NativeAutoplay.select(candidates,seed,context,new HashSet<>());assertEquals(1,selected.length());assertEquals(valid.getString("id"),selected.getJSONObject(0).getString("id"));
        java.util.Set<String> excluded=new HashSet<>();excluded.add(seed.getString("id"));excluded.add(valid.getString("id"));JSONObject next=track("fffffffffff","music","Next related");JSONArray again=NativeAutoplay.select(new JSONArray().put(seed).put(video).put(valid).put(next),valid,context,excluded);assertEquals(1,again.length());assertEquals("fffffffffff",again.getJSONObject(0).getString("id"));
    }
    @Test public void negativeFeedbackPrunesOnlyAutomaticEntriesAndSavedMutedVolumeRestores()throws Exception {
        PlaybackService service=fixture();
        try {JSONObject blocked=track("bbbbbbbbbbb","music","Blocked"),allowed=track("ccccccccccc","music","Allowed"),manual=track("ddddddddddd","music","Explicit manual choice");blocked.put("queueOrigin","autoplay");allowed.put("queueOrigin","autoplay");manual.put("queueOrigin","manual");JSONObject seed=snapshot().getJSONObject("track");service.setQueue(PlaybackService.object("tracks",new JSONArray().put(seed).put(blocked).put(allowed).put(manual),"index",0,"autoplay",false));long revision=snapshot().getLong("queueRevision");service.setQueue(PlaybackService.object("sync",true,"baseQueueRevision",revision,"autoplayContext",PlaybackService.object("dislikedIds",new JSONArray().put("bbbbbbbbbbb").put("ddddddddddd"))));JSONArray queue=snapshot().getJSONArray("queue");assertEquals(3,queue.length());assertEquals("ccccccccccc",queue.getJSONObject(1).getString("id"));assertEquals("manual",queue.getJSONObject(2).getString("queueOrigin"));service.remoteCommand("volume",PlaybackService.object("value",0));}
        finally{service.onDestroy();}
        PlaybackService restored=Robolectric.buildService(PlaybackService.class).create().get();try{assertEquals(0,restored.player.getVolume(),0);assertFalse(restored.player.getPlayWhenReady());}finally{restored.onDestroy();}
    }
    @Test public void lateUnderlyingCommandsCannotEraseNativeNextAndListenerRemovalStillWorks()throws Exception {
        PlaybackService service=fixture();java.util.concurrent.atomic.AtomicReference<Player.Commands> commands=new java.util.concurrent.atomic.AtomicReference<>();java.util.concurrent.atomic.AtomicInteger changes=new java.util.concurrent.atomic.AtomicInteger();java.util.concurrent.atomic.AtomicReference<Float> volume=new java.util.concurrent.atomic.AtomicReference<>();
        Player.Listener listener=new Player.Listener(){@Override public void onAvailableCommandsChanged(Player.Commands value){commands.set(value);changes.incrementAndGet();}@Override public void onVolumeChanged(float value){volume.set(value);}};
        try {settle();service.sessionPlayer.addListener(listener);service.player.clearMediaItems();service.player.setVolume(.21f);settle();assertTrue(service.canNext());assertTrue("No underlying command event was exercised",changes.get()>0);assertNotNull(commands.get());assertTrue("Underlying single-item timeline erased native Next",commands.get().contains(Player.COMMAND_SEEK_TO_NEXT));assertEquals(.21f,volume.get(),.0001f);
            service.sessionPlayer.removeListener(listener);int before=changes.get();service.player.setMediaItem(new MediaItem.Builder().setMediaId("fixture").setUri("asset:///audio/first-light.wav").build());service.player.setVolume(.42f);settle();assertEquals(before,changes.get());assertEquals(.21f,volume.get(),.0001f);
        }finally{service.sessionPlayer.removeListener(listener);service.onDestroy();}
    }
    @Test public void syntheticPreparationPublishesDirectStateIntentAndMetadataCallbacks()throws Exception {
        PlaybackService service=fixture();java.util.concurrent.atomic.AtomicInteger state=new java.util.concurrent.atomic.AtomicInteger(-1);java.util.concurrent.atomic.AtomicReference<Boolean> intent=new java.util.concurrent.atomic.AtomicReference<>();java.util.concurrent.atomic.AtomicReference<String> title=new java.util.concurrent.atomic.AtomicReference<>();
        Player.Listener listener=new Player.Listener(){@Override public void onPlaybackStateChanged(int value){state.set(value);}@Override public void onPlayWhenReadyChanged(boolean value,int reason){intent.set(value);}@Override public void onMediaMetadataChanged(androidx.media3.common.MediaMetadata value){title.set(String.valueOf(value.title));}};
        try{settle();service.sessionPlayer.addListener(listener);set(service,"playRequested",true);set(service,"loading",true);set(service,"track",track("aaaaaaaaaaa","music","Preparing next"));service.emit();assertEquals(Player.STATE_BUFFERING,state.get());assertEquals(Boolean.TRUE,intent.get());assertEquals("Preparing next",title.get());service.pause();assertEquals(Boolean.FALSE,intent.get());assertFalse(service.awaitingNativeAudio());}
        finally{service.sessionPlayer.removeListener(listener);service.onDestroy();}
    }
    @Test public void miniPlayerNextAdvancesAnExplicitQueueEntryWithoutAutoplay()throws Exception {
        PlaybackService service=fixture();
        try {
            JSONObject seed=snapshot().getJSONObject("track");
            JSONObject next=PlaybackService.object("id","first-light","title","Next local fixture","artist","Breeze QA","source","local-demo","kind","music","queueId","manual-next","queueOrigin","manual");
            service.setQueue(PlaybackService.object("tracks",new JSONArray().put(seed).put(next),"index",0,"autoplay",false));
            service.remoteCommand("next",new JSONObject());
            assertEquals("first-light",snapshot().getString("trackId"));
            assertEquals(1,snapshot().getInt("queueIndex"));
            service.pause();
        }finally{service.onDestroy();}
    }
    @Test public void emptyNativeNextLookupReportsWhyWithoutFalselyEndingCurrentTrack()throws Exception {
        PlaybackService service=fixture();
        try {
            service.autoplayProvider=(seed,context)->new JSONArray();
            service.remoteCommand("next",new JSONObject());settle();
            JSONObject state=snapshot();assertFalse(state.getBoolean("autoplayLoading"));
            assertTrue(state.getString("autoplayError").contains("No next track"));
            assertEquals("aaaaaaaaaaa",state.getString("trackId"));assertEquals(1,state.getJSONArray("queue").length());
            assertEquals("aaaaaaaaaaa",service.player.getCurrentMediaItem().mediaId);
        }finally{service.onDestroy();}
    }
    @Test public void normalizationTogglePersistsAcrossServiceRecreationWithoutChangingVolume() throws Exception {
        android.content.SharedPreferences preferences=RuntimeEnvironment.getApplication().getSharedPreferences("playback",0);
        boolean hadValue=preferences.contains("normalization"),oldValue=preferences.getBoolean("normalization",true);
        PlaybackService service=fixture();
        try {
            service.player.setVolume(.42f);
            service.remoteCommand("normalization",PlaybackService.object("enabled",false));
            assertFalse(snapshot().getBoolean("normalization"));
            assertEquals(.42f,service.player.getVolume(),.0001f);
            service.onDestroy();service=Robolectric.buildService(PlaybackService.class).create().get();service.emit();
            assertFalse(snapshot().getBoolean("normalization"));
            service.remoteCommand("normalization",PlaybackService.object("enabled",true));
            assertTrue(snapshot().getBoolean("normalization"));
            service.onDestroy();service=Robolectric.buildService(PlaybackService.class).create().get();service.emit();
            assertTrue(snapshot().getBoolean("normalization"));
        }finally{
            service.onDestroy();
            android.content.SharedPreferences.Editor editor=preferences.edit();
            if(hadValue)editor.putBoolean("normalization",oldValue);else editor.remove("normalization");
            editor.commit();
        }
    }
    @Test public void asyncStateWritesFlushReliablyOnDestroyAndNetworkAllowedSupportsEthernet() throws Exception {
        PlaybackService service = fixture();
        try {
            service.remoteCommand("volume", PlaybackService.object("value", 0.55));
            service.seekSessionTo(25_000L);
        } finally { service.onDestroy(); }
        PlaybackService restored = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            restored.emit();
            JSONObject snap = snapshot();
            assertEquals(0.55, snap.getDouble("volume"), 0.001);
            assertEquals(25.0, snap.getDouble("currentTime"), 0.1);
        } finally { restored.onDestroy(); }

        DownloadStore store = DownloadStore.get(RuntimeEnvironment.getApplication());
        android.net.ConnectivityManager cm = (android.net.ConnectivityManager) RuntimeEnvironment.getApplication()
                .getSystemService(android.content.Context.CONNECTIVITY_SERVICE);
        if (cm != null && cm.getActiveNetwork() != null) {
            org.robolectric.shadows.ShadowNetworkCapabilities capShadow =
                    org.robolectric.Shadows.shadowOf(cm.getNetworkCapabilities(cm.getActiveNetwork()));
            if (capShadow != null) {
                capShadow.addCapability(android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET);
                capShadow.addTransportType(android.net.NetworkCapabilities.TRANSPORT_ETHERNET);
                assertTrue(store.networkAllowed());
            }
        }
    }
}
