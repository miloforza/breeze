package app.melo.music;

import android.content.Context;
import android.net.Uri;
import java.io.IOException;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Base64;
import java.util.Locale;
import java.util.concurrent.TimeUnit;
import okhttp3.MediaType;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.RequestBody;
import okhttp3.Response;
import org.json.JSONArray;
import org.json.JSONObject;

/** HTTP and OAuth PKCE client for Breeze Cloud accounts and library synchronization. */
public final class CloudAccountClient {
    private static final MediaType JSON_MEDIA = MediaType.parse("application/json; charset=utf-8");
    private static final SecureRandom RANDOM = new SecureRandom();
    private static final String USER_CODE_REGEX = "^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$";
    private static final String INVITE_CODE_REGEX = "^[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{8}$";
    private static final Object REFRESH_LOCK = new Object();
    public static final String REDIRECT_URI = "breeze://auth/callback";

    private final Context context;
    private final CloudAccountStore store;
    private final BackupCodesVault vault;
    private final OkHttpClient http;

    public CloudAccountClient(Context context) {
        this(context, new CloudAccountStore(context));
    }

    public CloudAccountClient(Context context, CloudAccountStore store) {
        this(context, store, new BackupCodesVault(context));
    }

    public CloudAccountClient(Context context, CloudAccountStore store, BackupCodesVault vault) {
        this.context = context.getApplicationContext();
        this.store = store;
        this.vault = vault;
        this.http = new OkHttpClient.Builder()
                .connectTimeout(15, TimeUnit.SECONDS)
                .readTimeout(15, TimeUnit.SECONDS)
                .writeTimeout(15, TimeUnit.SECONDS)
                .build();
    }

    public static String resolveBase(Context context) {
        CloudAccountStore store = new CloudAccountStore(context);
        return resolveBase(store);
    }

    public static String resolveBase(CloudAccountStore store) {
        String raw = store.apiBaseOverride();
        if (raw == null || raw.isEmpty()) raw = BuildConfig.CLOUD_API_BASE;
        if (raw == null) return "";
        String trimmed = raw.trim().replaceAll("/+$", "");
        if (trimmed.isEmpty()) return "";
        try {
            return validateEndpointBase(trimmed);
        } catch (IllegalArgumentException invalid) {
            return "";
        }
    }

    public static String validateEndpointBase(String raw) {
        if (raw == null || raw.trim().isEmpty()) throw new IllegalArgumentException("Cloud server URL is empty.");
        URI uri;
        try {
            uri = new URI(raw.trim().replaceAll("/+$", ""));
        } catch (Exception e) {
            throw new IllegalArgumentException("Invalid Breeze Cloud URL.");
        }
        String scheme = uri.getScheme() == null ? "" : uri.getScheme().toLowerCase(Locale.ROOT);
        String host = uri.getHost() == null ? "" : uri.getHost().toLowerCase(Locale.ROOT);
        boolean isLoopback = "http".equals(scheme) && ("127.0.0.1".equals(host) || "localhost".equals(host));
        if (!"https".equals(scheme) && !isLoopback) {
            throw new IllegalArgumentException("Breeze Cloud requires an HTTPS server address.");
        }
        if (uri.getUserInfo() != null || uri.getFragment() != null || uri.getQuery() != null || host.isEmpty()) {
            throw new IllegalArgumentException("Invalid Breeze Cloud URL.");
        }
        return scheme + "://" + host + (uri.getPort() < 0 ? "" : ":" + uri.getPort());
    }

    public static String generatePkceVerifier() {
        byte[] bytes = new byte[32];
        RANDOM.nextBytes(bytes);
        return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
    }

    public static String pkceS256Challenge(String verifier) {
        try {
            MessageDigest sha256 = MessageDigest.getInstance("SHA-256");
            byte[] digest = sha256.digest(verifier.getBytes(StandardCharsets.UTF_8));
            return Base64.getUrlEncoder().withoutPadding().encodeToString(digest);
        } catch (Exception e) {
            throw new IllegalStateException("SHA-256 is unavailable.", e);
        }
    }

