// Subtle ambient RGB color extraction & WCAG-clamped accent tokens.
export function normalizeAmbientRgb(input) {
  if (!input) return null;
  const r = Array.isArray(input) ? Number(input[0]) : Number(input.r);
  const g = Array.isArray(input) ? Number(input[1]) : Number(input.g);
  const b = Array.isArray(input) ? Number(input[2]) : Number(input.b);
  if (!Number.isFinite(r) || !Number.isFinite(g) || !Number.isFinite(b)) return null;
  return {
    r: Math.max(0, Math.min(255, Math.round(r))),
    g: Math.max(0, Math.min(255, Math.round(g))),
    b: Math.max(0, Math.min(255, Math.round(b)))
  };
}

export function sampleAmbientRgbFromRgba(data, width, height) {
  if (!data || !width || !height || data.length < width * height * 4) return null;
  const stepX = Math.max(1, Math.floor(width / 16));
  const stepY = Math.max(1, Math.floor(height / 16));
  let vibR = 0, vibG = 0, vibB = 0, vibW = 0;
  let allR = 0, allG = 0, allB = 0, allW = 0;

  for (let y = 0; y < height; y += stepY) {
    for (let x = 0; x < width; x += stepX) {
      const idx = (y * width + x) * 4;
      const a = data[idx + 3];
      if (a < 128) continue;
      const r = data[idx];
      const g = data[idx + 1];
      const b = data[idx + 2];
      const max = Math.max(r, g, b);
      const min = Math.min(r, g, b);
      const luma = 0.299 * r + 0.587 * g + 0.114 * b;
      const sat = max === 0 ? 0 : (max - min) / max;

      allR += r; allG += g; allB += b; allW += 1;
      if (luma >= 24 && luma <= 232 && sat >= 0.18) {
        const midWeight = 1 - Math.abs(luma / 255 - 0.5);
        const w = sat * sat * Math.max(0.15, midWeight) + 0.05;
        vibR += r * w; vibG += g * w; vibB += b * w; vibW += w;
      }
    }
  }

  if (vibW > 0) {
    return normalizeAmbientRgb({ r: vibR / vibW, g: vibG / vibW, b: vibB / vibW });
  }
  if (allW > 0) {
    return normalizeAmbientRgb({ r: allR / allW, g: allG / allW, b: allB / allW });
  }
  return null;
}

export function extractAmbientRgbFromImage(img) {
  if (!img || !img.complete || !(img.naturalWidth > 0) || !(img.naturalHeight > 0)) return null;
  try {
    const canvas = img.ownerDocument?.createElement?.('canvas');
    if (!canvas) return null;
    const size = 24;
    canvas.width = size;
    canvas.height = size;
    const ctx = canvas.getContext('2d', { willReadFrequently: true });
    if (!ctx) return null;
    ctx.drawImage(img, 0, 0, size, size);
    const imageData = ctx.getImageData(0, 0, size, size);
    return sampleAmbientRgbFromRgba(imageData.data, size, size);
  } catch {
    return null;
  }
}

export function ambientTintValues(rgb, theme = 'light', { oledArtworkTint = false } = {}) {
  if (theme === 'oled' && !oledArtworkTint) return null;
  const clean = normalizeAmbientRgb(rgb);
  if (!clean) return null;
  return {
    rgbString: `${clean.r}, ${clean.g}, ${clean.b}`,
    theme: theme === 'oled' ? 'oled' : theme === 'dark' ? 'dark' : 'light'
  };
}

export function rgbToHex(rgb) {
  const clean = normalizeAmbientRgb(rgb);
  if (!clean) return '#000000';
  const toHex = n => n.toString(16).padStart(2, '0');
  return `#${toHex(clean.r)}${toHex(clean.g)}${toHex(clean.b)}`;
}

