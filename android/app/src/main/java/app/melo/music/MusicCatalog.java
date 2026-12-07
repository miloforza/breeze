package app.melo.music;

import java.net.URI;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.text.Normalizer;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.json.JSONArray;
import org.json.JSONObject;
import org.schabi.newpipe.extractor.NewPipe;
import org.schabi.newpipe.extractor.services.youtube.YoutubeParsingHelper;

/** YouTube Music catalogue JSON, using the pinned NewPipe WEB_REMIX client configuration. */
public final class MusicCatalog {
    static final String ARTIST_ID = "UC[A-Za-z0-9_-]{22}";
    static final String ALBUM_ID = "(?:MPRE[A-Za-z0-9_-]{4,100}|OLAK[A-Za-z0-9_-]{8,100})";
    static final String PODCAST_ID = "MPSP[A-Za-z0-9_-]{8,100}";
    static final String PLAYLIST_ID = "VL[A-Za-z0-9_-]{8,150}";
    private static final String VIDEO_ID = "[A-Za-z0-9_-]{11}";
    private static final String NOTICE = "Music catalogue results can include remixes, covers and live recordings. Source labels describe catalogue metadata, not an audio authenticity guarantee.";
    private static final Pattern VERSION = Pattern.compile("\\b(?:slowed(?:\\s*(?:and|\\+|&)\\s*reverb)?|sped\\s*up|nightcore|reverb|remix|mix(?:ed)?|live|cover|karaoke|instrumental|acoustic|remaster(?:ed)?|edit|radio\\s*edit|extended|[a-z]+\\s+version)\\b", Pattern.CASE_INSENSITIVE);
    private static final Pattern COVER_REQUEST = Pattern.compile("\\b(?:cover|karaoke|music\\s*box)\\b|オルゴール|カラオケ|カバー");
    private static final Pattern DECLARED_COVER = Pattern.compile("originally\\s*performed\\s*by|original\\s*by|music\\s*box|オルゴール|カラオケ|原曲歌手");
    private static final Map<String, Cursor> cursors = new LinkedHashMap<>();
    private static final Map<String, Cached> cache = new LinkedHashMap<>();
    private static final Map<String, CompletableFuture<JSONObject>> flights = new ConcurrentHashMap<>();
    private static final class Cursor {
        final String key, endpoint, token;
        final JSONObject context;
        final long created = System.currentTimeMillis();
        Cursor(String key, String endpoint, String token, JSONObject context) { this.key=key; this.endpoint=endpoint; this.token=token; this.context=NativeQueue.copy(context); }
    }
    private static final class Cached {
        final JSONObject value; final long created = System.currentTimeMillis();
        Cached(JSONObject value) { this.value=NativeQueue.copy(value); }
    }
    private static String text(Object value) {
        if (value instanceof String) return (String)value;
        if (!(value instanceof JSONObject)) return "";
        JSONObject object=(JSONObject)value;
        if (object.has("simpleText")) return object.optString("simpleText");
        JSONArray runs=object.optJSONArray("runs"); StringBuilder result=new StringBuilder();
        if (runs!=null) for(int i=0;i<runs.length();i++) { JSONObject run=runs.optJSONObject(i); if(run!=null)result.append(run.optString("text")); }
        return result.toString();
    }
    private static JSONObject object(JSONObject value,String key) { JSONObject result=value==null?null:value.optJSONObject(key); return result==null?new JSONObject():result; }
    private static JSONObject path(JSONObject value,String...keys) { for(String key:keys)value=object(value,key);return value; }
    private static String clip(String value,int limit) { value=value==null?"":value.trim();return value.substring(0,Math.min(limit,value.length())); }
    private static String browseId(JSONObject endpoint) { return object(endpoint,"browseEndpoint").optString("browseId"); }
    private static boolean artistEndpoint(JSONObject endpoint) {
        return browseId(endpoint).matches(ARTIST_ID)
                && findString(object(endpoint,"browseEndpoint"),"pageType",0).equals("MUSIC_PAGE_TYPE_ARTIST");
    }
    private static JSONObject titleObject(JSONObject renderer) {
        if (renderer.optJSONObject("title")!=null)return renderer.optJSONObject("title");
        JSONArray flex=renderer.optJSONArray("flexColumns");
        return flex==null||flex.length()==0?new JSONObject():path(flex.optJSONObject(0),"musicResponsiveListItemFlexColumnRenderer","text");
    }
    private static List<JSONObject> metadataRuns(JSONObject renderer) {
        List<JSONObject> result=new ArrayList<>();
        JSONArray flex=renderer.optJSONArray("flexColumns");
        if(flex!=null)for(int i=1;i<flex.length();i++)addRuns(path(flex.optJSONObject(i),"musicResponsiveListItemFlexColumnRenderer","text"),result);
        for(String key:new String[]{"subtitle","straplineTextOne","straplineTextTwo","shortBylineText","longBylineText"})addRuns(object(renderer,key),result);
        return result;
    }
    private static void addRuns(JSONObject text,List<JSONObject> output) { JSONArray runs=text.optJSONArray("runs");if(runs!=null)for(int i=0;i<runs.length();i++){JSONObject run=runs.optJSONObject(i);if(run!=null)output.add(run);} }
    private static JSONArray artists(JSONObject renderer) {
        JSONArray output=new JSONArray();Set<String> seen=new LinkedHashSet<>();
        for(JSONObject run:metadataRuns(renderer)) {
            String id=browseId(object(run,"navigationEndpoint")),name=clip(run.optString("text"),200);
            if(artistEndpoint(object(run,"navigationEndpoint"))&&!name.isEmpty()&&seen.add(id))output.put(PlaybackService.object("id",id,"name",name));
        }
        return output;
    }
    private static String thumbnail(Object value,int depth) {
        return thumbnail(value,depth,false);
    }

