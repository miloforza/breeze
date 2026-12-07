package app.melo.music;

import android.content.Context;
import android.content.SharedPreferences;
import android.media.audiofx.DynamicsProcessing;
import android.media.audiofx.Equalizer;
import android.os.Build;
import android.util.Log;
import androidx.annotation.RequiresApi;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.Map;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Fail-safe 10-band equalizer attached to ExoPlayer's audio session ID.
 * Uses DynamicsProcessing on API 28+ and falls back transparently to the 5-band platform Equalizer.
 */
final class AudioEqualizer {
    static final int BAND_COUNT = 10;
    static final int LEGACY_BAND_COUNT = 5;
    static final int MIN_DB = -12;
    static final int MAX_DB = 12;
    static final int[] LEGACY_BAND_FREQUENCIES_HZ = { 60, 230, 910, 3600, 14000 };
    static final int[] BAND_FREQUENCIES_HZ = { 31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000 };
    static final String[] BAND_LABELS = {
            "31 Hz", "62 Hz", "125 Hz", "250 Hz", "500 Hz",
            "1 kHz", "2 kHz", "4 kHz", "8 kHz", "16 kHz"
    };
    private static final float[] PRE_EQ_CUTOFF_HZ = {
            44f, 88f, 177f, 354f, 707f, 1414f, 2828f, 5657f, 11314f, 20000f
    };

    private static final String PREF_ENABLED = "eq_enabled";
    private static final String PREF_PRESET = "eq_preset";
    private static final String PREF_BANDS = "eq_bands";
    private static final Map<String, int[]> PRESETS = new LinkedHashMap<>();
    private static final Map<String, int[]> LEGACY_PRESETS = new LinkedHashMap<>();

    static {
        PRESETS.put("flat", new int[] { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 });
        PRESETS.put("bass", new int[] { 6, 6, 5, 3, 1, 0, 0, 0, 1, 1 });
        PRESETS.put("deep-bass", new int[] { 8, 7, 5, 2, 0, -1, 0, 1, 2, 2 });
        PRESETS.put("bass-reducer", new int[] { -6, -5, -4, -2, 0, 0, 1, 1, 0, 0 });
        PRESETS.put("vocal", new int[] { -2, -2, -1, 0, 2, 4, 5, 4, 2, 1 });
        PRESETS.put("acoustic", new int[] { 3, 3, 2, 2, 1, 1, 2, 3, 4, 4 });
        PRESETS.put("pop", new int[] { -1, 1, 3, 4, 3, 1, -1, 1, 2, 3 });
        PRESETS.put("rock", new int[] { 5, 5, 3, 1, -1, -1, 1, 3, 5, 5 });
        PRESETS.put("electronic", new int[] { 6, 6, 4, 2, 0, 0, 1, 2, 4, 5 });
        PRESETS.put("hip-hop", new int[] { 6, 5, 3, 1, -1, 0, 2, 1, 3, 4 });
        PRESETS.put("rnb", new int[] { 4, 6, 4, 1, -1, 1, 2, 2, 3, 4 });
        PRESETS.put("jazz", new int[] { 3, 2, 1, 2, -1, -1, 0, 2, 3, 4 });
        PRESETS.put("classical", new int[] { 4, 3, 2, 1, -1, -1, 0, 2, 4, 5 });
        PRESETS.put("metal", new int[] { 5, 4, 2, -2, -3, 0, 3, 5, 4, 3 });
        PRESETS.put("latin", new int[] { 4, 3, 1, 0, -1, 1, 2, 3, 4, 3 });
        PRESETS.put("lounge", new int[] { -2, -1, 1, 2, 3, 2, 0, -1, 1, 2 });
        PRESETS.put("treble", new int[] { 0, 0, 0, 0, 0, 1, 3, 5, 6, 6 });
        PRESETS.put("late-night", new int[] { 4, 3, 2, 1, 0, 0, 1, 2, 3, 2 });
        PRESETS.put("spoken", new int[] { -4, -3, -1, 1, 4, 5, 4, 2, -1, -2 });

        LEGACY_PRESETS.put("flat", new int[] { 0, 0, 0, 0, 0 });
        LEGACY_PRESETS.put("bass", new int[] { 6, 4, 0, 0, 1 });
        LEGACY_PRESETS.put("vocal", new int[] { -2, 0, 4, 5, 2 });
        LEGACY_PRESETS.put("acoustic", new int[] { 3, 2, 1, 3, 4 });
        LEGACY_PRESETS.put("rock", new int[] { 5, 2, -1, 3, 5 });
        LEGACY_PRESETS.put("electronic", new int[] { 6, 3, 0, 2, 5 });
    }