    public static JSONObject parseDeepLink(Uri uri) {
        if (uri == null || !"breeze".equalsIgnoreCase(uri.getScheme())) return null;
        String host = uri.getHost() == null ? "" : uri.getHost().toLowerCase(Locale.ROOT);
        if ("auth".equals(host)) {
            String path = uri.getPath() == null ? "" : uri.getPath();
            if (!"/callback".equals(path)) return null;
            String ticket = uri.getQueryParameter("ticket");
            String state = uri.getQueryParameter("state");
            if (ticket == null || ticket.isEmpty() || state == null || state.isEmpty()) return null;
            return PlaybackService.object(
                    "type", "cloudDeepLink",
                    "kind", "auth-callback",
                    "ticket", ticket,
                    "state", state
            );
        }
        if ("tv-auth".equals(host)) {
            String raw = uri.getQueryParameter("code");
            String code = raw == null ? "" : raw.toUpperCase(Locale.ROOT).replaceAll("[^A-Z0-9]", "");
            if (!code.isEmpty() && !code.matches(USER_CODE_REGEX)) return null;
            return PlaybackService.object(
                    "type", "cloudDeepLink",
                    "kind", "tv-auth",
                    "code", code
            );
        }
        if ("invite".equals(host)) {
            // breeze://invite?code=K7NP4X2M from an invite link page.
            String raw = uri.getQueryParameter("code");
            String code = raw == null ? "" : raw.toUpperCase(Locale.ROOT).replaceAll("[^A-Z0-9]", "");
            if (!code.matches(INVITE_CODE_REGEX)) return null;
            return PlaybackService.object(
                    "type", "cloudDeepLink",
                    "kind", "invite",
                    "code", code
            );
        }
        if ("together".equals(host)) {
            String rawPath = uri.getPath() == null ? "" : uri.getPath().replaceAll("^/+|/+$", "");
            String raw = !rawPath.isEmpty() ? rawPath : uri.getQueryParameter("code");
            String code = raw == null ? "" : raw.toUpperCase(Locale.ROOT).replaceAll("[^A-Z0-9]", "");
            if (!code.matches(USER_CODE_REGEX)) return null;
            return PlaybackService.object(
                    "type", "togetherDeepLink",
                    "code", code
            );
        }
        return null;
    }

    public static String parseTogetherCode(String rawInput) {
        if (rawInput == null) throw new IllegalArgumentException("Scan the Breeze Together QR code shown by the host.");
        String trimmed = rawInput.trim();
        if (trimmed.isEmpty() || trimmed.length() > 1024) {
            throw new IllegalArgumentException("This QR code is not a Breeze Together invite.");
        }
        String direct = trimmed.toUpperCase(Locale.ROOT).replaceAll("[^A-Z0-9]", "");
        if (!trimmed.contains("://") && direct.matches(USER_CODE_REGEX)) {
            return direct;
        }
        Uri uri = Uri.parse(trimmed);
        String scheme = uri.getScheme() == null ? "" : uri.getScheme().toLowerCase(Locale.ROOT);
        String host = uri.getHost() == null ? "" : uri.getHost().toLowerCase(Locale.ROOT);
        String path = uri.getPath() == null ? "" : uri.getPath();
        String extracted = "";
        if ("breeze".equals(scheme) && "together".equals(host)) {
            String p = path.replaceAll("^/+|/+$", "");
            extracted = !p.isEmpty() ? p : (uri.getQueryParameter("code") == null ? "" : uri.getQueryParameter("code"));
        } else if ("https".equals(scheme) && path.startsWith("/together/")) {
            extracted = path.substring("/together/".length()).replaceAll("/+$", "");
        } else {
            throw new IllegalArgumentException("This QR code is not a Breeze Together invite.");
        }
        String normalized = extracted.toUpperCase(Locale.ROOT).replaceAll("[^A-Z0-9]", "");
        if (!normalized.matches(USER_CODE_REGEX)) {
            throw new IllegalArgumentException("This QR code does not contain a valid session code.");
        }
        return normalized;
    }