export function hexToRgb(hex) {
  if (typeof hex !== 'string') return null;
  const raw = hex.trim().replace(/^#/, '');
  if (/^[0-9a-f]{3}$/i.test(raw)) {
    return {
      r: parseInt(raw[0] + raw[0], 16),
      g: parseInt(raw[1] + raw[1], 16),
      b: parseInt(raw[2] + raw[2], 16)
    };
  }
  if (/^[0-9a-f]{6}$/i.test(raw)) {
    return {
      r: parseInt(raw.slice(0, 2), 16),
      g: parseInt(raw.slice(2, 4), 16),
      b: parseInt(raw.slice(4, 6), 16)
    };
  }
  return null;
}

export function rgbToHsl(rgb) {
  const clean = normalizeAmbientRgb(rgb);
  if (!clean) return { h: 0, s: 0, l: 0 };
  const r = clean.r / 255;
  const g = clean.g / 255;
  const b = clean.b / 255;
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const l = (max + min) / 2;
  if (max === min) return { h: 0, s: 0, l };
  const d = max - min;
  const s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
  let h = 0;
  if (max === r) h = (g - b) / d + (g < b ? 6 : 0);
  else if (max === g) h = (b - r) / d + 2;
  else h = (r - g) / d + 4;
  return { h: h * 60, s, l };
}

export function hslToRgb({ h = 0, s = 0, l = 0 } = {}) {
  const hue = ((Number(h) % 360) + 360) % 360;
  const sat = Math.max(0, Math.min(1, Number(s) || 0));
  const lig = Math.max(0, Math.min(1, Number(l) || 0));
  if (sat === 0) {
    const v = Math.round(lig * 255);
    return { r: v, g: v, b: v };
  }
  const q = lig < 0.5 ? lig * (1 + sat) : lig + sat - lig * sat;
  const p = 2 * lig - q;
  const hue2rgb = t => {
    let x = t;
    if (x < 0) x += 1;
    if (x > 1) x -= 1;
    if (x < 1 / 6) return p + (q - p) * 6 * x;
    if (x < 1 / 2) return q;
    if (x < 2 / 3) return p + (q - p) * (2 / 3 - x) * 6;
    return p;
  };
  const hk = hue / 360;
  return {
    r: Math.round(hue2rgb(hk + 1 / 3) * 255),
    g: Math.round(hue2rgb(hk) * 255),
    b: Math.round(hue2rgb(hk - 1 / 3) * 255)
  };
}

export function relativeLuminance(rgb) {
  const clean = normalizeAmbientRgb(rgb);
  if (!clean) return 0;
  const lin = c => {
    const s = c / 255;
    return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * lin(clean.r) + 0.7152 * lin(clean.g) + 0.0722 * lin(clean.b);
}

export function contrastRatio(rgbA, rgbB) {
  const a = typeof rgbA === 'string' ? hexToRgb(rgbA) : normalizeAmbientRgb(rgbA);
  const b = typeof rgbB === 'string' ? hexToRgb(rgbB) : normalizeAmbientRgb(rgbB);
  if (!a || !b) return 1;
  const la = relativeLuminance(a);
  const lb = relativeLuminance(b);
  const bright = Math.max(la, lb);
  const dark = Math.min(la, lb);
  return (bright + 0.05) / (dark + 0.05);
}

const THEME_SURFACES = Object.freeze({
  light: Object.freeze({ surface: { r: 246, g: 248, b: 251 }, ink: '#ffffff', inkRgb: { r: 255, g: 255, b: 255 }, softAlpha: 0.13 }),
  dark: Object.freeze({ surface: { r: 42, g: 52, b: 67 }, ink: '#0b111a', inkRgb: { r: 11, g: 17, b: 26 }, softAlpha: 0.22 }),
  oled: Object.freeze({ surface: { r: 16, g: 16, b: 16 }, ink: '#000000', inkRgb: { r: 0, g: 0, b: 0 }, softAlpha: 0.24 })
});

export const ACCENT_PRESETS = Object.freeze([
  Object.freeze({
    id: 'breeze',
    label: 'Breeze',
    swatch: '#4673b4',
    themes: Object.freeze({
      light: Object.freeze({ accent: '#233c68', accentInk: '#ffffff', accentSoft: '#e6edf7', accentRgb: '35, 60, 104' }),
      dark: Object.freeze({ accent: '#96b7ef', accentInk: '#172439', accentSoft: '#293a51', accentRgb: '150, 183, 239' }),
      oled: Object.freeze({ accent: '#a9c7ff', accentInk: '#000000', accentSoft: '#111d2e', accentRgb: '169, 199, 255' })
    })
  }),
  Object.freeze({
    id: 'orchid',
    label: 'Orchid',
    swatch: '#c463a8',
    themes: Object.freeze({
      light: Object.freeze({ accent: '#8e2d74', accentInk: '#ffffff', accentSoft: 'rgba(142, 45, 116, 0.13)', accentRgb: '142, 45, 116' }),
      dark: Object.freeze({ accent: '#e59ad0', accentInk: '#0b111a', accentSoft: 'rgba(229, 154, 208, 0.22)', accentRgb: '229, 154, 208' }),
      oled: Object.freeze({ accent: '#eda8da', accentInk: '#000000', accentSoft: 'rgba(237, 168, 218, 0.24)', accentRgb: '237, 168, 218' })
    })
  }),
  Object.freeze({
    id: 'red',
    label: 'Red',
    swatch: '#d64550',
    themes: Object.freeze({
      light: Object.freeze({ accent: '#a8202c', accentInk: '#ffffff', accentSoft: 'rgba(168, 32, 44, 0.13)', accentRgb: '168, 32, 44' }),
      dark: Object.freeze({ accent: '#f08a92', accentInk: '#0b111a', accentSoft: 'rgba(240, 138, 146, 0.22)', accentRgb: '240, 138, 146' }),
      oled: Object.freeze({ accent: '#f5989f', accentInk: '#000000', accentSoft: 'rgba(245, 152, 159, 0.24)', accentRgb: '245, 152, 159' })
    })
  }),
  Object.freeze({
    id: 'orange',
    label: 'Orange',
    swatch: '#d97630',
    themes: Object.freeze({
      light: Object.freeze({ accent: '#9b4308', accentInk: '#ffffff', accentSoft: 'rgba(155, 67, 8, 0.13)', accentRgb: '155, 67, 8' }),
      dark: Object.freeze({ accent: '#f0a66e', accentInk: '#0b111a', accentSoft: 'rgba(240, 166, 110, 0.22)', accentRgb: '240, 166, 110' }),
      oled: Object.freeze({ accent: '#f5b07c', accentInk: '#000000', accentSoft: 'rgba(245, 176, 124, 0.24)', accentRgb: '245, 176, 124' })
    })
  }),
  Object.freeze({
    id: 'green',
    label: 'Green',
    swatch: '#3a9b6e',
    themes: Object.freeze({
      light: Object.freeze({ accent: '#1b6d47', accentInk: '#ffffff', accentSoft: 'rgba(27, 109, 71, 0.13)', accentRgb: '27, 109, 71' }),
      dark: Object.freeze({ accent: '#79cfa5', accentInk: '#0b111a', accentSoft: 'rgba(121, 207, 165, 0.22)', accentRgb: '121, 207, 165' }),
      oled: Object.freeze({ accent: '#86d8b0', accentInk: '#000000', accentSoft: 'rgba(134, 216, 176, 0.24)', accentRgb: '134, 216, 176' })
    })
  }),
  Object.freeze({
    id: 'teal',
    label: 'Teal',
    swatch: '#2d9699',
    themes: Object.freeze({
      light: Object.freeze({ accent: '#12696c', accentInk: '#ffffff', accentSoft: 'rgba(18, 105, 108, 0.13)', accentRgb: '18, 105, 108' }),
      dark: Object.freeze({ accent: '#6ecfd2', accentInk: '#0b111a', accentSoft: 'rgba(110, 207, 210, 0.22)', accentRgb: '110, 207, 210' }),
      oled: Object.freeze({ accent: '#7cd8db', accentInk: '#000000', accentSoft: 'rgba(124, 216, 219, 0.24)', accentRgb: '124, 216, 219' })
    })
  }),
  Object.freeze({
    id: 'blue',
    label: 'Blue',
    swatch: '#3e7bd9',
    themes: Object.freeze({
      light: Object.freeze({ accent: '#1d53b2', accentInk: '#ffffff', accentSoft: 'rgba(29, 83, 178, 0.13)', accentRgb: '29, 83, 178' }),
      dark: Object.freeze({ accent: '#84b5fb', accentInk: '#0b111a', accentSoft: 'rgba(132, 181, 251, 0.22)', accentRgb: '132, 181, 251' }),
      oled: Object.freeze({ accent: '#94c0ff', accentInk: '#000000', accentSoft: 'rgba(148, 192, 255, 0.24)', accentRgb: '148, 192, 255' })
    })
  }),
  Object.freeze({
    id: 'purple',
    label: 'Purple',
    swatch: '#8363d6',
    themes: Object.freeze({
      light: Object.freeze({ accent: '#5639ad', accentInk: '#ffffff', accentSoft: 'rgba(86, 57, 173, 0.13)', accentRgb: '86, 57, 173' }),
      dark: Object.freeze({ accent: '#b7a1f5', accentInk: '#0b111a', accentSoft: 'rgba(183, 161, 245, 0.22)', accentRgb: '183, 161, 245' }),
      oled: Object.freeze({ accent: '#c3b0fa', accentInk: '#000000', accentSoft: 'rgba(195, 176, 250, 0.24)', accentRgb: '195, 176, 250' })
    })
  }),
  Object.freeze({
    id: 'artwork',
    label: 'Artwork',
    dynamic: true
  })
]);

export const ACCENT_IDS = Object.freeze(ACCENT_PRESETS.map(p => p.id));

const PRESET_MAP = new Map(ACCENT_PRESETS.map(p => [p.id, p]));

export function normalizeAccent(value) {
  return typeof value === 'string' && PRESET_MAP.has(value) ? value : 'breeze';
}

export function clampAccentForTheme(rgb, theme = 'light') {
  const clean = normalizeAmbientRgb(rgb);
  if (!clean) return null;
  const resolvedTheme = theme === 'oled' ? 'oled' : theme === 'dark' ? 'dark' : 'light';
  const cfg = THEME_SURFACES[resolvedTheme];
  const hsl = rgbToHsl(clean);
  const satCap = resolvedTheme === 'light' ? 0.78 : 0.85;
  const s = hsl.s < 0.08 ? hsl.s : Math.min(hsl.s, satCap);

  const passes = cand =>
    contrastRatio(cand, cfg.surface) >= 4.5 && contrastRatio(cand, cfg.inkRgb) >= 4.5;

  let l = hsl.l;
  let candidate = hslToRgb({ h: hsl.h, s, l });
  if (!passes(candidate)) {
    let lo = resolvedTheme === 'light' ? 0.06 : Math.max(0.45, l);
    let hi = resolvedTheme === 'light' ? Math.min(0.55, l) : 0.92;
    if (resolvedTheme === 'light' && hi < lo) hi = 0.5;
    if (resolvedTheme !== 'light' && lo > hi) lo = 0.45;
    for (let i = 0; i < 18; i++) {
      const mid = (lo + hi) / 2;
      const test = hslToRgb({ h: hsl.h, s, l: mid });
      if (passes(test)) {
        candidate = test;
        if (resolvedTheme === 'light') lo = mid;
        else hi = mid;
      } else {
        if (resolvedTheme === 'light') hi = mid;
        else lo = mid;
      }
    }
    if (!passes(candidate)) {
      candidate = hslToRgb({ h: hsl.h, s, l: resolvedTheme === 'light' ? lo : hi });
    }
  }

  const accentRgb = `${candidate.r}, ${candidate.g}, ${candidate.b}`;
  return {
    accent: rgbToHex(candidate),
    accentInk: cfg.ink,
    accentSoft: `rgba(${accentRgb}, ${cfg.softAlpha})`,
    accentRgb
  };
}

export function resolveAccentTokens(accentId, theme = 'light', artworkRgb = null) {
  const resolvedTheme = theme === 'oled' ? 'oled' : theme === 'dark' ? 'dark' : 'light';
  const id = normalizeAccent(accentId);
  if (id === 'artwork') {
    const clamped = clampAccentForTheme(artworkRgb, resolvedTheme);
    if (clamped) return clamped;
    return PRESET_MAP.get('breeze').themes[resolvedTheme];
  }
  return PRESET_MAP.get(id).themes[resolvedTheme];
}
