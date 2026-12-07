/** Expanded music genres, regional styles, non-invasive country resolution, and genre-intent matching. */

export const GENRES = [
  // Core
  { id: 'alternative', label: 'Alternative & Indie', group: 'core', aliases: ['Alternative & Indie', 'Alternative', 'Indie & Alternative', 'Indie and alternative', 'Indie'], keywords: ['alternative', 'indie', 'shoegaze', 'post-punk', 'alt-rock', 'britpop'], searchQuery: 'indie alternative music' },
  { id: 'pop', label: 'Pop', group: 'core', aliases: ['Pop', 'Pop music'], keywords: ['synth-pop', 'dance-pop', 'electropop', 'pop'], searchQuery: 'pop hits music' },
  { id: 'rock', label: 'Rock', group: 'core', aliases: ['Rock', 'Rock music', 'Classic rock', 'Hard rock'], keywords: ['classic rock', 'hard rock', 'punk rock', 'grunge', 'rock'], searchQuery: 'rock music' },
  { id: 'jazz', label: 'Jazz', group: 'core', aliases: ['Jazz', 'Jazz music', 'Smooth jazz'], keywords: ['jazz', 'bebop', 'swing', 'saxophone', 'miles davis', 'john coltrane'], searchQuery: 'jazz music' },
  { id: 'electronic', label: 'Electronic & Dance', group: 'core', aliases: ['Dance & Electronic', 'Electronic', 'Dance and electronic', 'Electronic & Dance', 'EDM', 'House', 'Techno'], keywords: ['electronic', 'edm', 'house', 'techno', 'trance', 'drum and bass', 'synthwave', 'dubstep'], searchQuery: 'electronic dance music' },
  { id: 'classical', label: 'Classical', group: 'core', aliases: ['Classical', 'Classical music', 'Orchestral'], keywords: ['classical', 'symphony', 'sonata', 'concerto', 'chopin', 'mozart', 'beethoven', 'bach', 'orchestral'], searchQuery: 'classical music' },
  { id: 'hip-hop', label: 'Hip-Hop & Rap', group: 'core', aliases: ['Hip-Hop', 'Hip-Hop & Rap', 'Hip Hop', 'Rap', 'Trap'], keywords: ['hip-hop', 'hip hop', 'rap', 'trap', 'boom bap'], searchQuery: 'hip hop rap music' },
  { id: 'rnb', label: 'R&B & Soul', group: 'core', aliases: ['R&B & Soul', 'R&B', 'R&B / soul', 'R&B and soul', 'Soul', 'Neo soul'], keywords: ['r&b', 'rnb', 'neo soul', 'soul', 'motown'], searchQuery: 'rnb soul music' },
  { id: 'acoustic', label: 'Acoustic & Folk', group: 'core', aliases: ['Acoustic', 'Folk and acoustic', 'Folk & acoustic', 'Acoustic & Folk', 'Folk'], keywords: ['acoustic', 'folk', 'singer-songwriter', 'unplugged'], searchQuery: 'acoustic folk music' },
  { id: 'ambient', label: 'Ambient', group: 'core', aliases: ['Ambient', 'Ambient music', 'Chillout', 'Lo-fi', 'Lofi'], keywords: ['ambient', 'soundscape', 'chillout', 'lofi', 'lo-fi'], searchQuery: 'ambient chill music' },
  { id: 'instrumental', label: 'Instrumental', group: 'core', aliases: ['Instrumental', 'Instrumental music'], keywords: ['instrumental', 'piano solo', 'guitar instrumental', 'post-rock'], searchQuery: 'instrumental music' },
  { id: 'metal', label: 'Metal', group: 'core', aliases: ['Metal', 'Heavy metal', 'Metal music'], keywords: ['heavy metal', 'thrash metal', 'metalcore', 'death metal', 'power metal', 'metal'], searchQuery: 'heavy metal rock music' },
  { id: 'blues', label: 'Blues', group: 'core', aliases: ['Blues', 'Blues music', 'Blues rock'], keywords: ['blues', 'delta blues', 'blues rock', 'bb king'], searchQuery: 'blues music' },
  { id: 'country', label: 'Country & Americana', group: 'core', aliases: ['Country and Americana', 'Country & Americana', 'Country', 'Americana', 'Country music'], keywords: ['country', 'americana', 'bluegrass', 'outlaw country'], searchQuery: 'country americana music', countries: ['US', 'CA', 'AU'] },

  // International
  { id: 'k-pop', label: 'K-Pop', group: 'international', aliases: ['K-Pop', 'Kpop', 'Korean pop', 'K Pop'], keywords: ['k-pop', 'kpop', 'korean pop', 'bts', 'blackpink', 'twice', 'stray kids', 'newjeans', 'aespa', 'seventeen', 'exo', 'le sserafim', 'ive', 'itzy'], searchQuery: 'k-pop korean pop music', countries: ['KR'], homeInternational: true },
  { id: 'j-pop', label: 'J-Pop', group: 'international', aliases: ['J-Pop', 'Jpop', 'Japanese pop', 'J Pop', 'City pop', 'J-Rock'], keywords: ['j-pop', 'jpop', 'japanese pop', 'city pop', 'j-rock', 'yoasobi', 'ado', 'kenshi yonezu', 'hikaru utada', 'fujii kaze', 'aimyon', 'king gnu'], searchQuery: 'j-pop japanese music', countries: ['JP'], homeInternational: true },
  { id: 'latin', label: 'Latin', group: 'international', aliases: ['Latin', 'Latin music', 'Musica latina', 'Música latina'], keywords: ['latin', 'salsa', 'bachata', 'latin pop', 'merengue'], searchQuery: 'latin music', countries: ['MX', 'AR', 'CO', 'ES', 'CL', 'PE'], homeInternational: true },
  { id: 'reggae', label: 'Reggae & Caribbean', group: 'international', aliases: ['Reggae and caribbean', 'Reggae & Caribbean', 'Reggae', 'Dancehall', 'Dub'], keywords: ['reggae', 'dancehall', 'ska', 'roots reggae', 'dub'], searchQuery: 'reggae caribbean music', countries: ['JM'], homeInternational: true },
  { id: 'african', label: 'African', group: 'international', aliases: ['African', 'Afrobeats', 'Afropop', 'African music'], keywords: ['afrobeats', 'afropop', 'african', 'afroswing', 'burna boy', 'wizkid', 'tems', 'rema'], searchQuery: 'afrobeats african music', countries: ['NG', 'GH', 'ZA', 'KE'] },
  { id: 'arabic', label: 'Arabic', group: 'international', aliases: ['Arabic', 'Arabic music', 'Arab pop'], keywords: ['arabic', 'arab pop', 'khaleeji', 'tarab', 'amr diab', 'fairouz'], searchQuery: 'arabic music', countries: ['SA', 'AE', 'EG', 'MA', 'LB', 'JO'] },
  { id: 'indian', label: 'Bollywood & Indian', group: 'international', aliases: ['Bollywood & Indian', 'Bollywood and Indian', 'Indian', 'Bollywood', 'Desi pop', 'Punjabi'], keywords: ['bollywood', 'punjabi', 'hindi music', 'desi pop', 'arijit singh'], searchQuery: 'bollywood indian music', countries: ['IN'] },
  { id: 'gospel', label: 'Christian & Gospel', group: 'international', aliases: ['Christian & gospel', 'Christian & Gospel', 'Gospel', 'Worship', 'Música gospel'], keywords: ['gospel', 'worship', 'christian music', 'louvor'], searchQuery: 'gospel christian music' },
  { id: 'decades', label: 'Decades', group: 'international', aliases: ['Decades', 'Oldies', 'Classic hits'], keywords: ['80s hits', '90s hits', '70s hits', 'oldies', 'classic hits'], searchQuery: 'classic hits decades music' },
  { id: 'soundtracks', label: 'Soundtracks & Musicals', group: 'international', aliases: ['Soundtracks and musicals', 'Soundtracks & Musicals', 'Soundtracks', 'Film score', 'Anime OST'], keywords: ['soundtrack', 'film score', 'musical', 'broadway'], searchQuery: 'movie soundtrack orchestral music' },
  { id: 'world', label: 'Around the world', group: 'international', aliases: ['Around the world', 'World', 'World Music', 'Global'], keywords: ['world music', 'global fusion'], searchQuery: 'world fusion global music' },

  // Regional
  { id: 'samba', label: 'Samba & pagode', group: 'regional', aliases: ['Samba & pagode', 'Samba e pagode', 'Samba', 'Pagode', 'Samba de raiz'], keywords: ['samba', 'pagode', 'partido alto', 'zeca pagodinho', 'cartola', 'beth carvalho', 'martinho da vila', 'jorge aragao', 'alcione', 'fundo de quintal', 'exaltasamba', 'sorriso maroto', 'pericles', 'dilsinho', 'ferrugem', 'menos e mais', 'diogo nogueira', 'arlindo cruz', 'adoniran barbosa'], searchQuery: 'samba pagode brazilian music', countries: ['BR'] },
  { id: 'mpb', label: 'MPB', group: 'regional', aliases: ['MPB', 'Musica popular brasileira', 'Música popular brasileira'], keywords: ['mpb', 'caetano veloso', 'gilberto gil', 'chico buarque', 'elis regina', 'djavan', 'milton nascimento', 'gal costa', 'maria bethania', 'marisa monte', 'seu jorge', 'tim maia', 'alceu valenca', 'nando reis'], searchQuery: 'MPB musica popular brasileira', countries: ['BR'] },
  { id: 'sertanejo', label: 'Sertanejo', group: 'regional', aliases: ['Sertanejo', 'Sertanejo universitario', 'Sertanejo raiz', 'Modão', 'Modao'], keywords: ['sertanejo', 'marilia mendonca', 'henrique e juliano', 'jorge e mateus', 'gusttavo lima', 'luan santana', 'ana castela', 'chitaozinho', 'zeze di camargo', 'maiara e maraisa'], searchQuery: 'sertanejo musica brasileira', countries: ['BR'] },
  { id: 'forro', label: 'Forró', group: 'regional', aliases: ['Forró', 'Forro', 'Piseiro', 'Xote', 'Baião', 'Baiao'], keywords: ['forro', 'piseiro', 'luiz gonzaga', 'dominguinhos', 'joao gomes', 'calcinha preta', 'falamansa', 'wesley safadao', 'ze vaqueiro'], searchQuery: 'forro piseiro musica brasileira', countries: ['BR'] },
  { id: 'brazilian-funk', label: 'Brazilian funk', group: 'regional', aliases: ['Brazilian funk', 'Funk brasileiro', 'Baile funk', 'Funk carioca', 'Funk paulista'], keywords: ['funk brasileiro', 'baile funk', 'funk carioca', 'funk paulista'], searchQuery: 'funk brasileiro hits', countries: ['BR'] },
  { id: 'bossa-nova', label: 'Bossa nova', group: 'regional', aliases: ['Bossa nova', 'Bossa'], keywords: ['bossa nova', 'tom jobim', 'joao gilberto', 'vinicius de moraes', 'astrud gilberto', 'toquinho'], searchQuery: 'bossa nova brazilian jazz', countries: ['BR'] },
  { id: 'axe', label: 'Axé', group: 'regional', aliases: ['Axé', 'Axe', 'Axé music'], keywords: ['axe music', 'ivete sangalo', 'claudia leitte', 'chiclete com banana', 'banda eva', 'daniela mercury', 'olodum'], searchQuery: 'axe music bahia brazil', countries: ['BR'] },
  { id: 'brazilian-pop', label: 'Brazilian pop', group: 'regional', aliases: ['Brazilian pop', 'Pop brasileiro', 'Pop nacional'], keywords: ['pop brasileiro', 'pop nacional', 'anitta', 'iza', 'luisa sonza', 'pabllo vittar', 'jao', 'lulu santos'], searchQuery: 'pop brasileiro music', countries: ['BR'] },
  { id: 'brazilian-rap', label: 'Brazilian rap & trap', group: 'regional', aliases: ['Brazilian rap & trap', 'Brazilian rap and trap', 'Rap brasileiro', 'Trap brasileiro', 'Hip hop brasileiro'], keywords: ['rap brasileiro', 'trap brasileiro', 'racionais', 'sabotage', 'emicida', 'criolo', 'djonga', 'matue', 'baco exu do blues'], searchQuery: 'rap trap brasileiro', countries: ['BR'] },
  { id: 'brazilian-rock', label: 'Brazilian rock', group: 'regional', aliases: ['Brazilian rock', 'Rock brasileiro', 'Rock nacional'], keywords: ['rock nacional', 'rock brasileiro', 'legiao urbana', 'cazuza', 'rita lee', 'titas', 'paralamas', 'charlie brown jr', 'skank', 'pitty', 'capital inicial'], searchQuery: 'rock nacional brasileiro', countries: ['BR'] },
  { id: 'regional-mexican', label: 'Regional Mexican', group: 'regional', aliases: ['Regional Mexican', 'Musica mexicana', 'Música mexicana', 'Mariachi', 'Corridos', 'Banda', 'Norteño'], keywords: ['regional mexican', 'mariachi', 'corridos', 'banda', 'peso pluma', 'christian nodal'], searchQuery: 'regional mexican music', countries: ['MX'] },
  { id: 'reggaeton', label: 'Reggaeton & Urbano', group: 'regional', aliases: ['Reggaeton & Urbano', 'Reggaeton', 'Urbano latino'], keywords: ['reggaeton', 'urbano latino', 'bad bunny', 'karol g', 'daddy yankee', 'feid'], searchQuery: 'reggaeton urbano music', countries: ['PR', 'CO', 'MX', 'ES', 'AR', 'CL'] },
  { id: 'cumbia', label: 'Cumbia', group: 'regional', aliases: ['Cumbia', 'Cumbia villera', 'Cumbia sonidera'], keywords: ['cumbia', 'los angeles azules'], searchQuery: 'cumbia music', countries: ['CO', 'AR', 'MX', 'PE'] },
  { id: 'tango', label: 'Tango', group: 'regional', aliases: ['Tango', 'Tango argentino'], keywords: ['tango', 'astor piazzolla', 'carlos gardel'], searchQuery: 'tango argentino music', countries: ['AR', 'UY'] },
  { id: 'flamenco', label: 'Flamenco', group: 'regional', aliases: ['Flamenco', 'Flamenco pop'], keywords: ['flamenco', 'paco de lucia', 'camaron', 'rosalia'], searchQuery: 'flamenco spanish music', countries: ['ES'] },
  { id: 'amapiano', label: 'Amapiano', group: 'regional', aliases: ['Amapiano'], keywords: ['amapiano', 'kabza de small', 'tyla'], searchQuery: 'amapiano south african music', countries: ['ZA', 'NG', 'GH'] },
  { id: 'uk-rap', label: 'UK Rap & Grime', group: 'regional', aliases: ['UK Rap & Grime', 'UK Rap', 'Grime', 'UK Drill'], keywords: ['grime', 'uk rap', 'uk drill', 'stormzy', 'skepta', 'central cee'], searchQuery: 'uk rap grime music', countries: ['GB', 'IE'] },
  { id: 'french-pop', label: 'French Pop & Chanson', group: 'regional', aliases: ['French Pop & Chanson', 'French pop', 'Variete francaise', 'Chanson'], keywords: ['french pop', 'chanson', 'stromae', 'angele', 'indila', 'aya nakamura'], searchQuery: 'french pop chanson music', countries: ['FR'] },
  { id: 'fado', label: 'Fado', group: 'regional', aliases: ['Fado', 'Fado português', 'Fado portugues'], keywords: ['fado', 'amalia rodrigues', 'mariza', 'carminho'], searchQuery: 'fado portuguese music', countries: ['PT'] }
];

