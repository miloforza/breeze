package app.melo.music;

import static org.junit.Assert.*;
import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.SystemClock;
import android.util.Log;
import androidx.media3.common.MediaItem;
import androidx.media3.common.Player;
import androidx.media3.datasource.ByteArrayDataSource;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.TransferListener;
import androidx.media3.datasource.cache.CacheWriter;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.analytics.AnalyticsListener;
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory;
import androidx.test.platform.app.InstrumentationRegistry;
import java.io.IOException;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;
import org.json.JSONObject;
import org.junit.Test;
import org.schabi.newpipe.extractor.NewPipe;
import org.schabi.newpipe.extractor.downloader.Downloader;
import org.schabi.newpipe.extractor.downloader.Request;
import org.schabi.newpipe.extractor.downloader.Response;

/** Controlled bytes, real Media3 decoder and service. Lives only in the separate test APK. */
public final class PlaybackPerformanceIntegrationTest {
    private final Instrumentation instrumentation = InstrumentationRegistry.getInstrumentation();
    private final Context context = instrumentation.getTargetContext();
    private void until(String message, java.util.function.BooleanSupplier condition) {
        for (int i = 0; i < 240; i++) { if (condition.getAsBoolean()) return; SystemClock.sleep(100); }
        fail(message);
    }
    @Test public void boundedPreparationIsReusedByRealDecoderAndOnlyCompleteAudioIsExported() throws Exception {
        Activity activity = instrumentation.startActivitySync(new Intent(context, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        instrumentation.runOnMainSync(() -> {
            try {
                java.lang.reflect.Field field = MainActivity.class.getDeclaredField("web"); field.setAccessible(true);
                android.webkit.WebView web = (android.webkit.WebView) field.get(activity);
                web.stopLoading(); web.getSettings().setJavaScriptEnabled(false);
            } catch (Exception failure) { throw new RuntimeException(failure); }
        });
        AtomicReference<PlaybackService> service = new AtomicReference<>();
        until("Native service did not start", () -> { instrumentation.runOnMainSync(() -> service.set(PlaybackService.instance)); return service.get() != null; });
        instrumentation.runOnMainSync(() -> service.get().stopPlayback());
        DownloadStore store = DownloadStore.get(context);
        JSONObject previousSettings = store.snapshot().getJSONObject("settings");
        store.command(PlaybackService.object("action", "configure", "settings", PlaybackService.object(
                "wifiOnly", false, "cacheEnabled", true, "preparationEnabled", true, "cacheLimitMb", 64)));
        assertTrue("Emulator must have an internet-capable network for optional preparation policy", store.preparationAllowed());
        PlaybackCache cache = PlaybackCache.get(context);
        String id = "cacheqa0001";
        store.command(PlaybackService.object("action", "remove", "id", id));
        byte[] audio;
        try (java.io.InputStream input = context.getAssets().open("audio/first-light.wav")) { audio = input.readAllBytes(); }
        JSONObject track = PlaybackService.object("id", id, "title", "Controlled cache decoder QA", "artist", "Breeze QA", "source", "youtube", "kind", "music", "duration", 18);
        YouTubeRepository.Resolved resolved = new YouTubeRepository.Resolved("https://fixture.breeze.invalid/audio?itag=qa&clen=" + audio.length + "&lmt=1", 18, 128, "High · fixture PCM", false, track);
        String key = resolved.cacheKey(id, "high");
        cache.cache.removeResource(key);
        Downloader previousDownloader = NewPipe.getDownloader();
        AtomicInteger extractorRequests = new AtomicInteger();
        AtomicLong upstreamBytes = new AtomicLong();
        AtomicInteger upstreamOpens = new AtomicInteger();
        DataSource.Factory counted = () -> new DataSource() {
            final ByteArrayDataSource source = new ByteArrayDataSource(audio);
            public void addTransferListener(TransferListener listener) { source.addTransferListener(listener); }
            public long open(DataSpec spec) throws IOException { upstreamOpens.incrementAndGet(); return source.open(spec); }
            public int read(byte[] buffer, int offset, int length) throws IOException {
                int read = source.read(buffer, offset, Math.min(length, 32 * 1024));
                if (read > 0) { upstreamBytes.addAndGet(read); SystemClock.sleep(Math.max(1, read * 120 / (32 * 1024))); }
                return read;
            }
            public Uri getUri() { return source.getUri(); }
            public void close() { source.close(); }
        };
        try {
            long uncachedFirstAudio = decode(counted, resolved.url, null);
            upstreamBytes.set(0); upstreamOpens.set(0);
            CacheWriter preparation = cache.prepare(resolved, id, "high", counted);
            preparation.cache();
            assertEquals("Preparation must transfer at most its initial byte range", PlaybackCache.PREPARE_BYTES, upstreamBytes.get());
            assertEquals(PlaybackCache.PREPARE_BYTES, cache.cache.getCachedBytes(key, 0, audio.length));
            cache.exportComplete(key, resolved, "high"); SystemClock.sleep(500);
            assertNull("A prepared prefix must never be offered as offline audio", store.local(id));
            long preparedFirstAudio = decode(cache.factory(counted, true), resolved.url, key);
            until("Playback did not populate the complete resource", () -> cache.cache.isCached(key, 0, audio.length));
            assertEquals("Prepared bytes were downloaded a second time during playback", audio.length, upstreamBytes.get());
            assertEquals("Playback and prefix preparation must have exactly two disjoint opens", 2, upstreamOpens.get());
            long staleEpoch = cache.epoch;
            java.io.File staleExport = new java.io.File(context.getCacheDir(), "stale-export.stream-tmp");
            java.nio.file.Files.write(staleExport.toPath(), audio);
            store.command(PlaybackService.object("action", "remove", "id", id));
            assertFalse("Remove allowed an already queued cache export to recreate the track",
                    store.importPlayback(track, "high", "High", staleExport, audio.length, staleEpoch));
            assertNull(store.local(id)); staleExport.delete();
            NewPipe.init(new Downloader() {
                public Response execute(Request request) throws IOException { extractorRequests.incrementAndGet(); throw new IOException("Extractor intentionally blocked during replay."); }
            });
            java.lang.reflect.Field field = YouTubeRepository.class.getDeclaredField("cache"); field.setAccessible(true);
            @SuppressWarnings("unchecked") Map<String, YouTubeRepository.Resolved> sources = (Map<String, YouTubeRepository.Resolved>) field.get(null);
            sources.put(YouTubeRepository.canonical(id) + ":high", resolved);
            JSONObject cachedPlayback = play(service.get(), track);
            assertEquals("cached-stream", cachedPlayback.getJSONObject("startup").getString("source"));
            assertEquals(audio.length, cachedPlayback.getJSONObject("startup").getLong("cachedBytesAtStart"));
            instrumentation.runOnMainSync(() -> service.get().stopPlayback());
            until("Complete stream was not exported into the offline library", () -> store.local(id) != null);
            JSONObject local = store.local(id);
            assertEquals(audio.length, local.getLong("bytes"));
            assertEquals(0, cache.cache.getCachedBytes(key, 0, audio.length));
            JSONObject localPlayback = play(service.get(), track);
            assertEquals("offline-file", localPlayback.getJSONObject("startup").getString("source"));
            assertEquals(0, extractorRequests.get());
            Log.i("BreezePerformanceQA", PlaybackService.object("passed", true, "controlledUpstream", true,
                    "unchangedDefaultBuffers", true, "uncachedFirstAudioMs", uncachedFirstAudio,
                    "preparedFirstAudioMs", preparedFirstAudio, "prepareBytes", PlaybackCache.PREPARE_BYTES,
                    "totalTransferBytes", upstreamBytes.get(), "completeAudioBytes", audio.length,
                    "upstreamOpens", upstreamOpens.get(), "extractorRequestsDuringReplay", extractorRequests.get(),
                    "cachedServiceStartup", cachedPlayback.getJSONObject("startup"), "localServiceStartup", localPlayback.getJSONObject("startup")).toString());
        } finally {
            NewPipe.init(previousDownloader);
            instrumentation.runOnMainSync(() -> { service.get().stopPlayback(); activity.finish(); });
            store.command(PlaybackService.object("action", "remove", "id", id));
            cache.cache.removeResource(key);
            store.command(PlaybackService.object("action", "configure", "settings", previousSettings));
        }
    }
    private long decode(DataSource.Factory factory, String url, String key) throws Exception {
        AtomicReference<ExoPlayer> player = new AtomicReference<>();
        AtomicLong firstAudio = new AtomicLong(-1);
        AtomicReference<Exception> error = new AtomicReference<>();
        long started = SystemClock.elapsedRealtime();
        instrumentation.runOnMainSync(() -> {
            ExoPlayer actual = new ExoPlayer.Builder(context).setMediaSourceFactory(new DefaultMediaSourceFactory(context).setDataSourceFactory(factory)).build();
            player.set(actual); actual.setVolume(0.05f);
            actual.addAnalyticsListener(new AnalyticsListener() {
                public void onAudioPositionAdvancing(EventTime event, long start) { firstAudio.compareAndSet(-1, SystemClock.elapsedRealtime() - started); }
            });
            actual.addListener(new Player.Listener() { public void onPlayerError(androidx.media3.common.PlaybackException failure) { error.set(failure); } });
            actual.setMediaItem(new MediaItem.Builder().setUri(url).setCustomCacheKey(key).build()); actual.prepare(); actual.play();
        });
        try {
            until("Real decoder never advanced: " + error.get(), () -> firstAudio.get() >= 0 || error.get() != null);
            assertNull(error.get());
            // Let the ordinary 50-second maximum buffer finish this 18-second fixture.
            AtomicReference<Boolean> full = new AtomicReference<>(false);
            until("Real player did not finish buffering the controlled fixture", () -> {
                instrumentation.runOnMainSync(() -> full.set(player.get().getDuration() > 0
                        && player.get().getBufferedPosition() >= player.get().getDuration() - 100));
                return full.get();
            });
            return firstAudio.get();
        } finally { instrumentation.runOnMainSync(() -> player.get().release()); }
    }
    private JSONObject play(PlaybackService service, JSONObject track) throws Exception {
        AtomicReference<String> error = new AtomicReference<>();
        instrumentation.runOnMainSync(() -> {
            service.player.setVolume(0.05f);
            service.play(PlaybackService.object("id", track.optString("id"), "track", track, "quality", "high"), () -> { }, error::set);
        });
        AtomicReference<JSONObject> snapshot = new AtomicReference<>();
        until("Native player did not decode audio: " + error.get(), () -> {
            try {
                instrumentation.runOnMainSync(service::emit);
                JSONObject value = new JSONObject(PlaybackService.latestSnapshot); snapshot.set(value);
                return error.get() != null || value.optBoolean("playing") && value.optDouble("currentTime") > 1
                        && value.optJSONObject("startup").optLong("firstAudioMs", -1) >= 0;
            } catch (Exception failure) { throw new RuntimeException(failure); }
        });
        assertNull(error.get()); return snapshot.get();
    }

    @Test public void liveYouTubeFirstAudioAndCompleteRecentOfflineReplay() throws Exception {
        String id = InstrumentationRegistry.getArguments().getString("liveTrackId", "jNQXAC9IVRw");
        Activity activity = instrumentation.startActivitySync(new Intent(context, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        instrumentation.runOnMainSync(() -> {
            try {
                java.lang.reflect.Field field = MainActivity.class.getDeclaredField("web"); field.setAccessible(true);
                android.webkit.WebView web = (android.webkit.WebView) field.get(activity);
                web.stopLoading(); web.getSettings().setJavaScriptEnabled(false);
            } catch (Exception failure) { throw new RuntimeException(failure); }
        });
        AtomicReference<PlaybackService> service = new AtomicReference<>();
        until("Native service did not start", () -> { instrumentation.runOnMainSync(() -> service.set(PlaybackService.instance)); return service.get() != null; });
        instrumentation.runOnMainSync(() -> service.get().stopPlayback());
        DownloadStore store = DownloadStore.get(context);
        JSONObject previousSettings = store.snapshot().getJSONObject("settings");
        Downloader downloader = NewPipe.getDownloader();
        assertNull("Live fixture must be unsaved before this test", store.local(id));
        try {
            store.command(PlaybackService.object("action", "configure", "settings", PlaybackService.object(
                    "wifiOnly", false, "cacheEnabled", true, "preparationEnabled", false)));
            YouTubeRepository.forget(id, "high");
            JSONObject requested = PlaybackService.object("id", id, "title", "Live source QA", "artist", "YouTube", "source", "youtube", "kind", "music");
            JSONObject live = play(service.get(), requested);
            long activeTransfers = androidx.work.WorkManager.getInstance(context).getWorkInfosForUniqueWork("breeze-audio-" + id).get()
                    .stream().filter(work -> !work.getState().isFinished()).count();
            assertEquals("Streaming spawned a duplicate automatic full-track transfer", 0, activeTransfers);
            YouTubeRepository.Resolved source = YouTubeRepository.resolve(id, "high");
            PlaybackCache cache = PlaybackCache.get(context);
            String key = source.cacheKey(id, "high");
            until("Live short audio did not cache completely", () -> {
                long length = androidx.media3.datasource.cache.ContentMetadata.getContentLength(cache.cache.getContentMetadata(key));
                return length > 0 && cache.cache.isCached(key, 0, length);
            });
            instrumentation.runOnMainSync(() -> service.get().stopPlayback());
            until("Live full stream was not committed to recent offline audio", () -> store.local(id) != null);
            JSONObject complete = store.local(id);
            assertEquals("complete", complete.getString("status")); assertFalse(complete.getBoolean("saved"));
            assertEquals(complete.getLong("bytes"), complete.getLong("totalBytes"));
            AtomicInteger extractorRequests = new AtomicInteger();
            NewPipe.init(new Downloader() {
                public Response execute(Request request) throws IOException { extractorRequests.incrementAndGet(); throw new IOException("Blocked for recent offline replay."); }
            });
            YouTubeRepository.forget(id, "high");
            JSONObject offline = play(service.get(), requested);
            assertEquals("offline-file", offline.getJSONObject("startup").getString("source"));
            assertEquals(0, extractorRequests.get());
            Log.i("BreezeLivePlaybackQA", PlaybackService.object("passed", true, "trackId", id,
                    "liveStartup", live.getJSONObject("startup"), "offlineStartup", offline.getJSONObject("startup"),
                    "qualityLabel", live.optString("qualityLabel"), "bitrate", source.bitrate,
                    "completeBytes", complete.optLong("bytes"), "completeSnapshotStatus", complete.optString("status"),
                    "saved", complete.optBoolean("saved"), "automaticFullTrackTransfers", activeTransfers,
                    "offlineExtractorRequests", extractorRequests.get()).toString());
        } finally {
            NewPipe.init(downloader);
            instrumentation.runOnMainSync(() -> { service.get().stopPlayback(); activity.finish(); });
            store.command(PlaybackService.object("action", "remove", "id", id));
            store.command(PlaybackService.object("action", "configure", "settings", previousSettings));
        }
    }
}
