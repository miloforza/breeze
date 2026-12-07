import {
  MUSIC_GENRES,
  PODCAST_TOPICS,
  RECITERS,
  ensurePreferenceState,
  safeTrack,
  validateState
} from './domain.js';
import { safeSubscription } from './media-model.js';

export const CLOUD_SYNC_SCHEMA_VERSION = 1;
export const DEVICE_LOCAL_SETTING_KEYS = Object.freeze([
  'theme',
  'accent',
  'oledArtworkTint',
  'liquidGlassSearch',
  'openingAnimation',
  'quality',
  'volume',
  'normalization',
  'lockScreenPlayer',
  'podcastSpeed',
  'crossfadeSeconds',
  'equalizer',
  'enabledModes',
  'appLanguage',
  'cloudFolderEnabled'
]);
export const SYNCED_SETTING_KEYS = Object.freeze([
  'musicRegion',
  'personalization',
  'autoplay',
  'discovery',
  'allowRepeats'
]);

const MODES = ['music', 'podcasts', 'quran'];
const TOMBSTONE_TTL_MS = 90 * 24 * 60 * 60 * 1000;
const stableJson = value => JSON.stringify(value ?? null);

function isStarterDemoTrack(track) {
  return !!track && track.source === 'local-demo';
}

export function isDefaultStarterPlaylist(playlist) {
  if (!playlist || playlist.deletedAt) return false;
  if (playlist.id === 'evening' && playlist.name === 'Evening, unhurried.' && !playlist.kind) {
    return Array.isArray(playlist.tracks) && playlist.tracks.every(isStarterDemoTrack);
  }
  if (playlist.id === 'focus' && playlist.name === 'A place to focus' && !playlist.kind) {
    return Array.isArray(playlist.tracks) && playlist.tracks.length === 0;
  }
  return false;
}

function playlistSignature(playlist) {
  return stableJson({
    name: playlist.name,
    description: playlist.description || '',
    color: Number(playlist.color) || 0,
    kind: playlist.kind || '',
    tracks: (playlist.tracks || []).map(t => safeTrack(t)).filter(Boolean)
  });
}

function trackScore(track) {
  if (!track) return -1;
  let score = 0;
  if (track.thumbnail) score += 2;
  if (track.catalog?.artists?.length) score += 2;
  if (track.catalog?.album?.id) score += 1;
  if (track.podcast) score += 2;
  if (track.duration > 0) score += 1;
  return score;
}

function pickBetterTrack(left, right) {
  const a = safeTrack(left);
  const b = safeTrack(right);
  if (!a) return b;
  if (!b) return a;
  return trackScore(b) > trackScore(a) ? b : a;
}

function stampOf(entry) {
  if (!entry || typeof entry !== 'object') return 0;
  return Math.max(Number(entry.updatedAt) || 0, Number(entry.deletedAt) || 0);
}

function addKnown(map, track) {
  const clean = safeTrack(track);
  if (!clean) return;
  const existing = map.get(clean.id);
  map.set(clean.id, existing ? pickBetterTrack(existing, clean) : clean);
}

