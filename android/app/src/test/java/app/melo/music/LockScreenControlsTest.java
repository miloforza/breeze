package app.melo.music;

import static org.junit.Assert.*;

import android.app.Application;
import android.content.Context;
import android.graphics.Bitmap;
import android.util.AtomicFile;
import androidx.media3.common.HeartRating;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MediaMetadata;
import androidx.media3.common.Player;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.lang.reflect.Field;
import java.util.List;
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
@Config(sdk = 33, application = Application.class, shadows = OfflineLibraryTest.PosixAtomicFileShadow.class)
public final class LockScreenControlsTest {
    private Context context;

    @Before public void reset() throws Exception {
        context = RuntimeEnvironment.getApplication();
        new AtomicFile(new File(context.getFilesDir(), "playback-state.json")).delete();
        new AtomicFile(new File(context.getFilesDir(), "playback-reactions.json")).delete();
        File artDir = new File(context.getFilesDir(), "artwork-cache");
        if (artDir.exists()) {
            File[] files = artDir.listFiles();
            if (files != null) for (File f : files) f.delete();
        }
        Field reactionsInstance = PlaybackReactions.class.getDeclaredField("instance");
        reactionsInstance.setAccessible(true);
        reactionsInstance.set(null, null);
        context.getSharedPreferences("playback", Context.MODE_PRIVATE).edit().clear().commit();
    }

    private JSONObject musicTrack(String id, String title, String albumTitle, String thumb) {
        JSONObject track = PlaybackService.object(
                "id", id,
                "source", "youtube",
                "kind", "music",
                "title", title,
                "artist", "Breeze Artist",
                "thumbnail", thumb,
                "queueId", id + "-slot",
                "queueOrigin", "context",
                "duration", 180);
        try {
            JSONObject album = PlaybackService.object("id", "MPREfixture", "title", albumTitle);
            JSONObject artist = PlaybackService.object("id", "UCaaaaaaaaaaaaaaaaaaaaaa", "name", "Breeze Artist");
            track.put("catalog", PlaybackService.object(
                    "provider", "youtube-music",
                    "recordingType", "audio",
                    "evidence", "catalog-song",
                    "album", album,
                    "artists", new JSONArray().put(artist)));
        } catch (Exception ignored) { }
        return track;
    }

    private void setField(Object owner, String name, Object value) throws Exception {
        Field field = owner.getClass().getDeclaredField(name);
        field.setAccessible(true);
        field.set(owner, value);
    }

    private PlaybackService fixtureService(JSONObject firstTrack, JSONObject secondTrack) throws Exception {
        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        JSONArray queue = new JSONArray().put(firstTrack);
        if (secondTrack != null) queue.put(secondTrack);
        service.setQueue(PlaybackService.object("tracks", queue, "index", 0, "autoplay", false));
        setField(service, "track", firstTrack);
        service.player.setMediaItem(new MediaItem.Builder()
                .setMediaId(firstTrack.getString("id"))
                .setUri("asset:///audio/first-light.wav")
                .build());
        service.emit();
        return service;
    }

    @Test public void artworkCandidatesUpgradeGoogleAndYoutubeUrlsSafely() {
        List<String> google = ArtworkStore.candidates(
                "https://lh3.googleusercontent.com/abc123=w120-h120-l90-rj", 1200);
        assertTrue(google.get(0).contains("=w1200-h1200"));
        assertTrue(google.get(0).contains("-l90-rj"));
        assertEquals("https://lh3.googleusercontent.com/abc123=w120-h120-l90-rj", google.get(1));

        List<String> yt = ArtworkStore.candidates("https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", 1200);
        assertEquals("https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg", yt.get(0));
        assertEquals("https://i.ytimg.com/vi/dQw4w9WgXcQ/sddefault.jpg", yt.get(1));
        assertEquals("https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", yt.get(2));

        assertTrue(ArtworkStore.candidates("http://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", 1200).isEmpty());
        assertTrue(ArtworkStore.candidates("https://user:pass@i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", 1200).isEmpty());
        assertTrue(ArtworkStore.isYoutubePlaceholder("https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg", 120));
        assertFalse(ArtworkStore.isYoutubePlaceholder("https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", 120));
    }