    public static String parseTvAuthCode(String rawInput) {
        if (rawInput == null) throw new IllegalArgumentException("Scan the TV sign-in QR code shown in Breeze on your TV.");
        String trimmed = rawInput.trim();
        if (trimmed.isEmpty() || trimmed.length() > 1024) {
            throw new IllegalArgumentException("This QR code is not a Breeze TV sign-in code.");
        }
        String direct = trimmed.toUpperCase(Locale.ROOT).replaceAll("[^A-Z0-9]", "");
        if (!trimmed.contains("://") && direct.matches(USER_CODE_REGEX)) {
            return direct;
        }
        Uri uri = Uri.parse(trimmed);
        String scheme = uri.getScheme() == null ? "" : uri.getScheme().toLowerCase(Locale.ROOT);
        String host = uri.getHost() == null ? "" : uri.getHost().toLowerCase(Locale.ROOT);
        String path = uri.getPath() == null ? "" : uri.getPath();
        boolean isBreezeTv = "breeze".equals(scheme) && "tv-auth".equals(host);
        boolean isActivateHttps = "https".equals(scheme) && "/activate".equals(path);
        if (!isBreezeTv && !isActivateHttps) {
            throw new IllegalArgumentException("This QR code is not a Breeze TV sign-in link.");
        }
        String codeParam = uri.getQueryParameter("code");
        String normalized = codeParam == null ? "" : codeParam.toUpperCase(Locale.ROOT).replaceAll("[^A-Z0-9]", "");
        if (!normalized.matches(USER_CODE_REGEX)) {
            throw new IllegalArgumentException("This QR code does not contain a valid 6-character TV code.");
        }
        return normalized;
    }