    private static String thumbnail(Object value,int depth,boolean preferLarge) {
        if(depth>20)return "";
        if(value instanceof JSONObject) {
            JSONObject object=(JSONObject)value;
            JSONArray images=object.optJSONArray("thumbnails");
            String best="";
            long bestArea=-1;
            if(images!=null)for(int i=0;i<images.length();i++) {
                JSONObject image=images.optJSONObject(i);
                if(image==null)continue;
                String url=safeThumbnail(image.optString("url"));
                if(url.isEmpty())continue;
                if(!preferLarge)return url;
                long area=(long)Math.max(0,image.optInt("width"))*Math.max(0,image.optInt("height"));
                if(area>bestArea){best=url;bestArea=area;}
            }
            if(!best.isEmpty())return best;
            Iterator<String> keys=object.keys();
            while(keys.hasNext()){
                String result=thumbnail(object.opt(keys.next()),depth+1,preferLarge);
                if(!result.isEmpty())return result;
            }
        } else if(value instanceof JSONArray) {
            JSONArray array=(JSONArray)value;
            for(int i=0;i<array.length();i++){
                String result=thumbnail(array.opt(i),depth+1,preferLarge);
                if(!result.isEmpty())return result;
            }
        }
        return "";
    }
    static String safeThumbnail(String value) {
        try { URI uri=new URI(value);String host=uri.getHost();if(!"https".equals(uri.getScheme())||host==null||uri.getUserInfo()!=null||uri.getPort()!=-1)return "";
            if(host.equals("ytimg.com")||host.endsWith(".ytimg.com")||host.equals("img.youtube.com")||host.matches("(?:lh3|yt3)\\.(?:googleusercontent|ggpht)\\.com"))return value;
        }catch(Exception ignored){}return "";
    }
    static String version(String title) { Set<String> matches=new LinkedHashSet<>();Matcher matcher=VERSION.matcher(title);while(matcher.find())matches.add(matcher.group().toLowerCase(Locale.ROOT));return clip(String.join(" · ",matches),100); }
    private static long duration(JSONObject renderer) {
        List<JSONObject> runs=metadataRuns(renderer);JSONArray fixed=renderer.optJSONArray("fixedColumns");
        if(fixed!=null)for(int i=0;i<fixed.length();i++)addRuns(path(fixed.optJSONObject(i),"musicResponsiveListItemFixedColumnRenderer","text"),runs);
        addRuns(path(renderer,"playbackProgress","musicPlaybackProgressRenderer","durationText"),runs);
        addRuns(object(renderer,"lengthText"),runs);
        for(int i=runs.size()-1;i>=0;i--){String value=runs.get(i).optString("text");if(value.matches("[0-9]{1,3}:[0-9]{2}(?::[0-9]{2})?")){long seconds=0;for(String part:value.split(":"))seconds=seconds*60+Long.parseLong(part);return seconds;}Matcher units=Pattern.compile("(\\d+)\\s*(hr|hour|min|sec)",Pattern.CASE_INSENSITIVE).matcher(value);long seconds=0;while(units.find())seconds+=Long.parseLong(units.group(1))*(units.group(2).toLowerCase(Locale.ROOT).startsWith("h")?3600:units.group(2).equalsIgnoreCase("min")?60:1);if(seconds>0)return seconds;}return 0;
    }
    private static String findString(Object value,String key,int depth) {
        if(depth>25)return "";
        if(value instanceof JSONObject){JSONObject object=(JSONObject)value;if(object.opt(key) instanceof String&&!object.optString(key).isEmpty())return object.optString(key);Iterator<String>keys=object.keys();while(keys.hasNext()){String result=findString(object.opt(keys.next()),key,depth+1);if(!result.isEmpty())return result;}}
        else if(value instanceof JSONArray){JSONArray array=(JSONArray)value;for(int i=0;i<array.length();i++){String result=findString(array.opt(i),key,depth+1);if(!result.isEmpty())return result;}}return "";
    }
    private static boolean explicit(Object value,int depth){if(depth>20)return false;if(value instanceof JSONObject){JSONObject object=(JSONObject)value;String icon=object.optString("iconType");if(icon.equals("MUSIC_EXPLICIT_BADGE")||icon.equals("EXPLICIT"))return true;Iterator<String>keys=object.keys();while(keys.hasNext())if(explicit(object.opt(keys.next()),depth+1))return true;}else if(value instanceof JSONArray){JSONArray array=(JSONArray)value;for(int i=0;i<array.length();i++)if(explicit(array.opt(i),depth+1))return true;}return false;}
    private static JSONObject ownAlbum(JSONObject renderer){for(JSONObject run:metadataRuns(renderer)){String id=browseId(object(run,"navigationEndpoint"));String title=clip(run.optString("text"),300);if(id.matches(ALBUM_ID)&&!title.isEmpty())return PlaybackService.object("id",id,"title",title);}return null;}
    static JSONObject track(JSONObject renderer,String filter,JSONObject inheritedAlbum,JSONArray inheritedArtists) {
        JSONObject heading=titleObject(renderer);String title=clip(text(heading),300);
        String id=object(renderer,"playlistItemData").optString("videoId");
        if(!id.matches(VIDEO_ID))id=object(object(renderer,"navigationEndpoint"),"watchEndpoint").optString("videoId");
        if(!id.matches(VIDEO_ID))id=findString(heading,"videoId",0);
        if(!id.matches(VIDEO_ID))id=path(renderer,"overlay","musicItemThumbnailOverlayRenderer","content","musicPlayButtonRenderer","playNavigationEndpoint","watchEndpoint").optString("videoId");
        if(!id.matches(VIDEO_ID))id=path(renderer,"onTap","watchEndpoint").optString("videoId");
        if(!id.matches(VIDEO_ID)||title.isEmpty())return null;
        JSONArray artists=artists(renderer);
        if(filter.equals("songs")&&artists.length()==0)for(JSONObject run:metadataRuns(renderer))
            if(findString(object(run,"navigationEndpoint"),"pageType",0).equals("MUSIC_PAGE_TYPE_USER_CHANNEL"))return null;
        if(artists.length()==0&&inheritedArtists!=null)for(int i=0;i<inheritedArtists.length();i++)artists.put(inheritedArtists.opt(i));
        if(artists.length()==0){List<JSONObject> runs=metadataRuns(renderer);if(!runs.isEmpty()){String name=clip(runs.get(0).optString("text"),200);if(!name.isEmpty()&&!name.matches("[0-9: •·]+"))artists.put(PlaybackService.object("id","","name",name));}}
        String type=findString(object(renderer,"navigationEndpoint"),"musicVideoType",0);
        if(type.isEmpty())type=findString(heading,"musicVideoType",0);
        if(type.isEmpty())type=findString(path(renderer,"overlay","musicItemThumbnailOverlayRenderer","content","musicPlayButtonRenderer","playNavigationEndpoint"),"musicVideoType",0);
        if(type.isEmpty())type=findString(object(renderer,"onTap"),"musicVideoType",0);
        boolean episode=type.equals("MUSIC_VIDEO_TYPE_PODCAST_EPISODE");
        String recording="unknown",evidence="unknown";
        if(type.equals("MUSIC_VIDEO_TYPE_ATV")){recording="audio";evidence="art-track";}
        else if(type.equals("MUSIC_VIDEO_TYPE_OMV")||type.equals("MUSIC_VIDEO_TYPE_UGC")){recording="video";evidence="catalog-video";}
        else if(type.isEmpty()&&filter.equals("songs")){recording="audio";evidence="catalog-song";}
        JSONObject metadata=PlaybackService.object("provider","youtube-music","artists",artists,"recordingType",recording,"evidence",evidence);
        JSONObject album=ownAlbum(renderer);if(album==null)album=inheritedAlbum;
        try{if(album!=null)metadata.put("album",album);String version=version(title);if(!version.isEmpty())metadata.put("version",version);if(explicit(renderer.opt("badges"),0)||explicit(renderer.opt("subtitleBadges"),0))metadata.put("explicit",true);}catch(Exception ignored){}
        StringBuilder artist=new StringBuilder();for(int i=0;i<artists.length();i++){if(i>0)artist.append(", ");artist.append(artists.optJSONObject(i).optString("name"));}
        String image=thumbnail(object(renderer,"thumbnail"),0);if(image.isEmpty())image=thumbnail(object(renderer,"thumbnailRenderer"),0);if(image.isEmpty()&&inheritedAlbum!=null)image=safeThumbnail(inheritedAlbum.optString("thumbnail"));if(image.isEmpty())image="https://i.ytimg.com/vi/"+id+"/hqdefault.jpg";
        JSONObject result=PlaybackService.object("id",id,"title",title,"artist",artist.length()>0?artist.toString():"YouTube Music","duration",duration(renderer),"thumbnail",image,"url","https://www.youtube.com/watch?v="+id,"source","youtube","kind",episode?"podcasts":"music");
        try{if(episode){JSONObject podcast=PlaybackService.object("provider","youtube-music","evidence","catalog-episode");for(JSONObject run:metadataRuns(renderer)){String showId=browseId(object(run,"navigationEndpoint")),name=clip(run.optString("text"),300);if(showId.matches(PODCAST_ID)&&!name.isEmpty()){podcast.put("show",PlaybackService.object("id",showId,"title",name));result.put("artist",name);break;}}result.put("podcast",podcast);}else result.put("catalog",safeMetadata(metadata));}catch(Exception ignored){}
        return result;
    }
    private static JSONObject entity(JSONObject renderer) {
        JSONObject title=titleObject(renderer);String name=clip(text(title),300),id=browseId(object(renderer,"navigationEndpoint"));
        if(id.isEmpty())id=findString(title,"browseId",0);
        String pageType=findString(object(renderer,"navigationEndpoint"),"pageType",0);
        if(pageType.isEmpty())pageType=findString(title,"pageType",0);
        String type=id.matches(ARTIST_ID)&&pageType.equals("MUSIC_PAGE_TYPE_ARTIST")?"artist":id.matches(ALBUM_ID)?"album":id.matches(PODCAST_ID)&&pageType.equals("MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE")?"podcast":"";
        if(type.isEmpty()||name.isEmpty())return null;
        boolean preferLarge=type.equals("artist")||type.equals("album");
        String image=thumbnail(object(renderer,"thumbnail"),0,preferLarge);
        if(image.isEmpty())image=thumbnail(object(renderer,"thumbnailRenderer"),0,preferLarge);
        JSONObject result=PlaybackService.object("id",id,"type",type,"title",name,"thumbnail",image,"url","https://music.youtube.com/"+(type.equals("artist")?"channel/":id.startsWith("OLAK")?"playlist?list=":"browse/")+id,"source","youtube-music");
        JSONArray people=artists(renderer);
        try{if(people.length()>0){result.put("artist",people.getJSONObject(0).optString("name"));result.put("artistId",people.getJSONObject(0).optString("id"));}if(type.equals("album")){for(JSONObject run:metadataRuns(renderer)){String value=run.optString("text");if(value.matches("(?:19|20)[0-9]{2}")){result.put("year",Integer.parseInt(value));break;}}String kind=albumType(metadataRuns(renderer));if(!kind.isEmpty())result.put("albumType",kind);}}catch(Exception ignored){}
        return result;
    }
    static String albumType(List<JSONObject> runs){
        for(JSONObject run:runs){String value=run.optString("text").trim().toLowerCase(Locale.ROOT);if(value.equals("single"))return "single";if(value.equals("ep"))return "ep";if(value.equals("album"))return "album";}
        return "";
    }
    static JSONObject safeMetadata(JSONObject input) {
        if(input==null||!input.optString("provider").equals("youtube-music"))return null;
        JSONArray artists=new JSONArray(),raw=input.optJSONArray("artists");Set<String>seen=new LinkedHashSet<>();
        if(raw!=null)for(int i=0;i<raw.length()&&artists.length()<10;i++){JSONObject person=raw.optJSONObject(i);if(person==null)continue;String name=clip(person.optString("name"),200),id=person.optString("id");if(!id.matches(ARTIST_ID))id="";if(!name.isEmpty()&&seen.add(id+"\n"+name))artists.put(PlaybackService.object("id",id,"name",name));}
        String recording=input.optString("recordingType"),evidence=input.optString("evidence");
        JSONObject result=PlaybackService.object("provider","youtube-music","artists",artists,"recordingType",recording.matches("audio|video|unknown")?recording:"unknown","evidence",evidence.matches("art-track|catalog-song|catalog-video|unknown")?evidence:"unknown");
        JSONObject album=input.optJSONObject("album");
        try{if(album!=null&&album.optString("id").matches(ALBUM_ID)&&!clip(album.optString("title"),300).isEmpty())result.put("album",PlaybackService.object("id",album.optString("id"),"title",clip(album.optString("title"),300)));String version=clip(input.optString("version"),100);if(!version.isEmpty())result.put("version",version);if(input.opt("explicit") instanceof Boolean)result.put("explicit",input.optBoolean("explicit"));}catch(Exception ignored){}
        return result;
    }
    static JSONObject safePodcastMetadata(JSONObject input) {
        if(input==null||!input.optString("provider").equals("youtube-music")||!input.optString("evidence").equals("catalog-episode"))return null;
        JSONObject result=PlaybackService.object("provider","youtube-music","evidence","catalog-episode"),show=input.optJSONObject("show");
        try{if(show!=null&&show.optString("id").matches(PODCAST_ID)&&!clip(show.optString("title"),300).isEmpty())result.put("show",PlaybackService.object("id",show.optString("id"),"title",clip(show.optString("title"),300)));}catch(Exception ignored){}return result;
    }
    private static JSONObject header(Object value,int depth){if(depth>30)return null;if(value instanceof JSONObject){JSONObject object=(JSONObject)value;for(String key:new String[]{"musicResponsiveHeaderRenderer","musicDetailHeaderRenderer","musicImmersiveHeaderRenderer","musicVisualHeaderRenderer"})if(object.optJSONObject(key)!=null)return object.optJSONObject(key);Iterator<String>keys=object.keys();while(keys.hasNext()){JSONObject found=header(object.opt(keys.next()),depth+1);if(found!=null)return found;}}else if(value instanceof JSONArray){JSONArray array=(JSONArray)value;for(int i=0;i<array.length();i++){JSONObject found=header(array.opt(i),depth+1);if(found!=null)return found;}}return null;}
    private static void collect(Object value,String filter,JSONObject album,JSONArray artists,List<JSONObject> tracks,List<JSONObject> entities,Set<String> seen,int depth,int[] nodes){
        collect(value,filter,album,artists,tracks,entities,seen,depth,nodes,"");
    }
    /** Title of a YouTube Music shelf ("Songs", "Albums", "Singles", "Fans might also like"…), or empty. */
    static String shelfTitle(JSONObject object){
        JSONObject carousel=object.optJSONObject("musicCarouselShelfRenderer");
        if(carousel!=null)return clip(text(path(carousel,"header","musicCarouselShelfBasicHeaderRenderer","title")),80);
        JSONObject shelf=object.optJSONObject("musicShelfRenderer");
        if(shelf!=null)return clip(text(shelf.opt("title")),80);
        JSONObject grid=object.optJSONObject("gridRenderer");
        if(grid!=null)return clip(text(path(grid,"header","gridHeaderRenderer","title")),80);
        return "";
    }
    private static void collect(Object value,String filter,JSONObject album,JSONArray artists,List<JSONObject> tracks,List<JSONObject> entities,Set<String> seen,int depth,int[] nodes,String section){
        if(depth>60||++nodes[0]>150000||tracks.size()+entities.size()>=200)return;
        if(value instanceof JSONObject){JSONObject object=(JSONObject)value;for(String key:new String[]{"musicResponsiveListItemRenderer","musicTwoRowItemRenderer","musicMultiRowListItemRenderer"}){JSONObject renderer=object.optJSONObject(key);if(renderer!=null){JSONObject entity=entity(renderer),track=entity==null?track(renderer,filter,album,artists):null;if(filter.equals("podcasts")||filter.equals("episodes")){if(entity!=null&&(!entity.optString("type").equals("podcast")||filter.equals("episodes")))entity=null;if(track!=null&&(!track.has("podcast")||filter.equals("podcasts")))track=null;}if(entity!=null&&!section.isEmpty()){try{entity.put("section",section);}catch(Exception ignored){}}if(track!=null&&seen.add("track:"+track.optString("id")))tracks.add(track);else if(entity!=null&&seen.add(entity.optString("type")+":"+entity.optString("id")))entities.add(entity);return;}}
            String shelf=shelfTitle(object);if(!shelf.isEmpty())section=shelf;
            Iterator<String>keys=object.keys();while(keys.hasNext()){String key=keys.next();if(!key.equals("menu")&&!key.equals("header"))collect(object.opt(key),filter,album,artists,tracks,entities,seen,depth+1,nodes,section);}}
        else if(value instanceof JSONArray){JSONArray array=(JSONArray)value;for(int i=0;i<array.length();i++)collect(array.opt(i),filter,album,artists,tracks,entities,seen,depth+1,nodes,section);}
    }
    private static String continuation(Object value,int depth){if(depth>50)return "";if(value instanceof JSONObject){JSONObject object=(JSONObject)value;String token=path(object,"nextContinuationData").optString("continuation");if(token.isEmpty())token=path(object,"continuationCommand").optString("token");if(!token.isEmpty())return token;Iterator<String>keys=object.keys();while(keys.hasNext()){String key=keys.next();if(!key.equals("menu")){String found=continuation(object.opt(key),depth+1);if(!found.isEmpty())return found;}}}else if(value instanceof JSONArray){JSONArray array=(JSONArray)value;for(int i=0;i<array.length();i++){String found=continuation(array.opt(i),depth+1);if(!found.isEmpty())return found;}}return "";}
    private static String normalized(String value){return Normalizer.normalize(value==null?"":value,Normalizer.Form.NFKD).replaceAll("\\p{M}","").toLowerCase(Locale.ROOT).replaceAll("[أإآٱ]","ا").replace('ى','ي').replaceAll("['’]","").replaceAll("[^\\p{L}\\p{N}]+"," ").trim();}
    private static String intentText(String value){String raw=normalized(value),clean=raw.replaceAll("\\b(?:official (?:music )?(?:video|audio)|music video|lyrics?|m v)\\b"," ").replaceAll("\\s+"," ").trim();return clean.isEmpty()?raw:clean;}
    private static Set<String> words(String value){Set<String> output=new LinkedHashSet<>();if(!value.isEmpty())Collections.addAll(output,value.split(" "));return output;}
    private static int score(JSONObject value,String query,String versions){
        JSONObject c=value.optJSONObject("catalog");if(c==null)c=new JSONObject();String title=intentText(value.optString("title"));Set<String> queryWords=words(query),titleWords=words(title),allWords=new LinkedHashSet<>(titleWords),artistWords=new LinkedHashSet<>();
        JSONArray raw=c.optJSONArray("artists");List<String> people=new ArrayList<>();if(raw!=null&&raw.length()>0){for(int i=0;i<raw.length();i++){JSONObject artist=raw.optJSONObject(i);if(artist!=null&&!intentText(artist.optString("name")).isEmpty())people.add(intentText(artist.optString("name")));}}else if(!intentText(value.optString("artist")).isEmpty())people.add(intentText(value.optString("artist")));
        boolean artistMatch=false;for(String name:people){allWords.addAll(words(name));if((" "+query+" ").contains(" "+name+" ")){artistMatch=true;artistWords.addAll(words(name));}}
        Set<String> remaining=new LinkedHashSet<>(queryWords);remaining.removeAll(artistWords);Set<String> intent=remaining.isEmpty()?queryWords:remaining;
        int matched=0;for(String word:queryWords)if(allWords.contains(word))matched++;int score=Math.round(60f*matched/queryWords.size())-(queryWords.size()-matched)*10;
        if(title.equals(query))score+=100;else if(!remaining.isEmpty()&&String.join(" ",remaining).equals(title))score+=85;else if(!intent.isEmpty()){int overlap=0;for(String word:intent)if(titleWords.contains(word))overlap++;score+=Math.round(45f*overlap/intent.size());if(overlap==intent.size())score-=Math.min(18,Math.max(0,titleWords.size()-intent.size())*3);}
        if(artistMatch)score+=25;if(people.contains(query))score+=35;if(c.has("album"))score+=3;if(c.optString("evidence").equals("art-track"))score+=2;
        String version=c.optString("version",version(value.optString("title")));if(!versions.equals("all")&&!version.isEmpty()){boolean mentioned=true;for(String word:words(normalized(version)))if(!queryWords.contains(word))mentioned=false;if(!mentioned)score-=version.matches(".*(slowed|sped|nightcore|reverb|remix|cover|karaoke|edit|mix).*")?14:5;}
        if(!versions.equals("all")&&!COVER_REQUEST.matcher(query).find()&&DECLARED_COVER.matcher(normalized(value.optString("title"))).find())score-=55;return score;
    }
    static void rank(List<JSONObject> items,String query,String versions){String normalized=intentText(query);if(normalized.isEmpty())return;items.sort(Comparator.comparingInt((JSONObject value)->score(value,normalized,versions)).reversed());}
    private static synchronized String keepCursor(String key,String endpoint,String token,JSONObject context){if(token.isEmpty()||token.length()>20000)return null;long now=System.currentTimeMillis();cursors.entrySet().removeIf(e->now-e.getValue().created>900000);while(cursors.size()>=80)cursors.remove(cursors.keySet().iterator().next());String id=UUID.randomUUID().toString();cursors.put(id,new Cursor(key,endpoint,token,context));return id;}
    private static String resolveRegion(String region) {
        if (region != null && region.trim().matches("[A-Za-z]{2}")) return region.trim().toUpperCase(Locale.ROOT);
        return "US";
    }
    private static JSONObject request(String endpoint,JSONObject data,String continuation) throws Exception {
        return request(endpoint, data, continuation, "US");
    }
    private static JSONObject request(String endpoint,JSONObject data,String continuation,String region) throws Exception {
        String gl=resolveRegion(region);
        JSONObject client=PlaybackService.object("clientName","WEB_REMIX","clientVersion",YoutubeParsingHelper.getYoutubeMusicClientVersion(),"hl","en-GB","gl",gl,"platform","DESKTOP","utcOffsetMinutes",0);
        JSONObject body=PlaybackService.object("context",PlaybackService.object("client",client,"request",PlaybackService.object("useSsl",true),"user",PlaybackService.object("lockedSafetyMode",false)));
        if(continuation==null){Iterator<String>keys=data.keys();while(keys.hasNext()){String key=keys.next();body.put(key,data.get(key));}}
        else body.put("continuation",continuation);
        String url="https://music.youtube.com/youtubei/v1/"+endpoint+"?prettyPrint=false";
        if(continuation!=null)url+="&ctoken="+URLEncoder.encode(continuation,"UTF-8")+"&continuation="+URLEncoder.encode(continuation,"UTF-8");
        Map<String,List<String>> headers=new LinkedHashMap<>(YoutubeParsingHelper.getYoutubeMusicHeaders());
        // WEB_REMIX desktop responses retain artist navigation; the extractor's
        // Android-Mobile UA selects a compact byline-only response instead.
        headers.put("User-Agent",java.util.Collections.singletonList("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"));
        String raw=YoutubeParsingHelper.getValidJsonResponseBody(NewPipe.getDownloader().postWithContentTypeJson(url,headers,body.toString().getBytes(StandardCharsets.UTF_8)));
        if(raw.length()>6_000_000)throw new IllegalArgumentException("The music catalogue response is too large.");return new JSONObject(raw);
    }
    static JSONObject parse(JSONObject page,String key,String endpoint,String filter,String query,String versions,JSONObject inherited) throws Exception {
        JSONObject context=NativeQueue.copy(inherited),head=header(page,0);String title=context.optString("title","YouTube Music");JSONArray people=context.optJSONArray("artists");JSONObject album=context.optJSONObject("album");
        if(head!=null){String name=clip(text(head.opt("title")),300);if(!name.isEmpty())title=name;JSONArray own=artists(head);if(context.optString("browseType").equals("artist"))people=new JSONArray().put(PlaybackService.object("id",context.optString("browseId"),"name",title));else if(own.length()>0)people=own;if(context.optString("browseType").equals("album"))album=PlaybackService.object("id",context.optString("browseId"),"title",title,"thumbnail",thumbnail(head,0));}
        context.put("title",title);if(people!=null)context.put("artists",people);if(album!=null)context.put("album",album);
        List<JSONObject> tracks=new ArrayList<>(),entities=new ArrayList<>();collect(page,filter,album,people,tracks,entities,new LinkedHashSet<>(),0,new int[]{0});
        if(context.optString("browseType").equals("podcast"))for(JSONObject track:tracks){JSONObject podcast=track.optJSONObject("podcast");if(podcast!=null&&!podcast.has("show")){podcast.put("show",PlaybackService.object("id",context.optString("browseId"),"title",title));track.put("artist",title);}}
        if(people!=null&&people.length()>0)for(JSONObject entity:entities)if(entity.optString("type").equals("album")&&!entity.has("artist")){entity.put("artist",people.getJSONObject(0).optString("name"));String id=people.getJSONObject(0).optString("id");if(id.matches(ARTIST_ID))entity.put("artistId",id);}
        if(!filter.equals("podcasts")&&!filter.equals("episodes"))tracks.removeIf(track->{
            if(catalogArtistAudio(track))return false;
            // Explicit manual song search may receive an official art-track with
            // an artist name but no artist link in mobile/compact responses.
            JSONObject c=track.optJSONObject("catalog");
            return !(endpoint.equals("search")&&filter.equals("songs")&&c!=null
                    &&c.optString("recordingType").equals("audio")&&c.optString("evidence").equals("art-track")
                    &&!track.optString("artist").isBlank()&&!track.optString("artist").equals("YouTube Music"));
        });
        if(filter.equals("artists"))entities.removeIf(entity->!entity.optString("type").equals("artist"));
        if(filter.equals("songs"))entities.clear();
        rank(tracks,query,versions);rank(entities,query,versions);String next=keepCursor(key,endpoint,continuation(page,0),context);
        JSONObject result=PlaybackService.object("tracks",new JSONArray(tracks),"entities",new JSONArray(entities),"title",title,"source","youtube-music","nextCursor",next==null?JSONObject.NULL:next,"notice",NOTICE);
        String browseType=context.optString("browseType");
        if(head!=null&&(browseType.equals("artist")||browseType.equals("album"))){
            String image=thumbnail(head,0,true);
            JSONObject hero=PlaybackService.object("type",browseType,"title",title,"thumbnail",image.isEmpty()?JSONObject.NULL:image);
            if(browseType.equals("album")){
                List<JSONObject> runs=new ArrayList<>();JSONArray sub=path(head,"subtitle").optJSONArray("runs");if(sub!=null)for(int i=0;i<sub.length();i++){JSONObject run=sub.optJSONObject(i);if(run!=null)runs.add(run);}
                String kind=albumType(runs);if(!kind.isEmpty())hero.put("albumType",kind);
                for(JSONObject run:runs){String value=run.optString("text");if(value.matches("(?:19|20)[0-9]{2}")){hero.put("year",Integer.parseInt(value));break;}}
                if(people!=null&&people.length()>0){hero.put("artist",people.getJSONObject(0).optString("name"));String id=people.getJSONObject(0).optString("id");if(id.matches(ARTIST_ID))hero.put("artistId",id);}
            }
            if(browseType.equals("artist")){String songs=artistSongsPlaylist(page);if(!songs.isEmpty())hero.put("allSongsId",songs);}
            result.put("header",hero);
        }
        if(browseType.equals("album")&&context.optString("browseId").startsWith("MPRE")){String audio=audioPlaylistId(page,0);if(!audio.isEmpty())result.put("audioPlaylistId",audio);}
        return result;
    }
    private static JSONObject execute(String key,String endpoint,JSONObject body,String filter,String query,String versions,String cursor,JSONObject context) throws Exception {
        return execute(key, endpoint, body, filter, query, versions, cursor, context, "US");
    }
    private static JSONObject execute(String key,String endpoint,JSONObject body,String filter,String query,String versions,String cursor,JSONObject context,String region) throws Exception {
        Cursor saved=null;
        synchronized(MusicCatalog.class){if(cursor!=null&&!cursor.isEmpty()){saved=cursors.get(cursor);if(saved==null||!saved.key.equals(key)||System.currentTimeMillis()-saved.created>900000)throw new IllegalArgumentException("This catalogue page expired or belongs to another search. Start again.");}}
        String cacheKey=key+":"+(cursor==null?"":cursor);Cached cached;
        synchronized(MusicCatalog.class){cached=cache.get(cacheKey);if(cached!=null&&System.currentTimeMillis()-cached.created<60000)return NativeQueue.copy(cached.value);}
        CompletableFuture<JSONObject> own=new CompletableFuture<>(),existing=flights.putIfAbsent(cacheKey,own);if(existing!=null)return NativeQueue.copy(existing.get());
        try{JSONObject page=request(saved==null?endpoint:saved.endpoint,body,saved==null?null:saved.token,region);JSONObject result=parse(page,key,endpoint,filter,query,versions,saved==null?context:saved.context);synchronized(MusicCatalog.class){while(cache.size()>=100)cache.remove(cache.keySet().iterator().next());cache.put(cacheKey,new Cached(result));}own.complete(result);return NativeQueue.copy(result);}
        catch(Exception error){IllegalStateException safe=new IllegalStateException("The music catalogue could not load. Try again or search YouTube videos.",error);own.completeExceptionally(safe);throw safe;}finally{flights.remove(cacheKey,own);}
    }
    public static JSONObject search(String q,String type,String cursor,String versions) throws Exception {
        return search(q, type, cursor, versions, "");
    }
    public static JSONObject search(String q,String type,String cursor,String versions,String region) throws Exception {
        if(q==null||q.trim().isEmpty()||q.length()>500)throw new IllegalArgumentException("Enter up to 500 characters to search the music catalogue.");q=q.trim();
        if("top".equals(type))return topResult(q,region);
        if(type==null||!type.matches("songs|artists|albums|podcasts|episodes"))throw new IllegalArgumentException("Choose songs, artists, albums, podcasts or episodes.");if(versions==null||!versions.matches("standard|all"))throw new IllegalArgumentException("Choose standard or all recording versions.");
        String params=type.equals("songs")?"Eg-KAQwIARAAGAAgACgAMABqChAEEAUQAxAKEAk%3D":type.equals("artists")?"Eg-KAQwIABAAGAAgASgAMABqChAEEAUQAxAKEAk%3D":"Eg-KAQwIABAAGAEgACgAMABqChAEEAUQAxAKEAk%3D";
        if(type.equals("podcasts"))params="EgWKAQJQAWoMEA4QChADEAQQCRAF";else if(type.equals("episodes"))params="EgWKAQJIAWoMEA4QChADEAQQCRAF";
        String gl=resolveRegion(region), key="search:"+type+":"+versions+":"+gl+":"+q.toLowerCase(Locale.ROOT);
        return execute(key,"search",PlaybackService.object("query",q,"params",params),type,q,versions,cursor,PlaybackService.object("title",q+" · "+type),gl);
    }
    /**
     * YouTube Music's highlighted "top result" for an unfiltered search. It can be a video
     * (for example a band's cover uploaded as a music video) that the Songs filter never returns.
     * Only a playable music recording is returned; artist and album top results are left to the
     * existing artist card.
     */
    static JSONObject topResult(String q,String region) throws Exception {
        String gl=resolveRegion(region),cacheKey="top:"+gl+":"+q.toLowerCase(Locale.ROOT);
        synchronized(MusicCatalog.class){Cached cached=cache.get(cacheKey);if(cached!=null&&System.currentTimeMillis()-cached.created<60000)return NativeQueue.copy(cached.value);}
        JSONObject result;
        try{result=parseTopResult(request("search",PlaybackService.object("query",q),null,gl));}
        catch(Exception error){throw new IllegalStateException("The music catalogue could not load. Try again or search YouTube videos.",error);}
        synchronized(MusicCatalog.class){while(cache.size()>=100)cache.remove(cache.keySet().iterator().next());cache.put(cacheKey,new Cached(result));}
        return NativeQueue.copy(result);
    }
    static JSONObject parseTopResult(JSONObject page) throws Exception {
        JSONObject result=PlaybackService.object("tracks",new JSONArray(),"entities",new JSONArray(),"source","youtube-music","nextCursor",JSONObject.NULL);
        JSONObject card=findRenderer(page,"musicCardShelfRenderer",0);
        if(card==null)return result;
        JSONObject track=track(card,"top",null,null);
        if(track==null||!track.optString("kind").equals("music"))return result;
        List<JSONObject> runs=new ArrayList<>();addRuns(object(card,"subtitle"),runs);
        String label=runs.isEmpty()?"":runs.get(0).optString("text").trim().toLowerCase(Locale.ROOT);
        JSONObject catalog=track.optJSONObject("catalog");
        String kind=label.matches("song|video")?label:catalog!=null&&catalog.optString("recordingType").equals("video")?"video":"song";
        track.put("topKind",kind);
        result.put("topResult",track);
        return result;
    }
    /**
     * YouTube Music's radio for one song: official audio by the same and related artists, in
     * YouTube Music's own order. Videos and uploads without an artist link are left out.
     */
    public static JSONArray radio(String videoId,String region) throws Exception {
        if(videoId==null||!videoId.matches(VIDEO_ID))throw new IllegalArgumentException("Choose a valid song for related music.");
        String gl=resolveRegion(region),cacheKey="radio:"+gl+":"+videoId;
        // 0.6.59: an empty radio is kept 1 minute, not 10, so trying Next again can find songs.
        synchronized(MusicCatalog.class){Cached cached=cache.get(cacheKey);if(cached!=null){JSONArray held=cached.value.optJSONArray("tracks");if(System.currentTimeMillis()-cached.created<(held==null||held.length()==0?60000:600000))return NativeQueue.copy(cached.value).optJSONArray("tracks");}}
        JSONArray tracks=parseRadio(request("next",PlaybackService.object("videoId",videoId,"playlistId","RDAMVM"+videoId,"isAudioOnly",true),null,gl),videoId);
        synchronized(MusicCatalog.class){while(cache.size()>=100)cache.remove(cache.keySet().iterator().next());cache.put(cacheKey,new Cached(PlaybackService.object("tracks",tracks)));}
        return NativeQueue.copy(PlaybackService.object("tracks",tracks)).optJSONArray("tracks");
    }
    static JSONArray parseRadio(JSONObject page,String seedId){
        List<JSONObject> panels=new ArrayList<>();collectRenderers(page,"playlistPanelVideoRenderer",panels,0);
        JSONArray output=new JSONArray();Set<String> seen=new LinkedHashSet<>();seen.add(seedId);
        for(JSONObject panel:panels){JSONObject item=track(panel,"radio",null,null);if(item!=null&&catalogArtistAudio(item)&&seen.add(item.optString("id")))output.put(item);if(output.length()>=50)break;}
        return output;
    }
    private static void collectRenderers(Object value,String key,List<JSONObject> output,int depth){
        if(depth>30||output.size()>=80)return;
        if(value instanceof JSONObject){JSONObject object=(JSONObject)value;JSONObject found=object.optJSONObject(key);if(found!=null){output.add(found);return;}Iterator<String>keys=object.keys();while(keys.hasNext()){String name=keys.next();if(!name.equals("menu"))collectRenderers(object.opt(name),key,output,depth+1);}}
        else if(value instanceof JSONArray){JSONArray array=(JSONArray)value;for(int i=0;i<array.length();i++)collectRenderers(array.opt(i),key,output,depth+1);}
    }
    /** The playlist behind the artist page's Top songs "Show all" link: every song by the artist. */
    static String artistSongsPlaylist(JSONObject page){
        JSONObject shelf=findRenderer(page,"musicShelfRenderer",0);
        if(shelf==null)return "";
        String id=browseId(object(shelf,"bottomEndpoint"));
        if(!id.matches(PLAYLIST_ID))id=findString(object(shelf,"title"),"browseId",0);
        return id.matches(PLAYLIST_ID)?id:"";
    }
    private static JSONObject findRenderer(Object value,String key,int depth){
        if(depth>12)return null;
        if(value instanceof JSONObject){JSONObject object=(JSONObject)value;if(object.optJSONObject(key)!=null)return object.optJSONObject(key);Iterator<String>keys=object.keys();while(keys.hasNext()){String name=keys.next();if(name.equals("menu")||name.equals("header"))continue;JSONObject found=findRenderer(object.opt(name),key,depth+1);if(found!=null)return found;}}
        else if(value instanceof JSONArray){JSONArray array=(JSONArray)value;for(int i=0;i<array.length();i++){JSONObject found=findRenderer(array.opt(i),key,depth+1);if(found!=null)return found;}}
        return null;
    }
    public static JSONObject browse(String type,String id,String cursor) throws Exception {
        if(type==null||id==null||!type.matches("artist|album|podcast|playlist")||!id.matches(type.equals("artist")?ARTIST_ID:type.equals("podcast")?PODCAST_ID:type.equals("playlist")?PLAYLIST_ID:ALBUM_ID))throw new IllegalArgumentException("Choose a valid music artist, album, playlist or podcast.");
        JSONObject result=execute("browse:"+type+":"+id,"browse",PlaybackService.object("browseId",id.startsWith("OLAK")?"VL"+id:id),type.equals("podcast")?"episodes":"","","all",cursor,PlaybackService.object("title",type.equals("artist")?"Artist":type.equals("podcast")?"Podcast":type.equals("playlist")?"Playlist":"Album","browseType",type,"browseId",id));
        // 0.6.66: since December 2026 YouTube Music lists an album's songs as music videos (MUSIC_VIDEO_TYPE_OMV) on
        // its MPRE page, so none passed the official-audio check and album and single pages showed "Music could not
        // load right now". The album's own audio playlist (OLAK…) still lists the official audio, so its songs are
        // used, under this album's title, cover and artist.
        String audio=result.optString("audioPlaylistId");
        if(type.equals("album")&&id.startsWith("MPRE")&&(cursor==null||cursor.isEmpty())&&result.optJSONArray("tracks")!=null&&result.optJSONArray("tracks").length()==0&&audio.matches(ALBUM_ID)){
            try{JSONObject songs=execute("browse:album-audio:"+audio,"browse",PlaybackService.object("browseId","VL"+audio),"","","all",null,albumAudioContext(id,result));return withAlbumAudio(result,songs);}
            catch(Exception unavailable){android.util.Log.w("BreezeCatalog","Album audio playlist unavailable: "+unavailable.getClass().getSimpleName());}
        }
        return result;
    }
    /** The album page's identity, carried onto the songs read from its audio playlist. */
    static JSONObject albumAudioContext(String albumId,JSONObject albumResult) throws Exception {
        JSONObject header=albumResult.optJSONObject("header");String title=header==null?albumResult.optString("title","Album"):header.optString("title",albumResult.optString("title","Album"));
        JSONObject context=PlaybackService.object("title",title,"browseType","album","browseId",albumId,"album",PlaybackService.object("id",albumId,"title",title,"thumbnail",header==null?"":header.optString("thumbnail","")));
        if(header!=null&&!header.optString("artist").isEmpty())context.put("artists",new JSONArray().put(PlaybackService.object("id",header.optString("artistId"),"name",header.optString("artist"))));
        return context;
    }
    /** The album page (title, cover, artist, other releases) with the songs from its audio playlist. */
    static JSONObject withAlbumAudio(JSONObject albumResult,JSONObject audioResult) throws Exception {
        JSONObject merged=NativeQueue.copy(albumResult);merged.put("tracks",audioResult.optJSONArray("tracks")==null?new JSONArray():audioResult.getJSONArray("tracks"));
        merged.put("nextCursor",JSONObject.NULL);merged.remove("audioPlaylistId");return merged;
    }
    /** The OLAK… audio playlist an album page points its songs at, or "". */
    static String audioPlaylistId(Object value,int depth){
        if(depth>40)return "";
        if(value instanceof JSONObject){JSONObject object=(JSONObject)value;String own=object.optString("playlistId");if(own.startsWith("OLAK5uy_")&&own.matches(ALBUM_ID))return own;
            Iterator<String>keys=object.keys();while(keys.hasNext()){String found=audioPlaylistId(object.opt(keys.next()),depth+1);if(!found.isEmpty())return found;}}
        else if(value instanceof JSONArray){JSONArray array=(JSONArray)value;for(int i=0;i<array.length();i++){String found=audioPlaylistId(array.opt(i),depth+1);if(!found.isEmpty())return found;}}
        return "";
    }