export function stateToCloudDocument(inputState, baselineDoc = null, now = Date.now()) {
  const valid = validateState(inputState);
  ensurePreferenceState(valid);
  const base = baselineDoc && baselineDoc.schemaVersion === CLOUD_SYNC_SCHEMA_VERSION ? baselineDoc : null;
  const knownMap = new Map();

  for (const t of valid.knownTracks || []) addKnown(knownMap, t);
  for (const t of valid.history || []) addKnown(knownMap, t);
  for (const p of valid.playlists || []) {
    for (const t of p.tracks || []) addKnown(knownMap, t);
  }

  // Playlists (preserving exact tracks[] order and intentional duplicates)
  const basePlaylists = new Map((base?.playlists || []).map(p => [p.id, p]));
  const seenPlaylistIds = new Set();
  const playlists = [];
  for (const p of valid.playlists || []) {
    seenPlaylistIds.add(p.id);
    const tracks = (p.tracks || []).map(safeTrack).filter(Boolean);
    const clean = {
      id: p.id,
      name: p.name,
      description: p.description || '',
      color: Number(p.color) || 0,
      ...(p.kind ? { kind: p.kind } : {}),
      tracks
    };
    const prev = basePlaylists.get(p.id);
    const unchanged = prev && !prev.deletedAt && playlistSignature(prev) === playlistSignature(clean);
    playlists.push({
      ...clean,
      updatedAt: unchanged ? (prev.updatedAt || now) : now
    });
  }
  for (const [id, prev] of basePlaylists.entries()) {
    if (seenPlaylistIds.has(id)) continue;
    const deletedAt = prev.deletedAt || now;
    if (now - deletedAt <= TOMBSTONE_TTL_MS && playlists.length < 500) {
      playlists.push({ id, deletedAt, updatedAt: deletedAt });
    }
  }

  // Reactions with deletion tombstones
  const reactions = {};
  const baseReactions = base?.reactions || {};
  for (const [id, value] of Object.entries(valid.reactions || {})) {
    const prev = baseReactions[id];
    const unchanged = prev && !prev.deletedAt && prev.value === value;
    reactions[id] = { value, updatedAt: unchanged ? (prev.updatedAt || now) : now };
  }
  for (const [id, prev] of Object.entries(baseReactions)) {
    if (Object.hasOwn(reactions, id)) continue;
    const deletedAt = prev?.deletedAt || now;
    if (now - deletedAt <= TOMBSTONE_TTL_MS && Object.keys(reactions).length < 20_000) {
      reactions[id] = { deletedAt, updatedAt: deletedAt };
    }
  }

  // Dismissed tracks with deletion tombstones
  const dismissedTracks = {};
  const baseDismissed = base?.dismissedTracks || {};
  for (const [id, at] of Object.entries(valid.dismissedTracks || {})) {
    const prev = baseDismissed[id];
    const unchanged = prev && !prev.deletedAt && Number(prev.at) === Number(at);
    dismissedTracks[id] = { at: Number(at), updatedAt: unchanged ? (prev.updatedAt || now) : now };
  }
  for (const [id, prev] of Object.entries(baseDismissed)) {
    if (Object.hasOwn(dismissedTracks, id)) continue;
    const deletedAt = prev?.deletedAt || now;
    if (now - deletedAt <= TOMBSTONE_TTL_MS && Object.keys(dismissedTracks).length < 2_000) {
      dismissedTracks[id] = { deletedAt, updatedAt: deletedAt };
    }
  }

  // Followed RSS podcast subscriptions with tombstones
  const subscriptions = {};
  const baseSubs = base?.subscriptions || {};
  for (const rawFeed of valid.subscriptions || []) {
    const feed = safeSubscription(rawFeed);
    if (!feed) continue;
    const prev = baseSubs[feed.id];
    const unchanged = prev && !prev.deletedAt && stableJson(prev.feed) === stableJson(feed);
    subscriptions[feed.id] = { feed, updatedAt: unchanged ? (prev.updatedAt || now) : now };
  }
  for (const [id, prev] of Object.entries(baseSubs)) {
    if (Object.hasOwn(subscriptions, id)) continue;
    const deletedAt = prev?.deletedAt || now;
    if (now - deletedAt <= TOMBSTONE_TTL_MS && Object.keys(subscriptions).length < 500) {
      subscriptions[id] = { deletedAt, updatedAt: deletedAt };
    }
  }

  // Podcast/Quran resume positions
  const resume = {};
  const baseResume = base?.resume || {};
  for (const [id, entry] of Object.entries(valid.resume || {})) {
    const prev = baseResume[id];
    const unchanged = prev && !prev.deletedAt
      && Number(prev.position) === Number(entry.position)
      && Number(prev.duration) === Number(entry.duration);
    resume[id] = {
      position: Number(entry.position) || 0,
      duration: Number(entry.duration) || 0,
      updatedAt: unchanged ? (prev.updatedAt || now) : (Number(entry.updatedAt) || now)
    };
  }
  for (const [id, prev] of Object.entries(baseResume)) {
    if (Object.hasOwn(resume, id)) continue;
    const deletedAt = prev?.deletedAt || now;
    if (now - deletedAt <= TOMBSTONE_TTL_MS && Object.keys(resume).length < 200) {
      resume[id] = { deletedAt, updatedAt: deletedAt };
    }
  }

  // Completed podcast episodes
  const completedEpisodes = {};
  const baseCompleted = base?.completedEpisodes || {};
  for (const [id, at] of Object.entries(valid.completedEpisodes || {})) {
    const prev = baseCompleted[id];
    const unchanged = prev && !prev.deletedAt && Number(prev.at) === Number(at);
    completedEpisodes[id] = { at: Number(at), updatedAt: unchanged ? (prev.updatedAt || now) : now };
  }
  for (const [id, prev] of Object.entries(baseCompleted)) {
    if (Object.hasOwn(completedEpisodes, id)) continue;
    const deletedAt = prev?.deletedAt || now;
    if (now - deletedAt <= TOMBSTONE_TTL_MS && Object.keys(completedEpisodes).length < 2_000) {
      completedEpisodes[id] = { deletedAt, updatedAt: deletedAt };
    }
  }

  // Category preferences
  const preferences = {};
  const basePrefs = base?.preferences || {};
  for (const m of MODES) {
    const currentPref = valid.preferences[m] || {};
    const prevPref = basePrefs[m] || {};
    const prevComparable = { ...prevPref };
    delete prevComparable.updatedAt;
    const unchanged = basePrefs[m] && stableJson(prevComparable) === stableJson(currentPref);
    preferences[m] = {
      ...structuredClone(currentPref),
      updatedAt: unchanged ? (prevPref.updatedAt || now) : now
    };
  }

  // Synced settings ONLY (device-local keys excluded)
  const settings = {};
  const baseSettings = base?.settings || {};
  for (const key of SYNCED_SETTING_KEYS) {
    const value = valid.settings[key];
    const prev = baseSettings[key];
    const unchanged = prev && stableJson(prev.value) === stableJson(value);
    settings[key] = { value, updatedAt: unchanged ? (prev.updatedAt || now) : now };
  }

  // History + clear marker
  const historyItems = (valid.history || []).map(safeTrack).filter(Boolean).slice(0, 100);
  const baseHistory = base?.history || { items: [], clearedAt: 0, updatedAt: 0 };
  const historyUnchanged = stableJson(baseHistory.items || []) === stableJson(historyItems);
  const historyClearedNow = historyItems.length === 0 && (baseHistory.items || []).length > 0;
  const history = {
    items: historyItems,
    // 0.6.59: an explicit clear (Settings) wins even when the list was already empty here.
    clearedAt: Math.max(historyClearedNow ? now : 0, Number(baseHistory.clearedAt) || 0, Math.min(now || Infinity, Number(valid.historyClearedAt) || 0)),
    updatedAt: historyUnchanged ? (baseHistory.updatedAt || now) : now
  };

  // Search history + clear marker
  const cleanSearch = {
    music: [...(valid.searchHistory?.music || [])],
    podcasts: [...(valid.searchHistory?.podcasts || [])],
    quran: [...(valid.searchHistory?.quran || [])]
  };
  const baseSearch = base?.searchHistory || { music: [], podcasts: [], quran: [], clearedAt: 0, updatedAt: 0 };
  const searchTotal = cleanSearch.music.length + cleanSearch.podcasts.length + cleanSearch.quran.length;
  const baseSearchTotal = (baseSearch.music?.length || 0) + (baseSearch.podcasts?.length || 0) + (baseSearch.quran?.length || 0);
  const searchUnchanged = stableJson({ music: baseSearch.music || [], podcasts: baseSearch.podcasts || [], quran: baseSearch.quran || [] }) === stableJson(cleanSearch);
  const searchClearedNow = searchTotal === 0 && baseSearchTotal > 0;
  const searchHistory = {
    ...cleanSearch,
    clearedAt: Math.max(searchClearedNow ? now : 0, Number(baseSearch.clearedAt) || 0, Math.min(now || Infinity, Number(valid.searchClearedAt) || 0)),
    updatedAt: searchUnchanged ? (baseSearch.updatedAt || now) : now
  };

  // Listening stats
  const listeningStats = {};
  const baseStats = base?.listeningStats || {};
  for (const [id, entry] of Object.entries(valid.listeningStats || {})) {
    const prev = baseStats[id];
    const unchanged = prev && stableJson({
      seconds: prev.seconds, plays: prev.plays, skips: prev.skips,
      completions: prev.completions, lastPlayed: prev.lastPlayed, kind: prev.kind
    }) === stableJson(entry);
    listeningStats[id] = {
      ...entry,
      updatedAt: unchanged ? (prev.updatedAt || now) : Math.max(Number(entry.lastPlayed) || 0, now)
    };
  }

  // Known tracks map (referenced tracks ONLY — keeps cloud documents small and fast)
  const referencedIds = new Set();
  for (const p of playlists) if (!p.deletedAt) for (const t of p.tracks || []) referencedIds.add(t.id);
  for (const t of historyItems) referencedIds.add(t.id);
  for (const [id, entry] of Object.entries(reactions)) if (!entry?.deletedAt) referencedIds.add(id);
  for (const [id, entry] of Object.entries(resume)) if (!entry?.deletedAt) referencedIds.add(id);
  for (const [id, entry] of Object.entries(completedEpisodes)) if (!entry?.deletedAt) referencedIds.add(id);
  for (const id of Object.keys(listeningStats)) referencedIds.add(id);

  const knownTracks = {};
  for (const id of referencedIds) {
    if (Object.keys(knownTracks).length >= 5000) break;
    const t = knownMap.get(id);
    if (t) knownTracks[id] = t;
  }

  return {
    schemaVersion: CLOUD_SYNC_SCHEMA_VERSION,
    playlists,
    reactions,
    dismissedTracks,
    subscriptions,
    resume,
    completedEpisodes,
    preferences,
    settings,
    history,
    searchHistory,
    listeningStats,
    knownTracks
  };
}

