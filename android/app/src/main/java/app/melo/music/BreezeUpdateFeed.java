package app.melo.music;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;
import okhttp3.Call;
import okhttp3.HttpUrl;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

final class BreezeUpdateFeed {
    static final String RELEASES = "https://github.com/azrofrazar/breeze/releases";
    static final String APK = "Breeze-Android.apk";
    static final String METADATA = "breeze-android.json";
    private static final String API = "https://api.github.com/repos/azrofrazar/breeze/releases";
    private static final int MAX_METADATA = 16 * 1024;
    private static final int MAX_PAGE = 8 * 1024 * 1024;
    private static final long MAX_APK = 100L * 1024 * 1024;
    private static final String VERSION = "[0-9]+\\.[0-9]+\\.[0-9]+";
    private static final OkHttpClient HTTP = new OkHttpClient.Builder()
            .followRedirects(false).followSslRedirects(false)
            .connectTimeout(10, TimeUnit.SECONDS).readTimeout(20, TimeUnit.SECONDS)
            .callTimeout(2, TimeUnit.MINUTES).build();

    record Asset(String versionName, int versionCode, long size, String sha256) {
        Asset {
            if (!versionName.matches(VERSION) || versionCode < 1 || size < 1 || size > MAX_APK
                    || !sha256.matches("[a-f0-9]{64}")) throw new IllegalArgumentException();
        }

        String tag() { return "v" + versionName; }
        String key() { return versionCode + "-" + sha256; }
        String workName() { return "breeze-update-" + key(); }
        HttpUrl githubUrl(String name) { return releaseAssetUrl(tag(), name); }

        JSONObject json() {
            return PlaybackService.object("schema", 1, "tag", tag(), "packageName", BuildConfig.APPLICATION_ID,
                    "versionName", versionName, "versionCode", versionCode,
                    "asset", PlaybackService.object("name", APK, "size", size, "sha256", sha256));
        }

        static Asset parse(JSONObject value) throws JSONException {
            JSONObject apk = value.getJSONObject("asset");
            long code = integer(value, "versionCode");
            if (integer(value, "schema") != 1 || !BuildConfig.APPLICATION_ID.equals(value.getString("packageName"))
                    || !APK.equals(apk.getString("name")) || code < 1 || code > Integer.MAX_VALUE) {
                throw new JSONException("Unexpected update metadata");
            }
            try {
                Asset asset = new Asset(value.getString("versionName"), (int) code, integer(apk, "size"),
                        apk.getString("sha256"));
                if (!asset.tag().equals(value.getString("tag"))) throw new JSONException("Mismatched tag");
                return asset;
            } catch (IllegalArgumentException badMetadata) {
                throw new JSONException("Invalid update metadata");
            }
        }
    }

    static class CheckException extends IOException {
        final String status;

        CheckException(String status) {
            super(status);
            this.status = status;
        }
    }

    private final OkHttpClient client;
    private final HttpUrl fixture;

    BreezeUpdateFeed() {
        this(HTTP, BuildConfig.UPDATE_FIXTURE_URL.isEmpty() ? null : HttpUrl.get(BuildConfig.UPDATE_FIXTURE_URL));
    }

    BreezeUpdateFeed(OkHttpClient client, HttpUrl fixture) {
        this.client = client;
        this.fixture = fixture;
    }

    Asset check(int installedCode) throws IOException, JSONException {
        if (fixture != null) {
            try (Response response = request(fixture.resolve(METADATA), false, call -> {})) {
                Asset asset = Asset.parse(new JSONObject(readText(response, MAX_METADATA)));
                return asset.versionCode() > installedCode ? asset : null;
            }
        }
        Map<Integer, Asset> candidates = new HashMap<>();
        // Request only the canonical repository endpoint, even if GitHub's Link uses a numeric repo URL.
        for (int page = 1; page <= 20; page++) {
            HttpUrl url = Objects.requireNonNull(HttpUrl.parse(API)).newBuilder()
                    .addQueryParameter("per_page", "50").addQueryParameter("page", String.valueOf(page)).build();
            try (Response response = request(url, false, call -> {})) {
                JSONArray releases = new JSONArray(readText(response, MAX_PAGE));
                for (int i = 0; i < releases.length(); i++) {
                    Asset asset = readRelease(releases.getJSONObject(i));
                    if (asset == null || asset.versionCode() <= installedCode) continue;
                    Asset prior = candidates.putIfAbsent(asset.versionCode(), asset);
                    if (prior != null && !prior.equals(asset)) throw new JSONException("Conflicting Android releases");
                }
                boolean more = response.headers("Link").stream().anyMatch(link -> link.contains("rel=\"next\""));
                if (!more) return candidates.values().stream()
                        .max(java.util.Comparator.comparingInt(Asset::versionCode)).orElse(null);
            }
        }
        throw new JSONException("Release list exceeds the supported page limit");
    }

