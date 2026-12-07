package app.melo.music;

import static org.junit.Assert.*;
import android.app.Application;
import java.nio.charset.StandardCharsets;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class)
public final class CatalogLiveResponseTest {
    @Test public void exactAndroidClientRockSearchKeepsSongs() throws Exception {
        assertRawSearch("rock","Rock");
    }
    @Test public void exactAndroidClientUserTitleSearchKeepsSongs() throws Exception {
        assertRawSearch("were","Were all eating each other");
    }
    @Test public void exactAndroidMobileHeadersKeepSongs() throws Exception {
        assertRawSearch("mobile","Were all eating each other");
    }
    private void assertRawSearch(String slug,String query) throws Exception {
        String raw=new String(getClass().getResourceAsStream("/search-069-"+slug+"-raw.json").readAllBytes(),StandardCharsets.UTF_8);
        JSONObject result=MusicCatalog.parse(new JSONObject(raw),"android-live-"+slug,"search","songs",query,"standard",new JSONObject());
        assertTrue(query+" returned zero parsed songs",result.getJSONArray("tracks").length()>0);
    }
    @Test public void rawUntrimmedProviderResponseRetainsSongs() throws Exception {
        String raw=new String(getClass().getResourceAsStream("/music-search-raw-live-2026-11-04.json").readAllBytes(),StandardCharsets.UTF_8);
        JSONObject result=MusicCatalog.parse(new JSONObject(raw),"raw-live-regression","search","songs","Billie Eilish Ocean Eyes","standard",new JSONObject());
        assertTrue("Raw untrimmed response returned zero tracks",result.getJSONArray("tracks").length()>0);
        assertEquals("3IUqoyTxEU8",result.getJSONArray("tracks").getJSONObject(0).getString("id"));
    }
    @Test public void actualProviderSongSearchKeepsTheRequestedRecording() throws Exception {
        String raw=new String(getClass().getResourceAsStream("/music-search-live-2026-11-04.json").readAllBytes(),StandardCharsets.UTF_8);
        JSONObject result=MusicCatalog.parse(new JSONObject(raw),"live-regression","search","songs","Billie Eilish Ocean Eyes","standard",new JSONObject());
        JSONArray tracks=result.getJSONArray("tracks");
        assertTrue("Live song results were all rejected",tracks.length()>0);
        JSONObject first=tracks.getJSONObject(0);
        assertEquals("3IUqoyTxEU8",first.getString("id"));
        assertEquals("Billie Eilish",first.getString("artist"));
    }
}
