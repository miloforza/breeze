package app.melo.music;

import static org.junit.Assert.*;
import static org.robolectric.Shadows.shadowOf;

import android.app.Application;
import android.content.Context;
import android.content.Intent;
import android.util.AtomicFile;
import java.io.File;
import java.lang.reflect.Method;
import java.util.LinkedHashSet;
import java.util.Set;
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

/** 0.6.30 Phase 3D: Recents swipe stops audio; artist names and suggestions are clean and pictured. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 33, application = Application.class, shadows = OfflineLibraryTest.PosixAtomicFileShadow.class)
public final class Phase3DBehaviorTest {
    private Context context;

    @Before public void setUp() {
        context = RuntimeEnvironment.getApplication();
        new AtomicFile(new File(context.getFilesDir(), "playback-state.json")).delete();
        context.getSharedPreferences("playback", Context.MODE_PRIVATE).edit().clear().commit();
        HomeWidgets.resetForTest();
    }

    @Test public void swipingFromRecentsPausesKeepsQueueAndStopsService() throws Exception {
        PlaybackService service = Robolectric.buildService(PlaybackService.class).create().get();
        try {
            JSONObject track = PlaybackService.object("id", "first-light", "source", "local-demo", "kind", "music",
                    "title", "First light", "artist", "Breeze studio", "duration", 36, "queueId", "r1", "queueOrigin", "manual");
            java.util.concurrent.atomic.AtomicReference<String> playError = new java.util.concurrent.atomic.AtomicReference<>();
            service.play(PlaybackService.object("id", "first-light", "track", track, "tracks", new JSONArray().put(track), "index", 0, "autoplay", false),
                    () -> { }, playError::set);
            long deadline = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(15);
            while (!service.player.isPlaying() && playError.get() == null && System.nanoTime() < deadline) {
                ShadowLooper.idleMainLooper(20, java.util.concurrent.TimeUnit.MILLISECONDS);
                Thread.sleep(10);
            }
            assertNull("demo track failed: " + playError.get(), playError.get());
            assertTrue("demo track never started playing (state=" + service.player.getPlaybackState()
                    + ", playWhenReady=" + service.player.getPlayWhenReady() + ")", service.player.isPlaying());

            service.onTaskRemoved(new Intent());
            ShadowLooper.idleMainLooper();

            assertFalse("audio stops when Breeze is swiped away", service.player.isPlaying());
            assertTrue("the service stops itself", shadowOf(service).isStoppedBySelf());
            java.lang.reflect.Field field = PlaybackService.class.getDeclaredField("queue");
            field.setAccessible(true);
            @SuppressWarnings("unchecked") java.util.List<JSONObject> queue = (java.util.List<JSONObject>) field.get(service);
            assertEquals("the queue is kept for the next launch", "first-light", queue.get(0).getString("id"));
        } finally {
            service.onDestroy();
        }
    }

    @Test public void youtubeTopicChannelsShowTheArtistsOwnName() {
        assertEquals("Raça Negra", YouTubeRepository.cleanArtist("Raça Negra - Topic"));
        assertEquals("Zezé Di Camargo & Luciano", YouTubeRepository.cleanArtist("Zezé Di Camargo & Luciano - topic "));
        assertEquals("Topic Band", YouTubeRepository.cleanArtist("Topic Band"));
        assertEquals("", YouTubeRepository.cleanArtist(null));
    }

    @Test public void artistSuggestionsKeepIdAndPicture() throws Exception {
        String artistId = "UCzezediCamargoLuciano00";
        JSONObject row = new JSONObject()
                .put("navigationEndpoint", new JSONObject().put("browseEndpoint", new JSONObject().put("browseId", artistId)
                        .put("browseEndpointContextSupportedConfigs", new JSONObject().put("browseEndpointContextMusicConfig",
                                new JSONObject().put("pageType", "MUSIC_PAGE_TYPE_ARTIST")))))
                .put("flexColumns", new JSONArray().put(new JSONObject().put("musicResponsiveListItemFlexColumnRenderer",
                        new JSONObject().put("text", new JSONObject().put("runs", new JSONArray().put(new JSONObject().put("text", "Zezé Di Camargo & Luciano")))))))
                .put("thumbnail", new JSONObject().put("musicThumbnailRenderer", new JSONObject().put("thumbnail", new JSONObject()
                        .put("thumbnails", new JSONArray().put(new JSONObject().put("url", "https://lh3.googleusercontent.com/zezeluciano=w120-h120-l90-rj").put("width", 120).put("height", 120))))));
        JSONObject page = new JSONObject().put("contents", new JSONArray()
                .put(new JSONObject().put("searchSuggestionRenderer", new JSONObject().put("suggestion", new JSONObject().put("runs", new JSONArray().put(new JSONObject().put("text", "zeze di camargo e luciano"))))))
                .put(new JSONObject().put("musicResponsiveListItemRenderer", row)));
        Method collect = MusicCatalog.class.getDeclaredMethod("collectMusicSuggestions", Object.class, String.class, JSONArray.class, Set.class, int.class);
        collect.setAccessible(true);
        JSONArray out = new JSONArray();
        collect.invoke(null, page, "music", out, new LinkedHashSet<String>(), 0);

        assertEquals(2, out.length());
        assertEquals("query", out.getJSONObject(0).getString("type"));
        JSONObject artist = out.getJSONObject(1);
        assertEquals("artist", artist.getString("type"));
        assertEquals(artistId, artist.getString("id"));
        assertEquals("Zezé Di Camargo & Luciano", artist.getString("text"));
        assertEquals("Artist", artist.getString("subtitle"));
        assertTrue(artist.getString("thumbnail"), artist.getString("thumbnail").startsWith("https://lh3.googleusercontent.com/zezeluciano"));
    }
}
