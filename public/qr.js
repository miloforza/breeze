// QR codes for Breeze Together invites and TV sign-in.
// The encoder (vendor/qrcode.js, ~56 KB) used to block every launch; since 0.6.70 it loads the first time a QR is shown.
let loading = null;

export function loadQrEncoder() {
  if (typeof window.qrcode === 'function') return Promise.resolve();
  if (!loading) {
    loading = new Promise((resolve, reject) => {
      const script = document.createElement('script');
      script.src = '/vendor/qrcode.js';
      script.onload = () => resolve();
      script.onerror = () => { loading = null; script.remove(); reject(new Error('The QR encoder could not load.')); };
      document.head.appendChild(script);
    });
  }
  return loading;
}

function qrSvg(uri, margin) {
  if (!uri || typeof window.qrcode !== 'function') return '';
  const qr = window.qrcode(0, 'M');
  qr.addData(uri);
  qr.make();
  return qr.createSvgTag({ cellSize: 4, margin, scalable: true });
}

/** Puts the QR for `uri` into `element`, showing `fallback` until the encoder is ready. */
export function fillQr(element, uri, { margin = 12, fallback = '' } = {}) {
  if (!element) return;
  const ready = qrSvg(uri, margin);
  element.dataset.qrUri = uri || '';
  element.innerHTML = ready || fallback;
  if (ready || !uri) return;
  loadQrEncoder().then(() => {
    if (element.isConnected && element.dataset.qrUri === uri) element.innerHTML = qrSvg(uri, margin) || fallback;
  }).catch(() => {});
}
