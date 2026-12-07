// 0.6.31: artists the listener opened are remembered on this device only (name, picture, id).
// They keep the artist card and photo in search even when a live artist lookup returns nothing,
// and give recent searches their picture. Never synced; no network use.
import {safeThumbnail} from './catalog-schema.js';

const KEY = 'breeze.knownArtists.v1';
const MAX = 200;
const ARTIST_ID = /^UC[\w-]{22}$/;

export function loadKnownArtists(storage = globalThis.localStorage) {
  try {
    const value = JSON.parse(storage?.getItem(KEY) || '[]');
    return Array.isArray(value)
      ? value.filter(a => a && ARTIST_ID.test(a.id || '') && typeof a.title === 'string' && a.title.trim())
        .map(a => ({type: 'artist', id: a.id, title: a.title.slice(0, 300), thumbnail: safeThumbnail(a.thumbnail) || ''}))
      : [];
  } catch {
    return [];
  }
}

/** 0.6.59: Clear history & preferences → Searches forgets them too. */
export function forgetKnownArtists(storage = globalThis.localStorage) {
  try { storage?.removeItem(KEY); return true; } catch { return false; }
}

export function rememberArtist(entity, storage = globalThis.localStorage) {
  if (!entity || entity.type !== 'artist' || !ARTIST_ID.test(entity.id || '') || !String(entity.title || '').trim()) return false;
  try {
    const list = loadKnownArtists(storage);
    const previous = list.find(a => a.id === entity.id);
    const next = {
      type: 'artist',
      id: entity.id,
      title: String(entity.title).trim().slice(0, 300),
      thumbnail: safeThumbnail(entity.thumbnail) || previous?.thumbnail || ''
    };
    storage?.setItem(KEY, JSON.stringify([next, ...list.filter(a => a.id !== entity.id)].slice(0, MAX)));
    return true;
  } catch {
    return false;
  }
}