    public JSONObject handleAuth(JSONObject payload) throws Exception {
        String action = payload.optString("action", "status");
        String base = resolveBase(store);
        switch (action) {
            case "status": {
                boolean configured = !base.isEmpty();
                boolean googleEnabled = configured && BuildConfig.CLOUD_GOOGLE_ENABLED;
                return store.publicStatusJson(configured, googleEnabled);
            }
            case "register": {
                ensureConfigured(base);
                JSONObject res = requestJson(base + "/v1/auth/register", "POST", null,
                        PlaybackService.object(
                                "email", payload.optString("email"),
                                "password", payload.optString("password"),
                                "displayName", payload.optString("displayName"),
                                "inviteCode", payload.optString("inviteCode"),
                                "deviceName", payload.optString("deviceName", defaultDeviceName()),
                                "platform", payload.optString("platform", "android-phone")
                        ));
                JSONObject user = res.getJSONObject("user");
                store.saveSession(res.getString("accessToken"), res.getString("refreshToken"), user);
                JSONObject result = publicAuthResult(user);
                JSONArray codes = res.optJSONArray("backupCodes");
                if (codes != null && codes.length() > 0) {
                    long createdAt = res.optLong("backupCodesCreatedAt");
                    keepBackupCodes(user.optString("id"), user.optString("email"), createdAt, codes);
                    result.put("backupCodes", codes).put("backupCodesCreatedAt", createdAt);
                }
                return result;
            }
            case "backupStatus": {
                ensureConfigured(base);
                ensureSignedIn();
                return requestAuthenticated(base, "/v1/auth/backup-codes", "GET", null);
            }
            case "backupLocal": {
                return vault.local(payload.optString("email"));
            }
            case "backupRegenerate": {
                ensureConfigured(base);
                ensureSignedIn();
                // 0.6.54: after the fingerprint/PIN prompt the app proves ownership with a saved code instead of the password.
                JSONObject proof = payload.optString("backupCode").isEmpty()
                        ? PlaybackService.object("currentPassword", payload.optString("currentPassword"))
                        : PlaybackService.object("backupCode", payload.optString("backupCode"));
                JSONObject res = requestAuthenticated(base, "/v1/auth/backup-codes", "POST", proof);
                JSONObject user = store.user();
                keepBackupCodes(user == null ? "" : user.optString("id"), user == null ? payload.optString("email") : user.optString("email"),
                        res.optLong("createdAt"), res.optJSONArray("codes"));
                return res;
            }
            case "changePassword": {
                ensureConfigured(base);
                ensureSignedIn();
                return requestAuthenticated(base, "/v1/auth/change-password", "POST",
                        PlaybackService.object("currentPassword", payload.optString("currentPassword"),
                                "newPassword", payload.optString("newPassword")));
            }
            case "resetPassword": {
                ensureConfigured(base);
                String email = payload.optString("email");
                String code = payload.optString("code");
                JSONObject res = requestJson(base + "/v1/auth/reset-password", "POST", null,
                        PlaybackService.object(
                                "email", email,
                                "code", code,
                                "newPassword", payload.optString("newPassword"),
                                "deviceName", payload.optString("deviceName", defaultDeviceName()),
                                "platform", payload.optString("platform", "android-phone")
                        ));
                JSONObject user = res.getJSONObject("user");
                store.saveSession(res.getString("accessToken"), res.getString("refreshToken"), user);
                if ("backup-code".equals(res.optString("via"))) vault.markUsed(email, code);
                return publicAuthResult(user)
                        .put("via", res.optString("via"))
                        .put("backupCodesLeft", res.optInt("backupCodesLeft"));
            }
            case "login": {
                ensureConfigured(base);
                JSONObject res = requestJson(base + "/v1/auth/login", "POST", null,
                        PlaybackService.object(
                                "email", payload.optString("email"),
                                "password", payload.optString("password"),
                                "deviceName", payload.optString("deviceName", defaultDeviceName()),
                                "platform", payload.optString("platform", "android-phone")
                        ));
                store.saveSession(res.getString("accessToken"), res.getString("refreshToken"), res.getJSONObject("user"));
                return publicAuthResult(res.getJSONObject("user"));
            }
            case "googleStart": {
                ensureConfigured(base);
                String verifier = generatePkceVerifier();
                String challenge = pkceS256Challenge(verifier);
                JSONObject res = requestJson(base + "/v1/auth/google/start", "POST", null,
                        PlaybackService.object(
                                "codeChallenge", challenge,
                                "redirectUri", REDIRECT_URI,
                                "inviteCode", payload.optString("inviteCode"),
                                "deviceName", payload.optString("deviceName", defaultDeviceName()),
                                "platform", payload.optString("platform", "android-phone")
                        ));
                String state = res.getString("state");
                String authorizeUrl = res.getString("authorizeUrl");
                if (!authorizeUrl.startsWith("https://accounts.google.com/")) {
                    throw new IllegalStateException("Unexpected Google authorization URL.");
                }
                store.savePendingPkce(state, verifier);
                return PlaybackService.object("authorizeUrl", authorizeUrl, "state", state);
            }
            case "googleExchange": {
                ensureConfigured(base);
                String ticket = payload.optString("ticket");
                String state = payload.optString("state");
                String verifier = store.takePkceVerifier(state);
                if (verifier.isEmpty()) {
                    throw new IllegalStateException("Google sign-in session expired. Please try again.");
                }
                JSONObject res = requestJson(base + "/v1/auth/google/exchange", "POST", null,
                        PlaybackService.object("ticket", ticket, "state", state, "codeVerifier", verifier));
                store.saveSession(res.getString("accessToken"), res.getString("refreshToken"), res.getJSONObject("user"));
                return publicAuthResult(res.getJSONObject("user"));
            }
            case "deviceStart": {
                ensureConfigured(base);
                return requestJson(base + "/v1/auth/device/start", "POST", null,
                        PlaybackService.object("deviceName", payload.optString("deviceName", "Android TV")));
            }
            case "devicePoll": {
                ensureConfigured(base);
                HttpResult raw = executeHttp(base + "/v1/auth/device/poll", "POST", null,
                        PlaybackService.object("deviceCode", payload.optString("deviceCode")));
                if (raw.status == 202 || raw.status == 410) {
                    return raw.json;
                }
                if (raw.status >= 200 && raw.status < 300) {
                    if ("approved".equals(raw.json.optString("status")) && raw.json.has("user")) {
                        store.saveSession(raw.json.getString("accessToken"), raw.json.getString("refreshToken"), raw.json.getJSONObject("user"));
                        return PlaybackService.object("status", "approved", "user", raw.json.getJSONObject("user"));
                    }
                    return raw.json;
                }
                throw new IllegalStateException(raw.json.optString("error", "Could not check TV sign-in status."));
            }
            case "updateUsername": {
                ensureConfigured(base);
                ensureSignedIn();
                HttpResult res = executeAuthenticatedWithRefresh(base, "/v1/auth/me", "PUT",
                        PlaybackService.object("userId", payload.getString("userId"), "displayName", payload.getString("displayName")));
                if (res.status != 200 && !(res.status == 429 && res.json.optBoolean("cooldown"))) {
                    throw new IllegalStateException(res.json.optString("error", "Could not update username."));
                }
                store.updateUser(res.json.getJSONObject("user"));
                return res.json;
            }
            case "deviceApprove": {
                ensureConfigured(base);
                ensureSignedIn();
                return requestAuthenticated(base, "/v1/auth/device/approve", "POST",
                        PlaybackService.object("userCode", payload.optString("userCode")));
            }
            case "devicesList": {
                ensureConfigured(base);
                ensureSignedIn();
                return requestAuthenticated(base, "/v1/devices", "GET", null);
            }
            case "deviceRename": {
                ensureConfigured(base);
                ensureSignedIn();
                String deviceId = payload.optString("deviceId", "").trim();
                if (deviceId.isEmpty()) throw new IllegalArgumentException("Device ID is required.");
                return requestAuthenticated(base, "/v1/devices/" + Uri.encode(deviceId), "PATCH",
                        PlaybackService.object("deviceName", payload.optString("deviceName", "")));
            }
            case "deviceRemove": {
                ensureConfigured(base);
                ensureSignedIn();
                String deviceId = payload.optString("deviceId", "").trim();
                if (deviceId.isEmpty()) throw new IllegalArgumentException("Device ID is required.");
                return requestAuthenticated(base, "/v1/devices/" + Uri.encode(deviceId), "DELETE", null);
            }
            case "deviceTicket": {
                ensureConfigured(base);
                ensureSignedIn();
                return requestAuthenticated(base, "/v1/devices/ticket", "POST", new JSONObject());
            }
            case "logout": {
                String refresh = store.refreshToken();
                store.clearSession();
                if (!base.isEmpty() && !refresh.isEmpty()) {
                    try {
                        executeHttp(base + "/v1/auth/logout", "POST", null,
                                PlaybackService.object("refreshToken", refresh));
                    } catch (Exception ignored) { }
                }
                return PlaybackService.object("ok", true);
            }
            default:
                throw new IllegalArgumentException("Unsupported account action.");
        }
    }