    /** Catalog artist navigation and an audio recording are required; a UC channel ID alone is insufficient. */
    static boolean catalogArtistAudio(JSONObject track) {
        JSONObject metadata=track.optJSONObject("catalog");
        if(metadata==null||!metadata.optString("recordingType").equals("audio")
                ||!metadata.optString("evidence").matches("art-track|catalog-song"))return false;
        JSONArray people=metadata.optJSONArray("artists");
        if(people!=null)for(int i=0;i<people.length();i++){JSONObject person=people.optJSONObject(i);if(person!=null&&person.optString("id").matches(ARTIST_ID))return true;}
        return false;
    }

    private static final Map<String, String[]> GENRE_ALIASES = new LinkedHashMap<>();
    private static final Map<String, String> GENRE_SEARCH_QUERIES = new LinkedHashMap<>();
    private static final Map<String, String[]> GENRE_COUNTRIES = new LinkedHashMap<>();
    private static void regGenre(String id, String query, String[] countries, String... aliases) {
        GENRE_ALIASES.put(id, aliases);
        GENRE_SEARCH_QUERIES.put(id, query);
        if (countries != null && countries.length > 0) GENRE_COUNTRIES.put(id, countries);
    }
    static {
        regGenre("alternative", "indie alternative music", null, "Alternative & Indie", "Alternative", "Indie & Alternative", "Indie and alternative", "Indie");
        regGenre("pop", "pop hits music", null, "Pop");
        regGenre("rock", "rock music", null, "Rock");
        regGenre("jazz", "jazz music", null, "Jazz");
        regGenre("electronic", "electronic dance music", null, "Dance & Electronic", "Electronic", "Dance and electronic", "Electronic & Dance");
        regGenre("classical", "classical music", null, "Classical");
        regGenre("hip-hop", "hip hop rap music", null, "Hip-Hop", "Hip-Hop & Rap", "Hip Hop");
        regGenre("rnb", "rnb soul music", null, "R&B & Soul", "R&B", "R&B / soul", "R&B and soul");
        regGenre("acoustic", "acoustic folk music", null, "Acoustic", "Folk and acoustic", "Folk & acoustic", "Acoustic & Folk");
        regGenre("ambient", "ambient chill music", null, "Ambient");
        regGenre("instrumental", "instrumental music", null, "Instrumental");
        regGenre("metal", "heavy metal rock music", null, "Metal", "Heavy metal");
        regGenre("blues", "blues music", null, "Blues");
        regGenre("country", "country americana music", new String[]{"US"}, "Country and Americana", "Country & Americana", "Country", "Americana");
        regGenre("k-pop", "k-pop korean pop music", new String[]{"KR"}, "K-Pop", "Kpop", "Korean pop");
        regGenre("j-pop", "j-pop japanese music", new String[]{"JP"}, "J-Pop", "Jpop", "Japanese pop", "City pop");
        regGenre("latin", "latin music", new String[]{"MX", "AR", "ES"}, "Latin");
        regGenre("reggae", "reggae caribbean music", null, "Reggae and caribbean", "Reggae & Caribbean", "Reggae", "Dancehall");
        regGenre("african", "afrobeats african music", new String[]{"NG", "ZA"}, "African", "Afrobeats");
        regGenre("arabic", "arabic music", new String[]{"SA", "EG"}, "Arabic");
        regGenre("indian", "bollywood indian music", new String[]{"IN"}, "Bollywood & Indian", "Bollywood and Indian", "Indian", "Bollywood");
        regGenre("gospel", "gospel christian music", null, "Christian & gospel", "Christian & Gospel", "Gospel");
        regGenre("decades", "classic hits decades music", null, "Decades");
        regGenre("soundtracks", "movie soundtrack orchestral music", null, "Soundtracks and musicals", "Soundtracks & Musicals", "Soundtracks");
        regGenre("world", "world fusion global music", null, "World", "World Music", "Around the world", "Global");
        regGenre("samba", "samba pagode brazilian music", new String[]{"BR"}, "Samba & pagode", "Samba e pagode", "Samba", "Pagode");
        regGenre("mpb", "MPB musica popular brasileira", new String[]{"BR"}, "MPB", "Musica popular brasileira");
        regGenre("sertanejo", "sertanejo musica brasileira", new String[]{"BR"}, "Sertanejo");
        regGenre("forro", "forro piseiro musica brasileira", new String[]{"BR"}, "Forró", "Forro", "Piseiro");
        regGenre("brazilian-funk", "funk brasileiro hits", new String[]{"BR"}, "Brazilian funk", "Funk brasileiro");
        regGenre("bossa-nova", "bossa nova brazilian jazz", new String[]{"BR"}, "Bossa nova", "Bossa");
        regGenre("axe", "axe music bahia brazil", new String[]{"BR"}, "Axé", "Axe");
        regGenre("brazilian-pop", "pop brasileiro music", new String[]{"BR"}, "Brazilian pop", "Pop brasileiro");
        regGenre("brazilian-rap", "rap trap brasileiro", new String[]{"BR"}, "Brazilian rap & trap", "Brazilian rap and trap", "Rap brasileiro");
        regGenre("brazilian-rock", "rock nacional brasileiro", new String[]{"BR"}, "Brazilian rock", "Rock brasileiro", "Rock nacional");
        regGenre("regional-mexican", "regional mexican music", new String[]{"MX"}, "Regional Mexican");
        regGenre("reggaeton", "reggaeton urbano music", new String[]{"CO", "MX", "ES"}, "Reggaeton & Urbano", "Reggaeton");
        regGenre("cumbia", "cumbia music", new String[]{"CO", "AR", "MX"}, "Cumbia");
        regGenre("tango", "tango argentino music", new String[]{"AR"}, "Tango");
        regGenre("flamenco", "flamenco spanish music", new String[]{"ES"}, "Flamenco");
        regGenre("amapiano", "amapiano south african music", new String[]{"ZA", "NG"}, "Amapiano");
        regGenre("uk-rap", "uk rap grime music", new String[]{"GB"}, "UK Rap & Grime", "UK Rap", "Grime");
        regGenre("french-pop", "french pop chanson music", new String[]{"FR"}, "French Pop & Chanson", "French pop");
        regGenre("fado", "fado portuguese music", new String[]{"PT"}, "Fado");
    }