export function cloudDocumentComparable(doc) {
  if (!doc || typeof doc !== 'object') return null;
  const prefs = doc.preferences || {};
  const hist = doc.history || {};
  const search = doc.searchHistory || {};
  return {
    playlists: (doc.playlists || [])
      .filter(p => p && !p.deletedAt)
      .map(p => ({ id: p.id, name: p.name, description: p.description || '', color: Number(p.color) || 0, kind: p.kind || '', tracks: (p.tracks || []).map(safeTrack).filter(Boolean) })),
    reactions: Object.fromEntries(Object.entries(doc.reactions || {}).filter(([, v]) => v && !v.deletedAt && ['like', 'dislike'].includes(v.value)).map(([k, v]) => [k, v.value])),
    dismissedTracks: Object.fromEntries(Object.entries(doc.dismissedTracks || {}).filter(([, v]) => v && !v.deletedAt && Number.isFinite(Number(v.at))).map(([k, v]) => [k, Number(v.at)])),
    subscriptions: Object.fromEntries(Object.entries(doc.subscriptions || {}).filter(([, v]) => v && !v.deletedAt && v.feed).map(([k, v]) => [k, safeSubscription(v.feed)]).filter(([, f]) => !!f)),
    resume: Object.fromEntries(Object.entries(doc.resume || {}).filter(([, v]) => v && !v.deletedAt).map(([k, v]) => [k, { position: Number(v.position) || 0, duration: Number(v.duration) || 0, updatedAt: Number(v.updatedAt) || 0 }])),
    completedEpisodes: Object.fromEntries(Object.entries(doc.completedEpisodes || {}).filter(([, v]) => v && !v.deletedAt).map(([k, v]) => [k, Number(v.at) || 0])),
    preferences: {
      music: { genres: prefs.music?.genres || [], artists: prefs.music?.artists || [] },
      podcasts: { topics: prefs.podcasts?.topics || [], shows: prefs.podcasts?.shows || [] },
      quran: { reciters: prefs.quran?.reciters || [], reciter: prefs.quran?.reciter || '', surahs: prefs.quran?.surahs || [] }
    },
    settings: Object.fromEntries(SYNCED_SETTING_KEYS.map(k => [k, doc.settings?.[k]?.value])),
    history: (hist.items || []).map(t => t?.id).filter(Boolean),
    clearedAt: { history: Number(hist.clearedAt) || 0, search: Number(search.clearedAt) || 0 },
    searchHistory: { music: search.music || [], podcasts: search.podcasts || [], quran: search.quran || [] },
    listeningStats: Object.fromEntries(Object.entries(doc.listeningStats || {}).map(([k, v]) => [k, {
      seconds: v.seconds, plays: v.plays, skips: v.skips, completions: v.completions, lastPlayed: v.lastPlayed, kind: v.kind
    }]))
  };
}

