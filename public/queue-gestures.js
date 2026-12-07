/**
 * Swipe an entry to reveal an action without applying a queue edit.
 * 0.6.59: passive listeners. Rows carry touch-action:pan-y, so a sideways swipe never scrolls and a
 * vertical scroll never waits for this page (the 0.6.55 trace showed 1-2 s touch delays while it was busy).
 */
export function bindQueueRowSwipe({
  element, compact = false, enabled = () => !!globalThis.MeloNative, onReveal = () => {}
}) {
  const rowSelector = compact ? '[data-swipe-row]' : '.breeze-queue-row[data-queue-entry]';
  let gesture = null, suppressUntil = 0, suppressedRow = null;

  function reset() {
    if (!gesture) return;
    if (compact) {
      gesture.row.removeAttribute('data-swiping');
      gesture.row.style.removeProperty('--swipe-offset');
    } else {
      gesture.row.style.transform = '';
    }
    gesture = null;
  }
  function start(event) {
    reset();
    if (!enabled() || event.touches.length !== 1) return;
    const row = event.target.closest?.(rowSelector);
    if (!row || event.target.closest('.breeze-queue-row-actions,.breeze-queue-confirm,[data-swipe-remove],input,select')) return;
    const touch = event.touches[0];
    const wasRevealed = row.hasAttribute('data-swipe-open');
    const actionWidth = compact ? row.querySelector('[data-swipe-remove]').offsetWidth : 0;
    gesture = {row, id:row.dataset.queueEntry, pointer:touch.identifier, x:touch.clientX, y:touch.clientY,
      dx:0, locked:false, wasRevealed, actionWidth};
  }
  function move(event) {
    if (!gesture) return;
    if (!enabled() || event.defaultPrevented || event.touches.length !== 1 || !gesture.row.isConnected) return reset();
    const touch = [...event.touches].find(t => t.identifier === gesture.pointer);
    if (!touch) return reset();
    const dx = touch.clientX - gesture.x, dy = Math.abs(touch.clientY - gesture.y);
    if (!gesture.locked) {
      if (dy > 10 && dy >= Math.abs(dx)) return reset();
      if (Math.abs(dx) < 12 || Math.abs(dx) < dy * 1.3) return;
      if (compact && dx > 0 && !gesture.wasRevealed) return reset();
      gesture.locked = true;
    }
    gesture.dx = dx;
    if (compact) {
      const offset = (gesture.wasRevealed ? -gesture.actionWidth : 0) + dx;
      gesture.row.setAttribute('data-swiping', '');
      gesture.row.style.setProperty('--swipe-offset', `${Math.max(-gesture.actionWidth, Math.min(0, offset))}px`);
    } else {
      gesture.row.style.transform = `translateX(${Math.max(-75, Math.min(75, dx))}px)`;
    }
  }
  function end(event) {
    if (!gesture || ![...event.changedTouches].some(t => t.identifier === gesture.pointer)) return;
    const {row, id, locked, dx, wasRevealed, actionWidth} = gesture;
    if (locked) {
      suppressedRow = row;
      suppressUntil = Date.now() + 500;
      if (enabled()) {
        if (compact) onReveal(id, wasRevealed ? dx < actionWidth / 2 : dx <= -actionWidth * .75, row);
        else if (Math.abs(dx) >= 50) onReveal(id);
      }
    }
    reset();
  }
  function click(event) {
    const target = event.target;
    const row = target.closest?.(rowSelector);
    const isRowTap = compact ? !target.closest?.('[data-swipe-remove]') : target.closest?.('[data-queue-action=play]');
    if (row && row === suppressedRow && isRowTap && Date.now() < suppressUntil && event.detail !== 0) {
      event.preventDefault();
      event.stopImmediatePropagation();
    }
  }
  element.addEventListener('touchstart', start, {passive:true});
  element.addEventListener('touchmove', move, {passive:true});
  element.addEventListener('touchend', end, {passive:true});
  element.addEventListener('touchcancel', reset, {passive:true});
  element.addEventListener('click', click, true);
  return {cancel:reset, destroy() {
    reset();
    element.removeEventListener('touchstart', start);
    element.removeEventListener('touchmove', move);
    element.removeEventListener('touchend', end);
    element.removeEventListener('touchcancel', reset);
    element.removeEventListener('click', click, true);
  }};
}

