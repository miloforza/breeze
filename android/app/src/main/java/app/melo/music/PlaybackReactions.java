package app.melo.music;

import android.content.Context;
import android.util.AtomicFile;
import android.util.Log;
import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.Map;
import org.json.JSONArray;
import org.json.JSONObject;

/** Persistent track reactions synced two-way between native lock-screen controls and WebView. */
final class PlaybackReactions {
    private static PlaybackReactions instance;
    private final AtomicFile file;
    private final Map<String, String> reactions = new LinkedHashMap<>();
    private final Map<String, String> pendingForWeb = new LinkedHashMap<>();

    static synchronized PlaybackReactions get(Context context) {
        if (instance == null) instance = new PlaybackReactions(context.getApplicationContext());
        return instance;
    }

    private PlaybackReactions(Context context) {
        file = new AtomicFile(new File(context.getFilesDir(), "playback-reactions.json"));
        read();
    }

    private void read() {
        try {
            byte[] bytes = file.readFully();
            if (bytes.length > 2_000_000) return;
            JSONObject root = new JSONObject(new String(bytes, StandardCharsets.UTF_8));
            readMap(root.optJSONObject("reactions"), reactions, false);
            readMap(root.optJSONObject("pendingForWeb"), pendingForWeb, true);
        } catch (Exception ignored) { }
    }

    private static boolean validReactionId(String id) {
        return id != null && (MediaTracks.validId(id) || id.matches("first-light|slow-orbit|afterglow"));
    }

    private static void readMap(JSONObject source, Map<String, String> target, boolean allowEmpty) {
        if (source == null) return;
        Iterator<String> keys = source.keys();
        while (keys.hasNext()) {
            String key = keys.next();
            String val = source.optString(key);
            if (validReactionId(key) && ("like".equals(val) || "dislike".equals(val) || (allowEmpty && "".equals(val)))) {
                target.put(key, val);
            }
        }
    }

    private void write() {
        FileOutputStream out = null;
        try {
            JSONObject root = new JSONObject();
            root.put("version", 1);
            root.put("reactions", toJson(reactions));
            root.put("pendingForWeb", toJson(pendingForWeb));
            out = file.startWrite();
            out.write(root.toString().getBytes(StandardCharsets.UTF_8));
            file.finishWrite(out);
        } catch (Exception error) {
            if (out != null) file.failWrite(out);
            Log.w("BreezePlayback", "Could not persist playback reactions", error);
        }
    }

    private static JSONObject toJson(Map<String, String> map) {
        JSONObject obj = new JSONObject();
        try {
            for (Map.Entry<String, String> e : map.entrySet()) obj.put(e.getKey(), e.getValue());
        } catch (Exception ignored) { }
        return obj;
    }

    synchronized String get(String trackId) {
        if (trackId == null || trackId.isEmpty()) return "";
        String value = reactions.get(trackId);
        return value == null ? "" : value;
    }

    synchronized boolean isLiked(String trackId) {
        return "like".equals(get(trackId));
    }

    synchronized boolean isDisliked(String trackId) {
        return "dislike".equals(get(trackId));
    }

    synchronized String toggleLike(String trackId) {
        if (!validReactionId(trackId)) return "";
        String next = isLiked(trackId) ? "" : "like";
        applyNativeChange(trackId, next);
        return next;
    }

    synchronized String markDislike(String trackId) {
        if (!validReactionId(trackId)) return "";
        applyNativeChange(trackId, "dislike");
        return "dislike";
    }

    private void applyNativeChange(String trackId, String value) {
        if (value.isEmpty()) reactions.remove(trackId);
        else reactions.put(trackId, value);
        pendingForWeb.put(trackId, value);
        write();
    }

    synchronized void setFromWeb(String trackId, String value) {
        if (!validReactionId(trackId)) return;
        String clean = "like".equals(value) || "dislike".equals(value) ? value : "";
        if (clean.isEmpty()) reactions.remove(trackId);
        else reactions.put(trackId, clean);
        pendingForWeb.remove(trackId);
        write();
    }

    synchronized void syncFromWeb(JSONObject webReactions) {
        if (webReactions == null) return;
        Map<String, String> next = new LinkedHashMap<>();
        Iterator<String> keys = webReactions.keys();
        while (keys.hasNext()) {
            String id = keys.next();
            String val = webReactions.optString(id);
            if (validReactionId(id) && ("like".equals(val) || "dislike".equals(val))) {
                next.put(id, val);
            }
        }
        // Native changes awaiting WebView acknowledgment take precedence over older localStorage state.
        for (Map.Entry<String, String> pending : pendingForWeb.entrySet()) {
            if (pending.getValue().isEmpty()) next.remove(pending.getKey());
            else next.put(pending.getKey(), pending.getValue());
        }
        reactions.clear();
        reactions.putAll(next);
        write();
    }

    synchronized void acknowledgePending(JSONArray ids) {
        if (ids == null || ids.length() == 0) return;
        boolean changed = false;
        for (int i = 0; i < ids.length(); i++) {
            String id = ids.optString(i);
            if (pendingForWeb.remove(id) != null) changed = true;
        }
        if (changed) write();
    }

    synchronized JSONObject pendingSnapshot() {
        return toJson(pendingForWeb);
    }

    synchronized JSONArray dislikedIds() {
        JSONArray out = new JSONArray();
        for (Map.Entry<String, String> e : reactions.entrySet()) {
            if ("dislike".equals(e.getValue())) out.put(e.getKey());
        }
        return out;
    }
}
