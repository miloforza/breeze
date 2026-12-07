import {t as tr, countLabel, getLanguage} from './i18n.js';
import {MUSIC_GENRES,PODCAST_TOPICS,RECITERS,ensurePreferenceState,recommend,recommendationQueries,dailyQuran,localDayKey,safeTrack,formatTime,reciterPreferences,reciterForTrack,hiddenFromSuggestions,genreById,visibleHomeGenres} from './domain.js';
import {groupedPreferenceGenres} from './genres.js';
import {bindTrackGestures} from './track-gestures.js';
import {bindPullToRefresh} from './pull-refresh.js';
import {upgradeArtworkImages} from './artwork.js';

// Chapter names/order/verse counts: Quran.com public chapter API, verified 2026-10-24.
// https://api.quran.com/api/v4/chapters?language=en
const chapterRows=`Al-Fatihah|الفاتحة|7
Al-Baqarah|البقرة|286
Ali 'Imran|آل عمران|200
An-Nisa|النساء|176
Al-Ma'idah|المائدة|120
Al-An'am|الأنعام|165
Al-A'raf|الأعراف|206
Al-Anfal|الأنفال|75
At-Tawbah|التوبة|129
Yunus|يونس|109
Hud|هود|123
Yusuf|يوسف|111
Ar-Ra'd|الرعد|43
Ibrahim|ابراهيم|52
Al-Hijr|الحجر|99
An-Nahl|النحل|128
Al-Isra|الإسراء|111
Al-Kahf|الكهف|110
Maryam|مريم|98
Taha|طه|135
Al-Anbya|الأنبياء|112
Al-Hajj|الحج|78
Al-Mu'minun|المؤمنون|118
An-Nur|النور|64
Al-Furqan|الفرقان|77
Ash-Shu'ara|الشعراء|227
An-Naml|النمل|93
Al-Qasas|القصص|88
Al-'Ankabut|العنكبوت|69
Ar-Rum|الروم|60
Luqman|لقمان|34
As-Sajdah|السجدة|30
Al-Ahzab|الأحزاب|73
Saba|سبإ|54
Fatir|فاطر|45
Ya-Sin|يس|83
As-Saffat|الصافات|182
Sad|ص|88
Az-Zumar|الزمر|75
Ghafir|غافر|85
Fussilat|فصلت|54
Ash-Shuraa|الشورى|53
Az-Zukhruf|الزخرف|89
Ad-Dukhan|الدخان|59
Al-Jathiyah|الجاثية|37
Al-Ahqaf|الأحقاف|35
Muhammad|محمد|38
Al-Fath|الفتح|29
Al-Hujurat|الحجرات|18
Qaf|ق|45
Adh-Dhariyat|الذاريات|60
At-Tur|الطور|49
An-Najm|النجم|62
Al-Qamar|القمر|55
Ar-Rahman|الرحمن|78
Al-Waqi'ah|الواقعة|96
Al-Hadid|الحديد|29
Al-Mujadila|المجادلة|22
Al-Hashr|الحشر|24
Al-Mumtahanah|الممتحنة|13
As-Saf|الصف|14
Al-Jumu'ah|الجمعة|11
Al-Munafiqun|المنافقون|11
At-Taghabun|التغابن|18
At-Talaq|الطلاق|12
At-Tahrim|التحريم|12
Al-Mulk|الملك|30
Al-Qalam|القلم|52
Al-Haqqah|الحاقة|52
Al-Ma'arij|المعارج|44
Nuh|نوح|28
Al-Jinn|الجن|28
Al-Muzzammil|المزمل|20
Al-Muddaththir|المدثر|56
Al-Qiyamah|القيامة|40
Al-Insan|الانسان|31
Al-Mursalat|المرسلات|50
An-Naba|النبإ|40
An-Nazi'at|النازعات|46
'Abasa|عبس|42
At-Takwir|التكوير|29
Al-Infitar|الإنفطار|19
Al-Mutaffifin|المطففين|36
Al-Inshiqaq|الإنشقاق|25
Al-Buruj|البروج|22
At-Tariq|الطارق|17
Al-A'la|الأعلى|19
Al-Ghashiyah|الغاشية|26
Al-Fajr|الفجر|30
Al-Balad|البلد|20
Ash-Shams|الشمس|15
Al-Layl|الليل|21
Ad-Duhaa|الضحى|11
Ash-Sharh|الشرح|8
At-Tin|التين|8
Al-'Alaq|العلق|19
Al-Qadr|القدر|5
Al-Bayyinah|البينة|8
Az-Zalzalah|الزلزلة|8
Al-'Adiyat|العاديات|11
Al-Qari'ah|القارعة|11
At-Takathur|التكاثر|8
Al-'Asr|العصر|3
Al-Humazah|الهمزة|9
Al-Fil|الفيل|5
Quraysh|قريش|4
Al-Ma'un|الماعون|7
Al-Kawthar|الكوثر|3
Al-Kafirun|الكافرون|6
An-Nasr|النصر|3
Al-Masad|المسد|5
Al-Ikhlas|الإخلاص|4
Al-Falaq|الفلق|5
An-Nas|الناس|6`;
export const SURAHS=chapterRows.split('\n').map((row,i)=>{const [name,arabic,verses]=row.split('|');return {id:i+1,name,arabic,verses:Number(verses)};});
const CACHE_KEY=globalThis.MeloNative?'breeze.discovery.android.catalog-v3':'breeze.discovery.v1';
const CATEGORIES=['music','podcasts','quran'];
const textEscape=value=>String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
export function surahQuery(surah,reciter){return `Surah ${surah.name} ${surah.arabic} ${reciter.query} full Quran recitation`;}
export function continueListening(state,mode){return (state.knownTracks||[]).filter(t=>t.kind===mode&&state.resume?.[t.id]?.position>=5&&!hiddenFromSuggestions(t,state)).sort((a,b)=>state.resume[b.id].updatedAt-state.resume[a.id].updatedAt).slice(0,6);}
/** Ids of the Continue listening shelf; music has none. A change here (an episode started or finished) rebuilds Home. */
export function continueListeningIds(state,mode){return mode==='music'?[]:continueListening(state,mode).map(t=>t.id);}
export function discoverySignature(state,mode,region=''){ensurePreferenceState(state);const ids=new Set([...(state.knownTracks||[]),...(state.history||[])].filter(t=>t.kind===mode).map(t=>t.id));return JSON.stringify({mode,region:mode==='music'?region:'',day:localDayKey(),search:mode==='music'?(state.searchHistory?.music||[]).slice(0,10):[],dismissed:Object.entries(state.dismissedTracks).filter(([id])=>ids.has(id)).sort((a,b)=>a[0].localeCompare(b[0])),preferences:state.preferences[mode],personal:state.settings.personalization,discovery:state.settings.discovery,allowRepeats:state.settings.allowRepeats,subscriptions:mode==='podcasts'?(state.subscriptions||[]).map(f=>f.id):[],likes:Object.entries(state.reactions||{}).filter(([id,value])=>ids.has(id)&&(value==='dislike'||state.settings.personalization!==false)),reciters:mode==='quran'?[...reciterPreferences(state)].map(([id,weight])=>[id,Math.floor(weight)]).sort((a,b)=>a[0].localeCompare(b[0])):[]});}