    private static String[] genreNames(String id) {
        String[] names = GENRE_ALIASES.get(id);
        if (names == null) throw new IllegalArgumentException("Choose a supported music genre.");
        return names;
    }

    /** Resolve the provider's actual genre category, never a title-keyword search. */
    static JSONObject genreEndpoint(Object value,String id,int depth) {
        return categoryEndpoint(value,genreNames(id),depth);
    }
    private static JSONObject categoryEndpoint(Object value,String[] names,int depth) {
        if(depth>45)return null;
        if(value instanceof JSONObject){JSONObject item=(JSONObject)value;
            JSONObject endpoint=object(object(item,"clickCommand"),"browseEndpoint");
            if(endpoint.optString("browseId").isEmpty())endpoint=object(object(item,"navigationEndpoint"),"browseEndpoint");
            String label=text(item.opt("buttonText"));if(label.isEmpty())label=text(item.opt("title"));
            if(endpoint.optString("browseId").equals("FEmusic_moods_and_genres_category")&&!endpoint.optString("params").isEmpty())
                for(String name:names)if(normalized(name).equals(normalized(label)))return PlaybackService.object("browseId",endpoint.optString("browseId"),"params",endpoint.optString("params"));
            Iterator<String> keys=item.keys();while(keys.hasNext()){String key=keys.next();if(!key.equals("menu")){JSONObject found=categoryEndpoint(item.opt(key),names,depth+1);if(found!=null)return found;}}
        }else if(value instanceof JSONArray){JSONArray items=(JSONArray)value;for(int i=0;i<items.length();i++){JSONObject found=categoryEndpoint(items.opt(i),names,depth+1);if(found!=null)return found;}}
        return null;
    }