/** Phone lists share a single reveal pattern. Only a tap on the revealed action removes an item. */
export function bindSwipeRemove(element, remove) {
  let revealed = null;
  function close() {
    revealed?.removeAttribute('data-swipe-open');
    revealed = null;
  }
  bindQueueRowSwipe({element, compact:true, onReveal(_id, open, row) {
    if (!open && revealed !== row) return;
    close();
    if (open) {
      revealed = row;
      row.setAttribute('data-swipe-open', '');
    }
  }});
  element.addEventListener('click', event => {
    const row = event.target.closest?.('[data-swipe-row]');
    const trash = event.target.closest?.('[data-swipe-remove]');
    if (trash && row && row === revealed) {
      event.preventDefault();
      event.stopImmediatePropagation();
      close();
      remove(row.dataset.swipeKey, row);
    } else if (revealed) {
      const shouldDismissTap = row && revealed.isConnected && !trash;
      close();
      if (shouldDismissTap) {
        event.preventDefault();
        event.stopImmediatePropagation();
      }
    }
  }, true);
}

/** The row content keeps its original layout while the action occupies a separate layer. */
export function swipeRemoveRow(content, key, label, icon) {
  return `<div data-swipe-row data-swipe-key="${key}">
    <div class="breeze-swipe-content">${content}</div>
    <button type="button" class="icon-button breeze-swipe-remove" data-swipe-remove aria-label="${label}">${icon}</button>
  </div>`;
}

/**
 * 0.6.50: press and hold a queue row, then drag it up or down. A finger that moves before the hold
 * completes scrolls or swipes as usual; releasing a drag only reorders (the tap that follows is suppressed).
 * Rows carry data-queue-drag naming their section; a row only moves among rows of the same section.
 * onDrop(queueId, beforeId) receives the entry it should precede, or '' for the end of its section.
 * Its touchmove stays non-passive: a held row must stop the queue from scrolling while it moves, and
 * the browser decides that when the finger lands. Only the queue sheet uses it.
 */
