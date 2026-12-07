package app.melo.music;

import android.net.Uri;
import android.content.Context;
import android.util.AtomicFile;
import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.LinkedHashMap;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import org.json.JSONArray;
import org.json.JSONObject;
import org.schabi.newpipe.extractor.Image;
import org.schabi.newpipe.extractor.InfoItem;
import org.schabi.newpipe.extractor.ListExtractor;
import org.schabi.newpipe.extractor.Page;
import org.schabi.newpipe.extractor.ServiceList;
import org.schabi.newpipe.extractor.playlist.PlaylistExtractor;
import org.schabi.newpipe.extractor.search.SearchExtractor;
import org.schabi.newpipe.extractor.stream.AudioStream;
import org.schabi.newpipe.extractor.stream.StreamExtractor;
import org.schabi.newpipe.extractor.stream.StreamInfoItem;

/** All search and stream extraction happens on the phone, with no desktop server. */
public final class YouTubeRepository {
    private static final Map<String, Resolved> cache = new ConcurrentHashMap<>();
    private static final Object[] resolutionLocks = new Object[32];
    static { for (int i = 0; i < resolutionLocks.length; i++) resolutionLocks[i] = new Object(); }
    private static AtomicFile resolvedIndex;
    static synchronized void initialize(Context context) {
        resolvedIndex = new AtomicFile(new File(context.getCacheDir(), "resolved-audio.json"));
        try {
            JSONArray saved = new JSONArray(new String(resolvedIndex.readFully(), StandardCharsets.UTF_8));
            for (int i = 0; i < saved.length(); i++) {
                JSONObject item = saved.getJSONObject(i);
                Resolved source = new Resolved(item.getString("streamUrl"), item.getLong("duration"), item.getInt("bitrate"),
                        item.getString("qualityLabel"), item.getBoolean("fallback"), item.getJSONObject("track"),
                        item.getLong("created"), item.getLong("expires"));
                if (source.fresh()) cache.put(item.getString("key"), source);
            }
        } catch (Exception ignored) { }
    }
    private static synchronized void persistResolved() {
        cache.entrySet().removeIf(e -> !e.getValue().fresh());
        if (cache.size() > 128) {
            List<String> keys = new ArrayList<>(cache.keySet());
            keys.sort(Comparator.comparingLong(k -> cache.get(k).created));
            for (int i = 0; i < keys.size() - 128; i++) cache.remove(keys.get(i));
        }
        if (resolvedIndex == null) return;
        FileOutputStream output = null;
        try {
            JSONArray saved = new JSONArray();
            for (Map.Entry<String, Resolved> e : cache.entrySet()) saved.put(e.getValue().json()
                    .put("key", e.getKey()).put("created", e.getValue().created).put("expires", e.getValue().expires));
            output = resolvedIndex.startWrite(); output.write(saved.toString().getBytes(StandardCharsets.UTF_8));
            resolvedIndex.finishWrite(output);
        } catch (Exception ignored) { if (output != null) resolvedIndex.failWrite(output); }
    }
    private static final String VIDEO_ID = "[A-Za-z0-9_-]{11}";
    private static final Map<String, SearchCursor> pages = new LinkedHashMap<>();
    private static final class SearchCursor {
        final String query, mode;
        final SearchExtractor extractor;
        final Page page;
        final long created = System.currentTimeMillis();
        SearchCursor(String q, String m, SearchExtractor e, Page p) { query = q; mode = m; extractor = e; page = p; }
    }
    private static String keepPage(String q, String mode, SearchExtractor extractor, Page page) {
        if (!Page.isValid(page)) return null;
        synchronized (pages) {
            pages.entrySet().removeIf(e -> System.currentTimeMillis() - e.getValue().created > 1_800_000);
            while (pages.size() >= 64) pages.remove(pages.keySet().iterator().next());
            String cursor = UUID.randomUUID().toString();
            pages.put(cursor, new SearchCursor(q, mode, extractor, page));
            return cursor;
        }
    }

