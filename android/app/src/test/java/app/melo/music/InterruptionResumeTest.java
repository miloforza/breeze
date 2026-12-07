package app.melo.music;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public class InterruptionResumeTest {
    private static final InterruptionResume.Action WAIT = InterruptionResume.Action.WAIT;
    private static final InterruptionResume.Action RESUME = InterruptionResume.Action.RESUME;
    private static final InterruptionResume.Action GIVE_UP = InterruptionResume.Action.GIVE_UP;

    @Test public void resumesAfterABriefVideoStopsAndStaysQuiet() {
        InterruptionResume r = new InterruptionResume();
        r.focusLost(0);
        assertEquals(WAIT, r.check(1_000, true, false));
        assertEquals(WAIT, r.check(30_000, true, false));
        assertEquals(WAIT, r.check(31_000, false, false));
        assertEquals(WAIT, r.check(33_000, false, false));
        assertEquals(RESUME, r.check(34_000, false, false));
        assertFalse(r.waitingToResume());
        assertEquals(WAIT, r.check(35_000, false, false));
    }

    @Test public void aShortGapBetweenVideosDoesNotResume() {
        InterruptionResume r = new InterruptionResume();
        r.focusLost(0);
        assertEquals(WAIT, r.check(10_000, false, false));
        assertEquals(WAIT, r.check(12_000, false, false));
        assertEquals(WAIT, r.check(12_500, true, false));
        assertEquals(WAIT, r.check(14_000, false, false));
        assertEquals(WAIT, r.check(16_000, false, false));
        assertEquals(RESUME, r.check(17_000, false, false));
    }

    @Test public void waitsThroughACallThenResumes() {
        InterruptionResume r = new InterruptionResume();
        r.focusLost(0);
        assertEquals(WAIT, r.check(60_000, false, true));
        assertEquals(WAIT, r.check(120_000, false, false));
        assertEquals(RESUME, r.check(123_000, false, false));
    }

    @Test public void givesUpAfterTheLimit() {
        InterruptionResume r = new InterruptionResume();
        r.focusLost(0);
        assertEquals(WAIT, r.check(InterruptionResume.LIMIT_MS, true, false));
        assertEquals(GIVE_UP, r.check(InterruptionResume.LIMIT_MS + 1, false, false));
        assertFalse(r.waitingToResume());
        assertEquals(WAIT, r.check(InterruptionResume.LIMIT_MS + 10_000, false, false));
    }

    @Test public void quietOnlyNearTheLimitStillGivesUp() {
        InterruptionResume r = new InterruptionResume();
        r.focusLost(0);
        assertEquals(WAIT, r.check(InterruptionResume.LIMIT_MS - 1_000, false, false));
        assertEquals(GIVE_UP, r.check(InterruptionResume.LIMIT_MS + 2_500, false, false));
    }

    @Test public void listenerChoiceCancelsThePendingResume() {
        InterruptionResume r = new InterruptionResume();
        r.focusLost(0);
        r.suppressionStarted(0);
        r.clear();
        assertFalse(r.waitingToResume());
        assertFalse(r.suppressed());
        assertEquals(WAIT, r.check(10_000, false, false));
    }

    @Test public void longTransientLossPausesShortOneDoesNot() {
        InterruptionResume r = new InterruptionResume();
        r.suppressionStarted(1_000);
        r.suppressionStarted(50_000);
        assertFalse(r.suppressionTooLong(1_000 + InterruptionResume.LIMIT_MS));
        assertTrue(r.suppressionTooLong(1_001 + InterruptionResume.LIMIT_MS));
        r.suppressionEnded();
        assertFalse(r.suppressionTooLong(10 * InterruptionResume.LIMIT_MS));
    }
}
