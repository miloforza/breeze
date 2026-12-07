package app.melo.music;

import static org.junit.Assert.*;

import android.app.Activity;
import android.app.Application;
import android.content.Context;
import java.io.ByteArrayInputStream;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;
import okhttp3.MediaType;
import okhttp3.OkHttpClient;
import okhttp3.Protocol;
import okhttp3.Response;
import okhttp3.ResponseBody;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 33, application = Application.class)
public final class BreezeUpdatesTest {
    private static final String SHA = "a".repeat(64);

    @Test public void picksHighestCodeAcrossPagesAndIgnoresDraftsAndPrereleases() throws Exception {
        var first = asset("8.0.0", 200);
        var newest = asset("7.0.0", 205);
        List<String> visited = new ArrayList<>();
        OkHttpClient http = new OkHttpClient.Builder().addInterceptor(chain -> {
            String url = chain.request().url().toString();
            visited.add(url);
            if (url.endsWith("page=1")) {
                try {
                    var releases = new JSONArray().put(release(first))
                            .put(release(asset("9.0.0", 500)).put("draft", true))
                            .put(release(asset("9.0.1", 501)).put("prerelease", true));
                    return reply(chain, 200, releases.toString()).newBuilder()
                            .header("Link", "<https://api.github.com/repositories/123/releases?page=2>; rel=\"next\"").build();
                } catch (JSONException error) {
                    throw new AssertionError(error);
                }
            }
            if (url.endsWith("page=2")) return reply(chain, 200, new JSONArray().put(release(newest)).toString());
            if (url.endsWith(first.tag() + "/breeze-android.json")) return reply(chain, 200, first.json().toString());
            if (url.endsWith(newest.tag() + "/breeze-android.json")) return reply(chain, 200, newest.json().toString());
            throw new AssertionError(url);
        }).build();

        BreezeUpdateFeed feed = new BreezeUpdateFeed(http, null);
        assertEquals(newest, feed.check(BuildConfig.VERSION_CODE));
        assertEquals(4, visited.size());
        assertNull(feed.check(newest.versionCode()));
    }

    @Test public void privateFeedIsUnavailableAndMetadataDigestDisagreementFails() throws Exception {
        OkHttpClient privateRepo = new OkHttpClient.Builder()
                .addInterceptor(chain -> reply(chain, 404, "{}")).build();
        try {
            new BreezeUpdateFeed(privateRepo, null).check(88);
            fail("Expected private feed to be unavailable");
        } catch (BreezeUpdateFeed.CheckException error) {
            assertEquals("unavailable", error.status);
        }

        var asset = asset("7.0.0", 200);
        JSONObject invalid = release(asset);
        invalid.getJSONArray("assets").getJSONObject(1).put("digest", "sha256:" + "b".repeat(64));
        OkHttpClient wrongDigest = new OkHttpClient.Builder().addInterceptor(chain -> {
            if (chain.request().url().host().equals("api.github.com")) {
                return reply(chain, 200, new JSONArray().put(invalid).toString());
            }
            return reply(chain, 200, asset.json().toString());
        }).build();
        assertThrows(JSONException.class, () -> new BreezeUpdateFeed(wrongDigest, null).check(88));
    }

    @Test public void allowsOnlyKnownHttpsAssetRedirects() throws Exception {
        List<String> hosts = new ArrayList<>();
        OkHttpClient http = new OkHttpClient.Builder().followRedirects(false).addInterceptor(chain -> {
            String host = chain.request().url().host();
            hosts.add(host);
            return host.equals("github.com")
                    ? reply(chain, 302, "").newBuilder()
                      .header("Location", "https://release-assets.githubusercontent.com/file").build()
                    : reply(chain, 200, "bytes");
        }).build();
        try (Response response = new BreezeUpdateFeed(http, null).download(asset("7.0.0", 200), call -> {})) {
            assertEquals(200, response.code());
        }
        assertEquals(List.of("github.com", "release-assets.githubusercontent.com"), hosts);

        OkHttpClient unexpected = new OkHttpClient.Builder().followRedirects(false).addInterceptor(chain -> {
            assertEquals("github.com", chain.request().url().host());
            return reply(chain, 302, "").newBuilder().header("Location", "https://example.com/file").build();
        }).build();
        assertThrows(BreezeUpdateFeed.CheckException.class,
                () -> new BreezeUpdateFeed(unexpected, null).download(asset("7.0.0", 200), call -> {}));
    }

