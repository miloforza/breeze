package app.melo.music;

import static org.junit.Assert.*;
import android.app.Application;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

/** 0.6.66: songs added from search re-steer the suggestions once, a minute later, keeping the next three. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk=33,application=Application.class)
public final class SuggestionResteerTest {
    private static JSONObject song(String id,String artist,String slot,String origin) throws Exception {
        return PlaybackService.object("id",id,"source","youtube","kind","music","title","Song "+id,"artist",artist,"queueId",slot,"queueOrigin",origin,
                "catalog",PlaybackService.object("provider","youtube-music","recordingType","audio","evidence","art-track",
                        "artists",new JSONArray().put(PlaybackService.object("id","UC"+id.substring(0,1).repeat(22),"name",artist))));
    }
    private static JSONObject suggestion(String id,String slot,String chain) throws Exception { return song(id,"Radio "+slot,slot,"autoplay").put("autoplayChain",chain); }
    private static String slots(List<JSONObject> queue){StringBuilder out=new StringBuilder();for(JSONObject e:queue)out.append(e.optString("queueId")).append(' ');return out.toString().trim();}

    @Test public void steeringKeepsTheNextThreeSuggestionsOnTheNewRadioAndDropsTheRest() throws Exception {
        List<JSONObject> queue=new ArrayList<>();
        queue.add(song("sssssssssss","Start","s","context"));queue.add(song("xxxxxxxxxxx","Search","x","manual"));
        for(String n:new String[]{"a","b","c","d","e"})queue.add(suggestion(n.repeat(11),n,"sssssssssss"));
        assertEquals("sssssssssss",NativeAutoplay.suggestionChain(queue,0));
        assertTrue(NativeAutoplay.listenerEntriesAhead(queue,0));
        assertFalse("once the search song plays, only suggestions are left",NativeAutoplay.listenerEntriesAhead(queue,1));
        assertEquals(3,NativeAutoplay.steerSuggestions(queue,1,NativeAutoplay.RESTEER_KEEP,"xxxxxxxxxxx"));
        assertEquals("s x a b c",slots(queue));
        for(int i=2;i<queue.size();i++)assertEquals("xxxxxxxxxxx",queue.get(i).getString("autoplayChain"));
        assertEquals("0.6.68: 10 s after the last addition (Gus)",10_000,NativeAutoplay.RESTEER_DELAY_MS);
    }

    @Test public void addingASongFromSearchKeepsTheShownSuggestionsUntilTheReSteer() throws Exception {
        PlaybackService service=Robolectric.buildService(PlaybackService.class).create().get();
        try{
            JSONArray tracks=new JSONArray().put(song("sssssssssss","Start","s","context"));
            for(String n:new String[]{"a","b","c","d","e"})tracks.put(suggestion(n.repeat(11),n,"sssssssssss"));
            service.setQueue(PlaybackService.object("tracks",tracks,"index",0,"autoplay",true));
            java.lang.reflect.Field track=PlaybackService.class.getDeclaredField("track");track.setAccessible(true);track.set(service,NativeQueue.copy(tracks.getJSONObject(0)));
            JSONObject added=service.queueEdit(PlaybackService.object("action","enqueue","autoplay",true,"tracks",new JSONArray().put(song("xxxxxxxxxxx","Search Artist","","manual"))));
            JSONArray queue=added.getJSONArray("queue");
            assertEquals("the five suggestions stay while the re-steer waits",7,queue.length());
            assertEquals("xxxxxxxxxxx",queue.getJSONObject(1).getString("id"));
            assertEquals("aaaaaaaaaaa",queue.getJSONObject(2).getString("id"));
            // Taking a suggestion and adding a second search song keep them too.
            service.queueEdit(PlaybackService.object("action","promote","queueId","b"));
            JSONObject second=service.queueEdit(PlaybackService.object("action","enqueue","autoplay",true,"tracks",new JSONArray().put(song("yyyyyyyyyyy","Other Artist","","manual"))));
            assertEquals("taking a suggestion moves it; nothing is dropped",8,second.getJSONArray("queue").length());
            // Removing the songs added from search goes back to the radio already shown; nothing is dropped.
            JSONArray now=second.getJSONArray("queue");String x="",y="";
            for(int i=0;i<now.length();i++){JSONObject e=now.getJSONObject(i);if(e.getString("id").equals("xxxxxxxxxxx"))x=e.getString("queueId");if(e.getString("id").equals("yyyyyyyyyyy"))y=e.getString("queueId");}
            service.queueEdit(PlaybackService.object("action","remove","queueId",y));
            JSONObject back=service.queueEdit(PlaybackService.object("action","remove","queueId",x));
            assertEquals(6,back.getJSONArray("queue").length());
        } finally { service.onDestroy(); }
    }
}