export const MUSIC_GENRES = GENRES.map(g => [g.id, g.label]);

const BY_ID = new Map(GENRES.map(g => [g.id, g]));

export const REGION_OPTIONS = [
  ['auto', 'Automatic'],
  ['off', 'Off'],
  ['BR', 'Brazil'],
  ['US', 'United States'],
  ['GB', 'United Kingdom'],
  ['JP', 'Japan'],
  ['KR', 'South Korea'],
  ['PT', 'Portugal'],
  ['MX', 'Mexico'],
  ['AR', 'Argentina'],
  ['CO', 'Colombia'],
  ['ES', 'Spain'],
  ['FR', 'France'],
  ['DE', 'Germany'],
  ['NG', 'Nigeria'],
  ['ZA', 'South Africa'],
  ['IN', 'India'],
  ['SA', 'Saudi Arabia'],
  ['EG', 'Egypt']
];

const TIMEZONE_COUNTRIES = {
  'America/Sao_Paulo': 'BR', 'America/Fortaleza': 'BR', 'America/Recife': 'BR',
  'America/Bahia': 'BR', 'America/Belem': 'BR', 'America/Manaus': 'BR',
  'America/Cuiaba': 'BR', 'America/Porto_Velho': 'BR', 'America/Boa_Vista': 'BR',
  'America/Campo_Grande': 'BR', 'America/Rio_Branco': 'BR', 'America/Maceio': 'BR',
  'America/Araguaina': 'BR', 'America/Santarem': 'BR', 'America/Noronha': 'BR',
  'America/New_York': 'US', 'America/Chicago': 'US', 'America/Denver': 'US',
  'America/Los_Angeles': 'US', 'America/Phoenix': 'US', 'America/Anchorage': 'US',
  'Pacific/Honolulu': 'US', 'America/Detroit': 'US',
  'America/Toronto': 'CA', 'America/Vancouver': 'CA', 'America/Montreal': 'CA',
  'Europe/London': 'GB', 'Europe/Dublin': 'IE', 'Europe/Lisbon': 'PT',
  'Atlantic/Madeira': 'PT', 'Atlantic/Azores': 'PT',
  'Asia/Tokyo': 'JP', 'Asia/Seoul': 'KR',
  'America/Mexico_City': 'MX', 'America/Monterrey': 'MX', 'America/Tijuana': 'MX',
  'America/Argentina/Buenos_Aires': 'AR', 'America/Buenos_Aires': 'AR',
  'America/Bogota': 'CO', 'America/Santiago': 'CL', 'America/Lima': 'PE',
  'America/Montevideo': 'UY', 'America/Puerto_Rico': 'PR', 'America/Jamaica': 'JM',
  'Europe/Madrid': 'ES', 'Europe/Paris': 'FR', 'Europe/Berlin': 'DE',
  'Africa/Lagos': 'NG', 'Africa/Accra': 'GH', 'Africa/Johannesburg': 'ZA',
  'Africa/Nairobi': 'KE', 'Africa/Cairo': 'EG', 'Africa/Casablanca': 'MA',
  'Asia/Kolkata': 'IN', 'Asia/Calcutta': 'IN', 'Asia/Riyadh': 'SA',
  'Asia/Dubai': 'AE', 'Asia/Beirut': 'LB', 'Asia/Amman': 'JO', 'Australia/Sydney': 'AU'
};

