/** Instant local + debounced unauthenticated live search suggestions UI & matcher. */
import { GENRES, normalizeGenreText, visibleHomeGenres } from './genres.js';
import { SURAHS } from './discovery.js';
import { RECITERS, parseYoutube } from './domain.js';
import { safeThumbnail } from './catalog-schema.js';
import { artistNameKey } from './catalog-ui.js';

export function isUrlLikeInput(value) {
  const q = String(value || '').trim();
  if (!q) return false;
  return Boolean(parseYoutube(q)) || /^(?:https?:\/\/|www\.|youtu\.be\/)/i.test(q);
}

function normalizeSuggestionKey(item) {
  return `${item.type}:${item.genreId || item.surahNumber || ''}:${normalizeGenreText(item.text)}`;
}

/** Collect matching local items (recent searches, genres, library playlists/tracks/artists, surahs/reciters). */
export function localSearchSuggestions(query, { state, mode = 'music', scope = 'catalog', offlineTracks = [], region = '', max = 6, knownArtists = [] } = {}) {
  const raw = String(query || '').trim();
  if (isUrlLikeInput(raw)) {
    const label = mode === 'podcasts' && !parseYoutube(raw) ? 'Open podcast link' : 'Open YouTube link';
    return [{ type: 'url', text: raw, label, source: 'local' }];
  }
  const q = normalizeGenreText(raw);
  const results = [];
  const seen = new Set();
  const push = item => {
    if (!item?.text || results.length >= max) return;
    const key = normalizeSuggestionKey(item);
    if (seen.has(key)) return;
    seen.add(key);
    results.push(item);
  };

  const history = Array.isArray(state?.searchHistory?.[mode]) ? state.searchHistory[mode] : [];
  // 0.6.31: an artist the listener opened before keeps their picture in recent searches.
  const artists = mode === 'music' ? knownArtists : [];
  const artistFor = text => { const key = artistNameKey(text); return key ? artists.find(a => artistNameKey(a.title) === key) : null; };
  const historyKeys = new Set();
  for (const term of history) {
    const norm = normalizeGenreText(term);
    if (!q || norm.startsWith(q) || norm.includes(q)) {
      const artist = artistFor(term);
      historyKeys.add(artistNameKey(term));
      push({ type: 'history', text: term, subtitle: 'Recent search', source: 'local', ...(artist ? { artistPhoto: true, thumbnail: artist.thumbnail } : {}) });
    }
  }
  // Artists opened before are suggested with their picture while typing, even offline.
  if (q.length >= 2) {
    for (const artist of artists) {
      if (historyKeys.has(artistNameKey(artist.title))) continue;
      const words = artistNameKey(artist.title).split(' ');
      if (artistNameKey(raw).split(' ').every(word => words.some(part => part.startsWith(word)))) {
        push({ type: 'artist', id: artist.id, text: artist.title, thumbnail: artist.thumbnail, subtitle: 'Artist', source: 'local' });
      }
    }
  }

  if (mode === 'music' && q.length >= 1) {
    const homeIds = new Set(visibleHomeGenres(state, region, 16).map(g => g.id));
    const sorted = [...GENRES].sort((a, b) => Number(homeIds.has(b.id)) - Number(homeIds.has(a.id)));
    const genreHits = [];
    for (const genre of sorted) {
      const terms = [genre.label, ...(genre.aliases || [])].map(normalizeGenreText);
      const exact = terms.some(t => t === q);
      const prefix = terms.some(t => t.startsWith(q) || (` ${t}`).includes(` ${q}`));
      if (exact || prefix) genreHits.push({ genre, rank: exact ? 2 : 1 });
    }
    genreHits.sort((a, b) => b.rank - a.rank);
    for (const { genre } of genreHits.slice(0, q.length <= 2 ? 3 : 2)) {
      push({ type: 'genre', genreId: genre.id, text: genre.label, subtitle: 'Genre', source: 'local' });
    }
  }

  if (mode === 'quran' && q.length >= 1) {
    const num = /^\d{1,3}$/.test(raw) ? Number(raw) : 0;
    if (num >= 1 && num <= 114) {
      const s = SURAHS[num - 1];
      if (s) push({ type: 'surah', surahNumber: s.id, text: `${s.name} recitation`, display: `${s.id}. ${s.name}`, subtitle: s.meaning, source: 'local' });
    }
    for (const s of SURAHS) {
      if (normalizeGenreText(`${s.name} ${s.meaning || ''} ${s.arabic}`).includes(q)) {
        push({ type: 'surah', surahNumber: s.id, text: `${s.name} recitation`, display: `${s.id}. ${s.name}`, subtitle: s.meaning, source: 'local' });
      }
    }
    for (const r of RECITERS) {
      if (normalizeGenreText(`${r.name} ${r.search}`).includes(q)) {
        push({ type: 'reciter', text: `${r.search} Quran`, display: r.name, subtitle: 'Reciter', source: 'local' });
      }
    }
  }

  if (q.length >= 2 && state) {
    for (const playlist of state.playlists || []) {
      const kind = playlist.mode || mode;
      if (kind !== mode) continue;
      if (normalizeGenreText(playlist.name).includes(q)) {
        push({ type: 'query', text: playlist.name, subtitle: scope === 'library' ? 'Your playlist' : 'Playlist', source: 'library' });
      }
    }
    if (mode === 'podcasts') {
      for (const feed of state.subscriptions || []) {
        if (normalizeGenreText(`${feed.title} ${feed.author || ''}`).includes(q)) {
          push({ type: 'query', text: feed.title, subtitle: 'Followed podcast', source: 'library' });
        }
      }
    }
    const pool = [...(offlineTracks || []), ...(state.history || []), ...(state.knownTracks || [])];
    const artistSeen = new Set();
    for (const track of pool) {
      if (!track || track.kind !== mode) continue;
      const artist = String(track.artist || '').replace(/\s+-\s+Topic\s*$/i, '').trim();
      if (artist && !artistSeen.has(artist.toLowerCase()) && normalizeGenreText(artist).includes(q)) {
        artistSeen.add(artist.toLowerCase());
        push({ type: 'query', text: artist, subtitle: 'Artist', source: 'library' });
      }
      if (normalizeGenreText(track.title).includes(q)) {
        push({ type: 'query', text: track.title, subtitle: artist || 'In library', source: 'library' });
      }
      if (results.length >= max) break;
    }
  }

  return results.slice(0, max);
}