export function syncedStateComparable(inputState) {
  return cloudDocumentComparable(stateToCloudDocument(inputState, null, 0));
}

/**
 * 0.6.77 (Gus: the TV "shows some of the songs i played on my phone since the clear, but not all of them", and the
 * cards differ). History entries carry no time, so each one takes its song's last play from that device's listening
 * stats. A device's list is newest first: after a clear, its songs end at the first one last played before the clear,
 * so a device that played something since no longer brings its whole old list back. An entry without stats (just
 * started) keeps its place after the entry before it.
 */
function timedHistory(hist, stats, clearedAt) {
  const out = [];
  let previous = Number.MAX_SAFE_INTEGER;
  for (const raw of hist.items || []) {
    const t = safeTrack(raw);
    if (!t) continue;
    const played = Number(stats?.[t.id]?.lastPlayed) || 0;
    if (clearedAt && played && played <= clearedAt) break;
    const at = played ? Math.min(played, previous) : previous;
    out.push({ t, at, played });
    previous = at;
  }
  return out;
}

function mergeVersionedMap(left = {}, right = {}, { keepDelete = true } = {}) {
  const out = {};
  for (const key of new Set([...Object.keys(left), ...Object.keys(right)])) {
    const a = left[key];
    const b = right[key];
    if (!a) { if (b && (keepDelete || !b.deletedAt)) out[key] = structuredClone(b); continue; }
    if (!b) { if (keepDelete || !a.deletedAt) out[key] = structuredClone(a); continue; }
    const ta = stampOf(a);
    const tb = stampOf(b);
    let chosen;
    if (tb > ta) chosen = b;
    else if (ta > tb) chosen = a;
    else if (!a.deletedAt && b.deletedAt) chosen = a;
    else if (a.deletedAt && !b.deletedAt) chosen = b;
    else chosen = stableJson(b) > stableJson(a) ? b : a;
    if (keepDelete || !chosen.deletedAt) out[key] = structuredClone(chosen);
  }
  return out;
}

