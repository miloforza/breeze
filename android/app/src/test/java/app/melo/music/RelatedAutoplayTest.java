package app.melo.music;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import android.app.Application;
import java.util.HashSet;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

/** 0.6.44: autoplay follows the playing song through YouTube Music radio; taste reorders it. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class)
public class RelatedAutoplayTest {
    private static JSONObject song(String id,String artistId,String artist) throws Exception {
        return PlaybackService.object("id",id,"source","youtube","kind","music","title","Song "+id,"artist",artist,
                "catalog",PlaybackService.object("provider","youtube-music","recordingType","audio","evidence","art-track",
                        "artists",new JSONArray().put(PlaybackService.object("id",artistId,"name",artist))));
    }
    private static JSONObject radio(JSONObject item) throws Exception { return item.put("autoplaySource","radio").put("autoplayChain","aaaaaaaaaaa"); }

    @Test public void radioSongsByOtherArtistsAreAcceptedButUnvettedOnesAreNot() throws Exception {
        JSONObject seed=song("aaaaaaaaaaa","UCaaaaaaaaaaaaaaaaaaaaaa","WAYF BOYS");
        JSONObject related=radio(song("bbbbbbbbbbb","UCbbbbbbbbbbbbbbbbbbbbbb","LNGSHOT"));
        JSONObject unvetted=song("ccccccccccc","UCcccccccccccccccccccccc","Someone");
        JSONObject video=radio(song("ddddddddddd","UCdddddddddddddddddddddd","Uploader"));video.getJSONObject("catalog").put("recordingType","video").put("evidence","catalog-video");
        JSONObject disliked=radio(song("eeeeeeeeeee","UCeeeeeeeeeeeeeeeeeeeeee","ATEEZ"));
        JSONObject context=NativeAutoplay.context(PlaybackService.object("dislikedIds",new JSONArray().put("eeeeeeeeeee")));
        JSONArray picked=NativeAutoplay.select(new JSONArray().put(unvetted).put(video).put(disliked).put(related),seed,context,new HashSet<>());
        assertEquals(1,picked.length());
        assertEquals("bbbbbbbbbbb",picked.getJSONObject(0).getString("id"));
    }

    @Test public void tasteMovesFavouriteArtistsUpWithoutDroppingTheRest() throws Exception {
        JSONObject seed=song("aaaaaaaaaaa","UCaaaaaaaaaaaaaaaaaaaaaa","WAYF BOYS");
        JSONArray candidates=new JSONArray();
        for(int i=0;i<6;i++)candidates.put(radio(song("r"+i+"rrrrrrrrr","UCr"+i+"rrrrrrrrrrrrrrrrrrrr","Artist "+i)));
        JSONObject context=NativeAutoplay.context(PlaybackService.object("tasteArtists",new JSONArray()
                .put(PlaybackService.object("id","UCr5rrrrrrrrrrrrrrrrrrrr","name","Artist 5","weight",1))
                .put(PlaybackService.object("id","","name","Artist 3","weight",0.5))));
        JSONArray picked=NativeAutoplay.select(candidates,seed,context,new HashSet<>());
        assertEquals(6,picked.length());
        // Scores are position minus 4 x weight: Artist 3 (3-2) and Artist 5 (5-4) tie with Artist 1, keeping related order.
        String[] order=new String[6];for(int i=0;i<6;i++)order[i]=picked.getJSONObject(i).getString("id");
        assertEquals("r0rrrrrrrrr r1rrrrrrrrr r3rrrrrrrrr r5rrrrrrrrr r2rrrrrrrrr r4rrrrrrrrr",String.join(" ",order));
        assertEquals(1.0,NativeAutoplay.taste(candidates.getJSONObject(5),context),0);
    }

    @Test public void suggestionsFromAnotherSongsRadioAreDroppedWhenTheListenerPicksASong() throws Exception {
        // Radio started by a GIRLFRIEND song; the listener then picks a Zeze Di Camargo song from search.
        JSONObject girlfriend=song("aaaaaaaaaaa","UCaaaaaaaaaaaaaaaaaaaaaa","GIRLFRIEND");
        JSONObject leftover=radio(song("bbbbbbbbbbb","UCbbbbbbbbbbbbbbbbbbbbbb","LNGSHOT")).put("queueOrigin","autoplay");
        JSONObject picked=song("zzzzzzzzzzz","UCzzzzzzzzzzzzzzzzzzzzzz","Zeze Di Camargo & Luciano");
        JSONObject context=NativeAutoplay.context(new JSONObject());
        assertEquals(0,NativeAutoplay.select(new JSONArray().put(leftover),picked,context,new HashSet<>()).length());
        // While the radio plays on, a suggestion that is now playing keeps the rest of its radio.
        JSONObject playingSuggestion=radio(song("ccccccccccc","UCcccccccccccccccccccccc","CORTIS"));
        assertEquals(1,NativeAutoplay.select(new JSONArray().put(leftover),playingSuggestion,context,new HashSet<>()).length());
        assertEquals(1,NativeAutoplay.select(new JSONArray().put(leftover),girlfriend,context,new HashSet<>()).length());
        assertEquals("aaaaaaaaaaa",NativeAutoplay.chain(playingSuggestion));
        assertEquals("zzzzzzzzzzz",NativeAutoplay.chain(picked));
    }

    @Test public void mixSeedsPickRecentChosenSongsByOtherArtistsNewestFirst() throws Exception {
        JSONObject zeze=song("zzzzzzzzzzz","UCzzzzzzzzzzzzzzzzzzzzzz","Zeze").put("queueOrigin","manual");
        java.util.List<JSONObject> queue=new java.util.ArrayList<>();
        queue.add(song("g1ggggggggg","UCgggggggggggggggggggggg","GIRLFRIEND").put("queueOrigin","context"));
        queue.add(song("a1aaaaaaaaa","UCaaaaaaaaaaaaaaaaaaaaaa","ATEEZ").put("queueOrigin","manual"));
        queue.add(radio(song("s1sssssssss","UCssssssssssssssssssssss","Suggested")).put("queueOrigin","autoplay"));
        queue.add(song("a2aaaaaaaaa","UCaaaaaaaaaaaaaaaaaaaaaa","ATEEZ").put("queueOrigin","manual"));
        queue.add(song("z2zzzzzzzzz","UCzzzzzzzzzzzzzzzzzzzzzz","Zeze").put("queueOrigin","manual"));
        queue.add(zeze);
        assertEquals("[\"a2aaaaaaaaa\",\"g1ggggggggg\"]",NativeAutoplay.mixSeeds(queue,zeze,2,0).toString());
        assertEquals(0,NativeAutoplay.mixSeeds(java.util.List.of(zeze),zeze,2,0).length());
        // 0.6.49: different artists first, then the other recent picks, newest first.
        assertEquals("[\"a2aaaaaaaaa\",\"g1ggggggggg\",\"z2zzzzzzzzz\",\"a1aaaaaaaaa\"]",NativeAutoplay.mixSeeds(queue,zeze,NativeAutoplay.MIX_SEEDS-1,0).toString());
    }

    @Test public void aStartedSongGetsItsOwnRadioAndOnlyLaterAdditionsBlend() throws Exception {
        java.util.List<JSONObject> queue=new java.util.ArrayList<>();
        queue.add(song("o1ooooooooo","UCoooooooooooooooooooooo","Old one").put("queueOrigin","manual"));
        queue.add(song("p1ppppppppp","UCpppppppppppppppppppppp","Old two").put("queueOrigin","context"));
        JSONObject started=song("s1sssssssss","UCssssssssssssssssssssss","Started").put("queueOrigin","context");
        queue.add(started);
        assertEquals(2,NativeAutoplay.listeningStart(queue,2));
        assertEquals(0,NativeAutoplay.mixSeeds(queue,started,7,2).length());
        JSONObject x=song("x1xxxxxxxxx","UCxxxxxxxxxxxxxxxxxxxxxx","Added X").put("queueOrigin","manual");
        JSONObject y=song("y1yyyyyyyyy","UCyyyyyyyyyyyyyyyyyyyyyy","Added Y").put("queueOrigin","manual");
        queue.add(x);queue.add(y);
        assertEquals("[\"x1xxxxxxxxx\",\"s1sssssssss\"]",NativeAutoplay.mixSeeds(queue,y,7,2).toString());
        JSONObject suggestion=radio(song("r1rrrrrrrrr","UCrrrrrrrrrrrrrrrrrrrrrr","Suggestion")).put("queueOrigin","autoplay");
        queue.add(suggestion);
        assertEquals("[\"y1yyyyyyyyy\",\"x1xxxxxxxxx\",\"s1sssssssss\"]",NativeAutoplay.mixSeeds(queue,suggestion,7,5).toString());
        // 0.6.65: a suggestion moved into Up next came from the radio already playing; it adds no radio of its own.
        JSONObject taken=radio(song("t1ttttttttt","UCtttttttttttttttttttttt","Taken")).put("queueOrigin","manual");
        queue.add(taken);
        assertEquals(4,NativeAutoplay.anchorIndex(queue,2));
        assertEquals("[\"x1xxxxxxxxx\",\"s1sssssssss\"]",NativeAutoplay.mixSeeds(queue,y,7,2).toString());
    }

    @Test public void interleaveTakesOneFromEachRadioInTurnWithoutRepeats() throws Exception {
        JSONArray a=new JSONArray().put(PlaybackService.object("id","a")).put(PlaybackService.object("id","b")).put(PlaybackService.object("id","c"));
        JSONArray x=new JSONArray().put(PlaybackService.object("id","x")).put(PlaybackService.object("id","a"));
        JSONArray y=new JSONArray().put(PlaybackService.object("id","y"));
        StringBuilder ids=new StringBuilder();for(JSONObject item:NativeAutoplay.interleave(java.util.Arrays.asList(a,x,null,y)))ids.append(item.getString("id"));
        assertEquals("axybc",ids.toString());
    }

    @Test public void contextKeepsOnlyValidTasteArtistsAndRegion() throws Exception {
        JSONObject context=NativeAutoplay.context(PlaybackService.object("region","br","tasteArtists",new JSONArray()
                .put(PlaybackService.object("id","not-an-id","name","Name Only","weight",2))
                .put(PlaybackService.object("id","","name","","weight",1))
                .put(PlaybackService.object("id","UCaaaaaaaaaaaaaaaaaaaaaa","name","Zero","weight",0))));
        JSONArray taste=context.getJSONArray("tasteArtists");
        assertEquals(1,taste.length());
        assertEquals("",taste.getJSONObject(0).getString("id"));
        assertEquals("name only",taste.getJSONObject(0).getString("name"));
        assertEquals(1.0,taste.getJSONObject(0).getDouble("weight"),0);
        assertEquals("BR",context.getString("region"));
    }

    @Test public void radioResponseKeepsOfficialAudioWithArtistsAndDurations() throws Exception {
        String atv="{\"title\":{\"runs\":[{\"text\":\"Masterpiece\"}]},\"longBylineText\":{\"runs\":[{\"text\":\"LNGSHOT\",\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"UCbbbbbbbbbbbbbbbbbbbbbb\",\"browseEndpointContextSupportedConfigs\":{\"browseEndpointContextMusicConfig\":{\"pageType\":\"MUSIC_PAGE_TYPE_ARTIST\"}}}}}]},"
                +"\"lengthText\":{\"runs\":[{\"text\":\"2:50\"}]},\"navigationEndpoint\":{\"watchEndpoint\":{\"videoId\":\"kYVHk1yIxHs\",\"watchEndpointMusicSupportedConfigs\":{\"watchEndpointMusicConfig\":{\"musicVideoType\":\"MUSIC_VIDEO_TYPE_ATV\"}}}}}";
        String omv=atv.replace("kYVHk1yIxHs","ccccccccccc").replace("MUSIC_VIDEO_TYPE_ATV","MUSIC_VIDEO_TYPE_OMV");
        String seed=atv.replace("kYVHk1yIxHs","kFTx7cOGUvQ");
        JSONObject page=new JSONObject("{\"contents\":{\"playlistPanelRenderer\":{\"contents\":[{\"playlistPanelVideoRenderer\":"+seed+"},{\"playlistPanelVideoRenderer\":"+atv+"},{\"playlistPanelVideoRenderer\":"+omv+"}]}}}");
        JSONArray tracks=MusicCatalog.parseRadio(page,"kFTx7cOGUvQ");
        assertEquals(1,tracks.length());
        JSONObject track=tracks.getJSONObject(0);
        assertEquals("kYVHk1yIxHs",track.getString("id"));assertEquals("LNGSHOT",track.getString("artist"));assertEquals(170,track.getLong("duration"));
        assertTrue(NativeAutoplay.musicSong(track));
    }

    /** 0.6.59: a fan upload (the 0.6.55 phone log) no longer ends suggestions; the last official song leads them. */
    @Test public void aFanUploadHandsSuggestionsToTheLastOfficialSong() throws Exception {
        JSONObject official=song("aaaaaaaaaaa","UCaaaaaaaaaaaaaaaaaaaaaa","WAYF BOYS");
        JSONObject suggestion=radio(song("bbbbbbbbbbb","UCbbbbbbbbbbbbbbbbbbbbbb","LNGSHOT"));
        JSONObject upload=PlaybackService.object("id","30wODwFwuWg","source","youtube","kind","music","title","City of dream (fan upload)","artist","Yusuf Ceylan");
        java.util.List<JSONObject> queue=new java.util.ArrayList<>(java.util.Arrays.asList(official,suggestion,upload));
        assertEquals("bbbbbbbbbbb",NativeAutoplay.officialAnchor(queue,upload,2).getString("id"));
        assertEquals("aaaaaaaaaaa",NativeAutoplay.chain(NativeAutoplay.officialAnchor(queue,upload,2)));
        // The queued suggestions of that radio survive pruning against the new anchor.
        JSONArray kept=NativeAutoplay.select(new JSONArray().put(radio(song("ccccccccccc","UCcccccccccccccccccccccc","ATEEZ"))),NativeAutoplay.officialAnchor(queue,upload,2),NativeAutoplay.context(new JSONObject()),new HashSet<>());
        assertEquals(1,kept.length());
        // Official songs, podcasts and a queue without any official song keep their own anchor.
        assertEquals("aaaaaaaaaaa",NativeAutoplay.officialAnchor(queue,official,0).getString("id"));
        JSONObject episode=PlaybackService.object("id","ddddddddddd","source","podcast","kind","podcasts");
        assertEquals("ddddddddddd",NativeAutoplay.officialAnchor(queue,episode,2).getString("id"));
        java.util.List<JSONObject> onlyUploads=new java.util.ArrayList<>(java.util.Collections.singletonList(upload));
        assertEquals("30wODwFwuWg",NativeAutoplay.officialAnchor(onlyUploads,upload,0).getString("id"));
    }

    /** 0.6.59: picks chosen off the main thread drop songs queued, disliked or hidden meanwhile. */
    @Test public void picksChosenInTheBackgroundDropWhatChangedMeanwhile() throws Exception {
        JSONArray picked=new JSONArray().put(song("aaaaaaaaaaa","UCa","A")).put(song("bbbbbbbbbbb","UCb","B")).put(song("ccccccccccc","UCc","C")).put(song("ddddddddddd","UCd","D"));
        JSONObject context=NativeAutoplay.context(PlaybackService.object("dislikedIds",new JSONArray().put("bbbbbbbbbbb"),"dismissedIds",new JSONArray().put("ccccccccccc")));
        JSONArray kept=NativeAutoplay.keepAvailable(picked,new HashSet<>(java.util.Collections.singleton("aaaaaaaaaaa")),context);
        assertEquals(1,kept.length());
        assertEquals("ddddddddddd",kept.getJSONObject(0).getString("id"));
        assertEquals(0,NativeAutoplay.keepAvailable(null,new HashSet<>(),context).length());
    }
}
