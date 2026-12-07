/** Stationary holds run once and suppress the click that would otherwise follow them. */
export function bindTrackGestures(container, {play, enqueue, hold = enqueue, holdMs = 550, movement = 12, rowSelector='[data-track]', indexFor=row=>Number(row.dataset.track), queueSelector='[data-enqueue]', ignoreSelector='[data-like],[data-track-menu]'} = {}) {
  let press = null; let suppressedUntil = 0; let suppressedRow = null; let heldTouch = false;
  const target = event => {
    const row = event.target.closest?.(rowSelector);
    if (!row || !container.contains(row) || event.target.closest(ignoreSelector) || queueSelector&&event.target.closest(queueSelector)) return null;
    return row;
  };
  function cancel() { if (press) clearTimeout(press.timer); press = null; }
  function cancelForMotion() {
    if (press) { suppressedRow = press.row; suppressedUntil = Date.now() + 1200; }
    cancel();
  }
  const down = event => {
    if (event.button !== 0 || !event.isPrimary) return;
    const row = target(event); if (!row) return;
    cancel(); heldTouch = false; if(!hold)return;const index = indexFor(row);
    press = {id:event.pointerId, x:event.clientX, y:event.clientY, index, row, touch:event.pointerType==='touch'};
    press.timer = setTimeout(() => {
      if (!press || !container.contains(press.row)) return cancel();
      suppressedRow = row; suppressedUntil = Date.now() + 1200;
      press.held = true;
      heldTouch = press.touch && hold !== enqueue;
      hold(index);
      if (hold === enqueue) {
        row.classList.add('queued-flash');
        setTimeout(() => row.classList.remove('queued-flash'), 500);
      }
    }, holdMs);
  };
  const move = event => { if (press && event.pointerId === press.id && Math.hypot(event.clientX - press.x, event.clientY - press.y) > movement) cancelForMotion(); };
  const up = () => { if (press?.held) { suppressedRow = press.row; suppressedUntil = Date.now() + 1200; } cancel(); };
  const click = event => {
    const queueButton=queueSelector&&event.target.closest?.(queueSelector);
    if(queueButton&&container.contains(queueButton)){
      cancel();event.preventDefault();event.stopImmediatePropagation();
      const row=queueButton.closest(rowSelector),index=queueButton.dataset.enqueue!==undefined?Number(queueButton.dataset.enqueue):row&&indexFor(row);
      if(index!==null&&index!==undefined)enqueue?.(index);return;
    }
    const row = target(event); if (!row) return;
    const index = indexFor(row);
    if (row === suppressedRow && Date.now() < suppressedUntil && event.detail !== 0) { event.preventDefault(); event.stopImmediatePropagation(); return; }
    play?.(index);
  };
  // A hold can open a dialog over the row before the finger lifts.
  const endTouch = event => {
    if (heldTouch && event.cancelable && event.type === 'touchend') event.preventDefault();
    heldTouch = false;
  };
  const context = event => { if (target(event)) event.preventDefault(); };
  container.addEventListener('pointerdown', down); container.addEventListener('pointermove', move);
  container.addEventListener('pointerup', up); container.addEventListener('pointercancel', cancelForMotion); container.addEventListener('pointerleave', cancelForMotion);
  container.addEventListener('click', click); container.addEventListener('contextmenu', context);
  if (hold && hold !== enqueue) {
    container.addEventListener('touchend', endTouch, {passive:false});
    container.addEventListener('touchcancel', endTouch);
  }
  const document = container.ownerDocument;
  document?.addEventListener('scroll', cancelForMotion, true);
  document?.addEventListener('wheel', cancelForMotion, {capture:true,passive:true});
  return () => { cancel(); document?.removeEventListener('scroll',cancelForMotion,true); document?.removeEventListener('wheel',cancelForMotion,true); for (const [name, fn] of [['pointerdown',down],['pointermove',move],['pointerup',up],['pointercancel',cancelForMotion],['pointerleave',cancelForMotion],['click',click],['contextmenu',context]]) container.removeEventListener(name, fn); };
}