export function normalizeGenreText(value) {
  return String(value || '')
    .normalize('NFKD')
    .replace(/\p{M}/gu, '')
    .toLowerCase()
    .replace(/&/g, ' and ')
    .replace(/['’`]/g, '')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .trim();
}

export function genreById(id) {
  return BY_ID.get(id) || null;
}

export function normalizeRegionCode(value) {
  const raw = String(value || '').trim();
  if (!raw || raw.toLowerCase() === 'auto') return 'auto';
  if (raw.toLowerCase() === 'off') return 'off';
  const upper = raw.toUpperCase();
  return /^[A-Z]{2}$/.test(upper) ? upper : 'auto';
}

function countryFromLocale(tag) {
  const match = String(tag || '').match(/[-_]([A-Za-z]{2})(?:$|[-_])/);
  return match ? match[1].toUpperCase() : '';
}

/** Resolve region without GPS or location permissions: timezone, OS region tag, or locale subtag. */
export function resolveRegion(preference = 'auto', { systemRegion, systemLanguage, timeZone } = {}) {
  const normalized = normalizeRegionCode(preference);
  if (normalized === 'off') return '';
  if (normalized !== 'auto') return normalized;
  const tz = timeZone ?? (() => { try { return Intl.DateTimeFormat().resolvedOptions().timeZone; } catch { return ''; } })();
  if (tz && TIMEZONE_COUNTRIES[tz]) return TIMEZONE_COUNTRIES[tz];
  const explicitSystem = String(systemRegion || '').trim().toUpperCase();
  if (/^[A-Z]{2}$/.test(explicitSystem)) return explicitSystem;
  const fromSystem = countryFromLocale(systemRegion);
  if (fromSystem) return fromSystem;
  const lang = systemLanguage ?? (typeof navigator !== 'undefined' ? navigator.language : '');
  const fromLang = countryFromLocale(lang);
  if (fromLang) return fromLang;
  if (/^pt(?:$|[-_])/i.test(String(lang || ''))) return 'BR';
  if (/^ja(?:$|[-_])/i.test(String(lang || ''))) return 'JP';
  if (/^ko(?:$|[-_])/i.test(String(lang || ''))) return 'KR';
  return '';
}

const KEYWORD_MATCHERS = new Map(GENRES.map(genre => {
  const terms = [...new Set([...genre.aliases, ...genre.keywords].map(normalizeGenreText).filter(t => t.length >= 2))];
  return [genre.id, terms];
}));

function textMatchesTerm(haystack, term) {
  return haystack === term || (` ${haystack} `).includes(` ${term} `);
}

/** Infer local on-device genre interest from Breeze search history, likes, and meaningful listening. */
export function genreAffinities(state) {
  const scores = new Map();
  if (!state || state.settings?.personalization === false) return scores;
  const add = (id, weight) => {
    if (!weight) return;
    scores.set(id, (scores.get(id) || 0) + weight);
  };

  for (const id of state.preferences?.music?.genres || []) {
    if (BY_ID.has(id)) add(id, 4);
  }

  const queries = Array.isArray(state.searchHistory?.music) ? state.searchHistory.music : [];
  queries.forEach((entry, index) => {
    const q = normalizeGenreText(entry);
    if (!q) return;
    const recency = Math.max(1.2, 4.5 - index * 0.35);
    const direct = detectGenreQuery(entry);
    if (direct) add(direct.id, recency * 2.2);
    for (const genre of GENRES) {
      if (direct?.id === genre.id) continue;
      for (const term of KEYWORD_MATCHERS.get(genre.id) || []) {
        if (textMatchesTerm(q, term)) { add(genre.id, recency * (term.includes(' ') ? 1.5 : 1.0)); break; }
      }
    }
  });

  const stats = state.listeningStats || {};
  const reactions = state.reactions || {};
  const seen = new Set();
  for (const track of [...(state.history || []), ...(state.knownTracks || [])]) {
    if (!track || track.kind !== 'music' || seen.has(track.id)) continue;
    seen.add(track.id);
    const reaction = reactions[track.id];
    const stat = stats[track.id];
    if (!reaction && !(stat?.seconds >= 45 || stat?.completions > 0 || stat?.plays > 0)) continue;
    const text = normalizeGenreText([track.title, track.artist, track.catalog?.album?.title].filter(Boolean).join(' '));
    if (!text) continue;
    const signal = reaction === 'dislike' ? -3 : (reaction === 'like' ? 2.5 : 0) + Math.min(2, (stat?.seconds || 0) / 180) + ((stat?.completions || 0) * 0.8) - ((stat?.skips || 0) * 0.6);
    if (Math.abs(signal) < 0.25) continue;
    for (const genre of GENRES) {
      for (const term of KEYWORD_MATCHERS.get(genre.id) || []) {
        if (term.length >= 3 && textMatchesTerm(text, term)) { add(genre.id, signal); break; }
      }
    }
  }

  for (const [id, score] of [...scores]) if (score <= 0.5) scores.delete(id);
  return new Map([...scores.entries()].sort((a, b) => b[1] - a[1]));
}

/** Curate Home Browse-genres pills combining pinned choices, learned interests, balanced regional genres, core, and international styles. */
export function visibleHomeGenres(state, region = '', limit = 22) {
  const picked = [];
  const added = new Set();
  const push = (genre, reason) => {
    if (!genre || added.has(genre.id) || picked.length >= limit) return;
    added.add(genre.id);
    picked.push({ id: genre.id, label: genre.label, group: genre.group, reason });
  };

  for (const id of state?.preferences?.music?.genres || []) push(BY_ID.get(id), 'selected');

  const affinities = genreAffinities(state);
  for (const [id] of affinities) push(BY_ID.get(id), 'interest');

  const iso = String(region || '').toUpperCase();
  if (/^[A-Z]{2}$/.test(iso)) {
    let regionalCount = 0;
    for (const genre of GENRES) {
      if (genre.countries?.includes(iso)) {
        push(genre, 'regional');
        if (++regionalCount >= 5) break;
      }
    }
  }

  for (const genre of GENRES) if (genre.homeInternational) push(genre, 'international');
  for (const genre of GENRES) if (genre.group === 'core') push(genre, 'core');
  for (const genre of GENRES) push(genre, genre.group);
  return picked;
}

export function groupedPreferenceGenres(region = '') {
  const iso = String(region || '').toUpperCase();
  const regional = /^[A-Z]{2}$/.test(iso) ? GENRES.filter(g => g.countries?.includes(iso)) : [];
  const regionalIds = new Set(regional.map(g => g.id));
  return {
    regional,
    international: GENRES.filter(g => g.group === 'international' && !regionalIds.has(g.id)),
    core: GENRES.filter(g => g.group === 'core' && !regionalIds.has(g.id)),
    otherRegional: GENRES.filter(g => g.group === 'regional' && !regionalIds.has(g.id))
  };
}

const INTENT_NOISE = new Set([
  'music', 'musics', 'song', 'songs', 'track', 'tracks', 'audio', 'playlist', 'playlists',
  'mix', 'radio', 'vibes', 'hits', 'best', 'top', 'style', 'genre', 'of', 'in', 'the',
  'musica', 'musicas', 'som', 'sons', 'faixa', 'faixas', 'estilo', 'genero', 'de', 'do', 'da', 'melhores'
]);

const ALIAS_MAP = new Map();
for (const genre of GENRES) {
  for (const variant of [genre.id, genre.label, ...(genre.aliases || [])]) {
    const key = normalizeGenreText(variant);
    if (key && !ALIAS_MAP.has(key)) ALIAS_MAP.set(key, genre);
  }
}

/** Match only queries whose clear intent is a genre (e.g. "samba", "samba music", "k-pop", not "Samba de Janeiro"). */
export function detectGenreQuery(query) {
  const clean = normalizeGenreText(query);
  if (!clean) return null;
  if (ALIAS_MAP.has(clean)) return ALIAS_MAP.get(clean);
  const words = clean.split(' ').filter(Boolean);
  if (!words.length || words.length > 5) return null;
  const meaningful = words.filter(w => !INTENT_NOISE.has(w));
  if (!meaningful.length) return null;
  if (meaningful.length === words.length) return null;
  return ALIAS_MAP.get(meaningful.join(' ')) || null;
}

/** Rank tracks retrieved for a genre search so literal genre-word titles don't bury real songs in the genre. */
export function rankGenreMusicTracks(tracks, genreId) {
  const genre = genreById(genreId);
  if (!genre || !Array.isArray(tracks) || tracks.length <= 1) return tracks || [];
  const aliasSet = new Set([genre.id, genre.label, ...(genre.aliases || [])].map(normalizeGenreText).filter(Boolean));
  return tracks
    .map((track, index) => {
      const normTitle = normalizeGenreText(track?.title);
      const isLiteralTitle = aliasSet.has(normTitle);
      const hasCatalog = track?.catalog?.evidence === 'art-track' || track?.catalog?.evidence === 'catalog-song';
      const score = (isLiteralTitle && !hasCatalog ? -60 : isLiteralTitle ? -20 : 0) + (hasCatalog ? 15 : 0);
      return { track, index, score };
    })
    .sort((a, b) => b.score - a.score || a.index - b.index)
    .map(item => item.track);
}