/** Combine instant local suggestions with debounced remote completions without duplicates. */
export function mergeSuggestions(local = [], remote = [], max = 10) {
  const merged = [];
  const seenText = new Map();
  for (const raw of [...local, ...remote]) {
    if (!raw?.text) continue;
    // 0.6.30: artist/album suggestions without a usable id behave like plain searches.
    const item = (raw.type === 'artist' || raw.type === 'album') && !isEntitySuggestion(raw) ? { ...raw, type: 'query' } : raw;
    const key = normalizeGenreText(item.text);
    // Avoid repeating identical text unless distinct genre action; a pictured artist replaces its plain text twin.
    if (item.type !== 'genre' && seenText.has(key)) {
      const at = seenText.get(key);
      // A recent search stays a search (0.6.31: it brings back the results with the artist card).
      if (isEntitySuggestion(item) && !isEntitySuggestion(merged[at]) && merged[at].type !== 'genre' && merged[at].type !== 'history') merged[at] = item;
      continue;
    }
    if (merged.some(existing => normalizeSuggestionKey(existing) === normalizeSuggestionKey(item))) continue;
    seenText.set(key, merged.length);
    merged.push(item);
  }
  const artists = merged.filter(item => item.type === 'artist').slice(0, 3);
  return [...artists, ...merged.filter(item => !artists.includes(item))].slice(0, max);
}

export function isEntitySuggestion(item) {
  return (item?.type === 'artist' || item?.type === 'album') && /^[\w-]{1,160}$/.test(item.id || '') && !!item.text;
}

