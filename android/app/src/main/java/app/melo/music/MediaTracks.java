package app.melo.music;

import java.nio.charset.StandardCharsets;
import java.util.Locale;
import org.json.JSONObject;

/** Typed media identity shared by playback, queues and the offline library. */
final class MediaTracks {
    static boolean isPodcastEpisode(JSONObject track) { return track != null && (track.optString("source").equals("podcast") || track.optString("source").equals("youtube") && MusicCatalog.safePodcastMetadata(track.optJSONObject("podcast")) != null); }
    static boolean validId(String id) { return id != null && id.matches("(?:[A-Za-z0-9_-]{11}|pod-[a-f0-9]{32})"); }
    static String hash(String text) {
        try {
            byte[] digest = java.security.MessageDigest.getInstance("SHA-256").digest(text.getBytes(StandardCharsets.UTF_8));
            StringBuilder result = new StringBuilder(); for (byte b : digest) result.append(String.format(Locale.ROOT, "%02x", b & 255));
            return result.toString();
        } catch (Exception impossible) { throw new IllegalStateException(impossible); }
    }
    static JSONObject validate(JSONObject input) {
        if (input == null || !validId(input.optString("id"))) throw new IllegalArgumentException("Choose a supported recording.");
        JSONObject result = NativeQueue.copy(input);
        String source = result.optString("source", "youtube");
        if (source.equals("youtube") && result.optString("id").matches("[A-Za-z0-9_-]{11}")) return result;
        if (!source.equals("podcast") || !result.optString("id").matches("pod-[a-f0-9]{32}")) throw new IllegalArgumentException("This recording type is not supported.");
        JSONObject podcast = result.optJSONObject("podcast");
        if (podcast == null) throw new IllegalArgumentException("This podcast is missing its feed identity.");
        String url = PodcastHttp.canonical(result.optString("mediaUrl", result.optString("url")));
        String feedUrl = PodcastHttp.canonical(podcast.optString("feedUrl"));
        String guid = podcast.optString("guid");
        if (guid.length() > 4096 || !result.optString("id").equals("pod-" + hash(feedUrl + "\n" + (guid.isEmpty() ? url : guid)).substring(0, 32))
                || !podcast.optString("feedId").equals("feed-" + hash(feedUrl).substring(0, 32))) throw new IllegalArgumentException("This podcast has an invalid episode identity.");
        String mime = podcast.optString("mimeType").toLowerCase(Locale.ROOT).split(";", 2)[0].trim();
        String path = okhttp3.HttpUrl.get(url).encodedPath().toLowerCase(Locale.ROOT);
        if (!(mime.matches("audio/(mpeg|mp3|mp4|x-m4a|m4a|ogg|opus|x-ogg)") || mime.equals("application/ogg")
                || (mime.isEmpty() || mime.equals("application/octet-stream")) && path.matches(".*\\.(mp3|m4a|mp4|ogg|oga|opus)$")))
            throw new IllegalArgumentException("This podcast enclosure must be MP3, M4A or Ogg audio.");
        try { result.put("source", "podcast").put("kind", "podcasts").put("url", url).put("mediaUrl", url); }
        catch (Exception impossible) { throw new IllegalStateException(impossible); }
        return result;
    }
    static YouTubeRepository.Resolved resolve(JSONObject track, String quality) throws Exception {
        if (track != null && track.optString("source").equals("podcast")) {
            JSONObject safe = validate(track);
            String mime = safe.getJSONObject("podcast").optString("mimeType").toLowerCase(Locale.ROOT);
            String path=okhttp3.HttpUrl.get(safe.getString("mediaUrl")).encodedPath().toLowerCase(Locale.ROOT);
            String format = mime.contains("ogg") || mime.contains("opus") || path.matches(".*\\.(ogg|oga|opus)$") ? "Ogg" : mime.contains("mp4") || mime.contains("m4a") || path.matches(".*\\.(mp4|m4a)$") ? "M4A" : "MP3";
            return new YouTubeRepository.Resolved(safe.getString("mediaUrl"), Math.max(0, safe.optLong("duration")), 0,
                    "Original podcast audio · " + format, false, safe);
        }
        return YouTubeRepository.resolve(track == null ? "" : track.optString("id"), quality);
    }
    private MediaTracks() { }
}
