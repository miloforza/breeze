package app.melo.music;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import androidx.annotation.NonNull;
import androidx.work.Worker;
import androidx.work.WorkerParameters;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InterruptedIOException;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.TimeUnit;
import okhttp3.Call;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;
import org.json.JSONObject;

/** Persistent, serial transfer work; extraction and transfer never block the playback executor. */
public final class AudioDownloadWorker extends Worker {
    private static final Map<String, AudioDownloadWorker> running = new ConcurrentHashMap<>();
    private final OkHttpClient http = new OkHttpClient.Builder().connectTimeout(20, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS).followRedirects(true).followSslRedirects(true).build();
    private volatile Call call;
    private volatile long extractionThread;
    private String id, task;

    public AudioDownloadWorker(@NonNull Context context, @NonNull WorkerParameters parameters) { super(context, parameters); }
    static void cancel(String id) {
        AudioDownloadWorker worker = running.get(id);
        if (worker != null) { if (worker.call != null) worker.call.cancel(); ExtractorDownloader.cancelThread(worker.extractionThread); }
    }
    @NonNull @Override public Result doWork() {
        id = getInputData().getString("id"); task = getInputData().getString("task");
        DownloadStore store = DownloadStore.get(getApplicationContext());
        JSONObject item = store.active(id, task);
        if (item == null) return Result.success();
        running.put(id, this);
        try {
            if (!store.networkAllowed()) {
                store.update(id, task, PlaybackService.object("status", "queued", "error", "Waiting for an allowed network."));
                return Result.retry();
            }
            postProgressNotification(getApplicationContext(), id, item, 0, 0);
            store.update(id, task, PlaybackService.object("status", "downloading", "error", ""));
            extractionThread = Thread.currentThread().getId();
            YouTubeRepository.Resolved source = MediaTracks.resolve(item.optJSONObject("track"), item.optString("quality", "high"));
            extractionThread = 0;
            ensureActive(store);
            String itag = Uri.parse(source.url).getQueryParameter("itag");
            boolean podcast = source.track.optString("source").equals("podcast");
            String formatKey = podcast ? source.cacheKey(id,"original") : (itag == null ? "audio" : itag) + ":" + source.bitrate + ":" + source.duration;
            File partial = store.part(id);
            long offset = partial.length();
            String validator = item.optString("validator");
            // A signed URL may change on resume. Never concatenate unverified representations.
            if (!formatKey.equals(item.optString("formatKey")) || validator.isEmpty()) offset = 0;
            if (offset == 0 && partial.exists() && !partial.delete()) throw new IOException("The partial audio could not be replaced.");
            long bytes = offset, total = -1;
            while (total < 0 || bytes < total) {
                ensureActive(store);
                if (!store.networkAllowed()) throw new IOException("Waiting for an allowed network.");
                Request.Builder request = new Request.Builder().url(source.url)
                        .header("User-Agent", "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36")
                        .header("Accept-Encoding", "identity")
                        // Bounded ranges avoid the playback-rate pacing applied to whole-file GETs.
                        .header("Range", "bytes=" + bytes + "-" + (bytes + 1_048_575));
                if (bytes > 0 && !validator.isEmpty()) request.header("If-Range", validator);
                if (!podcast) call = http.newCall(request.build());
                try (Response response = podcast ? PodcastHttp.execute(request.build(),activeCall->call=activeCall) : call.execute()) {
                if (!response.request().url().isHttps()) throw new IOException("The audio source redirected to an insecure connection.");
                if (!podcast && (response.code() == 403 || response.code() == 410)) YouTubeRepository.forget(id, item.optString("quality", "high"));
                if (response.code() == 416) { partial.delete(); throw new IOException("The partial source changed. Retrying from the beginning."); }
                if (response.code() != 200 && response.code() != 206) throw new IOException("The audio source returned " + response.code() + ".");
                ResponseBody body = response.body();
                if (body == null) throw new IOException("The audio source was empty.");
                String type = response.header("Content-Type", "").toLowerCase(java.util.Locale.ROOT);
                if (type.contains("text/") || type.contains("json")) throw new IOException("The source did not return an audio file.");
                long chunkEnd;
                if (response.code() == 206) {
                    long[] range = parseRange(response.header("Content-Range", ""));
                    if (range[0] != bytes || range[1] > bytes + 1_048_575
                            || (total > 0 && total != range[2])) throw new IOException("The source returned a different audio range.");
                    chunkEnd = range[1] + 1; total = range[2];
                } else { bytes = 0; total = body.contentLength(); chunkEnd = total; }
                if (total <= 0) throw new IOException("The source did not report a complete file length. Try another upload.");
                long limit = store.transferLimit(id);
                if (total > limit) throw new IOException("This audio exceeds the " + (limit / 1024 / 1024) + " MB offline file limit.");
                store.reserveCache(id, total > 0 ? total : offset);
                String nextValidator = response.header("ETag", "");
                if (nextValidator.startsWith("W/")) nextValidator = "";
                if (nextValidator.isEmpty()) nextValidator = response.header("Last-Modified", "");
                if (bytes > 0 && !validator.isEmpty() && !nextValidator.isEmpty() && !validator.equals(nextValidator)) {
                    partial.delete(); throw new IOException("The audio source changed. Retrying from the beginning.");
                }
                validator = nextValidator;
                store.update(id, task, PlaybackService.object("bytes", bytes, "totalBytes", total,
                        "qualityLabel", source.qualityLabel, "formatKey", formatKey, "validator", nextValidator));
                long lastUpdate = 0;
                try (InputStream input = body.byteStream(); FileOutputStream output = new FileOutputStream(partial, bytes > 0)) {
                    byte[] buffer = new byte[64 * 1024]; int count;
                    while ((count = input.read(buffer)) != -1) {
                        ensureActive(store);
                        if (bytes + count > limit || bytes + count > chunkEnd) throw new IOException("The source exceeded its declared audio range or file limit.");
                        output.write(buffer, 0, count); bytes += count;
                        long now = System.currentTimeMillis();
                        if (now - lastUpdate >= 1000) {
                            if (!store.networkAllowed()) throw new IOException("Waiting for an allowed network.");
                            store.update(id, task, PlaybackService.object("bytes", bytes, "totalBytes", total));
                            postProgressNotification(getApplicationContext(), id, item, bytes, total); lastUpdate = now;
                        }
                    }
                    output.getFD().sync();
                }
                ensureActive(store);
                if (bytes <= 0 || bytes != chunkEnd) throw new IOException("The transfer ended before the audio range was complete.");
                store.update(id, task, PlaybackService.object("bytes", bytes, "totalBytes", total));
                }
            }
            if (!audioSignature(partial)) { partial.delete(); throw new IOException("The downloaded source is not a supported audio file."); }
            store.complete(id, task, bytes);
            try { ArtworkStore.prefetch(getApplicationContext(), item.optJSONObject("track"), true); } catch (Exception ignored) { }
            return Result.success();
        } catch (Exception error) {
            try {
                if (store.active(id, task) == null || isStopped()) return Result.success();
                String message = error.getMessage() == null ? "The download could not finish." : error.getMessage();
                boolean retry = getRunAttemptCount() < 4 && !(message.contains("file limit") || message.contains("not a supported"));
                store.update(id, task, PlaybackService.object("status", retry ? "queued" : "error", "error", message));
                return retry ? Result.retry() : Result.failure();
            } catch (Exception ignored) { return Result.failure(); }
        } finally {
            running.remove(id, this); extractionThread = 0; call = null;
            clearProgressNotification(getApplicationContext(), id);
        }
    }
    private void ensureActive(DownloadStore store) throws InterruptedIOException {
        if (isStopped() || Thread.currentThread().isInterrupted() || store.active(id, task) == null) {
            throw new InterruptedIOException("The download was paused or removed.");
        }
    }
    static long[] parseRange(String value) throws IOException {
        java.util.regex.Matcher matcher = java.util.regex.Pattern.compile("bytes (\\d+)-(\\d+)/(\\d+)").matcher(value);
        if (!matcher.matches()) throw new IOException("The source returned an invalid audio range.");
        try {
            long start = Long.parseLong(matcher.group(1)), end = Long.parseLong(matcher.group(2)), total = Long.parseLong(matcher.group(3));
            if (start < 0 || end < start || total <= end) throw new IOException("The audio range is inconsistent.");
            return new long[]{start, end, total};
        } catch (NumberFormatException error) { throw new IOException("The audio range is too large.", error); }
    }
    static boolean audioSignature(File file) throws IOException {
        byte[] header = new byte[12];
        try (FileInputStream input = new FileInputStream(file)) { if (input.read(header) < 12) return false; }
        return (header[0] == 0x1a && header[1] == 0x45 && (header[2] & 255) == 0xdf && (header[3] & 255) == 0xa3)
                || new String(header, 0, 3, java.nio.charset.StandardCharsets.US_ASCII).equals("ID3")
                || (header[0] & 255) == 255 && (header[1] & 0xe0) == 0xe0 && (header[1] & 0x06) != 0 && (header[2] & 0xf0) != 0xf0
                || new String(header, 4, 4, java.nio.charset.StandardCharsets.US_ASCII).equals("ftyp")
                || new String(header, 0, 4, java.nio.charset.StandardCharsets.US_ASCII).equals("OggS")
                || new String(header, 0, 4, java.nio.charset.StandardCharsets.US_ASCII).equals("RIFF");
    }
    static int notificationId(String id) {
        return 7000 + Math.abs((id == null ? "" : id).hashCode() % 1000);
    }
    static void postProgressNotification(Context context, String id, JSONObject item, long bytes, long total) {
        if (context == null || item == null) return;
        try {
            NotificationManager notifications = context.getSystemService(NotificationManager.class);
            if (notifications == null) return;
            Context localized = BreezeLanguage.localized(context);
            notifications.createNotificationChannel(new NotificationChannel("breeze-downloads", localized.getString(R.string.offline_downloads), NotificationManager.IMPORTANCE_LOW));
            PendingIntent open = PendingIntent.getActivity(context, 31, new Intent(context, MainActivity.class), PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
            JSONObject track = item.optJSONObject("track");
            String saving = localized.getString(R.string.saving_audio);
            Notification.Builder builder = new Notification.Builder(context, "breeze-downloads")
                    .setSmallIcon(R.drawable.ic_breeze_notification).setContentTitle("Breeze · " + (track == null ? saving : track.optString("title", saving)))
                    .setContentText(total > 0 ? localized.getString(R.string.saving_offline_progress, bytes * 100 / total) : localized.getString(R.string.preparing_offline_audio))
                    .setContentIntent(open).setOnlyAlertOnce(true).setOngoing(true)
                    .setProgress(100, total > 0 ? (int) Math.min(100, bytes * 100 / total) : 0, total <= 0);
            notifications.notify(notificationId(id), builder.build());
        } catch (RuntimeException ignored) { }
    }
    static void clearProgressNotification(Context context, String id) {
        if (context == null) return;
        try {
            NotificationManager notifications = context.getSystemService(NotificationManager.class);
            if (notifications != null) notifications.cancel(notificationId(id));
        } catch (RuntimeException ignored) { }
    }
    @Override public void onStopped() {
        if (call != null) call.cancel();
        ExtractorDownloader.cancelThread(extractionThread);
        try {
            DownloadStore store = DownloadStore.get(getApplicationContext());
            if (id != null && store.active(id, task) != null) store.update(id, task,
                    PlaybackService.object("status", "queued", "error", "Waiting for an allowed network or the download scheduler."));
        } catch (Exception ignored) { }
        super.onStopped();
    }
}