function mergePlaylists(localList = [], remoteList = [], { initialMerge = false } = {}) {
  const localLiveNonStarter = localList.some(p => !p.deletedAt && !isDefaultStarterPlaylist(p));
  const remoteLiveNonStarter = remoteList.some(p => !p.deletedAt && !isDefaultStarterPlaylist(p));
  const localMap = new Map(localList.map(p => [p.id, p]));
  const remoteMap = new Map(remoteList.map(p => [p.id, p]));
  const orderedIds = [];
  for (const p of remoteList) if (!orderedIds.includes(p.id)) orderedIds.push(p.id);
  for (const p of localList) if (!orderedIds.includes(p.id)) orderedIds.push(p.id);

  const merged = [];
  for (const id of orderedIds) {
    const a = localMap.get(id);
    const b = remoteMap.get(id);
    if (initialMerge) {
      if (a && !b && isDefaultStarterPlaylist(a) && remoteLiveNonStarter) continue;
      if (b && !a && isDefaultStarterPlaylist(b) && localLiveNonStarter) continue;
    }
    if (!a) { merged.push(structuredClone(b)); continue; }
    if (!b) { merged.push(structuredClone(a)); continue; }

    if (initialMerge && !a.deletedAt && !b.deletedAt) {
      if (isDefaultStarterPlaylist(a) && !isDefaultStarterPlaylist(b)) {
        merged.push(structuredClone(b));
        continue;
      }
      if (isDefaultStarterPlaylist(b) && !isDefaultStarterPlaylist(a)) {
        merged.push(structuredClone(a));
        continue;
      }
      // Both sides modified the same custom playlist id before ever syncing: preserve both without duplicating same-ID tracks from older side unless distinct
      const primary = (stampOf(b) >= stampOf(a)) ? b : a;
      const secondary = primary === b ? a : b;
      const seenTrackIds = new Set((primary.tracks || []).map(t => t.id));
      const combinedTracks = [...(primary.tracks || [])];
      for (const t of secondary.tracks || []) {
        if (!seenTrackIds.has(t.id)) {
          seenTrackIds.add(t.id);
          combinedTracks.push(t);
        }
      }
      merged.push({
        ...structuredClone(primary),
        tracks: combinedTracks,
        updatedAt: Math.max(stampOf(a), stampOf(b))
      });
      continue;
    }

    const ta = stampOf(a);
    const tb = stampOf(b);
    let chosen;
    if (tb > ta) chosen = b;
    else if (ta > tb) chosen = a;
    else if (a.deletedAt && !b.deletedAt) chosen = a;
    else chosen = stableJson(b) > stableJson(a) ? b : a;
    merged.push(structuredClone(chosen));
  }
  return merged.slice(0, 500);
}

function mergePreferences(localPref = {}, remotePref = {}, { initialMerge = false } = {}) {
  const uniq = (a = [], b = [], max = 20) => [...new Set([...a, ...b])].slice(0, max);
  const aMusic = localPref.music || { genres: [], artists: [], updatedAt: 0 };
  const bMusic = remotePref.music || { genres: [], artists: [], updatedAt: 0 };
  const aPod = localPref.podcasts || { topics: [], shows: [], updatedAt: 0 };
  const bPod = remotePref.podcasts || { topics: [], shows: [], updatedAt: 0 };
  const aQuran = localPref.quran || { reciters: [], reciter: '', surahs: [], updatedAt: 0 };
  const bQuran = remotePref.quran || { reciters: [], reciter: '', surahs: [], updatedAt: 0 };

  if (initialMerge) {
    const musicWinner = (bMusic.updatedAt || 0) >= (aMusic.updatedAt || 0) ? bMusic : aMusic;
    const podWinner = (bPod.updatedAt || 0) >= (aPod.updatedAt || 0) ? bPod : aPod;
    const quranWinner = (bQuran.updatedAt || 0) >= (aQuran.updatedAt || 0) ? bQuran : aQuran;
    return {
      music: {
        genres: uniq(musicWinner.genres, (musicWinner === bMusic ? aMusic : bMusic).genres).filter(id => MUSIC_GENRES.some(g => g[0] === id)),
        artists: uniq(musicWinner.artists, (musicWinner === bMusic ? aMusic : bMusic).artists),
        updatedAt: Math.max(aMusic.updatedAt || 0, bMusic.updatedAt || 0)
      },
      podcasts: {
        topics: uniq(podWinner.topics, (podWinner === bPod ? aPod : bPod).topics).filter(id => PODCAST_TOPICS.some(p => p[0] === id)),
        shows: uniq(podWinner.shows, (podWinner === bPod ? aPod : bPod).shows),
        updatedAt: Math.max(aPod.updatedAt || 0, bPod.updatedAt || 0)
      },
      quran: {
        reciters: uniq(quranWinner.reciters, (quranWinner === bQuran ? aQuran : bQuran).reciters).filter(id => RECITERS.some(r => r.id === id)),
        reciter: quranWinner.reciter || (quranWinner === bQuran ? aQuran : bQuran).reciter || '',
        surahs: uniq(quranWinner.surahs, (quranWinner === bQuran ? aQuran : bQuran).surahs, 114).filter(n => Number.isInteger(n) && n >= 1 && n <= 114),
        updatedAt: Math.max(aQuran.updatedAt || 0, bQuran.updatedAt || 0)
      }
    };
  }

  return {
    music: structuredClone((bMusic.updatedAt || 0) >= (aMusic.updatedAt || 0) ? bMusic : aMusic),
    podcasts: structuredClone((bPod.updatedAt || 0) >= (aPod.updatedAt || 0) ? bPod : aPod),
    quran: structuredClone((bQuran.updatedAt || 0) >= (aQuran.updatedAt || 0) ? bQuran : aQuran)
  };
}

