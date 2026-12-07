package app.melo.music;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.NetworkCapabilities;
import android.util.AtomicFile;
import androidx.work.BackoffPolicy;
import androidx.work.Constraints;
import androidx.work.Data;
import androidx.work.ExistingWorkPolicy;
import androidx.work.NetworkType;
import androidx.work.OneTimeWorkRequest;
import androidx.work.WorkManager;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.TimeUnit;
import org.json.JSONArray;
import org.json.JSONObject;

/** App-private offline library. Only atomically committed, complete files are playable. */
public final class DownloadStore {
    private static DownloadStore instance;
    private final Context context;
    private final File directory;
    private final AtomicFile index;
    private final Map<String, JSONObject> entries = new LinkedHashMap<>();
    private JSONObject settings = PlaybackService.object("wifiOnly", true, "cacheEnabled", true,
            "cacheLimitMb", 512, "downloadQuality", "high", "preparationEnabled", true);

    public static synchronized DownloadStore get(Context context) {
        if (instance == null) instance = new DownloadStore(context.getApplicationContext());
        return instance;
    }
    private DownloadStore(Context value) {
        context = value;
        directory = new File(context.getFilesDir(), "offline-audio");
        directory.mkdirs();
        index = new AtomicFile(new File(directory, "library.json"));
        try {
            JSONObject root = new JSONObject(new String(index.readFully(), StandardCharsets.UTF_8));
            JSONObject savedSettings = root.optJSONObject("settings");
            if (savedSettings != null) configureValues(savedSettings);
            JSONArray saved = root.optJSONArray("items");
            if (saved != null) for (int i = 0; i < saved.length(); i++) {
                JSONObject item = saved.optJSONObject(i);
                if (item == null || !validId(item.optString("id"))) continue;
                if (item.optString("status").equals("downloading")) item.put("status", "queued");
                if (item.optString("status").equals("complete") && !completeFile(item.optString("id"), item)) {
                    item.put("status", "error").put("error", "The offline file is missing. Download it again.");
                }
                entries.put(item.getString("id"), item);
            }
        } catch (Exception ignored) { }
    }
    private static boolean validId(String id) { return MediaTracks.validId(id); }
    static String quality(String value) { return value != null && value.matches("low|medium|high|ultra") ? value : "high"; }
    private static JSONObject copy(JSONObject value) {
        try { return new JSONObject(value.toString()); } catch (Exception error) { return new JSONObject(); }
    }
    private void persist() {
        FileOutputStream stream = null;
        try {
            stream = index.startWrite();
            stream.write(PlaybackService.object("version", 1, "settings", settings,
                    "items", new JSONArray(entries.values())).toString().getBytes(StandardCharsets.UTF_8));
            index.finishWrite(stream);
        } catch (IOException error) {
            if (stream != null) index.failWrite(stream);
            throw new IllegalStateException("The offline library could not be saved. Check free storage.", error);
        }
    }
    private void changed() {
        persist();
        refreshCacheBudget();
        JSONObject event = snapshot();
        try { event.put("type", "downloads"); } catch (Exception ignored) { }
        MainActivity.emitEvent(event);
    }
    public synchronized JSONObject snapshot() {
        JSONArray list = new JSONArray();
        for (JSONObject item : entries.values()) {
            JSONObject publicItem = copy(item);
            publicItem.remove("task"); publicItem.remove("validator"); publicItem.remove("formatKey");
            list.put(publicItem);
        }
        PlaybackCache playback = PlaybackCache.existing();
        return PlaybackService.object("items", list, "settings", copy(settings),
                "streamCacheBytes", playback == null ? 0 : playback.bytes());
    }
    public synchronized void restorePending() {
        // 0.4.0 scheduled a duplicate full transfer for every playing track. Retire only
        // unfinished automatic work; explicit saved downloads and complete recent files survive.
        for (JSONObject item : new ArrayList<>(entries.values())) if (!item.optBoolean("saved")
                && !item.optString("status").equals("complete")) {
            String id = item.optString("id"); cancel(id); entries.remove(id); deleteFiles(id);
        }
        for (JSONObject item : entries.values()) if (item.optString("status").equals("queued")) schedule(item, false);
        prune(); persist(); refreshCacheBudget();
    }
    private void schedule(JSONObject item, boolean replace) {
        String id = item.optString("id");
        Constraints.Builder constraintsBuilder = new Constraints.Builder().setRequiresStorageNotLow(true);
        if (settings.optBoolean("wifiOnly", true)) {
            constraintsBuilder.setRequiredNetworkRequest(new android.net.NetworkRequest.Builder()
                    .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).build(), NetworkType.CONNECTED);
        } else constraintsBuilder.setRequiredNetworkType(NetworkType.CONNECTED);
        Constraints constraints = constraintsBuilder.build();
        OneTimeWorkRequest work = new OneTimeWorkRequest.Builder(AudioDownloadWorker.class)
                .setInputData(new Data.Builder().putString("id", id).putString("task", item.optString("task")).build())
                .setConstraints(constraints).setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
                .addTag("breeze-audio").build();
        WorkManager.getInstance(context).enqueueUniqueWork("breeze-audio-" + id,
                replace ? ExistingWorkPolicy.REPLACE : ExistingWorkPolicy.KEEP, work);
    }
    private void cancel(String id) {
        AudioDownloadWorker.cancel(id);
        WorkManager.getInstance(context).cancelUniqueWork("breeze-audio-" + id);
    }
    private void configureValues(JSONObject values) throws Exception {
        settings.put("wifiOnly", values.optBoolean("wifiOnly", settings.optBoolean("wifiOnly", true)))
                .put("cacheEnabled", values.optBoolean("cacheEnabled", settings.optBoolean("cacheEnabled", true)))
                .put("preparationEnabled", values.optBoolean("preparationEnabled", settings.optBoolean("preparationEnabled", true)))
                .put("cacheLimitMb", Math.max(64, Math.min(4096, values.optInt("cacheLimitMb", settings.optInt("cacheLimitMb", 512)))))
                .put("downloadQuality", quality(values.optString("downloadQuality", settings.optString("downloadQuality", "high"))));
    }
    public synchronized JSONObject command(JSONObject payload) throws Exception {
        String action = payload.optString("action", "list"), id = payload.optString("id");
        switch (action) {
            case "list": return snapshot();
            case "add":
                JSONObject track = payload.optJSONObject("track");
                track = MediaTracks.validate(track);
                add(track, payload.optString("quality", settings.optString("downloadQuality", "high")), true);
                break;
            case "remove":
                // A paused local source is still loaded and can reopen its file on seek/resume.
                if (entries.containsKey(id) && PlaybackService.usesDownload(id)) throw new IllegalStateException("Change tracks before removing this download.");
                // Invalidate a queued cache export even when its entry has not been committed yet.
                PlaybackCache removedCache = PlaybackCache.existing();
                if (validId(id) && removedCache != null) removedCache.epoch++;
                if (entries.containsKey(id)) {
                    cancel(id);
                    // Do not report successful removal while a filesystem still retains the audio.
                    File savedAudio=audio(id),partialAudio=part(id);
                    if(savedAudio.exists()&&!savedAudio.delete()||partialAudio.exists()&&!partialAudio.delete())throw new IOException("The audio could not be removed yet. Try again after playback has stopped.");
                    entries.remove(id);ArtworkStore.unpin(context,id);changed();
                }
                break;
            case "pause":
                JSONObject pausing = entries.get(id);
                if (pausing != null && !pausing.optString("status").equals("complete")) {
                    pausing.put("status", "paused").put("task", UUID.randomUUID().toString());
                    changed(); cancel(id);
                }
                break;
            case "resume":
                JSONObject resume = entries.get(id);
                if (resume != null && !resume.optString("status").equals("complete")) {
                    resume.put("status", "queued").put("error", "").put("task", UUID.randomUUID().toString());
                    changed(); schedule(resume, true);
                }
                break;
            case "configure":
                JSONObject values = payload.optJSONObject("settings");
                if (values != null) configureValues(values);
                PlaybackCache configuredCache = PlaybackCache.existing();
                if (configuredCache != null) configuredCache.epoch++;
                for (JSONObject item : new ArrayList<>(entries.values())) {
                    if (!item.optBoolean("saved") && !settings.optBoolean("cacheEnabled", true)
                            && !item.optString("status").equals("complete")) {
                        cancel(item.optString("id")); entries.remove(item.optString("id")); deleteFiles(item.optString("id"));
                    } else if (item.optString("status").matches("queued|downloading")) {
                        item.put("status", "queued").put("task", UUID.randomUUID().toString());
                        cancel(item.optString("id")); schedule(item, true);
                    }
                }
                prune(); changed(); break;
            case "clearCache":
                PlaybackCache playback = PlaybackCache.existing();
                if (playback != null) playback.clear();
                for (JSONObject item : new ArrayList<>(entries.values())) if (!item.optBoolean("saved")) {
                    id = item.optString("id"); cancel(id); entries.remove(id); deleteFiles(id);
                }
                changed(); break;
            default: throw new IllegalArgumentException("This download action is not available.");
        }
        if (action.equals("configure") || action.equals("clearCache")) PlaybackService.refreshPreparation();
        return snapshot();
    }
    private synchronized void add(JSONObject track, String selectedQuality, boolean saved) throws Exception {
        String id = track.getString("id");
        JSONObject item = entries.get(id);
        // Playing a track must not resume or change an explicitly paused saved download.
        if (!saved && item != null && item.optBoolean("saved")) return;
        if (item != null && item.optString("status").equals("complete") && completeFile(id, item)) {
            if (saved && item.optBoolean("saved")) return;
            if (saved) { item.put("saved", true); ArtworkStore.promoteSaved(context, id); ArtworkStore.prefetchAsync(context, track, true); }
            item.put("lastAccess", System.currentTimeMillis()); changed(); return;
        }
        if (item != null && item.optString("status").matches("queued|downloading")) {
            if (saved) { item.put("saved", true); changed(); }
            return;
        }
        if (item == null) {
            // Prevent metadata growth when offline users browse many unavailable tracks.
            if (entries.size() >= 2000) throw new IllegalStateException("The offline library is full. Remove a download first.");
            item = PlaybackService.object("id", id, "track", copy(track), "bytes", 0, "totalBytes", 0,
                    "qualityLabel", "", "created", System.currentTimeMillis());
            entries.put(id, item);
        }
        String previousQuality = item.optString("quality");
        if (!previousQuality.isEmpty() && !previousQuality.equals(quality(selectedQuality))) {
            deleteFiles(id); item.put("bytes", 0).put("totalBytes", 0).remove("validator");
        }
        item.put("quality", quality(selectedQuality)).put("saved", saved || item.optBoolean("saved"))
                .put("status", "queued").put("error", "").put("lastAccess", System.currentTimeMillis())
                .put("task", UUID.randomUUID().toString());
        changed(); schedule(item, true);
    }
    synchronized boolean cacheEnabled() { return settings.optBoolean("cacheEnabled", true); }
    synchronized boolean cacheAllowed() { return cacheEnabled() && networkAllowed() && directory.getUsableSpace() > 32L * 1024 * 1024; }
    synchronized boolean preparationAllowed() { return settings.optBoolean("preparationEnabled", true) && cacheAllowed(); }
    private long recentFileBytes() {
        long bytes = 0;
        for (JSONObject item : entries.values()) if (!item.optBoolean("saved")) {
            bytes += audio(item.optString("id")).length() + part(item.optString("id")).length();
        }
        return bytes;
    }
    synchronized void refreshCacheBudget() {
        PlaybackCache playback = PlaybackCache.existing();
        if (playback != null) playback.budget(settings.optLong("cacheLimitMb", 512) * 1024 * 1024 - recentFileBytes());
    }
    synchronized void reservePlaybackWindow(long requestedBytes) {
        if (!cacheAllowed()) return;
        long limit = settings.optLong("cacheLimitMb", 512) * 1024 * 1024;
        long window = Math.min(limit, Math.max(8L * 1024 * 1024, requestedBytes));
        long used = recentFileBytes();
        ArrayList<JSONObject> recent = new ArrayList<>();
        for (JSONObject item : entries.values()) if (!item.optBoolean("saved")) recent.add(item);
        recent.sort(Comparator.comparingLong(item -> item.optLong("lastAccess")));
        boolean modified = false;
        for (JSONObject item : recent) {
            if (used + window <= limit) break;
            String id = item.optString("id"); used -= audio(id).length() + part(id).length();
            cancel(id); entries.remove(id); deleteFiles(id); modified = true;
        }
        if (modified) changed(); else refreshCacheBudget();
    }
    synchronized boolean importPlayback(JSONObject track, String selectedQuality, String label, File complete, long bytes) throws Exception {
        PlaybackCache playback = PlaybackCache.existing();
        return importPlayback(track, selectedQuality, label, complete, bytes, playback == null ? -1 : playback.epoch);
    }
    synchronized boolean importPlayback(JSONObject track, String selectedQuality, String label, File complete, long bytes, long expectedEpoch) throws Exception {
        PlaybackCache playback = PlaybackCache.existing();
        if (playback != null && playback.epoch != expectedEpoch) return false;
        String id = track.optString("id");
        if (!cacheEnabled() || !validId(id) || bytes <= 0 || complete.length() != bytes || !AudioDownloadWorker.audioSignature(complete)) return false;
        JSONObject old = entries.get(id);
        // A cache export cannot resume, replace, or overwrite a user's saved transfer.
        if (old != null && old.optBoolean("saved")) return false;
        if (old != null && old.optString("status").equals("complete") && completeFile(id, old)) return true;
        long limit = settings.optLong("cacheLimitMb", 512) * 1024 * 1024;
        if (bytes > limit || directory.getUsableSpace() < 32L * 1024 * 1024) return false;
        JSONObject item = PlaybackService.object("id", id, "track", copy(track), "quality", quality(selectedQuality),
                "qualityLabel", label, "saved", false, "status", "complete", "bytes", bytes, "totalBytes", bytes,
                "created", System.currentTimeMillis(), "lastAccess", System.currentTimeMillis(), "error", "");
        if (old != null) cancel(id);
        File destination = audio(id);
        // Source is a fully synced, signature-checked cache-only export. Same app volume => atomic rename.
        if (!complete.renameTo(destination)) return false;
        entries.put(id, item); part(id).delete();
        prune(); changed(); return entries.containsKey(id);
    }
    File part(String id) { if (!validId(id)) throw new IllegalArgumentException("Invalid track."); return new File(directory, id + ".part"); }
    File audio(String id) { if (!validId(id)) throw new IllegalArgumentException("Invalid track."); return new File(directory, id + ".audio"); }
    private void deleteFiles(String id) { if (validId(id)) { part(id).delete(); audio(id).delete(); } }
    private boolean completeFile(String id, JSONObject item) {
        File file = audio(id);
        return file.isFile() && file.length() > 0 && file.length() == item.optLong("bytes", -1)
                && (item.optLong("totalBytes", 0) <= 0 || file.length() == item.optLong("totalBytes"));
    }
    public synchronized JSONObject local(String id) {
        JSONObject item = entries.get(id);
        if (item == null || !item.optString("status").equals("complete") || !completeFile(id, item)) return null;
        try { item.put("lastAccess", System.currentTimeMillis()); persist(); } catch (Exception ignored) { }
        JSONObject result = copy(item);
        try { result.put("file", audio(id).toURI().toString()); } catch (Exception ignored) { }
        return result;
    }
    synchronized JSONObject active(String id, String task) {
        JSONObject item = entries.get(id);
        return item != null && item.optString("task").equals(task)
                && item.optString("status").matches("queued|downloading") ? copy(item) : null;
    }
    synchronized boolean update(String id, String task, JSONObject changes) throws Exception {
        JSONObject item = entries.get(id);
        if (active(id, task) == null) return false;
        java.util.Iterator<String> keys = changes.keys();
        while (keys.hasNext()) { String key = keys.next(); item.put(key, changes.get(key)); }
        changed(); return true;
    }
    synchronized boolean complete(String id, String task, long bytes) throws Exception {
        JSONObject item = entries.get(id);
        if (active(id, task) == null) return false;
        File from = part(id), to = audio(id);
        if (bytes <= 0 || from.length() != bytes || (to.exists() && !to.delete()) || !from.renameTo(to)) {
            throw new IOException("The completed audio could not be saved. Check free storage.");
        }
        item.put("status", "complete").put("bytes", bytes).put("totalBytes", bytes)
                .put("lastAccess", System.currentTimeMillis()).put("error", "");
        prune(); changed(); return true;
    }
    synchronized long transferLimit(String id) {
        JSONObject item = entries.get(id);
        return item != null && item.optBoolean("saved") ? 2L * 1024 * 1024 * 1024 : settings.optLong("cacheLimitMb", 512) * 1024 * 1024;
    }
    synchronized void reserveCache(String id, long bytes) throws IOException {
        JSONObject current = entries.get(id);
        if (current == null || current.optBoolean("saved")) return;
        long limit = settings.optLong("cacheLimitMb", 512) * 1024 * 1024;
        if (bytes > limit) throw new IOException("The audio exceeds the cache file limit.");
        long used = Math.max(0, bytes);
        ArrayList<JSONObject> others = new ArrayList<>();
        for (JSONObject item : entries.values()) if (!item.optBoolean("saved") && !item.optString("id").equals(id)) {
            String otherId = item.optString("id");
            used += audio(otherId).length() + part(otherId).length(); others.add(item);
        }
        others.sort(Comparator.comparingLong(item -> item.optLong("lastAccess")));
        boolean modified = false;
        for (JSONObject item : others) {
            if (used <= limit) break;
            String otherId = item.optString("id");
            used -= audio(otherId).length() + part(otherId).length();
            cancel(otherId); entries.remove(otherId); deleteFiles(otherId); modified = true;
        }
        if (modified) changed();
    }
    synchronized boolean networkAllowed() {
        ConnectivityManager connectivity = (ConnectivityManager) context.getSystemService(Context.CONNECTIVITY_SERVICE);
        NetworkCapabilities capabilities = connectivity == null ? null : connectivity.getNetworkCapabilities(connectivity.getActiveNetwork());
        return capabilities != null && capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                && (!settings.optBoolean("wifiOnly", true)
                || capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
                || capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET));
    }
    private void prune() {
        long limit = settings.optLong("cacheLimitMb", 512) * 1024 * 1024, total = 0;
        ArrayList<JSONObject> cached = new ArrayList<>();
        for (JSONObject item : entries.values()) if (!item.optBoolean("saved")) {
            total += audio(item.optString("id")).length() + part(item.optString("id")).length();
            cached.add(item);
        }
        cached.sort(Comparator.comparingLong(item -> item.optLong("lastAccess")));
        for (JSONObject item : cached) {
            if (total <= limit) break;
            String id = item.optString("id");
            long size = audio(id).length() + part(id).length();
            cancel(id); entries.remove(id); deleteFiles(id); total -= size;
        }
    }
}