    /** Only typed provider playlist cards, with their real title and artwork. */
    static void genrePlaylistEntities(Object value,Map<String,JSONObject> output,boolean featured,String genre,int depth) {
        if(depth>45||output.size()>=12)return;
        if(value instanceof JSONObject){JSONObject item=(JSONObject)value;
            for(String key:new String[]{"musicTwoRowItemRenderer","musicResponsiveListItemRenderer","musicMultiRowListItemRenderer"}){
                JSONObject renderer=item.optJSONObject(key);if(renderer==null)continue;
                JSONObject endpoint=object(renderer,"navigationEndpoint");String id=browseId(endpoint),title=clip(text(titleObject(renderer)),300);
                if(id.isEmpty())id=findString(titleObject(renderer),"browseId",0);
                String type=findString(object(renderer,"navigationEndpoint"),"pageType",0);if(type.isEmpty())type=findString(titleObject(renderer),"pageType",0);
                boolean curator=false;for(JSONObject run:metadataRuns(renderer))if(run.optString("text").equals("YouTube Music"))curator=true;
                if(id.matches(PLAYLIST_ID)&&type.equals("MUSIC_PAGE_TYPE_PLAYLIST")&&!title.isEmpty()
                        &&(!featured||(curator&&genrePlaylistMatches(title,genre)))){
                    String image=thumbnail(object(renderer,"thumbnailRenderer"),0);if(image.isEmpty())image=thumbnail(object(renderer,"thumbnail"),0);
                    output.putIfAbsent(id,PlaybackService.object("id",id,"type","playlist","title",title,"thumbnail",image,"artist","YouTube Music","source","youtube-music","url","https://music.youtube.com/playlist?list="+id.substring(2)));
                }
                return;
            }
            Iterator<String>keys=item.keys();while(keys.hasNext()){String key=keys.next();if(!key.equals("menu")&&!key.equals("header"))genrePlaylistEntities(item.opt(key),output,featured,genre,depth+1);}
        }else if(value instanceof JSONArray){JSONArray items=(JSONArray)value;for(int i=0;i<items.length();i++)genrePlaylistEntities(items.opt(i),output,featured,genre,depth+1);}
    }
    static boolean genrePlaylistMatches(String title,String id) {
        String name=normalized(title);
        switch(id){
            case "alternative":return name.matches(".*\\b(alternative|indie)\\b.*");
            case "electronic":return name.matches(".*\\b(electronic|dance|electronica)\\b.*");
            case "rnb":return name.matches(".*\\b(r b|rnb|soul)\\b.*");
            case "acoustic":return name.matches(".*\\b(acoustic|folk)\\b.*");
            case "instrumental":return name.matches(".*\\binstrumentals?\\b.*");
            default:for(String alias:genreNames(id))if((" "+name+" ").contains(" "+normalized(alias)+" "))return true;return false;
        }
    }
    private static JSONObject genreCategory(JSONObject endpoint, String region) throws Exception {
        String gl=resolveRegion(region), key="genre-category:"+gl+":"+endpoint.optString("params");Cached saved;
        synchronized(MusicCatalog.class){saved=cache.get(key);if(saved!=null&&System.currentTimeMillis()-saved.created<600000)return NativeQueue.copy(saved.value);}
        JSONObject result=request("browse",endpoint,null,gl);synchronized(MusicCatalog.class){while(cache.size()>=100)cache.remove(cache.keySet().iterator().next());cache.put(key,new Cached(result));}return result;
    }