    @Test public void offlineArtworkCacheSurvivesOfflineLoadAndUnpin() throws Exception {
        String id = "aaaaaaaaaaa";
        Bitmap sample = Bitmap.createBitmap(400, 400, Bitmap.Config.ARGB_8888);
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        sample.compress(Bitmap.CompressFormat.JPEG, 90, bytes);
        File temp = ArtworkStore.tempCacheFile(context, id);
        temp.getParentFile().mkdirs();
        try (java.io.FileOutputStream out = new java.io.FileOutputStream(temp)) {
            out.write(bytes.toByteArray());
        }
        assertNotNull(ArtworkStore.cachedFile(context, id));
        ArtworkStore.promoteSaved(context, id);
        assertTrue(ArtworkStore.savedFile(context, id).isFile());
        assertFalse(temp.exists());

        Bitmap offlineLoaded = ArtworkStore.load(context, id, "https://example.invalid/thumb.jpg", false, false);
        assertNotNull(offlineLoaded);
        assertEquals(400, offlineLoaded.getWidth());

        ArtworkStore.unpin(context, id);
        assertNull(ArtworkStore.cachedFile(context, id));
    }

    @Test public void playbackReactionsPreservePendingNativeEditsOverStaleWebSync() throws Exception {
        PlaybackReactions reactions = PlaybackReactions.get(context);
        assertEquals("like", reactions.toggleLike("aaaaaaaaaaa"));
        assertEquals("dislike", reactions.markDislike("bbbbbbbbbbb"));

        JSONObject staleWeb = PlaybackService.object("aaaaaaaaaaa", "dislike", "ccccccccccc", "like");
        reactions.syncFromWeb(staleWeb);
        assertTrue(reactions.isLiked("aaaaaaaaaaa"));
        assertTrue(reactions.isDisliked("bbbbbbbbbbb"));
        assertTrue(reactions.isLiked("ccccccccccc"));

        reactions.acknowledgePending(new JSONArray().put("aaaaaaaaaaa").put("bbbbbbbbbbb"));
        assertEquals(0, reactions.pendingSnapshot().length());
        reactions.syncFromWeb(staleWeb);
        assertTrue(reactions.isDisliked("aaaaaaaaaaa"));
    }

    @Test public void sessionMetadataIncludesAlbumAndCachedLocalArtwork() throws Exception {
        String id = "aaaaaaaaaaa";
        Bitmap sample = Bitmap.createBitmap(240, 240, Bitmap.Config.ARGB_8888);
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        sample.compress(Bitmap.CompressFormat.JPEG, 85, bytes);
        File saved = ArtworkStore.savedFile(context, id);
        saved.getParentFile().mkdirs();
        try (java.io.FileOutputStream out = new java.io.FileOutputStream(saved)) {
            out.write(bytes.toByteArray());
        }
        JSONObject track = musicTrack(id, "Midnight Echoes", "Night Drive", "https://i.ytimg.com/vi/aaaaaaaaaaa/hqdefault.jpg");
        MediaMetadata meta = PlaybackService.buildSessionMetadata(context, track, true);
        assertEquals("Midnight Echoes", String.valueOf(meta.title));
        assertEquals("Breeze Artist", String.valueOf(meta.artist));
        assertEquals("Night Drive", String.valueOf(meta.albumTitle));
        assertEquals("file", meta.artworkUri.getScheme());
        assertTrue(meta.userRating instanceof HeartRating);
        assertTrue(((HeartRating) meta.userRating).isHeart());
    }

