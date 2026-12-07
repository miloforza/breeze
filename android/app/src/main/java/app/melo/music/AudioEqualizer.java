package app.melo.music;

import android.content.Context;
import android.content.SharedPreferences;
import android.media.audiofx.Equalizer;
import android.util.Log;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.Map;
import org.json.JSONArray;
import org.json.JSONObject;

/** Fail-safe 5-band hardware equalizer attached to ExoPlayer's audio session ID. */
final class AudioEqualizer {
    static final int BAND_COUNT = 5;
    static final int MIN_DB = -12;
    static final int MAX_DB = 12;
    static final int[] BAND_FREQUENCIES_HZ = { 60, 230, 910, 3600, 14000 };
    static final String[] BAND_LABELS = { "60 Hz", "230 Hz", "910 Hz", "3.6 kHz", "14 kHz" };

    private static final String PREF_ENABLED = "eq_enabled";
    private static final String PREF_PRESET = "eq_preset";
    private static final String PREF_BANDS = "eq_bands";
    private static final Map<String, int[]> PRESETS = new LinkedHashMap<>();

    static {
        PRESETS.put("flat", new int[] { 0, 0, 0, 0, 0 });
        PRESETS.put("bass", new int[] { 6, 4, 0, 0, 1 });
        PRESETS.put("vocal", new int[] { -2, 0, 4, 5, 2 });
        PRESETS.put("acoustic", new int[] { 3, 2, 1, 3, 4 });
        PRESETS.put("rock", new int[] { 5, 2, -1, 3, 5 });
        PRESETS.put("electronic", new int[] { 6, 3, 0, 2, 5 });
    }

    interface EffectBackend {
        int bandCount();
        int centerFreqHz(int bandIndex);
        short[] levelRangeMillibels();
        void setBandLevel(int bandIndex, short millibels);
        void setEnabled(boolean enabled);
        void release();
    }

    interface BackendFactory {
        EffectBackend create(int audioSessionId) throws Throwable;
    }

    private static final class PlatformBackend implements EffectBackend {
        private final Equalizer equalizer;

        PlatformBackend(int audioSessionId) {
            this.equalizer = new Equalizer(0, audioSessionId);
        }

        @Override public int bandCount() {
            return Math.max(0, equalizer.getNumberOfBands());
        }

        @Override public int centerFreqHz(int bandIndex) {
            return Math.max(1, equalizer.getCenterFreq((short) bandIndex) / 1000);
        }

        @Override public short[] levelRangeMillibels() {
            short[] range = equalizer.getBandLevelRange();
            if (range == null || range.length < 2 || range[0] >= range[1]) {
                return new short[] { -1500, 1500 };
            }
            return range;
        }

        @Override public void setBandLevel(int bandIndex, short millibels) {
            equalizer.setBandLevel((short) bandIndex, millibels);
        }

        @Override public void setEnabled(boolean enabled) {
            equalizer.setEnabled(enabled);
        }

        @Override public void release() {
            equalizer.release();
        }
    }

    private final SharedPreferences prefs;
    private final BackendFactory backendFactory;
    private final int[] bands = new int[BAND_COUNT];
    private boolean enabled;
    private String preset = "flat";
    private int attachedSessionId;
    private EffectBackend backend;
    private boolean hardwareFailed;

    AudioEqualizer(Context context) {
        this(context == null ? null : context.getSharedPreferences("playback", Context.MODE_PRIVATE),
                PlatformBackend::new);
    }

    AudioEqualizer(SharedPreferences prefs, BackendFactory backendFactory) {
        this.prefs = prefs;
        this.backendFactory = backendFactory == null ? PlatformBackend::new : backendFactory;
        restore();
    }

    static int[] presetBands(String name) {
        int[] values = PRESETS.get(name);
        return values == null ? null : Arrays.copyOf(values, BAND_COUNT);
    }

    static String matchingPreset(int[] values) {
        for (Map.Entry<String, int[]> entry : PRESETS.entrySet()) {
            if (Arrays.equals(entry.getValue(), values)) return entry.getKey();
        }
        return "custom";
    }

    static int clampDb(int value) {
        return Math.max(MIN_DB, Math.min(MAX_DB, value));
    }

    static double interpolateDb(int targetHz, int[] bandsDb) {
        if (targetHz <= BAND_FREQUENCIES_HZ[0]) return bandsDb[0];
        int last = BAND_COUNT - 1;
        if (targetHz >= BAND_FREQUENCIES_HZ[last]) return bandsDb[last];
        double logTarget = Math.log(targetHz);
        for (int i = 0; i < last; i++) {
            int low = BAND_FREQUENCIES_HZ[i];
            int high = BAND_FREQUENCIES_HZ[i + 1];
            if (targetHz <= high) {
                double logLow = Math.log(low);
                double logHigh = Math.log(high);
                double fraction = (logTarget - logLow) / Math.max(1e-6, logHigh - logLow);
                return bandsDb[i] + (bandsDb[i + 1] - bandsDb[i]) * fraction;
            }
        }
        return bandsDb[last];
    }

