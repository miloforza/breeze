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

/** 0.6.66: album and single pages showed "Music could not load right now" on the phone and TV (Dec 6, 2026).
 *  YouTube Music's album page (MPRE…) now marks every song as a music video (OMV); the album's audio playlist
 *  (OLAK…) still lists the official audio. Both raw responses were captured live on 2026-12-06 (WEB_REMIX, gl=BR). */
@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class)
public final class CatalogAlbumPageTest {
    private static final String ALBUM="MPREb_1U0IolGwDdJ",AUDIO="OLAK5uy_mw-HGbEwH1qiy0bN0dUyW48reoEDjfVw0";
    private JSONObject raw(String name) throws Exception {
        return new JSONObject(new String(getClass().getResourceAsStream("/"+name).readAllBytes(),StandardCharsets.UTF_8));
    }
    @Test public void albumPageListsOnlyVideosButPointsAtItsAudioPlaylist() throws Exception {
        JSONObject context=PlaybackService.object("title","Album","browseType","album","browseId",ALBUM);
        JSONObject page=MusicCatalog.parse(raw("album-browse-raw-2026-12-06.json"),"browse:album:"+ALBUM,"browse","","","all",context);
        assertEquals("the music-video versions are not offered as songs",0,page.getJSONArray("tracks").length());
        assertEquals(AUDIO,page.getString("audioPlaylistId"));
        JSONObject header=page.getJSONObject("header");
        assertEquals("Zezé Di Camargo & Luciano 1993",header.getString("title"));
        assertEquals("UCFDwz2_-kmt3V_SGiDU7Wuw",header.getString("artistId"));
    }
    @Test public void albumSongsComeFromTheAudioPlaylistUnderTheAlbumsIdentity() throws Exception {
        JSONObject page=MusicCatalog.parse(raw("album-browse-raw-2026-12-06.json"),"browse:album:"+ALBUM,"browse","","","all",
                PlaybackService.object("title","Album","browseType","album","browseId",ALBUM));
        JSONObject context=MusicCatalog.albumAudioContext(ALBUM,page);
        JSONObject songs=MusicCatalog.parse(raw("album-audio-playlist-raw-2026-12-06.json"),"browse:album-audio:"+AUDIO,"browse","","","all",context);
        JSONObject merged=MusicCatalog.withAlbumAudio(page,songs);
        JSONArray tracks=merged.getJSONArray("tracks");
        assertEquals(12,tracks.length());
        JSONObject first=tracks.getJSONObject(0);
        assertEquals("Saudade Bandida",first.getString("title"));
        assertEquals("audio",first.getJSONObject("catalog").getString("recordingType"));
        assertTrue(MusicCatalog.catalogArtistAudio(first));
        assertEquals(ALBUM,first.getJSONObject("catalog").getJSONObject("album").getString("id"));
        assertEquals("Zezé Di Camargo & Luciano 1993",merged.getJSONObject("header").getString("title"));
        assertFalse(merged.has("audioPlaylistId"));
        assertTrue(merged.isNull("nextCursor"));
        assertEquals(page.getJSONArray("entities").length(),merged.getJSONArray("entities").length());
    }
    /** 0.6.68: the app's bridge passes an empty cursor (""), not null, so 0.6.66/0.6.67 never reached the
     *  audio-playlist fallback on the phone or TV and album pages still showed "Music could not load right now". */
    @Test public void appBridgeEmptyCursorStillReachesTheAudioPlaylist() throws Exception {
        JSONObject album=raw("album-browse-raw-2026-12-06.json"),audio=raw("album-audio-playlist-raw-2026-12-06.json");
        java.util.List<String> browsed=new java.util.ArrayList<>();
        org.schabi.newpipe.extractor.NewPipe.init(new org.schabi.newpipe.extractor.downloader.Downloader(){@Override public org.schabi.newpipe.extractor.downloader.Response execute(org.schabi.newpipe.extractor.downloader.Request request){
            try{
                JSONObject body=new JSONObject(new String(request.dataToSend(),StandardCharsets.UTF_8));String id=body.optString("browseId");
                JSONObject page=request.url().contains("/music/get_search_suggestions?")?album:id.equals(ALBUM)?album:id.equals("VL"+AUDIO)?audio:null;
                if(page==null)throw new AssertionError("Unexpected catalog request: "+body);
                if(!id.isEmpty())browsed.add(id);
                return new org.schabi.newpipe.extractor.downloader.Response(200,"OK",java.util.Collections.singletonMap("Content-Type",java.util.Collections.singletonList("application/json")),page.toString(),request.url());
            }catch(RuntimeException error){throw error;}catch(Exception error){throw new AssertionError(error);}
        }});
        JSONObject result=MusicCatalog.browse("album",ALBUM,"");
        assertEquals(12,result.getJSONArray("tracks").length());
        assertEquals("Saudade Bandida",result.getJSONArray("tracks").getJSONObject(0).getString("title"));
        assertEquals(java.util.Arrays.asList(ALBUM,"VL"+AUDIO),browsed);
    }
}
