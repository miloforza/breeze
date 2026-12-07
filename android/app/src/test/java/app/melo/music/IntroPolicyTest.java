package app.melo.music;

import static org.junit.Assert.*;
import org.junit.Test;

public final class IntroPolicyTest {
    @Test public void aFreshTaskShowsEvenAfterAShortBreak() {
        assertTrue(IntroPolicy.shouldShow(true, 1000L, 1001L));
        assertTrue(IntroPolicy.shouldShow(true, 0L, 1001L));
    }

    @Test public void returningTaskNeedsAFullTwoHourBreak() {
        long leftAt = 1000L;
        assertEquals(2L * 60 * 60 * 1000, IntroPolicy.BREAK_MS);
        assertFalse(IntroPolicy.shouldShow(false, leftAt, leftAt));
        assertFalse(IntroPolicy.shouldShow(false, leftAt, leftAt + IntroPolicy.BREAK_MS - 1));
        assertTrue(IntroPolicy.shouldShow(false, leftAt, leftAt + IntroPolicy.BREAK_MS));
        assertTrue(IntroPolicy.shouldShow(false, leftAt, leftAt + IntroPolicy.BREAK_MS + 1));
    }

    @Test public void recreationWithoutABackgroundTimestampAndClockRollbackSkip() {
        assertFalse(IntroPolicy.shouldShow(false, 0L, IntroPolicy.BREAK_MS * 2));
        assertFalse(IntroPolicy.shouldShow(false, -1L, IntroPolicy.BREAK_MS * 2));
        assertFalse(IntroPolicy.shouldShow(false, 2000L, 1000L));
    }
}