    interface EffectBackend {
        int bandCount();
        int centerFreqHz(int bandIndex);
        short[] levelRangeMillibels();
        void setBandLevel(int bandIndex, short millibels);
        void setEnabled(boolean enabled);
        void release();
        default String backendName() { return "equalizer"; }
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

    @RequiresApi(28)
    private static final class DynamicsBackend implements EffectBackend {
        private final DynamicsProcessing dp;

        DynamicsBackend(int audioSessionId) {
            DynamicsProcessing.Config.Builder builder = new DynamicsProcessing.Config.Builder(
                    DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                    1,
                    true, BAND_COUNT,
                    false, 0,
                    false, 0,
                    false);
            DynamicsProcessing.Config config = builder.build();
            for (int i = 0; i < BAND_COUNT; i++) {
                DynamicsProcessing.EqBand band = new DynamicsProcessing.EqBand(true, PRE_EQ_CUTOFF_HZ[i], 0f);
                config.setPreEqBandByChannelIndex(0, i, band);
            }
            this.dp = new DynamicsProcessing(0, audioSessionId, config);
        }

        @Override public int bandCount() {
            return BAND_COUNT;
        }

        @Override public int centerFreqHz(int bandIndex) {
            return BAND_FREQUENCIES_HZ[Math.max(0, Math.min(BAND_COUNT - 1, bandIndex))];
        }

        @Override public short[] levelRangeMillibels() {
            return new short[] { -1200, 1200 };
        }

        @Override public void setBandLevel(int bandIndex, short millibels) {
            if (bandIndex < 0 || bandIndex >= BAND_COUNT) return;
            DynamicsProcessing.EqBand band = new DynamicsProcessing.EqBand(
                    true, PRE_EQ_CUTOFF_HZ[bandIndex], millibels / 100f);
            dp.setPreEqBandAllChannelsTo(bandIndex, band);
        }

        @Override public void setEnabled(boolean enabled) {
            dp.setEnabled(enabled);
        }

        @Override public void release() {
            dp.release();
        }

        @Override public String backendName() {
            return "dynamics";
        }
    }

    private final SharedPreferences prefs;
    private final BackendFactory primaryFactory;
    private final BackendFactory fallbackFactory;
    private final int[] bands = new int[BAND_COUNT];
    private boolean enabled;
    private String preset = "flat";
    private int attachedSessionId;
    private EffectBackend backend;
    private boolean hardwareFailed;

    AudioEqualizer(Context context) {
        this(context == null ? null : context.getSharedPreferences("playback", Context.MODE_PRIVATE),
                Build.VERSION.SDK_INT >= 28 ? DynamicsBackend::new : null,
                PlatformBackend::new);
    }

    AudioEqualizer(SharedPreferences prefs, BackendFactory backendFactory) {
        this(prefs, backendFactory == null ? PlatformBackend::new : backendFactory, null);
    }

