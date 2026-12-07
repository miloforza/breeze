package app.melo.music;

import static org.junit.Assert.*;
import org.junit.Test;

public final class RootBackGuardTest {
    @Test public void rootRequiresTwoPressesWithinTwoSeconds() {
        RootBackGuard guard = new RootBackGuard();
        assertFalse(guard.press(0)); assertTrue(guard.press(2000));
        assertFalse(guard.press(2100)); assertFalse(guard.press(4101)); assertTrue(guard.press(4200));
    }
    @Test public void handledNavigationCancelsAnArmedRootExit() {
        RootBackGuard guard = new RootBackGuard();
        assertFalse(guard.press(100)); guard.reset(); assertFalse(guard.press(200)); assertTrue(guard.press(250));
    }
}
