// Offline AutoEq headphone & IEM presets (10 ISO bands: 31, 62, 125, 250, 500, 1k, 2k, 4k, 8k, 16k Hz, clamped -12..+12 dB).
export const AUTOEQ_PRESETS = Object.freeze([
  Object.freeze({ id: 'apple-airpods-pro-2', brand: 'Apple', model: 'AirPods Pro 2', type: 'TWS', bands: Object.freeze([2, 1, -1, -2, 0, 1, 2, 1, -1, 1]) }),
  Object.freeze({ id: 'apple-airpods-max', brand: 'Apple', model: 'AirPods Max', type: 'Over-ear', bands: Object.freeze([1, 0, -2, -1, 1, 2, 4, 2, -2, 0]) }),
  Object.freeze({ id: 'sony-wh-1000xm4', brand: 'Sony', model: 'WH-1000XM4', type: 'Over-ear', bands: Object.freeze([-4, -5, -4, -2, 1, 2, 4, 3, 2, 3]) }),
  Object.freeze({ id: 'sony-wh-1000xm5', brand: 'Sony', model: 'WH-1000XM5', type: 'Over-ear', bands: Object.freeze([-3, -4, -3, -1, 1, 2, 4, 4, 2, 2]) }),
  Object.freeze({ id: 'sony-wf-1000xm4', brand: 'Sony', model: 'WF-1000XM4', type: 'TWS', bands: Object.freeze([-2, -3, -2, 0, 1, 2, 4, 5, 3, 2]) }),
  Object.freeze({ id: 'sony-wf-1000xm5', brand: 'Sony', model: 'WF-1000XM5', type: 'TWS', bands: Object.freeze([-2, -2, -1, 0, 1, 2, 3, 3, 2, 2]) }),
  Object.freeze({ id: 'sony-mdr-7506', brand: 'Sony', model: 'MDR-7506', type: 'Over-ear', bands: Object.freeze([3, 2, 0, -1, 0, 1, -1, -4, -3, 1]) }),
  Object.freeze({ id: 'sennheiser-hd-600', brand: 'Sennheiser', model: 'HD 600', type: 'Over-ear', bands: Object.freeze([5, 4, 1, -1, 0, 0, -1, 0, 1, 2]) }),
  Object.freeze({ id: 'sennheiser-hd-650', brand: 'Sennheiser', model: 'HD 650', type: 'Over-ear', bands: Object.freeze([5, 4, 1, -2, -1, 0, 1, 2, 2, 3]) }),
  Object.freeze({ id: 'sennheiser-hd-560s', brand: 'Sennheiser', model: 'HD 560S', type: 'Over-ear', bands: Object.freeze([4, 2, 0, 0, 0, 0, -1, -2, 1, 2]) }),
  Object.freeze({ id: 'sennheiser-momentum-4', brand: 'Sennheiser', model: 'Momentum 4', type: 'Over-ear', bands: Object.freeze([-3, -4, -2, 0, 1, 2, 2, 1, -1, 1]) }),
  Object.freeze({ id: 'sennheiser-ie-200', brand: 'Sennheiser', model: 'IE 200', type: 'IEM', bands: Object.freeze([2, 1, 0, 1, 1, 0, -1, 1, -2, 0]) }),
  Object.freeze({ id: 'bose-qc35-ii', brand: 'Bose', model: 'QuietComfort 35 II', type: 'Over-ear', bands: Object.freeze([-2, -2, -1, -1, 1, 2, 2, 1, -1, 1]) }),
  Object.freeze({ id: 'bose-qc45', brand: 'Bose', model: 'QuietComfort 45', type: 'Over-ear', bands: Object.freeze([-1, -2, -1, 0, 1, 2, 1, -2, -3, 1]) }),
  Object.freeze({ id: 'bose-qc-ultra', brand: 'Bose', model: 'QuietComfort Ultra', type: 'Over-ear', bands: Object.freeze([-3, -3, -2, 0, 1, 2, 2, 1, 0, 1]) }),
  Object.freeze({ id: 'samsung-galaxy-buds2-pro', brand: 'Samsung', model: 'Galaxy Buds2 Pro', type: 'TWS', bands: Object.freeze([1, 0, -1, 0, 0, 0, -1, -2, -2, 0]) }),
  Object.freeze({ id: 'samsung-galaxy-buds3-pro', brand: 'Samsung', model: 'Galaxy Buds3 Pro', type: 'TWS', bands: Object.freeze([0, -1, -1, 0, 1, 1, 0, -1, -1, 1]) }),
  Object.freeze({ id: 'audio-technica-ath-m50x', brand: 'Audio-Technica', model: 'ATH-M50x', type: 'Over-ear', bands: Object.freeze([1, -2, -2, 1, 1, 0, -1, 1, -1, 1]) }),
  Object.freeze({ id: 'beyerdynamic-dt-770-pro', brand: 'Beyerdynamic', model: 'DT 770 Pro (80 Ohm)', type: 'Over-ear', bands: Object.freeze([2, 0, -1, 2, 1, 0, 1, -2, -4, 0]) }),
  Object.freeze({ id: 'beyerdynamic-dt-990-pro', brand: 'Beyerdynamic', model: 'DT 990 Pro (250 Ohm)', type: 'Over-ear', bands: Object.freeze([5, 3, -1, -1, 1, 1, 1, -2, -5, -1]) }),
  Object.freeze({ id: 'jbl-tune-510bt', brand: 'JBL', model: 'Tune 510BT', type: 'On-ear', bands: Object.freeze([-3, -4, -3, -1, 1, 2, 3, 2, 1, 2]) }),
  Object.freeze({ id: 'jbl-tune-720bt', brand: 'JBL', model: 'Tune 720BT', type: 'Over-ear', bands: Object.freeze([-2, -2, -1, 0, 1, 1, 1, 0, -1, 1]) }),
  Object.freeze({ id: 'jbl-live-660nc', brand: 'JBL', model: 'Live 660NC', type: 'Over-ear', bands: Object.freeze([-2, -3, -2, 0, 1, 2, 2, 1, 0, 1]) }),
  Object.freeze({ id: 'jbl-wave-buds', brand: 'JBL', model: 'Wave Buds', type: 'TWS', bands: Object.freeze([-2, -3, -2, -1, 1, 2, 3, 2, 1, 2]) }),
  Object.freeze({ id: 'anker-soundcore-q30', brand: 'Anker', model: 'Soundcore Life Q30', type: 'Over-ear', bands: Object.freeze([-4, -5, -4, -2, 1, 2, 3, 2, -1, 1]) }),
  Object.freeze({ id: 'anker-soundcore-space-q45', brand: 'Anker', model: 'Soundcore Space Q45', type: 'Over-ear', bands: Object.freeze([-2, -3, -2, 0, 1, 2, 2, 0, -2, 1]) }),
  Object.freeze({ id: 'anker-liberty-4-nc', brand: 'Anker', model: 'Soundcore Liberty 4 NC', type: 'TWS', bands: Object.freeze([-3, -4, -2, 0, 1, 2, 2, -1, -2, 0]) }),
  Object.freeze({ id: 'xiaomi-redmi-buds-5-pro', brand: 'Xiaomi', model: 'Redmi Buds 5 Pro', type: 'TWS', bands: Object.freeze([-2, -3, -2, 0, 1, 2, 1, -1, -2, 1]) }),
  Object.freeze({ id: 'beats-solo3', brand: 'Beats', model: 'Solo3 Wireless', type: 'On-ear', bands: Object.freeze([-2, -3, -4, -2, 1, 2, 4, 3, 2, 3]) }),
  Object.freeze({ id: 'beats-studio-pro', brand: 'Beats', model: 'Studio Pro', type: 'Over-ear', bands: Object.freeze([0, -1, -1, 0, 1, 2, 2, 1, 0, 1]) }),
  Object.freeze({ id: 'koss-porta-pro', brand: 'Koss', model: 'Porta Pro', type: 'On-ear', bands: Object.freeze([4, 1, -3, -2, 0, 1, 2, 3, 3, 4]) }),
  Object.freeze({ id: 'koss-ksc75', brand: 'Koss', model: 'KSC75', type: 'On-ear', bands: Object.freeze([6, 4, 1, -1, 0, 0, -1, -1, 0, 2]) }),
  Object.freeze({ id: 'moondrop-chu-2', brand: 'Moondrop', model: 'Chu II', type: 'IEM', bands: Object.freeze([1, 0, 0, 1, 0, 0, -1, -1, -1, 1]) }),
  Object.freeze({ id: 'moondrop-aria', brand: 'Moondrop', model: 'Aria', type: 'IEM', bands: Object.freeze([1, 0, 0, 1, 0, 0, -1, 0, 1, 2]) }),
  Object.freeze({ id: 'truthear-hexa', brand: 'Truthear', model: 'Hexa', type: 'IEM', bands: Object.freeze([3, 2, 1, 0, 0, 0, -1, 0, -1, 1]) }),
  Object.freeze({ id: 'truthear-zero-red', brand: 'Truthear', model: 'x Crinacle Zero:Red', type: 'IEM', bands: Object.freeze([2, 1, 0, 0, 0, 0, -1, 0, 1, 1]) }),
  Object.freeze({ id: '7hz-salnotes-zero', brand: '7Hz', model: 'Salnotes Zero', type: 'IEM', bands: Object.freeze([2, 1, 0, 1, 0, 0, -1, -1, 0, 1]) }),
  Object.freeze({ id: 'philips-shp9500', brand: 'Philips', model: 'SHP9500', type: 'Over-ear', bands: Object.freeze([5, 4, 2, 0, 0, 0, 0, -2, -2, 1]) }),
  Object.freeze({ id: 'hyperx-cloud-ii', brand: 'HyperX', model: 'Cloud II', type: 'Over-ear', bands: Object.freeze([2, 1, 0, 1, 1, 0, 1, -2, -3, 1]) }),
  Object.freeze({ id: 'marshall-major-iv', brand: 'Marshall', model: 'Major IV', type: 'On-ear', bands: Object.freeze([-2, -3, -2, -1, 1, 2, 2, 0, 1, 2]) })
]);

const BY_ID = new Map(AUTOEQ_PRESETS.map(p => [p.id, p]));

const fold = text => String(text || '')
  .normalize('NFKD')
  .replace(/[\u0300-\u036f]/g, '')
  .toLowerCase()
  .replace(/[^a-z0-9]+/g, ' ')
  .trim();

export function findAutoEqPreset(idOrKey) {
  const raw = String(idOrKey || '').trim();
  const id = raw.startsWith('autoeq:') ? raw.slice(7) : raw;
  return BY_ID.get(id) || null;
}

export function searchAutoEqPresets(query, limit = 12) {
  const cap = Math.max(1, Math.min(AUTOEQ_PRESETS.length, Number(limit) || 12));
  const tokens = fold(query).split(' ').filter(Boolean);
  if (!tokens.length) return AUTOEQ_PRESETS.slice(0, cap);
  const matches = [];
  for (const preset of AUTOEQ_PRESETS) {
    const haystack = fold(`${preset.brand} ${preset.model} ${preset.type}`);
    if (tokens.every(token => haystack.includes(token))) {
      matches.push(preset);
      if (matches.length >= cap) break;
    }
  }
  return matches;
}