export function mergeCloudDocuments(localDoc, remoteDoc, { initialMerge = false } = {}) {
  const local = localDoc && localDoc.schemaVersion === CLOUD_SYNC_SCHEMA_VERSION ? localDoc : null;
  const remote = remoteDoc && remoteDoc.schemaVersion === CLOUD_SYNC_SCHEMA_VERSION ? remoteDoc : null;
  if (!local && !remote) return stateToCloudDocument({ version: 1, playlists: [] });
  if (!local) return structuredClone(remote);
  if (!remote) return structuredClone(local);

  const playlists = mergePlaylists(local.playlists, remote.playlists, { initialMerge });
  const reactions = mergeVersionedMap(local.reactions, remote.reactions);
  const dismissedTracks = mergeVersionedMap(local.dismissedTracks, remote.dismissedTracks);
  const subscriptions = mergeVersionedMap(local.subscriptions, remote.subscriptions);
  const resume = mergeVersionedMap(local.resume, remote.resume);
  const completedEpisodes = mergeVersionedMap(local.completedEpisodes, remote.completedEpisodes);

  // Completed episodes override stale resume entries for the same episode
  for (const [id, comp] of Object.entries(completedEpisodes)) {
    if (comp?.deletedAt) continue;
    const res = resume[id];
    if (res && !res.deletedAt && Number(comp.at || 0) >= Number(res.updatedAt || 0)) {
      resume[id] = { deletedAt: Number(comp.updatedAt || comp.at || Date.now()), updatedAt: Number(comp.updatedAt || comp.at || Date.now()) };
    }
  }

  const preferences = mergePreferences(local.preferences, remote.preferences, { initialMerge });
  const settings = mergeVersionedMap(local.settings, remote.settings, { keepDelete: false });

  // History & Search History honoring clear markers
  const localHist = local.history || { items: [], clearedAt: 0, updatedAt: 0 };
  const remoteHist = remote.history || { items: [], clearedAt: 0, updatedAt: 0 };
  const maxHistCleared = Math.max(Number(localHist.clearedAt) || 0, Number(remoteHist.clearedAt) || 0);
  const newerHistFirst = (Number(remoteHist.updatedAt) || 0) >= (Number(localHist.updatedAt) || 0) ? remoteHist : localHist;
  const olderHistSecond = newerHistFirst === remoteHist ? localHist : remoteHist;
  // Both devices' songs, ordered by when each was last played anywhere (the newer list wins ties).
  const timedById = new Map();
  for (const src of [newerHistFirst, olderHistSecond]) {
    if ((Number(src.updatedAt) || 0) <= maxHistCleared) continue;
    const stats = src === localHist ? local.listeningStats : remote.listeningStats;
    for (const entry of timedHistory(src, stats, maxHistCleared)) {
      const known = timedById.get(entry.t.id);
      if (!known) timedById.set(entry.t.id, { ...entry, order: timedById.size });
      else if (entry.played > known.played) timedById.set(entry.t.id, { ...entry, order: known.order });
    }
  }
  const mergedHistoryItems = [...timedById.values()]
    .sort((a, b) => (b.played || b.at) - (a.played || a.at) || a.order - b.order)
    .slice(0, 100)
    .map(entry => entry.t);
  const history = {
    items: mergedHistoryItems,
    clearedAt: maxHistCleared,
    updatedAt: Math.max(Number(localHist.updatedAt) || 0, Number(remoteHist.updatedAt) || 0, maxHistCleared)
  };

  const localSearch = local.searchHistory || { music: [], podcasts: [], quran: [], clearedAt: 0, updatedAt: 0 };
  const remoteSearch = remote.searchHistory || { music: [], podcasts: [], quran: [], clearedAt: 0, updatedAt: 0 };
  const maxSearchCleared = Math.max(Number(localSearch.clearedAt) || 0, Number(remoteSearch.clearedAt) || 0);
  const newerSearch = (Number(remoteSearch.updatedAt) || 0) >= (Number(localSearch.updatedAt) || 0) ? remoteSearch : localSearch;
  const olderSearch = newerSearch === remoteSearch ? localSearch : remoteSearch;
  const searchHistory = {
    music: [],
    podcasts: [],
    quran: [],
    clearedAt: maxSearchCleared,
    updatedAt: Math.max(Number(localSearch.updatedAt) || 0, Number(remoteSearch.updatedAt) || 0, maxSearchCleared)
  };
  for (const m of MODES) {
    const out = [];
    const seenQ = new Set();
    for (const src of [newerSearch, olderSearch]) {
      if ((Number(src.updatedAt) || 0) <= maxSearchCleared) continue;
      for (const q of src[m] || []) {
        const clean = typeof q === 'string' ? q.trim().slice(0, 120) : '';
        if (!clean || seenQ.has(clean.toLowerCase())) continue;
        seenQ.add(clean.toLowerCase());
        out.push(clean);
        if (out.length >= 30) break;
      }
      if (out.length >= 30) break;
    }
    searchHistory[m] = out;
  }

  // Listening stats (honor maxHistCleared if stats predate clear, otherwise max counters)
  const listeningStats = {};
  const allStatIds = new Set([
    ...Object.keys(local.listeningStats || {}),
    ...Object.keys(remote.listeningStats || {})
  ]);
  for (const id of allStatIds) {
    const a = local.listeningStats?.[id];
    const b = remote.listeningStats?.[id];
    // 0.6.77: judged by the last play, so stats from before a clear stay cleared even when a device re-sends them.
    const candidates = [a, b].filter(v => v && (Number(v.lastPlayed) || Number(v.updatedAt) || 0) > maxHistCleared);
    if (!candidates.length) continue;
    if (candidates.length === 1) {
      listeningStats[id] = structuredClone(candidates[0]);
      continue;
    }
    const [x, y] = candidates;
    listeningStats[id] = {
      seconds: Math.max(Number(x.seconds) || 0, Number(y.seconds) || 0),
      plays: Math.max(Number(x.plays) || 0, Number(y.plays) || 0),
      skips: Math.max(Number(x.skips) || 0, Number(y.skips) || 0),
      completions: Math.max(Number(x.completions) || 0, Number(y.completions) || 0),
      lastPlayed: Math.max(Number(x.lastPlayed) || 0, Number(y.lastPlayed) || 0),
      kind: (Number(y.lastPlayed) || 0) >= (Number(x.lastPlayed) || 0) ? y.kind : x.kind,
      updatedAt: Math.max(Number(x.updatedAt) || 0, Number(y.updatedAt) || 0)
    };
  }

  // KnownTracks union (referenced tracks ONLY — keeps merged cloud docs compact)
  const knownMap = new Map();
  for (const t of Object.values(local.knownTracks || {})) addKnown(knownMap, t);
  for (const t of Object.values(remote.knownTracks || {})) addKnown(knownMap, t);
  const mergedReferencedIds = new Set();
  for (const p of playlists) if (!p.deletedAt) for (const t of p.tracks || []) { addKnown(knownMap, t); mergedReferencedIds.add(t.id); }
  for (const t of mergedHistoryItems) { addKnown(knownMap, t); mergedReferencedIds.add(t.id); }
  for (const [id, entry] of Object.entries(reactions)) if (!entry?.deletedAt) mergedReferencedIds.add(id);
  for (const [id, entry] of Object.entries(resume)) if (!entry?.deletedAt) mergedReferencedIds.add(id);
  for (const [id, entry] of Object.entries(completedEpisodes)) if (!entry?.deletedAt) mergedReferencedIds.add(id);
  for (const id of Object.keys(listeningStats)) mergedReferencedIds.add(id);

  const knownTracks = {};
  for (const id of mergedReferencedIds) {
    if (Object.keys(knownTracks).length >= 5000) break;
    const t = knownMap.get(id);
    if (t) knownTracks[id] = t;
  }

  return {
    schemaVersion: CLOUD_SYNC_SCHEMA_VERSION,
    playlists,
    reactions,
    dismissedTracks,
    subscriptions,
    resume,
    completedEpisodes,
    preferences,
    settings,
    history,
    searchHistory,
    listeningStats,
    knownTracks
  };
}