    @Test public void corruptAndTruncatedDownloadsFailTheByteVerification() throws Exception {
        byte[] received = "the expected test content".getBytes(StandardCharsets.UTF_8);
        var asset = new BreezeUpdateFeed.Asset("7.0.0", 200, received.length,
                BreezeUpdateFiles.hex(BreezeUpdateFiles.sha256().digest(received)));
        File part = File.createTempFile("breeze-update-test-", ".part");
        try {
            List<Long> progress = new ArrayList<>();
            BreezeUpdateWorker.writeVerifiedBytes(new ByteArrayInputStream(received), part, asset, () -> false, progress::add);
            assertEquals(List.of((long) received.length), progress);
            assertTrue(BreezeUpdateFiles.hasExpectedBytes(part, asset));
            byte[] truncated = java.util.Arrays.copyOf(received, received.length - 1);
            assertThrows(BreezeUpdateWorker.BadApk.class, () ->
                    BreezeUpdateWorker.writeVerifiedBytes(new ByteArrayInputStream(truncated), part, asset, () -> false, ignored -> {}));
            received[0]++;
            assertThrows(BreezeUpdateWorker.BadApk.class, () ->
                    BreezeUpdateWorker.writeVerifiedBytes(new ByteArrayInputStream(received), part, asset, () -> false, ignored -> {}));
            assertFalse(BreezeUpdateFiles.hasExpectedBytes(part, asset));
        } finally {
            Files.deleteIfExists(part.toPath());
        }
    }

    @Test public void verifiedDestinationSurvivesControllerRecreationAndDownloadTaps() throws Exception {
        try (var owner = Robolectric.buildActivity(Activity.class).setup()) {
            Activity activity = owner.get();
            var asset = new BreezeUpdateFeed.Asset("7.0.0", 200, 4, SHA);
            File apk = BreezeUpdateFiles.finalApk(activity, asset);
            Files.createDirectories(apk.getParentFile().toPath());
            Files.write(apk.toPath(), new byte[] {1, 2, 3, 4});
            activity.getSharedPreferences("breeze-android-updates", Context.MODE_PRIVATE)
                    .edit().putString("mode", "inApp").putString("requested", asset.json().toString()).commit();
            var first = new BreezeUpdates(activity, ignored -> {}, () -> true);
            assertEquals("ready", first.handle("status", "").getString("status"));
            first.destroy();
            var second = new BreezeUpdates(activity, ignored -> {}, () -> true);
            // No WorkManager is initialized in this test. An enqueue here would throw.
            assertEquals("ready", second.handle("download", asset.key()).getString("status"));
            assertArrayEquals(new byte[] {1, 2, 3, 4}, Files.readAllBytes(apk.toPath()));
            second.destroy();
        }
    }

    @Test public void cooldownOnlyAppliesAfterRecordedTimeAndToleratesClockChanges() {
        assertFalse(BreezeUpdates.recent(100, 0, 50));
        assertTrue(BreezeUpdates.recent(100, 51, 50));
        assertFalse(BreezeUpdates.recent(100, 50, 50));
        assertFalse(BreezeUpdates.recent(100, 101, 50));
    }

    private static BreezeUpdateFeed.Asset asset(String version, int code) {
        return new BreezeUpdateFeed.Asset(version, code, 400, SHA);
    }

    private static JSONObject release(BreezeUpdateFeed.Asset asset) {
        return PlaybackService.object("tag_name", asset.tag(), "draft", false, "prerelease", false, "assets",
                new JSONArray().put(PlaybackService.object("name", BreezeUpdateFeed.METADATA, "state", "uploaded",
                        "size", 128, "browser_download_url", asset.githubUrl(BreezeUpdateFeed.METADATA).toString()))
                .put(PlaybackService.object("name", BreezeUpdateFeed.APK, "state", "uploaded", "size", asset.size(),
                        "browser_download_url", asset.githubUrl(BreezeUpdateFeed.APK).toString())));
    }

    private static Response reply(okhttp3.Interceptor.Chain chain, int status, String body) {
        return new Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1)
                .code(status).message("Fixture").body(ResponseBody.create(MediaType.get("application/json"), body)).build();
    }
}
