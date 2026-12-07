/**
 * Pull-to-refresh only claims an unambiguous downward touch at the scroll root.
 * 0.6.59: every listener is passive, so the WebView never waits for this page before it scrolls.
 * At the top a downward pull has nothing to scroll, so nothing needs to be prevented.
 */
export function bindPullToRefresh({element, getScrollElement, enabled = () => true, refresh, onProgress = () => {}, threshold = 76} = {}) {
  if (!element?.addEventListener || typeof refresh !== 'function') return () => {};
  let gesture = null, refreshing = false, destroyed = false;
  // 0.6.74 (Gus: pull to refresh on phones): Home is almost all cards and card rows, so ignoring them left no place to pull from.
  // A vertical pull never becomes a tap (the WebView cancels it once the finger moves), and sideways row swipes are rejected below.
  const ignored = target => !!target?.closest?.('input,textarea,select,[contenteditable="true"]');
  const reset = () => { gesture = null; if (!refreshing) onProgress({distance:0,ready:false,refreshing:false}); };
  const start = event => {
    const scroll = getScrollElement?.();
    if (destroyed || refreshing || !enabled() || !scroll || scroll.scrollTop > 0 || event.touches?.length !== 1 || ignored(event.target)) return;
    const touch = event.touches[0];
    gesture = {x:touch.clientX,y:touch.clientY,distance:0,claimed:false};
  };
  const move = event => {
    if (!gesture) return;
    if (!enabled() || event.touches?.length !== 1 || (getScrollElement?.()?.scrollTop || 0) > 0) return reset();
    const touch = event.touches[0], dx = touch.clientX-gesture.x, dy = touch.clientY-gesture.y;
    if (dy < -5 || Math.abs(dx) > Math.max(12,dy*.65)) return reset();
    if (dy < 10) return;
    gesture.claimed = true;
    gesture.distance = Math.min(threshold*1.7,dy);
    onProgress({distance:gesture.distance,ready:gesture.distance>=threshold,refreshing:false});
  };
  const end = () => {
    const run = gesture?.claimed && gesture.distance >= threshold && enabled();
    gesture = null;
    if (!run || refreshing || destroyed) return reset();
    refreshing = true;
    onProgress({distance:0,ready:false,refreshing:true});
    Promise.resolve().then(()=>refresh()).catch(()=>{}).finally(()=>{
      refreshing = false;
      if (!destroyed) onProgress({distance:0,ready:false,refreshing:false});
    });
  };
  element.addEventListener('touchstart',start,{passive:true});
  element.addEventListener('touchmove',move,{passive:true});
  element.addEventListener('touchend',end,{passive:true});
  element.addEventListener('touchcancel',reset,{passive:true});
  return () => {
    destroyed = true; gesture = null;
    element.removeEventListener('touchstart',start);
    element.removeEventListener('touchmove',move);
    element.removeEventListener('touchend',end);
    element.removeEventListener('touchcancel',reset);
  };
}
