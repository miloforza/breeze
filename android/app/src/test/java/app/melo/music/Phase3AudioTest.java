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
        FakeEqBackend fake = new FakeEqBackend(
                new int[] { 31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000 },
                (short) -1200, (short) 1200);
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
        assertEquals(600, fake.levels[1]);
        assertEquals(500, fake.levels[2]);
        assertEquals(300, fake.levels[3]);
        assertEquals(100, fake.levels[4]);
        assertEquals(0, fake.levels[5]);

        // AutoEq preset slug is preserved when bands match.
        eq.applyPayload(PlaybackService.object(
                "preset", "autoeq:sony-wh-1000xm4",
                "bands", new JSONArray(new int[] { -4, -5, -4, -2, 1, 2, 4, 3, 2, 3 })));
        assertEquals("autoeq:sony-wh-1000xm4", eq.getPreset());
        assertEquals(-400, fake.levels[0]);

        // Custom band change updates preset to "custom" and clamps values.
        eq.applyPayload(PlaybackService.object("bands", new JSONArray(new int[] { 20, 0, -15, 2, 3, 0, 0, 0, 0, 0 })));
        assertEquals("custom", eq.getPreset());
        assertArrayEquals(new int[] { 12, 0, -12, 2, 3, 0, 0, 0, 0, 0 }, eq.getBands());
        assertEquals(1200, fake.levels[0]);
        assertEquals(-1200, fake.levels[2]);

        // Primary 10-band failure falls back transparently to 5-band backend without throwing.
        FakeEqBackend fallback = new FakeEqBackend(new int[] { 60, 230, 910, 3600, 14000 }, (short) -1200, (short) 1200);
        AudioEqualizer withFallback = new AudioEqualizer(
                null,
                sessionId -> { throw new UnsupportedOperationException("No DynamicsProcessing"); },
                sessionId -> fallback);
        withFallback.attach(77);
        assertFalse(withFallback.isHardwareFailed());
        assertEquals("equalizer", withFallback.getBackendName());

        // Legacy 5-band preferences migrate cleanly on restore.
        context.getSharedPreferences("playback_legacy", Context.MODE_PRIVATE).edit()
                .putBoolean("eq_enabled", true)
                .putString("eq_preset", "custom")
                .putString("eq_bands", "6,0,0,0,-6")
                .commit();
        AudioEqualizer migrated = new AudioEqualizer(
                context.getSharedPreferences("playback_legacy", Context.MODE_PRIVATE),
                sessionId -> fake);
        assertEquals(10, migrated.getBands().length);
        assertEquals(6, migrated.getBands()[0]);
        assertEquals(-6, migrated.getBands()[9]);

        // Failing both primary and fallback never throws and leaves audio path unblocked.
        AudioEqualizer failing = new AudioEqualizer(null, sessionId -> {
            throw new UnsupportedOperationException("No hardware EQ");
        });
        failing.attach(99);
        assertTrue(failing.isHardwareFailed());
        assertFalse(failing.toJson().getBoolean("available"));

        // Service persistence + independence from normalization and volume.
        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            service.setMasterVolume(0.35f);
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

    @Test public void crossfadePolicyGatesMusicOnlyComputesEqualPowerAndRestoresVolumeOnCancel() throws Exception {
        assertEquals(0, CrossfadePolicy.sanitizeSeconds(0));
        assertEquals(0, CrossfadePolicy.sanitizeSeconds(-2));
        assertEquals(4, CrossfadePolicy.sanitizeSeconds(3));
        assertEquals(6, CrossfadePolicy.sanitizeSeconds(6));

        JSONObject music1 = demoTrack("first-light", "m1", "Song 1");
        JSONObject music2 = demoTrack("slow-orbit", "m2", "Song 2");
        JSONObject pod = podcastTrack("podtrack001", "p1", "Episode 1");
        JSONObject quran = PlaybackService.object("id", "q1", "kind", "quran", "title", "Surah");

        assertTrue(CrossfadePolicy.isEligible(4, music1, music2, "off", false, false, 60_000L));
        assertFalse(CrossfadePolicy.isEligible(0, music1, music2, "off", false, false, 60_000L));
        assertFalse(CrossfadePolicy.isEligible(4, music1, pod, "off", false, false, 60_000L));
        assertFalse(CrossfadePolicy.isEligible(4, pod, music2, "off", false, false, 60_000L));
        assertFalse(CrossfadePolicy.isEligible(4, music1, quran, "off", false, false, 60_000L));
        assertFalse(CrossfadePolicy.isEligible(4, music1, music2, "one", false, false, 60_000L));
        assertFalse(CrossfadePolicy.isEligible(4, music1, music2, "off", true, false, 60_000L));
        assertFalse(CrossfadePolicy.isEligible(4, music1, music2, "off", false, true, 60_000L));
        assertFalse(CrossfadePolicy.isEligible(6, music1, music2, "off", false, false, 15_000L));

        assertEquals(0.8f, CrossfadePolicy.outgoingGain(0f, 0.8f), 0.001f);
        assertEquals(0.0f, CrossfadePolicy.outgoingGain(1f, 0.8f), 0.001f);
        assertEquals(0.0f, CrossfadePolicy.incomingGain(0f, 0.8f), 0.001f);
        assertEquals(0.8f, CrossfadePolicy.incomingGain(1f, 0.8f), 0.001f);

        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            service.setMasterVolume(0.6f);
            service.remoteCommand("crossfade", PlaybackService.object("seconds", 4));
            assertEquals(4, service.getCrossfadeSeconds());
            JSONObject snap = new JSONObject(PlaybackService.latestSnapshot);
            assertEquals(4, snap.getInt("crossfadeSeconds"));
            assertEquals(0.6, snap.getDouble("volume"), 0.001);

            service.player.setVolume(0.15f);
            java.lang.reflect.Field f = PlaybackService.class.getDeclaredField("crossfading");
            f.setAccessible(true);
            f.setBoolean(service, true);
            service.cancelCrossfade();
            assertEquals(0.6f, service.player.getVolume(), 0.001f);
        } finally {
            service.onDestroy();
        }
    }

    @Test public void crossfadeArmsStartsFadesAndHandsOffCleanlyEvenAfterSeek() throws Exception {
        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            JSONObject first = demoTrack("first-light", "cf-slot-1", "First light");
            JSONObject second = demoTrack("slow-orbit", "cf-slot-2", "Slow orbit");
            JSONArray q = new JSONArray().put(first).put(second);

            service.setMasterVolume(0.7f);
            service.remoteCommand("crossfade", PlaybackService.object("seconds", 4));
            service.play(PlaybackService.object("id", "first-light", "track", first, "tracks", q, "index", 0, "autoplay", false),
                    () -> { }, err -> fail(err));
            settle();
            awaitPlaying(service);

            Field prepField = PlaybackService.class.getDeclaredField("prepareNext");
            prepField.setAccessible(true);
            ((Runnable) prepField.get(service)).run();
            settle();

            // Eligible crossfade keeps primary player at 1 item (does not append gaplessly).
            assertEquals(1, service.player.getMediaItemCount());

            // Seek to 6 s remaining (30 s of 36 s track) -> should arm secondary crossfadePlayer.
            service.seekSessionTo(30_000L);
            Field cfPlayerField = PlaybackService.class.getDeclaredField("crossfadePlayer");
            cfPlayerField.setAccessible(true);
            androidx.media3.exoplayer.ExoPlayer cfPlayer = null;
            long armDeadline = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(10);
            while (cfPlayer == null && System.nanoTime() < armDeadline) {
                ShadowLooper.idleMainLooper(50, java.util.concurrent.TimeUnit.MILLISECONDS);
                Thread.sleep(10);
                cfPlayer = (androidx.media3.exoplayer.ExoPlayer) cfPlayerField.get(service);
            }
            assertNotNull("crossfadePlayer should arm when seeking near end", cfPlayer);

            long readyDeadline = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(10);
            while (cfPlayer.getPlaybackState() != Player.STATE_READY && System.nanoTime() < readyDeadline) {
                ShadowLooper.idleMainLooper(20, java.util.concurrent.TimeUnit.MILLISECONDS);
                Thread.sleep(10);
            }
            assertEquals(Player.STATE_READY, cfPlayer.getPlaybackState());

            // Seek into the 4 s crossfade window -> pollCrossfade should re-arm and start fading!
            service.seekSessionTo(33_000L);
            Field cfField = PlaybackService.class.getDeclaredField("crossfading");
            cfField.setAccessible(true);
            long fadeDeadline = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(10);
            while (!cfField.getBoolean(service) && System.nanoTime() < fadeDeadline) {
                ShadowLooper.idleMainLooper(50, java.util.concurrent.TimeUnit.MILLISECONDS);
                Thread.sleep(10);
            }
            cfPlayer = (androidx.media3.exoplayer.ExoPlayer) cfPlayerField.get(service);
            assertTrue("crossfading should be true inside fade window", cfField.getBoolean(service));
            assertNotNull("crossfadePlayer should be active while fading", cfPlayer);

            // Complete handoff -> swaps player, advances queueIndex to 1, restores masterVolume 0.7f.
            Method completeMethod = PlaybackService.class.getDeclaredMethod("completeCrossfade");
            completeMethod.setAccessible(true);
            completeMethod.invoke(service);
            ShadowLooper.idleMainLooper();

            assertSame(cfPlayer, service.player);
            assertFalse(cfField.getBoolean(service));
            assertEquals(0.7f, service.player.getVolume(), 0.001f);
            JSONObject snap = new JSONObject(PlaybackService.latestSnapshot);
            assertEquals(1, snap.getInt("queueIndex"));
            assertEquals("cf-slot-2", snap.getJSONObject("track").getString("queueId"));
        } finally {
            service.onDestroy();
        }
    }

    @Test public void repeatAndShuffleCommandsPersistAcrossServiceRecreation() throws Exception {
        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            JSONObject first = demoTrack("first-light", "rep-1", "First light");
            JSONObject second = demoTrack("slow-orbit", "rep-2", "Slow orbit");
            service.setQueue(PlaybackService.object("tracks", new JSONArray().put(first).put(second), "index", 0));

            long revBefore = new JSONObject(PlaybackService.latestSnapshot).getLong("queueRevision");
            service.remoteCommand("repeat", PlaybackService.object("value", "all"));
            service.remoteCommand("shuffle", PlaybackService.object("value", true));

            JSONObject snap = new JSONObject(PlaybackService.latestSnapshot);
            assertEquals("all", snap.getString("repeat"));
            assertTrue(snap.getBoolean("shuffle"));
            assertTrue(snap.getLong("queueRevision") > revBefore);

            service.remoteCommand("repeat", PlaybackService.object("value", "off"));
            assertEquals("off", new JSONObject(PlaybackService.latestSnapshot).getString("repeat"));
        } finally {
            service.onDestroy();
        }

        PlaybackService restored = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            restored.emit();
            JSONObject snap = new JSONObject(PlaybackService.latestSnapshot);
            assertEquals("off", snap.getString("repeat"));
            assertTrue(snap.getBoolean("shuffle"));
        } finally {
            restored.onDestroy();
        }
    }
}