export function createSearchHelper({ form, input, list, getMode, getScope, getState, getOfflineTracks, getRegion, getKnownArtists, fetchSuggestions, onSelect, tr = s => s, esc = s => String(s ?? ''), icon = () => '' } = {}) {
  if (!form || !input || !list) return { close() {}, destroy() {} };
  let open = false, activeIndex = -1, draft = '', items = [], debounceTimer = null, abortController = null, seq = 0, closedBySubmit = false;

  const setExpanded = value => input.setAttribute('aria-expanded', value ? 'true' : 'false');
  function close() {
    open = false; activeIndex = -1;
    list.classList.add('hidden'); list.innerHTML = '';
    input.removeAttribute('aria-activedescendant');
    setExpanded(false);
  }
  function cancelNetwork() {
    clearTimeout(debounceTimer); debounceTimer = null;
    abortController?.abort(); abortController = null;
  }
  const isTv = () => !!list.ownerDocument?.body?.classList?.contains('android-tv');
  /** 0.6.59: on the phone the list ends 12 px above the floating mini player; with the keyboard open it reached it. */
  function fitAbovePlayer() {
    const doc = list.ownerDocument, view = doc?.defaultView, bar = doc?.querySelector?.('.player-bar');
    let room = 0;
    if (!isTv() && bar && view?.getComputedStyle?.(bar).position === 'fixed') {
      const barTop = bar.getBoundingClientRect().top, listTop = list.getBoundingClientRect().top;
      if (barTop > listTop) room = Math.floor(barTop - listTop - 12);
    }
    if (room >= 96) list.style.setProperty('--suggest-room', room + 'px');
    else list.style.removeProperty('--suggest-room');
  }
  const onViewportResize = () => { if (open) fitAbovePlayer(); };
  list.ownerDocument?.defaultView?.addEventListener?.('resize', onViewportResize);
  function render() {
    if (!open || !items.length) { close(); return; }
    list.classList.remove('hidden');
    setExpanded(true);
    fitAbovePlayer();
    const tab = isTv() ? '0' : '-1';
    list.innerHTML = items.map((item, i) => {
      const selected = i === activeIndex;
      const entity = isEntitySuggestion(item), pictured = entity || item.artistPhoto === true, photo = pictured ? safeThumbnail(item.thumbnail) : '';
      const subtitle = entity ? tr(item.type === 'artist' ? 'Artist' : 'Album') + (item.type === 'album' && item.artist ? ' · ' + item.artist : '') : item.subtitle ? tr(item.subtitle) : '';
      const badge = subtitle ? `<span class="search-suggest-sub">${esc(subtitle)}</span>` : '';
      const kindIcon = entity ? 'music' : item.type === 'history' ? 'clock' : item.type === 'genre' ? 'music' : item.type === 'url' ? 'play' : item.type === 'reciter' ? 'mic' : 'search';
      const title = item.label ? tr(item.label) : (item.display || item.text);
      const fill = !isTv() && (item.type === 'query' || item.type === 'history')
        ? `<button type="button" class="search-suggest-fill" data-suggest-fill="${i}" tabindex="-1" aria-label="${esc(tr('Use suggestion'))}" title="${esc(tr('Use suggestion'))}">↖</button>`
        : '';
      return `<div class="search-suggest-row"><button type="button" id="search-suggest-opt-${i}" class="search-suggest-item ${selected ? 'active' : ''}" role="option" aria-selected="${selected ? 'true' : 'false'}" data-suggest-index="${i}" tabindex="${tab}"><span class="search-suggest-icon${pictured ? ` search-suggest-photo search-suggest-${entity ? item.type : 'artist'}` : ''}">${photo ? `<img src="${esc(photo)}" alt="" loading="lazy" referrerpolicy="no-referrer" data-artwork>` : icon(kindIcon)}</span><span class="search-suggest-copy"><strong>${esc(title)}</strong>${badge}</span></button>${fill}</div>`;
    }).join('');
    if (activeIndex >= 0) input.setAttribute('aria-activedescendant', `search-suggest-opt-${activeIndex}`);
    else input.removeAttribute('aria-activedescendant');
  }

  function updateHighlights() {
    list.querySelectorAll('[data-suggest-index]').forEach((el, i) => {
      const sel = i === activeIndex;
      el.classList.toggle('active', sel);
      el.setAttribute('aria-selected', sel ? 'true' : 'false');
    });
    if (activeIndex >= 0) input.setAttribute('aria-activedescendant', `search-suggest-opt-${activeIndex}`);
    else input.removeAttribute('aria-activedescendant');
  }

  function refreshSuggestions({ network = true, live = false } = {}) {
    if (isTv() && !live) { close(); return; }
    const q = input.value;
    draft = q;
    const trimmed = q.trim();
    const mode = getMode?.() || 'music';
    const scope = getScope?.() || 'catalog';
    const region = getRegion?.() || '';
    const local = localSearchSuggestions(trimmed, { state: getState?.(), mode, scope, offlineTracks: getOfflineTracks?.() || [], region, max: isTv() ? 5 : 6, knownArtists: getKnownArtists?.() || [] });

    if (!trimmed && !local.length) { items = []; close(); return; }
    items = mergeSuggestions(local, [], isTv() ? 6 : 8);
    activeIndex = -1;
    open = items.length > 0;
    render();

    cancelNetwork();
    if (!network || trimmed.length < 2 || scope === 'library' || isUrlLikeInput(trimmed) || navigator.onLine === false || !fetchSuggestions) return;

    const currentSeq = ++seq;
    const ctrl = new AbortController();
    abortController = ctrl;
    debounceTimer = setTimeout(async () => {
      try {
        const remote = await fetchSuggestions(trimmed, { mode, region, signal: ctrl.signal });
        if (ctrl.signal.aborted || currentSeq !== seq || closedBySubmit) return;
        if (!isTv() && document.activeElement !== input) return;
        const freshLocal = localSearchSuggestions(input.value.trim(), { state: getState?.(), mode: getMode?.(), scope: getScope?.(), offlineTracks: getOfflineTracks?.() || [], region: getRegion?.(), max: isTv() ? 4 : 5, knownArtists: getKnownArtists?.() || [] });
        items = mergeSuggestions(freshLocal, Array.isArray(remote) ? remote : [], isTv() ? 7 : 9);
        activeIndex = -1;
        open = items.length > 0;
        render();
      } catch {
        // Ignore cancelled or transient live suggestion errors; local suggestions stay usable.
      }
    }, 180);
  }

  const onInput = () => { closedBySubmit = false; refreshSuggestions({ network: true, live: isTv() }); };
  const onFocus = () => { closedBySubmit = false; if (isTv()) return; if (input.value.trim() || (getState?.()?.searchHistory?.[getMode?.()]?.length)) refreshSuggestions({ network: false }); };
  const onSubmit = () => { closedBySubmit = true; cancelNetwork(); close(); };
  const onKeyDown = e => {
    if (!open || !items.length) return;
    if (e.key === 'ArrowDown') {
      e.preventDefault();
      activeIndex = activeIndex + 1 >= items.length ? 0 : activeIndex + 1;
      input.value = items[activeIndex].text;
      updateHighlights();
    } else if (e.key === 'ArrowUp') {
      e.preventDefault();
      if (activeIndex <= 0) { activeIndex = -1; input.value = draft; }
      else { activeIndex -= 1; input.value = items[activeIndex].text; }
      updateHighlights();
    } else if (e.key === 'Escape') {
      e.preventDefault();
      input.value = draft;
      close();
    } else if (e.key === 'Enter' && activeIndex >= 0 && items[activeIndex]) {
      e.preventDefault();
      const chosen = items[activeIndex];
      close();
      cancelNetwork();
      onSelect?.(chosen);
    }
  };
  const onPointerDown = e => {
    if (list.contains(e.target)) e.preventDefault();
    else if (!form.contains(e.target)) close();
  };
  const onClick = e => {
    const fill = e.target.closest('[data-suggest-fill]');
    if (fill) {
      const idx = Number(fill.dataset.suggestFill);
      const chosen = items[idx];
      if (chosen) { input.value = chosen.text; input.focus(); refreshSuggestions({ network: true }); }
      return;
    }
    const row = e.target.closest('[data-suggest-index]');
    if (!row) return;
    const chosen = items[Number(row.dataset.suggestIndex)];
    if (!chosen) return;
    close();
    cancelNetwork();
    onSelect?.(chosen);
  };
  const onBlur = () => setTimeout(() => {
    if (isTv() && globalThis.__breezeTvImeActive) return;
    if (!form.contains(document.activeElement)) close();
  }, 140);

  input.addEventListener('input', onInput);
  input.addEventListener('focus', onFocus);
  input.addEventListener('keydown', onKeyDown);
  input.addEventListener('blur', onBlur);
  list.addEventListener('focusout', onBlur);
  form.addEventListener('submit', onSubmit);
  list.addEventListener('click', onClick);
  document.addEventListener('pointerdown', onPointerDown);

  return {
    close,
    refreshLive(value, { network = true } = {}) {
      if (typeof value === 'string' && input.value !== value) input.value = value;
      closedBySubmit = false;
      refreshSuggestions({ network, live: true });
    },
    destroy() {
      cancelNetwork();
      close();
      list.ownerDocument?.defaultView?.removeEventListener?.('resize', onViewportResize);
      input.removeEventListener('input', onInput);
      input.removeEventListener('focus', onFocus);
      input.removeEventListener('keydown', onKeyDown);
      input.removeEventListener('blur', onBlur);
      list.removeEventListener('focusout', onBlur);
      form.removeEventListener('submit', onSubmit);
      list.removeEventListener('click', onClick);
      document.removeEventListener('pointerdown', onPointerDown);
    }
  };
}
