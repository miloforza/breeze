package app.melo.music;

import android.content.Context;
import android.content.SharedPreferences;
import java.util.UUID;
import org.json.JSONObject;

/** Stores Breeze Cloud session credentials locally in private app preferences. */
public final class CloudAccountStore {
    private static final String PREFS = "breeze_cloud_account";
    private static final String KEY_ACCESS = "access_token";
    private static final String KEY_REFRESH = "refresh_token";
    private static final String KEY_USER = "user_json";
    private static final String KEY_DEVICE_ID = "device_id";
    private static final String KEY_PKCE_STATE = "pending_pkce_state";
    private static final String KEY_PKCE_VERIFIER = "pending_pkce_verifier";
    private static final String KEY_API_BASE = "api_base_override";

    private final SharedPreferences prefs;

    public CloudAccountStore(Context context) {
        this.prefs = context.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    public synchronized String deviceId() {
        String existing = prefs.getString(KEY_DEVICE_ID, "");
        if (existing != null && !existing.isEmpty()) return existing;
        String generated = UUID.randomUUID().toString();
        prefs.edit().putString(KEY_DEVICE_ID, generated).apply();
        return generated;
    }

    public synchronized void saveSession(String accessToken, String refreshToken, JSONObject user) {
        prefs.edit()
                .putString(KEY_ACCESS, accessToken == null ? "" : accessToken)
                .putString(KEY_REFRESH, refreshToken == null ? "" : refreshToken)
                .putString(KEY_USER, user == null ? "" : user.toString())
                .commit();
    }

    public synchronized void updateUser(JSONObject profile) {
        JSONObject current = user();
        if (profile != null && current != null && current.optString("id").equals(profile.optString("id"))) {
            prefs.edit().putString(KEY_USER, profile.toString()).commit();
        }
    }

    public synchronized void clearSession() {
        prefs.edit()
                .remove(KEY_ACCESS)
                .remove(KEY_REFRESH)
                .remove(KEY_USER)
                .remove(KEY_PKCE_STATE)
                .remove(KEY_PKCE_VERIFIER)
                .commit();
    }

    public synchronized String accessToken() {
        return prefs.getString(KEY_ACCESS, "");
    }

    public synchronized String refreshToken() {
        return prefs.getString(KEY_REFRESH, "");
    }

    public synchronized JSONObject user() {
        String raw = prefs.getString(KEY_USER, "");
        if (raw == null || raw.isEmpty()) return null;
        try {
            return new JSONObject(raw);
        } catch (Exception ignored) {
            return null;
        }
    }

    public synchronized boolean isSignedIn() {
        return !refreshToken().isEmpty() && user() != null;
    }

    public synchronized void savePendingPkce(String state, String verifier) {
        prefs.edit()
                .putString(KEY_PKCE_STATE, state == null ? "" : state)
                .putString(KEY_PKCE_VERIFIER, verifier == null ? "" : verifier)
                .commit();
    }

    public synchronized String takePkceVerifier(String expectedState) {
        String savedState = prefs.getString(KEY_PKCE_STATE, "");
        String verifier = prefs.getString(KEY_PKCE_VERIFIER, "");
        prefs.edit().remove(KEY_PKCE_STATE).remove(KEY_PKCE_VERIFIER).commit();
        if (expectedState == null || expectedState.isEmpty() || !expectedState.equals(savedState) || verifier.isEmpty()) {
            return "";
        }
        return verifier;
    }

    public synchronized void setApiBaseOverride(String baseUrl) {
        if (baseUrl == null || baseUrl.trim().isEmpty()) {
            prefs.edit().remove(KEY_API_BASE).commit();
        } else {
            prefs.edit().putString(KEY_API_BASE, baseUrl.trim()).commit();
        }
    }

    public synchronized String apiBaseOverride() {
        return prefs.getString(KEY_API_BASE, "");
    }

    public synchronized JSONObject publicStatusJson(boolean configured, boolean googleEnabled) {
        JSONObject userObj = user();
        boolean signedIn = !refreshToken().isEmpty() && userObj != null;
        return PlaybackService.object(
                "signedIn", signedIn,
                "configured", configured,
                "googleEnabled", googleEnabled,
                "deviceId", deviceId(),
                "user", signedIn && userObj != null ? userObj : JSONObject.NULL
        );
    }
}