    public static JSONObject genre(String id) throws Exception {
        return genre(id, "");
    }

    public static JSONObject genre(String id, String region) throws Exception {
        String[] names=genreNames(id);String requestedGl=resolveRegion(region),key="genre:"+id+":"+requestedGl;Cached saved;
        synchronized(MusicCatalog.class){saved=cache.get(key);if(saved!=null&&System.currentTimeMillis()-saved.created<600000)return NativeQueue.copy(saved.value);}
        CompletableFuture<JSONObject> own=new CompletableFuture<>(),existing=flights.putIfAbsent(key,own);
        if(existing!=null)return NativeQueue.copy(existing.get());
        try{
            Exception lastFailure=null;
            List<String> regionOrder=new ArrayList<>();
            regionOrder.add(requestedGl);
            String[] genreRegions=GENRE_COUNTRIES.get(id);
            if(genreRegions!=null)for(String c:genreRegions)if(!regionOrder.contains(c))regionOrder.add(c);

            JSONObject chosenIndex=new JSONObject(), category=null, categoryPage=null;
            String usedGl=requestedGl;
            for(String gl:regionOrder){
                JSONObject index;
                String indexKey="genre-index:"+gl;
                synchronized(MusicCatalog.class){saved=cache.get(indexKey);}
                if(saved!=null&&System.currentTimeMillis()-saved.created<3600000)index=NativeQueue.copy(saved.value);
                else{try{index=request("browse",PlaybackService.object("browseId","FEmusic_moods_and_genres"),null,gl);synchronized(MusicCatalog.class){cache.put(indexKey,new Cached(index));}}catch(Exception unavailable){index=new JSONObject();lastFailure=unavailable;}}
                if(gl.equals(requestedGl))chosenIndex=index;
                JSONObject candidate=genreEndpoint(index,id,0);
                if(candidate!=null){category=candidate;usedGl=gl;break;}
            }

            Map<String,JSONObject> playlists=new LinkedHashMap<>();
            if(category!=null)try{categoryPage=genreCategory(category,usedGl);genrePlaylistEntities(categoryPage,playlists,false,id,0);}catch(Exception unavailable){lastFailure=unavailable;}
            if(playlists.isEmpty()&&id.equals("world")){
                // The provider exposes regional genres rather than one World category.
                // Interleave real regional playlists instead of a noisy "world" word search.
                List<List<JSONObject>> regions=new ArrayList<>();
                for(String r:new String[]{"African","Latin","Arabic"}){
                    JSONObject endpoint=categoryEndpoint(chosenIndex,new String[]{r},0);if(endpoint==null)continue;
                    try{Map<String,JSONObject> cards=new LinkedHashMap<>();genrePlaylistEntities(genreCategory(endpoint,requestedGl),cards,false,id,0);if(!cards.isEmpty())regions.add(new ArrayList<>(cards.values()));}catch(Exception unavailable){lastFailure=unavailable;}
                }
                for(int row=0;row<4;row++)for(List<JSONObject> r:regions)if(row<r.size()){JSONObject card=r.get(row);playlists.putIfAbsent(card.optString("id"),card);}
            }
            if(playlists.isEmpty()&&!id.equals("world")){
                try{genrePlaylistEntities(request("search",PlaybackService.object("query",names[0],"params","EgeKAQQoADgBagwQDhAKEAMQBBAJEAU%3D"),null,usedGl),playlists,true,id,0);}catch(Exception unavailable){lastFailure=unavailable;}
            }

            List<List<JSONObject>> batches=new ArrayList<>();
            if(categoryPage!=null){
                try{
                    JSONArray direct=parse(categoryPage,key,"browse","songs","","standard",new JSONObject()).optJSONArray("tracks");
                    List<JSONObject> list=new ArrayList<>();
                    if(direct!=null)for(int i=0;i<direct.length()&&list.size()<16;i++){JSONObject t=direct.optJSONObject(i);if(t!=null&&catalogArtistAudio(t))list.add(t);}
                    if(!list.isEmpty())batches.add(list);
                }catch(Exception ignored){}
            }
            int attempts=0;
            for(String playlist:playlists.keySet()){
                if(attempts++>=4)break;
                try{JSONObject parsed=parse(request("browse",PlaybackService.object("browseId",playlist),null,usedGl),key,"browse","songs","","standard",new JSONObject());
                    JSONArray items=parsed.optJSONArray("tracks");List<JSONObject> list=new ArrayList<>();
                    if(items!=null)for(int i=0;i<items.length()&&list.size()<18;i++){JSONObject track=items.optJSONObject(i);if(track!=null&&catalogArtistAudio(track))list.add(track);}
                    if(!list.isEmpty())batches.add(list);
                }catch(Exception unavailable){lastFailure=unavailable;}
            }
            JSONArray tracks=new JSONArray();Set<String> seen=new LinkedHashSet<>();
            for(int row=0;row<18&&tracks.length()<48;row++){
                for(List<JSONObject> batch:batches){
                    if(tracks.length()>=48)break;
                    if(row<batch.size()){JSONObject t=batch.get(row);if(seen.add(t.optString("id")))tracks.put(t);}
                }
            }
            if(tracks.length()==0&&!id.equals("world")){
                String fallbackQuery=GENRE_SEARCH_QUERIES.getOrDefault(id,names[0]+" music");
                try{
                    JSONObject searched=search(fallbackQuery,"songs","","standard",usedGl);
                    JSONArray items=searched.optJSONArray("tracks");
                    if(items!=null)for(int i=0;i<items.length()&&tracks.length()<30;i++){
                        JSONObject t=items.optJSONObject(i);
                        if(t!=null&&seen.add(t.optString("id")))tracks.put(t);
                    }
                }catch(Exception unavailable){lastFailure=unavailable;}
            }
            if(playlists.isEmpty()&&tracks.length()==0)throw new IllegalStateException("The "+names[0]+" music could not load. Please retry.",lastFailure);
            JSONObject result=PlaybackService.object("tracks",tracks,"entities",new JSONArray(playlists.values()),"title",names[0],"source","youtube-music","nextCursor",JSONObject.NULL,"notice","");
            synchronized(MusicCatalog.class){while(cache.size()>=100)cache.remove(cache.keySet().iterator().next());cache.put(key,new Cached(result));}
            own.complete(result);return NativeQueue.copy(result);
        }catch(Exception error){own.completeExceptionally(error);throw error;}finally{flights.remove(key,own);}
    }

