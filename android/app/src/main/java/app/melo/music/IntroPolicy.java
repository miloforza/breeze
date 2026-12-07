package app.melo.music;

/** Launch decoration only; never owns or changes the listening session. */
final class IntroPolicy {
    static final long BREAK_MS = 2 * 60 * 60 * 1000L;

    static boolean shouldShow(boolean freshTask, long lastBackgroundAt, long now) {
        return freshTask || (lastBackgroundAt > 0 && now >= lastBackgroundAt
                && now - lastBackgroundAt >= BREAK_MS);
    }
}
