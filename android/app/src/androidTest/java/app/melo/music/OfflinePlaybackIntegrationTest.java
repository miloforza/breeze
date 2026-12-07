package app.melo.music;

import static org.junit.Assert.*;
import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.os.SystemClock;
import android.util.Log;
import androidx.media3.common.MediaItem;
import androidx.test.platform.app.InstrumentationRegistry;
import java.io.IOException;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import org.json.JSONObject;
import org.junit.Test;
import org.schabi.newpipe.extractor.NewPipe;
import org.schabi.newpipe.extractor.downloader.Downloader;
import org.schabi.newpipe.extractor.downloader.Request;
import org.schabi.newpipe.extractor.downloader.Response;

/** Separate test APK only. The installed app has no test bridge or network-bypass setting. */
public final class OfflinePlaybackIntegrationTest {
    @Test public void completedDownloadPlaysAfterColdStartWhileEveryExtractorRequestFails() throws Exception {
        Instrumentation instrumentation = InstrumentationRegistry.getInstrumentation();
        Context context = instrumentation.getTargetContext();
        String id = InstrumentationRegistry.getArguments().getString("offlineTrackId", "YE7VzlLtp-4");
        Activity activity = instrumentation.startActivitySync(new Intent(context, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        // Isolate the native player from optional discovery searches in the shared frontend.
        // This affects this test process only and never changes the device's network policy.
        instrumentation.runOnMainSync(() -> {
            try {
                java.lang.reflect.Field field = MainActivity.class.getDeclaredField("web"); field.setAccessible(true);
                android.webkit.WebView web = (android.webkit.WebView) field.get(activity);
                web.stopLoading(); web.getSettings().setJavaScriptEnabled(false);
            } catch (Exception failure) { throw new RuntimeException(failure); }
        });
        AtomicReference<PlaybackService> service = new AtomicReference<>();
        for (int i = 0; i < 100; i++) {
            instrumentation.runOnMainSync(() -> service.set(PlaybackService.instance));
            if (service.get() != null) break;
            SystemClock.sleep(100);
        }
        assertNotNull("Native audio service did not start", service.get());
        DownloadStore store = DownloadStore.get(context);
        JSONObject offline = store.local(id);
        assertNotNull("Seed a completed download before running this integration test", offline);
        assertEquals("complete", offline.getString("status"));
        JSONObject track = offline.getJSONObject("track");
        AtomicInteger attemptedNetwork = new AtomicInteger();
        NewPipe.init(new Downloader() {
            @Override public Response execute(Request request) throws IOException {
                attemptedNetwork.incrementAndGet();
                throw new IOException("Network deliberately unavailable in the offline integration test.");
            }
        });
        CountDownLatch prepared = new CountDownLatch(1);
        AtomicReference<String> error = new AtomicReference<>();
        long started = SystemClock.elapsedRealtime();
        try {
            instrumentation.runOnMainSync(() -> {
                service.get().player.setVolume(0.1f);
                service.get().play(PlaybackService.object("id", id, "track", track,
                        "quality", offline.optString("quality", "low")), prepared::countDown,
                        failure -> { error.set(failure); prepared.countDown(); });
            });
            assertTrue("Local audio did not prepare", prepared.await(20, TimeUnit.SECONDS));
            assertNull(error.get());
            AtomicReference<JSONObject> result = new AtomicReference<>();
            for (int i = 0; i < 120; i++) {
                instrumentation.runOnMainSync(() -> {
                    MediaItem current = service.get().player.getCurrentMediaItem();
                    result.set(PlaybackService.object("playing", service.get().player.isPlaying(),
                            "positionMs", service.get().player.getCurrentPosition(),
                            "uriScheme", current == null || current.localConfiguration == null ? "" : current.localConfiguration.uri.getScheme()));
                });
                if (result.get().optBoolean("playing") && result.get().optLong("positionMs") > 3000) break;
                SystemClock.sleep(250);
            }
            assertEquals("file", result.get().getString("uriScheme"));
            assertTrue("Saved audio did not decode and advance: " + result.get(), result.get().getBoolean("playing"));
            assertTrue("Saved audio did not reach three seconds: " + result.get(), result.get().getLong("positionMs") > 3000);
            assertEquals("Offline playback attempted YouTube access", 0, attemptedNetwork.get());
            Log.i("BreezeOfflineQA", PlaybackService.object("passed", true, "networkUnavailable", true,
                    "extractorRequests", attemptedNetwork.get(), "actualPlayer", result.get(),
                    "elapsedMs", SystemClock.elapsedRealtime() - started, "bytes", offline.optLong("bytes")).toString());
        } finally {
            NewPipe.init(new ExtractorDownloader());
            instrumentation.runOnMainSync(() -> { service.get().stopPlayback(); activity.finish(); });
        }
    }
}
