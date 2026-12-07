import {t as tr} from './i18n.js';
const finite = value => Number.isFinite(Number(value)) ? Number(value) : 0;
const clamp = (value, max) => Math.max(0, Math.min(max, finite(value)));
const defaultTime = value => {
  const seconds = Math.max(0, Math.floor(finite(value)));
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`;
};

/** Pointer previews describe a position only; they never change the range or audio. */
export function seekPointerTime(clientX, rectangle, duration, thumbSize = 12) {
  const inset = Math.min(thumbSize / 2, rectangle.width / 2);
  const width = rectangle.width - inset * 2;
  return width > 0 ? clamp((finite(clientX) - rectangle.left - inset) / width * duration, Math.max(0, finite(duration))) : 0;
}

/** One native range implementation for both player views. State and commits use seconds. */
export function bindSeekRange({input, getState, onCommit, onPreview = () => {}, onError = () => {}, format = defaultTime, previewMount} = {}) {
  if (!input?.ownerDocument || typeof getState !== 'function' || typeof onCommit !== 'function') throw new TypeError('A seek range, state and commit action are required.');
  const document = input.ownerDocument;
  const wrap = previewMount || document.createElement('div');
  const ownsWrap = !previewMount;
  if (ownsWrap) { input.before(wrap); wrap.append(input); }
  wrap.classList.add('breeze-seek-wrap'); input.classList.add('breeze-seek-range');
  const preview = document.createElement('output');
  preview.className = 'breeze-seek-preview'; preview.setAttribute('aria-hidden', 'true'); preview.hidden = true; wrap.append(preview);
  input.min = '0'; input.step = '0.1';
  let editing = false, committing = false, destroyed = false, generation = 0, pointer = null, pointerX = null, state = {}, gestureTrack, releaseTimer;
  const read = () => {
    const value = getState() || {}, duration = Math.max(0, finite(value.duration));
    return {...value, duration, currentTime:clamp(value.currentTime, duration)};
  };
  function paint(seconds) {
    seconds = clamp(seconds, state.duration);
    input.style.setProperty('--seek-fill', `${state.duration ? seconds / state.duration * 100 : 0}%`);
    input.setAttribute('aria-valuetext', tr('{time} of {duration}',{time:format(seconds),duration:format(state.duration)}));
    onPreview(seconds, {editing, duration:state.duration});
  }
  function showPreview(seconds, x = pointerX) {
    if (input.disabled || !state.duration) { preview.hidden = true; return; }
    const rectangle = input.getBoundingClientRect();
    const fraction = state.duration ? clamp(seconds, state.duration) / state.duration : 0;
    const offset = x == null ? 6 + fraction * Math.max(0, rectangle.width - 12) : clamp(x - rectangle.left, rectangle.width);
    preview.textContent = format(seconds); preview.hidden = false;
    const half = Math.min(rectangle.width / 2, (preview.offsetWidth || 40) / 2);
    preview.style.left = `${Math.max(half, Math.min(rectangle.width - half, offset))}px`;
  }
  function reset() {
    editing = false; committing = false; pointer = null; gestureTrack = undefined; wrap.classList.remove('is-editing');
    preview.hidden = true; generation++; clearTimeout(releaseTimer);
  }
  function render() {
    if (destroyed) return;
    const next = read();
    if ((editing || committing) && next.trackId !== gestureTrack) reset();
    state = next;
    input.disabled = !!state.disabled || !state.duration;
    if (!editing && !committing) { input.max = String(state.duration || 1); input.value = String(state.currentTime); paint(state.currentTime); }
  }
  const start = event => {
    if (input.disabled || event.button > 0) return;
    state = read(); editing = true; gestureTrack = state.trackId; pointer = event.pointerId; pointerX = event.clientX; wrap.classList.add('is-editing');
    // Native range input keeps its standard pointer capture and keyboard behavior.
  };
  const update = () => {
    if (input.disabled) return;
    if (!editing) { state = read(); editing = true; gestureTrack = state.trackId; wrap.classList.add('is-editing'); }
    paint(finite(input.value)); showPreview(finite(input.value));
  };
  const commit = async () => {
    if (input.disabled || destroyed) return;
    const seconds = clamp(input.value, state.duration), ticket = ++generation;
    committing = true; editing = true; wrap.classList.add('is-editing');
    try { await onCommit(seconds); } catch (error) { onError(error); }
    finally { if (!destroyed && ticket === generation) { reset(); render(); } }
  };
  const move = event => {
    if (event.pointerType === 'touch' && !editing) return;
    pointerX = event.clientX;
    showPreview(editing ? finite(input.value) : seekPointerTime(event.clientX, input.getBoundingClientRect(), state.duration));
  };
  const leave = () => { if (!editing) { pointerX = null; preview.hidden = true; } };
  const release = event => {
    if (pointer != null && event.pointerId !== pointer) return;
    pointer = null;
    clearTimeout(releaseTimer); releaseTimer = setTimeout(() => { if (!committing && editing) { reset(); render(); } }, 0);
  };
  const cancel = () => { if (!committing) { reset(); render(); } };
  const focus = () => { if (!input.disabled) showPreview(finite(input.value), null); };
  const keydown = event => { if (event.key === 'Escape' && editing && !committing) { event.preventDefault(); cancel(); } };
  const events = [['pointerdown',start],['input',update],['change',commit],['pointermove',move],['pointerenter',move],['pointerleave',leave],['pointerup',release],['pointercancel',cancel],['focus',focus],['blur',cancel],['keydown',keydown]];
  for (const [type, listener] of events) input.addEventListener(type, listener);
  render();
  return {render, cancel, get isEditing() { return editing || committing; }, destroy() { if (destroyed) return; reset(); destroyed = true; for (const [type, listener] of events) input.removeEventListener(type, listener); preview.remove(); input.classList.remove('breeze-seek-range'); if (ownsWrap) { wrap.before(input); wrap.remove(); } }};
}