    public static String canonical(String input) {
        if (input == null) throw new IllegalArgumentException("A YouTube link is required.");
        input = input.trim();
        if (input.matches(VIDEO_ID)) return "https://www.youtube.com/watch?v=" + input;
        if (input.matches("(?i)^(www\\.|m\\.|music\\.)?(youtube\\.com|youtu\\.be)/.*")) input = "https://" + input;
        if (input.startsWith("http://")) input = "https://" + input.substring(7);
        Uri uri = Uri.parse(input);
        String host = uri.getHost();
        if (!"https".equals(uri.getScheme()) || host == null
                || !(host.equals("youtu.be") || host.equals("youtube.com")
                || host.endsWith(".youtube.com"))) {
            throw new IllegalArgumentException("Use an HTTPS YouTube video or playlist link.");
        }
        return uri.toString();
    }

    private static String idFromUrl(String url) {
        Uri uri = Uri.parse(url);
        String id = uri.getQueryParameter("v");
        if (id == null) {
            List<String> parts = uri.getPathSegments();
            if (!parts.isEmpty()) id = parts.get(parts.size() - 1);
        }
        return id != null && id.matches(VIDEO_ID) ? id : url;
    }

    private static String thumbnail(List<Image> images) {
        if (images == null || images.isEmpty()) return "";
        // A modest thumbnail saves data and is sufficient for the compact library.
        return images.get(Math.min(images.size() - 1, 1)).getUrl();
    }

    private static String kind(String title, String artist) {
        String s = (title + " " + artist).toLowerCase(Locale.ROOT);
        if (s.matches("(?s).*(qur.?an|surah|sura |recitation|tilawat|mishary|sudais|القرآن|قرآن|سورة|تلاوة).*")) return "quran";
        if (s.matches("(?s).*(podcast|episode|interview|audiobook|بودكاست).*")) return "podcasts";
        return "music";
    }

    /** 0.6.30: YouTube's auto-generated "Artist - Topic" channels are shown as the artist's own name. */
    static String cleanArtist(String name) {
        return name == null ? "" : name.replaceFirst("(?i)\\s+-\\s+Topic\\s*$", "").trim();
    }

    private static JSONObject item(StreamInfoItem s) throws Exception {
        String artist = cleanArtist(s.getUploaderName());
        return new JSONObject().put("id", idFromUrl(s.getUrl())).put("title", s.getName())
                .put("artist", artist).put("duration", Math.max(0, s.getDuration()))
                .put("thumbnail", thumbnail(s.getThumbnails())).put("url", s.getUrl())
                .put("source", "youtube").put("kind", kind(s.getName(), artist));
    }

    private static JSONObject item(StreamExtractor s) throws Exception {
        return new JSONObject().put("id", s.getId()).put("title", s.getName())
                .put("artist", cleanArtist(s.getUploaderName())).put("duration", Math.max(0, s.getLength()))
                .put("thumbnail", thumbnail(s.getThumbnails())).put("url", s.getUrl())
                .put("source", "youtube").put("kind", kind(s.getName(), s.getUploaderName()));
    }

    public static JSONObject search(String q, String mode) throws Exception {
        return search(q, mode, null);
    }
    static JSONArray related(String id) throws Exception {
        if(!id.matches("[A-Za-z0-9_-]{11}"))throw new IllegalArgumentException("Choose a supported seed recording.");
        StreamExtractor stream=ServiceList.YouTube.getStreamExtractor("https://www.youtube.com/watch?v="+id);stream.fetchPage();JSONArray result=new JSONArray();
        if(stream.getRelatedItems()!=null)for(InfoItem info:stream.getRelatedItems().getItems())if(info instanceof StreamInfoItem&&result.length()<60)result.put(item((StreamInfoItem)info));return result;
    }

