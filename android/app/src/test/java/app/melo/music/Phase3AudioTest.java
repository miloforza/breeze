package app.melo.music;

import static org.junit.Assert.*;

import android.app.Application;
import android.content.Context;
import android.util.AtomicFile;
import androidx.media3.common.MediaItem;
import androidx.media3.common.Player;
import java.io.File;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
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
import org.robolectric.shadows.ShadowLooper;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 33, application = Application.class, shadows = OfflineLibraryTest.PosixAtomicFileShadow.class)
public final class Phase3AudioTest {
    private Context context;

    @Before public void reset() throws Exception {
        context = RuntimeEnvironment.getApplication();
        new AtomicFile(new File(context.getFilesDir(), "playback-state.json")).delete();
        new AtomicFile(new File(context.getFilesDir(), "playback-reactions.json")).delete();
        context.getSharedPreferences("playback", Context.MODE_PRIVATE).edit().clear().commit();
        Field reactionsInstance = PlaybackReactions.class.getDeclaredField("instance");
        reactionsInstance.setAccessible(true);
        reactionsInstance.set(null, null);
    }

    private void settle() throws Exception {
        for (int i = 0; i < 60; i++) {
            Thread.sleep(10);
            ShadowLooper.idleMainLooper();
        }
    }

    // The demo WAV can take ~0.9 s to reach READY under Robolectric on a busy machine; prepareNext
    // intentionally does nothing until the player is playing, so wait for that instead of a fixed delay.
    private void awaitPlaying(PlaybackService service) throws Exception {
        long deadline = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(15);
        while (!service.player.isPlaying() && System.nanoTime() < deadline) {
            ShadowLooper.idleMainLooper(20, java.util.concurrent.TimeUnit.MILLISECONDS);
            Thread.sleep(10);
        }
        assertTrue("demo track never started playing (state=" + service.player.getPlaybackState()
                + ", playWhenReady=" + service.player.getPlayWhenReady() + ")", service.player.isPlaying());
    }

    private JSONObject demoTrack(String id, String queueId, String title) {
        return PlaybackService.object(
                "id", id,
                "source", "local-demo",
                "kind", "music",
                "title", title,
                "artist", "Breeze studio",
                "duration", 36,
                "queueId", queueId,
                "queueOrigin", "manual");
    }

    private JSONObject podcastTrack(String id, String queueId, String title) {
        return PlaybackService.object(
                "id", id,
                "source", "youtube",
                "kind", "podcasts",
                "title", title,
                "artist", "Podcast Host",
                "duration", 600,
                "queueId", queueId,
                "queueOrigin", "manual");
    }

    private static final class FakeEqBackend implements AudioEqualizer.EffectBackend {
        final int[] freqs;
        final short[] range;
        final short[] levels;
        boolean enabled;
        boolean released;

        FakeEqBackend(int[] freqs, short minMb, short maxMb) {
            this.freqs = freqs;
            this.range = new short[] { minMb, maxMb };
            this.levels = new short[freqs.length];
        }

        @Override public int bandCount() { return freqs.length; }
        @Override public int centerFreqHz(int bandIndex) { return freqs[bandIndex]; }
        @Override public short[] levelRangeMillibels() { return range; }
        @Override public void setBandLevel(int bandIndex, short millibels) { levels[bandIndex] = millibels; }
        @Override public void setEnabled(boolean enabled) { this.enabled = enabled; }
        @Override public void release() { this.released = true; }
    }