export function applyCloudDocumentToState(currentState, mergedDoc) {
  const localValid = validateState(currentState);
  const doc = mergedDoc && mergedDoc.schemaVersion === CLOUD_SYNC_SCHEMA_VERSION ? mergedDoc : null;
  if (!doc) return localValid;

  const playlists = (doc.playlists || [])
    .filter(p => p && !p.deletedAt)
    .map(p => ({
      id: p.id,
      name: p.name,
      description: p.description || '',
      color: Number(p.color) || 0,
      ...(p.kind ? { kind: p.kind } : {}),
      tracks: (p.tracks || []).map(safeTrack).filter(Boolean)
    }));

  const reactions = {};
  for (const [id, entry] of Object.entries(doc.reactions || {})) {
    if (entry && !entry.deletedAt && ['like', 'dislike'].includes(entry.value)) {
      reactions[id] = entry.value;
    }
  }

  const dismissedTracks = {};
  for (const [id, entry] of Object.entries(doc.dismissedTracks || {})) {
    if (entry && !entry.deletedAt && Number.isFinite(Number(entry.at))) {
      dismissedTracks[id] = Number(entry.at);
    }
  }

  const subscriptions = Object.values(doc.subscriptions || {})
    .filter(entry => entry && !entry.deletedAt && entry.feed)
    .map(entry => safeSubscription(entry.feed))
    .filter(Boolean);

  const resume = {};
  for (const [id, entry] of Object.entries(doc.resume || {})) {
    if (entry && !entry.deletedAt && Number(entry.position) > 0) {
      resume[id] = {
        position: Number(entry.position),
        duration: Number(entry.duration) || 0,
        updatedAt: Number(entry.updatedAt) || 0
      };
    }
  }

  const completedEpisodes = {};
  for (const [id, entry] of Object.entries(doc.completedEpisodes || {})) {
    if (entry && !entry.deletedAt && Number.isFinite(Number(entry.at))) {
      completedEpisodes[id] = Number(entry.at);
    }
  }

  const preferences = {
    music: {
      genres: [...(doc.preferences?.music?.genres || [])],
      artists: [...(doc.preferences?.music?.artists || [])]
    },
    podcasts: {
      topics: [...(doc.preferences?.podcasts?.topics || [])],
      shows: [...(doc.preferences?.podcasts?.shows || [])]
    },
    quran: {
      reciters: [...(doc.preferences?.quran?.reciters || [])],
      reciter: doc.preferences?.quran?.reciter || '',
      surahs: [...(doc.preferences?.quran?.surahs || [])]
    }
  };

  // Preserve 100% of device-local settings; apply only synced settings
  const nextSettings = { ...structuredClone(localValid.settings) };
  for (const key of SYNCED_SETTING_KEYS) {
    if (doc.settings && Object.hasOwn(doc.settings, key) && doc.settings[key]?.value !== undefined) {
      nextSettings[key] = doc.settings[key].value;
    }
  }

  const knownTracksMap = new Map();
  for (const t of Object.values(doc.knownTracks || {})) addKnown(knownTracksMap, t);
  for (const p of playlists) for (const t of p.tracks || []) addKnown(knownTracksMap, t);
  for (const t of doc.history?.items || []) addKnown(knownTracksMap, t);

  const listeningStats = {};
  for (const [id, v] of Object.entries(doc.listeningStats || {})) {
    if (!v || typeof v !== 'object') continue;
    listeningStats[id] = {
      seconds: Number(v.seconds) || 0,
      plays: Number(v.plays) || 0,
      skips: Number(v.skips) || 0,
      completions: Number(v.completions) || 0,
      lastPlayed: Number(v.lastPlayed) || 0,
      kind: v.kind || 'music'
    };
  }

  return validateState({
    version: localValid.version,
    playlists,
    reactions,
    subscriptions,
    knownTracks: [...knownTracksMap.values()].slice(-10000),
    history: (doc.history?.items || []).map(safeTrack).filter(Boolean).slice(0, 100),
    // 0.6.77: a clear made on another device reaches this one, so it can clean up the same way (Home, queue).
    historyClearedAt: Math.max(Number(doc.history?.clearedAt) || 0, Number(localValid.historyClearedAt) || 0),
    searchClearedAt: Math.max(Number(doc.searchHistory?.clearedAt) || 0, Number(localValid.searchClearedAt) || 0),
    searchHistory: {
      music: [...(doc.searchHistory?.music || [])],
      podcasts: [...(doc.searchHistory?.podcasts || [])],
      quran: [...(doc.searchHistory?.quran || [])]
    },
    settings: nextSettings,
    preferences,
    listeningStats,
    resume,
    completedEpisodes,
    dismissedTracks
  });
}