    private Asset readRelease(JSONObject release) throws IOException, JSONException {
        String tag = release.getString("tag_name");
        if (release.getBoolean("draft") || release.getBoolean("prerelease") || !tag.matches("v" + VERSION)) return null;
        JSONArray listed = release.getJSONArray("assets");
        JSONObject metadata = findAsset(listed, METADATA);
        if (metadata == null) return null;
        JSONObject apk = findAsset(listed, APK);
        if (apk == null || !matchesUrl(metadata, tag, METADATA) || !matchesUrl(apk, tag, APK)
                || integer(metadata, "size") < 1 || integer(metadata, "size") > MAX_METADATA) {
            throw new JSONException("Unexpected release assets");
        }
        try (Response response = request(releaseAssetUrl(tag, METADATA), true, call -> {})) {
            Asset asset = Asset.parse(new JSONObject(readText(response, MAX_METADATA)));
            String digest = apk.optString("digest", "");
            if (!tag.equals(asset.tag()) || integer(apk, "size") != asset.size()
                    || (!apk.isNull("digest") && !digest.isEmpty() && !("sha256:" + asset.sha256()).equals(digest))) {
                throw new JSONException("Release and metadata disagree");
            }
            return asset;
        }
    }

    private static JSONObject findAsset(JSONArray assets, String name) throws JSONException {
        JSONObject found = null;
        for (int i = 0; i < assets.length(); i++) {
            JSONObject asset = assets.getJSONObject(i);
            if (name.equals(asset.optString("name"))) {
                if (found != null || !"uploaded".equals(asset.optString("state"))) {
                    throw new JSONException("Duplicate or unavailable release asset");
                }
                found = asset;
            }
        }
        return found;
    }

    private static boolean matchesUrl(JSONObject listed, String tag, String name) {
        return releaseAssetUrl(tag, name).toString().equals(listed.optString("browser_download_url"));
    }

    private static HttpUrl releaseAssetUrl(String tag, String name) {
        return HttpUrl.get(RELEASES + "/download/" + tag + "/" + name);
    }

    private static long integer(JSONObject object, String key) throws JSONException {
        Object value = object.get(key);
        if (value instanceof Integer || value instanceof Long) return ((Number) value).longValue();
        throw new JSONException("Expected integer " + key);
    }

    Response download(Asset asset, Consumer<Call> activeCall) throws IOException {
        HttpUrl url = fixture == null ? asset.githubUrl(APK) : fixture.resolve(APK);
        return request(url, fixture == null, activeCall);
    }

    private Response request(HttpUrl url, boolean assetRedirects, Consumer<Call> activeCall) throws IOException {
        for (int redirects = 0; redirects <= 4; redirects++) {
            boolean api = url.encodedPath().equals("/repos/azrofrazar/breeze/releases")
                    && url.host().equals("api.github.com");
            Request request = new Request.Builder().url(url)
                    .header("Accept", api ? "application/vnd.github+json" : "*/*")
                    .header("Accept-Encoding", "identity").build();
            Call call = client.newCall(request);
            activeCall.accept(call);
            Response response = call.execute();
            if (response.code() == 200 && response.body() != null) return response;
            try (response) {
                if (assetRedirects && (response.code() == 301 || response.code() == 302
                        || response.code() == 303 || response.code() == 307 || response.code() == 308)) {
                    String location = response.header("Location");
                    HttpUrl next = location == null ? null : url.resolve(location);
                    if (next != null && next.isHttps() && next.port() == 443
                            && next.username().isEmpty() && next.password().isEmpty()
                            && (next.host().equals("release-assets.githubusercontent.com")
                                || next.host().equals("objects.githubusercontent.com"))) {
                        url = next;
                        continue;
                    }
                    throw new CheckException("invalid");
                }
                if (response.code() == 404) throw new CheckException("unavailable");
                if (response.code() == 429 || response.code() == 403) throw new CheckException("limited");
                if (response.code() >= 500) throw new IOException("Update server unavailable");
                throw new CheckException("invalid");
            }
        }
        throw new CheckException("invalid");
    }

    private static String readText(Response response, int limit) throws IOException {
        ResponseBody body = Objects.requireNonNull(response.body());
        if (body.contentLength() > limit) throw new CheckException("invalid");
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (InputStream in = body.byteStream()) {
            byte[] buffer = new byte[8192];
            for (int count; (count = in.read(buffer)) != -1;) {
                if (bytes.size() + count > limit) throw new CheckException("invalid");
                bytes.write(buffer, 0, count);
            }
        }
        return new String(bytes.toByteArray(), StandardCharsets.UTF_8);
    }
}
