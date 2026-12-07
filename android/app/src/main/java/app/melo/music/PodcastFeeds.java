package app.melo.music;

import android.content.Context;
import android.util.AtomicFile;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.StringReader;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import okhttp3.Request;
import okhttp3.Response;
import org.json.JSONArray;
import org.json.JSONObject;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserFactory;

/** Bounded, entity-free RSS 2 / Atom import. Cache belongs to the device, subscriptions to the profile. */
final class PodcastFeeds {
    static final int MAX_BYTES = 4_000_000;
    private static PodcastFeeds instance;
    private final AtomicFile file;
    private final Map<String,JSONObject> feeds = new LinkedHashMap<>();
    static synchronized PodcastFeeds get(Context context) {
        if(instance == null) instance = new PodcastFeeds(context.getApplicationContext()); return instance;
    }
    PodcastFeeds(Context context) {
        file = new AtomicFile(new File(context.getFilesDir(),"podcast-feeds.json"));
        try {
            byte[] saved = file.readFully(); if(saved.length > 12 * 1024 * 1024) return;
            JSONArray list = new JSONArray(new String(saved,StandardCharsets.UTF_8));
            for(int i=0;i<list.length() && feeds.size()<60;i++) {
                JSONObject feed = list.getJSONObject(i); String url = PodcastHttp.canonical(feed.getString("url"));
                if(feed.getString("id").equals("feed-"+MediaTracks.hash(url).substring(0,32))) feeds.put(feed.getString("id"),feed);
            }
        } catch(Exception ignored) { }
    }
    private void save() throws Exception {
        byte[] bytes = new JSONArray(feeds.values()).toString().getBytes(StandardCharsets.UTF_8);
        if(bytes.length > 12*1024*1024) throw new IllegalStateException("The podcast cache is full. Remove a feed first.");
        FileOutputStream output = null;
        try { output=file.startWrite();output.write(bytes);file.finishWrite(output); }
        catch(Exception error) { if(output!=null) file.failWrite(output);throw error; }
    }
    synchronized JSONObject command(JSONObject payload) throws Exception {
        String action=payload.optString("action","list"),id=payload.optString("id");
        if(action.equals("list")) { JSONArray list=new JSONArray();for(JSONObject f:feeds.values())list.put(metadata(f));return PlaybackService.object("feeds",list); }
        if(action.equals("get")) { JSONObject feed=feeds.get(id);return PlaybackService.object("feed",feed==null?JSONObject.NULL:NativeQueue.copy(feed)); }
        if(action.equals("remove")) { feeds.remove(id);save();return PlaybackService.object("ok",true); }
        if(!action.equals("import")&&!action.equals("refresh")&&!action.equals("fetch"))throw new IllegalArgumentException("Choose a podcast feed action.");
        JSONObject old=feeds.get(id);
        String url=PodcastHttp.canonical(action.equals("refresh") ? old==null ? payload.optString("url") : old.getString("url") : payload.optString("url"));
        id="feed-"+MediaTracks.hash(url).substring(0,32);old=feeds.get(id);
        if(old==null&&feeds.size()>=60)throw new IllegalStateException("You can keep up to 60 podcast feeds on this device.");
        Request.Builder request=new Request.Builder().url(url).header("User-Agent","Breeze/0.5 podcast feed reader")
                .header("Accept","application/rss+xml, application/atom+xml, application/xml, text/xml");
        if(old!=null) { String etag=old.optString("etag"),modified=old.optString("lastModified");if(!etag.isEmpty())request.header("If-None-Match",etag);if(!modified.isEmpty())request.header("If-Modified-Since",modified); }
        JSONObject next;
        try(Response response=PodcastHttp.execute(request.build())) {
            if(response.code()==304&&old!=null) { next=NativeQueue.copy(old);next.put("updatedAt",System.currentTimeMillis()); }
            else {
                if(!response.isSuccessful()||response.body()==null)throw new IllegalStateException("The podcast feed returned "+response.code()+".");
                String type=response.header("Content-Type","").toLowerCase(Locale.ROOT);
                if(type.contains("text/html")||type.contains("json")||type.startsWith("audio/"))throw new IllegalArgumentException("Use the podcast RSS or Atom feed address.");
                ByteArrayOutputStream bytes=new ByteArrayOutputStream();
                try(InputStream input=response.body().byteStream()) { byte[] buffer=new byte[8192];int n;while((n=input.read(buffer))!=-1) { if(bytes.size()+n>MAX_BYTES)throw new IllegalArgumentException("This podcast feed is larger than 4 MB.");bytes.write(buffer,0,n); } }
                next=parse(new String(bytes.toByteArray(),StandardCharsets.UTF_8),url);
                next.put("etag",clean(response.header("ETag",""),400)).put("lastModified",clean(response.header("Last-Modified",""),128));
            }
        }
        feeds.put(id,next);save();return PlaybackService.object("feed",NativeQueue.copy(next));
    }
    static JSONObject metadata(JSONObject feed) {
        JSONObject result=NativeQueue.copy(feed);result.remove("episodes");try{result.put("metadataCached",true);}catch(Exception ignored){}return result;
    }
    static String clean(String value,int max) {
        if(value==null)return "";String s=value.replaceAll("<[^>]*>"," ").replaceAll("[\\x00-\\x08\\x0b\\x0c\\x0e-\\x1f\\x7f]","").replaceAll("\\s+"," ").trim();
        return s.substring(0,Math.min(max,s.length()));
    }
    private static final class Node {
        final String name,ns; final Map<String,String> attrs=new LinkedHashMap<>(); final List<Node> children=new ArrayList<>(); final StringBuilder content=new StringBuilder();
        Node(XmlPullParser p){name=p.getName().toLowerCase(Locale.ROOT);ns=p.getNamespace()==null?"":p.getNamespace();for(int i=0;i<p.getAttributeCount();i++)attrs.put(p.getAttributeName(i).toLowerCase(Locale.ROOT),p.getAttributeValue(i));}
        Node child(String name){for(Node n:children)if(n.name.equals(name))return n;return null;}
        String value(){StringBuilder s=new StringBuilder(content);for(Node n:children)s.append(' ').append(n.value());return s.toString().trim();}
        String text(String name){Node n=child(name);return n==null?"":n.value();}
    }
    private static String image(Node node) {
        for(Node n:node.children)if(n.name.equals("image")||n.name.equals("thumbnail")) { String s=n.attrs.getOrDefault("href",n.attrs.getOrDefault("url",n.text("url")));if(!s.isEmpty())return https(s); }
        return https(node.text("logo").isEmpty()?node.text("icon"):node.text("logo"));
    }
    private static String https(String url){try{return PodcastHttp.canonical(url);}catch(Exception ignored){return "";}}
    private static long duration(String value) {
        try{String[] parts=value.trim().split(":");long n=0;for(String p:parts)n=Math.addExact(Math.multiplyExact(n,60),Long.parseLong(p));return n>=0&&n<=7*86400?n:0;}catch(Exception ignored){return 0;}
    }
    static String date(String value) {
        if(value==null||value.trim().isEmpty())return "";
        try{return Instant.parse(value.trim()).toString();}catch(Exception ignored){}
        try{return java.time.OffsetDateTime.parse(value.trim()).toInstant().toString();}catch(Exception ignored){}
        try{return ZonedDateTime.parse(value.trim(),DateTimeFormatter.RFC_1123_DATE_TIME).toInstant().toString();}catch(Exception ignored){}
        for(String pattern:new String[]{"EEE, dd MMM yyyy HH:mm:ss Z","dd MMM yyyy HH:mm:ss Z","EEE, dd MMM yyyy HH:mm Z"})try{java.text.SimpleDateFormat f=new java.text.SimpleDateFormat(pattern,Locale.US);f.setLenient(false);return f.parse(value.trim()).toInstant().toString();}catch(Exception ignored){}
        return "";
    }
    static JSONObject parse(String xml,String inputUrl) throws Exception {
        String url=PodcastHttp.canonical(inputUrl);
        if(xml.getBytes(StandardCharsets.UTF_8).length>MAX_BYTES||java.util.regex.Pattern.compile("<!\\s*(DOCTYPE|ENTITY)",java.util.regex.Pattern.CASE_INSENSITIVE).matcher(xml).find())throw new IllegalArgumentException("Podcast feeds cannot contain document types or external entities.");
        XmlPullParserFactory factory=XmlPullParserFactory.newInstance();factory.setNamespaceAware(true);XmlPullParser parser=factory.newPullParser();
        parser.setInput(new StringReader(xml));ArrayDeque<Node> stack=new ArrayDeque<>();Node root=null;int count=0;
        for(int event=parser.getEventType();event!=XmlPullParser.END_DOCUMENT;event=parser.next()) {
            if(event==XmlPullParser.START_TAG) { if(++count>30000||stack.size()>=32)throw new IllegalArgumentException("This podcast feed is too complex.");Node n=new Node(parser);if(stack.isEmpty()){if(root!=null)throw new IllegalArgumentException("Invalid podcast XML.");root=n;}else stack.peek().children.add(n);stack.push(n); }
            else if(event==XmlPullParser.TEXT||event==XmlPullParser.CDSECT||event==XmlPullParser.ENTITY_REF) { if(!stack.isEmpty()&&parser.getText()!=null)stack.peek().content.append(parser.getText()); }
            else if(event==XmlPullParser.END_TAG)stack.pop();
        }
        if(root==null)throw new IllegalArgumentException("This feed is empty.");
        boolean atom=root.name.equals("feed");Node channel=atom?root:root.name.equals("rss")?root.child("channel"):null;
        if(channel==null)throw new IllegalArgumentException("Use a podcast RSS 2 or Atom feed.");
        String title=clean(channel.text("title"),300),author=clean(channel.text("author"),200),description=clean(channel.text(atom?"subtitle":"description"),1000),art=image(channel);
        if(author.isEmpty())author=clean(channel.text("managingeditor"),200);if(title.isEmpty())title="Podcast";
        String feedId="feed-"+MediaTracks.hash(url).substring(0,32);JSONArray episodes=new JSONArray();java.util.Set<String> seen=new java.util.HashSet<>();
        for(Node item:channel.children) {
            if(!(item.name.equals(atom?"entry":"item")))continue;if(episodes.length()>=200)break;
            Node enclosure=null;
            for(Node n:item.children)if(n.name.equals("enclosure")||n.name.equals("link")&&n.attrs.getOrDefault("rel","").equals("enclosure")){enclosure=n;break;}
            if(enclosure==null)continue;
            String media=https(enclosure.attrs.getOrDefault(atom?"href":"url",""));if(media.isEmpty())continue;
            String guid=clean(item.text(atom?"id":"guid"),1000),id="pod-"+MediaTracks.hash(url+"\n"+(guid.isEmpty()?media:guid)).substring(0,32);if(!seen.add(id))continue;
            String episodeTitle=clean(item.text("title"),500);if(episodeTitle.isEmpty())episodeTitle="Podcast episode";
            String episodeAuthor=clean(item.text("author"),200);if(episodeAuthor.isEmpty())episodeAuthor=author.isEmpty()?title:author;
            String summary=item.text("description");if(summary.isEmpty())summary=item.text("summary");if(summary.isEmpty())summary=item.text("content");
            String published=item.text(atom?"published":"pubdate");if(published.isEmpty())published=item.text("updated");
            long length=0;try{length=Long.parseLong(enclosure.attrs.getOrDefault("length","0"));}catch(Exception ignored){}
            JSONObject podcast=PlaybackService.object("feedId",feedId,"feedUrl",url,"feedTitle",title,"guid",guid,"publishedAt",date(published),"description",clean(summary,1000),"mimeType",clean(enclosure.attrs.getOrDefault("type",""),100),"byteLength",Math.max(0,length));
            String itemArt=image(item);JSONObject track=PlaybackService.object("source","podcast","id",id,"kind","podcasts","title",episodeTitle,"artist",episodeAuthor,"duration",duration(item.text("duration")),"thumbnail",itemArt.isEmpty()?art:itemArt,"url",media,"mediaUrl",media,"podcast",podcast);
            try{episodes.put(MediaTracks.validate(track));}catch(IllegalArgumentException unsupported){}
        }
        if(episodes.length()==0)throw new IllegalArgumentException("This feed has no supported HTTPS MP3, M4A or Ogg audio episodes.");
        return PlaybackService.object("id",feedId,"url",url,"title",title,"author",author,"description",description,"image",art,"episodes",episodes,"etag","","lastModified","","updatedAt",System.currentTimeMillis(),"episodeCount",episodes.length());
    }
}