/** Shelf membership uses actual recordings/history, never manufactured albums or trends. */
export function homeMusicCandidate(track){
 const c=track?.catalog;
 if(track?.kind!=='music'||c?.provider!=='youtube-music'||c.recordingType!=='audio'||!['art-track','catalog-song'].includes(c.evidence)||!c.artists?.some(a=>/^UC[A-Za-z0-9_-]{22}$/.test(a.id||'')))return false;
 // Numbered generic beat-library entries are not useful artist discovery.
 return !(/^instrumental(?:\s+(?:beat|beats|music))?$/i.test(String(track.artist||'').trim())&&/^instrumental(?:\s+beats?)?\s*\d+\b/i.test(String(track.title||'').trim()));
}
export function homeQueries(state,mode,{catalogOnly=false,region=''}={}){
 // Incidental autoplay time is not an explicit preference for Home discovery.
 return recommendationQueries(catalogOnly&&mode==='music'?{...state,listeningStats:{}}:state,mode,{limit:3,region});
}
/** Up to six local tracks the listener returns to; no network, no explanations. Hidden below four. */
export function homeQuickPicks(state,mode,{min=4,max=6}={}){
 ensurePreferenceState(state);
 const allowed=t=>t&&t.id&&t.kind===mode&&t.source!=='local-demo'&&!hiddenFromSuggestions(t,state);
 const stats=state.listeningStats||{},personal=state.settings?.personalization!==false;
 const known=new Map([...(state.knownTracks||[]),...(state.history||[])].filter(allowed).map(t=>[t.id,t]));
 // 0.6.75 (Gus): after clearing listening history these looked unchanged, because liked songs filled them. They come
 // from what was actually listened to; a like only ranks a listened song higher. Liked songs stay in the Library.
 const familiar=personal?[...known.values()].filter(t=>stats[t.id]?.seconds>=60).sort((a,b)=>(stats[b.id]?.lastPlayed||0)-(stats[a.id]?.lastPlayed||0)||Number(state.reactions?.[b.id]==='like')-Number(state.reactions?.[a.id]==='like')):[];
 // 0.6.71 (Gus): in-progress episodes/recitations belong to the Continue listening shelf (with their progress), not quick picks;
 // taking them here left that shelf empty, so it disappeared.
 const inProgress=new Set(continueListeningIds(state,mode));
 const ordered=[...(state.history||[]).slice(0,3),...familiar,...(state.history||[])];
 const picks=[...new Map(ordered.filter(t=>allowed(t)&&!inProgress.has(t.id)).map(t=>[t.id,t])).values()].slice(0,max);
 return picks.length>=min?picks:[];
}
export function homeShelves(candidates,state,mode,{catalogOnly=false,exclude=[]}={}){
 ensurePreferenceState(state);
 const reciters=mode==='quran'?(state.preferences.quran.reciter?[state.preferences.quran.reciter]:state.preferences.quran.reciters):[];
 const allowed=t=>t&&t.kind===mode&&t.source!=='local-demo'&&!hiddenFromSuggestions(t,state)&&(!reciters.length||reciters.includes(reciterForTrack(t)?.id));
 const unique=tracks=>[...new Map(tracks.filter(allowed).map(t=>[t.id,t])).values()];
 const all=unique([...candidates,...(state.knownTracks||[]),...(state.history||[])]),pool=catalogOnly&&mode==='music'?unique(candidates).filter(homeMusicCandidate):all,ranked=recommend(pool,state,mode),used=new Set(exclude),shelves=[];
 const add=(id,title,tracks,options={})=>{const list=unique(catalogOnly&&mode==='music'&&id!=='recent'?tracks.filter(homeMusicCandidate):tracks).filter(t=>!used.has(t.id)).slice(0,6);if(list.length){list.forEach(t=>used.add(t.id));shelves.push({id,title,tracks:list,...options});}};
 if(mode==='music'){
  if(state.settings.personalization!==false){const familiar=all.filter(t=>state.listeningStats?.[t.id]?.seconds>=60).sort((a,b)=>Number(state.reactions?.[b.id]==='like')-Number(state.reactions?.[a.id]==='like')||(state.listeningStats?.[b.id]?.lastPlayed||0)-(state.listeningStats?.[a.id]?.lastPlayed||0));add('rotation','Your rotation',familiar);}
  add('recent','Recently played',state.history||[]);
  add('for-you',shelves.length?'Discover something new':state.settings.personalization===false?'Explore music':'For you',ranked);
  add('more','More to explore',ranked);
 }else{
  add('continue','Continue listening',continueListening(state,mode),{resume:true});
  if(mode==='podcasts'){const followed=new Set((state.subscriptions||[]).map(s=>s.id));add('followed','From your shows',ranked.filter(t=>followed.has(t.podcast?.feedId)));}
  add('explore',mode==='quran'?'Recitations to explore':'Discover episodes',ranked);
  add('more',mode==='quran'?'More recitations':'More to explore',ranked);
 }
 return shelves;
}

