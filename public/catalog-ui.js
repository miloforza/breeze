import {countLabel} from './i18n.js';
import {safeTrack} from './domain.js';
import {safeThumbnail} from './catalog-schema.js';

export function cleanCatalogEntity(value) {
  if (!value || !['artist','album','podcast'].includes(value.type) || !/^[\w-]{1,160}$/.test(value.id || '') || !value.title) return null;
  const thumbnail=safeThumbnail(value.thumbnail);
  return {id:value.id,type:value.type,title:String(value.title).slice(0,300),artist:String(value.artist||'').slice(0,200),artistId:/^[\w-]{1,160}$/.test(value.artistId||'')?value.artistId:'',thumbnail,year:String(value.year||'').slice(0,12),albumType:['album','single','ep'].includes(value.albumType)?value.albumType:'',section:String(value.section||'').slice(0,80),source:'youtube-music'};
}

/** 0.6.29: artist/album page hero, sanitized like entities before it reaches the page. */
export function cleanCatalogHeader(value) {
  if (!value || !['artist','album'].includes(value.type) || !value.title) return null;
  const year=Number(value.year)||0;
  return {type:value.type,title:String(value.title).slice(0,300),thumbnail:safeThumbnail(value.thumbnail),albumType:['album','single','ep'].includes(value.albumType)?value.albumType:'',year:year>=1900&&year<=2100?year:0,artist:String(value.artist||'').slice(0,200),artistId:/^[\w-]{1,160}$/.test(value.artistId||'')?value.artistId:'',allSongsId:value.type==='artist'&&/^VL[\w-]{8,150}$/.test(value.allSongsId||'')?value.allSongsId:''};
}

export function searchLocalLibrary(state, query, mode, downloaded=[]) {
  const tokens=String(query).normalize('NFKC').toLocaleLowerCase().split(/\s+/).filter(Boolean);
  const matches=value=>tokens.every(token=>String(value).normalize('NFKC').toLocaleLowerCase().includes(token));
  const candidates=[...(state.knownTracks||[]),...(state.history||[]),...(state.playlists||[]).flatMap(p=>p.tracks||[]),...downloaded];
  const unique=new Map();
  for(const input of candidates){const t=safeTrack(input);if(t&&t.kind===mode&&matches(t.title+' '+t.artist+' '+(t.catalog?.album?.title||'')))unique.set(t.id,t);}
  return {tracks:[...unique.values()],entities:(state.playlists||[]).filter(p=>matches(p.name)&&p.tracks.some(t=>t.kind===mode)).map(p=>({id:p.id,type:'playlist',title:p.name,artist:countLabel(p.tracks.filter(t=>t.kind===mode).length,'{count} track','{count} tracks'),source:'library'})),source:'library',nextCursor:null};
}

export function catalogTrackDetail(track) {
  const c=track.catalog;
  return [c?.album?.title,c?.version,c?.explicit?'Explicit':''].filter(Boolean).join(' · ');
}

export function playlistMatches(query, entries, limit = 3) {
  const key = title => String(title || '').normalize('NFKC').trim().toLocaleLowerCase().replace(/\s+/g,' ');
  const search = key(query);
  const exact = entries.filter(entry => key(entry.title) === search);
  const seen = new Set();
  return [...exact,...entries].filter(entry => {
    const id = entry.source + ':' + entry.id;
    return entry.type === 'playlist' && !seen.has(id) && seen.add(id);
  }).slice(0,limit).map(entry => ({...entry,exactMatch:key(entry.title)===search}));
}

/** 0.6.29.1: artist pages are reachable from songs, Now Playing and plain searches. */
const TOPIC_SUFFIX = /\s+-\s+topic$/i;
const CONNECTORS = new Set(['e', 'and', 'y', 'et']);
export function artistNameKey(value) {
  const words = String(value || '').normalize('NFKD').replace(/\p{M}/gu, '').toLowerCase().replace(TOPIC_SUFFIX, '').replace(/[^\p{L}\p{N}]+/gu, ' ').trim().split(' ').filter(Boolean);
  // "&", "e", "and" between names are the same thing: "Zezé Di Camargo & Luciano" = "zeze di camargo e luciano".
  return words.filter((word, i) => !(CONNECTORS.has(word) && i > 0 && i < words.length - 1)).join(' ');
}
export function trackArtistRef(track) {
  if (!track || track.kind !== 'music' || track.source === 'local-demo') return null;
  const listed = Array.isArray(track.catalog?.artists) ? track.catalog.artists.find(a => a && String(a.name || '').trim()) : null;
  const name = String(listed ? listed.name : String(track.artist || '').split(/\s*,\s*|\s+(?:feat\.?|ft\.?|featuring)\s+/i)[0]).replace(TOPIC_SUFFIX, '').trim().slice(0, 200);
  if (!name || /^youtube(?: music)?$/i.test(name)) return null;
  return {id: listed && /^UC[\w-]{22}$/.test(listed.id || '') ? listed.id : '', name};
}
export function matchingArtist(name, entities) {
  const key = artistNameKey(name);
  if (!key) return null;
  return (entities || []).find(e => e?.type === 'artist' && e.id && artistNameKey(e.title) === key) || null;
}
export function trackAlbumRef(track) {
  if (!track || track.kind !== 'music' || track.source === 'local-demo') return null;
  const album = track.catalog?.album, title = String(album?.title || '').trim().slice(0, 300);
  return album && /^(?:MPRE|OLAK)[\w-]{4,100}$/.test(album.id || '') && title ? {id: album.id, title} : null;
}

/**
 * 0.6.30: artists a search names, best first. Exact names lead; then artists among the provider's
 * first results whose name contains every typed word (so "zeze di camargo" also finds
 * "Zezé Di Camargo & Luciano").
 */
export function matchingArtists(query, entities, {max = 3, window = 6} = {}) {
  const key = artistNameKey(query);
  if (!key) return [];
  const words = key.split(' ');
  const artists = (entities || []).filter(e => e?.type === 'artist' && e.id && e.title);
  const exact = artists.filter(e => artistNameKey(e.title) === key);
  const close = artists.slice(0, window).filter(e => {
    if (exact.includes(e)) return false;
    const name = artistNameKey(e.title).split(' ');
    return words.every(word => name.some(part => part.startsWith(word)));
  });
  const seen = new Set();
  return [...exact, ...close].filter(e => !seen.has(e.id) && seen.add(e.id)).slice(0, max);
}

/**
 * 0.6.44: puts YouTube Music's top result first in the song list and marks it, so the
 * search screen can highlight it. A duplicate further down is dropped. Without a top
 * result the songs come back unchanged.
 */
export function withTopResult(result, top) {
  if (!result || !top || typeof top.id !== 'string' || !top.id) return result;
  const tracks = (result.tracks || []).filter(track => track?.id !== top.id);
  const kind = top.topKind === 'video' ? 'video' : 'song';
  return {...result, tracks: [top, ...tracks], top: {id: top.id, kind}};
}
