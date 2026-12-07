const TIME_TAG = /\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]/g;
const OFFSET_TAG = /^\[offset:\s*([+-]?\d+)\s*\]$/i;

export function parseLrc(raw) {
  if (typeof raw !== 'string' || !raw.trim()) return [];
  let offsetSec = 0;
  const parsed = [];
  for (const rawLine of raw.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line) continue;
    const offsetMatch = OFFSET_TAG.exec(line);
    if (offsetMatch) {
      offsetSec = Number(offsetMatch[1]) / 1000;
      continue;
    }
    TIME_TAG.lastIndex = 0;
    const times = [];
    let match;
    while ((match = TIME_TAG.exec(line)) !== null) {
      const mins = Number(match[1]);
      const secs = Number(match[2]);
      const fracRaw = match[3] || '0';
      const frac = Number(fracRaw) / (fracRaw.length === 3 ? 1000 : fracRaw.length === 1 ? 10 : 100);
      times.push(mins * 60 + secs + frac);
    }
    if (!times.length) continue;
    const text = line.replace(TIME_TAG, '').trim();
    if (!text) continue;
    for (const time of times) {
      // Standard LRC: a positive [offset:] shows lyrics sooner, so it is subtracted.
      parsed.push({ time: Math.max(0, time - offsetSec), text });
    }
  }
  parsed.sort((a, b) => a.time - b.time);
  return parsed;
}

