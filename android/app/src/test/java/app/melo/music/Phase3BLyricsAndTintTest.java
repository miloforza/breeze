package app.melo.music;

import static org.junit.Assert.*;

import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 34)
public final class Phase3BLyricsAndTintTest {

    @Test
    public void cleanTitleAndArtistStripYoutubeNoise() {
        assertEquals("Midnight City", LyricsClient.cleanTitle("Midnight City (Official Audio)"));
        assertEquals("Time", LyricsClient.cleanTitle("Time [Lyrics] (Remastered 2011)"));
        assertEquals("Blue", LyricsClient.cleanTitle("Blue (feat. Guest Artist) [Official Video]"));
        assertEquals("M83", LyricsClient.cleanArtist("M83 - Topic"));
        assertEquals("Adele", LyricsClient.cleanArtist("AdeleVEVO"));
    }

    @Test
    public void lookupPrefersDirectGetAndCachesResult() {
        List<String> urls = new ArrayList<>();
        LyricsClient.Fetcher fetcher = url -> {
            urls.add(url);
            return new LyricsClient.FetchResponse(200,
                    "{\"trackName\":\"Midnight City\",\"artistName\":\"M83\",\"syncedLyrics\":\"[00:12.00]Waiting in a car\",\"plainLyrics\":\"Waiting in a car\",\"instrumental\":false,\"duration\":243}");
        };

        JSONObject first = LyricsClient.lookup("Midnight City (Official Video)", "M83 - Topic", "Hurry Up", 243, fetcher, true);
        assertTrue(first.optBoolean("found"));
        assertEquals("[00:12.00]Waiting in a car", first.optString("syncedLyrics"));
        assertEquals(1, urls.size());
        assertTrue(urls.get(0).contains("/get?track_name=Midnight+City&artist_name=M83"));

        JSONObject second = LyricsClient.lookup("Midnight City", "M83", "Hurry Up", 243, fetcher, true);
        assertTrue(second.optBoolean("found"));
        assertEquals(1, urls.size());
    }

    @Test
    public void lookupFallsBackToSearchAndPicksSyncedDurationMatch() {
        List<String> urls = new ArrayList<>();
        LyricsClient.Fetcher fetcher = url -> {
            urls.add(url);
            if (url.contains("/get?")) return new LyricsClient.FetchResponse(404, "");
            return new LyricsClient.FetchResponse(200, "["
                    + "{\"trackName\":\"Track A\",\"artistName\":\"Artist A\",\"plainLyrics\":\"Plain only\",\"duration\":200},"
                    + "{\"trackName\":\"Track A\",\"artistName\":\"Artist A\",\"syncedLyrics\":\"[00:05.00]Synced line\",\"duration\":201}"
                    + "]");
        };

        JSONObject res = LyricsClient.lookup("Track A", "Artist A", "", 200, fetcher, false);
        assertTrue(res.optBoolean("found"));
        assertEquals("[00:05.00]Synced line", res.optString("syncedLyrics"));
        assertEquals(2, urls.size());
    }

    @Test
    public void lookupHandlesNetworkErrorWithoutCachingFailure() {
        LyricsClient.Fetcher failing = url -> { throw new IOException("offline"); };
        JSONObject err = LyricsClient.lookup("Offline Song", "Offline Artist", "", 180, failing, true);
        assertFalse(err.optBoolean("found"));
        assertTrue(err.optBoolean("offline"));

        LyricsClient.Fetcher recovered = url -> new LyricsClient.FetchResponse(200,
                "{\"trackName\":\"Offline Song\",\"artistName\":\"Offline Artist\",\"instrumental\":true}");
        JSONObject ok = LyricsClient.lookup("Offline Song", "Offline Artist", "", 180, recovered, true);
        assertTrue(ok.optBoolean("found"));
        assertTrue(ok.optBoolean("instrumental"));
    }

    @Test
    public void ambientRgbSamplerExtractsVibrantAndHandlesEmpty() {
        assertNull(ArtworkStore.sampleAmbientRgbFromPixels(null, 0, 0));
        int[] pixels = new int[16 * 16];
        for (int i = 0; i < pixels.length; i++) {
            pixels[i] = 0xFFE64833; // vivid warm red-orange
        }
        int[] rgb = ArtworkStore.sampleAmbientRgbFromPixels(pixels, 16, 16);
        assertNotNull(rgb);
        assertTrue(rgb[0] > 200);
        assertTrue(rgb[1] < 100);
        assertTrue(rgb[2] < 80);
    }
}
