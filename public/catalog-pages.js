// 0.6.29 Phase 3C: richer artist and album pages (hero, Top songs, Albums & Singles).
// Pure model + markup so phone, TV and desktop share it; app.js owns events and playback.
import {t as tr, countLabel} from './i18n.js';

export const TOP_SONGS_COLLAPSED = 5;
const RELEASE_TYPES = new Set(['album', 'single', 'ep']);
const escapeText = value => String(value ?? '').replace(/[&<>"']/g, ch => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[ch]));

function releaseType(entity) {
  const declared = String(entity?.albumType || '').toLowerCase();
  if (RELEASE_TYPES.has(declared)) return declared;
  const section = String(entity?.section || '').toLowerCase();
  if (/single/.test(section)) return 'single';
  if (/\bep\b/.test(section)) return 'ep';
  return 'album';
}

/** Releases newest first; undated releases keep provider order after dated ones. */
export function catalogReleases(entities, artistId = '') {
  const albums = (entities || []).filter(entity => entity?.type === 'album' && entity.id
    && !/featured|appears on|participa/i.test(String(entity.section || ''))
    && (!artistId || !entity.artistId || entity.artistId === artistId));
  return albums
    .map((entity, index) => ({...entity, albumType: releaseType(entity), index}))
    .sort((a, b) => (Number(b.year) || 0) - (Number(a.year) || 0) || a.index - b.index)
    .map(({index, ...entity}) => entity);
}

export function catalogRelatedArtists(entities, artistId = '') {
  return (entities || []).filter(entity => entity?.type === 'artist' && entity.id && entity.id !== artistId).slice(0, 12);
}

export function catalogPageModel({type, id = '', title = '', header = null, tracks = [], entities = []} = {}) {
  if (type !== 'artist' && type !== 'album') return null;
  const hero = {
    type,
    title: String(header?.title || title || '').trim(),
    thumbnail: header?.thumbnail || (type === 'album' ? tracks.find(t => t?.thumbnail)?.thumbnail : '') || '',
    albumType: type === 'album' ? (RELEASE_TYPES.has(header?.albumType) ? header.albumType : 'album') : '',
    year: Number(header?.year) || 0,
    artist: type === 'album' ? String(header?.artist || tracks[0]?.artist || '') : '',
    artistId: type === 'album' ? String(header?.artistId || '') : ''
  };
  return {
    type,
    id,
    hero,
    allSongsId: type === 'artist' && /^VL[\w-]{8,150}$/.test(header?.allSongsId || '') ? header.allSongsId : '',
    tracks: tracks.filter(Boolean),
    releases: type === 'artist' ? catalogReleases(entities, id) : [],
    related: type === 'artist' ? catalogRelatedArtists(entities, id) : []
  };
}

export function releaseCaption(entity) {
  const label = entity.albumType === 'single' ? tr('Single') : entity.albumType === 'ep' ? tr('EP') : tr('Album');
  return entity.year ? `${label} · ${entity.year}` : label;
}

export function renderCatalogHero(model, {esc = escapeText, icon = () => '', loading = false, totalSeconds = 0, formatTime = s => `${Math.round(s / 60)} min`} = {}) {
  const {hero, tracks, type} = model;
  const eyebrow = type === 'artist' ? tr('ARTIST') : hero.albumType === 'single' ? tr('SINGLE') : hero.albumType === 'ep' ? tr('EP') : tr('ALBUM');
  const art = hero.thumbnail
    ? `<img src="${esc(hero.thumbnail)}" alt="" referrerpolicy="no-referrer" data-catalog-hero-art>`
    : `<span class="catalog-hero-fallback">${icon(type === 'artist' ? 'mic' : 'music')}</span>`;
  const meta = type === 'album'
    ? [hero.artist ? (hero.artistId ? `<button type="button" class="catalog-hero-artist-link" data-catalog-artist="${esc(hero.artistId)}">${esc(hero.artist)}</button>` : `<span>${esc(hero.artist)}</span>`) : '',
       hero.year ? `<span>${hero.year}</span>` : '',
       tracks.length ? `<span>${esc(countLabel(tracks.length, '{count} song', '{count} songs'))}${totalSeconds ? ` · ${esc(formatTime(totalSeconds))}` : ''}</span>` : ''].filter(Boolean).join('<span aria-hidden="true">·</span>')
    : '';
  const actions = !loading && tracks.length
    ? `<div class="catalog-hero-actions"><button class="button primary" id="catalog-play">${icon('play')}${esc(tr('Play'))}</button><button class="button secondary" id="catalog-shuffle">${icon('shuffle')}${esc(tr('Shuffle'))}</button></div>`
    : '';
  return `<header class="catalog-hero catalog-hero-${type}"><div class="catalog-hero-art">${art}</div><div class="catalog-hero-copy"><p class="catalog-hero-eyebrow">${esc(eyebrow)}</p><h1>${esc(hero.title)}</h1>${meta ? `<p class="catalog-hero-meta">${meta}</p>` : ''}${actions}</div></header>`;
}

export function renderTopSongsHead(model, {expanded = false, esc = escapeText} = {}) {
  if (model.type !== 'artist' || !model.tracks.length) return '';
  // 0.6.44: YouTube Music's "Show all" playlist holds every song by the artist.
  const more = model.allSongsId
    ? `<button type="button" class="button secondary catalog-songs-toggle catalog-all-songs" id="catalog-all-songs">${esc(tr('All songs'))} ›</button>`
    : model.tracks.length > TOP_SONGS_COLLAPSED
    ? `<button type="button" class="button ghost catalog-songs-toggle" id="catalog-songs-toggle" aria-expanded="${expanded}">${esc(expanded ? tr('Show fewer') : tr('Show all {count}', {count: model.tracks.length}))}</button>`
    : '';
  return `<div class="catalog-section-head"><h2>${esc(tr('Top songs'))}</h2>${more}</div>`;
}

export function visibleCatalogTracks(model, expanded = false) {
  return model.type === 'artist' && !expanded ? model.tracks.slice(0, TOP_SONGS_COLLAPSED) : model.tracks;
}

export function renderCatalogShelves(model, {esc = escapeText, icon = () => ''} = {}) {
  const card = (entity, index, kind) => {
    const art = entity.thumbnail
      ? `<img src="${esc(entity.thumbnail)}" alt="" loading="lazy" referrerpolicy="no-referrer">`
      : `<span class="catalog-card-fallback">${icon(kind === 'artist' ? 'mic' : 'music')}</span>`;
    const caption = kind === 'artist' ? '' : `<small>${esc(releaseCaption(entity))}</small>`;
    return `<button type="button" class="catalog-shelf-card${kind === 'artist' ? ' is-artist' : ''}" data-catalog-${kind === 'artist' ? 'related' : kind}="${index}" title="${esc(entity.title)}"><span class="catalog-shelf-art">${art}</span><strong>${esc(entity.title)}</strong>${caption}</button>`;
  };
  const shelf = (id, title, items, kind) => items.length
    ? `<section class="catalog-shelf" data-catalog-shelf="${id}"><div class="catalog-section-head"><h2>${esc(title)}</h2></div><div class="catalog-shelf-row">${items.map((e, i) => card(e, i, kind)).join('')}</div></section>`
    : '';
  // 0.6.44: a full-width way into every song, right after Top songs.
  const allSongs = model.type === 'artist' && model.allSongsId && model.tracks.length
    ? `<button type="button" class="button secondary catalog-all-songs-wide" id="catalog-all-songs-wide">${icon('music')}${esc(tr('See all songs'))}</button>`
    : '';
  return allSongs + shelf('releases', tr('Albums & Singles'), model.releases, 'release') + shelf('related', tr('Related artists'), model.related, 'artist');
}
