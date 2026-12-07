package app.melo.music;

import static org.junit.Assert.*;
import android.app.Application;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import org.schabi.newpipe.extractor.NewPipe;
import org.schabi.newpipe.extractor.downloader.Downloader;
import org.schabi.newpipe.extractor.downloader.Request;
import org.schabi.newpipe.extractor.downloader.Response;

@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class)
public final class CatalogGenreTest {
    private final String artistId="UCabcdefghijklmnopqrstuv";
    private JSONObject endpoint(String id,String type) {
        return PlaybackService.object("browseEndpoint",PlaybackService.object("browseId",id,
                "browseEndpointContextSupportedConfigs",PlaybackService.object("browseEndpointContextMusicConfig",PlaybackService.object("pageType",type))));
    }
    private JSONObject song(String videoType,String artistType) {
        JSONObject byline=PlaybackService.object("runs",new JSONArray().put(PlaybackService.object("text","Artist","navigationEndpoint",endpoint(artistId,artistType))));
        return PlaybackService.object("title",PlaybackService.object("runs",new JSONArray().put(PlaybackService.object("text","A real song"))),
                "playlistItemData",PlaybackService.object("videoId","abcdefghijk"),
                "flexColumns",new JSONArray().put(new JSONObject()).put(PlaybackService.object("musicResponsiveListItemFlexColumnRenderer",PlaybackService.object("text",byline))),
                "navigationEndpoint",PlaybackService.object("watchEndpoint",PlaybackService.object("videoId","abcdefghijk",
                        "watchEndpointMusicSupportedConfigs",PlaybackService.object("watchEndpointMusicConfig",PlaybackService.object("musicVideoType",videoType)))));
    }
    private JSONObject parsed(JSONObject renderer,String filter)throws Exception {
        return MusicCatalog.parse(PlaybackService.object("contents",new JSONArray().put(PlaybackService.object("musicResponsiveListItemRenderer",renderer))),
                "test","search",filter,"","standard",new JSONObject());
    }
    @Test public void aChannelIdDoesNotMakeAnArtistProfile()throws Exception {
        JSONObject artist=PlaybackService.object("title",PlaybackService.object("runs",new JSONArray().put(PlaybackService.object("text","Artist"))),
                "navigationEndpoint",endpoint(artistId,"MUSIC_PAGE_TYPE_USER_CHANNEL"));
        assertEquals(0,parsed(artist,"artists").getJSONArray("entities").length());
        artist.put("navigationEndpoint",endpoint(artistId,"MUSIC_PAGE_TYPE_ARTIST"));
        assertEquals(1,parsed(artist,"artists").getJSONArray("entities").length());
    }
    @Test public void catalogSongsNeedAudioAndArtistPageEvidence()throws Exception {
        assertEquals(1,parsed(song("MUSIC_VIDEO_TYPE_ATV","MUSIC_PAGE_TYPE_ARTIST"),"songs").getJSONArray("tracks").length());
        assertEquals(0,parsed(song("MUSIC_VIDEO_TYPE_UGC","MUSIC_PAGE_TYPE_ARTIST"),"songs").getJSONArray("tracks").length());
        assertEquals(0,parsed(song("MUSIC_VIDEO_TYPE_ATV","MUSIC_PAGE_TYPE_USER_CHANNEL"),"songs").getJSONArray("tracks").length());
    }
    @Test public void albumTracksKeepTypedArtistContextFromTheirHeader()throws Exception {
        JSONObject row=song("MUSIC_VIDEO_TYPE_ATV","MUSIC_PAGE_TYPE_ARTIST");row.remove("flexColumns");
        JSONObject header=PlaybackService.object("title",PlaybackService.object("runs",new JSONArray().put(PlaybackService.object("text","Album"))),
                "subtitle",PlaybackService.object("runs",new JSONArray().put(PlaybackService.object("text","Artist","navigationEndpoint",endpoint(artistId,"MUSIC_PAGE_TYPE_ARTIST")))));
        JSONObject page=PlaybackService.object("header",PlaybackService.object("musicDetailHeaderRenderer",header),
                "contents",new JSONArray().put(PlaybackService.object("musicResponsiveListItemRenderer",row)));
        JSONObject parsed=MusicCatalog.parse(page,"album-test","browse","","","all",PlaybackService.object("browseType","album","browseId","MPREexample123"));
        assertEquals(artistId,parsed.getJSONArray("tracks").getJSONObject(0).getJSONObject("catalog").getJSONArray("artists").getJSONObject(0).getString("id"));
    }
    @Test public void genreResolvesProviderCategoryInsteadOfSongTitle()throws Exception {
        JSONObject category=PlaybackService.object("musicNavigationButtonRenderer",PlaybackService.object("buttonText",PlaybackService.object("runs",new JSONArray().put(PlaybackService.object("text","Dance & Electronic"))),
                "clickCommand",PlaybackService.object("browseEndpoint",PlaybackService.object("browseId","FEmusic_moods_and_genres_category","params","provider-opaque-token"))));
        assertEquals("provider-opaque-token",MusicCatalog.genreEndpoint(category,"electronic",0).getString("params"));
        JSONObject button=category.getJSONObject("musicNavigationButtonRenderer");
        button.put("navigationEndpoint",button.remove("clickCommand"));
        assertEquals("provider-opaque-token",MusicCatalog.genreEndpoint(category,"electronic",0).getString("params"));
        assertNull(MusicCatalog.genreEndpoint(category,"jazz",0));
        assertNull(MusicCatalog.genreEndpoint(song("MUSIC_VIDEO_TYPE_ATV","MUSIC_PAGE_TYPE_ARTIST"),"rock",0));
    }
    @Test public void genreUsesBoundedTypedPlaylistCards() {
        JSONArray items=new JSONArray();
        for(int i=0;i<15;i++)items.put(PlaybackService.object("musicTwoRowItemRenderer",PlaybackService.object("title",PlaybackService.object("simpleText","Playlist "+i),"navigationEndpoint",endpoint("VLRDCLAK5uy_playlist"+i,"MUSIC_PAGE_TYPE_PLAYLIST"))));
        items.put(PlaybackService.object("musicTwoRowItemRenderer",PlaybackService.object("title",PlaybackService.object("simpleText","Channel"),"navigationEndpoint",endpoint(artistId,"MUSIC_PAGE_TYPE_USER_CHANNEL"))));
        Map<String,JSONObject> cards=new LinkedHashMap<>();MusicCatalog.genrePlaylistEntities(items,cards,false,"jazz",0);
        assertEquals(12,cards.size());assertEquals("playlist",cards.values().iterator().next().optString("type"));
    }
    private JSONObject liveFixture()throws Exception {
        return new JSONObject(new String(getClass().getResourceAsStream("/genres-live-2026-11-17.json").readAllBytes(),StandardCharsets.UTF_8));
    }
    @Test public void currentProviderLabelsResolveAllNineAvailableGenreCategories()throws Exception {
        JSONObject index=liveFixture().getJSONObject("index");
        for(String id:new String[]{"alternative","pop","rock","jazz","electronic","classical","hip-hop","rnb","acoustic"})
            assertNotNull(id+" provider category was missed",MusicCatalog.genreEndpoint(index,id,0));
        assertNull(MusicCatalog.genreEndpoint(index,"ambient",0));
    }
    @Test public void actualFeaturedPlaylistsKeepGenreContextAndRejectPaddingOrChannels()throws Exception {
        JSONObject fixture=liveFixture();
        for(String id:new String[]{"ambient","instrumental"}){
            Map<String,JSONObject> cards=new LinkedHashMap<>();MusicCatalog.genrePlaylistEntities(fixture.getJSONObject(id),cards,true,id,0);
            assertTrue(id+" had no curated playlists",cards.size()>1);
            for(JSONObject card:cards.values()){
                assertEquals("playlist",card.getString("type"));assertEquals("YouTube Music",card.getString("artist"));
                assertTrue(MusicCatalog.genrePlaylistMatches(card.getString("title"),id));assertFalse(card.getString("thumbnail").isEmpty());
            }
        }
        assertFalse(MusicCatalog.genrePlaylistMatches("Presenting Jimmy Eat World","ambient"));
        Map<String,JSONObject> cards=new LinkedHashMap<>();MusicCatalog.genrePlaylistEntities(song("MUSIC_VIDEO_TYPE_ATV","MUSIC_PAGE_TYPE_ARTIST"),cards,true,"ambient",0);assertTrue(cards.isEmpty());
    }
    @Test public void missingGenresUseActualPlaylistsAndWorldUsesRegionalCategories()throws Exception {
        JSONObject fixture=liveFixture();List<JSONObject> requests=new ArrayList<>();
        NewPipe.init(new Downloader(){@Override public Response execute(Request request){
            try{
                JSONObject body=new JSONObject(new String(request.dataToSend(),StandardCharsets.UTF_8));requests.add(body);
                JSONObject page=null;String browse=body.optString("browseId");
                // NewPipe validates its client version with an empty suggestions POST
                // before the first catalog request (HTTP 200 and a nonempty JSON body).
                if(request.url().contains("/music/get_search_suggestions?")&&body.has("input"))page=fixture.getJSONObject("index");
                else if(browse.equals("FEmusic_moods_and_genres"))page=fixture.getJSONObject("index");
                else if(browse.equals("FEmusic_moods_and_genres_category")){
                    page=fixture.getJSONObject(fixture.getJSONObject("categoryParams").getString(body.getString("params")));
                }else if(browse.matches(MusicCatalog.PLAYLIST_ID))page=fixture.getJSONObject("ambient-playlist");
                else if(body.has("query")){
                    assertEquals("EgeKAQQoADgBagwQDhAKEAMQBBAJEAU%3D",body.getString("params"));
                    page=fixture.getJSONObject(body.getString("query").toLowerCase(java.util.Locale.ROOT));
                }
                if(page==null)throw new AssertionError("Unexpected catalog request: "+body);
                return new Response(200,"OK",Collections.singletonMap("Content-Type",Collections.singletonList("application/json")),page.toString(),request.url());
            }catch(RuntimeException error){throw error;}catch(Exception error){throw new AssertionError(error);}
        }});
        for(String id:new String[]{"ambient","instrumental","world","electronic"}){
            JSONObject result=MusicCatalog.genre(id);assertTrue(id+" returned no playlist cards",result.getJSONArray("entities").length()>0);
            assertTrue(id+" returned no catalog audio",result.getJSONArray("tracks").length()>0);
            for(int i=0;i<result.getJSONArray("tracks").length();i++)assertTrue(MusicCatalog.catalogArtistAudio(result.getJSONArray("tracks").getJSONObject(i)));
            if(id.equals("world")){
                JSONArray cards=result.getJSONArray("entities");assertEquals("The Hits: 80s & Beyond Nigeria",cards.getJSONObject(0).getString("title"));assertEquals("Latin Now",cards.getJSONObject(1).getString("title"));assertEquals("Shkad Iraqi",cards.getJSONObject(2).getString("title"));
            }
        }
        for(JSONObject body:requests)if(body.has("query"))assertTrue(body.getString("query").matches("Ambient|Instrumental"));
        JSONObject playlist=MusicCatalog.browse("playlist","VLRDCLAK5uy_lX29m3FBic7gGpiZ_4hhJWAzLu4Sz6OME",null);assertTrue(playlist.getJSONArray("tracks").length()>0);
    }
    @Test public void regionDetectionUsesTimezoneWithoutLocationPermissionsAndSupportsRegionalAndInternationalGenres() throws Exception {
        java.util.TimeZone previous = java.util.TimeZone.getDefault();
        try {
            java.util.TimeZone.setDefault(java.util.TimeZone.getTimeZone("America/Sao_Paulo"));
            assertEquals("BR", BreezeLanguage.systemCountry(null));
        } finally {
            java.util.TimeZone.setDefault(previous);
        }

        JSONObject fixture = liveFixture();
        JSONObject brazilIndex = new JSONObject(fixture.getJSONObject("index").toString());
        brazilIndex.put("sambaBtn", PlaybackService.object("musicNavigationButtonRenderer", PlaybackService.object(
                "buttonText", PlaybackService.object("runs", new JSONArray().put(PlaybackService.object("text", "Samba & pagode"))),
                "clickCommand", PlaybackService.object("browseEndpoint", PlaybackService.object("browseId", "FEmusic_moods_and_genres_category", "params", "brazil-samba")))));
        JSONObject brazilSambaCategory = PlaybackService.object("contents", new JSONArray().put(PlaybackService.object(
                "musicTwoRowItemRenderer", PlaybackService.object(
                        "title", PlaybackService.object("simpleText", "Samba Raiz"),
                        "navigationEndpoint", endpoint("VLRDCLAK5uy_sambaRaiz123", "MUSIC_PAGE_TYPE_PLAYLIST")))));

        List<String> requestedGls = new ArrayList<>();
        NewPipe.init(new Downloader() {
            @Override public Response execute(Request request) {
                try {
                    if (request.url().contains("suggestqueries.google.com/complete/search")) {
                        return new Response(200, "OK", Collections.singletonMap("Content-Type", Collections.singletonList("application/json")),
                                "[\"fatiha\",[\"fatiha mishary\",\"fatiha husary\"]]", request.url());
                    }
                    JSONObject body = new JSONObject(new String(request.dataToSend(), StandardCharsets.UTF_8));
                    String gl = body.getJSONObject("context").getJSONObject("client").optString("gl");
                    if (request.url().contains("/music/get_search_suggestions?") && body.optString("input").isEmpty()) {
                        return new Response(200, "OK", Collections.singletonMap("Content-Type", Collections.singletonList("application/json")),
                                fixture.getJSONObject("index").toString(), request.url());
                    }
                    if (request.url().contains("/music/get_search_suggestions?")) {
                        JSONObject suggestPage = PlaybackService.object("contents", new JSONArray()
                                .put(PlaybackService.object("searchSuggestionsSectionRenderer", PlaybackService.object("contents", new JSONArray()
                                        .put(PlaybackService.object("searchSuggestionRenderer", PlaybackService.object("suggestion", PlaybackService.object("runs", new JSONArray().put(PlaybackService.object("text", "samba de roda"))))))
                                        .put(PlaybackService.object("musicResponsiveListItemRenderer", song("MUSIC_VIDEO_TYPE_ATV", "MUSIC_PAGE_TYPE_ARTIST")))))));
                        return new Response(200, "OK", Collections.singletonMap("Content-Type", Collections.singletonList("application/json")),
                                suggestPage.toString(), request.url());
                    }
                    String browse = body.optString("browseId");
                    if (browse.equals("FEmusic_moods_and_genres")) {
                        requestedGls.add(gl);
                        JSONObject page = "BR".equals(gl) ? brazilIndex : fixture.getJSONObject("index");
                        return new Response(200, "OK", Collections.singletonMap("Content-Type", Collections.singletonList("application/json")),
                                page.toString(), request.url());
                    }
                    if (browse.equals("FEmusic_moods_and_genres_category")) {
                        String p = body.getString("params");
                        JSONObject map = fixture.getJSONObject("categoryParams");
                        JSONObject page = map.has(p) ? fixture.getJSONObject(map.getString(p)) : brazilSambaCategory;
                        return new Response(200, "OK", Collections.singletonMap("Content-Type", Collections.singletonList("application/json")),
                                page.toString(), request.url());
                    }
                    if (browse.matches(MusicCatalog.PLAYLIST_ID)) {
                        return new Response(200, "OK", Collections.singletonMap("Content-Type", Collections.singletonList("application/json")),
                                fixture.getJSONObject("ambient-playlist").toString(), request.url());
                    }
                    throw new AssertionError("Unexpected catalog request: " + body);
                } catch (RuntimeException error) { throw error; } catch (Exception error) { throw new AssertionError(error); }
            }
        });

        JSONObject samba = MusicCatalog.genre("samba", "BR");
        assertTrue(samba.getJSONArray("tracks").length() > 0);
        assertEquals("Samba Raiz", samba.getJSONArray("entities").getJSONObject(0).getString("title"));
        assertTrue(requestedGls.contains("BR"));

        JSONObject kpop = MusicCatalog.genre("k-pop", "US");
        assertTrue(kpop.getJSONArray("tracks").length() > 0);

        JSONObject musicSuggest = MusicCatalog.suggest("samba", "music", "BR");
        assertEquals("samba de roda", musicSuggest.getJSONArray("suggestions").getJSONObject(0).getString("text"));
        assertEquals(2, musicSuggest.getJSONArray("suggestions").length());

        JSONObject quranSuggest = MusicCatalog.suggest("fatiha", "quran", "BR");
        assertEquals("fatiha mishary", quranSuggest.getJSONArray("suggestions").getJSONObject(0).getString("text"));
        assertEquals(0, MusicCatalog.suggest("https://youtu.be/dQw4w9WgXcQ", "music", "US").getJSONArray("suggestions").length());
    }
}
