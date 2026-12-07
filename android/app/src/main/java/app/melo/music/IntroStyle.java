package app.melo.music;

import java.util.Locale;
import java.util.Random;

/** Pure selection and theme/accent palette resolution for native Breeze openings. */
final class IntroStyle {
    static final String WAVE = "wave";
    static final String MORPH = "morph";
    static final String BLOOM = "bloom";
    static final String CINEMA = "cinema";
    static final String RANDOM = "random";
    static final String OFF = "off";
    static final String DEFAULT = WAVE;

    static final String[] ANIMATED_STYLES = { WAVE, MORPH, BLOOM, CINEMA };

    static final class Palette {
        final int bgColor;
        final int inkColor;
        final int circleBg;
        final int strokeInk;
        final int dotColor;
        final int accentColor;
        final int accentR;
        final int accentG;
        final int accentB;
        final boolean isDark;
        final boolean isOled;

        Palette(int bgColor, int inkColor, int circleBg, int strokeInk, int dotColor,
                int accentColor, int accentR, int accentG, int accentB, boolean isDark, boolean isOled) {
            this.bgColor = bgColor;
            this.inkColor = inkColor;
            this.circleBg = circleBg;
            this.strokeInk = strokeInk;
            this.dotColor = dotColor;
            this.accentColor = accentColor;
            this.accentR = accentR;
            this.accentG = accentG;
            this.accentB = accentB;
            this.isDark = isDark;
            this.isOled = isOled;
        }
    }

    private IntroStyle() {}

    static String normalize(String raw) {
        if (raw == null) return DEFAULT;
        String clean = raw.trim().toLowerCase(Locale.ROOT);
        switch (clean) {
            case WAVE:
            case MORPH:
            case BLOOM:
            case CINEMA:
            case RANDOM:
            case OFF:
                return clean;
            default:
                return DEFAULT;
        }
    }

    static String pickForLaunch(String configured, String lastRandom, Random rng) {
        String norm = normalize(configured);
        if (OFF.equals(norm)) return null;
        if (!RANDOM.equals(norm)) return norm;

        String prev = lastRandom == null ? "" : lastRandom.trim().toLowerCase(Locale.ROOT);
        int pool = 0;
        for (String s : ANIMATED_STYLES) {
            if (!s.equals(prev)) pool++;
        }
        int pick = rng.nextInt(pool);
        for (String s : ANIMATED_STYLES) {
            if (s.equals(prev)) continue;
            if (pick-- == 0) return s;
        }
        return WAVE;
    }

    static long durationMs(String style) {
        if (MORPH.equals(style)) return 1380L;
        if (BLOOM.equals(style)) return 1080L;
        if (CINEMA.equals(style)) return 1560L;
        return 1480L; // WAVE
    }

    static long hapticAtMs(String style) {
        if (MORPH.equals(style)) return 840L;
        if (BLOOM.equals(style)) return 560L;
        if (CINEMA.equals(style)) return 1020L;
        return 920L; // WAVE
    }

    static Palette resolvePalette(String themeRaw, String accentRaw, String accentRgbCsv) {
        String theme = "oled".equals(themeRaw) ? "oled" : "dark".equals(themeRaw) ? "dark" : "light";
        boolean isOled = "oled".equals(theme);
        boolean isDark = isOled || "dark".equals(theme);

        int bgColor = isOled ? 0xFF000000 : isDark ? rgb(0x10, 0x1A, 0x27) : rgb(0xF6, 0xF8, 0xFB);
        int inkColor = isOled ? rgb(0xF1, 0xF5, 0xFC) : isDark ? rgb(0xE5, 0xEE, 0xFB) : rgb(0x17, 0x27, 0x42);
        int circleBg = rgb(0xB9, 0xCD, 0xEC);
        int strokeInk = isOled ? rgb(0x1B, 0x2B, 0x44) : isDark ? rgb(0x22, 0x35, 0x52) : rgb(0x23, 0x3C, 0x68);
        int breezeDot = isOled ? rgb(0x92, 0xD3, 0xBB) : isDark ? rgb(0x8A, 0xCB, 0xB3) : rgb(0x43, 0x8D, 0x72);

        String accentId = accentRaw == null ? "breeze" : accentRaw.trim().toLowerCase(Locale.ROOT);
        int[] rgb = null;
        if ("artwork".equals(accentId)) {
            rgb = parseRgbCsv(accentRgbCsv);
        }
        if (rgb == null) {
            rgb = presetRgb(accentId, theme);
        }
        int accentColor = rgb(rgb[0], rgb[1], rgb[2]);
        int dotColor = ("breeze".equals(accentId) || "artwork".equals(accentId) && parseRgbCsv(accentRgbCsv) == null)
                ? breezeDot : accentColor;

        return new Palette(bgColor, inkColor, circleBg, strokeInk, dotColor, accentColor,
                rgb[0], rgb[1], rgb[2], isDark, isOled);
    }

    private static int rgb(int r, int g, int b) {
        return 0xFF000000 | ((r & 0xFF) << 16) | ((g & 0xFF) << 8) | (b & 0xFF);
    }

    private static int[] parseRgbCsv(String csv) {
        if (csv == null) return null;
        String[] parts = csv.split(",");
        if (parts.length != 3) return null;
        try {
            int r = Math.max(0, Math.min(255, Integer.parseInt(parts[0].trim())));
            int g = Math.max(0, Math.min(255, Integer.parseInt(parts[1].trim())));
            int b = Math.max(0, Math.min(255, Integer.parseInt(parts[2].trim())));
            return new int[] { r, g, b };
        } catch (NumberFormatException ignored) {
            return null;
        }
    }

    private static int[] presetRgb(String id, String theme) {
        boolean isOled = "oled".equals(theme);
        boolean isDark = "dark".equals(theme);
        switch (id) {
            case "orchid":
                return isOled ? new int[] {237, 168, 218} : isDark ? new int[] {229, 154, 208} : new int[] {142, 45, 116};
            case "red":
                return isOled ? new int[] {245, 152, 159} : isDark ? new int[] {240, 138, 146} : new int[] {168, 32, 44};
            case "orange":
                return isOled ? new int[] {245, 176, 124} : isDark ? new int[] {240, 166, 110} : new int[] {155, 67, 8};
            case "green":
                return isOled ? new int[] {134, 216, 176} : isDark ? new int[] {121, 207, 165} : new int[] {27, 109, 71};
            case "teal":
                return isOled ? new int[] {124, 216, 219} : isDark ? new int[] {110, 207, 210} : new int[] {18, 105, 108};
            case "blue":
                return isOled ? new int[] {148, 192, 255} : isDark ? new int[] {132, 181, 251} : new int[] {29, 83, 178};
            case "purple":
                return isOled ? new int[] {195, 176, 250} : isDark ? new int[] {183, 161, 245} : new int[] {86, 57, 173};
            case "breeze":
            default:
                return isOled ? new int[] {169, 199, 255} : isDark ? new int[] {150, 183, 239} : new int[] {35, 60, 104};
        }
    }
}