    public static JSONObject search(String q, String mode, String cursor) throws Exception {
        if (q == null) throw new IllegalArgumentException("Enter something to search.");
        q = q.trim();
        if (q.isEmpty() || q.length() > 500) throw new IllegalArgumentException("Enter up to 500 characters to search.");
        JSONArray tracks = new JSONArray();
        String nextCursor = null;
        if (q.matches("(?i)^(https?://)?(www\\.|m\\.|music\\.)?(youtube\\.com|youtu\\.be)/.*")) {
            String link = canonical(q);
            if (Uri.parse(link).getQueryParameter("list") != null && Uri.parse(link).getQueryParameter("v") == null) return playlist(link).put("nextCursor", JSONObject.NULL);
            StreamExtractor s = ServiceList.YouTube.getStreamExtractor(link);
            s.fetchPage();
            JSONObject t = item(s);
            if (mode.equals("all") || mode.equals("music") || mode.equals(t.getString("kind"))) tracks.put(t);
        } else {
            String query = q;
            if (mode.equals("quran")) query += " Quran recitation";
            if (mode.equals("podcasts")) query += " podcast";
            SearchExtractor s;
            ListExtractor.InfoItemsPage<InfoItem> page;
            if (cursor != null && !cursor.isEmpty()) {
                SearchCursor saved;
                synchronized (pages) { saved = pages.get(cursor); }
                if (saved == null || !saved.query.equals(q) || !saved.mode.equals(mode)
                        || System.currentTimeMillis() - saved.created > 1_800_000) {
                    throw new IllegalArgumentException("This search expired. Search again to continue.");
                }
                s = saved.extractor;
                synchronized (s) { page = s.getPage(saved.page); }
            } else {
                s = ServiceList.YouTube.getSearchExtractor(query, Collections.singletonList("videos"), "");
                s.fetchPage();
                page = s.getInitialPage();
            }
            for (InfoItem raw : page.getItems()) {
                if (!(raw instanceof StreamInfoItem)) continue;
                JSONObject t = item((StreamInfoItem) raw);
                if (!mode.equals("quran") && !mode.equals("podcasts") || mode.equals(t.getString("kind"))) tracks.put(t);
            }
            nextCursor = keepPage(q, mode, s, page.getNextPage());
        }
        return new JSONObject().put("tracks", tracks).put("query", q).put("source", "youtube")
                .put("nextCursor", nextCursor == null ? JSONObject.NULL : nextCursor)
                .put("notice", "Podcast and Quran filters use titles and creators; classifications can be imperfect.");
    }

    public static JSONObject playlist(String url) throws Exception {
        String link = canonical(url);
        PlaylistExtractor s = ServiceList.YouTube.getPlaylistExtractor(link);
        s.fetchPage();
        JSONArray tracks = new JSONArray();
        ListExtractor.InfoItemsPage<StreamInfoItem> page = s.getInitialPage();
        while (true) {
            for (StreamInfoItem t : page.getItems()) {
                tracks.put(item(t));
                if (tracks.length() >= 500) break;
            }
            if (tracks.length() >= 500 || !page.hasNextPage()) break;
            page = s.getPage(page.getNextPage());
        }
        return new JSONObject().put("title", s.getName()).put("tracks", tracks)
                .put("sourceUrl", link).put("source", "youtube").put("truncated", tracks.length() >= 500);
    }