    AudioEqualizer(SharedPreferences prefs, BackendFactory primaryFactory, BackendFactory fallbackFactory) {
        this.prefs = prefs;
        this.primaryFactory = primaryFactory;
        this.fallbackFactory = fallbackFactory;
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

    static boolean isSupportedPresetName(String name) {
        return name != null && (PRESETS.containsKey(name) || "custom".equals(name) || name.matches("autoeq:[a-z0-9-]+"));
    }

    static int clampDb(int value) {
        return Math.max(MIN_DB, Math.min(MAX_DB, value));
    }

    static int[] migrateLegacyBands(int[] fiveBands) {
        int[] src = new int[LEGACY_BAND_COUNT];
        if (fiveBands != null) {
            for (int i = 0; i < LEGACY_BAND_COUNT && i < fiveBands.length; i++) {
                src[i] = clampDb(fiveBands[i]);
            }
        }
        int[] out = new int[BAND_COUNT];
        for (int b = 0; b < BAND_COUNT; b++) {
            int targetHz = BAND_FREQUENCIES_HZ[b];
            double db = interpolateCurve(targetHz, LEGACY_BAND_FREQUENCIES_HZ, src);
            out[b] = clampDb((int) Math.round(db));
        }
        return out;
    }

    static double interpolateDb(int targetHz, int[] bandsDb) {
        if (bandsDb == null || bandsDb.length == 0) return 0;
        if (bandsDb.length == LEGACY_BAND_COUNT) {
            return interpolateCurve(targetHz, LEGACY_BAND_FREQUENCIES_HZ, bandsDb);
        }
        return interpolateCurve(targetHz, BAND_FREQUENCIES_HZ, bandsDb);
    }

    private static double interpolateCurve(int targetHz, int[] freqsHz, int[] bandsDb) {
        int count = Math.min(freqsHz.length, bandsDb.length);
        if (count <= 0) return 0;
        if (targetHz <= freqsHz[0]) return bandsDb[0];
        int last = count - 1;
        if (targetHz >= freqsHz[last]) return bandsDb[last];
        double logTarget = Math.log(targetHz);
        for (int i = 0; i < last; i++) {
            int low = freqsHz[i];
            int high = freqsHz[i + 1];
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
        preset = isSupportedPresetName(savedPreset) ? savedPreset : "flat";
        String rawBands = prefs.getString(PREF_BANDS, "");
        if (!rawBands.isEmpty()) {
            String[] parts = rawBands.split(",");
            if (parts.length == LEGACY_BAND_COUNT) {
                int[] legacy = new int[LEGACY_BAND_COUNT];
                for (int i = 0; i < LEGACY_BAND_COUNT; i++) {
                    try { legacy[i] = clampDb(Integer.parseInt(parts[i].trim())); }
                    catch (NumberFormatException ignored) { legacy[i] = 0; }
                }
                if (LEGACY_PRESETS.containsKey(preset) && Arrays.equals(LEGACY_PRESETS.get(preset), legacy)) {
                    System.arraycopy(PRESETS.get(preset), 0, bands, 0, BAND_COUNT);
                } else {
                    System.arraycopy(migrateLegacyBands(legacy), 0, bands, 0, BAND_COUNT);
                }
            } else {
                for (int i = 0; i < BAND_COUNT && i < parts.length; i++) {
                    try { bands[i] = clampDb(Integer.parseInt(parts[i].trim())); }
                    catch (NumberFormatException ignored) { bands[i] = 0; }
                }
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
        EffectBackend created = null;
        if (primaryFactory != null) {
            try {
                created = primaryFactory.create(audioSessionId);
            } catch (Throwable primaryUnavailable) {
                Log.w("BreezePlayback", "Primary 10-band equalizer unavailable for audio session " + audioSessionId
                        + ": " + primaryUnavailable.getClass().getSimpleName());
            }
        }
        if (created == null && fallbackFactory != null) {
            try {
                created = fallbackFactory.create(audioSessionId);
            } catch (Throwable fallbackUnavailable) {
                Log.w("BreezePlayback", "Fallback equalizer unavailable for audio session " + audioSessionId
                        + ": " + fallbackUnavailable.getClass().getSimpleName());
            }
        }
        if (created == null) {
            hardwareFailed = true;
            releaseBackend();
            return;
        }
        backend = created;
        applyToBackend();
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
            if (requestedBands.length() == LEGACY_BAND_COUNT) {
                int[] legacy = new int[LEGACY_BAND_COUNT];
                for (int i = 0; i < LEGACY_BAND_COUNT; i++) {
                    legacy[i] = clampDb((int) Math.round(requestedBands.optDouble(i, 0)));
                }
                if (LEGACY_PRESETS.containsKey(requestedPreset)
                        && Arrays.equals(LEGACY_PRESETS.get(requestedPreset), legacy)) {
                    System.arraycopy(PRESETS.get(requestedPreset), 0, bands, 0, BAND_COUNT);
                    preset = requestedPreset;
                } else {
                    System.arraycopy(migrateLegacyBands(legacy), 0, bands, 0, BAND_COUNT);
                    preset = matchingPreset(bands);
                }
            } else {
                for (int i = 0; i < BAND_COUNT; i++) {
                    if (i < requestedBands.length()) {
                        bands[i] = clampDb((int) Math.round(requestedBands.optDouble(i, bands[i])));
                    }
                }
                if (requestedPreset.matches("autoeq:[a-z0-9-]+")) {
                    preset = requestedPreset;
                } else if (PRESETS.containsKey(requestedPreset) && Arrays.equals(PRESETS.get(requestedPreset), bands)) {
                    preset = requestedPreset;
                } else {
                    preset = matchingPreset(bands);
                }
            }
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

    synchronized String getBackendName() {
        return backend == null ? "none" : backend.backendName();
    }

    synchronized JSONObject toJson() {
        JSONArray bandArray = new JSONArray();
        for (int b : bands) bandArray.put(b);
        return PlaybackService.object(
                "enabled", enabled,
                "preset", preset,
                "bands", bandArray,
                "bandCount", BAND_COUNT,
                "backend", getBackendName(),
                "available", !hardwareFailed,
                "active", enabled && backend != null && !hardwareFailed);
    }
}
