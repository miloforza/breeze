package app.melo.music;

import static org.junit.Assert.*;
import android.app.Application;
import android.content.Context;
import android.util.AtomicFile;
import androidx.media3.common.MediaItem;
import java.io.File;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;

/** 0.6.68 (Gus, Dec 6 2026): "make the new session after 6h, i think thats a nice way to make the player look fresh
 *  everyday". Opening Breeze after 6 hours without listening starts with an empty player and queue. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class,shadows=OfflineLibraryTest.PosixAtomicFileShadow.class)
public final class FreshStartTest {
    private static final long HOUR=3_600_000L;
    @Before public void reset() {
        new AtomicFile(new File(RuntimeEnvironment.getApplication().getFilesDir(),"playback-state.json")).delete();
        RuntimeEnvironment.getApplication().getSharedPreferences("playback",Context.MODE_PRIVATE).edit().clear().commit();
    }
    private static JSONObject track(String id,String title) {
        return PlaybackService.object("id",id,"source","youtube","kind","music","title",title,"artist","Dua Lipa","queueId",id+"-slot","queueOrigin","context","duration",200);
    }
    private PlaybackService pausedWithQueue() throws Exception {
        PlaybackService service=Robolectric.buildService(PlaybackService.class).create().get();
        JSONObject first=track("aaaaaaaaaaa","Levitating");
        service.setQueue(PlaybackService.object("tracks",new JSONArray().put(first).put(track("bbbbbbbbbbb","Break My Heart")),"index",0,"autoplay",true));
        java.lang.reflect.Field field=PlaybackService.class.getDeclaredField("track");field.setAccessible(true);field.set(service,first);
        service.player.setMediaItem(new MediaItem.Builder().setMediaId(first.getString("id")).setUri("asset:///audio/first-light.wav").build());service.emit();
        return service;
    }
    private void lastListened(long at) {
        RuntimeEnvironment.getApplication().getSharedPreferences("playback",Context.MODE_PRIVATE).edit().putLong("lastListeningAt",at).commit();
    }

    @Test public void afterSixHoursTheQueueStartsEmpty() throws Exception {
        PlaybackService service=pausedWithQueue();
        try {
            long now=System.currentTimeMillis();lastListened(now-7*HOUR);
            assertTrue(service.freshStartIfIdle(now));
            JSONObject snapshot=new JSONObject(PlaybackService.latestSnapshot);
            assertEquals(0,snapshot.getJSONArray("queue").length());
            assertEquals("",snapshot.getString("trackId"));
            assertEquals(0,service.player.getMediaItemCount());
            assertFalse("nothing starts playing",service.player.getPlayWhenReady());
        } finally { service.onDestroy(); }
    }

    @Test public void withinSixHoursEverythingStays() throws Exception {
        PlaybackService service=pausedWithQueue();
        try {
            long now=System.currentTimeMillis();lastListened(now-5*HOUR);
            assertFalse(service.freshStartIfIdle(now));
            assertEquals(2,new JSONObject(PlaybackService.latestSnapshot).getJSONArray("queue").length());
        } finally { service.onDestroy(); }
    }

    @Test public void firstStartAfterUpdatingCountsFromNow() throws Exception {
        PlaybackService service=pausedWithQueue();
        try {
            long now=System.currentTimeMillis();
            assertFalse(service.freshStartIfIdle(now));
            assertTrue(service.lastListeningAt()>0);
            assertEquals(2,new JSONObject(PlaybackService.latestSnapshot).getJSONArray("queue").length());
        } finally { service.onDestroy(); }
    }

    @Test public void playOnAndPendingPlaybackAreNeverCleared() throws Exception {
        PlaybackService service=pausedWithQueue();
        try {
            long now=System.currentTimeMillis();lastListened(now-30*HOUR);
            service.setRemoteMirror(PlaybackService.object("active",true,"deviceName","Android TV","playing",true,"position",10,"duration",200,"track",track("ccccccccccc","Physical")));
            assertFalse("controlling another device",service.freshStartIfIdle(now));
            service.setRemoteMirror(null);
            java.lang.reflect.Field requested=PlaybackService.class.getDeclaredField("playRequested");requested.setAccessible(true);requested.set(service,true);
            assertFalse("a play is on its way",service.freshStartIfIdle(now));
            requested.set(service,false);
            assertTrue(service.freshStartIfIdle(now));
        } finally { service.onDestroy(); }
    }
}
