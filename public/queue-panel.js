import {t as tr, getLanguage, countLabel} from './i18n.js';
import {bindPlayerSwipeDown} from './now-playing.js';
import {bindQueueRowSwipe, bindQueueRowDrag} from './queue-gestures.js';
import {queueSections} from './queue-model.js';
const escapeText = value => String(value ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));

/** 0.6.50: the queue shows at most this many previously played rows; the queue itself keeps all of them. */
export const QUEUE_HISTORY_ROWS = 20;

/** Queue entries are identified by queueId, so repeated copies of one song remain distinct. */
export function queuePanelSnapshot(snapshot = {}) {
  const sections = queueSections(snapshot.tracks,snapshot.index,snapshot.current,{kind:snapshot.mode||null});
  return {
    current: sections.current,
    playing: !!snapshot.playing,
    shuffle: !!snapshot.shuffle,
    repeat: ['one','all'].includes(snapshot.repeat)?snapshot.repeat:'off',
    autoplay: snapshot.autoplay !== false,
    canFindNext: !!snapshot.canFindNext,
    reactions: snapshot.reactions && typeof snapshot.reactions === 'object' ? snapshot.reactions : {},
    previouslyPlayed: sections.previouslyPlayed,
    // Most recently played last, so it sits right above Now playing.
    recentHistory: sections.previouslyPlayed.slice(-QUEUE_HISTORY_ROWS),
    upcoming: sections.upcoming,
    selected: sections.selected,
    suggestions: sections.suggestions
  };
}

/**
 * 0.6.50 layout: one scrollable list. Previously played (up to 20) sits above a marked Now playing row and
 * upcoming entries follow below it. Opening the queue scrolls Now playing to the top; updates keep the
 * visible rows where they are.
 */