    /** Unauthenticated live search completions for YouTube Music or YouTube (Quran). */
    public static JSONObject suggest(String q, String mode, String region) {
        JSONArray out = new JSONArray();
        if (q == null) return PlaybackService.object("suggestions", out, "source", "local");
        String trimmed = q.trim();
        if (trimmed.isEmpty() || trimmed.length() > 200 || trimmed.matches("(?i)^(?:https?://|www\\.|youtu\\.be/).*")) {
            return PlaybackService.object("suggestions", out, "source", "local");
        }
        String m = mode == null ? "music" : mode;
        String gl = resolveRegion(region);
        String cacheKey = "suggest:" + m + ":" + gl + ":" + trimmed.toLowerCase(Locale.ROOT);
        Cached cached;
        synchronized (MusicCatalog.class) {
            cached = cache.get(cacheKey);
            if (cached != null && System.currentTimeMillis() - cached.created < 60000) return NativeQueue.copy(cached.value);
        }
        Set<String> seen = new LinkedHashSet<>();
        if (!"quran".equals(m)) {
            try {
                JSONObject raw = request("music/get_search_suggestions", PlaybackService.object("input", trimmed), null, gl);
                collectMusicSuggestions(raw, m, out, seen, 0);
            } catch (Exception ignored) { }
        }
        if (out.length() == 0) {
            try {
                collectYoutubeSuggestQueries(trimmed, gl, out, seen);
            } catch (Exception ignored) { }
        }
        JSONObject result = PlaybackService.object("suggestions", out, "source", "quran".equals(m) ? "youtube" : "youtube-music");
        synchronized (MusicCatalog.class) {
            while (cache.size() >= 100) cache.remove(cache.keySet().iterator().next());
            cache.put(cacheKey, new Cached(result));
        }
        return NativeQueue.copy(result);
    }

