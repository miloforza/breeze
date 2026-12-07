import {safeCatalog,safeThumbnail,safeYoutubePodcastMetadata} from './catalog-schema.js';
import {safePodcastTrack,safeSubscription,FEED_LIMITS} from './media-model.js';
import {normalizeAccent} from './artwork-tint.js';
import {findAutoEqPreset} from './autoeq-presets.js';
export {safeCatalog} from './catalog-schema.js';
export const STATE_VERSION = 1;
export const TIMER_PRESETS = [10, 15, 20, 30, 45, 60, 120];
export const QUALITIES = {low:{name:'Low',cap:64},medium:{name:'Medium',cap:96},high:{name:'High',cap:160},ultra:{name:'Ultra',cap:Infinity}};
export const PODCAST_SPEEDS = Object.freeze([0.75, 1, 1.25, 1.5, 1.75, 2]);
export const CROSSFADE_OPTIONS = Object.freeze([0, 2, 4, 6]);
export function normalizeCrossfadeSeconds(value) {
  const num = Number(value);
  if (!Number.isFinite(num) || num <= 0) return 0;
  let best = 2, bestDiff = Infinity;
  for (const candidate of [2, 4, 6]) {
    const diff = Math.abs(num - candidate);
    if (diff < bestDiff) { bestDiff = diff; best = candidate; }
  }
  return best;
}
export const LEGACY_EQUALIZER_BANDS = Object.freeze([60, 230, 910, 3600, 14000]);
export const EQUALIZER_BANDS = Object.freeze([31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]);
export const EQUALIZER_BAND_LABELS = Object.freeze(['31 Hz', '62 Hz', '125 Hz', '250 Hz', '500 Hz', '1 kHz', '2 kHz', '4 kHz', '8 kHz', '16 kHz']);
export const EQUALIZER_PRESETS = Object.freeze({
  flat: Object.freeze([0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
  bass: Object.freeze([6, 6, 5, 3, 1, 0, 0, 0, 1, 1]),
  'deep-bass': Object.freeze([8, 7, 5, 2, 0, -1, 0, 1, 2, 2]),
  'bass-reducer': Object.freeze([-6, -5, -4, -2, 0, 0, 1, 1, 0, 0]),
  vocal: Object.freeze([-2, -2, -1, 0, 2, 4, 5, 4, 2, 1]),
  acoustic: Object.freeze([3, 3, 2, 2, 1, 1, 2, 3, 4, 4]),
  pop: Object.freeze([-1, 1, 3, 4, 3, 1, -1, 1, 2, 3]),
  rock: Object.freeze([5, 5, 3, 1, -1, -1, 1, 3, 5, 5]),
  electronic: Object.freeze([6, 6, 4, 2, 0, 0, 1, 2, 4, 5]),
  'hip-hop': Object.freeze([6, 5, 3, 1, -1, 0, 2, 1, 3, 4]),
  rnb: Object.freeze([4, 6, 4, 1, -1, 1, 2, 2, 3, 4]),
  jazz: Object.freeze([3, 2, 1, 2, -1, -1, 0, 2, 3, 4]),
  classical: Object.freeze([4, 3, 2, 1, -1, -1, 0, 2, 4, 5]),
  metal: Object.freeze([5, 4, 2, -2, -3, 0, 3, 5, 4, 3]),
  latin: Object.freeze([4, 3, 1, 0, -1, 1, 2, 3, 4, 3]),
  lounge: Object.freeze([-2, -1, 1, 2, 3, 2, 0, -1, 1, 2]),
  treble: Object.freeze([0, 0, 0, 0, 0, 1, 3, 5, 6, 6]),
  'late-night': Object.freeze([4, 3, 2, 1, 0, 0, 1, 2, 3, 2]),
  spoken: Object.freeze([-4, -3, -1, 1, 4, 5, 4, 2, -1, -2])
});
const LEGACY_EQUALIZER_PRESETS = Object.freeze({
  flat: [0, 0, 0, 0, 0],
  bass: [6, 4, 0, 0, 1],
  vocal: [-2, 0, 4, 5, 2],
  acoustic: [3, 2, 1, 3, 4],
  rock: [5, 2, -1, 3, 5],
  electronic: [6, 3, 0, 2, 5]
});
export const EQUALIZER_PRESET_LABELS = Object.freeze([
  ['flat', 'Flat'],
  ['bass', 'Bass boost'],
  ['deep-bass', 'Deep bass'],
  ['bass-reducer', 'Bass reducer'],
  ['vocal', 'Vocal'],
  ['acoustic', 'Acoustic'],
  ['pop', 'Pop'],
  ['rock', 'Rock'],
  ['electronic', 'Electronic'],
  ['hip-hop', 'Hip-Hop'],
  ['rnb', 'R&B'],
  ['jazz', 'Jazz'],
  ['classical', 'Classical'],
  ['metal', 'Metal'],
  ['latin', 'Latin'],
  ['lounge', 'Lounge / Chill'],
  ['treble', 'Treble boost'],
  ['late-night', 'Late night'],
  ['spoken', 'Spoken / Podcast'],
  ['custom', 'Custom']
]);
export const OPENING_ANIMATION_OPTIONS = Object.freeze(['wave', 'morph', 'bloom', 'cinema', 'random', 'off']);
export function normalizeOpeningAnimation(value) {
  const clean = typeof value === 'string' ? value.trim().toLowerCase() : '';
  return OPENING_ANIMATION_OPTIONS.includes(clean) ? clean : 'wave';
}
export function normalizePodcastSpeed(value) {
  const num = Number(value);
  if (!Number.isFinite(num) || num <= 0) return 1;
  let best = 1, bestDiff = Infinity;
  for (const candidate of PODCAST_SPEEDS) {
    const diff = Math.abs(num - candidate);
    if (diff < bestDiff) { bestDiff = diff; best = candidate; }
  }
  return best;
}
export function formatPlaybackSpeed(value) {
  const speed = normalizePodcastSpeed(value);
  return Number.isInteger(speed * 10) ? `${speed.toFixed(1)}x` : `${speed.toFixed(2)}x`;
}
const clampEqDb = value => {
  const n = Math.round(Number(value));
  return Number.isFinite(n) ? Math.max(-12, Math.min(12, n)) : 0;
};
export function migrateLegacyEqualizerBands(fiveBands) {
  const src = LEGACY_EQUALIZER_BANDS.map((_, i) => clampEqDb(Array.isArray(fiveBands) ? fiveBands[i] : 0));
  return EQUALIZER_BANDS.map(targetHz => {
    if (targetHz <= LEGACY_EQUALIZER_BANDS[0]) return src[0];
    const last = LEGACY_EQUALIZER_BANDS.length - 1;
    if (targetHz >= LEGACY_EQUALIZER_BANDS[last]) return src[last];
    const logTarget = Math.log(targetHz);
    for (let i = 0; i < last; i++) {
      const low = LEGACY_EQUALIZER_BANDS[i], high = LEGACY_EQUALIZER_BANDS[i + 1];
      if (targetHz <= high) {
        const logLow = Math.log(low), logHigh = Math.log(high);
        const fraction = (logTarget - logLow) / Math.max(1e-6, logHigh - logLow);
        return clampEqDb(src[i] + (src[i + 1] - src[i]) * fraction);
      }
    }
    return src[last];
  });
}
export function normalizeEqualizer(input) {
  const raw = input && typeof input === 'object' && !Array.isArray(input) ? input : {};
  const enabled = !!raw.enabled;
  const rawPreset = typeof raw.preset === 'string' ? raw.preset.trim() : '';
  const autoEq = rawPreset.startsWith('autoeq:') ? findAutoEqPreset(rawPreset) : null;
  const presetKey = Object.hasOwn(EQUALIZER_PRESETS, rawPreset) || rawPreset === 'custom'
    ? rawPreset
    : autoEq ? `autoeq:${autoEq.id}` : 'flat';
  const rawBands = Array.isArray(raw.bands) ? raw.bands : null;
  let bands;
  if (rawBands && rawBands.length >= EQUALIZER_BANDS.length) {
    bands = EQUALIZER_BANDS.map((_, i) => clampEqDb(rawBands[i]));
  } else if (rawBands && rawBands.length === LEGACY_EQUALIZER_BANDS.length) {
    const legacy = rawBands.map(clampEqDb);
    if (Object.hasOwn(LEGACY_EQUALIZER_PRESETS, presetKey)
        && LEGACY_EQUALIZER_PRESETS[presetKey].every((v, i) => v === legacy[i])) {
      bands = [...EQUALIZER_PRESETS[presetKey]];
    } else {
      bands = migrateLegacyEqualizerBands(legacy);
    }
  } else if (autoEq) {
    bands = [...autoEq.bands];
  } else if (Object.hasOwn(EQUALIZER_PRESETS, presetKey)) {
    bands = [...EQUALIZER_PRESETS[presetKey]];
  } else {
    bands = new Array(EQUALIZER_BANDS.length).fill(0);
  }
  let preset;
  if (autoEq && autoEq.bands.every((v, i) => v === bands[i])) {
    preset = `autoeq:${autoEq.id}`;
  } else {
    const matched = Object.entries(EQUALIZER_PRESETS).find(([, vals]) => vals.every((v, i) => v === bands[i]))?.[0] || 'custom';
    preset = Object.hasOwn(EQUALIZER_PRESETS, presetKey) && matched === presetKey ? presetKey : matched;
  }
  return { enabled, preset, bands };
}
import {
  GENRES,
  MUSIC_GENRES,
  REGION_OPTIONS,
  genreAffinities,
  genreById,
  normalizeRegionCode,
  resolveRegion,
  visibleHomeGenres
} from './genres.js';

export {
  GENRES,
  MUSIC_GENRES,
  REGION_OPTIONS,
  genreAffinities,
  genreById,
  normalizeRegionCode,
  resolveRegion,
  visibleHomeGenres
};
export const PODCAST_TOPICS=[['science','Science'],['history','History'],['technology','Technology'],['comedy','Comedy'],['culture','Arts & culture'],['interviews','Interviews'],['business','Business'],['mindfulness','Mindfulness'],['stories','Stories'],['education','Learning']];
export const RECITERS=[
 {id:'husary',name:'Mahmoud Khalil Al-Husary',query:'Mahmoud Khalil Al Husary'},
 {id:'minshawi',name:'Muhammad Siddiq Al-Minshawi',query:'Muhammad Siddiq Al Minshawi'},
 {id:'abdulbasit',name:'Abdul Basit Abdus Samad',query:'Abdul Basit Abdus Samad'},
 {id:'alafasy',name:'Mishary Rashid Alafasy',query:'Mishary Rashid Alafasy'},
 {id:'sudais',name:'Abdur-Rahman As-Sudais',query:'Abdur Rahman Sudais'},
 {id:'shuraim',name:'Saud Ash-Shuraim',query:'Saud Shuraim'},
 {id:'ghamdi',name:'Saad Al-Ghamdi',query:'Saad Al Ghamdi'},
 {id:'shatri',name:'Abu Bakr Al-Shatri',query:'Abu Bakr Al Shatri'},
 {id:'maher',name:'Maher Al-Muaiqly',query:'Maher Al Muaiqly'},
 {id:'dussary',name:'Yasser Ad-Dussary',query:'Yasser Al Dossari'}
];
const kinds=['music','podcasts','quran'];
export const DEFAULT_ENABLED_MODES=Object.freeze({music:true,podcasts:true,quran:false});
export function normalizeEnabledModes(input){
  const raw=input&&typeof input==='object'&&!Array.isArray(input)?input:{};
  const music=typeof raw.music==='boolean'?raw.music:DEFAULT_ENABLED_MODES.music;
  const podcasts=typeof raw.podcasts==='boolean'?raw.podcasts:DEFAULT_ENABLED_MODES.podcasts;
  const quran=typeof raw.quran==='boolean'?raw.quran:DEFAULT_ENABLED_MODES.quran;
  if(!music&&!podcasts&&!quran)return {music:true,podcasts:false,quran:false};
  return {music,podcasts,quran};
}
export function isModeEnabled(stateOrModes,mode){
  if(!kinds.includes(mode))return false;
  const modes=stateOrModes?.settings?.enabledModes||stateOrModes?.enabledModes||stateOrModes;
  return normalizeEnabledModes(modes)[mode]===true;
}
export function firstEnabledMode(stateOrModes){
  const modes=normalizeEnabledModes(stateOrModes?.settings?.enabledModes||stateOrModes?.enabledModes||stateOrModes);
  return kinds.find(kind=>modes[kind])||'music';
}
const finite=(value,fallback=0)=>Number.isFinite(Number(value))?Number(value):fallback;
const list=(value,max=20)=>Array.isArray(value)?[...new Set(value.filter(v=>typeof v==='string').map(v=>v.trim().slice(0,100)).filter(Boolean))].slice(0,max):[];
const cleanId=id=>typeof id==='string'&&/^[\w-]{1,80}$/.test(id)&&!['__proto__','constructor','prototype'].includes(id);
const textTokens=value=>String(value||'').toLocaleLowerCase().match(/[\p{L}\p{N}]+/gu)||[];
const normalized=value=>textTokens(value).join(' ');
// Match only named, known reciters. Uploader/channel names are not reciter identities.
const reciterAliases={
 husary:['husary','hussary','hosary','hussari','الحصري','حصري'],
 minshawi:['minshawi','minshawy','menshawy','menshawi','المنشاوي','منشاوي'],
 abdulbasit:['abdul basit','abdulbasit','abdel baset','abdelbaset','abd el basit','عبد الباسط','عبدالباسط'],
 alafasy:['alafasy','al afasy','al afasi','alafasi','العفاسي','عفاسي'],
 sudais:['sudais','sudays','soudais','السديس','سديس'],
 shuraim:['shuraim','shuraym','shuraem','الشريم','شريم'],
 ghamdi:['saad al ghamdi','saad ghamdi','sa ad al ghamdi','saad el ghamidi','saad al ghamidi','سعد الغامدي'],
 shatri:['shatri','shatry','الشاطري','شاطري'],
 maher:['muaiqly','muaiqli','mueaqly','muayqali','muayqili','maher al muaiqly','المعيقلي','معيقلي'],
 dussary:['dussary','dussari','dossary','dossari','dosari','الدوسري','دوسري']
};
const reciterText=value=>normalized(String(value||'').normalize('NFKD').replace(/\p{M}/gu,'').replace(/[أإآٱ]/g,'ا').replace(/ى/g,'ي').replace(/ـ/g,''));
const reciterMatchers=RECITERS.map(reciter=>({reciter,aliases:[reciter.name,reciter.query,...reciterAliases[reciter.id]].map(alias=>` ${reciterText(alias)} `)}));
const reciterIdentityCache=new WeakMap();
export function reciterForTrack(track){
 if(track?.kind!=='quran')return null;
 const source=`${track.artist||''} ${track.title||''}`,cached=reciterIdentityCache.get(track);if(cached?.source===source)return cached.reciter;
 const text=` ${reciterText(source)} `,found=reciterMatchers.filter(r=>r.aliases.some(alias=>text.includes(alias))),reciter=found.length===1?found[0].reciter:null;
 reciterIdentityCache.set(track,{source,reciter});return reciter;
}
export const hiddenFromSuggestions=(track,state)=>!!track&&(Object.hasOwn(state.dismissedTracks||{},track.id)||state.reactions?.[track.id]==='dislike');
const categoryTracks=(state,mode)=>[...new Map([...(state.history||[]),...(state.knownTracks||[])].filter(t=>t?.kind===mode&&!hiddenFromSuggestions(t,state)).map(t=>[t.id,t])).values()];
const meaningful=v=>!!v&&(finite(v.seconds)>=60||finite(v.completions)>0)&&finite(v.skips)<=finite(v.completions);
export function reciterPreferences(state){
 const weights=new Map();if(state.settings?.personalization===false)return weights;
 for(const t of categoryTracks(state,'quran')){if(state.reactions?.[t.id]==='dislike')continue;const reciter=reciterForTrack(t);if(!reciter)continue;const v=state.listeningStats?.[t.id],liked=state.reactions?.[t.id]==='like';
  if(!liked&&!meaningful(v))continue;const weight=(liked?6:0)+(meaningful(v)?Math.min(6,Math.log1p(finite(v.seconds)/60)+Math.min(3,finite(v.completions))):0);
  weights.set(reciter.id,(weights.get(reciter.id)||0)+weight);
 }return weights;
}
function selectedReciters(state){const p=state.preferences.quran;return p.reciter?RECITERS.filter(r=>r.id===p.reciter):RECITERS.filter(r=>p.reciters.includes(r.id));}
function quranReciterPool(state,now){
 const selected=selectedReciters(state);if(selected.length)return selected;
 const weights=reciterPreferences(state),learned=RECITERS.filter(r=>weights.has(r.id)).sort((a,b)=>weights.get(b.id)-weights.get(a.id)||hash(localDayKey(now)+a.id)-hash(localDayKey(now)+b.id));
 return learned.length?learned.slice(0,3):RECITERS;
}
export function localDayKey(now=Date.now()){const d=new Date(now);return `${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}`;}
function hash(value){let h=2166136261;for(const c of String(value)){h^=c.codePointAt(0);h=Math.imul(h,16777619);}return h>>>0;}
export function ensurePreferenceState(state){
 const p=state.preferences&&typeof state.preferences==='object'?state.preferences:{};
 const m=p.music||{},a=p.podcasts||{},q=p.quran||{};
 state.preferences={music:{genres:list(m.genres).filter(id=>MUSIC_GENRES.some(x=>x[0]===id)),artists:list(m.artists)},podcasts:{topics:list(a.topics).filter(id=>PODCAST_TOPICS.some(x=>x[0]===id)),shows:list(a.shows)},quran:{reciters:list(q.reciters).filter(id=>RECITERS.some(r=>r.id===id)),reciter:RECITERS.some(r=>r.id===q.reciter)?q.reciter:'',surahs:Array.isArray(q.surahs)?[...new Set(q.surahs.map(Number).filter(n=>Number.isInteger(n)&&n>=1&&n<=114))].slice(0,114):[]}};
 const sh=state.searchHistory&&typeof state.searchHistory==='object'?state.searchHistory:{};
 const cleanQueries=arr=>{const out=[],seen=new Set();for(const x of Array.isArray(arr)?arr:[]){const t=typeof x==='string'?x.trim().slice(0,120):'';if(t&&!seen.has(t.toLowerCase())){seen.add(t.toLowerCase());out.push(t);if(out.length>=30)break;}}return out;};
 state.searchHistory={music:cleanQueries(sh.music),podcasts:cleanQueries(sh.podcasts),quran:cleanQueries(sh.quran)};
 if(!state.listeningStats||typeof state.listeningStats!=='object'||Array.isArray(state.listeningStats))state.listeningStats={};
 if(!state.resume||typeof state.resume!=='object'||Array.isArray(state.resume))state.resume={};
 if(!state.completedEpisodes||typeof state.completedEpisodes!=='object'||Array.isArray(state.completedEpisodes))state.completedEpisodes={};
 if(!state.dismissedTracks||typeof state.dismissedTracks!=='object'||Array.isArray(state.dismissedTracks))state.dismissedTracks={};
 const dismissed=Object.entries(state.dismissedTracks);if(dismissed.length>2000||dismissed.some(([id,v])=>!cleanId(id)||!Number.isFinite(v)||v<0||v>1e15))state.dismissedTracks=Object.fromEntries(dismissed.filter(([id,v])=>cleanId(id)&&Number.isFinite(v)&&v>=0&&v<=1e15).sort((a,b)=>b[1]-a[1]).slice(0,2000));
 return state;
}
export function dailyQuran(state,now=Date.now()){
 ensurePreferenceState(state);const p=state.preferences.quran,day=localDayKey(now);
 const d=new Date(now),ordinal=Math.floor(Date.UTC(d.getFullYear(),d.getMonth(),d.getDate())/86400000);
 const reciters=quranReciterPool(state,now);
 const reciter=reciters[((ordinal%reciters.length)+reciters.length)%reciters.length];
 const surahs=p.surahs.length?p.surahs:Array.from({length:114},(_,i)=>i+1);
 return {day,surahNumber:surahs[((ordinal%surahs.length)+surahs.length)%surahs.length],reciter};
}
export function parseYoutube(input) {
  try { const u = new URL(input); if(!['https:','http:'].includes(u.protocol)) return null; const h=u.hostname.toLowerCase(); if(!['youtube.com','www.youtube.com','m.youtube.com','music.youtube.com','youtu.be','www.youtu.be'].includes(h)) return null; const id=h.endsWith('youtu.be')?u.pathname.slice(1):u.searchParams.get('v') || (u.pathname.match(/^\/(?:shorts|live|embed)\/([\w-]{11})/)||[])[1]; return {id:/^[\w-]{11}$/.test(id||'')?id:null,list:u.searchParams.get('list')}; } catch {return null;}
}
export function safeTrack(t) {
  if(!t||typeof t.id!=='string'||typeof t.title!=='string') return null;
  if(t.source==='podcast')return safePodcastTrack(t);
  if(t.source==='local-demo' && ['first-light','slow-orbit','afterglow'].includes(t.id)) {
    if(globalThis.MeloNative) return null;
    return {...t,title:t.title.slice(0,300),artist:'Melo studio',duration:36,kind:'music',source:'local-demo',url:`/audio/${t.id}.wav`,thumbnail:''};
  }
  if(!/^[\w-]{11}$/.test(t.id)) return null;
  const thumbnail=safeThumbnail(t.thumbnail),catalog=safeCatalog(t.catalog),podcast=t.kind==='podcasts'?safeYoutubePodcastMetadata(t.podcast):undefined;
  return {id:t.id,title:t.title.slice(0,300),artist:(String(t.artist||'YouTube').replace(/\s+-\s+Topic\s*$/i,'').trim()||'YouTube').slice(0,200),duration:Number.isFinite(Number(t.duration))?Math.max(0,Number(t.duration)):0,thumbnail,url:`https://www.youtube.com/watch?v=${t.id}`,source:'youtube',kind:['music','podcasts','quran'].includes(t.kind)?t.kind:'music',...(catalog?{catalog}:{}),...(podcast?{podcast}:{})};
}
export function validateState(input) {
  if(!input||input.version!==STATE_VERSION||!Array.isArray(input.playlists)) throw new Error('This is not a supported Melo backup.');
  if(input.playlists.length>500) throw new Error('Backup has too many playlists.');
  const playlists=input.playlists.map(p=>{if(!p||typeof p.id!=='string'||typeof p.name!=='string'||!Array.isArray(p.tracks)||p.tracks.length>10000)throw new Error('Invalid playlist in backup.');return {id:p.id.slice(0,80),name:p.name.slice(0,100),description:String(p.description||'').slice(0,300),color:Number(p.color)||0,...(kinds.includes(p.kind)?{kind:p.kind}:{}),tracks:p.tracks.map(safeTrack).filter(Boolean)};});
  const s=input.settings||{}; const reactions={}; for(const [id,v] of Object.entries(input.reactions||{}).slice(0,20000))if(['like','dislike'].includes(v)&&/^[\w-]{1,80}$/.test(id))reactions[id]=v;
  const subscriptions=new Map((Array.isArray(input.subscriptions)?input.subscriptions:[]).slice(0,FEED_LIMITS.feeds).map(safeSubscription).filter(Boolean).map(f=>[f.id,f]));
  const result=ensurePreferenceState({version:STATE_VERSION,playlists,reactions,subscriptions:[...subscriptions.values()],knownTracks:(Array.isArray(input.knownTracks)?input.knownTracks:[]).slice(0,10000).map(safeTrack).filter(Boolean),history:(Array.isArray(input.history)?input.history:[]).slice(0,100).map(safeTrack).filter(Boolean),searchHistory:input.searchHistory,settings:{theme:['light','dark','oled','system'].includes(s.theme)?s.theme:'light',accent:normalizeAccent(s.accent),oledArtworkTint:s.oledArtworkTint===true,liquidGlassSearch:s.liquidGlassSearch!==false,openingAnimation:normalizeOpeningAnimation(s.openingAnimation),quality:Object.hasOwn(QUALITIES,s.quality)?s.quality:'high',normalization:s.normalization!==false,personalization:s.personalization!==false,autoplay:s.autoplay!==false,lockScreenPlayer:s.lockScreenPlayer!==false,discovery:['familiar','balanced','discover'].includes(s.discovery)?s.discovery:'balanced',allowRepeats:s.allowRepeats!==false,musicRegion:normalizeRegionCode(s.musicRegion),volume:Number.isFinite(Number(s.volume??0.7))?Math.min(1,Math.max(0,Number(s.volume??0.7))):0.7,podcastSpeed:normalizePodcastSpeed(s.podcastSpeed),crossfadeSeconds:normalizeCrossfadeSeconds(s.crossfadeSeconds),equalizer:normalizeEqualizer(s.equalizer),appLanguage:['en','pt-BR'].includes(s.appLanguage)?s.appLanguage:'system',cloudFolderEnabled:!!s.cloudFolderEnabled,enabledModes:normalizeEnabledModes(s.enabledModes)},preferences:input.preferences});
  const stats=input.listeningStats&&typeof input.listeningStats==='object'&&!Array.isArray(input.listeningStats)?input.listeningStats:{};
  for(const [id,v] of Object.entries(stats).slice(-5000)){if(!cleanId(id)||!v||typeof v!=='object')continue;result.listeningStats[id]={seconds:Math.min(1e8,Math.max(0,finite(v.seconds))),plays:Math.min(1e6,Math.max(0,Math.floor(finite(v.plays)))),skips:Math.min(1e6,Math.max(0,Math.floor(finite(v.skips)))),completions:Math.min(1e6,Math.max(0,Math.floor(finite(v.completions)))),lastPlayed:Math.max(0,finite(v.lastPlayed)),kind:kinds.includes(v.kind)?v.kind:'music'};}
  const resume=input.resume&&typeof input.resume==='object'&&!Array.isArray(input.resume)?input.resume:{};
  for(const [id,v] of Object.entries(resume).slice(-100)){if(!cleanId(id)||!v||typeof v!=='object')continue;const duration=Math.max(0,finite(v.duration)),position=Math.max(0,finite(v.position));if(position>0)result.resume[id]={position:duration?Math.min(position,duration):position,duration,updatedAt:Math.max(0,finite(v.updatedAt))};}
  for(const [id,v] of Object.entries(input.completedEpisodes||{}).slice(-2000))if(cleanId(id)&&Number.isFinite(v)&&v>=0&&v<=1e15)result.completedEpisodes[id]=v;
  const dismissed=input.dismissedTracks&&typeof input.dismissedTracks==='object'&&!Array.isArray(input.dismissedTracks)?input.dismissedTracks:{};
  result.dismissedTracks=Object.fromEntries(Object.entries(dismissed).filter(([id,v])=>cleanId(id)&&Number.isFinite(v)&&v>=0&&v<=1e15).sort((a,b)=>b[1]-a[1]).slice(0,2000));
  // 0.6.59: when history and searches were last cleared, so cloud sync clears them everywhere.
  for(const key of ['historyClearedAt','searchClearedAt']){const v=Number(input[key]);if(Number.isFinite(v)&&v>0&&v<=1e15)result[key]=v;}
  return result;
}
// Catalog IDs establish identity; text is a fallback only when identity is absent.
const creatorKeys=t=>t.kind==='quran'?[reciterForTrack(t)?`reciter:${reciterForTrack(t).id}`:`track:${t.id}`]:t.source==='podcast'&&t.podcast?.feedId?[`feed:${t.podcast.feedId}`]:t.kind==='podcasts'&&t.podcast?.show?.id?[`show:${t.podcast.show.id}`]:t.catalog?.artists?.some(a=>a.id)?t.catalog.artists.filter(a=>a.id).map(a=>`artist:${a.id}`):[`name:${normalized(t.artist)}`];
const albumKey=t=>t.catalog?.album?.id?`album:${t.catalog.album.id}`:'';
export function relatedToCurrent(track,current){
 if(!track||!current||track.kind!==current.kind)return false;
 if(track.id===current.id)return true;
 if(track.kind==='quran'){const reciter=reciterForTrack(current);return !!reciter&&reciterForTrack(track)?.id===reciter.id;}
 if(track.kind==='music'&&albumKey(current)&&albumKey(track)===albumKey(current))return true;
 const keys=new Set(creatorKeys(current).filter(key=>!/^name:(?:|youtube|unknown|podcast|creator)$/.test(key)));
 const trackKeys=creatorKeys(track);
 if(trackKeys.some(key=>keys.has(key)))return true;
 if(track.kind!=='music'||trackKeys.some(key=>key.startsWith('artist:'))&&[...keys].some(key=>key.startsWith('artist:')))return false;
 const names=new Set([current.artist,...(current.catalog?.artists||[]).map(a=>a.name)].map(normalized).filter(name=>name&&!['youtube','youtube music','unknown','creator'].includes(name)));
 return [track.artist,...(track.catalog?.artists||[]).map(a=>a.name)].some(name=>names.has(normalized(name)));
}
export function relatedRecommendationQueries(current,mode=current?.kind){
 if(!current||current.kind!==mode)return [];
 const title=String(current.title||'').trim().slice(0,300),creator=(current.catalog?.artists?.map(a=>a.name).filter(Boolean).join(' ')||current.artist||'').trim().slice(0,200);
 if(mode==='quran'){const reciter=reciterForTrack(current);return [...new Set([reciter?`Quran ${reciter.query} surah recitation`:'',title?`${title} ${reciter?.query||''} Quran recitation`:''].filter(Boolean))];}
 if(mode==='podcasts'){const show=current.podcast?.show?.title||current.podcast?.feedTitle||creator;return [...new Set([show?`${show} podcast full episode`:'',title?`${title} ${show} podcast episode`:''].filter(Boolean))];}
 return [...new Set([title?`${title} ${creator} music audio`:'',creator?`${creator} official audio`:'',creator?`${creator} songs`:''].filter(Boolean))];
}
const preferenceTerms=(state,mode)=>mode==='music'?[...state.preferences.music.genres,...state.preferences.music.artists]:mode==='podcasts'?[...state.preferences.podcasts.topics,...state.preferences.podcasts.shows]:RECITERS.filter(r=>state.preferences.quran.reciters.includes(r.id)||state.preferences.quran.reciter===r.id).flatMap(r=>[r.name,r.query]);
export function recommendationReason(track,state,mode=track?.kind){
 ensurePreferenceState(state);const personal=state.settings?.personalization!==false,noun=mode==='quran'?'recitation':mode==='podcasts'?'episode':'song',reciter=reciterForTrack(track);
 if(mode==='quran'&&reciter&&selectedReciters(state).some(r=>r.id===reciter.id))return `Matches your selected reciter, ${reciter.name}.`;
 if(!personal)return mode==='quran'?'A recitation to explore.':mode==='podcasts'?'A podcast episode to explore.':'A song to explore.';
 if(state.reactions?.[track.id]==='like')return `Because you liked this ${noun}.`;
 if(mode==='podcasts'&&track.source==='podcast'&&state.subscriptions?.some(f=>f.id===track.podcast?.feedId))return 'Because you follow this podcast.';
 const liked=categoryTracks(state,mode).filter(t=>state.reactions?.[t.id]==='like'),keys=new Set(liked.flatMap(creatorKeys)),albums=new Set(liked.map(albumKey).filter(Boolean));
 if(mode==='music'&&albumKey(track)&&albums.has(albumKey(track)))return 'Because you liked another song from this album.';
 if(creatorKeys(track).some(key=>keys.has(key)))return mode==='quran'?`Because you liked recitations by ${reciter?.name||'this reciter'}.`:mode==='podcasts'?'Because you liked another episode of this podcast.':'Because you liked this artist.';
 if(mode==='quran'&&reciter&&reciterPreferences(state).has(reciter.id))return `Because you listened to ${reciter.name}.`;
 const text=` ${normalized(track.title+' '+track.artist)} `,term=mode==='quran'?null:preferenceTerms(state,mode).find(v=>text.includes(` ${normalized(v)} `));
 if(term)return `Matches your ${term} search interest.`;
 if(state.listeningStats?.[track.id]?.seconds>=60)return `Because you spent time listening to this ${noun}.`;
 return state.settings?.discovery==='discover'?'Because you asked to discover something new.':'Because it adds variety to your listening.';
}
export function recommend(candidates,state,mode,exclude=[],{current=null}={}) {
 ensurePreferenceState(state);const omit=new Set(exclude.filter(id=>cleanId(id))),seen=new Set(),personal=state.settings?.personalization!==false,day=localDayKey(),discovery=state.settings?.discovery||'balanced',reciterFilter=mode==='quran'?new Set(selectedReciters(state).map(r=>r.id)):new Set();
 const known=categoryTracks(state,mode),liked=known.filter(t=>state.reactions?.[t.id]==='like'),likedCreators=new Set(liked.flatMap(creatorKeys)),likedAlbums=new Set(liked.map(albumKey).filter(Boolean)),creatorWeights=new Map();
 if(personal)for(const t of known){const v=state.listeningStats[t.id];if(!v||mode==='quran'&&!meaningful(v))continue;const weight=Math.log1p(finite(v.seconds)/60)+finite(v.completions)*1.5-finite(v.skips)*2;for(const key of creatorKeys(t))creatorWeights.set(key,(creatorWeights.get(key)||0)+weight);}
 const terms=mode==='quran'?[]:preferenceTerms(state,mode).flatMap(textTokens).filter(w=>w.length>=3),reciterWeights=mode==='quran'?reciterPreferences(state):new Map();
 const ranked=candidates.filter(t=>t&&t.kind===mode&&(!current||current.kind!==mode||relatedToCurrent(t,current))&&(!reciterFilter.size||reciterFilter.has(reciterForTrack(t)?.id))&&!omit.has(t.id)&&!hiddenFromSuggestions(t,state)&&!(mode==='podcasts'&&(Object.hasOwn(state.completedEpisodes,t.id)||personal&&state.listeningStats[t.id]?.completions>0))&&!(state.settings?.allowRepeats===false&&(state.listeningStats[t.id]?.plays>0||state.history?.some(h=>h.id===t.id)))&&!seen.has(t.id)&&seen.add(t.id)).map((t,i)=>{
  if(!personal)return {t,i,score:0};const stats=state.listeningStats[t.id]||{},tokens=textTokens(t.title+' '+t.artist),keys=creatorKeys(t),related=keys.some(key=>likedCreators.has(key)),sameAlbum=mode==='music'&&likedAlbums.has(albumKey(t)),familiar=related||finite(stats.seconds)>0||state.reactions?.[t.id]==='like';
  let score=(state.reactions?.[t.id]==='like'?12:0)+(related?7:0)+(sameAlbum?5:0)+Math.min(5,terms.filter(w=>tokens.includes(w)).length*2);
  if(mode==='quran')score+=Math.min(12,reciterWeights.get(reciterForTrack(t)?.id)||0);
  if(t.source==='podcast'&&state.subscriptions?.some(f=>f.id===t.podcast?.feedId))score+=8;
  const creatorWeight=keys.reduce((sum,key)=>sum+(creatorWeights.get(key)||0),0)/keys.length;
  score+=Math.min(5,Math.log1p(finite(stats.seconds)/60))+Math.min(4,finite(stats.completions)*2)-Math.min(18,finite(stats.skips)*6)+Math.max(-5,Math.min(5,creatorWeight));
  if(stats.lastPlayed&&Date.now()-stats.lastPlayed<3600000)score-=8;
  if(discovery==='familiar')score+=familiar?16:0;else if(discovery==='discover')score+=familiar?-12:18;else if(!familiar)score+=1.5;
  score+=hash(day+t.id)%100/100;return {t,i,score,creator:keys[0]};
 });
 if(!personal)return ranked.map(x=>x.t);const result=[],artists=new Map(),adjusted=row=>row.score-(artists.get(row.creator)||0)*8;
 while(ranked.length&&result.length<80){let index=0;for(let i=1;i<ranked.length;i++)if(adjusted(ranked[i])>adjusted(ranked[index]))index=i;const best=ranked.splice(index,1)[0];result.push(best.t);artists.set(best.creator,(artists.get(best.creator)||0)+1);}
 return result.concat(ranked.sort((a,b)=>adjusted(b)-adjusted(a)||a.i-b.i).map(x=>x.t));
}
export function recordSearchHistory(state,query,mode='music'){
 if(!state||state.settings?.personalization===false||!kinds.includes(mode))return false;
 const clean=String(query||'').trim().slice(0,120);
 if(!clean||/^(?:https?:\/\/|www\.|youtu\.be\/)/i.test(clean)||parseYoutube(clean))return false;
 ensurePreferenceState(state);
 const list=state.searchHistory[mode].filter(item=>item.toLowerCase()!==clean.toLowerCase());
 list.unshift(clean);
 state.searchHistory[mode]=list.slice(0,30);
 return true;
}
export function recommendationQueries(state,mode,{limit=3,now=Date.now(),current=null,region=''}={}){
 ensurePreferenceState(state);const queries=[],personal=state.settings?.personalization!==false;
 const related=relatedRecommendationQueries(current,mode);if(related.length&&(mode!=='quran'||!selectedReciters(state).length||selectedReciters(state).some(r=>r.id===reciterForTrack(current)?.id)))return related.slice(0,Math.max(1,Math.min(8,limit)));
 const known=(state.knownTracks||[]).filter(t=>t.kind===mode&&!Object.hasOwn(state.dismissedTracks,t.id)&&state.reactions?.[t.id]!=='dislike');
 const liked=personal?known.filter(t=>state.reactions?.[t.id]==='like').sort((a,b)=>(state.listeningStats[b.id]?.lastPlayed||0)-(state.listeningStats[a.id]?.lastPlayed||0)):[];
 const learned=personal?known.filter(t=>{const v=state.listeningStats[t.id];return v&&(v.seconds>=60||v.completions>0)&&v.skips<=v.completions;}).sort((a,b)=>(state.listeningStats[b.id]?.seconds||0)-(state.listeningStats[a.id]?.seconds||0)):[];
 const seed=liked[0]||learned[0];
 if(mode==='quran'){const daily=dailyQuran(state,now),selected=selectedReciters(state),pool=quranReciterPool(state,now);queries.push(`Quran Surah ${daily.surahNumber} ${daily.reciter.query} recitation`);for(let i=0;i<pool.length;i++){const r=pool[(hash(daily.day)+i)%pool.length];if(r.id!==daily.reciter.id||pool.length===1)queries.push(`Quran ${r.query} surah recitation`);}if(!selected.length)for(let i=0;i<RECITERS.length;i++){const r=RECITERS[(hash(daily.day)+i)%RECITERS.length];if(!pool.some(p=>p.id===r.id))queries.push(`Quran ${r.query} surah recitation`);}}
 else if(mode==='podcasts'){const p=state.preferences.podcasts;for(const show of p.shows.slice(0,1))queries.push(`${show} podcast full episode`);if(seed)queries.push(`${seed.artist} podcast full episode`);const choices=p.topics.length?p.topics:['science','history','culture','interviews'];const offset=hash(localDayKey(now))%choices.length;for(let i=0;i<choices.length;i++)queries.push(`${PODCAST_TOPICS.find(x=>x[0]===choices[(offset+i)%choices.length])?.[1]||choices[(offset+i)%choices.length]} podcast full episode`);for(const show of p.shows.slice(1))queries.push(`${show} podcast full episode`);}
 else {
  const p=state.preferences.music;
  for(const artist of p.artists.slice(0,1))queries.push(`${artist} official audio`);
  if(seed)queries.push(`${seed.artist} music audio`);
  const affinities=personal?[...genreAffinities(state).keys()]:[];
  const regionalIds=/^[A-Z]{2}$/.test(String(region||'').toUpperCase())?visibleHomeGenres({preferences:{music:{genres:[]}}},region,8).filter(g=>g.reason==='regional').map(g=>g.id):[];
  const priority=[...new Set([...p.genres,...affinities])];
  const restPool=[...new Set([...regionalIds,...(p.genres.length?[]:['alternative','jazz','electronic','k-pop','j-pop','acoustic','instrumental','world'])])].filter(id=>!priority.includes(id));
  const rotatedRest=restPool.length?restPool.map((_,i)=>restPool[(hash(localDayKey(now))%restPool.length+i)%restPool.length]):[];
  for(const id of [...priority,...rotatedRest]){const g=genreById(id);queries.push(g?.searchQuery||`${g?.label||id} music audio`);}
  for(const artist of p.artists.slice(1))queries.push(`${artist} official audio`);
 }
 return [...new Set(queries)].slice(0,Math.max(1,Math.min(8,limit)));
}
export function recordListening(state,track,{seconds=0,position=0,duration=track?.duration||0,started=false,skipped=false,completed=false}={},now=Date.now()){
 if(!track||!cleanId(track.id)||!kinds.includes(track.kind))return false;ensurePreferenceState(state);let changed=false;
 const length=Math.max(0,finite(duration)),at=Math.max(0,finite(position));
 if(track.kind==='podcasts'||track.kind==='quran'){
  if(completed||length>0&&at>=length-10&&at>=length*.95){if(state.resume[track.id]){delete state.resume[track.id];changed=true;}if(track.source==='podcast'){state.completedEpisodes[track.id]=now;changed=true;const entries=Object.entries(state.completedEpisodes).sort((a,b)=>b[1]-a[1]);if(entries.length>2000)state.completedEpisodes=Object.fromEntries(entries.slice(0,2000));}}
  else if(at>=5){state.resume[track.id]={position:length?Math.min(at,length):at,duration:length,updatedAt:now};changed=true;}
  const entries=Object.entries(state.resume).sort((a,b)=>b[1].updatedAt-a[1].updatedAt);if(entries.length>100)state.resume=Object.fromEntries(entries.slice(0,100));
 }
 if(state.settings?.personalization===false)return changed;
 const elapsed=Math.max(0,Math.min(300,finite(seconds)));
 if(!elapsed&&!started&&!skipped&&!completed)return changed;
 const old=state.listeningStats[track.id]||{seconds:0,plays:0,skips:0,completions:0,lastPlayed:0,kind:track.kind};
 const next={seconds:Math.min(1e8,finite(old.seconds)+elapsed),plays:finite(old.plays)+(started?1:!old.plays&&elapsed>0?1:0),skips:finite(old.skips)+(skipped?1:0),completions:finite(old.completions)+(completed?1:0),lastPlayed:now,kind:track.kind};
 state.listeningStats[track.id]=next;const entries=Object.entries(state.listeningStats);if(entries.length>5000)state.listeningStats=Object.fromEntries(entries.sort((a,b)=>b[1].lastPlayed-a[1].lastPlayed).slice(0,5000));
 return true;
}
export function timerDeadline(minutes,now=Date.now()) { const n=Number(minutes);if(!Number.isFinite(n)||n<=0||n>1440)throw new Error('Choose between 1 and 1,440 minutes.');return now+Math.round(n*60000); }
export function formatTime(seconds) {const s=Math.max(0,Math.floor(Number(seconds)||0));return s>=3600?`${Math.floor(s/3600)}:${String(Math.floor(s%3600/60)).padStart(2,'0')}:${String(s%60).padStart(2,'0')}`:`${Math.floor(s/60)}:${String(s%60).padStart(2,'0')}`;}
