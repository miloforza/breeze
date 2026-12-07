// Static artwork sizes for cards and players.
const resolvedArtwork = new Map();
const cleanImage = value => {
  if (typeof value !== 'string' || !value || value.length > 4000) return '';
  if (/^\/(?!\/)/.test(value)) return value;
  try { const url = new URL(value); return url.protocol === 'https:' && !url.username && !url.password ? url.href : ''; } catch { return ''; }
};

const missingYouTubeArtwork = image => image.naturalWidth < 200 &&
  /\/(?:maxresdefault|hq720|sddefault|hqdefault)\.(?:jpg|webp)(?:\?|$)/.test(image.src);

export function largeArtworkCandidates(track, size = 1200, {desktop = false} = {}) {
  const original = cleanImage(track?.thumbnail);
  if (!original) return [];
  const candidates = [];
  try {
    const url = new URL(original);
    if (['lh3.googleusercontent.com','lh3.ggpht.com','yt3.googleusercontent.com','yt3.ggpht.com'].includes(url.hostname)) {
      // Preserve the image identity and signing suffix, changing only known dimensions.
      const enlarged = new URL(url);
      enlarged.pathname = enlarged.pathname
        .replace(/=w(\d+)(?:-h(\d+))?(?=-|$)/, (match, width, height) =>
          Math.min(Number(width), Number(height ?? width)) < size ? `=w${size}-h${size}` : match)
        .replace(/=s(\d+)(?=-|$)/, (match, width) => Number(width) < size ? `=s${size}` : match);
      if (enlarged.href !== original) candidates.push(enlarged.href);
    } else if (['i.ytimg.com','img.youtube.com'].includes(url.hostname) && /^\/vi(?:_webp)?\/[\w-]{11}\//.test(url.pathname)) {
      const variants = desktop ? ['maxresdefault','hq720','sddefault','hqdefault'] : ['maxresdefault','sddefault','hqdefault'];
      for (const variant of variants) {
        const enlarged = new URL(url);
        if (desktop) {
          // The catalogue query can request a smaller image or be signed for the original path.
          const videoId = url.pathname.split('/')[2];
          enlarged.pathname = `/vi/${videoId}/${variant}.jpg`;
          enlarged.search = '';
          enlarged.hash = '';
        } else {
          const extension = url.pathname.endsWith('.webp') ? '.webp' : '.jpg';
          enlarged.pathname = enlarged.pathname.replace(/\/[^/]+$/, `/${variant}${extension}`);
        }
        candidates.push(enlarged.href);
      }
    }
  } catch {}
  candidates.push(original);
  return [...new Set(candidates)];
}

/** Requests larger images while retaining the catalogue URL as a fallback. */
export function upgradeArtworkImages(root, selector, size, {desktop = false} = {}) {
  if (desktop && (globalThis.navigator?.onLine === false || globalThis.navigator?.connection?.saveData)) return;
  for (const image of root.querySelectorAll(selector)) {
    const sources = largeArtworkCandidates({thumbnail:image.getAttribute('src')}, size, {desktop});
    if (sources.length < 2) continue;
    let position = 0;
    image.dataset.artworkUpgrade = 'true';
    image.decoding = 'async';
    const next = () => {
      if (position < sources.length) { image.src = sources[position++]; return; }
      image.onload = image.onerror = null;
      delete image.dataset.artworkUpgrade;
      image.dispatchEvent(new Event('error'));
    };
    image.onload = () => {
      if (missingYouTubeArtwork(image) && position < sources.length) next();
    };
    image.onerror = next;
    next();
  }
}

/** Loads only static images, falls back through available sizes, and reuses successful URLs. */
export function renderLargeArtwork(container, track, {className = 'breeze-playing-cover', fallbackHTML = '', online = globalThis.navigator?.onLine !== false, allowHighRes = true, desktop = false, onLoad = null} = {}) {
  const original = cleanImage(track?.thumbnail), candidates = largeArtworkCandidates(track, 1200, {desktop});
  let active = true, position = 0;
  if (!candidates.length) { container.innerHTML = fallbackHTML; return () => { active = false; }; }
  const cached = resolvedArtwork.get(original);
  const upgrade = online && allowHighRes && !globalThis.navigator?.connection?.saveData;
  const useCached = cached && (cached.highRes || !upgrade) ? cached.url : '';
  const sources = [...new Set([useCached,...(upgrade ? candidates : [original])].filter(Boolean))];
  const image = container.ownerDocument.createElement('img');
  image.className = className; image.alt = ''; image.decoding = 'async'; image.referrerPolicy = 'no-referrer';
  image.setAttribute('fetchpriority', 'high');
  const fallback = () => { if (active) { resolvedArtwork.delete(original); container.innerHTML = fallbackHTML; } };
  const next = () => { if (!active) return; if (position >= sources.length) return fallback(); image.src = sources[position++]; };
  image.onload = () => {
    if (!active) return;
    // YouTube may return its 120px missing-size placeholder with a successful status.
    if (missingYouTubeArtwork(image) && position < sources.length) return next();
    resolvedArtwork.set(original, {url:image.src,highRes:upgrade || image.src === cached?.url && cached.highRes});
    if (resolvedArtwork.size > 200) resolvedArtwork.delete(resolvedArtwork.keys().next().value);
    if (typeof onLoad === 'function') { try { onLoad(image); } catch {} }
  };
  image.onerror = next;
  container.replaceChildren(image); next();
  return () => { active = false; image.onload = image.onerror = null; };
}

/** Offline and unavailable small covers keep their original layout and a music fallback. */
export function installArtworkFallbacks({root = globalThis.document, icon = () => ''} = {}) {
  if (!root?.addEventListener) return () => {};
  const failed = event => {
    const image = event.target;
    if (image?.dataset?.artworkUpgrade === 'true') return;
    if (image?.tagName !== 'IMG' || !image.matches('.cover,.queue-art,.inner-cover,.card-art,.podcast-cover,.offline-cover,.player-cover img,.breeze-track-art>img,.catalog-card>img,.podcast-show>img,[data-artwork]')) return;
    const fallback = image.ownerDocument.createElement('span'); fallback.className = image.className;
    fallback.classList.add('breeze-artwork-fallback'); fallback.setAttribute('aria-hidden', 'true'); fallback.innerHTML = icon('music'); image.replaceWith(fallback);
  };
  root.addEventListener('error', failed, true);
  return () => root.removeEventListener('error', failed, true);
}
