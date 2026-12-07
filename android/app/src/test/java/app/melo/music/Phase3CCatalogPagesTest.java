package app.melo.music;

import static org.junit.Assert.*;

import android.app.Application;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

/** 0.6.29 Phase 3C: artist/album browse keeps hero header, shelf names and album types. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 33, application = Application.class)
public final class Phase3CCatalogPagesTest {
    private static final String ARTIST = "UCabcdefghijklmnopqrstuv";

    private static JSONObject endpoint(String id, String type) {
        return PlaybackService.object("browseEndpoint", PlaybackService.object("browseId", id,
                "browseEndpointContextSupportedConfigs", PlaybackService.object("browseEndpointContextMusicConfig",
                        PlaybackService.object("pageType", type))));
    }

    private static JSONObject runs(String... texts) {
        JSONArray array = new JSONArray();
        for (String text : texts) array.put(PlaybackService.object("text", text));
        return PlaybackService.object("runs", array);
    }

    private static JSONObject image(int size) {
        return PlaybackService.object("url", "https://lh3.googleusercontent.com/hero=w" + size + "-h" + size, "width", size, "height", size);
    }

    private static JSONObject song(String videoId) {
        JSONObject byline = PlaybackService.object("runs", new JSONArray().put(PlaybackService.object("text", "Raça Negra",
                "navigationEndpoint", endpoint(ARTIST, "MUSIC_PAGE_TYPE_ARTIST"))));
        return PlaybackService.object("musicResponsiveListItemRenderer", PlaybackService.object(
                "title", runs("Song " + videoId),
                "playlistItemData", PlaybackService.object("videoId", videoId),
                "flexColumns", new JSONArray().put(new JSONObject()).put(PlaybackService.object("musicResponsiveListItemFlexColumnRenderer", PlaybackService.object("text", byline))),
                "navigationEndpoint", PlaybackService.object("watchEndpoint", PlaybackService.object("videoId", videoId,
                        "watchEndpointMusicSupportedConfigs", PlaybackService.object("watchEndpointMusicConfig",
                                PlaybackService.object("musicVideoType", "MUSIC_VIDEO_TYPE_ATV"))))));
    }

    private static JSONObject release(String id, String title, String... subtitle) {
        return PlaybackService.object("musicTwoRowItemRenderer", PlaybackService.object(
                "title", runs(title), "subtitle", runs(subtitle),
                "navigationEndpoint", endpoint(id, "MUSIC_PAGE_TYPE_ALBUM"),
                "thumbnailRenderer", PlaybackService.object("musicThumbnailRenderer", PlaybackService.object("thumbnail",
                        PlaybackService.object("thumbnails", new JSONArray().put(image(226)))))));
    }

    private static JSONObject carousel(String title, JSONObject... items) {
        JSONArray contents = new JSONArray();
        for (JSONObject item : items) contents.put(item);
        return PlaybackService.object("musicCarouselShelfRenderer", PlaybackService.object(
                "header", PlaybackService.object("musicCarouselShelfBasicHeaderRenderer", PlaybackService.object("title", runs(title))),
                "contents", contents));
    }

    @Test
    public void artistBrowseKeepsHeroShelvesAndReleaseTypes() throws Exception {
        JSONObject related = PlaybackService.object("musicTwoRowItemRenderer", PlaybackService.object(
                "title", runs("Só Pra Contrariar"), "navigationEndpoint", endpoint("UCzyxwvutsrqponmlkjihgfe", "MUSIC_PAGE_TYPE_ARTIST")));
        JSONObject page = PlaybackService.object(
                "header", PlaybackService.object("musicImmersiveHeaderRenderer", PlaybackService.object("title", runs("Raça Negra"),
                        "thumbnail", PlaybackService.object("musicThumbnailRenderer", PlaybackService.object("thumbnail",
                                PlaybackService.object("thumbnails", new JSONArray().put(image(60)).put(image(1080))))))),
                "contents", new JSONArray()
                        .put(PlaybackService.object("musicShelfRenderer", PlaybackService.object("title", runs("Songs"),
                                "contents", new JSONArray().put(song("aaaaaaaaaaa")).put(song("bbbbbbbbbbb")))))
                        .put(carousel("Albums", release("MPREalbum0001", "Raça Negra Vol. 10", "Album", " • ", "1998")))
                        .put(carousel("Singles", release("MPREsingle001", "Espelho", "Single", " • ", "2021"),
                                release("MPREep00000001", "Ao Vivo", "EP", " • ", "2019")))
                        .put(carousel("Fans might also like", related)));
        JSONObject parsed = MusicCatalog.parse(page, "artist-test", "browse", "", "", "all",
                PlaybackService.object("browseType", "artist", "browseId", ARTIST));

        JSONObject hero = parsed.getJSONObject("header");
        assertEquals("artist", hero.getString("type"));
        assertEquals("Raça Negra", hero.getString("title"));
        assertTrue(hero.getString("thumbnail").contains("w1080"));
        assertEquals(2, parsed.getJSONArray("tracks").length());

        JSONArray entities = parsed.getJSONArray("entities");
        JSONObject album = find(entities, "MPREalbum0001"), single = find(entities, "MPREsingle001"), ep = find(entities, "MPREep00000001");
        assertEquals("Albums", album.getString("section"));
        assertEquals("album", album.getString("albumType"));
        assertEquals(1998, album.getInt("year"));
        assertEquals("Singles", single.getString("section"));
        assertEquals("single", single.getString("albumType"));
        assertEquals("ep", ep.getString("albumType"));
        assertEquals("Raça Negra", album.getString("artist"));
        JSONObject fan = find(entities, "UCzyxwvutsrqponmlkjihgfe");
        assertEquals("artist", fan.getString("type"));
        assertEquals("Fans might also like", fan.getString("section"));
    }

    @Test
    public void albumBrowseHeroCarriesTypeYearAndArtistLink() throws Exception {
        JSONObject header = PlaybackService.object("title", runs("Espelho"),
                "subtitle", PlaybackService.object("runs", new JSONArray()
                        .put(PlaybackService.object("text", "Single")).put(PlaybackService.object("text", " • "))
                        .put(PlaybackService.object("text", "Raça Negra", "navigationEndpoint", endpoint(ARTIST, "MUSIC_PAGE_TYPE_ARTIST")))
                        .put(PlaybackService.object("text", " • ")).put(PlaybackService.object("text", "2021"))),
                "thumbnail", PlaybackService.object("croppedSquareThumbnailRenderer", PlaybackService.object("thumbnail",
                        PlaybackService.object("thumbnails", new JSONArray().put(image(544))))));
        JSONObject page = PlaybackService.object("header", PlaybackService.object("musicDetailHeaderRenderer", header),
                "contents", new JSONArray().put(song("ccccccccccc")));
        JSONObject parsed = MusicCatalog.parse(page, "album-hero", "browse", "", "", "all",
                PlaybackService.object("browseType", "album", "browseId", "MPREsingle001"));
        JSONObject hero = parsed.getJSONObject("header");
        assertEquals("album", hero.getString("type"));
        assertEquals("single", hero.getString("albumType"));
        assertEquals(2021, hero.getInt("year"));
        assertEquals("Raça Negra", hero.getString("artist"));
        assertEquals(ARTIST, hero.getString("artistId"));
        assertEquals(1, parsed.getJSONArray("tracks").length());
    }

    @Test
    public void searchResultsGainNoHeader() throws Exception {
        JSONObject parsed = MusicCatalog.parse(PlaybackService.object("contents", new JSONArray().put(song("ddddddddddd"))),
                "search-test", "search", "songs", "song", "standard", new JSONObject());
        assertFalse(parsed.has("header"));
    }

    private static JSONObject find(JSONArray items, String id) throws Exception {
        for (int i = 0; i < items.length(); i++) if (items.getJSONObject(i).optString("id").equals(id)) return items.getJSONObject(i);
        fail("Missing " + id);
        return null;
    }
}
