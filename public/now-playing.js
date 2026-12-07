import {t as tr, getLanguage, countLabel} from './i18n.js';
import {bindSeekRange} from './seek-control.js';
import {renderLargeArtwork} from './artwork.js';
import {extractAmbientRgbFromImage, normalizeAmbientRgb} from './artwork-tint.js';
import {findActiveLyricIndex, trackLyricsKey, createPlaybackClock, createLyricsTimingStore, applyLyricsVersion, lyricsVersionIndex, clampLyricsDelay, formatLyricsDelay, LYRICS_DELAY_STEP} from './lyrics.js';
import {PODCAST_SPEEDS, normalizePodcastSpeed, formatPlaybackSpeed} from './domain.js';
import {trackArtistRef, trackAlbumRef} from './catalog-ui.js';
const escapeText = value => String(value ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const finite = value => Number.isFinite(Number(value)) ? Number(value) : 0;

export function nowPlayingSnapshot(snapshot = {}) {
  const duration = Math.max(0, finite(snapshot.duration || snapshot.current?.duration));
  const current = snapshot.current || null;
  const isPodcast = !!current && (current.kind === 'podcasts' || current.source === 'podcast');
  return {
    current,
    isPodcast,
    podcastSpeed: normalizePodcastSpeed(snapshot.podcastSpeed),
    playing: !!snapshot.playing,
    shuffle: !!snapshot.shuffle,
    repeat: ['all','one'].includes(snapshot.repeat) ? snapshot.repeat : 'off',
    phase: String(snapshot.phase || ''),
    currentTime: Math.max(0, Math.min(duration || Infinity, finite(snapshot.currentTime))),
    duration,
    volume: Math.max(0, Math.min(1, snapshot.volume == null ? 1 : finite(snapshot.volume))),
    quality: String(snapshot.quality || ''),
    allowHighRes: snapshot.allowHighRes !== false,
    liked: !!snapshot.liked,
    disliked: !!snapshot.disliked,
    notInterested: !!snapshot.notInterested,
    downloaded: !!snapshot.downloaded,
    canDownload: !!current && (snapshot.canDownload == null ? ['youtube','podcast'].includes(current.source) : !!snapshot.canDownload),
    timerDeadline: Math.max(0, finite(snapshot.timerDeadline)),
    togetherActive: Boolean(snapshot.togetherActive),
    togetherCount: Number(snapshot.togetherCount) || 0,
    equalizerAvailable: !!snapshot.equalizerAvailable,
    equalizerEnabled: !!snapshot.equalizerEnabled,
    devicesAvailable: !!snapshot.devicesAvailable,
    remoteDeviceName: String(snapshot.remoteDeviceName || '')
  };
}

/** Capture the selected recording before an asynchronous action can change playback. */
export function nowPlayingTrackAction(snapshot, type) {
  const view = nowPlayingSnapshot(snapshot);
  if (!view.current || !['dislike','notInterested','download'].includes(type) || type === 'download' && !view.canDownload) return null;
  return {type,track:view.current};
}

export function formatPlayingTime(value) {
  const seconds = Math.max(0, Math.floor(finite(value)));
  return seconds >= 3600 ? `${Math.floor(seconds / 3600)}:${String(Math.floor(seconds / 60) % 60).padStart(2,'0')}:${String(seconds % 60).padStart(2,'0')}` : `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2,'0')}`;
}

/** A presentation-only Android gesture; transport and scrolling retain their own input. */
export function bindPlayerSwipeDown({layer, isEnabled = () => !!globalThis.MeloNative, isOpen = () => true, isTopLayer = () => true, getScrollTop = () => layer.scrollTop, allowButtonDrag = () => false, closesLayer = () => true, onClose = () => {}}) {
  let gesture = null, settleTimer = 0;
  const prefersReducedMotion = () => !!globalThis.matchMedia?.('(prefers-reduced-motion: reduce)')?.matches;
  const clearSettle = () => { clearTimeout(settleTimer); settleTimer = 0; layer.classList.remove('breeze-playing-settling'); };
  const reset = () => { clearSettle(); gesture = null; layer.style.transform = ''; layer.classList.remove('breeze-playing-dragging'); };
  const start = event => {
    reset();
    if (!isEnabled() || !isOpen() || !isTopLayer() || getScrollTop(event) > 0 || event.touches.length !== 1
        || event.target.closest('input,label,textarea,select,a,[contenteditable="true"]')) return;
    // 0.6.69 (Gus): on the lyrics, a swipe down starts only from their header or when they are scrolled to the top;
    // otherwise it scrolls the lyrics. Lyric lines are buttons (tap to jump), so they may start a drag too.
    const lyrics = event.target.closest('[data-playing-lyrics]');
    if (lyrics && !event.target.closest('.breeze-lyrics-head') && (lyrics.querySelector('[data-playing-lyrics-scroll]')?.scrollTop || 0) > 0) return;
    if (event.target.closest('button,[role="button"]') && !allowButtonDrag(event) && !(lyrics && !event.target.closest('.breeze-lyrics-head button'))) return;
    const touch = event.touches[0];
    gesture = {id:touch.identifier,x:touch.clientX,y:touch.clientY,lastY:touch.clientY,lastT:Date.now(),vy:0,dy:0,locked:false};
  };
  const move = event => {
    if (!gesture) return;
    if (!isOpen() || !isTopLayer() || getScrollTop(event) > 0 || event.touches.length !== 1) return reset();
    const touch = [...event.touches].find(touch => touch.identifier === gesture.id);
    if (!touch) return reset();
    const dx = Math.abs(touch.clientX - gesture.x), dy = touch.clientY - gesture.y;
    const now = Date.now(), dt = now - gesture.lastT;
    if (dt > 0) gesture.vy = (touch.clientY - gesture.lastY) / dt;
    gesture.lastY = touch.clientY; gesture.lastT = now;
    if (!gesture.locked) {
      if (dy < -10 || dx > 10 && dx >= Math.abs(dy)) return reset();
      if (dy < 12 || dy < dx * 1.3) return;
      gesture.locked = true;
      layer.classList.add('breeze-playing-dragging');
    }
    gesture.dy = Math.max(0, dy);
    layer.style.transform = `translate3d(0,${Math.min(gesture.dy, layer.clientHeight || 1000)}px,0)`;
  };
  const end = event => {
    if (!gesture) return;
    const finished = [...event.changedTouches].some(touch => touch.identifier === gesture.id);
    if (!finished) return;
    const locked = gesture.locked, dy = gesture.dy, vy = gesture.vy;
    gesture = null;
    layer.classList.remove('breeze-playing-dragging');
    if (!locked) { reset(); return; }
    const dismiss = (dy >= 80 || (dy >= 36 && vy > 0.45)) && isOpen() && isTopLayer();
    if (dismiss && !closesLayer()) {
      // 0.6.69: something inside closes instead (the lyrics); the layer springs back.
      if (prefersReducedMotion() || typeof globalThis.requestAnimationFrame !== 'function') { reset(); onClose(); return; }
      layer.classList.add('breeze-playing-settling');
      requestAnimationFrame(() => { layer.style.transform = 'translate3d(0,0,0)'; });
      settleTimer = setTimeout(() => { reset(); }, 230);
      onClose();
      return;
    }
    if (prefersReducedMotion() || typeof globalThis.requestAnimationFrame !== 'function') {
      reset();
      if (dismiss) onClose();
      return;
    }
    layer.classList.add('breeze-playing-settling');
    if (dismiss) {
      const targetY = Math.max(layer.clientHeight || 600, window.innerHeight || 600);
      requestAnimationFrame(() => { layer.style.transform = `translate3d(0,${targetY}px,0)`; });
      settleTimer = setTimeout(() => { reset(); onClose(); }, 230);
    } else {
      requestAnimationFrame(() => { layer.style.transform = 'translate3d(0,0,0)'; });
      settleTimer = setTimeout(() => { reset(); }, 230);
    }
  };
  layer.addEventListener('touchstart', start, {passive:true});
  // 0.6.59: passive. The pull only starts at the top, where there is nothing to scroll
  // (the layer is overscroll-behavior:contain), so lyrics and the player scroll without waiting.
  layer.addEventListener('touchmove', move, {passive:true});
  layer.addEventListener('touchend', end, {passive:true});
  layer.addEventListener('touchcancel', reset, {passive:true});
  return {cancel:reset, destroy() { reset(); layer.removeEventListener('touchstart',start); layer.removeEventListener('touchmove',move); layer.removeEventListener('touchend',end); layer.removeEventListener('touchcancel',reset); }};
}

/** A presentation of the existing player: this view never creates or loads media. */
export function createNowPlaying({getSnapshot, onAction, icon = () => '', art = () => '', esc = escapeText, toast = () => {}, isTopLayer = () => true, onVisibilityChange = () => {}, fetchLyrics = null, peekLyrics = null, getArtworkTint = null, lyricsTiming = createLyricsTimingStore(), lyricsTickMs = 200, mount = globalThis.document?.body} = {}) {
  if (typeof getSnapshot !== 'function' || typeof onAction !== 'function') throw new TypeError('Player state and actions are required.');
  if (!mount?.ownerDocument) throw new TypeError('A player mount is required.');
  const document = mount.ownerDocument;
  const layer = document.createElement('section');
  layer.className = 'breeze-now-playing';
  layer.id = 'breeze-now-playing';
  layer.hidden = true;
  layer.setAttribute('role','dialog');
  layer.setAttribute('aria-modal','true');
  layer.setAttribute('aria-labelledby','breeze-now-playing-heading');
  const down = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m6 9 6 6 6-6"/></svg>';
  layer.innerHTML = `<header class="breeze-playing-header"><button class="breeze-playing-icon" data-playing-action="close" aria-label="Close now playing" data-i18n-aria-label="Close now playing" title="Close now playing" data-i18n-title="Close now playing">${down}<span class="tv-only-label" data-i18n="Back">${tr('Back')}</span></button><div><span class="eyebrow" data-i18n="YOUR MUSIC, UNINTERRUPTED">YOUR MUSIC, UNINTERRUPTED</span><h2 id="breeze-now-playing-heading" tabindex="-1" data-i18n="Now playing">Now playing</h2></div><span class="breeze-playing-brand" aria-hidden="true">breeze<span>.</span></span></header><div class="breeze-playing-content"><div class="breeze-playing-artwork" data-playing-artwork></div><section class="breeze-playing-lyrics" data-playing-lyrics hidden aria-label="Lyrics" data-i18n-aria-label="Lyrics"></section><div class="breeze-playing-details"><div class="breeze-playing-track"><div><p class="breeze-playing-kind" data-playing-kind data-i18n="JUST LISTEN">JUST LISTEN</p><h3 data-playing-title></h3><p class="breeze-playing-artist"><button type="button" class="breeze-playing-artist-link" data-playing-action="artist" data-playing-artist></button><span class="breeze-playing-album-sep" data-playing-album-sep hidden> · </span><button type="button" class="breeze-playing-artist-link breeze-playing-album-link" data-playing-action="album" data-playing-album hidden></button></p></div><button class="breeze-playing-icon breeze-playing-like" data-playing-action="like" aria-label="Like track" data-i18n-aria-label="Like track" aria-pressed="false">${icon('heart')}</button></div><div class="breeze-playing-meta"><span data-playing-phase></span><span data-playing-quality></span><button type="button" class="breeze-playing-devices" data-playing-action="devices" aria-label="Play on" data-i18n-aria-label="Play on" title="Play on" data-i18n-title="Play on" hidden>${icon('devices')}<span data-playing-device-label></span></button><button type="button" class="breeze-playing-eq" data-playing-action="equalizer" aria-label="Equalizer" data-i18n-aria-label="Equalizer" title="Equalizer" data-i18n-title="Equalizer" hidden>${icon('equalizer')}<span>EQ</span></button></div><div class="breeze-playing-progress"><input data-playing-seek type="range" min="0" max="1" step="0.1" value="0" aria-label="Playback position" data-i18n-aria-label="Playback position"><div><span data-playing-time>0:00</span><span data-playing-duration>0:00</span></div></div><div class="breeze-playing-transport"><button class="breeze-playing-icon" data-playing-action="previous" aria-label="Previous track" data-i18n-aria-label="Previous track" title="Previous track" data-i18n-title="Previous track">${icon('previous')}</button><button class="breeze-playing-toggle" data-playing-action="toggle" aria-label="Play" data-i18n-aria-label="Play" title="Play" data-i18n-title="Play">${icon('play')}</button><button class="breeze-playing-icon" data-playing-action="next" aria-label="Next track" data-i18n-aria-label="Next track" title="Next track" data-i18n-title="Next track">${icon('next')}</button></div><div class="breeze-playing-tools"><button class="breeze-playing-tool" data-playing-action="queue" aria-label="Open queue" data-i18n-aria-label="Open queue">${icon('queue')}<span data-i18n="Queue">Queue</span></button><button class="breeze-playing-tool" data-playing-action="lyrics" aria-label="Lyrics" data-i18n-aria-label="Lyrics" aria-pressed="false">${icon('lyrics')}<span data-i18n="Lyrics">${tr('Lyrics')}</span></button><button class="breeze-playing-tool tv-only-tool" data-playing-action="save" aria-label="Add to playlist" data-i18n-aria-label="Add to playlist">${icon('plus')}<span data-i18n="Add to playlist">${tr('Add to playlist')}</span></button><button class="breeze-playing-tool" data-playing-action="timer" aria-label="Sleep timer" data-i18n-aria-label="Sleep timer">${icon('timer')}<span data-playing-timer data-i18n="Sleep timer">Sleep timer</span></button><button class="breeze-playing-tool" data-playing-action="together" aria-label="Breeze Together" data-i18n-aria-label="Breeze Together">${icon('users')}<span data-playing-together data-i18n="Breeze Together">${tr('Breeze Together')}</span></button></div><label class="breeze-playing-volume">${icon('volume')}<span data-i18n="Volume">Volume</span><input data-playing-volume type="range" min="0" max="1" step="0.01" value="1" aria-label="Volume" data-i18n-aria-label="Volume"><output data-playing-volume-value>100%</output></label><p class="breeze-playing-status" data-playing-status role="status" aria-live="polite"></p></div><aside class="together-tv-side" data-together-tv hidden></aside></div><div class="breeze-together-reactions" data-together-reactions aria-hidden="true"></div>`;
  const thumbDown = icon('dislike');
  layer.querySelector('.breeze-playing-track').insertAdjacentHTML('beforeend',`<button class="breeze-playing-icon breeze-playing-dislike" data-playing-action="dislike" aria-label="Dislike track" data-i18n-aria-label="Dislike track" title="Dislike track" data-i18n-title="Dislike track" aria-pressed="false">${thumbDown}</button>`);
  layer.querySelector('.breeze-playing-tools').insertAdjacentHTML('beforeend',`<button class="breeze-playing-tool" data-playing-action="download" aria-label="Download track" data-i18n-aria-label="Download track">${icon('import')}<span data-playing-download-label data-i18n="Download">Download</span></button>`);
  // 0.6.32: on the phone, Lyrics sits on the artwork so the tools fit one row (TV keeps its tool row).
  const artworkBox = layer.querySelector('[data-playing-artwork]');
  artworkBox.insertAdjacentHTML('afterend',`<button type="button" class="breeze-playing-lyrics-pill" data-playing-action="lyrics" aria-label="Lyrics" data-i18n-aria-label="Lyrics" aria-pressed="false">${icon('lyrics')}<span data-i18n="Lyrics">${tr('Lyrics')}</span></button>`);
  // The artwork box is redrawn as images load; keep the pill inside it so it always sits on the cover.
  const lyricsPill = layer.querySelector('.breeze-playing-lyrics-pill');
  const keepLyricsPill = () => { if (lyricsPill.parentElement !== artworkBox) artworkBox.appendChild(lyricsPill); };
  const lyricsPillWatch = new MutationObserver(keepLyricsPill);
  keepLyricsPill(); lyricsPillWatch.observe(artworkBox, {childList: true});
  const lyricsButtons = () => [lyricsPill, ...layer.querySelectorAll('.breeze-playing-tools [data-playing-action="lyrics"]')];
  layer.querySelector('.breeze-playing-transport').insertAdjacentHTML('afterbegin',`<button class="breeze-playing-icon" data-playing-action="shuffle" aria-label="Shuffle" data-i18n-aria-label="Shuffle" aria-pressed="false">${icon('shuffle')}</button>`);
  layer.querySelector('.breeze-playing-transport').insertAdjacentHTML('beforeend',`<button class="breeze-playing-icon" data-playing-action="repeat" aria-label="Repeat off" data-i18n-aria-label="Repeat off" aria-pressed="false">${icon('repeat')}</button>`);
  const speedChips = PODCAST_SPEEDS.map(rate => `<button type="button" class="breeze-playing-speed-chip" data-playing-speed="${rate}" aria-pressed="false">${formatPlaybackSpeed(rate)}</button>`).join('');
  layer.querySelector('.breeze-playing-transport').insertAdjacentHTML('afterend', `<div class="breeze-playing-podcast" data-playing-podcast hidden><div class="breeze-playing-podcast-row"><button type="button" class="breeze-playing-podcast-btn" data-playing-action="seekBack15" aria-label="Rewind 15 seconds" data-i18n-aria-label="Rewind 15 seconds" title="Rewind 15 seconds" data-i18n-title="Rewind 15 seconds"><span aria-hidden="true">↺</span><span>-15s</span></button><button type="button" class="breeze-playing-podcast-btn breeze-playing-speed-toggle" data-playing-action="toggleSpeedMenu" aria-expanded="false" aria-label="Playback speed" data-i18n-aria-label="Playback speed"><span data-playing-speed-label>1.0x</span></button><button type="button" class="breeze-playing-podcast-btn" data-playing-action="seekForward30" aria-label="Forward 30 seconds" data-i18n-aria-label="Forward 30 seconds" title="Forward 30 seconds" data-i18n-title="Forward 30 seconds"><span>+30s</span><span aria-hidden="true">↻</span></button></div><div class="breeze-playing-speed-menu" data-playing-speed-menu hidden role="group" aria-label="Playback speed" data-i18n-aria-label="Playback speed">${speedChips}</div></div>`);
  mount.append(layer);
  const find = selector => layer.querySelector(selector);
  const seek = find('[data-playing-seek]');
  const volume = find('[data-playing-volume]');
  let opened = false, destroyed = false, trigger = null, artworkHash = '', titleHash = '', transportHash = '', editingVolume = false, speedMenuOpen = false, clearArtwork = () => {};
  let lyricsOpen = false, lyricsTrackKey = '', lyricsState = null, lyricsActiveIndex = -1, lyricsUserScrollUntil = 0, lyricsReqSeq = 0, lyricsRenderHash = '', lyricsTicker = 0, lyricsVersionBusy = false;
  const lyricsClock = createPlaybackClock();
  let tintReqSeq = 0;
  const tintCache = new Map();
  let view = nowPlayingSnapshot();
  const notify = opened => onVisibilityChange(opened);

  function applyAmbientTint(rgb) {
    const clean = normalizeAmbientRgb(rgb);
    if (!clean) {
      delete layer.dataset.ambientTint;
      layer.style.removeProperty('--np-ambient-rgb');
      return;
    }
    layer.style.setProperty('--np-ambient-rgb', `${clean.r}, ${clean.g}, ${clean.b}`);
    layer.dataset.ambientTint = 'active';
  }

  function requestAmbientTint(track) {
    const seq = ++tintReqSeq;
    if (!track || !track.thumbnail) {
      applyAmbientTint(null);
      return;
    }
    const cacheKey = `${track.id || ''}|${track.thumbnail}`;
    if (tintCache.has(cacheKey)) {
      applyAmbientTint(tintCache.get(cacheKey));
      return;
    }
    applyAmbientTint(null);
    if (typeof getArtworkTint === 'function') {
      Promise.resolve(getArtworkTint(track))
        .then(res => {
          if (destroyed || !opened || seq !== tintReqSeq) return;
          const clean = normalizeAmbientRgb(res);
          if (clean) {
            tintCache.set(cacheKey, clean);
            if (tintCache.size > 60) tintCache.delete(tintCache.keys().next().value);
          }
          applyAmbientTint(clean);
        })
        .catch(() => {});
    }
  }

  function renderLyricsPanel() {
    const content = find('.breeze-playing-content');
    const panel = find('[data-playing-lyrics]');
    if (!panel || !content) return;
    const active = lyricsOpen && !!view.current && !view.isPodcast;
    content.classList.toggle('has-lyrics', active);
    panel.hidden = !active;
    for (const lyricsBtn of lyricsButtons()) {
      lyricsBtn.classList.toggle('active', active);
      lyricsBtn.setAttribute('aria-pressed', String(active));
    }
    if (!active) {
      lyricsRenderHash = '';
      lyricsActiveIndex = -1;
      syncLyricsTicker();
      return;
    }
    const nextHash = JSON.stringify([getLanguage(), lyricsTrackKey, lyricsState?.status, lyricsState?.lines?.length, lyricsState?.plainLines?.length, lyricsState?.message, lyricsState?.offline, lyricsState?.versionId, lyricsState?.alternatives?.length, !!lyricsState?.alternativesLoaded, lyricsVersionBusy]);
    if (lyricsRenderHash !== nextHash) {
      lyricsRenderHash = nextHash;
      lyricsActiveIndex = -1;
      let bodyHtml = '';
      if (!lyricsState || lyricsState.status === 'loading') {
        bodyHtml = `<div class="breeze-lyrics-empty"><span class="spinner" aria-hidden="true"></span><p>${esc(tr('Looking up lyrics…'))}</p></div>`;
      } else if (lyricsState.status === 'synced') {
        bodyHtml = `<div class="breeze-lyrics-lines">${lyricsState.lines.map((line, i) => `<button type="button" class="breeze-lyric-line" data-lyric-index="${i}" data-lyric-time="${line.time}">${esc(line.text)}</button>`).join('')}</div>`;
      } else if (lyricsState.status === 'plain') {
        bodyHtml = `<div class="breeze-lyrics-plain">${lyricsState.plainLines.map(line => `<p>${esc(line)}</p>`).join('')}</div>`;
      } else if (lyricsState.status === 'instrumental') {
        bodyHtml = `<div class="breeze-lyrics-empty"><strong>${esc(tr('Instrumental track'))}</strong><p>${esc(tr('This recording has no sung lyrics.'))}</p></div>`;
      } else if (lyricsState.status === 'error') {
        const msg = lyricsState.offline ? tr('Lyrics unavailable offline.') : tr('Lyrics could not be loaded right now.');
        bodyHtml = `<div class="breeze-lyrics-empty"><p>${esc(msg)}</p><button type="button" class="button secondary" data-playing-action="retryLyrics">${esc(tr('Try again'))}</button></div>`;
      } else {
        bodyHtml = `<div class="breeze-lyrics-empty"><p>${esc(tr('No lyrics found for this track.'))}</p></div>`;
      }
      const badge = lyricsState?.status === 'synced' ? tr('Synced lyrics') : lyricsState?.status === 'plain' ? tr('Plain lyrics') : tr('Lyrics');
      const hint = lyricsState?.status === 'synced' ? `<span class="breeze-lyrics-hint">${esc(tr('Tap a line to jump'))}</span>` : '';
      panel.innerHTML = `<div class="breeze-lyrics-head"><strong>${esc(badge)}</strong>${hint}<button type="button" class="breeze-playing-icon breeze-lyrics-close" data-playing-action="lyrics" aria-label="${esc(tr('Close lyrics'))}" title="${esc(tr('Close lyrics'))}">${icon('close')}</button></div><div class="breeze-lyrics-scroll" data-playing-lyrics-scroll>${bodyHtml}</div>${lyricsFootHtml()}`;
    }
    updateLyricsDelayLabel();
    updateActiveLyric();
    syncLyricsTicker();
  }
  function lyricsDelay() {
    return lyricsTiming?.get?.(lyricsTrackKey)?.delay || 0;
  }
  function lyricsFootHtml() {
    const credit = `<span class="breeze-lyrics-credit">${esc(tr('Lyrics from LRCLIB'))}</span>`;
    const status = lyricsState?.status;
    const alts = lyricsState?.alternatives || [];
    const loaded = !!lyricsState?.alternativesLoaded;
    let version = '';
    if (status === 'synced' || status === 'plain') {
      let label = '';
      if (lyricsVersionBusy) label = tr('Looking up lyrics…');
      else if (loaded && alts.length > 1 && status === 'synced') label = tr('Version {current} of {count}', { current: Math.max(0, lyricsVersionIndex(lyricsState)) + 1, count: alts.length });
      else if (loaded && alts.length && status === 'plain') label = tr('Try synced lyrics');
      else if (!loaded) label = status === 'synced' ? tr('Other versions') : tr('Try synced lyrics');
      if (label) version = `<button type="button" class="breeze-lyrics-chip breeze-lyrics-version" data-playing-action="lyricsVersion"${lyricsVersionBusy ? ' disabled' : ''} title="${esc(tr('Switch to another synced lyrics version'))}">${esc(label)}</button>`;
    }
    const timing = status === 'synced'
      ? `<div class="breeze-lyrics-timing" role="group" aria-label="${esc(tr('Lyrics timing'))}"><button type="button" class="breeze-lyrics-chip" data-playing-action="lyricsEarlier" aria-label="${esc(tr('Show lyrics earlier'))}" title="${esc(tr('Show lyrics earlier'))}">−${LYRICS_DELAY_STEP}s</button><output data-lyrics-delay aria-live="polite">${esc(formatLyricsDelay(lyricsDelay()))}</output><button type="button" class="breeze-lyrics-chip" data-playing-action="lyricsLater" aria-label="${esc(tr('Show lyrics later'))}" title="${esc(tr('Show lyrics later'))}">+${LYRICS_DELAY_STEP}s</button></div>`
      : '';
    return `<div class="breeze-lyrics-foot">${timing}${version}${credit}</div>`;
  }
  function updateLyricsDelayLabel() {
    const out = find('[data-lyrics-delay]');
    if (!out) return;
    const delay = lyricsDelay();
    out.textContent = formatLyricsDelay(delay);
    out.classList.toggle('is-adjusted', delay !== 0);
  }
  function lyricsPlaybackTime() {
    return lyricsClock.time() - lyricsDelay();
  }
  function updateActiveLyric() {
    if (!opened || !lyricsOpen || lyricsState?.status !== 'synced') return;
    const panel = find('[data-playing-lyrics]');
    if (!panel || panel.hidden) return;
    const nextIdx = findActiveLyricIndex(lyricsState.lines, lyricsPlaybackTime());
    if (nextIdx === lyricsActiveIndex) return;
    lyricsActiveIndex = nextIdx;
    const buttons = panel.querySelectorAll('.breeze-lyric-line');
    buttons.forEach((btn, idx) => {
      const isAct = idx === nextIdx;
      btn.classList.toggle('is-active', isAct);
      btn.classList.toggle('is-past', nextIdx >= 0 && idx < nextIdx);
      if (isAct) btn.setAttribute('aria-current', 'true');
      else btn.removeAttribute('aria-current');
    });
    if (nextIdx < 0 || Date.now() <= lyricsUserScrollUntil) return;
    const scrollEl = panel.querySelector('[data-playing-lyrics-scroll]');
    const activeEl = buttons[nextIdx];
    if (!scrollEl || !activeEl || scrollEl.clientHeight <= 0) return;
    // Measure against the scroll container itself, not the line's offsetParent (the whole player).
    const lineTop = activeEl.getBoundingClientRect().top - scrollEl.getBoundingClientRect().top + scrollEl.scrollTop;
    const top = Math.max(0, lineTop - (scrollEl.clientHeight / 2) + (activeEl.offsetHeight / 2));
    if (typeof scrollEl.scrollTo === 'function') scrollEl.scrollTo({ top, behavior: 'smooth' });
    else scrollEl.scrollTop = top;
  }
  function syncLyricsTicker() {
    const want = opened && !destroyed && lyricsOpen && lyricsState?.status === 'synced' && lyricsClock.running && !globalThis.__breezeTvAmbientActive;
    if (want && !lyricsTicker) lyricsTicker = setInterval(updateActiveLyric, lyricsTickMs);
    else if (!want && lyricsTicker) { clearInterval(lyricsTicker); lyricsTicker = 0; }
  }
  function adjustLyricsDelay(step) {
    if (!lyricsTrackKey || lyricsState?.status !== 'synced') return;
    lyricsTiming?.set?.(lyricsTrackKey, { delay: clampLyricsDelay(lyricsDelay() + step) });
    lyricsActiveIndex = -1;
    lyricsUserScrollUntil = 0;
    updateLyricsDelayLabel();
    updateActiveLyric();
  }
  function applyStoredLyricsVersion(state) {
    const stored = lyricsTiming?.get?.(lyricsTrackKey)?.versionId || 0;
    if (!stored || !state?.alternatives?.length) return state;
    const idx = state.alternatives.findIndex(alt => alt.id === stored);
    return idx >= 0 ? applyLyricsVersion(state, idx) : state;
  }
  function chooseLyricsVersion(state) {
    const alts = state?.alternatives || [];
    if (!alts.length) return state;
    let idx = lyricsVersionIndex(state);
    if (state.status === 'synced') idx = idx + 1;
    else idx = 0;
    const next = applyLyricsVersion(state, idx);
    lyricsTiming?.set?.(lyricsTrackKey, { versionId: next.versionId });
    return next;
  }
  function switchLyricsVersion() {
    const track = view.current;
    if (!track || view.isPodcast || lyricsVersionBusy) return;
    const key = lyricsTrackKey;
    if (lyricsState?.alternativesLoaded) {
      if (!lyricsState.alternatives?.length) { toast(tr('No other synced versions were found.')); return; }
      lyricsState = chooseLyricsVersion(lyricsState);
      lyricsUserScrollUntil = 0;
      renderLyricsPanel();
      return;
    }
    if (typeof fetchLyrics !== 'function') return;
    lyricsVersionBusy = true;
    renderLyricsPanel();
    const seq = ++lyricsReqSeq;
    Promise.resolve(fetchLyrics(track, { force: true, alternatives: true }))
      .then(result => {
        if (destroyed || seq !== lyricsReqSeq || lyricsTrackKey !== key) return;
        lyricsVersionBusy = false;
        if (!result || !result.alternativesLoaded) { renderLyricsPanel(); return; }
        const before = lyricsState;
        const alts = result.alternatives || [];
        if (!alts.length) {
          lyricsState = { ...(before || {}), alternatives: [], alternativesLoaded: true };
          renderLyricsPanel();
          toast(tr('No other synced versions were found.'));
          return;
        }
        let next = result;
        if (before?.status === 'synced') {
          const sameIdx = alts.findIndex(alt => alt.id && alt.id === before.versionId);
          next = applyLyricsVersion(result, sameIdx >= 0 ? sameIdx + 1 : (alts[0].lines.length === before.lines?.length ? 1 : 0));
          if (alts.length === 1 && sameIdx === 0) toast(tr('No other synced versions were found.'));
        } else {
          next = applyLyricsVersion(result, 0);
        }
        lyricsTiming?.set?.(key, { versionId: next.versionId });
        lyricsState = next;
        lyricsUserScrollUntil = 0;
        renderLyricsPanel();
      })
      .catch(() => {
        if (destroyed || seq !== lyricsReqSeq) return;
        lyricsVersionBusy = false;
        renderLyricsPanel();
        toast(tr('Lyrics could not be loaded right now.'), 'error');
      });
  }
  function loadLyricsFor(track, { force = false } = {}) {
    if (!track || (track.kind === 'podcasts' || track.source === 'podcast')) return;
    const key = trackLyricsKey(track);
    lyricsTrackKey = key;
    if (!force && typeof peekLyrics === 'function') {
      const cached = peekLyrics(track);
      if (cached && (!lyricsTiming?.get?.(key)?.versionId || cached.alternativesLoaded)) {
        lyricsState = applyStoredLyricsVersion(cached);
        renderLyricsPanel();
        return;
      }
    }
    lyricsState = { status: 'loading' };
    renderLyricsPanel();
    const seq = ++lyricsReqSeq;
    if (typeof fetchLyrics !== 'function') {
      lyricsState = { status: 'not-found' };
      renderLyricsPanel();
      return;
    }
    lyricsVersionBusy = false;
    const wantAlternatives = !!lyricsTiming?.get?.(key)?.versionId;
    Promise.resolve(fetchLyrics(track, { force, alternatives: wantAlternatives }))
      .then(result => {
        if (destroyed || seq !== lyricsReqSeq || lyricsTrackKey !== key) return;
        lyricsState = applyStoredLyricsVersion(result || { status: 'not-found' });
        renderLyricsPanel();
      })
      .catch(() => {
        if (destroyed || seq !== lyricsReqSeq || lyricsTrackKey !== key) return;
        lyricsState = { status: 'error', offline: false };
        renderLyricsPanel();
      });
  }
  const seekControl = bindSeekRange({input:seek,getState:()=>({currentTime:view.currentTime,duration:view.duration,trackId:view.current?.queueId||view.current?.id,disabled:!view.current}),onCommit:seconds=>dispatch({type:'seek',seconds}),format:formatPlayingTime,onPreview:seconds=>{
    find('[data-playing-time]').textContent = formatPlayingTime(seconds);
  }});
  function render() {
    if (!opened || destroyed) return;
    view = nowPlayingSnapshot(getSnapshot());
    const track = view.current;
    const nextArtworkHash = JSON.stringify([track?.id,track?.thumbnail,view.allowHighRes]);
    if (artworkHash !== nextArtworkHash) {
      clearArtwork();
      clearArtwork = renderLargeArtwork(find('[data-playing-artwork]'),track,{allowHighRes:view.allowHighRes,desktop:!!globalThis.meloDesktop&&!globalThis.MeloNative,fallbackHTML:track?.thumbnail ? `<span class="breeze-playing-cover breeze-artwork-fallback">${icon('music')}</span>` : art(track, 'breeze-playing-cover') || `<span class="breeze-playing-cover">${icon('music')}</span>`,onLoad:img=>{
        if (!opened || destroyed || typeof getArtworkTint === 'function') return;
        const rgb = extractAmbientRgbFromImage(img);
        if (rgb && track?.thumbnail) {
          const cacheKey = `${track.id || ''}|${track.thumbnail}`;
          tintCache.set(cacheKey, rgb);
          if (tintCache.size > 60) tintCache.delete(tintCache.keys().next().value);
          applyAmbientTint(rgb);
        }
      }});
      keepLyricsPill();
      artworkHash = nextArtworkHash;
      requestAmbientTint(track);
    }
    const nextTitleHash = JSON.stringify([getLanguage(),track?.title,track?.artist,track?.kind,trackAlbumRef(track)?.id||'']);
    if (titleHash !== nextTitleHash) {
      find('[data-playing-title]').textContent = track?.title || tr('Choose something to play');
      const artistLink = find('[data-playing-artist]'), artistRef = trackArtistRef(track);
      artistLink.textContent = track?.artist || tr('Your next listen is waiting');
      artistLink.disabled = !artistRef;
      if (artistRef) { artistLink.setAttribute('aria-label', tr('Open artist {name}', {name: artistRef.name})); artistLink.title = tr('Open artist {name}', {name: artistRef.name}); }
      else { artistLink.removeAttribute('aria-label'); artistLink.removeAttribute('title'); }
      const albumLink = find('[data-playing-album]'), albumRef = trackAlbumRef(track);
      albumLink.hidden = find('[data-playing-album-sep]').hidden = !albumRef;
      albumLink.textContent = albumRef ? albumRef.title : '';
      if (albumRef) { albumLink.setAttribute('aria-label', tr('Open album {title}', {title: albumRef.title})); albumLink.title = tr('Open album {title}', {title: albumRef.title}); }
      find('[data-playing-kind]').textContent = tr(track?.kind==='podcasts'?'PODCAST':track?.kind==='quran'?'QURAN':'JUST LISTEN');
      titleHash = nextTitleHash;
    }
    const nextTransportHash = JSON.stringify([getLanguage(),view.shuffle,view.repeat,view.playing,view.liked,view.disliked,view.notInterested,view.downloaded,view.canDownload,view.isPodcast,view.podcastSpeed,speedMenuOpen,!!track]);
    if (transportHash !== nextTransportHash) {
      const toggle = find('[data-playing-action="toggle"]');
      const label = view.playing ? tr('Pause') : tr('Play');
      toggle.innerHTML = icon(view.playing ? 'pause' : 'play');
      toggle.setAttribute('aria-label',label); toggle.title = label;
      const like = find('[data-playing-action="like"]');
      like.setAttribute('aria-pressed',String(view.liked));
      like.setAttribute('aria-label',view.liked ? tr('Unlike track') : tr('Like track'));
      const dislike = find('[data-playing-action="dislike"]');
      const negative=view.disliked||view.notInterested;
      dislike.setAttribute('aria-pressed',String(negative));
      dislike.setAttribute('aria-label',negative ? tr('Remove dislike') : tr('Dislike track'));
      dislike.title=negative?tr('Remove dislike'):tr('Dislike track');
      const download = find('[data-playing-action="download"]');
      download.disabled = !view.canDownload || view.downloaded;
      const shuffle = find('[data-playing-action="shuffle"]');shuffle.classList.toggle('active',view.shuffle);shuffle.setAttribute('aria-pressed',String(view.shuffle));
      const repeat = find('[data-playing-action="repeat"]');repeat.classList.toggle('active',view.repeat!=='off');repeat.setAttribute('aria-pressed',String(view.repeat!=='off'));repeat.setAttribute('aria-label',tr('Repeat '+view.repeat));repeat.innerHTML=icon('repeat')+(view.repeat==='one'?'<sup>1</sup>':'');
      download.setAttribute('aria-label',view.downloaded ? tr('Downloaded') : tr('Download track'));
      download.title = view.downloaded ? tr('Available offline') : tr('Download audio');
      find('[data-playing-download-label]').textContent = view.downloaded ? tr('Downloaded') : tr('Download');
      for (const action of ['toggle','previous','next','like','dislike','shuffle','repeat','save']) {
        const el = find(`[data-playing-action="${action}"]`);
        if (el) el.disabled = !track;
      }
      for (const lyricsTool of lyricsButtons()) {
        lyricsTool.hidden = view.isPodcast;
        lyricsTool.disabled = !track || view.isPodcast;
      }
      const podcastBar = find('[data-playing-podcast]');
      if (podcastBar) {
        if (!view.isPodcast) speedMenuOpen = false;
        podcastBar.hidden = !view.isPodcast;
        const speedBtn = find('[data-playing-action="toggleSpeedMenu"]');
        const speedLbl = find('[data-playing-speed-label]');
        const speedText = formatPlaybackSpeed(view.podcastSpeed);
        if (speedLbl) speedLbl.textContent = speedText;
        if (speedBtn) {
          speedBtn.setAttribute('aria-expanded', String(speedMenuOpen && view.isPodcast));
          speedBtn.setAttribute('aria-label', tr('Speed {rate}', { rate: speedText }));
          speedBtn.classList.toggle('active', Math.abs(view.podcastSpeed - 1) > 0.01);
        }
        const speedMenu = find('[data-playing-speed-menu]');
        if (speedMenu) {
          speedMenu.hidden = !(view.isPodcast && speedMenuOpen);
          for (const chip of speedMenu.querySelectorAll('[data-playing-speed]')) {
            const activeChip = Math.abs(Number(chip.dataset.playingSpeed) - view.podcastSpeed) < 0.01;
            chip.setAttribute('aria-pressed', String(activeChip));
            chip.classList.toggle('active', activeChip);
          }
        }
        for (const el of podcastBar.querySelectorAll('button')) {
          el.disabled = !view.isPodcast;
        }
      }
      transportHash = nextTransportHash;
    }
    const phaseEl = find('[data-playing-phase]');
    const phaseState = !track ? 'idle' : /error|failed/i.test(view.phase) ? 'error' : /load|buffer|resolv|starting|prepar/i.test(view.phase) ? 'loading' : view.playing ? 'playing' : 'paused';
    phaseEl.dataset.state = phaseState;
    phaseEl.textContent = phaseState === 'idle' ? tr('Nothing playing yet') : phaseState === 'error' ? tr('Playback needs attention') : phaseState === 'loading' ? tr('Getting your audio ready…') : tr(view.playing ? 'Playing' : 'Paused');
    find('[data-playing-quality]').textContent = view.quality;
    const devBtn = find('[data-playing-action="devices"]');
    if (devBtn) {
      devBtn.hidden = !view.devicesAvailable;
      devBtn.classList.toggle('active', !!view.remoteDeviceName);
      const devLbl = find('[data-playing-device-label]');
      if (devLbl) devLbl.textContent = view.remoteDeviceName ? tr('Playing on {name}', { name: view.remoteDeviceName }) : tr('Play on');
    }
    const eqBtn = find('[data-playing-action="equalizer"]');
    if (eqBtn) {
      eqBtn.hidden = !view.equalizerAvailable || document.body.classList.contains('android-tv');
      eqBtn.classList.toggle('active', !!view.equalizerEnabled);
      eqBtn.setAttribute('aria-pressed', String(!!view.equalizerEnabled));
    }
    find('[data-playing-duration]').textContent = formatPlayingTime(view.duration);
    seekControl.render();
    if (!editingVolume) volume.value = String(view.volume);
    const volPct = Math.round(finite(volume.value) * 100);
    volume.style.setProperty('--volume-fill', `${volPct}%`);
    find('[data-playing-volume-value]').textContent = `${volPct}%`;
    const remaining = Math.ceil((view.timerDeadline - Date.now()) / 60000);
    const timer = find('[data-playing-action="timer"]');
    timer.classList.toggle('active',remaining > 0);
    find('[data-playing-timer]').textContent = remaining > 0 ? tr('{count} min left',{count:remaining}) : tr('Sleep timer');
    timer.setAttribute('aria-label',remaining > 0 ? countLabel(remaining,'Sleep timer: {count} minute left','Sleep timer: {count} minutes left') : tr('Sleep timer'));
    const togBtn = find('[data-playing-action="together"]');
    if (togBtn) {
      togBtn.classList.toggle('active', view.togetherActive);
      const lbl = find('[data-playing-together]');
      if (lbl) lbl.textContent = view.togetherActive ? tr('Breeze Together · {count}/4', {count: view.togetherCount}) : tr('Breeze Together');
    }
    lyricsClock.sync(view.currentTime, view.playing && !!track);
    const nextLyricsKey = trackLyricsKey(track);
    if (!track || view.isPodcast) {
      if (lyricsOpen) lyricsOpen = false;
      lyricsTrackKey = '';
      lyricsState = null;
    } else if (lyricsOpen && nextLyricsKey !== lyricsTrackKey) {
      loadLyricsFor(track);
    }
    renderLyricsPanel();
  }
  async function dispatch(action) {
    try { await onAction(action); }
    catch (error) { if (!destroyed && error?.name !== 'AbortError') { const message = error?.message || tr('This control could not be updated. Try again.'); find('[data-playing-status]').textContent = tr(message); toast(message,'error'); } }
    finally { render(); }
  }
  function requestClose() { close(); void dispatch({type:'close'}); }
  function setLyricsOpen(value) {
    if (!view.current || view.isPodcast) return;
    lyricsOpen = value;
    if (lyricsOpen) loadLyricsFor(view.current);
    else renderLyricsPanel();
  }
  function open({showLyrics = false} = {}) {
    if (destroyed) return;
    if (!opened) { trigger = document.activeElement; opened = true; layer.hidden = false; document.body.classList.add('breeze-now-playing-open'); if (trigger?.setAttribute) { trigger.setAttribute('aria-expanded','true'); trigger.setAttribute('aria-controls',layer.id); } notify(true); }
    render();
    if (showLyrics && !lyricsOpen) setLyricsOpen(true);
    find('[data-playing-action="close"]').focus({preventScroll:true});
  }
  function close() {
    if (!opened) return;
    swipeControl.cancel();
    opened = false; seekControl.cancel(); editingVolume = false; speedMenuOpen = false; lyricsOpen = false; syncLyricsTicker(); layer.hidden = true; document.body.classList.remove('breeze-now-playing-open');
    if (trigger?.setAttribute) trigger.setAttribute('aria-expanded','false');
    notify(false);
    if (trigger?.isConnected && !trigger.closest('[inert]')) trigger.focus({preventScroll:true});
  }
  const click = event => {
    const lyricLine = event.target.closest('.breeze-lyric-line[data-lyric-time]');
    if (lyricLine && layer.contains(lyricLine)) {
      const sec = Number(lyricLine.dataset.lyricTime);
      if (Number.isFinite(sec)) {
        lyricsUserScrollUntil = 0;
        void dispatch({ type: 'seek', seconds: Math.max(0, sec + lyricsDelay()) });
      }
      return;
    }
    const speedChip = event.target.closest('[data-playing-speed]');
    if (speedChip && layer.contains(speedChip) && !speedChip.disabled) {
      const rate = Number(speedChip.dataset.playingSpeed);
      speedMenuOpen = false;
      render();
      find('[data-playing-action="toggleSpeedMenu"]')?.focus({ preventScroll: true });
      void dispatch({ type: 'podcastSpeed', value: rate });
      return;
    }
    const button = event.target.closest('[data-playing-action]');
    if (!button || !layer.contains(button) || button.disabled) return;
    const type = button.dataset.playingAction;
    if (type === 'toggleSpeedMenu') {
      speedMenuOpen = !speedMenuOpen;
      render();
      if (speedMenuOpen) find('[data-playing-speed].active,[data-playing-speed]')?.focus({ preventScroll: true });
      return;
    }
    if (type === 'lyrics') {
      setLyricsOpen(!lyricsOpen);
      return;
    }
    if (type === 'lyricsEarlier' || type === 'lyricsLater') {
      adjustLyricsDelay(type === 'lyricsLater' ? LYRICS_DELAY_STEP : -LYRICS_DELAY_STEP);
      return;
    }
    if (type === 'lyricsVersion') {
      switchLyricsVersion();
      return;
    }
    if (type === 'retryLyrics') {
      if (view.current && !view.isPodcast) loadLyricsFor(view.current, { force: true });
      return;
    }
    if (type === 'close') requestClose();
    else if (type === 'artist' || type === 'album') { const track = view.current; if (!(type === 'artist' ? trackArtistRef(track) : trackAlbumRef(track))) return; close(); void dispatch({type, track}); }
    else if (['dislike','download'].includes(type)) { const action = nowPlayingTrackAction(view,type); if (action) void dispatch(action); }
    else void dispatch({type});
  };
  const pointerdown = event => { if (event.target === volume) editingVolume = true; };
  const input = event => {
    if (event.target === volume) {
      editingVolume = true;
      const volPct = Math.round(finite(volume.value) * 100);
      volume.style.setProperty('--volume-fill', `${volPct}%`);
      find('[data-playing-volume-value]').textContent = `${volPct}%`;
      void dispatch({type:'volume',value:Math.max(0,Math.min(1,finite(volume.value)))});
    }
  };
  const change = event => {
    if (event.target === volume) { editingVolume = false; render(); }
  };
  const cancel = event => { if (event.target === volume) editingVolume = false; render(); };
  const keydown = event => {
    if (!opened || !isTopLayer()) return;
    if (event.key === 'Escape') {
      event.preventDefault(); event.stopImmediatePropagation();
      if (lyricsOpen) { lyricsOpen = false; renderLyricsPanel(); return; }
      requestClose(); return;
    }
    if ((event.key === ' ' || event.code === 'Space') && !event.target.closest('button,input,textarea,select,a,[contenteditable="true"]')) { event.preventDefault(); event.stopImmediatePropagation(); if (view.current) void dispatch({type:'toggle'}); return; }
    if (event.key !== 'Tab') return;
    const focusable = [...layer.querySelectorAll('button,input,[tabindex="0"]')].filter(element => !element.disabled && element.getClientRects().length);
    const first = focusable[0], last = focusable.at(-1);
    if (event.shiftKey && (document.activeElement === first || !focusable.includes(document.activeElement))) { event.preventDefault(); last?.focus(); }
    else if (!event.shiftKey && (document.activeElement === last || !layer.contains(document.activeElement))) { event.preventDefault(); first?.focus(); }
  };
  const markLyricsUserScroll = event => {
    if (event.target.closest('[data-playing-lyrics-scroll]')) lyricsUserScrollUntil = Date.now() + 3500;
  };
  layer.addEventListener('click',click);
  layer.addEventListener('wheel',markLyricsUserScroll,{passive:true});
  layer.addEventListener('touchstart',markLyricsUserScroll,{passive:true});
  layer.addEventListener('pointerdown',pointerdown);
  layer.addEventListener('pointercancel',cancel);
  layer.addEventListener('input',input);
  layer.addEventListener('change',change);
  layer.addEventListener('focusout',cancel);
  document.addEventListener('keydown',keydown,true);
  globalThis.addEventListener?.('breeze:ambient-enter', syncLyricsTicker);
  // 0.6.69 (Gus): with the lyrics open, a swipe down closes the lyrics first; the next one closes the player.
  const swipeControl = bindPlayerSwipeDown({layer,isOpen:()=>opened,isTopLayer,closesLayer:()=>!lyricsOpen,onClose:()=>{if(lyricsOpen){lyricsOpen=false;renderLyricsPanel();}else requestClose();}});
  return {open,close,render,closeLyricsIfOpen(){if(!lyricsOpen)return false;lyricsOpen=false;renderLyricsPanel();return true;},lyricsDebug(){return {clockTime:lyricsClock.time(),delay:lyricsDelay(),activeIndex:lyricsActiveIndex,ticking:!!lyricsTicker,status:lyricsState?.status||'',versionId:lyricsState?.versionId||0,alternatives:lyricsState?.alternatives?.length||0};},get isOpen() { return opened; },destroy() { if (destroyed) return; close(); destroyed = true; lyricsPillWatch.disconnect(); swipeControl.destroy(); clearArtwork(); seekControl.destroy(); globalThis.removeEventListener?.('breeze:ambient-enter', syncLyricsTicker); layer.removeEventListener('click',click); layer.removeEventListener('wheel',markLyricsUserScroll); layer.removeEventListener('touchstart',markLyricsUserScroll); layer.removeEventListener('pointerdown',pointerdown); layer.removeEventListener('pointercancel',cancel); layer.removeEventListener('input',input); layer.removeEventListener('change',change); layer.removeEventListener('focusout',cancel); document.removeEventListener('keydown',keydown,true); layer.remove(); }};
}