/** Cached home renders immediately. Metadata refreshes are serialized and category-scoped. */
export function createDiscovery({element,showHeader=true,beforeRefresh=()=>{},getState,getMode,getRegion=()=>'',search,play,remember,persist,icon=()=>'',art,esc=textEscape,requestSearch,toast=()=>{},modal,closeModal=()=>{},menu,enqueueTracks,openPodcasts,onPreferencesChange=()=>{},getScrollElement=()=>element.closest?.('#main-panel')||element.parentElement}={}){
 if(!element||!getState||!getMode)throw new TypeError('A home element and state/mode getters are required.');
 let cache={},disposed=false,activeMode=getMode(),revision=0,request=null,running=null,networkTail=Promise.resolve(),busy=false,error='',surahFilter='',lastMarkup='';
 const stableShelves=new Map();
 const actions=new Map();
 try{const raw=JSON.parse(localStorage.getItem(CACHE_KEY)||'{}');for(const mode of CATEGORIES){const value=raw[mode];if(value&&Array.isArray(value.tracks))cache[mode]={tracks:value.tracks.slice(0,100).map(safeTrack).filter(t=>t&&t.kind===mode),fetchedAt:Number(value.fetchedAt)||0,signature:String(value.signature||'').slice(0,10000)};}}catch{}
 const state=()=>ensurePreferenceState(getState());
 const save=()=>{try{localStorage.setItem(CACHE_KEY,JSON.stringify(cache));}catch{}};
 const safeAction=fn=>async event=>{try{await fn(event);}catch(e){if(!disposed)toast(e.message||tr('This action could not be completed.'),'error');}};
 function synchronizeMode(){const mode=getMode();if(activeMode!==mode){activeMode=mode;revision++;request?.abort();busy=false;error='';surahFilter='';}return mode;}
 function card(track,list,index,{resume=false}={}){
  const key=String(actions.size);actions.set(key,{track,list,index});const progress=state().resume[track.id];
  const thumbnail=track.thumbnail?`<img src="${esc(track.thumbnail)}" alt="" loading="lazy" referrerpolicy="no-referrer" data-artwork data-home-artwork>`:`<span class="breeze-card-symbol">${icon(track.kind==='quran'?'moon':track.kind==='podcasts'?'mic':'wave')}</span>`;
  return `<article class="breeze-track-card"><div class="breeze-track-visual"><button class="breeze-track-art" data-breeze-play="${key}" aria-label="${esc(tr(resume?'Continue {title}':'Play {title}',{title:track.title}))}" title="${tr(resume?'Continue':'Play')}">${thumbnail}<span class="breeze-card-play" aria-hidden="true">${icon('play')}</span></button>${enqueueTracks?`<button class="breeze-card-queue" data-breeze-queue="${key}" aria-label="${esc(tr('Add {title} to queue',{title:track.title}))}" title="${tr("Add to queue")}">${icon('plus')}</button>`:''}</div><div class="breeze-track-copy"><button data-breeze-play="${key}" class="breeze-track-name" title="${esc(track.title)}">${esc(track.title)}</button><span class="breeze-track-artist">${esc(track.artist)}</span>${resume&&progress?`<span class="breeze-resume-note">${tr('Resume at {time}',{time:formatTime(progress.position)})}</span><span class="breeze-resume-bar"><i style="width:${Math.min(100,progress.duration?progress.position/progress.duration*100:0)}%"></i></span>`:''}${menu?`<span class="breeze-card-actions"><button class="icon-button" data-breeze-menu="${key}" aria-label="${esc(tr('Options for {title}',{title:track.title}))}" title="${tr("Options")}">${icon('more')}</button></span>`:''}</div></article>`;
 }
 function quickPicks(tracks){
  if(!tracks?.length)return '';
  const tiles=tracks.map((track,index)=>{const key=String(actions.size);actions.set(key,{track,list:tracks,index});const thumb=track.thumbnail?`<img src="${esc(track.thumbnail)}" alt="" loading="lazy" referrerpolicy="no-referrer" data-artwork data-home-artwork>`:`<span class="breeze-card-symbol">${icon(track.kind==='quran'?'moon':track.kind==='podcasts'?'mic':'wave')}</span>`;return `<button class="breeze-quick-pick" data-breeze-play="${key}" aria-label="${esc(tr('Play {title}',{title:track.title}))}" title="${esc(track.title)}"><span class="breeze-quick-art">${thumb}</span><span class="breeze-quick-copy"><strong>${esc(track.title)}</strong><small>${esc(track.artist||'')}</small></span></button>`;}).join('');
  return `<section class="breeze-quick-picks" data-home-quick aria-label="${esc(tr('Quick picks'))}"><div class="breeze-quick-grid">${tiles}</div></section>`;
 }
 function trackSection({id,title,tracks,resume=false}){if(!tracks.length)return '';return `<section class="breeze-feed-section" data-home-shelf="${esc(id)}"><div class="breeze-section-head"><h2>${esc(tr(title))}</h2></div><div class="breeze-track-grid" tabindex="0" aria-label="${esc(tr(title))}">${tracks.map((t,i)=>card(t,tracks,i,{resume})).join('')}</div></section>`;}
 function surahButtons(){const normalize=value=>value.toLowerCase().normalize('NFKD').replace(/\p{M}/gu,'').replace(/[^\p{L}\p{N}]/gu,''),q=normalize(surahFilter.trim());const numeric=/^\d+$/.test(q);const matches=SURAHS.filter(s=>!q||(numeric?s.id===Number(q):normalize(s.name+' '+s.arabic).includes(q)));return matches.map(s=>`<button class="breeze-surah" data-breeze-surah="${s.id}"><span class="breeze-surah-number">${s.id}</span><span><strong>${esc(s.name)}</strong><small>${countLabel(s.verses,'{count} verse','{count} verses')}</small></span><span class="breeze-surah-arabic" lang="ar" dir="rtl">${s.arabic}</span></button>`).join('')||`<p class="form-hint">${tr("No surahs match that name or number.")}</p>`;}
 function quranIntro(s){const daily=dailyQuran(s),surah=SURAHS[daily.surahNumber-1];return `<section class="breeze-daily-surah"><div><span class="eyebrow">${tr('A SURAH FOR TODAY')} · ${new Date(daily.day+'T00:00:00').toLocaleDateString(getLanguage())}</span><h2>${esc(surah.name)}</h2><p>${tr('Surah {number}',{number:surah.id})} · ${countLabel(surah.verses,'{count} verse','{count} verses')}<br>${esc(daily.reciter.name)}</p><button class="button primary" data-breeze-daily="${surah.id}">${icon('search')}${tr('Find this recitation')}</button></div><span lang="ar" dir="rtl">${surah.arabic}</span></section><label class="breeze-reciter-label">${tr("Reciter")}<select id="breeze-reciter" aria-label="${tr("Choose a Quran reciter")}"><option value="">${tr("Daily rotation")}${' · '+tr(s.preferences.quran.reciters.length?'your reciters':'all reciters')}</option>${RECITERS.map(r=>`<option value="${r.id}" ${s.preferences.quran.reciter===r.id?'selected':''}>${r.name}</option>`).join('')}</select></label>`;}
 // Playback/history ticks don't reshuffle a browsing surface. A new catalog refresh, explicit feedback,
 // a preference change or an episode starting/finishing (Continue listening; positions alone do not) rebuilds its shelves.
 function shelfKeyFor(s,mode,entry,region){return JSON.stringify([continueListeningIds(s,mode),s.historyClearedAt||0,s.searchClearedAt||0,entry?.fetchedAt||0,s.preferences[mode],region,(s.searchHistory?.music||[]).slice(0,10),s.settings.personalization,s.settings.discovery,s.settings.allowRepeats,s.reactions,s.dismissedTracks,(s.subscriptions||[]).map(f=>f.id)]);}
 /** Re-render only when the shelves would be rebuilt, so frequent progress saves don't rewrite Home. */
 function renderIfStale(){if(disposed)return;const mode=getMode(),region=mode==='music'?getRegion():'';if(activeMode!==mode||stableShelves.get(mode)?.key!==shelfKeyFor(state(),mode,cache[mode],region))render();}
 /** 0.6.77: rebuilds the shelves from the current history even though history ticks are not in the shelf key. */
 function rebuild(){if(disposed)return;stableShelves.clear();render();}
 /** Pull to refresh and the TV's Refresh: sync the account first (history from other devices), then rebuild and refetch. */
 async function refreshHome(){try{await beforeRefresh();}catch{}if(disposed)return;stableShelves.clear();render();return refresh({force:true});}
 function render(){
  if(disposed)return;const mode=synchronizeMode(),s=state(),entry=cache[mode];actions.clear();
  const region=mode==='music'?getRegion():'';
  const choices=mode==='music'?visibleHomeGenres(s,region,22).map(g=>[g.id,g.label]):PODCAST_TOPICS,p=s.preferences[mode];
  const catalogOnly=!!globalThis.MeloNative&&mode==='music';
  const all=[...(entry?.tracks||[]),...(catalogOnly?[]:(s.knownTracks||[]))].filter(t=>t.kind===mode&&t.source!=='local-demo');
  const shelfKey=shelfKeyFor(s,mode,entry,region);
  if(stableShelves.get(mode)?.key!==shelfKey){const quick=homeQuickPicks(s,mode);stableShelves.set(mode,{key:shelfKey,quick,value:homeShelves(all,s,mode,{catalogOnly,exclude:quick.map(t=>t.id)})});}
  const quick=(stableShelves.get(mode).quick||[]).filter(t=>!hiddenFromSuggestions(t,s));
  const shelves=stableShelves.get(mode).value.map(shelf=>({...shelf,tracks:shelf.tracks.filter(t=>!hiddenFromSuggestions(t,s))})),hasTracks=shelves.some(shelf=>shelf.tracks.length)||quick.length>=4;
  const reciterIds=mode==='quran'?(p.reciter?[p.reciter]:p.reciters):[],reciterFilter=reciterIds.length?`<p class="breeze-reciter-filter" title="${tr("Titles matching your reciter selection")}">${esc(RECITERS.filter(r=>reciterIds.includes(r.id)).map(r=>r.name).join(' · '))}<button class="button ghost" data-breeze-reciter-clear>${tr("All reciters")}</button></p>`:'';
  const selected=mode==='music'?p.genres:mode==='podcasts'?p.topics:[];
  const topicTiles=mode==='quran'?'':`<section class="breeze-interests"><div class="breeze-section-head"><h2>${mode==='music'?tr('Browse genres'):tr('Browse topics')}</h2>${mode==='music'?`<button class="button ghost" data-breeze-preferences>${tr('All genres')}</button>`:''}</div><div class="breeze-topic-grid">${choices.map(([id,label],i)=>`<button class="breeze-topic breeze-topic-${i%4} ${selected.includes(id)?'selected':''}" ${mode==='music'?`data-breeze-genre="${esc(id)}"`:``} data-breeze-query="${esc(mode==='music'?(genreById(id)?.searchQuery||label+' music audio'):label+' podcast full episode')}"><strong>${esc(tr(label))}</strong>${icon(mode==='music'?'music':'mic')}</button>`).join('')}</div></section>`;
  const refreshIcon='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20 7v5h-5"/><path d="M19.2 12a7.5 7.5 0 1 0-1.9 5.1L20 15"/></svg>';
  const isTv = !!globalThis.MeloNative?.isTelevision?.() || !!element?.ownerDocument?.body?.classList?.contains('android-tv');
  const header = showHeader ? `<header class="breeze-home-header"><h1>${tr("Home")}</h1><div class="breeze-home-actions"><button class="icon-button" data-breeze-refresh ${busy?'disabled':''} title="${tr("Refresh recommendations")}" aria-label="${tr("Refresh recommendations")}">${refreshIcon}</button><button class="icon-button" data-breeze-preferences title="${tr(isTv?'Genres & interests':'Your interests')}" aria-label="${tr(isTv?'Genres & interests':'Your interests')}">${icon(isTv?'edit-interests':'settings')}</button></div></header>` : '';
  const html=`<div class="breeze-home"><div class="breeze-pull-status" data-breeze-pull-status role="status" aria-live="polite" ${busy?'data-active="true"':''}>${busy?`<i class="player-spinner"></i><span>${tr("Refreshing…")}</span>`:''}</div>${header}${mode==='podcasts'&&openPodcasts?`<div class="breeze-podcast-link"><button class="button secondary" data-breeze-shows>${icon('mic')}${tr('Your shows')}</button></div>`:''}${quickPicks(quick.length>=4?quick:[])}${mode==='quran'?quranIntro(s)+reciterFilter:''}${shelves.map(trackSection).join('')}${error?`<p class="breeze-feed-error">${esc(tr(error))} ${tr('Your saved suggestions remain available.')}</p>`:''}${topicTiles}${!hasTracks?`<div class="breeze-feed-empty">${icon(mode==='quran'?'moon':mode==='podcasts'?'mic':'music')}<h3>${busy?tr('Finding your first suggestions…'):tr('Something good starts here.')}</h3><p>${mode==='quran'?tr('Choose a surah or a reciter to explore.'):tr('Search for a favorite or choose an interest.')}</p></div>`:''}${mode==='quran'?`<section class="breeze-surah-browser"><div class="breeze-section-head"><div><h2>${tr("Browse surahs")}</h2><p>${tr("All 114 chapters")}</p></div></div><input class="breeze-surah-search" id="breeze-surah-search" type="search" value="${esc(surahFilter)}" placeholder="${tr("Find a surah…")}" aria-label="${tr("Find a surah by name or number")}"><div class="breeze-surah-grid" id="breeze-surah-grid">${surahButtons()}</div><p class="breeze-catalog-credit">${tr("Surah names and verse counts: Quran.com chapter catalog.")}</p></section>`:''}</div>`;
  if(lastMarkup!==html){
   const host=getScrollElement?.(),top=host?.scrollTop||0,scrolls=new Map([...(element.querySelectorAll?.('[data-home-shelf]')||[])].map(section=>[section.dataset.homeShelf,section.querySelector('.breeze-track-grid')?.scrollLeft||0]));
   const candidate=element.ownerDocument?.activeElement,active=candidate&&element.contains?.(candidate)?candidate:null,focusId=active?.id,start=active?.selectionStart,end=active?.selectionEnd;
   element.innerHTML=html;lastMarkup=html;
   if(globalThis.MeloNative)upgradeArtworkImages(element,'[data-home-artwork]');
   else if(globalThis.meloDesktop)upgradeArtworkImages(element,'[data-home-artwork]',640,{desktop:true});
   for(const section of element.querySelectorAll?.('[data-home-shelf]')||[]){const grid=section.querySelector('.breeze-track-grid');if(grid)grid.scrollLeft=scrolls.get(section.dataset.homeShelf)||0;}
   if(focusId){const replacement=element.ownerDocument?.getElementById(focusId);replacement?.focus?.({preventScroll:true});if(typeof start==='number')replacement?.setSelectionRange?.(start,end);}
   if(host)host.scrollTop=top;
  }
 }
 function serialSearch(query,mode,signal){const job=networkTail.catch(()=>{}).then(()=>{if(signal.aborted||disposed)throw new DOMException('Category changed','AbortError');return requestSearch(query,mode,{signal});});networkTail=job.catch(()=>{});return job;}
 function refresh({force=false}={}){
  if(disposed||!requestSearch)return Promise.resolve();const mode=synchronizeMode(),s=state(),region=mode==='music'?getRegion():'',signature=discoverySignature(s,mode,region),entry=cache[mode];
  if(!force&&entry?.signature===signature&&Date.now()-entry.fetchedAt<6*3600000)return Promise.resolve();
  if(running?.mode===mode&&running.signature===signature)return running.promise;
  request?.abort();const controller=new AbortController();request=controller;const token=++revision;busy=true;error='';render();
  let queries=homeQueries(s,mode,{catalogOnly:!!globalThis.MeloNative,region});if(mode==='quran'){const daily=dailyQuran(s);queries[0]=surahQuery(SURAHS[daily.surahNumber-1],daily.reciter);}
  const promise=(async()=>{let fresh=[];
   for(const query of queries){if(disposed||token!==revision||controller.signal.aborted||getMode()!==mode)return;
    try{const result=await serialSearch(query,mode,controller.signal);if(disposed||token!==revision||controller.signal.aborted||getMode()!==mode)return;const tracks=(result.tracks||[]).map(t=>safeTrack({...t,kind:mode})).filter(Boolean);fresh=[...new Map([...fresh,...tracks].map(t=>[t.id,t])).values()].slice(0,72);if(fresh.length){cache[mode]={tracks:fresh,fetchedAt:Date.now(),signature};remember?.(tracks);persist?.();save();render();}}
    catch(e){if(e.name==='AbortError'||token!==revision||getMode()!==mode)return;if(globalThis.MeloNative&&mode==='music'&&/does not currently offer.*category/.test(e.message||''))continue;error=e.message||tr('Suggestions could not refresh.');if(!fresh.length)break;}
   }
  })().finally(()=>{if(token===revision){busy=false;if(request===controller)request=null;if(!disposed&&getMode()===mode)render();}if(running?.promise===promise)running=null;});
  running={mode,signature,promise};return promise;
 }
 function showPreferences(){
  if(!modal)return;const mode=getMode(),s=state(),p=s.preferences[mode],region=mode==='music'?getRegion():'',choices=mode==='music'?MUSIC_GENRES:mode==='podcasts'?PODCAST_TOPICS:RECITERS.map(r=>[r.id,r.name]);
  const selected=new Set(mode==='music'?p.genres:mode==='podcasts'?p.topics:p.reciters),names=mode==='music'?p.artists:mode==='podcasts'?p.shows:[];
  const chip=([id,label])=>`<button class="breeze-preference-chip ${selected.has(id)?'active':''}" data-breeze-pref="${id}" aria-pressed="${selected.has(id)}">${esc(tr(label))}</button>`;
  const musicChips=()=>{
   const groups=groupedPreferenceGenres(region);
   return [
    groups.regional.length?`<p class="breeze-pref-group-label">${tr('In your region')}</p><div class="breeze-preference-chips">${groups.regional.map(g=>chip([g.id,g.label])).join('')}</div>`:'',
    `<p class="breeze-pref-group-label">${tr('Popular genres')}</p><div class="breeze-preference-chips">${groups.core.map(g=>chip([g.id,g.label])).join('')}</div>`,
    `<p class="breeze-pref-group-label">${tr('International')}</p><div class="breeze-preference-chips">${groups.international.map(g=>chip([g.id,g.label])).join('')}</div>`,
    groups.otherRegional.length?`<p class="breeze-pref-group-label">${tr('Regional styles')}</p><div class="breeze-preference-chips">${groups.otherRegional.map(g=>chip([g.id,g.label])).join('')}</div>`:''
   ].join('');
  };
  modal(mode==='quran'?tr('Voices you like to return to'):mode==='podcasts'?tr('A few things you are curious about'):tr('A little more your kind of music'),`<p class="form-hint">${tr("Choose as many or as few as you like. You can change these anytime.")}</p>${mode==='music'?musicChips():`<div class="breeze-preference-chips">${choices.map(chip).join('')}</div>`}${mode==='quran'?`<p class="form-hint">${tr("Suggestions show titles naming your selected reciters, including when personalization is off. Leave every chip off to explore all ten. A fixed reciter on Quran home takes precedence. Search metadata does not verify an upload’s reciter.")}</p>`:`<label class="field">${mode==='music'?tr('Artists you like'):tr('Shows or creators you follow')}<textarea id="breeze-preference-names" rows="3" placeholder="${tr("One per line, or separated by commas")}">${esc(names.join('\n'))}</textarea></label><p class="form-hint">${mode==='music'?tr('Genre tiles play music and playlists for each style.'):tr('These are YouTube searches for shows and topics. They do not subscribe to an RSS feed.')}</p>`}<section class="settings-section"><h3>${tr("Discovery & repetition")}</h3><label class="field">${tr("How adventurous?")}<select id="breeze-discovery-mode">${[['familiar',tr('More familiar')],['balanced',tr('Balanced')],['discover',tr('More discovery')]].map(([id,label])=>`<option value="${id}" ${(s.settings.discovery||'balanced')===id?'selected':''}>${tr(label)}</option>`).join('')}</select></label><label class="setting-row"><span><strong>${tr("Allow previously played suggestions")}</strong><small>${tr("Completed podcast episodes stay marked separately. Manual replay is always available.")}</small></span><input type="checkbox" class="switch" id="breeze-allow-repeats" ${s.settings.allowRepeats!==false?'checked':''}></label><p class="form-hint">${tr("These controls apply to suggestions. Personalization can still be switched off in Settings.")}</p></section><div class="modal-footer"><button class="button secondary" id="breeze-preference-cancel">${tr("Cancel")}</button><button class="button primary" id="breeze-preference-save">${tr("Save interests")}</button></div>`);
  document.querySelectorAll('[data-breeze-pref]').forEach(button=>button.onclick=()=>{const id=button.dataset.breezePref;if(selected.has(id))selected.delete(id);else selected.add(id);button.classList.toggle('active',selected.has(id));button.setAttribute('aria-pressed',String(selected.has(id)));});
  document.getElementById('breeze-preference-cancel').onclick=closeModal;
  document.getElementById('breeze-preference-save').onclick=()=>{const latest=state(),value=latest.preferences[mode];if(mode==='quran')value.reciters=[...selected];else{const entries=(document.getElementById('breeze-preference-names')?.value||'').split(/\n|,/).map(t=>t.trim().slice(0,100)).filter(Boolean).slice(0,20);if(mode==='music'){value.genres=[...selected];value.artists=[...new Set(entries)];}else{value.topics=[...selected];value.shows=[...new Set(entries)];}}latest.settings.discovery=document.getElementById('breeze-discovery-mode').value;latest.settings.allowRepeats=document.getElementById('breeze-allow-repeats').checked;persist?.();onPreferencesChange();closeModal();render();refresh({force:true});toast(tr('Your interests have been saved.'));};
 }
 const click=safeAction(async event=>{const target=event.target.closest('[data-breeze-play],[data-breeze-menu],[data-breeze-queue],[data-breeze-query],[data-breeze-surah],[data-breeze-daily],[data-breeze-preferences],[data-breeze-refresh],[data-breeze-shows],[data-breeze-reciter-clear]');if(!target||!element.contains(target))return;if(target.hasAttribute('data-breeze-reciter-clear')){const p=state().preferences.quran;p.reciter='';p.reciters=[];persist?.();onPreferencesChange();render();return refresh({force:true});}if(target.hasAttribute('data-breeze-shows'))return openPodcasts?.();if(target.hasAttribute('data-breeze-preferences'))return showPreferences();if(target.hasAttribute('data-breeze-refresh'))return refresh({force:true});if(target.dataset.breezeGenre)return search?.(genreById(target.dataset.breezeGenre)?.label||'Music',{genre:target.dataset.breezeGenre});if(target.dataset.breezeQuery)return search?.(target.dataset.breezeQuery);if(target.dataset.breezeSurah||target.dataset.breezeDaily){const id=Number(target.dataset.breezeSurah||target.dataset.breezeDaily),surah=SURAHS[id-1];if(surah)return search?.(surahQuery(surah,dailyQuran(state()).reciter));return;}const key=target.dataset.breezePlay??target.dataset.breezeMenu??target.dataset.breezeQueue,item=actions.get(key);if(!item)return;if(target.hasAttribute('data-breeze-play'))return;if(target.hasAttribute('data-breeze-menu'))return menu?.(item.track);if(target.hasAttribute('data-breeze-queue'))return enqueueTracks?.([item.track]);return play?.(item.track,item.list,item.index);});
 const input=event=>{if(event.target.id==='breeze-surah-search'){surahFilter=event.target.value;const list=element.querySelector('#breeze-surah-grid');if(list)list.innerHTML=surahButtons();}};
 const change=event=>{if(event.target.id==='breeze-reciter'){state().preferences.quran.reciter=event.target.value;persist?.();onPreferencesChange();render();refresh({force:true});}};
 const unbindGestures=bindTrackGestures(element,{rowSelector:'[data-breeze-play]',indexFor:row=>row.dataset.breezePlay,queueSelector:null,ignoreSelector:'[data-breeze-queue],[data-breeze-menu]',play:key=>{const item=actions.get(key);if(item)void safeAction(()=>play?.(item.track,item.list,item.index))();},enqueue:enqueueTracks?key=>{const item=actions.get(key);if(item)void safeAction(()=>enqueueTracks([item.track]))();}:undefined});
 element.addEventListener('click',click);element.addEventListener('input',input);element.addEventListener('change',change);
 const tvMenu=event=>{const key=event.detail?.key;const item=key!=null?actions.get(String(key)):null;if(item)menu?.(item.track);};
 element.addEventListener('breeze:tv-menu',tvMenu);
 const unbindRefresh=bindPullToRefresh({element,getScrollElement,enabled:()=>!disposed&&!busy&&!element.classList?.contains('hidden'),refresh:refreshHome,onProgress:({distance,ready,refreshing})=>{const indicator=element.querySelector?.('[data-breeze-pull-status]');if(!indicator)return;const visible=refreshing||distance>0||busy;indicator.dataset.active=String(visible);indicator.style.height=distance>0?`${Math.min(54,distance*.5)}px`:'';indicator.textContent=refreshing||busy?tr('Refreshing…'):ready?tr('Release to refresh'):distance?tr('Pull to refresh'):'';}});
 return {render,renderIfStale,rebuild,refreshHome,refresh,showPreferences,destroy(){disposed=true;revision++;request?.abort();unbindGestures();unbindRefresh();element.removeEventListener('click',click);element.removeEventListener('input',input);element.removeEventListener('change',change);element.removeEventListener('breeze:tv-menu',tvMenu);}};
}
