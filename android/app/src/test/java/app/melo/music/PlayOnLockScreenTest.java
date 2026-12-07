package app.melo.music;

import static org.junit.Assert.*;
import android.app.Application;
import android.os.SystemClock;
import android.util.AtomicFile;
import androidx.media3.common.MediaItem;
import androidx.media3.common.Player;
import java.io.File;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowSystemClock;

/** 0.6.68 (Gus, Dec 6 2026): "the Play on doesnt update the lockscreen player on android … or even the notification
 *  player". While the phone controls another device, the media session (notification, system lock screen) and the
 *  Breeze lock-screen player show that device's song, and their buttons go back to the page for that device. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class,shadows=OfflineLibraryTest.PosixAtomicFileShadow.class)
public final class PlayOnLockScreenTest {
    @Before public void reset() { new AtomicFile(new File(RuntimeEnvironment.getApplication().getFilesDir(),"playback-state.json")).delete(); }
    private static JSONObject track(String id,String title,String artist) {
        return PlaybackService.object("id",id,"source","youtube","kind","music","title",title,"artist",artist,"queueId",id+"-slot","queueOrigin","context","duration",221);
    }
    private PlaybackService phonePausedOn(JSONObject local) throws Exception {
        PlaybackService service=Robolectric.buildService(PlaybackService.class).create().get();
        service.setQueue(PlaybackService.object("tracks",new JSONArray().put(local),"index",0,"autoplay",false));
        java.lang.reflect.Field field=PlaybackService.class.getDeclaredField("track");field.setAccessible(true);field.set(service,local);
        service.player.setMediaItem(new MediaItem.Builder().setMediaId(local.getString("id")).setUri("asset:///audio/first-light.wav").build());service.emit();
        return service;
    }
    private static JSONObject onTv(JSONObject song,boolean playing,double position) {
        return PlaybackService.object("active",true,"deviceName","Android TV","playing",playing,"loading",false,"position",position,"duration",221,"canNext",true,"canPrevious",true,"track",song);
    }

    @Test public void sessionShowsTheControlledDeviceAndReturnsWhenControlEnds() throws Exception {
        JSONObject local=track("aaaaaaaaaaa","Levitating","Dua Lipa"),remote=track("bbbbbbbbbbb","Break My Heart","Dua Lipa");
        PlaybackService service=phonePausedOn(local);
        try {
            assertFalse(service.sessionPlayer.isPlaying());
            service.setRemoteMirror(onTv(remote,true,109));
            Player session=service.sessionPlayer;
            assertEquals("Break My Heart",String.valueOf(session.getMediaMetadata().title));
            assertEquals("Dua Lipa · Playing on Android TV",String.valueOf(session.getMediaMetadata().artist));
            assertTrue(session.isPlaying());assertTrue(session.getPlayWhenReady());assertEquals(Player.STATE_READY,session.getPlaybackState());
            assertEquals(221_000,session.getDuration());
            long first=session.getCurrentPosition();assertTrue("position "+first,first>=109_000&&first<110_000);
            ShadowSystemClock.advanceBy(java.time.Duration.ofSeconds(5));
            assertTrue("the shown position moves while the TV plays",session.getCurrentPosition()>=114_000);
            assertTrue(session.isCommandAvailable(Player.COMMAND_SEEK_TO_NEXT));assertTrue(session.isCommandAvailable(Player.COMMAND_PLAY_PAUSE));
            assertFalse("this phone stays paused",service.player.getPlayWhenReady());
            assertEquals("the Breeze lock-screen player reads the same song","bbbbbbbbbbb",service.displayTrack().getString("id"));
            assertEquals("Playing on Android TV",service.mirrorLabel());

            service.setRemoteMirror(onTv(remote,false,120));
            assertFalse(session.isPlaying());assertFalse(session.getPlayWhenReady());long paused=session.getCurrentPosition();
            ShadowSystemClock.advanceBy(java.time.Duration.ofSeconds(5));assertEquals(paused,session.getCurrentPosition());

            service.setRemoteMirror(PlaybackService.object("active",false));
            assertFalse(service.mirrorActive());
            assertEquals("Levitating",String.valueOf(session.getMediaMetadata().title));
            assertEquals("Dua Lipa",String.valueOf(session.getMediaMetadata().artist));
            assertFalse(session.isPlaying());
        } finally { service.onDestroy(); }
    }

    @Test public void sessionButtonsWithoutThePageEndTheMirrorWithoutPlayingHere() throws Exception {
        PlaybackService service=phonePausedOn(track("aaaaaaaaaaa","Levitating","Dua Lipa"));
        try {
            service.setRemoteMirror(onTv(track("bbbbbbbbbbb","Break My Heart","Dua Lipa"),true,30));
            // No page is open in this test, so the button cannot reach the TV: the phone shows its own player again
            // and does not start playing by itself.
            service.sessionPlayer.pause();
            assertFalse(service.mirrorActive());
            assertFalse(service.player.getPlayWhenReady());
            assertEquals("Levitating",String.valueOf(service.sessionPlayer.getMediaMetadata().title));
        } finally { service.onDestroy(); }
    }

    @Test public void emptyPlayerGetsAPlaceholderSoTheNotificationCanShowAndItIsRemovedAfter() throws Exception {
        PlaybackService service=Robolectric.buildService(PlaybackService.class).create().get();
        try {
            assertEquals(0,service.player.getMediaItemCount());
            service.setRemoteMirror(onTv(track("bbbbbbbbbbb","Break My Heart","Dua Lipa"),true,0));
            assertEquals(1,service.player.getMediaItemCount());
            assertEquals(PlaybackService.MIRROR_PLACEHOLDER_ID,service.player.getCurrentMediaItem().mediaId);
            assertEquals(Player.STATE_IDLE,service.player.getPlaybackState());
            service.setRemoteMirror(null);
            assertEquals(0,service.player.getMediaItemCount());
        } finally { service.onDestroy(); }
    }
}