    @Test public void modeButtonCyclesRepeatOneRepeatAllShuffleAndOffAcrossRestarts() throws Exception {
        JSONObject t1 = musicTrack("aaaaaaaaaaa", "First", "Album", "");
        PlaybackService service = fixtureService(t1, null);
        try {
            assertEquals("off", service.playbackMode());
            assertEquals("one", service.cyclePlaybackMode());
            assertEquals("one", new JSONObject(PlaybackService.latestSnapshot).getString("repeat"));
            assertFalse(new JSONObject(PlaybackService.latestSnapshot).getBoolean("shuffle"));

            assertEquals("all", service.cyclePlaybackMode());
            assertEquals("all", new JSONObject(PlaybackService.latestSnapshot).getString("repeat"));
            assertFalse(new JSONObject(PlaybackService.latestSnapshot).getBoolean("shuffle"));

            assertEquals("shuffle", service.cyclePlaybackMode());
            assertTrue(new JSONObject(PlaybackService.latestSnapshot).getBoolean("shuffle"));
            assertEquals("off", new JSONObject(PlaybackService.latestSnapshot).getString("repeat"));

            assertEquals("off", service.cyclePlaybackMode());
            assertFalse(new JSONObject(PlaybackService.latestSnapshot).getBoolean("shuffle"));
            assertEquals("off", new JSONObject(PlaybackService.latestSnapshot).getString("repeat"));

            assertEquals("one", service.cyclePlaybackMode());
        } finally {
            service.onDestroy();
        }

        PlaybackService restored = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            restored.emit();
            assertEquals("one", restored.playbackMode());
            assertEquals("one", new JSONObject(PlaybackService.latestSnapshot).getString("playbackMode"));
        } finally {
            restored.onDestroy();
        }
    }

    @Test public void likeTogglesAndDislikeMarksAndSkipsOrPauses() throws Exception {
        JSONObject first = PlaybackService.object("id", "first-light", "title", "First light", "artist", "Breeze",
                "source", "local-demo", "kind", "music", "queueId", "q1", "queueOrigin", "context");
        JSONObject second = PlaybackService.object("id", "slow-orbit", "title", "Slow orbit", "artist", "Breeze",
                "source", "local-demo", "kind", "music", "queueId", "q2", "queueOrigin", "context");
        PlaybackService service = fixtureService(first, second);
        try {
            service.toggleLikeCurrent();
            JSONObject likedSnap = new JSONObject(PlaybackService.latestSnapshot);
            assertEquals("like", likedSnap.getString("trackReaction"));
            assertEquals("like", likedSnap.getJSONObject("pendingReactions").getString("first-light"));

            service.dislikeAndSkipCurrent();
            for (int i = 0; i < 40; i++) {
                Thread.sleep(10);
                ShadowLooper.idleMainLooper();
            }
            JSONObject afterSkip = new JSONObject(PlaybackService.latestSnapshot);
            assertEquals("slow-orbit", afterSkip.getString("trackId"));
            assertEquals("dislike", service.reactions.get("first-light"));

            // No next track left -> disliking pauses playback rather than keeping disliked track playing.
            service.dislikeAndSkipCurrent();
            assertFalse(service.player.getPlayWhenReady());
            assertEquals("dislike", service.reactions.get("slow-orbit"));
        } finally {
            service.onDestroy();
        }
    }

    @Test public void lockScreenPlayerPreferencePersistsAcrossRecreation() throws Exception {
        JSONObject t1 = musicTrack("aaaaaaaaaaa", "Track", "Album", "");
        PlaybackService service = fixtureService(t1, null);
        try {
            assertTrue(new JSONObject(PlaybackService.latestSnapshot).getBoolean("lockScreenPlayer"));
            service.setLockScreenPlayerEnabled(false);
            assertFalse(new JSONObject(PlaybackService.latestSnapshot).getBoolean("lockScreenPlayer"));
        } finally {
            service.onDestroy();
        }
        PlaybackService restored = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            restored.emit();
            assertFalse(new JSONObject(PlaybackService.latestSnapshot).getBoolean("lockScreenPlayer"));
        } finally {
            restored.onDestroy();
        }
    }

    @Test public void sessionPlayerIsolatesTimelineAndSeeksDuringTrackSwitch() throws Exception {
        JSONObject first = PlaybackService.object("id", "first-light", "title", "Track A", "artist", "Artist A",
                "source", "local-demo", "kind", "music", "queueId", "q1", "queueOrigin", "context", "duration", 200);
        JSONObject second = musicTrack("bbbbbbbbbbb", "Track B", "Album B", "");
        second.put("duration", 150);
        PlaybackService service = fixtureService(first, second);
        try {
            service.player.seekTo(95_000L);
            assertEquals(95_000L, service.sessionPlayer.getCurrentPosition());

            // Simulate switching to Track B while Track A remains on ExoPlayer during async resolution.
            setField(service, "track", second);
            setField(service, "loading", true);
            setField(service, "restoredPosition", 0L);
            service.emit();

            assertEquals(0L, service.sessionPlayer.getCurrentPosition());
            assertEquals(150_000L, service.sessionPlayer.getDuration());
            JSONObject snap = new JSONObject(PlaybackService.latestSnapshot);
            assertEquals(0.0, snap.getDouble("currentTime"), 0.01);
            assertEquals(150.0, snap.getDouble("duration"), 0.01);

            service.sessionPlayer.seekTo(42_000L);
            assertEquals(42_000L, service.sessionPlayer.getCurrentPosition());
            assertEquals(95_000L, service.player.getCurrentPosition());
        } finally {
            service.onDestroy();
        }
    }
}
