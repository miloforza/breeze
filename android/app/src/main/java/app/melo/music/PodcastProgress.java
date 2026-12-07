package app.melo.music;

import android.content.Context;
import androidx.work.WorkManager;
import java.util.Iterator;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Podcast episode resume positions and completions.
 * Stored as records in the local profile document (profile-sync.json, via ProfileSyncStore) so existing
 * progress keeps working after the paused Wi-Fi profile sharing was archived in 0.6.70.
 */
final class PodcastProgress {
    private static PodcastProgress instance;
    /** Unique work names the archived Wi-Fi profile worker used. */
    static final String[] RETIRED_WORK={"breeze-profile-immediate","breeze-profile-periodic"};
    private final Context context; private final ProfileSyncStore store;

    static synchronized PodcastProgress get(Context context){if(instance==null)instance=new PodcastProgress(context.getApplicationContext());return instance;}
    PodcastProgress(Context value){context=value;store=ProfileSyncStore.get(value);}

    /** Cancels background work an older release may have scheduled for the archived Wi-Fi profile sharing. Runs once. */
    static void retireDeviceSync(Context context) {
        android.content.SharedPreferences prefs=context.getSharedPreferences("breeze-retired",Context.MODE_PRIVATE);
        if(prefs.getBoolean("deviceSyncWork",false))return;
        try{WorkManager wm=WorkManager.getInstance(context);for(String name:RETIRED_WORK)wm.cancelUniqueWork(name);prefs.edit().putBoolean("deviceSyncWork",true).apply();}
        catch(Exception failure){android.util.Log.w("BreezeProgress","Could not cancel retired sync work",failure);}
    }

    private JSONObject records(){return store.read().optJSONObject("document").optJSONObject("records");}

    synchronized void playbackProgress(JSONObject track,double position,double duration,boolean completed) {
        if(!MediaTracks.isPodcastEpisode(track))return;
        JSONObject safe=MediaTracks.validate(track),current=store.read().optJSONObject("document");
        long clock=current.optLong("clock"),now=System.currentTimeMillis();String actor=DeviceIdentity.id(context),id=safe.optString("id");
        if(clock>=999_999_999_997L)return;
        JSONObject records=PlaybackService.object("track/"+id,PlaybackService.object("clock",new JSONArray().put(++clock).put(actor),"value",safe));
        try {
            if(completed){records.put("completed/"+id,PlaybackService.object("clock",new JSONArray().put(++clock).put(actor),"value",now));records.put("resume/"+id,PlaybackService.object("clock",new JSONArray().put(++clock).put(actor),"value",JSONObject.NULL,"deleted",true));}
            else if(position>=1)records.put("resume/"+id,PlaybackService.object("clock",new JSONArray().put(++clock).put(actor),"value",PlaybackService.object("position",Math.max(0,duration>0?Math.min(position,duration):position),"duration",Math.max(0,duration),"updatedAt",now)));
            else return;
            store.pending(PlaybackService.object("version",1,"clock",clock,"records",records));
            MainActivity.emitEvent(PlaybackService.object("type","localPlaybackProgress","progress",localPlaybackProgress()));
        }catch(JSONException invalid){throw new IllegalStateException(invalid);}
    }

    synchronized long resumeAtMs(JSONObject track) {
        if(!MediaTracks.isPodcastEpisode(track))return 0;
        JSONObject record=records().optJSONObject("resume/"+track.optString("id"));
        JSONObject value=record==null||record.optBoolean("deleted")?null:record.optJSONObject("value");
        return value==null?0:(long)(Math.max(0,value.optDouble("position"))*1000);
    }

    /** Episode progress for the WebView: resume points, completed episodes and the episode metadata they belong to. */
    synchronized JSONObject localPlaybackProgress() {
        JSONObject resume=new JSONObject(),completed=new JSONObject(),records=records();JSONArray tracks=new JSONArray();
        Iterator<String> names=records.keys();
        try {
            while(names.hasNext()) {
                String name=names.next();if(!name.startsWith("track/"))continue;
                JSONObject record=records.optJSONObject(name),track=record==null||record.optBoolean("deleted")?null:record.optJSONObject("value");
                if(!MediaTracks.isPodcastEpisode(track))continue;
                try{track=MediaTracks.validate(track);}catch(Exception invalid){continue;}
                String id=track.getString("id");JSONObject at=records.optJSONObject("resume/"+id),done=records.optJSONObject("completed/"+id);
                boolean hasResume=at!=null&&!at.optBoolean("deleted")&&at.optJSONObject("value")!=null;
                boolean hasCompleted=done!=null&&!done.optBoolean("deleted")&&done.opt("value") instanceof Number;
                if(hasResume)resume.put(id,at.getJSONObject("value"));if(hasCompleted)completed.put(id,done.get("value"));
                if(hasResume||hasCompleted)tracks.put(track);
            }
        }catch(JSONException invalid){throw new IllegalStateException(invalid);}
        return PlaybackService.object("resume",resume,"completedEpisodes",completed,"tracks",tracks);
    }
}