export function bindQueueRowDrag({
  element, scroller = element, rowSelector = '[data-queue-drag]', holdMs = 420, slop = 8, edge = 64,
  enabled = () => true, onStart = () => {}, onDrop = () => {}
}) {
  let pending = null, drag = null, frame = 0, suppressUntil = 0;
  const now = () => Date.now();
  function clearPending() { if (pending) { clearTimeout(pending.timer); pending = null; } }
  function touchOf(event, id) { return [...(event.touches || [])].find(t => t.identifier === id); }
  function siblings(row) {
    return [...row.parentElement.children].filter(other => other.matches(rowSelector) && other.dataset.queueDrag === row.dataset.queueDrag);
  }
  function start(event) {
    clearPending();
    if (drag) finish(false);
    if (!enabled() || event.touches.length !== 1) return;
    const row = event.target.closest?.(rowSelector);
    if (!row || !element.contains(row) || row.hasAttribute('data-swipe-open')) return;
    if (event.target.closest('.breeze-queue-row-actions,.breeze-queue-confirm,[data-swipe-remove],input,select,label')) return;
    const touch = event.touches[0];
    pending = {row, id:touch.identifier, x:touch.clientX, y:touch.clientY, timer:setTimeout(begin, holdMs)};
  }
  function begin() {
    const held = pending; pending = null;
    if (!held || !held.row.isConnected || !enabled()) return;
    const rows = siblings(held.row), from = rows.indexOf(held.row);
    if (from < 0) return;
    const rects = rows.map(row => row.getBoundingClientRect());
    drag = {row:held.row, id:held.id, startY:held.y, lastY:held.y, startScroll:scroller.scrollTop, rows, from, to:from,
      mids:rects.map(rect => rect.top + rect.height / 2), height:rects[from].height};
    held.row.setAttribute('data-queue-dragging', '');
    element.setAttribute('data-queue-drag-active', '');
    try { globalThis.navigator?.vibrate?.(12); } catch {}
    onStart(held.row);
    frame = requestAnimationFrame(tick);
  }
  /** Positions are compared in the list's coordinates at the moment the drag began. */
  function update() {
    if (!drag) return;
    const dy = drag.lastY - drag.startY + scroller.scrollTop - drag.startScroll;
    const centre = drag.mids[drag.from] + dy;
    let to = 0;
    drag.mids.forEach((mid, index) => { if (index !== drag.from && mid < centre) to++; });
    drag.to = to;
    drag.row.style.transform = `translate3d(0,${dy}px,0)`;
    let position = 0;
    drag.rows.forEach((row, index) => {
      if (index === drag.from) return;
      const slot = position < to ? position : position + 1;
      row.style.transform = slot === index ? '' : `translate3d(0,${(slot - index) * drag.height}px,0)`;
      position++;
    });
  }
  function tick() {
    if (!drag) return;
    const box = scroller.getBoundingClientRect();
    let speed = 0;
    if (drag.lastY < box.top + edge) speed = -Math.ceil((box.top + edge - drag.lastY) / 6);
    else if (drag.lastY > box.bottom - edge) speed = Math.ceil((drag.lastY - box.bottom + edge) / 6);
    if (speed) { const before = scroller.scrollTop; scroller.scrollTop += speed; if (scroller.scrollTop !== before) update(); }
    frame = requestAnimationFrame(tick);
  }
  function move(event) {
    if (pending) {
      const touch = touchOf(event, pending.id);
      if (!touch || Math.hypot(touch.clientX - pending.x, touch.clientY - pending.y) > slop) clearPending();
      return;
    }
    if (!drag) return;
    const touch = touchOf(event, drag.id);
    if (!touch) return;
    if (event.cancelable) event.preventDefault();
    event.stopPropagation();
    drag.lastY = touch.clientY;
    update();
  }
  function finish(commit) {
    if (!drag) return;
    cancelAnimationFrame(frame); frame = 0;
    const {row, rows, from, to} = drag;
    drag = null;
    rows.forEach(other => { other.style.transform = ''; });
    row.removeAttribute('data-queue-dragging');
    element.removeAttribute('data-queue-drag-active');
    suppressUntil = now() + 700;
    if (!commit || to === from || !row.isConnected) return;
    const others = rows.filter(other => other !== row);
    const before = others[to] || null;
    // Show the new order at once; the next render reconciles it with the real queue.
    if (before) before.before(row); else others.at(-1)?.after(row);
    onDrop(row.dataset.queueEntry, before ? before.dataset.queueEntry : '');
  }
  function end(event) {
    if (pending && [...event.changedTouches].some(t => t.identifier === pending.id)) clearPending();
    if (drag && [...event.changedTouches].some(t => t.identifier === drag.id)) { event.stopPropagation(); finish(true); }
  }
  function cancel() { clearPending(); finish(false); }
  function click(event) {
    if (now() < suppressUntil && event.detail !== 0 && event.target.closest?.(rowSelector)) {
      suppressUntil = 0;
      event.preventDefault();
      event.stopImmediatePropagation();
    }
  }
  function contextMenu(event) { if (pending || drag) event.preventDefault(); }
  element.addEventListener('touchstart', start, {passive:true});
  element.addEventListener('touchmove', move, {passive:false});
  element.addEventListener('touchend', end, {passive:true});
  element.addEventListener('touchcancel', cancel, {passive:true});
  element.addEventListener('click', click, true);
  element.addEventListener('contextmenu', contextMenu);
  return {
    cancel,
    get active() { return !!drag; },
    destroy() {
      cancel();
      element.removeEventListener('touchstart', start);
      element.removeEventListener('touchmove', move);
      element.removeEventListener('touchend', end);
      element.removeEventListener('touchcancel', cancel);
      element.removeEventListener('click', click, true);
      element.removeEventListener('contextmenu', contextMenu);
    }
  };
}
