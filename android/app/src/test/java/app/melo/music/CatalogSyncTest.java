package app.melo.music;

import static org.junit.Assert.*;
import android.app.Application;
import android.content.Context;
import android.util.AtomicFile;
import java.io.File;
import java.nio.charset.StandardCharsets;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import org.schabi.newpipe.extractor.NewPipe;

@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class,shadows=OfflineLibraryTest.PosixAtomicFileShadow.class)
public final class CatalogSyncTest {
    private Context context;
    private JSONObject document(int clock,String value) { return PlaybackService.object("version",1,"clock",clock,"records",PlaybackService.object("settings/theme",PlaybackService.object("clock",new JSONArray().put(clock).put("device-a"),"value",value))); }
    @Before public void setup(){context=RuntimeEnvironment.getApplication();new AtomicFile(new File(context.getFilesDir(),"profile-sync.json")).delete();}
    @Test public void savedSharingOptInLoadsOffAndKeepsTheDocument() throws Exception {
        JSONObject saved=PlaybackService.object("version",1,"enabled",true,"revision",7,"document",document(3,"oled"));
        try(java.io.FileOutputStream out=new java.io.FileOutputStream(new File(context.getFilesDir(),"profile-sync.json"))){out.write(saved.toString().getBytes(StandardCharsets.UTF_8));}
        ProfileSyncStore store=new ProfileSyncStore(context);assertFalse(store.read().getBoolean("enabled"));assertEquals(7,store.read().getLong("revision"));
        assertEquals("oled",store.read().getJSONObject("document").getJSONObject("records").getJSONObject("settings/theme").getString("value"));
        JSONObject disk=new JSONObject(new String(new AtomicFile(new File(context.getFilesDir(),"profile-sync.json")).readFully(),StandardCharsets.UTF_8));assertFalse(disk.getBoolean("enabled"));assertEquals(7,disk.getLong("revision"));
    }
    @Test public void prototypeKeysSizeAndExcessiveDepthAreRejected() throws Exception {
        ProfileSyncStore store=new ProfileSyncStore(context);
        for(String key:new String[]{"__proto__","prototype","constructor"}){JSONObject bad=document(1,"oled");bad.getJSONObject("records").put(key,new JSONObject());try{store.pending(bad);fail(key);}catch(IllegalArgumentException expected){}}
        JSONObject deep=new JSONObject(),cursor=deep;for(int i=0;i<70;i++){JSONObject next=new JSONObject();cursor.put("child",next);cursor=next;}try{ProfileSyncStore.validateJson(deep);fail();}catch(IllegalArgumentException expected){}
        char[] many=new char[ProfileSyncStore.MAX_BYTES];java.util.Arrays.fill(many,'x');try{ProfileSyncStore.validateDocument(document(1,new String(many)));fail();}catch(IllegalArgumentException expected){}
        assertEquals(0,store.read().getLong("revision"));
    }
    @Test public void pausedDeviceSharingIsNotShipped() throws Exception {
        assertFalse(BuildConfig.PROFILE_SYNC_ENABLED);assertFalse(BuildConfig.REMOTE_CONTROL_ENABLED);
        // 0.6.70 archived the Wi-Fi host, discovery, pairing and profile transport (archive/paused-device-features).
        for(String name:new String[]{"RemoteServer","NearbyDiscovery","PairingHelper","PairingQrLink","ProfileSyncTransport","ProfileSyncWorker","ProfileSyncPeers"})
            try{Class.forName("app.melo.music."+name);fail(name+" is still in the app");}catch(ClassNotFoundException expected){}
    }
    @Test public void catalogueEvidenceUsesPrimaryEndpointAndRetainsVersions() throws Exception {
        JSONObject renderer=PlaybackService.object("playlistItemData",PlaybackService.object("videoId","abcdefghijk"),"title",PlaybackService.object("runs",new JSONArray().put(PlaybackService.object("text","Song slowed reverb"))),"navigationEndpoint",PlaybackService.object("watchEndpoint",PlaybackService.object("videoId","abcdefghijk","watchEndpointMusicSupportedConfigs",PlaybackService.object("watchEndpointMusicConfig",PlaybackService.object("musicVideoType","MUSIC_VIDEO_TYPE_OMV")))));
        JSONObject track=MusicCatalog.track(renderer,"songs",null,null);assertEquals("video",track.getJSONObject("catalog").getString("recordingType"));assertEquals("catalog-video",track.getJSONObject("catalog").getString("evidence"));assertTrue(track.getJSONObject("catalog").getString("version").contains("slowed"));
        renderer.remove("navigationEndpoint");assertEquals("catalog-song",MusicCatalog.track(renderer,"songs",null,null).getJSONObject("catalog").getString("evidence"));
    }
    @Test public void liveTypedCatalogueSearchAndArtistAlbumBrowse() throws Exception {
        NewPipe.init(new ExtractorDownloader());JSONArray checks=new JSONArray();
        JSONObject songs=MusicCatalog.search("BLACKPINK","songs",null,"standard");assertTrue(songs.getJSONArray("tracks").length()>0);assertEquals(0,songs.getJSONArray("entities").length());checks.put(PlaybackService.object("type","songs","tracks",songs.getJSONArray("tracks").length(),"first",songs.getJSONArray("tracks").getJSONObject(0)));
        if(!songs.isNull("nextCursor")){JSONObject more=MusicCatalog.search("BLACKPINK","songs",songs.getString("nextCursor"),"standard");assertTrue(more.getJSONArray("tracks").length()>0);checks.put(PlaybackService.object("type","songs-page2","tracks",more.getJSONArray("tracks").length()));}
        JSONObject artists=MusicCatalog.search("BLACKPINK","artists",null,"all"),albums=MusicCatalog.search("BLACKPINK","albums",null,"all");assertTrue(artists.getJSONArray("entities").length()>0);assertTrue(albums.getJSONArray("entities").length()>0);
        JSONObject artist=artists.getJSONArray("entities").getJSONObject(0),album=albums.getJSONArray("entities").getJSONObject(0);
        JSONObject artistPage=MusicCatalog.browse("artist",artist.getString("id"),null),albumPage=MusicCatalog.browse("album",album.getString("id"),null);
        assertTrue(artistPage.getJSONArray("tracks").length()>0);assertTrue(albumPage.getJSONArray("tracks").length()>0);
        assertEquals(album.getString("id"),albumPage.getJSONArray("tracks").getJSONObject(0).getJSONObject("catalog").getJSONObject("album").getString("id"));
        checks.put(PlaybackService.object("type","artists","entities",artists.getJSONArray("entities").length(),"first",artist));checks.put(PlaybackService.object("type","albums","entities",albums.getJSONArray("entities").length(),"first",album));checks.put(PlaybackService.object("type","artist-browse","tracks",artistPage.getJSONArray("tracks").length(),"entities",artistPage.getJSONArray("entities").length(),"title",artistPage.getString("title")));checks.put(PlaybackService.object("type","album-browse","tracks",albumPage.getJSONArray("tracks").length(),"entities",albumPage.getJSONArray("entities").length(),"title",albumPage.getString("title"),"first",albumPage.getJSONArray("tracks").getJSONObject(0)));
        System.out.println("NATIVE_CATALOG_LIVE "+PlaybackService.object("at",java.time.Instant.now().toString(),"passed",true,"checks",checks));
    }
}