    private void restore() {
        if (prefs == null) return;
        enabled = prefs.getBoolean(PREF_ENABLED, false);
        String savedPreset = prefs.getString(PREF_PRESET, "flat");
        preset = PRESETS.containsKey(savedPreset) || "custom".equals(savedPreset) ? savedPreset : "flat";
        String rawBands = prefs.getString(PREF_BANDS, "");
        if (!rawBands.isEmpty()) {
            String[] parts = rawBands.split(",");
            for (int i = 0; i < BAND_COUNT && i < parts.length; i++) {
                try { bands[i] = clampDb(Integer.parseInt(parts[i].trim())); }
                catch (NumberFormatException ignored) { bands[i] = 0; }
            }
        } else if (PRESETS.containsKey(preset)) {
            System.arraycopy(PRESETS.get(preset), 0, bands, 0, BAND_COUNT);
        }
    }

    private void save() {
        if (prefs == null) return;
        StringBuilder encoded = new StringBuilder();
        for (int i = 0; i < BAND_COUNT; i++) {
            if (i > 0) encoded.append(',');
            encoded.append(bands[i]);
        }
        prefs.edit()
                .putBoolean(PREF_ENABLED, enabled)
                .putString(PREF_PRESET, preset)
                .putString(PREF_BANDS, encoded.toString())
                .apply();
    }

    synchronized void attach(int audioSessionId) {
        if (audioSessionId <= 0) return;
        if (audioSessionId == attachedSessionId && (backend != null || hardwareFailed)) {
            applyToBackend();
            return;
        }
        releaseBackend();
        attachedSessionId = audioSessionId;
        hardwareFailed = false;
        try {
            backend = backendFactory.create(audioSessionId);
            applyToBackend();
        } catch (Throwable unavailable) {
            hardwareFailed = true;
            releaseBackend();
            Log.w("BreezePlayback", "Hardware equalizer unavailable for audio session " + audioSessionId
                    + ": " + unavailable.getClass().getSimpleName());
        }
    }

    synchronized void applyPayload(JSONObject payload) {
        if (payload == null) return;
        if (payload.has("enabled")) enabled = payload.optBoolean("enabled", enabled);

        String requestedPreset = payload.optString("preset", "");
        JSONArray requestedBands = payload.optJSONArray("bands");
        if (!requestedPreset.isEmpty() && PRESETS.containsKey(requestedPreset) && requestedBands == null) {
            preset = requestedPreset;
            System.arraycopy(PRESETS.get(requestedPreset), 0, bands, 0, BAND_COUNT);
        } else if (requestedBands != null) {
            for (int i = 0; i < BAND_COUNT; i++) {
                if (i < requestedBands.length()) {
                    bands[i] = clampDb((int) Math.round(requestedBands.optDouble(i, bands[i])));
                }
            }
            preset = PRESETS.containsKey(requestedPreset) && Arrays.equals(PRESETS.get(requestedPreset), bands)
                    ? requestedPreset
                    : matchingPreset(bands);
        } else if ("custom".equals(requestedPreset)) {
            preset = "custom";
        }
        save();
        applyToBackend();
    }

    private void applyToBackend() {
        if (backend == null) return;
        try {
            int hwBands = backend.bandCount();
            short[] range = backend.levelRangeMillibels();
            short minMb = range[0];
            short maxMb = range[1];
            if (enabled && hwBands > 0) {
                for (int i = 0; i < hwBands; i++) {
                    int centerHz = backend.centerFreqHz(i);
                    double targetDb = interpolateDb(centerHz, bands);
                    int targetMb = (int) Math.round(targetDb * 100.0);
                    short clamped = (short) Math.max(minMb, Math.min(maxMb, targetMb));
                    backend.setBandLevel(i, clamped);
                }
            }
            backend.setEnabled(enabled);
        } catch (Throwable failure) {
            hardwareFailed = true;
            releaseBackend();
            Log.w("BreezePlayback", "Equalizer update failed; keeping clean audio path", failure);
        }
    }

    private void releaseBackend() {
        if (backend != null) {
            try { backend.release(); } catch (Throwable ignored) { }
            backend = null;
        }
    }

    synchronized void release() {
        releaseBackend();
        attachedSessionId = 0;
    }

    synchronized boolean isEnabled() {
        return enabled;
    }

    synchronized String getPreset() {
        return preset;
    }

    synchronized int[] getBands() {
        return Arrays.copyOf(bands, BAND_COUNT);
    }

    synchronized boolean isHardwareFailed() {
        return hardwareFailed;
    }

    synchronized JSONObject toJson() {
        JSONArray bandArray = new JSONArray();
        for (int b : bands) bandArray.put(b);
        return PlaybackService.object(
                "enabled", enabled,
                "preset", preset,
                "bands", bandArray,
                "available", !hardwareFailed,
                "active", enabled && backend != null && !hardwareFailed);
    }
}
