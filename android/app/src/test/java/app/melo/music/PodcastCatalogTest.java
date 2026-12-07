package app.melo.music;

import static org.junit.Assert.*;
import android.app.Application;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import org.schabi.newpipe.extractor.NewPipe;

@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class)
public final class PodcastCatalogTest {
    private static final String SHOW="MPSPPLrAXtmErZgOdP_8GztsuKi9nrraNbKKp4";
    private JSONObject text(String value) { return PlaybackService.object("runs",new JSONArray().put(PlaybackService.object("text",value))); }
    private JSONObject watch(String type) { return PlaybackService.object("watchEndpoint",PlaybackService.object("videoId","abcdefghijk","watchEndpointMusicSupportedConfigs",PlaybackService.object("watchEndpointMusicConfig",PlaybackService.object("musicVideoType",type)))); }
    private JSONObject row(String type) {
        return PlaybackService.object("title",text("Episode one"),"onTap",watch(type),"playbackProgress",PlaybackService.object("musicPlaybackProgressRenderer",PlaybackService.object("durationText",text("3 hr 34 min"))));
    }
    @Test public void designatedEpisodesUsePodcastMetadataAndOrdinaryVideosAreExcluded() throws Exception {
        JSONObject raw=row("MUSIC_VIDEO_TYPE_PODCAST_EPISODE"),context=PlaybackService.object("title","Example show","browseType","podcast","browseId",SHOW);
        JSONObject input=PlaybackService.object("contents",new JSONArray().put(PlaybackService.object("musicMultiRowListItemRenderer",raw))
                .put(PlaybackService.object("musicMultiRowListItemRenderer",row("MUSIC_VIDEO_TYPE_UGC"))));
        JSONObject parsed=MusicCatalog.parse(input,"test","browse","episodes","","all",context);
        assertEquals(1,parsed.getJSONArray("tracks").length());JSONObject episode=parsed.getJSONArray("tracks").getJSONObject(0);
        assertEquals("youtube",episode.getString("source"));assertEquals("podcasts",episode.getString("kind"));assertEquals(12840,episode.getLong("duration"));
        assertEquals(SHOW,episode.getJSONObject("podcast").getJSONObject("show").getString("id"));assertFalse(episode.has("catalog"));
        JSONObject continued=MusicCatalog.parse(input,"test","browse","episodes","","all",context);assertEquals("Example show",continued.getJSONArray("tracks").getJSONObject(0).getString("artist"));
        JSONObject decoy=row("MUSIC_VIDEO_TYPE_UGC");decoy.put("menu",watch("MUSIC_VIDEO_TYPE_PODCAST_EPISODE"));assertFalse(MusicCatalog.track(decoy,"episodes",null,null).has("podcast"));
    }
    @Test public void safeYoutubePodcastMetadataStripsUntrustedProperties() throws Exception {
        JSONObject safe=MusicCatalog.safePodcastMetadata(PlaybackService.object("provider","youtube-music","evidence","catalog-episode","official",true,"feedUrl","https://invalid.example", "show",PlaybackService.object("id",SHOW,"title","Show","privateToken","hidden")));
        assertFalse(safe.has("official"));assertFalse(safe.has("feedUrl"));assertEquals(2,safe.getJSONObject("show").length());
        assertNull(MusicCatalog.safePodcastMetadata(PlaybackService.object("provider","youtube","evidence","title-hint")));
    }
    @Test public void livePodcastEpisodeSearchAndShowContinuation() throws Exception {
        NewPipe.init(new ExtractorDownloader());JSONArray checks=new JSONArray();
        JSONObject shows=MusicCatalog.search("Lex Fridman","podcasts",null,"all"),episodes=MusicCatalog.search("Lex Fridman","episodes",null,"all");
        assertTrue(shows.getJSONArray("entities").length()>0);assertEquals(0,shows.getJSONArray("tracks").length());assertTrue(episodes.getJSONArray("tracks").length()>0);
        JSONObject show=shows.getJSONArray("entities").getJSONObject(0);assertEquals("podcast",show.getString("type"));JSONObject browse=MusicCatalog.browse("podcast",show.getString("id"),null);assertTrue(browse.getJSONArray("tracks").length()>0);
        assertEquals(show.getString("id"),browse.getJSONArray("tracks").getJSONObject(0).getJSONObject("podcast").getJSONObject("show").getString("id"));
        checks.put(PlaybackService.object("type","podcasts","entities",shows.getJSONArray("entities").length(),"first",show));checks.put(PlaybackService.object("type","episodes","tracks",episodes.getJSONArray("tracks").length(),"first",episodes.getJSONArray("tracks").getJSONObject(0)));checks.put(PlaybackService.object("type","show","title",browse.getString("title"),"tracks",browse.getJSONArray("tracks").length()));
        if(!browse.isNull("nextCursor")){JSONObject more=MusicCatalog.browse("podcast",show.getString("id"),browse.getString("nextCursor"));assertTrue(more.getJSONArray("tracks").length()>0);assertEquals(browse.getString("title"),more.getString("title"));assertEquals(show.getString("id"),more.getJSONArray("tracks").getJSONObject(0).getJSONObject("podcast").getJSONObject("show").getString("id"));checks.put(PlaybackService.object("type","show-page2","tracks",more.getJSONArray("tracks").length()));}
        System.out.println("NATIVE_PODCAST_CATALOG_LIVE "+PlaybackService.object("at",java.time.Instant.now().toString(),"passed",true,"checks",checks));
    }
}
