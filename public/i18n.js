// The Portuguese table (~75 KB) loads only when Portuguese is the app language (0.6.70).
let portuguese = null;

export const LANGUAGE_OPTIONS = [
  ['system', 'System default'],
  ['en', 'English'],
  ['pt-BR', 'Português (Brasil)']
];

export function resolveLanguage(preference, systemLanguage) {
  if (preference === 'en' || preference === 'pt-BR') return preference;
  const primary = String(systemLanguage || '').toLowerCase().split(/[-_]/)[0];
  return primary === 'pt' ? 'pt-BR' : 'en';
}

let language = 'en';

/** Loads the translation table the given preference needs. Call before setLanguage. */
export async function loadLanguagePack(preference, systemLanguage) {
  if (resolveLanguage(preference, systemLanguage) === 'pt-BR' && !portuguese) portuguese = (await import('./pt-BR.js')).portuguese;
}

export function setLanguage(preference, systemLanguage) {
  const next = resolveLanguage(preference, systemLanguage);
  const changed = next !== language;
  language = next;
  return changed;
}

export function getLanguage() {
  return language;
}

export function t(message, values) {
  const translated = language === 'pt-BR' && portuguese && Object.hasOwn(portuguese, message)
    ? portuguese[message]
    : message;
  return values ? translated.replace(/\{(\w+)\}/g, (match, key) =>
    Object.hasOwn(values, key) ? String(values[key]) : match) : translated;
}

export function countLabel(count, singular, plural, values) {
  return t(count === 1 ? singular : plural, {...values, count});
}

export function localizeStatic(root = document) {
  for (const node of root.querySelectorAll('[data-i18n]')) {
    node.textContent = t(node.dataset.i18n);
  }
  for (const attribute of ['aria-label', 'title', 'placeholder', 'content']) {
    for (const node of root.querySelectorAll(`[data-i18n-${attribute}]`)) {
      node.setAttribute(attribute, t(node.getAttribute(`data-i18n-${attribute}`)));
    }
  }
}