export function findActiveLyricIndex(lines, currentTimeSec) {
  if (!Array.isArray(lines) || !lines.length) return -1;
  const target = (Number.isFinite(Number(currentTimeSec)) ? Number(currentTimeSec) : 0) + 0.15;
  let lo = 0;
  let hi = lines.length - 1;
  let best = -1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (lines[mid].time <= target) {
      best = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return best;
}

export function normalizeLyricsPayload(raw) {
  if (!raw || typeof raw !== 'object') {
    return { status: 'not-found', lines: [], plainLines: [], trackName: '', artistName: '', offline: false, message: '' };
  }
  if (raw.error) {
    return {
      status: 'error',
      lines: [],
      plainLines: [],
      trackName: '',
      artistName: '',
      offline: Boolean(raw.offline),
      message: String(raw.error)
    };
  }
  if (!raw.found) {
    return { status: 'not-found', lines: [], plainLines: [], trackName: '', artistName: '', offline: false, message: '' };
  }
  const alternatives = normalizeLyricsAlternatives(raw.alternatives);
  const extra = {
    versionId: Number(raw.id) || 0,
    syncedMismatch: Boolean(raw.syncedMismatch),
    alternatives,
    alternativesLoaded: Array.isArray(raw.alternatives)
  };
  const lines = parseLrc(raw.syncedLyrics || '');
  if (lines.length) {
    return {
      status: 'synced',
      lines,
      plainLines: [],
      trackName: String(raw.trackName || ''),
      artistName: String(raw.artistName || ''),
      offline: false,
      message: '',
      ...extra
    };
  }
  const plainLines = String(raw.plainLyrics || '')
    .split(/\r?\n/)
    .map(l => l.trim())
    .filter(Boolean);
  if (plainLines.length) {
    return {
      status: 'plain',
      lines: [],
      plainLines,
      trackName: String(raw.trackName || ''),
      artistName: String(raw.artistName || ''),
      offline: false,
      message: '',
      ...extra
    };
  }
  if (raw.instrumental) {
    return {
      status: 'instrumental',
      lines: [],
      plainLines: [],
      trackName: String(raw.trackName || ''),
      artistName: String(raw.artistName || ''),
      offline: false,
      message: ''
    };
  }
  return { status: 'not-found', lines: [], plainLines: [], trackName: '', artistName: '', offline: false, message: '' };
}

export function trackLyricsKey(track) {
  if (!track) return '';
  if (track.id) return String(track.id);
  return `${String(track.title || '').trim()}|${String(track.artist || '').trim()}`;
}

export function createLyricsController({ fetchLyrics, maxCache = 50 } = {}) {
  const cache = new Map();
  const inFlight = new Map();

  function peek(track) {
    const key = trackLyricsKey(track);
    return key ? (cache.get(key) || null) : null;
  }

  async function load(track, { force = false, alternatives = false } = {}) {
    const key = trackLyricsKey(track);
    if (!key) return normalizeLyricsPayload(null);
    const cached = cache.get(key);
    if (!force && cached && (!alternatives || cached.alternativesLoaded)) return cached;
    const flightKey = alternatives ? `${key}#alt` : key;
    if (!force && inFlight.has(flightKey)) return inFlight.get(flightKey);
    if (typeof fetchLyrics !== 'function') {
      return normalizeLyricsPayload({ error: 'Lyrics could not be loaded right now.' });
    }
    const task = Promise.resolve()
      .then(() => fetchLyrics(track, { alternatives }))
      .then(raw => {
        const normalized = normalizeLyricsPayload(raw);
        if (normalized.status !== 'error') {
          cache.set(key, normalized);
          if (cache.size > maxCache) cache.delete(cache.keys().next().value);
        }
        return normalized;
      })
      .catch(err => normalizeLyricsPayload({
        offline: typeof navigator !== 'undefined' && navigator.onLine === false,
        error: err?.message || 'Lyrics could not be loaded right now.'
      }))
      .finally(() => {
        if (inFlight.get(flightKey) === task) inFlight.delete(flightKey);
      });
    inFlight.set(flightKey, task);
    return task;
  }

  function clearCache() {
    cache.clear();
  }

  return { peek, load, clearCache };
}

export function normalizeLyricsAlternatives(list) {
  if (!Array.isArray(list)) return [];
  const out = [];
  for (const item of list.slice(0, 8)) {
    const lines = parseLrc(item?.syncedLyrics || '');
    if (!lines.length) continue;
    out.push({
      id: Number(item.id) || 0,
      albumName: String(item.albumName || ''),
      duration: Number(item.duration) || 0,
      fits: item.fits !== false,
      lines
    });
  }
  return out;
}

/** Returns a synced lyrics state using one of the loaded LRCLIB alternatives. */
export function applyLyricsVersion(state, index) {
  const alternatives = state?.alternatives || [];
  if (!alternatives.length) return state;
  const safe = ((Math.trunc(Number(index)) || 0) % alternatives.length + alternatives.length) % alternatives.length;
  const alt = alternatives[safe];
  return { ...state, status: 'synced', lines: alt.lines, plainLines: [], versionId: alt.id, versionIndex: safe, syncedMismatch: false };
}

export function lyricsVersionIndex(state) {
  const alternatives = state?.alternatives || [];
  if (!alternatives.length) return -1;
  if (Number.isInteger(state.versionIndex)) return state.versionIndex;
  return alternatives.findIndex(alt => alt.id && alt.id === state.versionId);
}

export const LYRICS_DELAY_STEP = 0.5;
export const LYRICS_DELAY_LIMIT = 30;

export function clampLyricsDelay(value) {
  const n = Math.round((Number(value) || 0) / LYRICS_DELAY_STEP) * LYRICS_DELAY_STEP;
  return Math.max(-LYRICS_DELAY_LIMIT, Math.min(LYRICS_DELAY_LIMIT, Object.is(n, -0) ? 0 : n));
}

export function formatLyricsDelay(value) {
  const n = clampLyricsDelay(value);
  return `${n > 0 ? '+' : n < 0 ? '−' : ''}${Math.abs(n).toFixed(1)}s`;
}

/**
 * Device-local per-track lyrics timing (delay in seconds; positive shows lyrics later) and the
 * chosen LRCLIB version. Kept outside the library state so it never syncs between devices.
 */
export function createLyricsTimingStore({ storage = globalThis.localStorage, key = 'breeze.lyricsTiming.v1', max = 300 } = {}) {
  let entries = {};
  try {
    const parsed = JSON.parse(storage?.getItem?.(key) || '{}');
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) entries = parsed;
  } catch {}
  function save() {
    const ids = Object.keys(entries);
    if (ids.length > max) {
      ids.sort((a, b) => (entries[a].at || 0) - (entries[b].at || 0));
      for (const id of ids.slice(0, ids.length - max)) delete entries[id];
    }
    try { storage?.setItem?.(key, JSON.stringify(entries)); } catch {}
  }
  function get(trackKey) {
    const entry = trackKey ? entries[trackKey] : null;
    return { delay: clampLyricsDelay(entry?.delay), versionId: Number(entry?.versionId) || 0 };
  }
  function set(trackKey, patch) {
    if (!trackKey) return get(trackKey);
    const next = { ...get(trackKey), ...patch };
    next.delay = clampLyricsDelay(next.delay);
    next.versionId = Number(next.versionId) || 0;
    if (!next.delay && !next.versionId) delete entries[trackKey];
    else entries[trackKey] = { ...next, at: Date.now() };
    save();
    return get(trackKey);
  }
  return { get, set };
}

/**
 * Smooths the playback position between player reports. Re-anchors whenever a new position or
 * play state arrives and never extrapolates more than `maxAheadSec` past the last report.
 */
export function createPlaybackClock({ now = () => (globalThis.performance?.now?.() ?? Date.now()), maxAheadSec = 1.5 } = {}) {
  let anchorTime = 0, anchorAt = now(), running = false, rate = 1, reported = NaN;
  return {
    sync(currentTime, playing, playbackRate = 1) {
      const time = Number.isFinite(Number(currentTime)) ? Math.max(0, Number(currentTime)) : 0;
      const isRunning = Boolean(playing);
      const nextRate = Number(playbackRate) > 0 ? Number(playbackRate) : 1;
      if (time === reported && isRunning === running && nextRate === rate) return;
      reported = time;
      anchorTime = time;
      anchorAt = now();
      running = isRunning;
      rate = nextRate;
    },
    time() {
      if (!running) return anchorTime;
      const elapsed = Math.max(0, (now() - anchorAt) / 1000) * rate;
      return anchorTime + Math.min(maxAheadSec, elapsed);
    },
    get running() { return running; }
  };
}