    @Test public void gaplessTransitionAdvancesPreservingDuplicateQueueEntriesAndCleansFinishedItem() throws Exception {
        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            JSONObject first = demoTrack("first-light", "dup-slot-1", "First light (1)");
            JSONObject second = demoTrack("first-light", "dup-slot-2", "First light (2)");
            JSONArray q = new JSONArray().put(first).put(second);

            service.play(PlaybackService.object("id", "first-light", "track", first, "tracks", q, "index", 0, "autoplay", false),
                    () -> { }, err -> fail(err));
            settle();
            awaitPlaying(service);

            assertEquals(1, service.player.getMediaItemCount());
            long revBefore = new JSONObject(PlaybackService.latestSnapshot).getLong("queueRevision");

            // Invoke prepareNext directly (simulating 1500ms playing timer) and confirm 2nd MediaItem attaches.
            Field prepField = PlaybackService.class.getDeclaredField("prepareNext");
            prepField.setAccessible(true);
            ((Runnable) prepField.get(service)).run();
            settle();

            assertEquals(2, service.player.getMediaItemCount());
            MediaItem secondItem = service.player.getMediaItemAt(1);
            assertEquals("first-light", secondItem.mediaId);

            // Simulate natural gapless transition to index 1.
            service.player.seekTo(1, 0L);
            Method transitionMethod = PlaybackService.class.getDeclaredMethod("handleMediaItemTransition", MediaItem.class, int.class);
            transitionMethod.setAccessible(true);
            transitionMethod.invoke(service, secondItem, Player.MEDIA_ITEM_TRANSITION_REASON_AUTO);
            ShadowLooper.idleMainLooper();

            // Finished item 0 removed; slot 2 is now active at queueIndex 1!
            assertEquals(1, service.player.getMediaItemCount());
            JSONObject snap = new JSONObject(PlaybackService.latestSnapshot);
            assertEquals(1, snap.getInt("queueIndex"));
            assertEquals("dup-slot-2", snap.getJSONObject("track").getString("queueId"));
            assertTrue(snap.getLong("queueRevision") > revBefore);

            // Queue edit or pause clears any trailing prepared MediaItem cleanly.
            ((Runnable) prepField.get(service)).run();
            settle();
            service.pause();
            assertEquals(1, service.player.getMediaItemCount());
        } finally {
            service.onDestroy();
        }
    }

    @Test public void podcastSpeedAndQuickSeekApplyToPodcastsOnlyAndPersistAcrossRestarts() throws Exception {
        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            JSONObject music = demoTrack("first-light", "m1", "Music Track");
            JSONObject podcast = podcastTrack("podtrack001", "p1", "Episode 1");
            JSONArray q = new JSONArray().put(music).put(podcast);
            service.setQueue(PlaybackService.object("tracks", q, "index", 0, "autoplay", false));

            Field trackField = PlaybackService.class.getDeclaredField("track");
            trackField.setAccessible(true);
            trackField.set(service, music);
            service.applyEffectivePlaybackSpeed();
            service.emit();

            // Music keeps 1.0x speed and normal Previous/Next without podcast seek-back/forward overrides.
            assertFalse(service.isPodcastActive());
            assertEquals(1.0f, service.player.getPlaybackParameters().speed, 0.001f);
            assertEquals(5_000L, service.sessionPlayer.getSeekBackIncrement());
            assertEquals(15_000L, service.sessionPlayer.getSeekForwardIncrement());
            assertFalse(service.sessionPlayer.getAvailableCommands().contains(Player.COMMAND_SEEK_BACK));

            // Switch to podcast episode and apply 1.5x speed + -15s/+30s quick seek.
            Field indexField = PlaybackService.class.getDeclaredField("queueIndex");
            indexField.setAccessible(true);
            indexField.setInt(service, 1);
            trackField.set(service, podcast);
            service.player.setMediaItem(new MediaItem.Builder().setMediaId("podtrack001").setUri("asset:///audio/first-light.wav").build());
            service.setPodcastSpeed(1.5);
            service.player.seekTo(20_000L);
            service.emit();

            assertTrue(service.isPodcastActive());
            assertEquals(1.5f, service.player.getPlaybackParameters().speed, 0.001f);
            assertEquals(15_000L, service.sessionPlayer.getSeekBackIncrement());
            assertEquals(30_000L, service.sessionPlayer.getSeekForwardIncrement());
            assertTrue(service.sessionPlayer.getAvailableCommands().contains(Player.COMMAND_SEEK_BACK));
            assertTrue(service.sessionPlayer.getAvailableCommands().contains(Player.COMMAND_SEEK_FORWARD));

            service.sessionPlayer.seekForward();
            assertEquals(50_000L, service.currentTrackPositionMs());
            service.sessionPlayer.seekBack();
            assertEquals(35_000L, service.currentTrackPositionMs());
            service.seekByDeltaMs(-60_000L);
            assertEquals(0L, service.currentTrackPositionMs());

            // Switching back to Music resets ExoPlayer speed to 1.0x without erasing saved podcastSpeed (1.5x)!
            indexField.setInt(service, 0);
            trackField.set(service, music);
            service.applyEffectivePlaybackSpeed();
            assertEquals(1.0f, service.player.getPlaybackParameters().speed, 0.001f);
            assertEquals(1.5f, service.getPodcastSpeed(), 0.001f);

            // Cycle speed from 1.5x -> 1.75x -> 2.0x -> 0.75x.
            assertEquals(1.75f, service.cyclePodcastSpeed(), 0.001f);
            assertEquals(2.0f, service.cyclePodcastSpeed(), 0.001f);
            assertEquals(0.75f, service.cyclePodcastSpeed(), 0.001f);
        } finally {
            service.onDestroy();
        }

        // Recreated service restores saved 0.75x podcastSpeed cleanly.
        PlaybackService restored = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            restored.emit();
            assertEquals(0.75f, restored.getPodcastSpeed(), 0.001f);
            assertEquals(0.75, new JSONObject(PlaybackService.latestSnapshot).getDouble("podcastSpeed"), 0.001);
        } finally {
            restored.onDestroy();
        }
    }

    @Test public void equalizerInterpolatesBandsHandlesFailureSafelyAndPersistsIndependently() throws Exception {
        FakeEqBackend fake = new FakeEqBackend(new int[] { 60, 230, 910, 3600, 14000 }, (short) -1200, (short) 1200);
        AudioEqualizer eq = new AudioEqualizer(
                context.getSharedPreferences("playback", Context.MODE_PRIVATE),
                sessionId -> fake);
        eq.attach(42);
        assertFalse(eq.isEnabled());
        assertFalse(fake.enabled);

        eq.applyPayload(PlaybackService.object("enabled", true, "preset", "bass"));
        assertTrue(eq.isEnabled());
        assertTrue(fake.enabled);
        assertEquals("bass", eq.getPreset());
        assertEquals(600, fake.levels[0]);
        assertEquals(400, fake.levels[1]);
        assertEquals(0, fake.levels[2]);
        assertEquals(0, fake.levels[3]);
        assertEquals(100, fake.levels[4]);

        // Custom band change updates preset to "custom" and clamps values.
        eq.applyPayload(PlaybackService.object("bands", new JSONArray().put(20).put(0).put(-15).put(2).put(3)));
        assertEquals("custom", eq.getPreset());
        assertArrayEquals(new int[] { 12, 0, -12, 2, 3 }, eq.getBands());
        assertEquals(1200, fake.levels[0]);
        assertEquals(-1200, fake.levels[2]);

        // Failing hardware audiofx backend never throws and leaves audio path unblocked.
        AudioEqualizer failing = new AudioEqualizer(null, sessionId -> {
            throw new UnsupportedOperationException("No hardware EQ");
        });
        failing.attach(99);
        assertTrue(failing.isHardwareFailed());
        assertFalse(failing.toJson().getBoolean("available"));

        // Service persistence + independence from normalization and volume.
        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            service.player.setVolume(0.35f);
            service.remoteCommand("normalization", PlaybackService.object("enabled", false));
            service.remoteCommand("equalizer", PlaybackService.object("enabled", true, "preset", "vocal"));
            JSONObject snap = new JSONObject(PlaybackService.latestSnapshot);
            assertEquals("vocal", snap.getJSONObject("equalizer").getString("preset"));
            assertTrue(snap.getJSONObject("equalizer").getBoolean("enabled"));
            assertFalse(snap.getBoolean("normalization"));
            assertEquals(0.35f, service.player.getVolume(), 0.001f);
        } finally {
            service.onDestroy();
        }
    }
}