export function createQueuePanel({getSnapshot, onAction, compact = false, icon = () => '', art = () => '', esc = escapeText, toast = () => {}, onVisibilityChange = () => {}, isTopLayer = () => true} = {}) {
  if (typeof getSnapshot !== 'function' || typeof onAction !== 'function') throw new TypeError('Queue state and actions are required.');
  const document = globalThis.document;
  const backdrop = document.createElement('div');
  backdrop.className = 'breeze-queue-backdrop';
  backdrop.classList.toggle('breeze-queue-compact', compact);
  backdrop.hidden = true;
  const closeButton = `<button class="breeze-queue-icon breeze-queue-close" data-queue-close aria-label="Close queue" data-i18n-aria-label="Close queue">${icon('close')}</button>`;
  // Phone: a labelled Edit/Done button in the footer, within thumb reach while the list is open.
  const footerEdit = compact
    ? `<div class="breeze-queue-footer-row"><button type="button" class="button secondary breeze-queue-edit" data-queue-edit aria-pressed="false"><span data-queue-edit-label>Edit</span></button></div>`
    : '';
  backdrop.innerHTML = `<section class="breeze-queue-panel" role="dialog" aria-modal="true" aria-labelledby="breeze-queue-title" id="breeze-queue-dialog"><div class="breeze-queue-handle" aria-hidden="true"><span></span></div><header class="breeze-queue-header"><div><span class="eyebrow" data-i18n="YOUR LISTENING">YOUR LISTENING</span><h2 id="breeze-queue-title" tabindex="-1" data-i18n="Your queue">Your queue</h2><p data-queue-summary></p></div>${closeButton}</header><div class="breeze-queue-toolbar"><button class="button secondary" data-queue-next>${icon('next')}<span data-i18n="Play next">Play next</span></button><button class="button ghost" data-queue-clear title="Clear upcoming tracks and turn off autoplay and repeat" data-i18n-title="Clear upcoming tracks and turn off autoplay and repeat" aria-label="Clear upcoming tracks and turn off autoplay and repeat" data-i18n-aria-label="Clear upcoming tracks and turn off autoplay and repeat">${icon('trash')}<span data-i18n="Clear upcoming">Clear upcoming</span></button></div><div class="breeze-queue-body"><section class="breeze-queue-history" data-queue-history-section hidden><div class="breeze-queue-section-heading"><h3><span data-i18n="Previously played">Previously played</span> <span class="breeze-queue-history-count" data-queue-history-count>0</span></h3><button type="button" class="button ghost breeze-queue-history-clear" data-queue-clear-history>${icon('trash')}<span data-i18n="Clear previously played">Clear previously played</span></button></div><p class="breeze-queue-history-more" data-queue-history-more hidden></p><div data-queue-history></div></section><section class="breeze-queue-current" data-queue-now aria-labelledby="breeze-queue-now-label"><h3 id="breeze-queue-now-label" data-i18n="Now playing">Now playing</h3><div data-queue-current></div></section><section class="breeze-queue-section"><div class="breeze-queue-divider" data-queue-upnext-divider aria-hidden="true"></div><div class="breeze-queue-section-heading"><h3 data-i18n="Up next">Up next</h3><span data-queue-selected-count></span></div><p class="breeze-queue-explanation" data-i18n="Tracks you selected or added, in playback order.">Tracks you selected or added, in playback order.</p><div data-queue-selected></div><p class="breeze-queue-empty" data-queue-empty data-i18n="Add a track from its options, or hold a track in a results list to queue it.">Add a track from its options, or hold a track in a results list to queue it.</p></section><p class="breeze-queue-drag-hint" data-queue-drag-hint data-i18n="Hold a track, then drag it to reorder." hidden>Hold a track, then drag it to reorder.</p><section class="breeze-queue-section breeze-queue-suggestions"><div class="breeze-queue-section-heading"><h3 data-i18n="Autoplay suggestions">Autoplay suggestions</h3><span data-queue-suggestion-count></span></div><label class="breeze-queue-autoplay"><span data-i18n="Play suggestions when your queue ends">Play suggestions when your queue ends</span><input type="checkbox" data-queue-autoplay aria-label="Play suggestions when your queue ends" data-i18n-aria-label="Play suggestions when your queue ends"></label><div data-queue-suggestions></div><p class="breeze-queue-empty" data-queue-suggestion-empty></p></section><div class="breeze-queue-spacer" data-queue-spacer aria-hidden="true"></div></div><footer class="breeze-queue-footer"><p data-queue-status role="status" aria-live="polite"></p>${footerEdit}<span data-i18n="Use the arrows to change order. Clearing upcoming also turns off autoplay and repeat.">Use the arrows to change order. Clearing upcoming also turns off autoplay and repeat.</span></footer></section>`;
  document.body.append(backdrop);
  const panel = backdrop.querySelector('.breeze-queue-panel');
  const body = backdrop.querySelector('.breeze-queue-body');
  const find = selector => backdrop.querySelector(selector);
  const selectedList = find('[data-queue-selected]');
  const suggestionList = find('[data-queue-suggestions]');
  const historyList = find('[data-queue-history]');
  const historySection = find('[data-queue-history-section]');
  const nowSection = find('[data-queue-now]');
  const spacer = find('[data-queue-spacer]');
  const autoplayInput = find('[data-queue-autoplay]');
  const editButton = find('[data-queue-edit]');
  find('.breeze-queue-toolbar').insertAdjacentHTML('beforeend',`<button class="button secondary" data-queue-mode="shuffle" aria-label="Shuffle" data-i18n-aria-label="Shuffle" aria-pressed="false">${icon('shuffle')}<span data-i18n="Shuffle">Shuffle</span></button><button class="button secondary breeze-queue-repeat-btn" data-queue-mode="repeat" data-repeat-mode="off" aria-label="Repeat off" data-i18n-aria-label="Repeat off" title="Repeat off" aria-pressed="false">${icon('repeat')}</button>`);
  let pendingRemoval = '', revealedId = '', editing = false;
  const appShell = document.querySelector('.app-shell');
  const rows = new Map();
  let opened = false, destroyed = false, trigger = null, previousInert = false, lastQueueHash = '', lastCurrentHash = '', busy = false;
  let view = queuePanelSnapshot();

  function rowKey(track) { return String(track.queueId); }
  function focusKey(action, queueId) { return `${action}:${queueId}`; }
  const isLiked = track => !!(track?.id && view.reactions[track.id] === 'like');
  function duration(track) {
    const seconds = Math.max(0, Math.floor(Number(track.duration) || 0));
    return seconds ? seconds >= 3600 ? `${Math.floor(seconds / 3600)}:${String(Math.floor(seconds / 60) % 60).padStart(2, '0')}:${String(seconds % 60).padStart(2, '0')}` : `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}` : '';
  }
  function rowHTML(track, index, length, history = false, suggestion = false) {
    const id = esc(rowKey(track)), title = esc(track.title || tr('Untitled track'));
    const arrow = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 20V4M6 10l6-6 6 6"/></svg>';
    const actionButton = (type, label, symbol, disabled = false) => `<button class="breeze-queue-icon" data-queue-action="${type}" data-queue-id="${id}" data-queue-focus="${esc(focusKey(type, rowKey(track)))}" aria-label="${esc(tr('{action}: {title}',{action:tr(label),title:track.title}))}" title="${tr(label)}" ${disabled ? 'disabled' : ''}>${type.startsWith('move') ? arrow : icon(symbol)}</button>`;
    const promoteButton = suggestion ? `<button type="button" class="breeze-queue-icon breeze-queue-promote" data-queue-action="promote" data-queue-id="${id}" data-queue-focus="${esc(focusKey('promote', rowKey(track)))}" aria-label="${esc(tr('Add to queue: {title}', { title: track.title }))}" title="${esc(tr('Add to queue'))}">${icon('plus')}</button>` : '';
    const liked = isLiked(track);
    const likeButton = `<button type="button" class="breeze-queue-icon breeze-queue-like${liked ? ' is-liked' : ''}" data-queue-action="like" data-queue-id="${id}" data-queue-track-id="${esc(track.id || '')}" data-queue-focus="${esc(focusKey('like', rowKey(track)))}" aria-pressed="${liked}" aria-label="${esc(tr(liked ? 'Unlike {title}' : 'Like {title}', { title: track.title }))}" title="${esc(tr(liked ? 'Unlike' : 'Like'))}">${icon('heart')}</button>`;
    const addedTag = !history && track.addedBy ? `<em class="breeze-queue-added-by">${esc(tr('Added by {name}', { name: track.addedBy }))}</em>` : '';
    // The artwork is part of the row tap; the title button is the single keyboard stop for playing the entry.
    const entry = `<button class="breeze-queue-art" data-queue-action="play" data-queue-id="${id}" tabindex="-1" aria-hidden="true">${art(track, 'queue-art')}<span>${icon('play')}</span></button><div class="breeze-queue-copy"><button data-queue-action="play" data-queue-id="${id}" data-queue-focus="${esc(focusKey('title', rowKey(track)))}" class="breeze-queue-track-title" title="${title}" aria-label="${esc(tr(history?'Play again: {title}':'Play {title}',{title:track.title}))}">${title}</button><span>${esc(track.artist || 'YouTube')}${duration(track) ? ` · ${duration(track)}` : ''}</span>${addedTag}</div>`;
    const controls = `<div class="breeze-queue-row-actions">${history
      ? actionButton('removePlayed', 'Remove', 'close')
      : actionButton('moveUp', 'Move up', 'queue', index === 0)
        + actionButton('moveDown', 'Move down', 'queue', index === length - 1)
        + actionButton('remove', 'Remove', 'close')}</div>`;
    if (compact) {
      const label = esc(tr('{action}: {title}', {action:tr('Remove'), title:track.title}));
      return `<div class="breeze-queue-row-content breeze-swipe-content">${entry}${likeButton}${promoteButton}${controls}</div>
        <button type="button" class="breeze-queue-icon breeze-swipe-remove" data-swipe-remove data-queue-id="${id}" data-queue-focus="${esc(focusKey('trash', rowKey(track)))}" aria-label="${label}">${icon('trash')}</button>`;
    }
    const tail = history ? `${likeButton}<span class="breeze-queue-replay-label">${tr('Play again')}</span>` : `${likeButton}${promoteButton}${controls}`;
    return `${entry}${tail}${pendingRemoval===rowKey(track)?`<div class="breeze-queue-confirm" role="group" aria-label="${tr("Confirm removal")}"><span>${tr("Remove from queue?")}</span><button class="button danger" data-queue-confirm-remove="${id}">${tr("Remove")}</button><button class="button secondary" data-queue-cancel-remove>${tr("Cancel")}</button></div>`:''}`;
  }
  function revealRow(id) {
    if (revealedId === id) return;
    rows.get(revealedId)?.removeAttribute('data-swipe-open');
    revealedId = id;
    rows.get(id)?.setAttribute('data-swipe-open', '');
  }
  function setEditing(value) {
    if (!editButton) return;
    editing = value;
    backdrop.classList.toggle('is-queue-editing', editing);
    const label = tr(editing ? 'Done editing queue' : 'Edit queue');
    editButton.setAttribute('aria-pressed', String(editing));
    editButton.setAttribute('aria-label', label);
    editButton.title = label;
    editButton.querySelector('[data-queue-edit-label]').textContent = tr(editing ? 'Done' : 'Edit');
  }
  function reconcile(list, tracks, retained, section) {
    const history = section === 'history';
    const suggestion = section === 'suggestions';
    let cursor = list.firstChild;
    tracks.forEach((track, index) => {
      const key = rowKey(track); retained.add(key);
      let row = rows.get(key);
      if (!row) { row = document.createElement('article'); row.dataset.queueEntry = key; rows.set(key, row); }
      row.className = history ? 'breeze-queue-history-row' : 'breeze-queue-row';
      row.dataset.queueSection = section;
      if (history) row.removeAttribute('data-queue-drag'); else row.dataset.queueDrag = section;
      if (compact) {
        const swipe = history ? 'history' : 'upcoming';
        if (row.dataset.queueSwipe !== swipe && revealedId === key) revealRow('');
        row.dataset.queueSwipe = swipe;
        row.setAttribute('data-swipe-row', '');
      }
      const signature = JSON.stringify([getLanguage(), key, track.title, track.artist, track.thumbnail, track.duration, track.addedBy || '', isLiked(track), index === 0, index === tracks.length - 1, history, suggestion, pendingRemoval===key]);
      if (row.dataset.signature !== signature) { row.innerHTML = rowHTML(track, index, tracks.length, history, suggestion); row.dataset.signature = signature; }
      if (row !== cursor) list.insertBefore(row, cursor);
      cursor = row.nextSibling;
    });
  }
  function restoreFocused(key, oldPosition) {
    if (!key) return;
    let button = [...panel.querySelectorAll('[data-queue-focus]')].find(element =>
      element.dataset.queueFocus === key && !element.disabled && getComputedStyle(element).visibility !== 'hidden');
    if (!button && view.upcoming.length) {
      const next = view.upcoming[Math.min(Math.max(0, oldPosition), view.upcoming.length - 1)];
      button = [...panel.querySelectorAll('[data-queue-focus]')].find(element => element.dataset.queueFocus === focusKey(compact && !editing ? 'title' : 'remove', rowKey(next)));
    }
    (button || find('[data-queue-close]')).focus({preventScroll: true});
  }
  // Scroll helpers. Positions are measured relative to the list's own top edge.
  const bodyTop = () => body.getBoundingClientRect().top;
  const padTop = () => parseFloat(getComputedStyle(body).paddingTop) || 0;
  /** Elements that keep the view steady. Now playing stays pinned when it sits at the top (where the queue
   *  opens); otherwise the first visible rows stay where they are. */
  function captureAnchors() {
    const top = bodyTop(), bottom = top + body.clientHeight, anchors = [];
    const nowRect = nowSection.getBoundingClientRect();
    if (Math.abs(nowRect.top - top - padTop()) <= 4) anchors.push({element: nowSection, offset: nowRect.top - top});
    for (const element of body.querySelectorAll('[data-queue-entry],[data-queue-now]')) {
      const rect = element.getBoundingClientRect();
      if (rect.bottom > top + 1 && rect.top < bottom - 1) anchors.push({element, offset: rect.top - top});
    }
    return anchors;
  }
  function restoreAnchors(anchors, fallbackTop) {
    const anchor = anchors.find(item => item.element.isConnected && body.contains(item.element));
    // Only write scrollTop when something moved: a needless write would stop a fling in progress.
    const delta = anchor ? anchor.element.getBoundingClientRect().top - bodyTop() - anchor.offset : fallbackTop - body.scrollTop;
    if (Math.abs(delta) >= 0.5) body.scrollTop += delta;
  }
  /** Room below Now playing so it can reach the top of the list even when little is queued after it. */
  function updateSpacer() {
    if (historySection.hidden) { spacer.style.height = '0px'; return; }
    // The sheet shrinks to its content, so first find the list's full visible height.
    spacer.style.height = '100000px';
    const visible = body.clientHeight;
    spacer.style.height = '0px';
    // scrollHeight never reports less than the visible height, so measure where the content really ends.
    const top = bodyTop(), nowTop = nowSection.getBoundingClientRect().top - top + body.scrollTop;
    const contentEnd = spacer.getBoundingClientRect().top - top + body.scrollTop + (parseFloat(getComputedStyle(body).paddingBottom) || 0);
    const needed = nowTop - padTop() + visible - contentEnd;
    if (needed > 0) spacer.style.height = `${Math.ceil(needed)}px`;
  }
  function scrollToNow() {
    if (!opened) return;
    updateSpacer();
    body.scrollTop = Math.max(0, nowSection.getBoundingClientRect().top - bodyTop() + body.scrollTop - padTop());
  }
  function render() {
    if (destroyed || !opened) return;
    const previous = view;
    view = queuePanelSnapshot(getSnapshot());
    const anchors = captureAnchors(), scrollTop = body.scrollTop;
    let moved = false;
    const currentHash = JSON.stringify([getLanguage(), view.current?.queueId, view.current?.id, view.current?.title, view.current?.artist, view.current?.thumbnail, view.playing, isLiked(view.current)]);
    if (currentHash !== lastCurrentHash) {
      const track = view.current;
      const liked = isLiked(track);
      const currentLike = track ? `<button type="button" class="breeze-queue-icon breeze-queue-like${liked ? ' is-liked' : ''}" data-queue-action="like" data-queue-id="${esc(rowKey(track))}" data-queue-track-id="${esc(track.id || '')}" aria-pressed="${liked}" aria-label="${esc(tr(liked ? 'Unlike {title}' : 'Like {title}', { title: track.title || tr('Untitled track') }))}" title="${esc(tr(liked ? 'Unlike' : 'Like'))}">${icon('heart')}</button>` : '';
      find('[data-queue-current]').innerHTML = track ? `<div class="breeze-queue-current-track">${art(track, 'queue-art')}<div class="breeze-queue-copy"><strong>${esc(track.title || tr('Untitled track'))}</strong><span>${esc(track.artist || 'YouTube')}</span><small data-state="${view.playing?'playing':'paused'}">${tr(view.playing?'Playing':'Paused')}</small></div>${currentLike}</div>` : `<p class="breeze-queue-empty">${tr("Nothing is playing yet.")}</p>`;
      lastCurrentHash = currentHash; moved = true;
    }
    const trackHash = track => [track.queueId, track.id, track.title, track.artist, track.thumbnail, track.duration, track.queueOrigin, isLiked(track)];
    const queueHash = JSON.stringify([getLanguage(), view.upcoming.map(trackHash), view.recentHistory.map(trackHash), view.previouslyPlayed.length, view.autoplay,view.canFindNext,view.shuffle,view.repeat,pendingRemoval]);
    if (queueHash === lastQueueHash) { if (moved) restoreAnchors(anchors, scrollTop); return; }
    rowDrag.cancel();
    const focused = document.activeElement?.closest?.('[data-queue-focus]');
    const key = focused && panel.contains(focused) ? focused.dataset.queueFocus : null;
    const oldPosition = focused ? previous.upcoming.findIndex(track => rowKey(track) === focused.dataset.queueId) : -1;
    const retained = new Set();
    reconcile(historyList, view.recentHistory, retained, 'history');
    reconcile(selectedList, view.selected, retained, 'selected');
    reconcile(suggestionList, view.suggestions, retained, 'suggestions');
    for (const [id, row] of rows) if (!retained.has(id)) {
      if (id === revealedId) revealRow('');
      row.remove();
      rows.delete(id);
    }
    if (editButton) {
      editButton.querySelector('[data-queue-edit-label]').textContent = tr(editing ? 'Done' : 'Edit');
      editButton.disabled = !view.upcoming.length && !view.previouslyPlayed.length;
      if (editButton.disabled && editing) setEditing(false);
    }
    find('[data-queue-summary]').textContent = countLabel(view.selected.length,'{count} track up next','{count} tracks up next') + (view.suggestions.length ? ' · '+countLabel(view.suggestions.length,'{count} autoplay suggestion','{count} autoplay suggestions') : '');
    find('[data-queue-selected-count]').textContent = String(view.selected.length);
    find('[data-queue-suggestion-count]').textContent = String(view.suggestions.length);
    find('[data-queue-history-count]').textContent = String(view.previouslyPlayed.length);
    historySection.hidden = !view.previouslyPlayed.length;
    const more = find('[data-queue-history-more]');
    more.hidden = view.previouslyPlayed.length <= QUEUE_HISTORY_ROWS;
    more.textContent = more.hidden ? '' : tr('Showing the last {count} tracks you played.', {count: QUEUE_HISTORY_ROWS});
    find('[data-queue-clear-history]').disabled = !view.previouslyPlayed.length;
    find('[data-queue-empty]').hidden = !!view.selected.length;
    const upnextDivider = find('[data-queue-upnext-divider]');
    if (upnextDivider) upnextDivider.hidden = !view.selected.length;
    const dragHint = find('[data-queue-drag-hint]');
    if (dragHint) dragHint.hidden = !compact || editing || (!view.selected.length && !view.suggestions.length);
    find('[data-queue-next]').disabled = !view.upcoming.length && !view.canFindNext;
    find('[data-queue-clear]').disabled = !view.upcoming.length;
    autoplayInput.checked = view.autoplay;
    const shuffle=find('[data-queue-mode=shuffle]');shuffle.classList.toggle('active',view.shuffle);shuffle.setAttribute('aria-pressed',String(view.shuffle));const repeat=find('[data-queue-mode=repeat]');repeat.classList.toggle('active',view.repeat!=='off');repeat.setAttribute('aria-pressed',String(view.repeat!=='off'));repeat.dataset.repeatMode=view.repeat;repeat.setAttribute('aria-label',tr('Repeat '+view.repeat));repeat.title=tr('Repeat '+view.repeat);
    find('[data-queue-suggestion-empty]').textContent = view.suggestions.length ? '' : view.autoplay ? tr('Suggestions will appear as Breeze finds your next tracks.') : tr('Autoplay is off. Your selected queue still plays.');
    find('[data-queue-suggestion-empty]').hidden = !!view.suggestions.length;
    lastQueueHash = queueHash;
    if (key) restoreFocused(key, oldPosition);
    updateSpacer();
    restoreAnchors(anchors, scrollTop);
  }
  async function dispatch(action) {
    if (busy || destroyed) { if (opened) autoplayInput.checked = view.autoplay; return; }
    busy = true;
    panel.setAttribute('aria-busy', 'true');
    find('[data-queue-status]').textContent = tr('Updating queue…');
    try { await onAction(action); if (!destroyed) find('[data-queue-status]').textContent = action.type === 'like' ? '' : (action.type === 'remove' || action.type === 'removePlayed') ? tr('Track removed.') : action.type.startsWith('move') ? tr('Queue order updated.') : action.type === 'clear' ? tr('Upcoming tracks cleared.') : action.type === 'clearPlayed' ? tr('Previously played tracks cleared.') : action.type === 'autoplay' ? action.value ? tr('Autoplay is on.') : tr('Autoplay is off.') : ''; }
    catch (error) { if (!destroyed) { const message = error.message || tr('The queue could not be updated. Try again.'); find('[data-queue-status]').textContent = tr(message); toast(message, 'error'); } }
    finally { busy = false; if (!destroyed) { panel.removeAttribute('aria-busy'); lastQueueHash = ''; render(); } }
  }
  const click = event => {
    if (event.target === backdrop || event.target.closest('[data-queue-close]')) return close();
    if (event.target.closest('[data-queue-edit]')) {
      if (!editButton.disabled && !busy) {
        rowSwipe.cancel();
        revealRow('');
        setEditing(!editing);
      }
      return;
    }
    const trash = event.target.closest('[data-swipe-remove]');
    if (trash) {
      if (trash.dataset.queueId === revealedId) {
        const section = trash.closest('[data-queue-swipe]').dataset.queueSwipe;
        void dispatch({type:section === 'history' ? 'removePlayed' : 'remove', queueId:revealedId});
      }
      return;
    }
    if (revealedId) {
      revealRow('');
      if (event.target.closest('[data-queue-swipe]')) return;
    }
    const confirm=event.target.closest('[data-queue-confirm-remove]');if(confirm){const id=confirm.dataset.queueConfirmRemove;pendingRemoval='';return void dispatch({type:'remove',queueId:id});}
    if(event.target.closest('[data-queue-cancel-remove]')){pendingRemoval='';lastQueueHash='';render();return;}
    const mode=event.target.closest('[data-queue-mode]');if(mode)return void dispatch({type:mode.dataset.queueMode});
    const action = event.target.closest('[data-queue-action]');
    if (action && panel.contains(action) && !action.disabled) {
      if (compact && !editing && action.closest('.breeze-queue-row-actions')) return;
      return void dispatch({type: action.dataset.queueAction, queueId: action.dataset.queueId, trackId: action.dataset.queueTrackId});
    }
    // 0.6.50: the whole row plays its entry: artwork, title, artist and blank space alike.
    const row = event.target.closest('[data-queue-entry]');
    if (row && body.contains(row) && !event.target.closest('button,input,label,a,.breeze-queue-row-actions,.breeze-queue-confirm')) {
      return void dispatch({type: 'play', queueId: row.dataset.queueEntry});
    }
    if (event.target.closest('[data-queue-next]')) {
      if (view.upcoming[0]) return void dispatch({type: 'play', queueId: rowKey(view.upcoming[0])});
      if (view.canFindNext) return void dispatch({type: 'next'});
      return;
    }
    if (event.target.closest('[data-queue-clear]')) return void dispatch({type: 'clear'});
    if (event.target.closest('[data-queue-clear-history]') && view.previouslyPlayed.length) return void dispatch({type: 'clearPlayed'});
  };
  const change = event => { if (event.target === autoplayInput) void dispatch({type: 'autoplay', value: autoplayInput.checked}); };
  const keydown = event => {
    if (!opened || !isTopLayer()) return;
    if (event.key === 'Escape') { event.preventDefault(); event.stopImmediatePropagation(); if (rowDrag.active) { rowDrag.cancel(); return; } close(); return; }
    if (event.key !== 'Tab') return;
    const focusable = [...panel.querySelectorAll('button,input,select,textarea,a[href],summary,[tabindex="0"]')].filter(element => !element.disabled && !element.hidden && element.tabIndex >= 0 && element.getClientRects().length && getComputedStyle(element).visibility !== 'hidden');
    const first = focusable[0], last = focusable.at(-1);
    if (!first) { event.preventDefault(); find('#breeze-queue-title').focus(); return; }
    if (event.shiftKey && (document.activeElement === first || !focusable.includes(document.activeElement))) { event.preventDefault(); last.focus(); }
    else if (!event.shiftKey && (document.activeElement === last || !panel.contains(document.activeElement))) { event.preventDefault(); first.focus(); }
  };
  // Until the listener touches the list, Now playing stays at the top while the sheet settles (layout,
  // fonts, artwork). Later size changes only resize the spacer and keep the visible rows still.
  let followNow = false;
  const resize = () => {
    if (!opened) return;
    if (followNow) { scrollToNow(); return; }
    const anchors = captureAnchors(), top = body.scrollTop; updateSpacer(); restoreAnchors(anchors, top);
  };
  const stopFollowing = () => { followNow = false; };
  const sizeObserver = typeof ResizeObserver === 'function' ? new ResizeObserver(() => resize()) : null;
  if (sizeObserver) { sizeObserver.observe(body); for (const section of body.children) if (section !== spacer) sizeObserver.observe(section); }
  for (const type of ['touchstart', 'wheel', 'pointerdown', 'keydown']) body.addEventListener(type, stopFollowing, {passive: true});
  function open() {
    if (destroyed) return;
    const opening = !opened;
    if (!opened) { trigger = document.activeElement; opened = true; panel.classList.add('breeze-queue-entering'); backdrop.hidden = false; document.body.classList.add('breeze-queue-open'); if (appShell) { previousInert = appShell.inert; appShell.inert = true; } if (trigger?.setAttribute) { trigger.setAttribute('aria-expanded', 'true'); trigger.setAttribute('aria-controls', 'breeze-queue-dialog'); } requestAnimationFrame(() => panel.classList.remove('breeze-queue-entering')); }
    setEditing(editing);
    render();
    // Every time the queue opens, Now playing starts at the top; earlier tracks are a scroll up.
    if (opening) { followNow = true; scrollToNow(); requestAnimationFrame(() => { if (followNow) scrollToNow(); }); }
    find('[data-queue-close]').focus({preventScroll:true}); onVisibilityChange(true);
  }
  function close() {
    if (!opened) return;
    followNow = false; verticalSwipe.cancel();rowSwipe.cancel();rowDrag.cancel();pendingRemoval='';lastQueueHash='';
    revealRow('');
    setEditing(false);
    opened = false; backdrop.hidden = true; document.body.classList.remove('breeze-queue-open');
    if (appShell) appShell.inert = previousInert;
    if (trigger?.setAttribute) trigger.setAttribute('aria-expanded', 'false');
    onVisibilityChange(false);
    if (trigger?.isConnected) trigger.focus({preventScroll:true});
  }
  // Press and hold an upcoming row, then drag. Bound on the list so the drag stops the sheet's own swipes.
  const rowDrag = bindQueueRowDrag({
    element: body, scroller: body,
    enabled: () => opened && isTopLayer() && !busy && !pendingRemoval,
    onStart() { verticalSwipe.cancel(); rowSwipe.cancel(); revealRow(''); },
    onDrop(queueId, beforeId) { void dispatch({type: 'move', queueId, beforeId}); }
  });
  const verticalSwipe=bindPlayerSwipeDown({layer:panel,isOpen:()=>opened,isTopLayer,getScrollTop:event=>event.target.closest?.('.breeze-queue-handle,.breeze-queue-header,.breeze-queue-toolbar')?0:body.scrollTop,allowButtonDrag:event=>!!event.target.closest?.('.breeze-queue-header button,.breeze-queue-toolbar button'),onClose:close});
  const rowSwipe = bindQueueRowSwipe({
    element:panel, compact,
    enabled:()=>!!globalThis.MeloNative && opened && isTopLayer() && !busy && !rowDrag.active,
    onReveal(id, show = true) {
      if (compact) {
        if (show && rows.get(id)?.hasAttribute('data-queue-swipe')) revealRow(id);
        else if (revealedId === id) revealRow('');
        return;
      }
      if (!view.upcoming.some(track => rowKey(track) === id)) return;
      pendingRemoval = id;
      lastQueueHash = '';
      render();
      find('[data-queue-confirm-remove]')?.focus({preventScroll:true});
    }
  });
  backdrop.addEventListener('click', click);
  backdrop.addEventListener('change', change);
  document.addEventListener('keydown', keydown, true);
  globalThis.addEventListener?.('resize', resize);
  return {open, close, render, get isOpen() { return opened; }, destroy() { if (destroyed) return; close(); destroyed = true; verticalSwipe.destroy();rowSwipe.destroy();rowDrag.destroy(); sizeObserver?.disconnect(); backdrop.removeEventListener('click', click); backdrop.removeEventListener('change', change); document.removeEventListener('keydown', keydown, true); globalThis.removeEventListener?.('resize', resize); backdrop.remove(); rows.clear(); }};
}