    public static Resolved resolve(String input, String quality) throws Exception {
        String url = canonical(input);
        String key = url + ":" + quality;
        Resolved cached = cache.get(key);
        if (cached != null && cached.fresh()) return cached;
        Object lock = resolutionLocks[(key.hashCode() & Integer.MAX_VALUE) % resolutionLocks.length];
        synchronized (lock) {
            cached = cache.get(key);
            if (cached != null && cached.fresh()) return cached;
            return extract(url, key, quality);
        }
    }
    private static Resolved extract(String url, String key, String quality) throws Exception {
        StreamExtractor s = ServiceList.YouTube.getStreamExtractor(url);
        s.fetchPage();
        List<AudioStream> streams = new ArrayList<>();
        for (AudioStream a : s.getAudioStreams()) {
            if (a.isUrl() && a.getContent().startsWith("https://")) streams.add(a);
        }
        if (streams.isEmpty()) throw new IllegalStateException("This video has no available direct audio-only stream. Try another upload.");
        // Use the known average bitrate in kbps. Unknown rates cannot satisfy a data cap.
        streams.sort(Comparator.comparingInt(a -> a.getAverageBitrate() > 0 ? a.getAverageBitrate() : Integer.MAX_VALUE));
        int cap = quality.equals("low") ? 64 : quality.equals("medium") ? 96 : quality.equals("high") ? 160 : Integer.MAX_VALUE;
        AudioStream chosen = null;
        for (AudioStream a : streams) if (a.getAverageBitrate() > 0 && a.getAverageBitrate() <= cap) chosen = a;
        boolean fallback = chosen == null;
        if (chosen == null) chosen = streams.get(0);
        String label = quality.substring(0, 1).toUpperCase(Locale.ROOT) + quality.substring(1);
        int bitrate = chosen.getAverageBitrate();
        label += bitrate > 0 ? " · " + bitrate + " kbps" : " · bitrate unavailable";
        if (fallback && !quality.equals("ultra")) label += " · requested cap unavailable; lowest source";
        Resolved result = new Resolved(chosen.getContent(), s.getLength(), bitrate, label, fallback, item(s));
        cache.put(key, result);
        persistResolved();
        return result;
    }

    static void forget(String input, String quality) { cache.remove(canonical(input) + ":" + quality); persistResolved(); }

    public static final class Resolved {
        final String url, qualityLabel;
        final long duration, created, expires;
        final int bitrate;
        final boolean fallback;
        final JSONObject track;
        Resolved(String url, long duration, int bitrate, String label, boolean fallback, JSONObject track) {
            this(url, duration, bitrate, label, fallback, track, System.currentTimeMillis(), expiry(url));
        }
        Resolved(String url, long duration, int bitrate, String label, boolean fallback, JSONObject track, long created, long expires) {
            this.url = url; this.duration = duration; this.bitrate = bitrate;
            qualityLabel = label; this.fallback = fallback; this.track = track;
            this.created = created; this.expires = expires;
        }
        static long expiry(String url) {
            long maximum = System.currentTimeMillis() + 600_000;
            try {
                String expire = Uri.parse(url).getQueryParameter("expire");
                if (expire != null) maximum = Math.min(maximum, Math.multiplyExact(Long.parseLong(expire), 1000L) - 120_000);
            } catch (Exception ignored) { return System.currentTimeMillis(); }
            return maximum;
        }
        boolean fresh() { return System.currentTimeMillis() < expires && created <= System.currentTimeMillis(); }
        String cacheKey(String id, String quality) {
            if (track.optString("source").equals("podcast")) return "podcast:" + MediaTracks.hash(id + ":" + url
                    + ":" + track.optJSONObject("podcast").optLong("byteLength"));
            Uri uri = Uri.parse(url);
            String identity = id + ":" + quality + ":" + uri.getQueryParameter("itag") + ":" + bitrate + ":" + duration
                    + ":" + uri.getQueryParameter("clen") + ":" + uri.getQueryParameter("lmt");
            // Without source revision/length identifiers, do not alias a refreshed signed URL.
            if (uri.getQueryParameter("clen") == null || uri.getQueryParameter("lmt") == null) identity += ":" + url;
            try {
                byte[] digest = java.security.MessageDigest.getInstance("SHA-256").digest(identity.getBytes(StandardCharsets.UTF_8));
                StringBuilder hex = new StringBuilder(); for (byte b : digest) hex.append(String.format(Locale.ROOT, "%02x", b & 255));
                return "audio:" + hex;
            } catch (Exception impossible) { throw new IllegalStateException(impossible); }
        }
        JSONObject json() throws Exception {
            return new JSONObject().put("streamUrl", url).put("duration", Math.max(0, duration))
                    .put("bitrate", bitrate).put("qualityLabel", qualityLabel).put("fallback", fallback).put("track", track);
        }
    }
}