    public JSONObject handleSync(JSONObject payload) throws Exception {
        String action = payload.optString("action", "pull");
        String base = resolveBase(store);
        ensureConfigured(base);
        ensureSignedIn();

        try {
            if ("pull".equals(action)) {
                JSONObject result = requestAuthenticated(base, "/v1/sync/library", "GET", null);
                store.updateUser(result.optJSONObject("user"));
                return result;
            }
            if ("push".equals(action)) {
                JSONObject doc = payload.optJSONObject("document");
                if (doc == null) throw new IllegalArgumentException("Missing library document.");
                int baseRev = payload.optInt("baseRevision", 0);
                HttpResult res = executeAuthenticatedWithRefresh(base, "/v1/sync/library", "PUT",
                        PlaybackService.object(
                                "baseRevision", baseRev,
                                "deviceId", store.deviceId(),
                                "deviceName", defaultDeviceName(),
                                "document", doc
                        ));
                if (res.status == 409) {
                    return res.json;
                }
                if (res.status < 200 || res.status >= 300) {
                    throw new IllegalStateException(res.json.optString("error", "Sync upload failed."));
                }
                return res.json;
            }
            throw new IllegalArgumentException("Unsupported sync action.");
        } catch (SessionExpiredException expired) {
            return PlaybackService.object("sessionExpired", true);
        }
    }

    private JSONObject requestAuthenticated(String base, String path, String method, JSONObject body) throws Exception {
        HttpResult res = executeAuthenticatedWithRefresh(base, path, method, body);
        if (res.status < 200 || res.status >= 300) {
            throw new IllegalStateException(res.json.optString("error", "Request failed (" + res.status + ")"));
        }
        return res.json;
    }