    private static void collectMusicSuggestions(Object value, String mode, JSONArray out, Set<String> seen, int depth) {
        if (depth > 25 || out.length() >= 10 || value == null) return;
        if (value instanceof JSONObject) {
            JSONObject obj = (JSONObject) value;
            JSONObject sr = obj.optJSONObject("searchSuggestionRenderer");
            if (sr != null) {
                String queryText = clip(text(sr.opt("suggestion")), 200);
                if (!queryText.isEmpty() && seen.add("query:" + normalized(queryText))) {
                    out.put(PlaybackService.object("type", "query", "text", queryText, "source", "youtube-music"));
                }
                return;
            }
            JSONObject row = obj.optJSONObject("musicResponsiveListItemRenderer");
            if (row != null) {
                JSONObject entity = entity(row);
                if (entity != null && (!"podcasts".equals(mode) || "podcast".equals(entity.optString("type")))) {
                    String title = entity.optString("title");
                    String sub = entity.optString("type").equals("artist") ? "Artist" : entity.optString("type").equals("podcast") ? "Podcast" : "Album";
                    if (!title.isEmpty() && seen.add("query:" + normalized(title))) {
                        // 0.6.30: artist/album suggestions keep their id and picture so they open directly.
                        String entityType = entity.optString("type");
                        JSONObject item = PlaybackService.object("type", entityType.equals("podcast") ? "query" : entityType, "text", title, "subtitle", sub, "source", "youtube-music");
                        try {
                            if (!entityType.equals("podcast")) { item.put("id", entity.optString("id")); item.put("thumbnail", entity.optString("thumbnail")); }
                            if (entityType.equals("album") && !entity.optString("artist").isEmpty()) item.put("artist", clip(entity.optString("artist"), 200));
                        } catch (Exception ignored) { }
                        out.put(item);
                    }
                    return;
                }
                JSONObject song = track(row, "songs", null, null);
                if (song != null && !"podcasts".equals(mode)) {
                    String title = song.optString("title");
                    String artist = song.optString("artist");
                    String full = artist.isEmpty() || "YouTube Music".equals(artist) ? title : artist + " " + title;
                    if (!title.isEmpty() && seen.add("query:" + normalized(full))) {
                        out.put(PlaybackService.object("type", "query", "text", full, "display", title, "subtitle", artist, "source", "youtube-music"));
                    }
                }
                return;
            }
            Iterator<String> keys = obj.keys();
            while (keys.hasNext()) collectMusicSuggestions(obj.opt(keys.next()), mode, out, seen, depth + 1);
        } else if (value instanceof JSONArray) {
            JSONArray arr = (JSONArray) value;
            for (int i = 0; i < arr.length(); i++) collectMusicSuggestions(arr.opt(i), mode, out, seen, depth + 1);
        }
    }

    private static void collectYoutubeSuggestQueries(String query, String gl, JSONArray out, Set<String> seen) throws Exception {
        String url = "https://suggestqueries.google.com/complete/search?client=firefox&ds=yt&hl=en&gl="
                + URLEncoder.encode(gl, "UTF-8") + "&q=" + URLEncoder.encode(query, "UTF-8");
        org.schabi.newpipe.extractor.downloader.Response response = NewPipe.getDownloader().get(url);
        if (response == null || response.responseCode() < 200 || response.responseCode() >= 300) return;
        String body = response.responseBody();
        if (body == null) return;
        body = body.trim();
        int start = body.indexOf('[');
        int end = body.lastIndexOf(']');
        if (start < 0 || end <= start) return;
        JSONArray parsed = new JSONArray(body.substring(start, end + 1));
        JSONArray list = parsed.optJSONArray(1);
        if (list == null) return;
        for (int i = 0; i < list.length() && out.length() < 10; i++) {
            String text = clip(list.optString(i), 200);
            if (!text.isEmpty() && seen.add("query:" + normalized(text))) {
                out.put(PlaybackService.object("type", "query", "text", text, "source", "youtube"));
            }
        }
    }
}
