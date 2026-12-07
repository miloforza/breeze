package app.melo.music;

import static org.junit.Assert.*;
import android.app.Application;
import android.content.Context;
import androidx.work.Configuration;
import androidx.work.testing.WorkManagerTestInitHelper;
import java.io.File;
import java.io.RandomAccessFile;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.Map;
import java.util.concurrent.Executor;
import org.json.JSONObject;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 33, application = Application.class, shadows = OfflineLibraryTest.PosixAtomicFileShadow.class)
public final class OfflineLibraryTest {
    /** Android's renameTo replaces an existing file on Linux; Windows renameTo does not.
     * Preserve the phone's atomic-replacement semantics in this Windows JVM test only. */
    @Implements(android.util.AtomicFile.class)
    public static final class PosixAtomicFileShadow {
        @RealObject private android.util.AtomicFile actual;
        @Implementation protected void finishWrite(java.io.FileOutputStream output) throws Exception {
            if (output == null) return;
            output.getFD().sync(); output.close();
            java.nio.file.Files.move(new File(actual.getBaseFile().getPath() + ".new").toPath(), actual.getBaseFile().toPath(),
                    java.nio.file.StandardCopyOption.REPLACE_EXISTING, java.nio.file.StandardCopyOption.ATOMIC_MOVE);
        }
    }
    private Context context;
    private DownloadStore store;
    @Before public void setup() throws Exception {
        context = RuntimeEnvironment.getApplication();
        // Hold scheduled work; tests exercise persisted transitions without internet access.
        Executor held = runnable -> { };
        WorkManagerTestInitHelper.initializeTestWorkManager(context, new Configuration.Builder().setExecutor(held).setTaskExecutor(held).build());
        resetSingleton();
        File directory = new File(context.getFilesDir(), "offline-audio");
        if (directory.exists()) for (File file : directory.listFiles()) file.delete();
        store = DownloadStore.get(context);
    }
    private void resetSingleton() throws Exception {
        Field field = DownloadStore.class.getDeclaredField("instance"); field.setAccessible(true); field.set(null, null);
    }
    private JSONObject track(String id) { return PlaybackService.object("id", id, "title", "Fixture " + id,
            "artist", "Offline QA", "kind", "music", "source", "youtube", "duration", 20); }
    private void add(String id, boolean saved) throws Exception {
        Method method = DownloadStore.class.getDeclaredMethod("add", JSONObject.class, String.class, boolean.class);
        method.setAccessible(true); method.invoke(store, track(id), "low", saved);
    }
    @SuppressWarnings("unchecked") private JSONObject entry(String id) throws Exception {
        Field field = DownloadStore.class.getDeclaredField("entries"); field.setAccessible(true);
        return ((Map<String, JSONObject>) field.get(store)).get(id);
    }
    private JSONObject item(String id) {
        org.json.JSONArray items = store.snapshot().optJSONArray("items");
        for (int i = 0; i < items.length(); i++) if (items.optJSONObject(i).optString("id").equals(id)) return items.optJSONObject(i);
        return null;
    }
    private void completed(String id, boolean saved, long bytes) throws Exception {
        add(id, saved);
        try (RandomAccessFile file = new RandomAccessFile(store.part(id), "rw")) { file.setLength(bytes); }
        assertTrue(store.complete(id, entry(id).getString("task"), bytes));
    }
    @Test public void partialAudioNeverBecomesPlayableAndPauseSurvivesRestart() throws Exception {
        String id = "partial0001"; add(id, true);
        try (RandomAccessFile file = new RandomAccessFile(store.part(id), "rw")) { file.setLength(512); }
        store.command(PlaybackService.object("action", "pause", "id", id));
        assertEquals("paused", item(id).getString("status"));
        assertTrue(new String(java.nio.file.Files.readAllBytes(new File(context.getFilesDir(), "offline-audio/library.json").toPath()), java.nio.charset.StandardCharsets.UTF_8).contains("\"status\":\"paused\""));
        assertNull(store.local(id));
        resetSingleton(); store = DownloadStore.get(context);
        assertEquals(store.snapshot().toString(), "paused", item(id).getString("status"));
        assertEquals(512, store.part(id).length());
        assertNull(store.local(id));
    }
    @Test public void completedFileIsFoundWithoutAnySourceLookupAndMissingFileIsRejected() throws Exception {
        String id = "complete001"; completed(id, true, 2048);
        JSONObject offline = store.local(id);
        assertNotNull(offline); assertTrue(offline.getString("file").startsWith("file:"));
        resetSingleton(); store = DownloadStore.get(context);
        assertNotNull(store.snapshot().toString(), store.local(id));
        assertTrue(store.audio(id).delete()); assertNull(store.local(id));
    }
    @Test public void activeLocalFileCannotBeRemovedUntilPlaybackChangesEvenWhilePaused() throws Exception {
        String active="active00001",other="other000001";completed(active,true,2048);completed(other,true,1024);
        PlaybackService service=org.robolectric.Robolectric.buildService(PlaybackService.class).create().get();java.util.concurrent.atomic.AtomicBoolean ready=new java.util.concurrent.atomic.AtomicBoolean();java.util.concurrent.atomic.AtomicReference<String> failure=new java.util.concurrent.atomic.AtomicReference<>();
        try {
            service.play(PlaybackService.object("id",active,"track",track(active),"tracks",new org.json.JSONArray().put(track(active)),"index",0,"autoplay",false),()->ready.set(true),error->{failure.set(error);ready.set(true);});
            for(int i=0;i<150&&!ready.get();i++){Thread.sleep(10);org.robolectric.shadows.ShadowLooper.idleMainLooper();}assertTrue("Local source never loaded",ready.get());assertNull(failure.get());assertTrue(PlaybackService.usesDownload(active));service.pause();
            try{store.command(PlaybackService.object("action","remove","id",active));fail("Loaded local source was unlinked");}catch(IllegalStateException expected){assertEquals("Change tracks before removing this download.",expected.getMessage());}
            assertNotNull(store.local(active));assertTrue(store.audio(active).exists());assertEquals("complete",item(active).getString("status"));store.command(PlaybackService.object("action","remove","id",other));assertNull(item(other));assertFalse(store.audio(other).exists());
            service.stopPlayback();assertFalse("Stopped source still reserved",PlaybackService.usesDownload(active));
            // Windows can retain ExoPlayer's file handle until its playback thread releases it;
            // the API must report that honestly rather than removing only the index entry.
            for(int i=0;i<150&&item(active)!=null;i++){try{store.command(PlaybackService.object("action","remove","id",active));}catch(java.io.IOException busy){assertNotNull(item(active));assertTrue(store.audio(active).exists());Thread.sleep(10);org.robolectric.shadows.ShadowLooper.idleMainLooper();}}
            assertNull("Stopped download was not removed",item(active));assertFalse("Audio retained after successful removal",store.audio(active).exists());
        }finally{service.onDestroy();}
    }
    @Test public void clearCachePreservesExplicitDownloadsAndPromotion() throws Exception {
        completed("saved000001", true, 2048);
        completed("cache000001", false, 1024);
        completed("promote0001", false, 1024);
        store.command(PlaybackService.object("action", "add", "track", track("promote0001"), "quality", "high"));
        assertTrue(item("promote0001").getBoolean("saved"));
        store.command(PlaybackService.object("action", "clearCache"));
        assertNotNull(store.local("saved000001")); assertNotNull(store.local("promote0001"));
        assertNull(item("cache000001")); assertFalse(store.audio("cache000001").exists());
    }
    @Test public void reservingCacheEvictsOldestCacheButNeverSavedAudio() throws Exception {
        store.command(PlaybackService.object("action", "configure", "settings", PlaybackService.object("cacheLimitMb", 64)));
        completed("saved000001", true, 1024);
        completed("cache000001", false, 40L * 1024 * 1024);
        add("cache000002", false);
        store.reserveCache("cache000002", 40L * 1024 * 1024);
        assertNull(item("cache000001")); assertNotNull(item("cache000002"));
        assertNotNull(store.local("saved000001"));
    }
    @Test public void staleWorkerCannotCommitAfterPauseOrRemoval() throws Exception {
        String id = "partial0001"; add(id, true); String task = entry(id).getString("task");
        try (RandomAccessFile file = new RandomAccessFile(store.part(id), "rw")) { file.setLength(100); }
        store.command(PlaybackService.object("action", "pause", "id", id));
        assertFalse(store.complete(id, task, 100));
        assertFalse(store.update(id, task, PlaybackService.object("status", "complete")));
        store.command(PlaybackService.object("action", "remove", "id", id));
        assertNull(item(id)); assertFalse(store.part(id).exists());
    }
    @Test public void rangeValidationRejectsCorruptAndOverflowingResponses() throws Exception {
        assertArrayEquals(new long[]{256, 511, 1024}, AudioDownloadWorker.parseRange("bytes 256-511/1024"));
        for (String value : new String[]{"bytes 500-100/1024", "bytes 0-1024/1024", "bytes */1024", "bytes 0-1/*", "bytes 0-1/999999999999999999999999"}) {
            try { AudioDownloadWorker.parseRange(value); fail(value); } catch (java.io.IOException expected) { }
        }
    }
    @Test public void downloadSignatureRejectsHtmlAndAcceptsSupportedContainers() throws Exception {
        File file = new File(context.getCacheDir(), "signature.bin");
        for (byte[] bytes : new byte[][]{{0x1a,0x45,(byte)0xdf,(byte)0xa3,0,0,0,0,0,0,0,0}, "0000ftyp0000".getBytes(), "RIFF0000WAVE".getBytes()}) {
            java.nio.file.Files.write(file.toPath(), bytes); assertTrue(AudioDownloadWorker.audioSignature(file));
        }
        java.nio.file.Files.write(file.toPath(), "<html>failed audio</html>".getBytes()); assertFalse(AudioDownloadWorker.audioSignature(file));
    }
    @Test public void mobileDataPermissionPersistsBothWaysAcrossStoreRecreation() throws Exception {
        assertTrue(store.snapshot().getJSONObject("settings").getBoolean("wifiOnly"));
        store.command(PlaybackService.object("action","configure","settings",PlaybackService.object("wifiOnly",false)));
        resetSingleton();store=DownloadStore.get(context);
        assertFalse(store.snapshot().getJSONObject("settings").getBoolean("wifiOnly"));
        store.command(PlaybackService.object("action","configure","settings",PlaybackService.object("downloadQuality","low")));
        resetSingleton();store=DownloadStore.get(context);
        assertFalse(store.snapshot().getJSONObject("settings").getBoolean("wifiOnly"));
        store.command(PlaybackService.object("action","configure","settings",PlaybackService.object("wifiOnly",true)));
        resetSingleton();store=DownloadStore.get(context);
        assertTrue(store.snapshot().getJSONObject("settings").getBoolean("wifiOnly"));
    }
    @Test public void settingsDefaultsAreSafeAndInvalidPathsAreRejected() throws Exception {
        JSONObject defaults = store.snapshot().getJSONObject("settings");
        assertTrue(defaults.getBoolean("wifiOnly")); assertTrue(defaults.getBoolean("cacheEnabled")); assertEquals(512, defaults.getInt("cacheLimitMb"));
        try { store.part("../external"); fail("Path traversal accepted"); } catch (IllegalArgumentException expected) { }
        try { store.command(PlaybackService.object("action", "add", "track", track("not valid"))); fail("Invalid ID accepted"); } catch (IllegalArgumentException expected) { }
    }
    @Test public void streamedExportRequiresCompleteAudioAndCannotReplacePausedSavedDownload() throws Exception {
        File export = new File(context.getCacheDir(), "export.tmp");
        java.nio.file.Files.write(export.toPath(), "RIFF0000WAVE0000".getBytes());
        assertFalse(store.importPlayback(track("stream00001"), "high", "High", export, 999));
        assertNull(store.local("stream00001"));
        assertTrue(store.importPlayback(track("stream00001"), "high", "High", export, 16));
        assertNotNull(store.local("stream00001"));
        assertFalse(export.exists());
        add("saved000001", true);
        store.command(PlaybackService.object("action", "pause", "id", "saved000001"));
        java.nio.file.Files.write(export.toPath(), "RIFF0000WAVE0000".getBytes());
        assertFalse(store.importPlayback(track("saved000001"), "high", "High", export, 16));
        assertEquals("paused", item("saved000001").getString("status"));
        assertNull(store.local("saved000001"));
        java.nio.file.Files.write(export.toPath(), "<html>0000000000".getBytes());
        assertFalse(store.importPlayback(track("invalid0001"), "high", "High", export, export.length()));
        assertNull(store.local("invalid0001"));
    }
    @Test public void resolvedSourceExpiryAndRepresentationKeysDoNotMixQualityOrRevisions() throws Exception {
        long now = System.currentTimeMillis();
        String uri = "https://audio.example/source?itag=140&clen=1000&lmt=123&expire=" + ((now + 60_000) / 1000);
        YouTubeRepository.Resolved expired = new YouTubeRepository.Resolved(uri, 20, 128, "High", false, track("resolved001"));
        assertFalse("Sources expire two minutes before their signed deadline", expired.fresh());
        String freshUri = uri.substring(0, uri.indexOf("&expire="));
        YouTubeRepository.Resolved fresh = new YouTubeRepository.Resolved(freshUri, 20, 128, "High", false, track("resolved001"));
        assertTrue(fresh.fresh());
        assertNotEquals(fresh.cacheKey("resolved001", "high"), fresh.cacheKey("resolved001", "low"));
        YouTubeRepository.Resolved changed = new YouTubeRepository.Resolved(freshUri.replace("lmt=123", "lmt=124"), 20, 128, "High", false, track("resolved001"));
        assertNotEquals(fresh.cacheKey("resolved001", "high"), changed.cacheKey("resolved001", "high"));
        YouTubeRepository.Resolved resigned = new YouTubeRepository.Resolved(freshUri + "&expire=9999999999", 20, 128, "High", false, track("resolved001"));
        assertEquals(fresh.cacheKey("resolved001", "high"), resigned.cacheKey("resolved001", "high"));
    }
    @Test public void resolvedMetadataSurvivesRestartAndForgetAlsoInvalidatesDisk() throws Exception {
        YouTubeRepository.initialize(context);
        Field field = YouTubeRepository.class.getDeclaredField("cache"); field.setAccessible(true);
        @SuppressWarnings("unchecked") Map<String, YouTubeRepository.Resolved> resolved = (Map<String, YouTubeRepository.Resolved>) field.get(null);
        resolved.clear();
        String id = "persist0001", key = YouTubeRepository.canonical(id) + ":high";
        YouTubeRepository.Resolved original = new YouTubeRepository.Resolved("https://audio.example/source?itag=140&clen=1000&lmt=123", 20, 128, "High", false, track(id));
        resolved.put(key, original);
        Method persist = YouTubeRepository.class.getDeclaredMethod("persistResolved"); persist.setAccessible(true); persist.invoke(null);
        resolved.clear(); YouTubeRepository.initialize(context);
        assertEquals(original.url, YouTubeRepository.resolve(id, "high").url);
        YouTubeRepository.forget(id, "high");
        resolved.clear(); YouTubeRepository.initialize(context);
        assertFalse("An invalidated signed source reappeared after restart", resolved.containsKey(key));
    }
    @Test public void optionalAudioPreparationRespectsWifiDataAndDisabledSettings() throws Exception {
        android.net.ConnectivityManager connectivity = (android.net.ConnectivityManager) context.getSystemService(Context.CONNECTIVITY_SERVICE);
        org.robolectric.shadows.ShadowConnectivityManager network = org.robolectric.Shadows.shadowOf(connectivity);
        network.setActiveNetworkInfo(org.robolectric.shadows.ShadowNetworkInfo.newInstance(
                android.net.NetworkInfo.DetailedState.CONNECTED, android.net.ConnectivityManager.TYPE_MOBILE, 0, true, true));
        assertNotNull(connectivity.getActiveNetwork());
        android.net.NetworkCapabilities capabilities = org.robolectric.shadows.ShadowNetworkCapabilities.newInstance();
        org.robolectric.Shadows.shadowOf(capabilities).addCapability(android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET);
        org.robolectric.Shadows.shadowOf(capabilities).addTransportType(android.net.NetworkCapabilities.TRANSPORT_CELLULAR);
        network.setNetworkCapabilities(connectivity.getActiveNetwork(), capabilities);
        assertFalse("Wi-Fi-only preference allowed optional cellular preparation", store.preparationAllowed());
        store.command(PlaybackService.object("action", "configure", "settings", PlaybackService.object("wifiOnly", false)));
        assertTrue(store.cacheAllowed()); assertTrue(store.preparationAllowed());
        store.command(PlaybackService.object("action", "configure", "settings", PlaybackService.object("preparationEnabled", false)));
        assertTrue(store.cacheAllowed()); assertFalse(store.preparationAllowed());
        store.command(PlaybackService.object("action", "configure", "settings", PlaybackService.object("cacheEnabled", false, "preparationEnabled", true)));
        assertFalse(store.cacheAllowed()); assertFalse(store.preparationAllowed());
    }
    @Test public void interruptedExportCleanupKeepsUnrelatedFilesAndDirectories() throws Exception {
        File cache = context.getCacheDir();
        File interrupted = new File(cache, "complete-cleanup0001.stream-tmp");
        File unrelated = new File(cache, "unrelated.stream-tmp");
        File invalidId = new File(cache, "complete-short.stream-tmp");
        File saved = new File(cache, "saved.audio");
        File directory = new File(cache, "complete-12345678901.stream-tmp");
        for (File file : new File[]{interrupted, unrelated, invalidId, saved}) java.nio.file.Files.write(file.toPath(), new byte[]{1,2,3});
        assertTrue(directory.mkdir());
        PlaybackCache.cleanInterruptedExports(cache);
        assertFalse(interrupted.exists()); assertTrue(unrelated.isFile()); assertTrue(invalidId.isFile());
        assertTrue(saved.isFile()); assertTrue(directory.isDirectory());
    }
    @Test public void downloadProgressNotificationDoesNotStartSystemForegroundService() throws Exception {
        Application app = (Application) context.getApplicationContext();
        org.robolectric.Shadows.shadowOf(app).clearStartedServices();
        JSONObject item = PlaybackService.object("track", PlaybackService.object("title", "Test Song"));
        AudioDownloadWorker.postProgressNotification(context, "track-fg-test", item, 512, 1024);
        assertNull(org.robolectric.Shadows.shadowOf(app).getNextStartedService());
        android.app.NotificationManager nm = context.getSystemService(android.app.NotificationManager.class);
        assertEquals(1, org.robolectric.Shadows.shadowOf(nm).getAllNotifications().size());
        AudioDownloadWorker.clearProgressNotification(context, "track-fg-test");
        assertEquals(0, org.robolectric.Shadows.shadowOf(nm).getAllNotifications().size());
    }
    @Test public void tryStartServiceHandlesBackgroundServiceRestrictionWithoutThrowing() {
        assertFalse(MainActivity.tryStartService(() -> { throw new IllegalStateException("BackgroundServiceStartNotAllowedException"); }));
        assertFalse(MainActivity.tryStartService(() -> { throw new SecurityException("denied"); }));
        final boolean[] ran = {false};
        assertTrue(MainActivity.tryStartService(() -> ran[0] = true));
        assertTrue(ran[0]);
    }
}
