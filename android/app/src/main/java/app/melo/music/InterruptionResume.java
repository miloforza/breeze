package app.melo.music;

/**
 * Decides whether Breeze resumes after another app or a call briefly takes the audio.
 *
 * Two kinds of interruption reach the player:
 * - A permanent focus loss (another media app, such as a YouTube video) pauses Breeze. Android
 *   never returns focus afterwards, so Breeze watches for the other audio to stop and resumes.
 * - A transient focus loss (calls, ringtones, short sounds) suppresses playback while Media3
 *   waits for focus to return. Media3 resumes on its own, so Breeze only pauses for real once
 *   the interruption has lasted too long.
 *
 * Neither kind resumes after {@link #LIMIT_MS}: by then the listener has moved on.
 */
final class InterruptionResume {
    /** Longest interruption after which Breeze still resumes by itself. */
    static final long LIMIT_MS = 4 * 60_000L;
    /** How long other audio must stay quiet before Breeze resumes, to ride over gaps between videos. */
    static final long QUIET_MS = 3_000L;

    enum Action { WAIT, RESUME, GIVE_UP }

    private long pausedAt = -1;
    private long quietSince = -1;
    private long suppressedAt = -1;

    /** Another app took audio focus permanently while Breeze was meant to be playing. */
    void focusLost(long now) { pausedAt = now; quietSince = -1; }

    /** Media3 started holding playback for a transient focus loss. */
    void suppressionStarted(long now) { if (suppressedAt < 0) suppressedAt = now; }

    /** Media3 stopped holding playback (focus returned, or playback stopped). */
    void suppressionEnded() { suppressedAt = -1; }

    /** The listener chose what to do (play, pause, skip, stop) or the service is going away. */
    void clear() { pausedAt = -1; quietSince = -1; suppressedAt = -1; }

    boolean waitingToResume() { return pausedAt >= 0; }
    boolean suppressed() { return suppressedAt >= 0; }

    /** For a permanent focus loss: resume once other audio and calls have been quiet for {@link #QUIET_MS}. */
    Action check(long now, boolean otherAudioActive, boolean inCall) {
        if (pausedAt < 0) return Action.WAIT;
        if (now - pausedAt > LIMIT_MS) { clear(); return Action.GIVE_UP; }
        if (otherAudioActive || inCall) { quietSince = -1; return Action.WAIT; }
        if (quietSince < 0) quietSince = now;
        if (now - quietSince < QUIET_MS) return Action.WAIT;
        pausedAt = -1; quietSince = -1;
        return Action.RESUME;
    }

    /** For a transient focus loss: true once it has lasted past the limit, so Breeze should pause. */
    boolean suppressionTooLong(long now) { return suppressedAt >= 0 && now - suppressedAt > LIMIT_MS; }
}
