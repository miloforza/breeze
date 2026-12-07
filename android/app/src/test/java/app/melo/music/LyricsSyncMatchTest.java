package app.melo.music;

import static org.junit.Assert.*;

import java.util.ArrayList;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

/** 0.6.29: LRCLIB reuses one timing file across editions; only trust files that fit the recording. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 34)
public final class LyricsSyncMatchTest {
    private static final String SHARED = "[00:17.89]Primeira linha\\n[01:30.00]Refrão\\n[03:59.12]Última linha";
    private static final String ALT = "[00:17.32]Primeira linha\\n[01:31.00]Refrão\\n[04:03.28]Última linha";

    private static String entry(long id, double duration, String synced) {
        return "{\"id\":" + id + ",\"trackName\":\"Essa Tal Liberdade\",\"artistName\":\"Só Pra Contrariar\","
                + "\"albumName\":\"A\",\"duration\":" + duration + ",\"syncedLyrics\":\"" + synced + "\",\"plainLyrics\":\"Primeira linha\"}";
    }

    private static final String ESSA_TAL = "[" + entry(29355537, 262, SHARED) + "," + entry(31897729, 176, SHARED) + ","
            + entry(11141418, 243, SHARED) + "," + entry(40778736, 243, ALT) + "," + entry(31587232, 277, SHARED) + "]";

    @Test
    public void lastLineAndDurationDecideWhetherSyncedFits() throws Exception {
        assertEquals(239.12, LyricsClient.lastSyncedTime("[00:17.89]a\n[03:59.12]b"), 0.001);
        JSONObject e243 = LyricsClient.parseEntry(new JSONObject(entry(1, 243, SHARED)));
        JSONObject e262 = LyricsClient.parseEntry(new JSONObject(entry(2, 262, SHARED)));
        assertTrue(LyricsClient.syncedFitsDuration(e243, 245));
        assertFalse(LyricsClient.syncedFitsDuration(e262, 245));
        assertFalse(LyricsClient.syncedFitsDuration(e243, 221));
    }

    @Test
    public void picksClosestEditionAndFallsBackToPlainWhenNoneFits() throws Exception {
        JSONArray items = new JSONArray(ESSA_TAL);
        JSONObject best = LyricsClient.pickBestSearchMatch(items, "Essa Tal Liberdade", "Só Pra Contrariar", 244);
        assertEquals(243, best.optDouble("duration"), 0.01);
        assertFalse(best.optString("syncedLyrics").isEmpty());

        JSONObject acoustic = LyricsClient.pickBestSearchMatch(items, "Essa Tal Liberdade", "Só Pra Contrariar", 176);
        assertEquals("", acoustic.optString("syncedLyrics"));
        assertTrue(acoustic.optBoolean("syncedMismatch"));
        assertFalse(acoustic.optString("plainLyrics").isEmpty());

        JSONObject oldBug = LyricsClient.pickBestSearchMatch(new JSONArray("["
                + "{\"trackName\":\"Song\",\"artistName\":\"Band\",\"plainLyrics\":\"Right edition\",\"duration\":200},"
                + "{\"trackName\":\"Song\",\"artistName\":\"Band\",\"syncedLyrics\":\"[00:05.00]Wrong\\n[03:40.00]End\",\"duration\":230}]"),
                "Song", "Band", 200);
        assertEquals("Right edition", oldBug.optString("plainLyrics"));
        assertEquals("", oldBug.optString("syncedLyrics"));
    }

    @Test
    public void foldsAccentsSkipsOtherTitlesAndIgnoresNullFields() throws Exception {
        assertEquals(LyricsClient.fold("Raça Negra"), LyricsClient.fold("Raca Negra"));
        JSONObject best = LyricsClient.pickBestSearchMatch(new JSONArray("["
                + "{\"trackName\":\"Outra\",\"artistName\":\"Raça Negra\",\"syncedLyrics\":\"[00:10.00]x\",\"duration\":259},"
                + "{\"trackName\":\"Espelho\",\"artistName\":\"Raca Negra\",\"syncedLyrics\":\"[00:31.04]Espelho\\n[02:08.32]Fim\",\"duration\":259}]"),
                "Espelho", "Raça Negra", 259);
        assertEquals("Espelho", best.optString("trackName"));
        assertNull(LyricsClient.parseEntry(new JSONObject("{\"trackName\":\"X\",\"syncedLyrics\":null,\"plainLyrics\":null}")));
    }

    @Test
    public void alternativesCollapseIdenticalFiles() throws Exception {
        JSONArray alts = LyricsClient.alternatives(new JSONArray(ESSA_TAL), "Essa Tal Liberdade", "Só Pra Contrariar", 244);
        assertEquals(2, alts.length());
        assertTrue(alts.getJSONObject(0).optBoolean("fits"));
    }

    @Test
    public void overrunningGetFallsThroughToSearchAndAlternativesUseSearch() {
        List<String> urls = new ArrayList<>();
        LyricsClient.Fetcher fetcher = url -> {
            urls.add(url);
            if (url.contains("/get?")) return new LyricsClient.FetchResponse(200, entry(29355537, 262, SHARED));
            return new LyricsClient.FetchResponse(200, ESSA_TAL);
        };
        JSONObject res = LyricsClient.lookup("Essa Tal Liberdade", "Só Pra Contrariar", "", 221, fetcher, false);
        assertEquals(2, urls.size());
        assertEquals("", res.optString("syncedLyrics"));

        urls.clear();
        JSONObject withAlts = LyricsClient.lookup("Essa Tal Liberdade", "Só Pra Contrariar", "", 244, true, fetcher, false);
        assertEquals(2, urls.size());
        assertEquals(2, withAlts.optJSONArray("alternatives").length());
    }
}
