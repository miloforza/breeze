// Portuguese when the link asks for it (?pt) or the browser prefers it.
const asked = new URLSearchParams(location.search);
const portuguese = asked.has('pt') || (!asked.has('en') && /^pt/i.test(navigator.language));
if (portuguese) document.documentElement.lang = 'pt-BR';

// Keep the chosen language while moving between pages.
for (const link of document.querySelectorAll('a[href^="/"]')) {
  if (asked.has('pt')) link.href += '?pt';
  if (asked.has('en')) link.href += '?en';
}

const copy = document.getElementById('copy');
copy?.addEventListener('click', async () => {
  const source = document.getElementById('source');
  try {
    await navigator.clipboard.writeText(source.textContent);
    copy.textContent = portuguese ? 'Copiado' : 'Copied';
  } catch {
    getSelection().selectAllChildren(source);
  }
});

// On an iPhone or iPad, go straight to the store app. The page stays behind it.
const open = document.getElementById('open');
const apple = /iPhone|iPad|iPod/.test(navigator.userAgent) ||
  (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
if (open && apple) setTimeout(() => { location.href = open.href; }, 400);
