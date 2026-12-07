package app.melo.music;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import android.app.Application;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class)
public class CatalogTopResultTest {
    /** Shape of the December 2026 unfiltered search response for "girlfriend perfume" (trimmed). */
    private static final String VIDEO_CARD = "{\"contents\":{\"tabbedSearchResultsRenderer\":{\"tabs\":[{\"tabRenderer\":{\"content\":{\"sectionListRenderer\":{\"contents\":[{\"musicCardShelfRenderer\":{"
            + "\"thumbnail\":{\"musicThumbnailRenderer\":{\"thumbnail\":{\"thumbnails\":[{\"url\":\"https://i.ytimg.com/vi/VEBiszeabkg/hqdefault.jpg\",\"width\":400,\"height\":225}]}}},"
            + "\"title\":{\"runs\":[{\"text\":\"Perfumeさんの「FLASH」をGIRLFRIENDが歌ってみました！\",\"navigationEndpoint\":{\"watchEndpoint\":{\"videoId\":\"VEBiszeabkg\",\"watchEndpointMusicSupportedConfigs\":{\"watchEndpointMusicConfig\":{\"musicVideoType\":\"MUSIC_VIDEO_TYPE_OMV\"}}}}}]},"
            + "\"subtitle\":{\"runs\":[{\"text\":\"Video\"},{\"text\":\" • \"},{\"text\":\"GIRLFRIEND\",\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"UCed65HZThPb1W4ta4Cm9f4g\",\"browseEndpointContextSupportedConfigs\":{\"browseEndpointContextMusicConfig\":{\"pageType\":\"MUSIC_PAGE_TYPE_ARTIST\"}}}}},{\"text\":\" • \"},{\"text\":\"5.3m views\"},{\"text\":\" • \"},{\"text\":\"4:20\"}]},"
            + "\"onTap\":{\"watchEndpoint\":{\"videoId\":\"VEBiszeabkg\"}}}},{\"itemSectionRenderer\":{}}]}}}}]}}}";

    private static final String ARTIST_CARD = "{\"contents\":{\"sectionListRenderer\":{\"contents\":[{\"musicCardShelfRenderer\":{"
            + "\"title\":{\"runs\":[{\"text\":\"Raça Negra\",\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"UC0123456789012345678901\",\"browseEndpointContextSupportedConfigs\":{\"browseEndpointContextMusicConfig\":{\"pageType\":\"MUSIC_PAGE_TYPE_ARTIST\"}}}}}]},"
            + "\"subtitle\":{\"runs\":[{\"text\":\"Artist\"}]},\"onTap\":{\"browseEndpoint\":{\"browseId\":\"UC0123456789012345678901\"}}}}]}}}";

    @Test public void videoTopResultIsKeptWithItsArtistAndDuration() throws Exception {
        JSONObject result = MusicCatalog.parseTopResult(new JSONObject(VIDEO_CARD));
        JSONObject top = result.getJSONObject("topResult");
        assertEquals("VEBiszeabkg", top.getString("id"));
        assertEquals("GIRLFRIEND", top.getString("artist"));
        assertEquals(260, top.getLong("duration"));
        assertEquals("video", top.getString("topKind"));
        assertEquals("music", top.getString("kind"));
        assertEquals("UCed65HZThPb1W4ta4Cm9f4g", top.getJSONObject("catalog").getJSONArray("artists").getJSONObject(0).getString("id"));
        assertTrue(top.getString("thumbnail").startsWith("https://i.ytimg.com/"));
    }

    @Test public void artistTopResultIsLeftToTheArtistCard() throws Exception {
        assertFalse(MusicCatalog.parseTopResult(new JSONObject(ARTIST_CARD)).has("topResult"));
    }

    @Test public void pageWithoutACardHasNoTopResult() throws Exception {
        assertFalse(MusicCatalog.parseTopResult(new JSONObject("{\"contents\":{}}")).has("topResult"));
    }
    @Test public void artistPageExposesItsAllSongsPlaylist() throws Exception {
        String page = "{\"contents\":{\"singleColumnBrowseResultsRenderer\":{\"tabs\":[{\"tabRenderer\":{\"content\":{\"sectionListRenderer\":{\"contents\":[{\"musicShelfRenderer\":{"
                + "\"title\":{\"runs\":[{\"text\":\"Top songs\",\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"VLOLAK5uy_nlaWYMSiRC9I23Rt-dMmRCJ9BInQQsRCc\"}}}]},"
                + "\"bottomEndpoint\":{\"browseEndpoint\":{\"browseId\":\"VLOLAK5uy_nlaWYMSiRC9I23Rt-dMmRCJ9BInQQsRCc\",\"params\":\"ggMCCAI%3D\"}},\"contents\":[]}}]}}}}]}}}";
        assertEquals("VLOLAK5uy_nlaWYMSiRC9I23Rt-dMmRCJ9BInQQsRCc", MusicCatalog.artistSongsPlaylist(new JSONObject(page)));
        assertEquals("", MusicCatalog.artistSongsPlaylist(new JSONObject("{\"contents\":{}}")));
    }
}
