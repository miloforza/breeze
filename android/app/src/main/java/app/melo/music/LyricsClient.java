package app.melo.music;

import android.util.LruCache;
import androidx.annotation.Nullable;
import java.io.IOException;
import java.net.URLEncoder;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.nio.charset.StandardCharsets;
import java.util.Locale;
import java.util.concurrent.TimeUnit;
import java.util.regex.Pattern;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;
import org.json.JSONArray;
import org.json.JSONObject;

/** Anonymous LRCLIB lookup with bounded cache and zero idle network calls. */
public final class LyricsClient {
    public interface Fetcher {
        FetchResponse get(String url) throws IOException;
    }

    public static final class FetchResponse {
        public final int code;
        public final String body;

        public FetchResponse(int code, @Nullable String body) {
            this.code = code;
            this.body = body == null ? "" : body;
        }
    }

    private static final String BASE = "https://lrclib.net/api";
    private static final String USER_AGENT = "Breeze/0.6.29 (Android)";
    private static final Pattern BRACKET_NOISE = Pattern.compile(
            "\\s*[\\[(][^\\])]*(official\\s*(?:audio|video|music\\s*video|lyric\\s*video|visualizer)?|lyric(?:s|\\s*video)?|audio|video|visualizer|hd|hq|4k|remaster(?:ed)?(?:\\s+\\d{4})?|explicit|clean|live|mono|stereo)[^\\])]*[\\])]",
            Pattern.CASE_INSENSITIVE);
    private static final Pattern FEAT_NOISE = Pattern.compile(
            "\\s*(?:\\(|\\[)?\\b(?:feat\\.?|ft\\.?)\\s+[^)\\]]+(?:\\)|\\])?",
            Pattern.CASE_INSENSITIVE);
    private static final Pattern ARTIST_TOPIC = Pattern.compile("\\s*-\\s*Topic$", Pattern.CASE_INSENSITIVE);
    private static final Pattern ARTIST_VEVO = Pattern.compile("(?i)VEVO$");

