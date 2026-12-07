package app.melo.music;

import android.content.Context;
import java.text.Normalizer;
import java.util.HashSet;
import java.util.Locale;
import java.util.Set;
import org.json.JSONArray;
import org.json.JSONObject;
import android.util.Log;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;

/** Related results must retain their actual category and named reciter identity. */
final class NativeAutoplay {
    interface Provider { JSONArray load(JSONObject seed,JSONObject context) throws Exception; }
    private static final String[][] RECITERS={
        {"husary","Mahmoud Khalil Al Husary","husary","hussary","hosary","hussari","الحصري","حصري"},
        {"minshawi","Muhammad Siddiq Al Minshawi","minshawi","minshawy","menshawy","menshawi","المنشاوي","منشاوي"},
        {"abdulbasit","Abdul Basit Abdus Samad","abdul basit","abdulbasit","abdel baset","abdelbaset","abd el basit","عبد الباسط","عبدالباسط"},
        {"alafasy","Mishary Rashid Alafasy","alafasy","al afasy","al afasi","alafasi","العفاسي","عفاسي"},
        {"sudais","Abdur Rahman Sudais","sudais","sudays","soudais","السديس","سديس"},
        {"shuraim","Saud Shuraim","shuraim","shuraym","shuraem","الشريم","شريم"},
        {"ghamdi","Saad Al Ghamdi","saad al ghamdi","saad ghamdi","sa ad al ghamdi","saad el ghamidi","سعد الغامدي"},
        {"shatri","Abu Bakr Al Shatri","shatri","shatry","الشاطري","شاطري"},
        {"maher","Maher Al Muaiqly","muaiqly","muaiqli","mueaqly","muayqali","maher al muaiqly","المعيقلي","معيقلي"},
        {"dussary","Yasser Al Dossari","dussary","dussari","dossary","dossari","dosari","الدوسري","دوسري"}
    };
    static boolean supported(JSONObject seed) { return seed!=null&&(seed.optString("source").equals("youtube")&&seed.optString("id").matches("[A-Za-z0-9_-]{11}")||seed.optString("source").equals("podcast")); }
    private static String normalized(String value) { return " "+Normalizer.normalize(value,Normalizer.Form.NFKD).replaceAll("\\p{M}","").toLowerCase(Locale.ROOT).replaceAll("[أإآٱ]","ا").replace('ى','ي').replaceAll("[^\\p{L}\\p{N}]+"," ").trim()+" "; }
    static String reciter(JSONObject track) {
        if(track==null||!track.optString("kind").equals("quran"))return "";String text=normalized(track.optString("title")+" "+track.optString("artist")),found="";
        for(String[] person:RECITERS)for(int i=1;i<person.length;i++)if(text.contains(normalized(person[i]))){if(!found.isEmpty()&&!found.equals(person[0]))return "";found=person[0];break;}return found;
    }
    static JSONObject context(JSONObject input) {
        if(input==null)return new JSONObject();JSONObject q=input.optJSONObject("quran");JSONArray ids=new JSONArray(),dislikes=new JSONArray(),dismissed=new JSONArray();Set<String> seen=new HashSet<>();
        if(q!=null){JSONArray selected=q.optJSONArray("reciters");if(selected!=null)for(int i=0;i<selected.length();i++)if(validReciter(selected.optString(i))&&seen.add(selected.optString(i)))ids.put(selected.optString(i));}
        JSONArray raw=input.optJSONArray("dislikedIds");if(raw!=null)for(int i=0;i<raw.length()&&dislikes.length()<10000;i++)if(MediaTracks.validId(raw.optString(i)))dislikes.put(raw.optString(i));
        raw=input.optJSONArray("dismissedIds");if(raw!=null)for(int i=0;i<raw.length()&&dismissed.length()<10000;i++)if(MediaTracks.validId(raw.optString(i)))dismissed.put(raw.optString(i));
        JSONArray taste=new JSONArray();raw=input.optJSONArray("tasteArtists");Set<String> tasteSeen=new HashSet<>();
        if(raw!=null)for(int i=0;i<raw.length()&&taste.length()<60;i++){JSONObject a=raw.optJSONObject(i);if(a==null)continue;String id=a.optString("id"),name=normalized(a.optString("name")).trim();if(!id.matches(MusicCatalog.ARTIST_ID))id="";if(name.length()>200)name=name.substring(0,200);double w=Math.max(0,Math.min(1,a.optDouble("weight",0)));if((id.isEmpty()&&name.isEmpty())||w<=0||!tasteSeen.add(id+"|"+name))continue;taste.put(PlaybackService.object("id",id,"name",name,"weight",w));}
        return PlaybackService.object("quran",PlaybackService.object("reciter",q!=null&&validReciter(q.optString("reciter"))?q.optString("reciter"):"","reciters",ids),"reciter",validReciter(input.optString("reciter"))?input.optString("reciter"):"","dislikedIds",dislikes,"dismissedIds",dismissed,"tasteArtists",taste,"region",input.optString("region").matches("[A-Za-z]{2}")?input.optString("region").toUpperCase(Locale.ROOT):"");
    }
    private static boolean validReciter(String id) { for(String[] person:RECITERS)if(person[0].equals(id))return true;return false; }
    private static String chosenReciter(JSONObject seed,JSONObject context) {
        JSONObject q=context.optJSONObject("quran");String own=reciter(seed);if(own.isEmpty())own=context.optString("reciter");
        if(q!=null&&!q.optString("reciter").isEmpty())return q.optString("reciter");JSONArray selected=q==null?null:q.optJSONArray("reciters");
        if(selected!=null&&selected.length()>0){for(int i=0;i<selected.length();i++)if(selected.optString(i).equals(own))return own;return selected.optString(0);}return own;
    }
    /**
     * 0.6.59: the song suggestions follow. A fan upload or video (not an official catalog song) has no radio
     * Breeze can use, so the most recent official song at or before it in the queue takes its place; its
     * suggestions are kept instead of being dropped. Podcasts, Quran and queues without an official song keep
     * the given anchor.
     */
    static JSONObject officialAnchor(java.util.List<JSONObject> queue,JSONObject anchor,int at){
        if(anchor==null||!anchor.optString("kind","music").equals("music")||musicSong(anchor))return anchor;
        for(int i=Math.min(at-1,queue.size()-1);i>=0;i--){JSONObject entry=queue.get(i);if(entry!=null&&musicSong(entry))return entry;}
        return anchor;
    }
    /** 0.6.59: drops picks that were queued, disliked or dismissed while they were being chosen. */
    static JSONArray keepAvailable(JSONArray picked,Set<String> excluded,JSONObject context){
        Set<String> skip=new HashSet<>(excluded);for(String field:new String[]{"dislikedIds","dismissedIds"}){JSONArray ids=context==null?null:context.optJSONArray(field);if(ids!=null)for(int i=0;i<ids.length();i++)skip.add(ids.optString(i));}
        JSONArray output=new JSONArray();if(picked==null)return output;
        for(int i=0;i<picked.length();i++){JSONObject item=picked.optJSONObject(i);if(item!=null&&skip.add(item.optString("id")))output.put(item);}
        return output;
    }
    static boolean musicSong(JSONObject item) {
        JSONObject catalog=item==null?null:item.optJSONObject("catalog");
        return item!=null&&item.optString("kind").equals("music")&&catalog!=null&&catalog.optString("provider").equals("youtube-music")
                &&catalog.optString("recordingType").equals("audio")&&catalog.optString("evidence").matches("art-track|catalog-song");
    }
    private static Set<String> creators(JSONObject track) {
        Set<String> names=new HashSet<>();JSONObject catalog=track.optJSONObject("catalog");JSONArray artists=catalog==null?null:catalog.optJSONArray("artists");
        if(artists!=null)for(int i=0;i<artists.length();i++){JSONObject artist=artists.optJSONObject(i);if(artist==null)continue;String id=artist.optString("id"),name=normalized(artist.optString("name")).trim();if(id.matches(MusicCatalog.ARTIST_ID))names.add("id:"+id);if(!name.isEmpty())names.add("name:"+name);}
        String legacy=track.optString("artist").replaceFirst("(?i)\\s*-\\s*Topic\\s*$","");
        for(String name:legacy.split(",")){String clean=normalized(name).trim();if(!clean.isEmpty()&&!clean.matches("youtube(?: music)?|unknown(?: artist)?"))names.add("name:"+clean);}
        return names;
    }
    private static boolean sameMusicCreator(JSONObject item,JSONObject seed) { Set<String> names=creators(item);names.retainAll(creators(seed));return !names.isEmpty(); }
    static JSONArray select(JSONArray candidates,JSONObject seed,JSONObject context,Set<String> excluded) {
        JSONArray output=new JSONArray();Set<String> seen=new HashSet<>(excluded);for(String field:new String[]{"dislikedIds","dismissedIds"}){JSONArray dislikes=context.optJSONArray(field);if(dislikes!=null)for(int i=0;i<dislikes.length();i++)seen.add(dislikes.optString(i));}
        String kind=seed.optString("kind","music"),reciter=chosenReciter(seed,context);JSONObject podcast=seed.optJSONObject("podcast");String show=podcast==null?"":podcast.optJSONObject("show")==null?"":podcast.optJSONObject("show").optString("id"),feed=podcast==null?"":podcast.optString("feedId");
        for(int i=0;i<candidates.length()&&output.length()<8;i++){JSONObject item=candidates.optJSONObject(i);if(item==null||!MediaTracks.validId(item.optString("id"))||!kind.equals(item.optString("kind"))||seen.contains(item.optString("id")))continue;
            if(kind.equals("music")&&(!musicSong(item)||!sameMusicCreator(item,seed)&&!related(item,seed)))continue;
            if(kind.equals("quran")&&(reciter.isEmpty()||!reciter.equals(reciter(item))))continue;
            if(kind.equals("podcasts")){JSONObject p=item.optJSONObject("podcast");if(p==null)continue;if(!feed.isEmpty()&&!feed.equals(p.optString("feedId")))continue;if(!show.isEmpty()&&(p.optJSONObject("show")==null||!show.equals(p.optJSONObject("show").optString("id"))))continue;}
            seen.add(item.optString("id"));output.put(NativeQueue.copy(item));
        }return kind.equals("music")?byTaste(output,context):output;
    }
    /** The radio a song belongs to: the song that started it. A song the listener picked starts its own. */
    static String chain(JSONObject track){String chain=track.optString("autoplayChain");return chain.isEmpty()?track.optString("id"):chain;}
    /** Related music: a suggestion from the radio of the playing song, or of the song that started its radio. */
    private static boolean related(JSONObject item,JSONObject seed){String chain=item.optString("autoplayChain");return !chain.isEmpty()&&chain.equals(chain(seed));}
    /** How much the listener likes this recording's artists, 0..1, from liked songs and listening time. */
    static double taste(JSONObject item,JSONObject context){
        JSONArray artists=context.optJSONArray("tasteArtists");if(artists==null||artists.length()==0)return 0;Set<String> own=creators(item);double best=0;
        for(int i=0;i<artists.length();i++){JSONObject a=artists.optJSONObject(i);if(a==null)continue;if(!a.optString("id").isEmpty()&&own.contains("id:"+a.optString("id"))||!a.optString("name").isEmpty()&&own.contains("name:"+a.optString("name")))best=Math.max(best,a.optDouble("weight"));}
        return best;
    }
    /** 0.6.50: the last song or list the listener started ("context") at or before the playing entry; else that entry. */
    static int listeningStart(List<JSONObject> queue,int index){
        int last=Math.min(index>=0?index:queue.size()-1,queue.size()-1);
        for(int i=last;i>=0;i--){JSONObject entry=queue.get(i);if(entry!=null&&entry.optString("queueOrigin").equals("context"))return i;}
        return Math.max(0,last);
    }
    /** Up to {@code max} songs to blend, newest first: the started song and songs added after it (manual), never earlier
     *  history (0.6.50). Different artists come first, then the other picks. */
    /** 0.6.65: a suggestion the listener moved into Up next. It came from the radio already playing, so it neither
     *  moves the suggestions on to follow it nor adds a radio of its own to the blend. */
    static boolean takenSuggestion(JSONObject entry){return entry!=null&&!entry.optString("queueOrigin").equals("autoplay")&&!entry.optString("autoplayChain").isEmpty();}
    /** 0.6.46/0.6.65: where suggestions are anchored: the last upcoming song the listener chose themself (not a
     *  suggestion they took), or the playing entry when there is none. */
    static int anchorIndex(List<JSONObject> queue,int index){
        for(int i=queue.size()-1;i>index&&i>=0;i--){JSONObject entry=queue.get(i);if(entry!=null&&!entry.optString("queueOrigin").equals("autoplay")&&!takenSuggestion(entry))return i;}
        return index;
    }
    /** 0.6.66: after the listener adds a song (from search, an artist page…), the suggestions wait this long before they
     *  re-steer, so adding two or three songs leads to one change that blends them all. Each new addition restarts it. */
    // 0.6.68 (Gus): a minute was too long; 10 s still joins quick additions into one change, keeping the next three.
    static final long RESTEER_DELAY_MS=10_000;
    /** 0.6.66: how many of the next suggestions stay when the suggestions re-steer, so what plays soon does not jump. */
    static final int RESTEER_KEEP=3;
    /** The radio the waiting suggestions came from (the first upcoming suggestion's), or "". */
    static String suggestionChain(List<JSONObject> queue,int index){
        for(int i=Math.max(0,index+1);i<queue.size();i++){JSONObject entry=queue.get(i);if(entry!=null&&entry.optString("queueOrigin").equals("autoplay"))return entry.optString("autoplayChain");}
        return "";
    }
    /** Whether anything the listener chose still waits before the suggestions. */
    static boolean listenerEntriesAhead(List<JSONObject> queue,int index){
        for(int i=Math.max(0,index+1);i<queue.size();i++){JSONObject entry=queue.get(i);if(entry!=null&&!entry.optString("queueOrigin").equals("autoplay"))return true;}
        return false;
    }
    /** 0.6.66 re-steer: the first {@code keep} upcoming suggestions stay (moved onto {@code chain}, the new radio);
     *  later ones are removed to make room for the new mix. Returns how many stayed. */
    static int steerSuggestions(List<JSONObject> queue,int index,int keep,String chain){
        int kept=0;
        for(int i=Math.max(0,index+1);i<queue.size();){JSONObject entry=queue.get(i);
            if(entry==null||!entry.optString("queueOrigin").equals("autoplay")){i++;continue;}
            if(kept<keep){try{entry.put("autoplayChain",chain);}catch(Exception impossible){throw new IllegalStateException(impossible);}kept++;i++;}
            else queue.remove(i);
        }
        return kept;
    }
    static JSONArray mixSeeds(List<JSONObject> queue,JSONObject anchor,int max,int index){
        List<JSONObject> recent=new ArrayList<>();Set<String> songIds=new HashSet<>();songIds.add(anchor.optString("id"));
        int start=listeningStart(queue,index);
        for(int i=queue.size()-1,scanned=0;i>=start&&scanned<80;i--,scanned++){JSONObject entry=queue.get(i);
            if(entry==null||entry.optString("queueOrigin").equals("autoplay")||i!=start&&(!entry.optString("queueOrigin").equals("manual")||takenSuggestion(entry))||!musicSong(entry)||!songIds.add(entry.optString("id")))continue;recent.add(entry);}
        JSONArray ids=new JSONArray();Set<String> seen=new HashSet<>(creators(anchor)),picked=new HashSet<>();
        for(JSONObject entry:recent){if(ids.length()>=max)break;Set<String> own=creators(entry);if(own.isEmpty())continue;Set<String> overlap=new HashSet<>(own);overlap.retainAll(seen);if(!overlap.isEmpty())continue;
            seen.addAll(own);picked.add(entry.optString("id"));ids.put(entry.optString("id"));}
        for(JSONObject entry:recent){if(ids.length()>=max)break;if(picked.add(entry.optString("id")))ids.put(entry.optString("id"));}
        return ids;
    }
    static final int MIX_SEEDS=8;
    /** Radios for each seed, in seed order; a failed or slow one is left out. */
    private static List<JSONArray> fetchRadios(List<String> ids,String region){
        List<JSONArray> out=new ArrayList<>();if(ids.isEmpty())return out;
        java.util.concurrent.ExecutorService pool=java.util.concurrent.Executors.newFixedThreadPool(Math.min(4,ids.size()));
        try{List<java.util.concurrent.Callable<JSONArray>> calls=new ArrayList<>();for(String id:ids)calls.add(()->MusicCatalog.radio(id,region));
            for(java.util.concurrent.Future<JSONArray> f:pool.invokeAll(calls,15,java.util.concurrent.TimeUnit.SECONDS)){
                try{if(!f.isCancelled())out.add(f.get());}catch(Exception unavailable){Log.w("BreezePlayback","Related radio unavailable: "+unavailable.getClass().getSimpleName());}}
        }catch(InterruptedException stopped){Thread.currentThread().interrupt();}
        finally{pool.shutdownNow();}
        return out;
    }
    /** One from each list in turn (first list first), skipping repeats. */
    static List<JSONObject> interleave(List<JSONArray> lists){
        List<JSONObject> out=new ArrayList<>();Set<String> ids=new HashSet<>();int longest=0;for(JSONArray list:lists)if(list!=null)longest=Math.max(longest,list.length());
        for(int i=0;i<longest;i++)for(JSONArray list:lists){if(list==null||i>=list.length())continue;JSONObject item=list.optJSONObject(i);if(item!=null&&ids.add(item.optString("id")))out.add(item);}
        return out;
    }
    /** Keeps the song's related order but lets favourite artists move up by up to four places. */
    static JSONArray byTaste(JSONArray picked,JSONObject context){
        List<JSONObject> items=new ArrayList<>();for(int i=0;i<picked.length();i++)items.add(picked.optJSONObject(i));
        Map<JSONObject,Double> score=new IdentityHashMap<>();for(int i=0;i<items.size();i++)score.put(items.get(i),i-4*taste(items.get(i),context));
        items.sort(Comparator.comparingDouble(score::get));JSONArray output=new JSONArray();for(JSONObject item:items)output.put(item);return output;
    }
    static JSONArray load(Context app,JSONObject seed,JSONObject context) throws Exception {
        if(seed.optString("source").equals("podcast")){JSONObject p=seed.optJSONObject("podcast");JSONObject response=PodcastFeeds.get(app).command(PlaybackService.object("action","fetch","url",p.optString("feedUrl")));JSONObject feed=response.optJSONObject("feed");return feed==null?new JSONArray():feed.optJSONArray("episodes");}
        JSONObject podcast=seed.optJSONObject("podcast"),show=podcast==null?null:podcast.optJSONObject("show");
        if(seed.optString("kind").equals("podcasts")&&show!=null)return MusicCatalog.browse("podcast",show.optString("id"),null).getJSONArray("tracks");
        if(seed.optString("kind").equals("quran")){String reciter=chosenReciter(seed,context);for(String[] person:RECITERS)if(person[0].equals(reciter))return YouTubeRepository.search(person[1],"quran").getJSONArray("tracks");return new JSONArray();}
        if(seed.optString("kind").equals("podcasts"))return MusicCatalog.search(seed.optString("artist",seed.optString("title")),"episodes",null,"all").getJSONArray("tracks");
        // Music continuation must never broaden into YouTube's related-video feed.
        JSONObject catalog=seed.optJSONObject("catalog");JSONArray people=catalog==null?null:catalog.optJSONArray("artists");
        String artist=people!=null&&people.length()>0&&people.optJSONObject(0)!=null?people.optJSONObject(0).optString("name"):seed.optString("artist");
        artist=artist.replaceFirst("(?i)\\s*-\\s*Topic\\s*$","").trim();if(artist.isBlank()||normalized(artist).trim().matches("youtube(?: music)?|unknown(?: artist)?"))return new JSONArray();
        JSONArray candidates=new JSONArray(),queued=context.optJSONArray("_queuedIds");Set<String> excluded=new HashSet<>();if(queued!=null)for(int i=0;i<queued.length();i++)excluded.add(queued.optString(i));String cursor=null;
        // 0.6.44: follow the playing song first, through YouTube Music's radio for it (official audio
        // by the same and related artists). The artist's own songs remain the fallback.
        // 0.6.48-0.6.50: blend in the radios of the started song and songs added after it (up to seven), so a queue
        // mixing artists or genres is reflected, not only its last song. Fetched in parallel; each is cached 10 minutes.
        List<JSONArray> radios=new ArrayList<>();JSONArray mix=context.optJSONArray("_mixSeeds");
        List<String> seedIds=new ArrayList<>();seedIds.add(seed.optString("id"));if(mix!=null)for(int i=0;i<mix.length()&&seedIds.size()<MIX_SEEDS;i++)if(MediaTracks.validId(mix.optString(i)))seedIds.add(mix.optString(i));
        radios.addAll(fetchRadios(seedIds,context.optString("region","")));
        for(JSONObject item:interleave(radios)){item.put("autoplaySource","radio").put("autoplayChain",chain(seed));candidates.put(item);}
        Log.i("BreezePlayback","Related radio seeds="+seedIds.size()+" candidates="+candidates.length());
        if(select(candidates,seed,context,excluded).length()>=4)return candidates;
        // Browse a verified artist ID as well as name search: rare artists can have
        // an empty/name-ambiguous search page while their own songs shelf is usable.
        String artistId="";if(people!=null)for(int i=0;i<people.length();i++){JSONObject person=people.optJSONObject(i);if(person!=null&&person.optString("id").matches(MusicCatalog.ARTIST_ID)){artistId=person.optString("id");break;}}
        boolean browsed=false;
        for(int page=0;page<3;page++){
            if(!browsed&&!artistId.isEmpty()){
                browsed=true;
                try{JSONArray songs=MusicCatalog.browse("artist",artistId,null).optJSONArray("tracks");if(songs!=null)for(int i=0;i<songs.length();i++)candidates.put(songs.opt(i));}catch(Exception unavailable){/* bounded name-search fallback below */}
                if(select(candidates,seed,context,excluded).length()>0)break;
            }
            JSONObject response;
            try{response=MusicCatalog.search(artist,"songs",cursor,"standard");}
            catch(Exception unavailable){if(select(candidates,seed,context,excluded).length()>0)return candidates;throw unavailable;}
            JSONArray tracks=response.optJSONArray("tracks");
            if(tracks!=null)for(int i=0;i<tracks.length();i++){
                JSONObject item=tracks.optJSONObject(i);if(item==null)continue;candidates.put(item);
                if(artistId.isEmpty()&&sameMusicCreator(item,seed)){JSONObject c=item.optJSONObject("catalog");JSONArray a=c==null?null:c.optJSONArray("artists");if(a!=null)for(int j=0;j<a.length();j++){JSONObject person=a.optJSONObject(j);if(person!=null&&person.optString("id").matches(MusicCatalog.ARTIST_ID)){artistId=person.optString("id");break;}}}
            }
            if(select(candidates,seed,context,excluded).length()>=8)break;
            // A legacy uploader-only seed can resolve its artist ID even when search has no more pages.
            if(response.isNull("nextCursor")||response.optString("nextCursor").isEmpty()){
                if(!browsed&&!artistId.isEmpty()){browsed=true;try{JSONArray songs=MusicCatalog.browse("artist",artistId,null).optJSONArray("tracks");if(songs!=null)for(int i=0;i<songs.length();i++)candidates.put(songs.opt(i));}catch(Exception unavailable){}}
                break;
            }
            cursor=response.optString("nextCursor");
        }
        return candidates;
    }
}
