package app.melo.music;

import static org.junit.Assert.*;
import java.util.HashSet;
import java.util.Random;
import java.util.Set;
import org.junit.Test;

public final class IntroStyleTest {
    @Test public void normalizeDefaultsToWaveAndAcceptsValidStyles() {
        assertEquals(IntroStyle.WAVE, IntroStyle.normalize(null));
        assertEquals(IntroStyle.WAVE, IntroStyle.normalize(""));
        assertEquals(IntroStyle.WAVE, IntroStyle.normalize("unknown"));
        assertEquals(IntroStyle.WAVE, IntroStyle.normalize("WAVE"));
        assertEquals(IntroStyle.MORPH, IntroStyle.normalize(" morph "));
        assertEquals(IntroStyle.BLOOM, IntroStyle.normalize("bloom"));
        assertEquals(IntroStyle.CINEMA, IntroStyle.normalize("cinema"));
        assertEquals(IntroStyle.RANDOM, IntroStyle.normalize("random"));
        assertEquals(IntroStyle.OFF, IntroStyle.normalize("off"));
    }

    @Test public void pickForLaunchHandlesOffFixedAndNonRepeatingRandom() {
        Random rng = new Random(42L);
        assertNull(IntroStyle.pickForLaunch("off", "wave", rng));
        assertEquals(IntroStyle.MORPH, IntroStyle.pickForLaunch("morph", "morph", rng));
        assertEquals(IntroStyle.WAVE, IntroStyle.pickForLaunch(null, "", rng));

        Set<String> seen = new HashSet<>();
        String prev = IntroStyle.WAVE;
        for (int i = 0; i < 100; i++) {
            String next = IntroStyle.pickForLaunch("random", prev, rng);
            assertNotNull(next);
            assertNotEquals("Random must not repeat lastRandom", prev, next);
            seen.add(next);
            prev = next;
        }
        assertEquals(4, seen.size());
    }

    @Test public void resolvePaletteMatchesThemesAndAccents() {
        IntroStyle.Palette oled = IntroStyle.resolvePalette("oled", "breeze", "");
        assertEquals(0xFF000000, oled.bgColor);
        assertTrue(oled.isOled);
        assertTrue(oled.isDark);
        assertEquals(0xFF92D3BB, oled.dotColor);

        IntroStyle.Palette dark = IntroStyle.resolvePalette("dark", "orchid", "");
        assertEquals(0xFF101A27, dark.bgColor);
        assertEquals(0xFFE59AD0, dark.accentColor);
        assertEquals(dark.accentColor, dark.dotColor);

        IntroStyle.Palette light = IntroStyle.resolvePalette("light", "breeze", "");
        assertEquals(0xFFF6F8FB, light.bgColor);
        assertFalse(light.isDark);
        assertEquals(0xFF438D72, light.dotColor);

        IntroStyle.Palette art = IntroStyle.resolvePalette("dark", "artwork", "220, 80, 120");
        assertEquals(220, art.accentR);
        assertEquals(80, art.accentG);
        assertEquals(120, art.accentB);
        assertEquals(0xFFDC5078, art.dotColor);

        IntroStyle.Palette badArt = IntroStyle.resolvePalette("oled", "artwork", "bad");
        assertEquals(169, badArt.accentR);
        assertEquals(0xFF92D3BB, badArt.dotColor);
    }

    @Test public void tvClampedTimeSteppingPreventsColdStartSkip() {
        assertEquals(0f, IntroOverlay.advanceClampedTime(0f, 0L, 1.48f), 0.0001f);
        assertEquals(0.25f, IntroOverlay.advanceClampedTime(0.25f, -5_000_000L, 1.48f), 0.0001f);
        assertEquals(IntroOverlay.TV_MAX_FRAME_DT_SEC,
                IntroOverlay.advanceClampedTime(0f, 900_000_000L, 1.48f), 0.0001f);
        assertEquals(0.016f,
                IntroOverlay.advanceClampedTime(0f, 16_000_000L, 1.48f), 0.0001f);
        assertEquals(1.48f,
                IntroOverlay.advanceClampedTime(1.46f, 40_000_000L, 1.48f), 0.0001f);
    }
}