    private HttpResult executeAuthenticatedWithRefresh(String base, String path, String method, JSONObject body) throws Exception {
        String access = store.accessToken();
        HttpResult first = access.isEmpty()
                ? new HttpResult(401, new JSONObject())
                : executeHttp(base + path, method, access, body);
        if (first.status != 401) return first;

        String retryAccess;
        synchronized (REFRESH_LOCK) {
            String currentAccess = store.accessToken();
            if (!currentAccess.isEmpty() && !currentAccess.equals(access)) {
                retryAccess = currentAccess;
            } else {
                String refresh = store.refreshToken();
                if (refresh.isEmpty()) {
                    store.clearSession();
                    throw new SessionExpiredException();
                }
                // 0.6.67: each renewal's outcome is logged (never the tokens), so a later sign-out can be traced.
                HttpResult refreshed;
                try {
                    refreshed = executeHttp(base + "/v1/auth/refresh", "POST", null,
                            PlaybackService.object("refreshToken", refresh));
                } catch (IOException unreachable) {
                    android.util.Log.w("BreezeCloud", "Session refresh did not complete (" + unreachable.getClass().getSimpleName() + "); still signed in, retrying later");
                    throw unreachable;
                }
                if (refreshed.status < 200 || refreshed.status >= 300 || !refreshed.json.has("accessToken")) {
                    if (refreshed.status == 401) {
                        android.util.Log.w("BreezeCloud", "Session refresh rejected (401) for " + path + "; signing out");
                        if (refresh.equals(store.refreshToken())) store.clearSession();
                        throw new SessionExpiredException();
                    }
                    android.util.Log.w("BreezeCloud", "Session refresh failed (" + refreshed.status + ") for " + path + "; still signed in");
                    throw new IllegalStateException(refreshed.json.optString("error", "Could not refresh session."));
                }
                android.util.Log.i("BreezeCloud", "Session refreshed for " + path);
                String newAccess = refreshed.json.getString("accessToken");
                String newRefresh = refreshed.json.getString("refreshToken");
                JSONObject user = refreshed.json.getJSONObject("user");
                store.saveSession(newAccess, newRefresh, user);
                retryAccess = newAccess;
            }
        }
        return executeHttp(base + path, method, retryAccess, body);
    }

    private JSONObject requestJson(String url, String method, String bearer, JSONObject body) throws Exception {
        HttpResult res = executeHttp(url, method, bearer, body);
        if (res.status < 200 || res.status >= 300) {
            throw new IllegalStateException(res.json.optString("error", "Request failed (" + res.status + ")"));
        }
        return res.json;
    }

    private HttpResult executeHttp(String url, String method, String bearer, JSONObject body) throws IOException {
        Request.Builder builder = new Request.Builder().url(url);
        if (bearer != null && !bearer.isEmpty()) {
            builder.header("Authorization", "Bearer " + bearer);
        }
        if ("GET".equals(method)) {
            builder.get();
        } else {
            RequestBody reqBody = RequestBody.create(body == null ? "{}" : body.toString(), JSON_MEDIA);
            builder.method(method, reqBody);
        }
        try (Response response = http.newCall(builder.build()).execute()) {
            String raw = response.body() != null ? response.body().string() : "{}";
            JSONObject parsed;
            try {
                parsed = raw.isEmpty() ? new JSONObject() : new JSONObject(raw);
            } catch (Exception ignored) {
                parsed = PlaybackService.object("error", raw);
            }
            return new HttpResult(response.code(), parsed);
        }
    }

    /** 0.6.46: sends a "Report a problem" submission; linked to the account when signed in. */
    public JSONObject sendReport(JSONObject payload) throws Exception {
        String base = resolveBase(store);
        ensureConfigured(base);
        if (payload.optString("description").trim().length() < 3) throw new IllegalArgumentException("Describe what is happening.");
        HttpResult res = executeHttp(base + "/v1/reports", "POST", store.accessToken(), BugReport.body(context, payload));
        if (res.status < 200 || res.status >= 300) {
            throw new IllegalStateException(res.json.optString("error", "Could not send the report (" + res.status + ")."));
        }
        return res.json;
    }

    /** Keeps a copy on this phone. A failure here must never undo the sign-up: the codes are still on screen. */
    private void keepBackupCodes(String userId, String email, long createdAt, JSONArray codes) {
        try {
            vault.save(userId, email, createdAt, codes);
        } catch (Exception error) {
            android.util.Log.w("BreezeAccount", "Backup codes could not be kept on this phone: " + error.getClass().getSimpleName());
        }
    }

    private JSONObject publicAuthResult(JSONObject user) {
        return PlaybackService.object("signedIn", true, "user", user);
    }

    private void ensureConfigured(String base) {
        if (base == null || base.isEmpty()) {
            throw new IllegalStateException("Cloud accounts are not configured in this build yet.");
        }
    }

    private void ensureSignedIn() {
        if (!store.isSignedIn()) {
            throw new IllegalStateException("Sign in first to sync your Breeze library.");
        }
    }

    private String defaultDeviceName() {
        String model = android.os.Build.MODEL;
        return model != null && !model.trim().isEmpty() ? model.trim() : "Android";
    }

    private static final class HttpResult {
        final int status;
        final JSONObject json;
        HttpResult(int status, JSONObject json) {
            this.status = status;
            this.json = json;
        }
    }

    private static final class SessionExpiredException extends Exception { }
}
