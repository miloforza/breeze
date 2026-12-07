package app.melo.music;

import org.json.JSONObject;

/**
 * Policy and equal-power gain math for optional Music-only crossfade transitions.
 * Off (0 s) by default; never applies to Podcasts, Quran, repeat-one, manual skips, or Breeze Together.
 */
final class CrossfadePolicy {
    static final int[] ALLOWED_SECONDS = { 0, 2, 4, 6 };

    private CrossfadePolicy() { }

    static int sanitizeSeconds(int raw) {
        if (raw <= 0) return 0;
        int best = 2;
        int bestDiff = Integer.MAX_VALUE;
        for (int candidate : new int[] { 2, 4, 6 }) {
            int diff = Math.abs(raw - candidate);
            if (diff <= bestDiff) {
                bestDiff = diff;
                best = candidate;
            }
        }
        return best;
    }

    static boolean isMusicTrack(JSONObject track) {
        return track != null
                && !PlaybackService.isPodcastTrack(track)
                && "music".equals(track.optString("kind", "music"));
    }

    static boolean isEligible(
            int crossfadeSeconds,
            JSONObject currentTrack,
            JSONObject nextTrack,
            String repeat,
            boolean roomFollower,
            boolean inTogetherRoom,
            long durationMs) {
        if (crossfadeSeconds <= 0) return false;
        if (currentTrack == null || nextTrack == null) return false;
        if ("one".equals(repeat) || roomFollower || inTogetherRoom) return false;
        if (!isMusicTrack(currentTrack) || !isMusicTrack(nextTrack)) return false;
        return durationMs >= crossfadeSeconds * 3000L;
    }

    static float clampProgress(float progress) {
        if (!Float.isFinite(progress)) return 0f;
        return Math.max(0f, Math.min(1f, progress));
    }

    static float clampVolume(float volume) {
        if (!Float.isFinite(volume)) return 1f;
        return Math.max(0f, Math.min(1f, volume));
    }

    static float outgoingGain(float progress, float masterVolume) {
        float p = clampProgress(progress);
        float master = clampVolume(masterVolume);
        return (float) (Math.cos(p * Math.PI * 0.5) * master);
    }

    static float incomingGain(float progress, float masterVolume) {
        float p = clampProgress(progress);
        float master = clampVolume(masterVolume);
        return (float) (Math.sin(p * Math.PI * 0.5) * master);
    }
}
