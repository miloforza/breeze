package app.melo.music;

/** Uses monotonic time; only unhandled root presses count toward leaving. */
final class RootBackGuard {
    private long firstPress = -1;
    boolean press(long now) {
        if (firstPress >= 0 && now >= firstPress && now - firstPress <= 2000) {
            reset(); return true;
        }
        firstPress = now; return false;
    }
    void reset() { firstPress = -1; }
}