    private static final OkHttpClient HTTP = new OkHttpClient.Builder()
            .connectTimeout(6, TimeUnit.SECONDS)
            .readTimeout(8, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .build();

    private static final LruCache<String, String> CACHE = new LruCache<>(64);

    private static final Fetcher DEFAULT_FETCHER = url -> {
        Request request = new Request.Builder()
                .url(url)
                .header("User-Agent", USER_AGENT)
                .header("Accept", "application/json")
                .build();
        try (Response response = HTTP.newCall(request).execute()) {
            if (!response.request().url().isHttps()) {
                throw new IOException("Lyrics response redirected off HTTPS.");
            }
            ResponseBody body = response.body();
            return new FetchResponse(response.code(), body == null ? "" : body.string());
        }
    };

    private LyricsClient() { }

    public static String cleanTitle(@Nullable String raw) {
        if (raw == null) return "";
        String original = raw.trim();
        if (original.isEmpty()) return "";
        String cleaned = BRACKET_NOISE.matcher(original).replaceAll(" ");
        cleaned = FEAT_NOISE.matcher(cleaned).replaceAll(" ");
        cleaned = cleaned.replaceAll("\\s{2,}", " ").replaceAll("[\\s\\-|–—]+$", "").trim();
        return cleaned.isEmpty() ? original : cleaned;
    }

    public static String cleanArtist(@Nullable String raw) {
        if (raw == null) return "";
        String original = raw.trim();
        if (original.isEmpty()) return "";
        String cleaned = ARTIST_TOPIC.matcher(original).replaceAll("");
        cleaned = ARTIST_VEVO.matcher(cleaned).replaceAll("").replaceAll("\\s{2,}", " ").trim();
        return cleaned.isEmpty() ? original : cleaned;
    }

    /** LRCLIB reuses one timing file across editions; only trust a file close to the playing length. */
    static final double SYNC_DURATION_TOLERANCE_SEC = 8.0;
    static final double SYNC_END_GRACE_SEC = 3.0;
    static final int MAX_ALTERNATIVES = 6;
    private static final Pattern LRC_TAG = Pattern.compile("\\[(\\d{1,3}):(\\d{2})(?:[.:](\\d{1,3}))?\\]");
    private static final Pattern DIACRITICS = Pattern.compile("\\p{M}+");

    static String fold(@Nullable String value) {
        if (value == null) return "";
        String decomposed = java.text.Normalizer.normalize(value, java.text.Normalizer.Form.NFD);
        return DIACRITICS.matcher(decomposed).replaceAll("").toLowerCase(Locale.ROOT).replaceAll("\\s+", " ").trim();
    }

    static double lastSyncedTime(@Nullable String synced) {
        if (synced == null) return 0;
        java.util.regex.Matcher m = LRC_TAG.matcher(synced);
        double last = 0;
        while (m.find()) {
            String frac = m.group(3) == null ? "0" : m.group(3);
            double div = frac.length() == 3 ? 1000.0 : frac.length() == 1 ? 10.0 : 100.0;
            double t = Integer.parseInt(m.group(1)) * 60.0 + Integer.parseInt(m.group(2)) + Integer.parseInt(frac) / div;
            if (t > last) last = t;
        }
        return last;
    }

    static String plainFromSynced(@Nullable String synced) {
        if (synced == null) return "";
        StringBuilder out = new StringBuilder();
        for (String line : synced.split("\\r?\\n")) {
            String text = LRC_TAG.matcher(line).replaceAll("").trim();
            if (text.isEmpty() || text.matches("(?i)^\\[[a-z]+:.*")) continue;
            if (out.length() > 0) out.append('\n');
            out.append(text);
        }
        return out.toString();
    }

    static boolean syncedFitsDuration(@Nullable JSONObject candidate, double durationSec) {
        if (candidate == null || candidate.optString("syncedLyrics", "").isEmpty()) return false;
        if (durationSec <= 0) return true;
        double candDur = candidate.optDouble("duration", 0);
        if (candDur > 0 && Math.abs(candDur - durationSec) > SYNC_DURATION_TOLERANCE_SEC) return false;
        return lastSyncedTime(candidate.optString("syncedLyrics", "")) <= durationSec + SYNC_END_GRACE_SEC;
    }

    @Nullable public static JSONObject parseEntry(@Nullable JSONObject entry) {
        if (entry == null) return null;
        boolean instrumental = entry.optBoolean("instrumental", false);
        String synced = entry.optString("syncedLyrics", "").trim();
        String plain = entry.optString("plainLyrics", "").trim();
        if ("null".equals(synced)) synced = "";
        if ("null".equals(plain)) plain = "";
        if (!instrumental && synced.isEmpty() && plain.isEmpty()) return null;
        JSONObject out = new JSONObject();
        try {
            out.put("found", true);
            out.put("id", entry.optLong("id", 0));
            out.put("instrumental", instrumental);
            out.put("syncedLyrics", synced);
            out.put("plainLyrics", plain);
            out.put("trackName", entry.optString("trackName", ""));
            out.put("artistName", entry.optString("artistName", ""));
            out.put("albumName", entry.optString("albumName", ""));
            out.put("duration", entry.optDouble("duration", 0));
            out.put("source", "lrclib");
        } catch (Exception ignored) { }
        return out;
    }

    private static final class Ranked {
        final JSONObject candidate; final int text; final boolean fits; final int tier; final double diff;
        Ranked(JSONObject candidate, int text, boolean fits, int tier, double diff) {
            this.candidate = candidate; this.text = text; this.fits = fits; this.tier = tier; this.diff = diff;
        }
    }

    private static int textScore(JSONObject candidate, String title, String artist) {
        String lowerTitle = fold(title), lowerArtist = fold(artist);
        String candTitle = fold(candidate.optString("trackName", "")), candArtist = fold(candidate.optString("artistName", ""));
        int score = 0;
        if (!lowerTitle.isEmpty()) {
            if (candTitle.equals(lowerTitle)) score += 35;
            else if (!candTitle.isEmpty() && (candTitle.contains(lowerTitle) || lowerTitle.contains(candTitle))) score += 15;
            else return -1;
        }
        if (!lowerArtist.isEmpty() && !candArtist.isEmpty()) {
            if (candArtist.equals(lowerArtist)) score += 35;
            else if (candArtist.contains(lowerArtist) || lowerArtist.contains(candArtist)) score += 20;
        }
        return score;
    }

    private static double durationDiff(JSONObject candidate, double durationSec) {
        double candDur = candidate.optDouble("duration", 0);
        return durationSec > 0 && candDur > 0 ? Math.abs(candDur - durationSec) : 9999;
    }

    private static List<Ranked> rank(@Nullable JSONArray items, String title, String artist, double durationSec) {
        List<Ranked> out = new ArrayList<>();
        if (items == null) return out;
        for (int i = 0; i < items.length(); i++) {
            JSONObject candidate = parseEntry(items.optJSONObject(i));
            if (candidate == null) continue;
            int text = textScore(candidate, title, artist);
            if (text < 0) continue;
            boolean fits = syncedFitsDuration(candidate, durationSec);
            boolean hasText = !candidate.optString("plainLyrics").isEmpty() || !candidate.optString("syncedLyrics").isEmpty();
            int tier = fits ? 3 : hasText ? 2 : candidate.optBoolean("instrumental") ? 1 : 0;
            out.add(new Ranked(candidate, text, fits, tier, durationDiff(candidate, durationSec)));
        }
        return out;
    }

    /** A synced file that does not fit the recording is shown as plain text instead of wrong timing. */
    private static JSONObject presentable(JSONObject candidate, double durationSec) {
        JSONObject copy;
        try { copy = new JSONObject(candidate.toString()); } catch (Exception e) { copy = candidate; }
        String synced = copy.optString("syncedLyrics", "");
        if (synced.isEmpty() || syncedFitsDuration(copy, durationSec)) return copy;
        try {
            if (copy.optString("plainLyrics", "").isEmpty()) copy.put("plainLyrics", plainFromSynced(synced));
            copy.put("syncedLyrics", "");
            copy.put("syncedMismatch", true);
        } catch (Exception ignored) { }
        return copy;
    }

    @Nullable public static JSONObject pickBestSearchMatch(@Nullable JSONArray items,
            @Nullable String title, @Nullable String artist, double durationSec) {
        List<Ranked> ranked = rank(items, title, artist, durationSec);
        if (ranked.isEmpty()) return null;
        Collections.sort(ranked, (a, b) -> a.tier != b.tier ? b.tier - a.tier
                : a.diff != b.diff ? Double.compare(a.diff, b.diff) : b.text - a.text);
        return presentable(ranked.get(0).candidate, durationSec);
    }

    public static JSONArray alternatives(@Nullable JSONArray items, @Nullable String title,
            @Nullable String artist, double durationSec) {
        List<Ranked> ranked = new ArrayList<>();
        for (Ranked r : rank(items, title, artist, durationSec)) {
            if (!r.candidate.optString("syncedLyrics").isEmpty()) ranked.add(r);
        }
        Collections.sort(ranked, (a, b) -> a.fits != b.fits ? (a.fits ? -1 : 1)
                : a.diff != b.diff ? Double.compare(a.diff, b.diff) : b.text - a.text);
        JSONArray out = new JSONArray();
        Set<String> seen = new HashSet<>();
        for (Ranked r : ranked) {
            String synced = r.candidate.optString("syncedLyrics");
            if (!seen.add(synced)) continue;
            out.put(PlaybackService.object("id", r.candidate.optLong("id", 0),
                    "trackName", r.candidate.optString("trackName"), "artistName", r.candidate.optString("artistName"),
                    "albumName", r.candidate.optString("albumName"), "duration", r.candidate.optDouble("duration", 0),
                    "syncedLyrics", synced, "fits", r.fits));
            if (out.length() >= MAX_ALTERNATIVES) break;
        }
        return out;
    }

    public static JSONObject lookup(@Nullable String title, @Nullable String artist,
            @Nullable String album, double durationSec) {
        return lookup(title, artist, album, durationSec, false, DEFAULT_FETCHER, true);
    }

    public static JSONObject lookup(@Nullable String title, @Nullable String artist,
            @Nullable String album, double durationSec, boolean withAlternatives) {
        return lookup(title, artist, album, durationSec, withAlternatives, DEFAULT_FETCHER, true);
    }

    public static JSONObject lookup(@Nullable String title, @Nullable String artist,
            @Nullable String album, double durationSec, Fetcher fetcher, boolean useCache) {
        return lookup(title, artist, album, durationSec, false, fetcher, useCache);
    }

    public static JSONObject lookup(@Nullable String title, @Nullable String artist,
            @Nullable String album, double durationSec, boolean withAlternatives, Fetcher fetcher, boolean useCache) {
        String track = cleanTitle(title);
        String performer = cleanArtist(artist);
        durationSec = Math.max(0, durationSec);
        if (track.isEmpty()) {
            return notFound();
        }
        String cacheKey = track.toLowerCase(Locale.ROOT) + "|" + performer.toLowerCase(Locale.ROOT)
                + "|" + Math.round(durationSec) + "|" + (withAlternatives ? "alt" : "one");
        if (useCache) {
            String cached = CACHE.get(cacheKey);
            if (cached != null) {
                try { return new JSONObject(cached); } catch (Exception ignored) { }
            }
        }

        try {
            JSONObject direct = null;
            if (!performer.isEmpty()) {
                StringBuilder getUrl = new StringBuilder(BASE)
                        .append("/get?track_name=").append(encode(track))
                        .append("&artist_name=").append(encode(performer));
                if (album != null && !album.trim().isEmpty()) {
                    getUrl.append("&album_name=").append(encode(album.trim()));
                }
                if (durationSec > 1) {
                    getUrl.append("&duration=").append(Math.round(durationSec));
                }
                FetchResponse response = fetcher.get(getUrl.toString());
                if (response.code == 200 && !response.body.isEmpty()) {
                    direct = parseEntry(new JSONObject(response.body));
                }
                // LRCLIB /get matches its declared length within ±2 s; still reject files that run past the recording.
                boolean instrumentalOnly = direct != null && direct.optBoolean("instrumental")
                        && direct.optString("syncedLyrics").isEmpty() && direct.optString("plainLyrics").isEmpty();
                if (direct != null && !withAlternatives && (instrumentalOnly || syncedFitsDuration(direct, durationSec))) {
                    direct.put("durationDiff", durationDiff(direct, durationSec) >= 9999 ? JSONObject.NULL : durationDiff(direct, durationSec));
                    if (useCache) CACHE.put(cacheKey, direct.toString());
                    return direct;
                }
            }

            StringBuilder searchUrl = new StringBuilder(BASE).append("/search?");
            if (!performer.isEmpty()) {
                searchUrl.append("track_name=").append(encode(track))
                        .append("&artist_name=").append(encode(performer));
            } else {
                searchUrl.append("q=").append(encode(track));
            }
            JSONArray pool = new JSONArray();
            if (direct != null) pool.put(direct);
            try {
                FetchResponse search = fetcher.get(searchUrl.toString());
                if (search.code == 200 && !search.body.isEmpty()) {
                    JSONArray items = new JSONArray(search.body);
                    for (int i = 0; i < items.length(); i++) pool.put(items.opt(i));
                }
            } catch (Exception searchFailure) {
                if (direct == null) throw searchFailure;
            }
            JSONObject best = pickBestSearchMatch(pool, track, performer, durationSec);
            if (best != null) {
                double diff = durationDiff(best, durationSec);
                best.put("durationDiff", diff >= 9999 ? JSONObject.NULL : diff);
                if (withAlternatives) best.put("alternatives", alternatives(pool, track, performer, durationSec));
                if (useCache) CACHE.put(cacheKey, best.toString());
                return best;
            }

            JSONObject missing = notFound();
            if (withAlternatives) missing.put("alternatives", new JSONArray());
            if (useCache) CACHE.put(cacheKey, missing.toString());
            return missing;
        } catch (Exception error) {
            return PlaybackService.object(
                    "found", false,
                    "offline", true,
                    "error", "Lyrics could not be loaded right now.",
                    "source", "lrclib");
        }
    }

    private static JSONObject notFound() {
        return PlaybackService.object(
                "found", false,
                "instrumental", false,
                "syncedLyrics", "",
                "plainLyrics", "",
                "source", "lrclib");
    }

    private static String encode(String value) {
        return URLEncoder.encode(value, StandardCharsets.UTF_8);
    }
}
