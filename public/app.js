import {MUSIC_GENRES,GENRES,REGION_OPTIONS,resolveRegion,genreById,TIMER_PRESETS,QUALITIES,PODCAST_SPEEDS,CROSSFADE_OPTIONS,normalizeCrossfadeSeconds,EQUALIZER_BANDS,EQUALIZER_BAND_LABELS,EQUALIZER_PRESETS,EQUALIZER_PRESET_LABELS,normalizePodcastSpeed,formatPlaybackSpeed,normalizeEqualizer,normalizeOpeningAnimation,validateState,ensurePreferenceState,recommend,recommendationReason,timerDeadline,formatTime,parseYoutube,safeTrack,recordListening as recordListeningSignal,recordSearchHistory,recommendationQueries,reciterForTrack,isModeEnabled,firstEnabledMode} from './domain.js';
import {AUTOEQ_PRESETS,findAutoEqPreset,searchAutoEqPresets} from './autoeq-presets.js';
import {detectGenreQuery,rankGenreMusicTracks} from './genres.js';
import {createSearchHelper} from './search-helper.js';
import {mergeKnownTitleMatches} from './search-typos.js';
import {bindTrackGestures} from './track-gestures.js';
import {bindSwipeRemove,swipeRemoveRow} from './queue-gestures.js';
import {createOffline} from './offline-ui.js';
import {createAndroidUpdates} from './android-updates.js';
import {createDiscovery} from './discovery.js';
import {createQueuePanel} from './queue-panel.js';
import {captureConsole,createLogRing,redactReport} from './bug-report.js';
import {queueEntry,normalizeQueue,editQueue,queueSections,uniqueAutoplaySuggestions,playEntryNow,trackKind} from './queue-model.js';
import {librarySnapshot,availableOfflineTracks} from './library-model.js';
import {createLibrary} from './library-ui.js';
import {bindSeekRange} from './seek-control.js';
import {installArtworkFallbacks,upgradeArtworkImages,largeArtworkCandidates} from './artwork.js';
import {loadKnownArtists,rememberArtist,forgetKnownArtists} from './known-artists.js';
import {cleanCatalogEntity,cleanCatalogHeader,searchLocalLibrary,catalogTrackDetail,trackArtistRef,trackAlbumRef,matchingArtist,matchingArtists,playlistMatches,withTopResult} from './catalog-ui.js';
import {createCloudAccount} from './cloud-account.js';
import {createDeviceConnect} from './devices.js';
import {createTogether} from './together.js';
import {createPodcasts} from './podcasts-ui.js';
import {createNowPlaying,bindPlayerSwipeDown} from './now-playing.js';
import {createLyricsController} from './lyrics.js';
import {catalogPageModel,renderCatalogHero,renderTopSongsHead,renderCatalogShelves,visibleCatalogTracks} from './catalog-pages.js';
import {createNavigation} from './navigation.js';
import {eligibleAutoplayTracks,tasteArtists,orderByTaste,mixSeedTracks,interleaveTracks,autoplayAnchorIndex} from './autoplay-candidates.js';
import {LANGUAGE_OPTIONS, t as tr, countLabel, loadLanguagePack, setLanguage, getLanguage, localizeStatic} from './i18n.js';
import {ACCENT_PRESETS, normalizeAccent, resolveAccentTokens, normalizeAmbientRgb, extractAmbientRgbFromImage, ambientTintValues, rgbToHex} from './artwork-tint.js';
// 0.6.68: the TV screensaver (tv-navigation.js, a classic script) asks for the same large artwork as the player.
window.__breezeArtworkCandidates=track=>largeArtworkCandidates(track,900);

const icons={
'edit-interests':'<path d="M12 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-7"/><path d="M16 5a2.12 2.12 0 0 1 3 3l-7.5 7.5L7 17l1.5-4.5Z"/>',
report:'<path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2Z"/><path d="M12 7v4M12 14h.01"/>',home:'<path d="m3 10 9-7 9 7v11h-6v-7H9v7H3Z"/>',expand:'<path d="M8 3H3v5M16 3h5v5M21 16v5h-5M8 21H3v-5"/>',scan:'<path d="M8 3H3v5M16 3h5v5M21 16v5h-5M8 21H3v-5M8 8h3v3H8zM14 8h3v3h-3zM8 14h3v3H8zM14 14h3v3h-3z"/>',play:'<path d="m9 5 11 7-11 7z"/>',pause:'<path d="M8 5v14M16 5v14"/>',next:'<path d="m5 5 10 7-10 7zM19 5v14"/>',previous:'<path d="m19 5-10 7 10 7zM5 5v14"/>',heart:'<path d="M20.8 4.6a5.5 5.5 0 0 0-7.8 0L12 5.7l-1.1-1.1a5.5 5.5 0 0 0-7.8 7.8L12 21l8.8-8.6a5.5 5.5 0 0 0 0-7.8Z"/>',dislike:'<path d="M10 15H5a2 2 0 0 1-2-2l2-8a2 2 0 0 1 2-1h10v10l-5 7c-3 0-1-6-2-6ZM17 4h4v10h-4"/>',search:'<circle cx="10.5" cy="10.5" r="6.5"/><path d="m16 16 5 5"/>',plus:'<path d="M12 5v14M5 12h14"/>',close:'<path d="m6 6 12 12M6 18 18 6"/>',menu:'<path d="M4 6h16M4 12h16M4 18h16"/>',wave:'<path d="M3 10v4M7 6v12M12 3v18M17 7v10M21 10v4"/>',music:'<path d="M9 18V5l12-2v13M9 8l12-2"/><ellipse cx="6" cy="18" rx="3" ry="3"/><ellipse cx="18" cy="16" rx="3" ry="3"/>',sun:'<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M2 12h2M20 12h2M5 5l1.5 1.5M17.5 17.5 19 19M5 19l1.5-1.5M17.5 6.5 19 5"/>',moon:'<path d="M21 13a9 9 0 0 1-10-10 9 9 0 1 0 10 10Z"/>',cloud:'<path d="M6 18a5 5 0 0 1-1-10 7 7 0 0 1 13-1 5.5 5.5 0 0 1 0 11Z"/>',settings:'<path d="M19.21,9.02 L21.52,10.15 L21.52,13.85 L19.21,14.98 L19.21,14.98 L20.04,17.42 L17.42,20.04 L14.98,19.21 L14.98,19.21 L13.85,21.52 L10.15,21.52 L9.02,19.21 L9.02,19.21 L6.58,20.04 L3.96,17.42 L4.79,14.98 L4.79,14.98 L2.48,13.85 L2.48,10.15 L4.79,9.02 L4.79,9.02 L3.96,6.58 L6.58,3.96 L9.02,4.79 L9.02,4.79 L10.15,2.48 L13.85,2.48 L14.98,4.79 L14.98,4.79 L17.42,3.96 L20.04,6.58 L19.21,9.02Z"/><circle cx="12" cy="12" r="3.3"/>',library:'<path d="M4 4v16M9 4v16M14 4l5 16M20 4l3 16"/>',mic:'<rect x="9" y="2" width="6" height="13" rx="3"/><path d="M5 10v2a7 7 0 0 0 14 0v-2M12 19v3M8 22h8"/>',shuffle:'<path d="M3 5h2c5 0 8 14 13 14h3M17 15l4 4-4 4M3 19h2c2 0 4-3 6-7M15 7c1-1 2-2 3-2h3M17 1l4 4-4 4"/>',repeat:'<path d="m17 2 4 4-4 4M3 11V8a2 2 0 0 1 2-2h16M7 22l-4-4 4-4M21 13v3a2 2 0 0 1-2 2H3"/>',more:'<circle cx="5" cy="12" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/>',clock:'<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',timer:'<circle cx="12" cy="13" r="8"/><path d="M9 2h6M12 5V2M12 9v5l3 1M18 5l2-2"/>',queue:'<path d="M3 5h18M3 10h18M3 15h10M17 14v8m-3-5 3-3 3 3"/>',volume:'<path d="m11 5-6 4H2v6h3l6 4ZM15 8a6 6 0 0 1 0 8M18 5a10 10 0 0 1 0 14"/>',sparkles:'<path d="m12 3 2.5 6.5L21 12l-6.5 2.5L12 21l-2.5-6.5L3 12l6.5-2.5ZM20 2v4M18 4h4"/>',import:'<path d="M12 3v12m-5-5 5 5 5-5M4 16v5h16v-5"/>',check:'<path d="m5 12 4 4 10-10"/>',trash:'<path d="M3 6h18M9 6V3h6v3M5 6l1 15h12l1-15M10 10v7M14 10v7"/>',lyrics:'<path d="M4 6h16M4 12h12M4 18h9"/><circle cx="18" cy="17" r="2.5"/><path d="M20.5 17V10"/>',equalizer:'<path d="M4 21v-7M4 10V3M12 21v-9M12 8V3M20 21v-5M20 12V3M1 14h6M9 8h6M17 16h6"/>',devices:'<rect x="2" y="4" width="14" height="10" rx="2"/><path d="M6 18h6M9 14v4"/><rect x="17" y="9" width="5" height="9" rx="1.5"/>',users:'<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87"/><path d="M16 3.13a4 4 0 0 1 0 7.75"/>'};
const $=id=>document.getElementById(id);
// 0.6.46: recent warnings, errors and error messages shown to the listener, for "Report a problem". Memory only.
const interfaceLog=captureConsole(createLogRing(400));
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const icon=(name)=>`<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${icons[name]||icons.music}</svg>`;
function hydrate(root=document){root.querySelectorAll('[data-icon]').forEach(e=>e.innerHTML=icon(e.dataset.icon));}
installArtworkFallbacks({icon});
const demo=[['first-light','First light'],['slow-orbit','Slow orbit'],['afterglow','Afterglow']].map(([id,title])=>({id,title,artist:'Breeze studio',duration:36,thumbnail:'',url:`/audio/${id}.wav`,source:'local-demo',kind:'music'}));
const defaults={version:1,playlists:[{id:'evening',name:'Evening, unhurried.',description:'A little less noise. A little more of what you love.',color:0,tracks:demo},{id:'focus',name:'A place to focus',description:'One thing at a time. Build your own focus collection.',color:1,tracks:[]}],reactions:{},knownTracks:demo,history:[],settings:{theme:'light',accent:'breeze',oledArtworkTint:false,liquidGlassSearch:true,openingAnimation:'wave',quality:'high',personalization:true,autoplay:true,lockScreenPlayer:true,musicRegion:'auto',volume:.7,podcastSpeed:1,crossfadeSeconds:0,equalizer:{enabled:false,preset:'flat',bands:[0,0,0,0,0,0,0,0,0,0]},appLanguage:'system',cloudFolderEnabled:false,enabledModes:{music:true,podcasts:true,quran:false}}};
let state;try{const saved=localStorage.getItem('melo.library.v1');state=validateState(saved?JSON.parse(saved):structuredClone(defaults));}catch{state=validateState(structuredClone(defaults));}
let modalStack=[];
let modalCleanup=null,searchAbort=null,autoplayLookup=null,modeChangeSeq=0,nativeModeTransition=0,searchHelper=null;
let preparing=false,currentQualityLabel='',backupFailureShown=false,playbackPhase='idle',activePlayPromise=null,eqHardwareAvailable=true;
let currentView='home',mode=firstEnabledMode(state),searchTracks=[],searchTitle='',queue=[],queueIndex=-1,current=null,playing=false,loading=false,currentTime=0,currentDuration=0,shuffle=false,repeat='off',pendingRepeatSeq=0,pendingShuffleSeq=0,deadline=null,health={},sessionToken='',requestId=0,searchSeq=0,playSeq=0,backupTimer=null,modalReturnFocus=null;
let logoTapCount=0,logoTapTimer=null,categoriesUnlocked=false;
let remoteSessionKey='',remoteSessionBase=null,seekControl=null,queuePanel=null,queueRevision=0,cloudAccount=null,deviceConnect=null,together=null,nowPlaying=null,navigation=null,seekEditing=false,seekApplying=false,seekPreview=0,preparationAllowed;
let searchScope='catalog',searchType='songs',searchVersions='standard',searchEntities=[],catalogPage=null,searchTrail=[],searchNotice='',searchSource='',searchHeader=null,catalogSongsExpanded=false,searchTop=null;
const lastSearches=new Map();
let library=null,discovery=null,offline=null,podcasts=null,nativeReady=false,nativePlaybackTask=null,lastNativeQueueRevision=-1,nativeSettingsSeq=0,offlineLibraryKey='',searchCursor=null,searchQuery='',searchMoreLoading=false,searchMoreError='',searchMoreAbort=null,localSessionTask=null;
const native=!!window.MeloNative;
// The Windows audio pipeline is only fetched on Windows (started early, used below); Android plays through the native service.
const desktopPlayerModule=native?null:import('./desktop-player.js');
const windows=!native&&!!window.meloDesktop;
const television = native && (window.MeloNative.isTelevision?.() === true || document.body.classList.contains('android-tv'));
const androidPhone = native && !television;
const params=new URLSearchParams(location.search);
let hostLanguage=window.MeloNative?.systemLanguage?.();
if(window.meloDesktop?.systemLanguage){
 hostLanguage=await window.meloDesktop.systemLanguage().catch(()=>null);
}

async function applyLanguage(){
 await loadLanguagePack(state.settings.appLanguage,hostLanguage||navigator.language).catch(()=>{});
 const changed=setLanguage(state.settings.appLanguage,hostLanguage||navigator.language);
 window.MeloNative?.setAppLanguage?.(state.settings.appLanguage);
 document.documentElement.lang=getLanguage();
 if(changed)localizeStatic();
 return changed;
}

async function refreshLanguage(){
 if(!await applyLanguage())return;
 setModeDisplay(mode);
 renderDrawer();
 updatePlayerEntry();
 renderMain();
 renderPlayer();
 renderTimer();
}

await applyLanguage();
hydrate();
// Old pairing links carried ?pair=…&remote=1; drop them so they never linger in history.
if(params.has('pair')||params.has('remote'))history.replaceState(null,'',location.pathname);
const pending=new Map();
window.__nativeReply=msg=>{if(typeof msg==='string'){try{msg=JSON.parse(msg);}catch{return;}}const p=pending.get(msg.id);if(p){clearTimeout(p.timer);pending.delete(msg.id);msg.error?p.reject(new Error(typeof msg.error==='string'?msg.error:msg.error.message||tr('Native action failed'))):p.resolve(msg.result);}};
const playbackRequests = new Set(['play','resume','pause','next','stop','seek','volume','playback']);
const startPlaybackRequests = new Set(['play','resume','next']);
function nativeTimeoutError(action) {
 if(playbackRequests.has(action)){
  let snapshot;
  // This reads the last published player state without waiting for the command bridge.
  try { snapshot=JSON.parse(window.MeloNative.playbackSnapshot?.()||'null'); } catch {}
  if(snapshot?.playing??playing){
   const error=new DOMException('Audio is still playing.', 'AbortError');
   if(snapshot?.type==='playback')error.playbackSnapshot=snapshot;
   return error;
  }
  if(startPlaybackRequests.has(action))return new Error(tr('The Android player did not respond. Please try again.'));
 }
 return new Error(tr('The request timed out. Please try again.'));
}
function nativeCall(action,payload={}) {
 return new Promise((resolve,reject)=>{
  const id=String(++requestId);
  const timer=setTimeout(()=>{pending.delete(id);reject(nativeTimeoutError(action));},120000);
  pending.set(id,{resolve,reject,timer});
  window.MeloNative.request(JSON.stringify({id,action,payload}));
 });
}
async function ensureLocalSession(){
 if(native||sessionToken)return;
 if(!localSessionTask)localSessionTask=fetch('/api/session').then(async response=>{const data=await response.json();if(!response.ok)throw new Error(data.error||tr('The player could not connect to its local library.'));sessionToken=data.token;}).finally(()=>{localSessionTask=null;});
 return localSessionTask;
}
async function api(path,body,options={}){
 if(path!=='/api/session')await ensureLocalSession();
 const send=()=>fetch(path,{...options,headers:{...(sessionToken?{Authorization:`Bearer ${sessionToken}`} :{}),...(body?{'Content-Type':'application/json'}:{})},method:body?'POST':'GET',...(body?{body:JSON.stringify(body)}:{})});
 let res=await send();
 if(res.status===401&&!native&&path!=='/api/session'){sessionToken='';await ensureLocalSession();res=await send();}
 const d=await res.json();if(res.status===409&&options.allowConflict)return {...d,status:409};if(!res.ok)throw new Error(d.error||tr('Request failed ({status})',{status:res.status}));return d;
}
// 0.6.59: hot paths (a skip, a song change) save the whole library once, shortly after, instead of 2-3 times
// on the tap itself (the 0.6.55 trace: 0.3-2 s per song change). Any direct persist() covers a pending one,
// and leaving the app saves at once.
var persistSoonTimer=0,persistSoonActiveSync=false;
function persistSoon({passiveCloudSync=false}={}){if(!passiveCloudSync)persistSoonActiveSync=true;if(persistSoonTimer)return;persistSoonTimer=setTimeout(()=>{const passive=!persistSoonActiveSync;persistSoonTimer=0;persistSoonActiveSync=false;persist({passiveCloudSync:passive});},1500);}
function flushPersistSoon(){if(persistSoonTimer){const passive=!persistSoonActiveSync;persistSoonTimer=0;persistSoonActiveSync=false;persist({passiveCloudSync:passive});}}
function persist(options={}){if(persistSoonTimer){clearTimeout(persistSoonTimer);persistSoonTimer=0;}persistSoonActiveSync=false;try{localStorage.setItem('melo.library.v1',JSON.stringify(state));}catch{toast(tr('Your device storage is full. Export a backup to keep your library.'),'error');}if(!options.fromCloudSync)cloudAccount?.onLocalChange({passive:!!options.passiveCloudSync});if(state.settings.cloudFolderEnabled&&!native){clearTimeout(backupTimer);backupTimer=setTimeout(()=>api('/api/backup',{state}).then(()=>{backupFailureShown=false;}).catch(e=>{if(!backupFailureShown){backupFailureShown=true;toast(tr('Synced-folder backup failed: {error}',{error:e.message}),'error');}}),2000);}}
function toast(message,type=''){if(type==='error')interfaceLog.add('SHOWN',tr(message));const e=document.createElement('div');e.className=`toast ${type}`;e.textContent=tr(message);$('toasts').replaceChildren(e);setTimeout(()=>e.remove(),type==='error'?5000:2200);}
function action(fn){return async e=>{try{await fn(e);}catch(err){
 if(err.name!=='AbortError')toast(err.message||tr('Something went wrong. Please try again.'),'error');
}};}
function recordNavigation(){navigation?.record();}
function routeSnapshot(){const search=currentView==='search'?searchSnapshot():null,podcast=podcasts?.snapshot();return {key:JSON.stringify([mode,currentView,search?.query,search?.scope,search?.type,search?.versions,search?.page?.id,currentView==='podcasts'?podcast?.selected?.id:null]),view:currentView,mode,search,podcast,sort:$('sort-select').value,scroll:$('main-panel').scrollTop};}
function restoreRoute(value){
 cancelSearch();const targetMode=isModeEnabled(state,value.mode)?value.mode:firstEnabledMode(state);setModeDisplay(targetMode);currentView=(!isModeEnabled(state,value.mode)&&value.view==='podcasts')?'home':value.view;$('sort-select').value=value.sort||'custom';
 if(value.search){const s=value.search;searchQuery=s.query;searchTitle=s.title;searchTracks=[...s.tracks];searchEntities=[...s.entities];searchCursor=s.cursor;searchScope=s.scope;searchType=s.type;searchVersions=s.versions;catalogPage=s.page;searchNotice=s.notice;searchSource=s.source;searchTop=s.top||null;searchTrail=s.trail;$('search-input').value=searchQuery;}
 podcasts?.restore(value.podcast);$('error-banner').classList.add('hidden');renderMain();$('main-panel').scrollTop=value.scroll||0;const seq=searchSeq;requestAnimationFrame(()=>{if(seq===searchSeq)$('main-panel').scrollTop=value.scroll||0;});
}
function themeChoicesList(){return television?[['dark',tr('Dark')],['oled',tr('OLED black')]]:[['light',tr('Light')],['dark',tr('Dark')],...(native?[['oled',tr('OLED black')]]:[]),['system',tr('System')]];}
function applyThemeChoice(choice){state.settings.theme=choice;persist();setTheme();}
function renderDrawer(){
 const account=cloudAccount?.getStatus?.();
 const avatarChar=account?.signedIn?((account.user?.displayName||account.user?.email||'B').trim().slice(0,1).toUpperCase()):'G';
 if($('drawer-account-avatar'))$('drawer-account-avatar').textContent=avatarChar;
 if($('topbar-account')){$('topbar-account').textContent=avatarChar;$('topbar-account').title=account?.signedIn?(account.user?.displayName||account.user?.email):tr('Local profile · no account needed');}
 if($('drawer-account-name'))$('drawer-account-name').textContent=account?.signedIn?(account.user?.displayName||account.user?.email):tr('Local profile');
 if($('drawer-account-status')){
  $('drawer-account-status').textContent=account?.signedIn?(account.syncState==='syncing'?tr('Syncing…'):account.syncState==='offline'?tr('Offline'):tr('Cloud sync on')):tr('Sign in to sync');
 }
 const versionEl=$('drawer-version');
 if(versionEl)versionEl.textContent=`breeze. · ${health.version||(native?'0.6.32':'0.6.3')}`;
}
function updateNavigationControls(){if(!$('nav-back'))return;const modalOpen=!$('modal-backdrop').classList.contains('hidden'),drawerOpen=document.body.classList.contains('drawer-open');$('nav-back').disabled=!(modalOpen||queuePanel?.isOpen||nowPlaying?.isOpen||drawerOpen||document.body.classList.contains('library-open')||navigation?.canBack);$('nav-forward').disabled=modalOpen||drawerOpen||!!queuePanel?.isOpen||!!nowPlaying?.isOpen||!(navigation?.canForward);}
function syncLayers(){const modalOpen=!$('modal-backdrop').classList.contains('hidden'),queueOpen=!!queuePanel?.isOpen,playerOpen=!!nowPlaying?.isOpen,drawerOpen=document.body.classList.contains('drawer-open');document.querySelector('.app-shell').inert=modalOpen||queueOpen||playerOpen||drawerOpen;const drawer=$('app-drawer');if(drawer)drawer.inert=!drawerOpen||modalOpen||queueOpen||playerOpen;const player=document.getElementById('breeze-now-playing');if(player)player.inert=modalOpen||queueOpen;const queueLayer=document.querySelector('.breeze-queue-backdrop');if(queueLayer)queueLayer.inert=modalOpen;updateNavigationControls();}
function setDrawerOpen(open,{restoreFocus=true}={}){const next=!!open;document.body.classList.toggle('drawer-open',next);const drawer=$('app-drawer'),toggle=$('menu-toggle');if(drawer){drawer.inert=!next;drawer.setAttribute('aria-hidden',String(!next));}if(toggle)toggle.setAttribute('aria-expanded',String(next));if(next)renderDrawer();syncLayers();if(next)$('drawer-close')?.focus();else if(restoreFocus&&toggle&&toggle.offsetParent!==null)toggle.focus();}
function setLibraryOpen(open){document.body.classList.toggle('library-open',!!open);renderLibrary();updateNavigationControls();if(open)$('library-close').focus();else $('library-toggle').focus();}
/** 0.6.46: the radio a song belongs to is the song that started it; a song the listener picks starts its own. */
function autoplayChain(track){return track?.autoplayChain||track?.id||'';}
/** Suggestions follow the last song the listener queued themself, or the playing song if none is queued.
 *  0.6.65: a suggestion moved into Up next does not count, so taking one keeps the rest. */
function autoplayAnchor(){const at=autoplayAnchorIndex(queue,queueIndex),anchor=at>queueIndex?queue[at]:current;return officialAutoplayAnchor(anchor,at);}
// 0.6.59 (mirrors NativeAutoplay.officialAnchor): a fan upload or video has no usable radio, so suggestions keep
// following the most recent official song at or before it, and the ones already queued are not dropped.
function isOfficialSong(t){const c=t?.catalog;return t?.kind==='music'&&c?.provider==='youtube-music'&&c?.recordingType==='audio'&&/^(art-track|catalog-song)$/.test(c?.evidence||'');}
function officialAutoplayAnchor(anchor,at){if(!anchor||(anchor.kind||'music')!=='music'||isOfficialSong(anchor))return anchor;for(let i=Math.min(at-1,queue.length-1);i>=0;i--)if(isOfficialSong(queue[i]))return queue[i];return anchor;}
// 0.6.66: on Android the native player decides which suggestions follow which radio (it lets them wait a minute
// after an addition), so the page only drops disliked or ineligible ones there.
function pruneAutoplayQueue(){const chain=autoplayChain(autoplayAnchor()),choices=eligibleAutoplayTracks(queueSections(queue,queueIndex,current).suggestions,current?.kind||mode);const allowed=new Set(choices.filter(t=>!hasNegativeFeedback(t)&&(!current||native||t.autoplayChain===chain)).map(t=>t.queueId));queue=queue.filter((t,i)=>i<=queueIndex||t.queueOrigin!=='autoplay'||allowed.has(t.queueId));}
function navigateBack(){if(typeof window.__breezeTvWakeAmbient==='function'&&window.__breezeTvWakeAmbient())return true;if(closeMaterialMenu())return true;if(!$('modal-backdrop').classList.contains('hidden')){closeModal();return true;}if(queuePanel?.isOpen){queuePanel.close();return true;}if(nowPlaying?.isOpen){if(nowPlaying.closeLyricsIfOpen?.())return true;nowPlaying.close();return true;}if(document.body.classList.contains('drawer-open')){setDrawerOpen(false);return true;}if(document.body.classList.contains('library-open')){setLibraryOpen(false);return true;}return navigation?.back()||false;}
function navigateForward(){if(!$('modal-backdrop').classList.contains('hidden')||document.body.classList.contains('drawer-open')||queuePanel?.isOpen||nowPlaying?.isOpen||document.body.classList.contains('library-open'))return false;return navigation?.forward()||false;}
window.__breezeBack=()=>navigateBack();
function applyLocalProgress(value){
 if(!value||typeof value!=='object')return;
 const incoming=validateState({...state,resume:value.resume||{},completedEpisodes:value.completedEpisodes||{},knownTracks:(value.tracks||[]).map(safeTrack).filter(Boolean)});let changed=false;
 for(const [id,progress] of Object.entries(incoming.resume)){if(progress.updatedAt>=(state.resume[id]?.updatedAt||0)){state.resume[id]=progress;changed=true;}}
 for(const [id,at] of Object.entries(incoming.completedEpisodes)){if(at>(state.completedEpisodes[id]||0)){state.completedEpisodes[id]=at;changed=true;}if(state.resume[id]&&at>=state.resume[id].updatedAt){delete state.resume[id];changed=true;}}
 if(incoming.knownTracks.length){remember(incoming.knownTracks);changed=true;}if(changed){persist();if(currentView==='podcasts')podcasts?.render();else if(currentView==='home')discovery?.renderIfStale();renderPlayer();} // 0.6.71: keeps Continue listening current
}
function isPodcastTrack(t){return !!t&&(t.kind==='podcasts'||t.source==='podcast');}
function syncDesktopPlaybackRate(){const audio=$('audio');if(!audio||native)return;const target=isPodcastTrack(current)?normalizePodcastSpeed(state.settings.podcastSpeed):1;if(Math.abs(audio.playbackRate-target)>0.001)audio.playbackRate=target;}
async function setPodcastSpeed(rate){const speed=normalizePodcastSpeed(rate);state.settings.podcastSpeed=speed;if(native)await nativeCall('podcastSpeed',{value:speed});else syncDesktopPlaybackRate();persist();nowPlaying?.render();const sel=$('settings-podcast-speed');if(sel)sel.value=String(speed);}
function activeQueueMode(){return together?.isActive?.()?null:mode;}
function effectivePlayback(){
 if(deviceConnect?.isControllingRemote()){
  const rp=deviceConnect.getRemotePlayback();
  if(rp){
   return {
    isRemote:true,
    remoteDeviceName:rp.deviceName||'',
    track:rp.track||null,
    queue:Array.isArray(rp.queue)?rp.queue:[],
    queueIndex:Number.isInteger(rp.queueIndex)?rp.queueIndex:-1,
    playing:!!rp.playing,
    preparing:!!rp.loading,
    playbackPhase:rp.loading?'buffering':rp.playing?'playing':rp.track?'paused':'idle',
    currentTime:Number(rp.currentTime)||0,
    duration:Number(rp.duration)||0,
    volume:Number.isFinite(Number(rp.volume))?Number(rp.volume):0.7,
    shuffle:!!rp.shuffle,
    repeat:['off','all','one'].includes(rp.repeat)?rp.repeat:'off',
    autoplay:rp.autoplay!==false,
    queueRevision:Number(rp.queueRevision)||0
   };
  }
 }
 return {
  isRemote:false,
  remoteDeviceName:'',
  track:current,
  queue,
  queueIndex,
  playing,
  preparing,
  playbackPhase,
  currentTime,
  duration:currentDuration,
  volume:Number($('volume')?.value??state.settings.volume??0.7),
  shuffle,
  repeat,
  autoplay:state.settings.autoplay,
  queueRevision
 };
}
async function seekByDelta(deltaSeconds){
 const ep=effectivePlayback();
 if(!ep.track||!Number.isFinite(deltaSeconds))return;
 if(ep.isRemote){
  const limit=ep.duration>0?ep.duration:Infinity;
  const target=Math.max(0,Math.min(limit,(Number(ep.currentTime)||0)+deltaSeconds));
  deviceConnect.sendCommand('seek',{seconds:target});
  return;
 }
 if(together?.isActive()&&!together.isHost()){if(!together.canControlPlayback()){toast(tr('Playback control is limited to the host.'),'error');return;}const nextPos=Math.max(0,Math.min(currentDuration>0?currentDuration:Infinity,(Number(currentTime)||0)+deltaSeconds));return together.sendPlaybackCommand('seek',{seconds:nextPos});}
 const limit=currentDuration>0?currentDuration:Infinity;const target=Math.max(0,Math.min(limit,(Number(currentTime)||0)+deltaSeconds));if(nativeActive()){await nativeCall('seekDelta',{seconds:deltaSeconds});currentTime=target;renderProgress();together?.onLocalPlaybackChanged({immediate:true,reason:'seek'});return;}return seekTo(target);
}
async function setPlayerVolume(value){
 const level=Math.max(0,Math.min(1,Number(value)||0));
 if(deviceConnect?.isControllingRemote()){
  $('volume').value=level;renderVolume();
  deviceConnect.sendCommand('volume',{value:level});
  nowPlaying?.render();
  return;
 }
 $('volume').value=level;renderVolume();state.settings.volume=level;$('audio').volume=level;if(native)await nativeCall('volume',{value:level});persistSoon({passiveCloudSync:true});nowPlaying?.render();
}
async function nowPlayingAction(input){
 if(input.type==='devices')return deviceConnect?.openPicker();
 if(input.type==='equalizer')return openEqualizerDialog();
 if(input.type==='together')return together?.openDialog();
 const ep=effectivePlayback();
 if(ep.isRemote&&['toggle','play','pause','next','previous','seek','volume','shuffle','repeat'].includes(input.type)){
  const payload=input.type==='seek'?{seconds:input.seconds}:input.type==='volume'?{value:input.value}:input.type==='shuffle'?{value:!ep.shuffle}:input.type==='repeat'?{value:ep.repeat==='off'?'all':ep.repeat==='all'?'one':'off'}:{};
  deviceConnect.sendCommand(input.type,payload);
  return;
 }
 if(input.type==='artist')return openTrackArtist(input.track||ep.track);
 if(input.type==='album')return openTrackAlbum(input.track||ep.track);
 const track=input.track||ep.track;
 if(input.type==='dislike')return react(track,'dislike');
 if(input.type==='download')return track&&!offline.saved(track.id)&&offline.add([track]);
 if(input.type==='save')return track&&addToPlaylist([track]);
 if(input.type==='shuffle'){if(together?.isActive()&&!together.isHost()){if(!together.canControlPlayback())return toast(tr('Playback control is limited to the host.'),'error');return together.sendPlaybackCommand('shuffle',{value:!shuffle});}return $('transport-shuffle').click();}
 if(input.type==='repeat'){if(together?.isActive()&&!together.isHost()){if(!together.canControlPlayback())return toast(tr('Playback control is limited to the host.'),'error');const nextRep=repeat==='off'?'all':repeat==='all'?'one':'off';return together.sendPlaybackCommand('repeat',{value:nextRep});}return $('repeat-button').click();}
 if(input.type==='seekBack15')return seekByDelta(-15);if(input.type==='seekForward30')return seekByDelta(30);if(input.type==='podcastSpeed')return setPodcastSpeed(input.value);
 if(input.type==='toggle')return togglePlay();if(input.type==='next')return nextTrack();if(input.type==='previous')return previousTrack();if(input.type==='seek')return seekTo(input.seconds);if(input.type==='volume')return setPlayerVolume(input.value);if(input.type==='like')return react(track,'like');if(input.type==='queue')return queuePanel.open();if(input.type==='timer')return timerDialog();
}
if(androidPhone){try{const ins=JSON.parse(window.MeloNative.systemInsets?.()||'null');if(ins&&Number.isFinite(ins.top))document.documentElement.style.setProperty('--breeze-safe-top',`${ins.top}px`);if(ins&&Number.isFinite(ins.bottom))document.documentElement.style.setProperty('--breeze-safe-bottom',`${ins.bottom}px`);}catch{}}
const artworkRgbCache=new Map();
let activeArtworkRgb=null,artworkAccentSeq=0,lastAccentTrackKey='';
function resolvedTheme(){if(television)return state.settings.theme==='oled'?'oled':'dark';if(!native&&state.settings.theme==='oled')state.settings.theme='dark';let t=state.settings.theme;if(t==='system')t=matchMedia('(prefers-color-scheme: dark)').matches?'dark':'light';return ['light','dark','oled'].includes(t)?t:'light';}
async function fetchTrackAmbientRgb(track){
 if(!track?.thumbnail)return null;
 const key=`${track.id||''}|${track.thumbnail}`;
 if(artworkRgbCache.has(key))return artworkRgbCache.get(key);
 const res=native?await nativeCall('artworkTint',{id:track.id||'',thumbnail:track.thumbnail||''}).catch(()=>null):null;
 const clean=normalizeAmbientRgb(res);
 if(clean){artworkRgbCache.set(key,clean);if(artworkRgbCache.size>60)artworkRgbCache.delete(artworkRgbCache.keys().next().value);}
 return clean;
}
function applyHeroAmbient(el,trackOrArt){
 if(!el)return;
 const seq=(el._heroAmbientSeq||0)+1;
 el._heroAmbientSeq=seq;
 const applyRgb=rgb=>{
  if(seq!==el._heroAmbientSeq)return;
  const tint=ambientTintValues(rgb,resolvedTheme(),{oledArtworkTint:state.settings.oledArtworkTint===true});
  if(tint){el.style.setProperty('--hero-ambient-rgb',tint.rgbString);el.dataset.heroAmbient='active';}
  else{el.style.removeProperty('--hero-ambient-rgb');delete el.dataset.heroAmbient;}
 };
 if(!trackOrArt){applyRgb(null);return;}
 const thumbnail=typeof trackOrArt==='string'?trackOrArt:trackOrArt?.thumbnail;
 const id=typeof trackOrArt==='object'?(trackOrArt?.id||''):'';
 if(!thumbnail){applyRgb(null);return;}
 const key=`${id}|${thumbnail}`;
 if(artworkRgbCache.has(key)){applyRgb(artworkRgbCache.get(key));return;}
 if(native){
  fetchTrackAmbientRgb({id,thumbnail}).then(applyRgb).catch(()=>applyRgb(null));
  return;
 }
 const img=el.querySelector('img');
 if(!img){applyRgb(null);return;}
 const sample=()=>{
  const rgb=extractAmbientRgbFromImage(img);
  if(rgb){artworkRgbCache.set(key,rgb);if(artworkRgbCache.size>60)artworkRgbCache.delete(artworkRgbCache.keys().next().value);}
  applyRgb(rgb);
 };
 if(img.complete&&img.naturalWidth>0)sample();
 else{applyRgb(null);img.addEventListener('load',sample,{once:true});}
}
function applyAppearance(){
 const root=document.documentElement;
 const theme=resolvedTheme();
 const accentId=normalizeAccent(state.settings.accent);
 state.settings.accent=accentId;
 const tokens=resolveAccentTokens(accentId,theme,accentId==='artwork'?activeArtworkRgb:null);
 root.dataset.accent=accentId;
 root.dataset.oledGlow=state.settings.oledArtworkTint===true?'on':'off';
 root.dataset.liquidSearch=(!television&&state.settings.liquidGlassSearch!==false)?'on':'off';
 root.style.setProperty('--accent',tokens.accent);
 root.style.setProperty('--accent-ink',tokens.accentInk);
 root.style.setProperty('--accent-soft',tokens.accentSoft);
 root.style.setProperty('--accent-rgb',tokens.accentRgb);
 if(native)window.MeloNative?.setIntroPreferences?.(normalizeOpeningAnimation(state.settings.openingAnimation),accentId,tokens.accentRgb||'');
 const artBtn=document.querySelector('[data-accent-choice="artwork"]');
 if(artBtn){
  if(activeArtworkRgb)artBtn.style.setProperty('--artwork-swatch',rgbToHex(activeArtworkRgb));
  else artBtn.style.removeProperty('--artwork-swatch');
 }
}
function refreshArtworkAccent(track){
 const seq=++artworkAccentSeq;
 if(normalizeAccent(state.settings.accent)!=='artwork'){activeArtworkRgb=null;applyAppearance();return;}
 if(!track?.thumbnail){activeArtworkRgb=null;applyAppearance();return;}
 const key=`${track.id||''}|${track.thumbnail}`;
 if(artworkRgbCache.has(key)){activeArtworkRgb=artworkRgbCache.get(key);applyAppearance();return;}
 if(native){
  fetchTrackAmbientRgb(track).then(rgb=>{if(seq!==artworkAccentSeq)return;activeArtworkRgb=rgb;applyAppearance();}).catch(()=>{});
  return;
 }
 const img=$('player-cover')?.querySelector('img');
 const sample=()=>{
  if(seq!==artworkAccentSeq)return;
  const rgb=extractAmbientRgbFromImage(img);
  if(rgb){artworkRgbCache.set(key,rgb);if(artworkRgbCache.size>60)artworkRgbCache.delete(artworkRgbCache.keys().next().value);}
  activeArtworkRgb=rgb;applyAppearance();
 };
 if(img){if(img.complete&&img.naturalWidth>0)sample();else img.addEventListener('load',sample,{once:true});}
 else{activeArtworkRgb=null;applyAppearance();}
}
function setTheme(){const t=resolvedTheme();document.documentElement.dataset.theme=t;document.querySelector('meta[name="theme-color"]').content=t==='oled'?'#000000':t==='dark'?'#101a27':'#f6f8fb';$('theme-cycle').innerHTML=icon(t==='light'?'sun':'moon');applyAppearance();window.meloDesktop?.setWindowTheme?.(t).catch?.(()=>{});if(native)window.MeloNative?.setSystemTheme?.(t);renderDrawer();}
setTheme();matchMedia('(prefers-color-scheme: dark)').addEventListener('change',()=>{if(state.settings.theme==='system')setTheme();});
function art(track,cls='cover'){if(track?.thumbnail)return `<img class="${cls}" src="${esc(track.thumbnail)}" alt="" loading="lazy" referrerpolicy="no-referrer">`;const n=track?.id==='slow-orbit'?1:track?.id==='afterglow'?2:0;return `<span class="${cls} art-${n}">${icon(track?.source==='local-demo'?'wave':'music')}</span>`;}
function remember(tracks){const map=new Map(state.knownTracks.map(t=>[t.id,t]));tracks.forEach(t=>map.set(t.id,t));state.knownTracks=[...map.values()].slice(-10000);}
function effectiveSearchScope(){return searchScope==='library'?'library':['music','podcasts'].includes(mode)?'catalog':'youtube';}
function catalogSearchType(requestMode=mode){return requestMode==='podcasts'?(searchType==='podcasts'?'podcasts':'episodes'):['songs','artists','albums'].includes(searchType)?searchType:'songs';}
function searchSourceLabel(){return searchSource==='library'?tr('My library'):searchSource==='youtube-music'?'YouTube Music':searchSource==='youtube'?'YouTube':effectiveSearchScope()==='catalog'?'YouTube Music':effectiveSearchScope()==='library'?tr('My library'):'YouTube';}
function searchSnapshot(){return {mode,query:searchQuery,title:searchTitle,tracks:[...searchTracks],entities:[...searchEntities],cursor:searchCursor,scope:searchScope,type:searchType,versions:searchVersions,page:catalogPage,header:searchHeader,expanded:catalogSongsExpanded,notice:searchNotice,source:searchSource,top:searchTop,scroll:$('main-panel').scrollTop,trail:[...searchTrail]};}
function restoreSearch(snapshot){if(!snapshot||snapshot.mode!==mode)return;recordNavigation();cancelSearch();currentView='search';searchQuery=snapshot.query;searchTitle=snapshot.title;searchTracks=snapshot.tracks;searchEntities=snapshot.entities;searchCursor=snapshot.cursor;searchScope=snapshot.scope;searchType=snapshot.type;searchVersions=snapshot.versions;catalogPage=snapshot.page;searchHeader=snapshot.header||null;catalogSongsExpanded=!!snapshot.expanded;searchNotice=snapshot.notice;searchSource=snapshot.source;searchTop=snapshot.top||null;searchTrail=snapshot.trail;$('search-input').value=catalogPage?'':searchQuery;$('error-banner').classList.add('hidden');renderMain();const restoredSeq=searchSeq;const restoreScroll=()=>{if(currentView==='search'&&searchSeq===restoredSeq)$('main-panel').scrollTop=snapshot.scroll;};restoreScroll();requestAnimationFrame(restoreScroll);}
function renderSearchTools(){
 const element=$('search-tools'),scope=effectiveSearchScope(),selected=document.activeElement?.id,inSearch=currentView==='search';
 // Saved-library search lives on its own page.
 $('search-input').placeholder=scope==='library'?tr(mode==='music'?'Search your saved music…':mode==='podcasts'?'Search your saved podcasts…':'Search your saved recitations…'):mode==='podcasts'?tr('Search podcasts, episodes, or paste a link…'):mode==='quran'?tr('Search surahs, reciters, or paste a link…'):tr('Search music, artists, albums, or paste a link…');
 const types=mode==='podcasts'?[['episodes','Episodes'],['podcasts','Shows']]:[['songs','Songs'],['artists','Artists'],['albums','Albums']],type=catalogSearchType();
 element.innerHTML=`${inSearch&&scope==='catalog'&&!catalogPage?`<div class="search-type-tabs" aria-label="${tr(mode==='podcasts'?'Podcast result type':'Music result type')}">${types.map(([id,label])=>`<button type="button" data-search-type="${id}" aria-pressed="${type===id}">${tr(label)}</button>`).join('')}</div>${mode==='music'&&type==='songs'?`<details class="search-filter"><summary>${tr("Filters")}${searchVersions==='all'?' · '+tr('All versions'):''}</summary><label class="search-versions-label">${tr("Versions")}<select id="search-versions"><option value="standard" ${searchVersions==='standard'?'selected':''}>${tr("Prefer album recordings")}</option><option value="all" ${searchVersions==='all'?'selected':''}>${tr("All versions")}</option></select></label></details>`:''}`:''}${inSearch&&searchTrail.length?`<button class="button ghost search-return" id="search-back">← ${esc(searchTrail.at(-1)?.page?.type==='genre'?tr('Back to {title}',{title:genreTitle(searchTrail.at(-1).page.id,searchTrail.at(-1).title)}):tr('Back to results'))}</button>`:!inSearch&&lastSearches.has(mode)?`<button class="button ghost search-return" id="search-return">${tr("Return to results")}</button>`:''}`;
 element.hidden=catalogPage?.type==='genre'||!element.innerHTML;element.classList.remove('hidden');
 element.querySelectorAll('[data-search-type]').forEach(b=>b.onclick=()=>{recordNavigation();searchType=b.dataset.searchType;if(searchQuery||$('search-input').value)search($('search-input').value.trim()||searchQuery,{record:false});else renderSearchTools();});
 if($('search-versions'))$('search-versions').onchange=e=>{recordNavigation();searchVersions=e.target.value;if(searchQuery||$('search-input').value)search($('search-input').value.trim()||searchQuery,{record:false});};
 if($('search-back'))$('search-back').onclick=()=>{if(!navigation?.back())restoreSearch(searchTrail.at(-1));};
 if($('search-return'))$('search-return').onclick=()=>restoreSearch(lastSearches.get(mode));
 if(selected&&element.querySelector('#'+selected))element.querySelector('#'+selected).focus();
}
function renderResultsHeading(tracks){
 if(currentView!=='search'||catalogPage)return;
 const heading=$('search-results-heading');
 heading.querySelector('h1').textContent=searchQuery?tr('Results for “{query}”',{query:searchQuery}):tr('Search');
 const count=tracks.length+searchEntities.length;
 heading.querySelector('p').textContent=loading?tr('Searching…'):countLabel(count,'{count} result','{count} results');
}
function renderSearchExtras(tracks){
 const inSearch=currentView==='search',entities=inSearch?searchEntities:[];
 let lower=$('search-playlists');
 if(!lower){lower=document.createElement('div');lower.id='search-playlists';lower.className='catalog-results';$('search-more').before(lower);}
 const afterTracks=e=>windows&&inSearch&&!catalogPage&&e.type==='playlist'&&!e.exactMatch&&tracks.length>0;
 const card=(e,i)=>searchType==='songs'&&e.type==='artist'&&!catalogPage?`<button class="catalog-card catalog-top-artist" data-entity="${i}" data-entity-type="artist" aria-label="${esc(tr('Open artist {name}',{name:e.title}))}">${e.thumbnail?`<img src="${esc(e.thumbnail)}" alt="" data-catalog-artwork loading="lazy" referrerpolicy="no-referrer">`:`<span class="catalog-placeholder">${icon('music')}</span>`}<span class="catalog-top-copy"><strong>${esc(e.title)}</strong><small>${tr('Artist')}</small></span><span class="catalog-top-chevron" aria-hidden="true">›</span></button>`:`<button class="catalog-card" data-entity="${i}" data-entity-type="${esc(e.type)}">${e.thumbnail?`<img src="${esc(e.thumbnail)}" alt="" ${e.type==='artist'||e.type==='album'?'data-catalog-artwork':''} loading="lazy" referrerpolicy="no-referrer">`:`<span class="catalog-placeholder">${icon(e.type==='artist'?'music':e.type==='playlist'?'library':'wave')}</span>`}<strong>${esc(e.title)}</strong><small>${e.type==='artist'?tr('Artist'):e.type==='album'?tr('Album'):e.type==='podcast'?'Podcast':'Playlist'}${e.artist?' · '+esc(e.artist):''}${e.year?' · '+esc(e.year):''}</small></button>`;
 const top=$('catalog-results');
 const primary=entities.map((e,i)=>({e,i})).filter(({e})=>!afterTracks(e));
 if(windows)primary.sort((a,b)=>Number(!!b.e.exactMatch)-Number(!!a.e.exactMatch));
 top.innerHTML=primary.map(({e,i})=>card(e,i)).join('');
 lower.innerHTML=inSearch&&!catalogPage?entities.map((e,i)=>afterTracks(e)?card(e,i):'').join(''):'';
 for(const mount of [top,lower]){
  mount.querySelectorAll('[data-entity]').forEach(button=>button.onclick=action(()=>{
   const e=entities[Number(button.dataset.entity)];
   if(e.type==='playlist'&&e.source==='library')showView(e.id);
   else return browseCatalog(e);
  }));
 }
 if(inSearch&&entities.length&&!tracks.length&&!loading)$('track-list').innerHTML='';
 $('catalog-explanation').classList.toggle('hidden',!inSearch||!searchNotice);
 // 0.6.32: artist/album/genre pages hide the result cards; a later search must show them again.
 $('catalog-results').classList.toggle('hidden',!inSearch||!!catalogPage);
 $('catalog-explanation').textContent=tr(searchNotice);
 $('play-all').disabled=!tracks.length;$('play-all').setAttribute('aria-label',tr('Play collection'));$('add-tracks').disabled=inSearch&&!tracks.length;$('download-collection').disabled=!tracks.length||tracks.every(t=>offline?.saved(t.id));
 if(native)upgradeArtworkImages($('catalog-results'),'[data-catalog-artwork]',640);
}
async function requestYoutube(q,requestMode,options={}){
 const yt=parseYoutube(q),isPlaylist=!!yt?.list&&!yt.id;
 return native?nativeCall(isPlaylist?'playlist':'search',isPlaylist?{url:q}:{q,mode:requestMode,...(options.cursor?{cursor:options.cursor}:{})}):api((isPlaylist?'/api/playlist?url=':'/api/search?q=')+encodeURIComponent(q)+(isPlaylist?'':'&mode='+requestMode)+(options.cursor?'&cursor='+encodeURIComponent(options.cursor):'')+(options.purpose?'&purpose='+encodeURIComponent(options.purpose):''),null,{signal:options.signal});
}
function effectiveRegion(){
 return resolveRegion(state.settings.musicRegion,{
  systemRegion:native&&typeof MeloNative.systemRegion==='function'?MeloNative.systemRegion():'',
  systemLanguage:native&&typeof MeloNative.systemLanguage==='function'?MeloNative.systemLanguage():navigator.language
 });
}
async function requestCatalog(action,payload,options={}){
 const params=new URLSearchParams(Object.entries(payload).filter(([,v])=>v!==undefined&&v!==null&&v!==''));
 const nativeAction=action==='search'?'catalogSearch':action==='genre'?'catalogGenre':action==='suggest'?'catalogSuggest':'catalogBrowse';
 return native?nativeCall(nativeAction,payload):api('/api/catalog/'+action+'?'+params,null,{signal:options.signal});
}
async function requestVisibleSearch(q,requestMode,options={}){
 if(catalogPage?.type==='genre')return requestCatalog('genre',{id:catalogPage.id,region:effectiveRegion()},options);
 if(effectiveSearchScope()==='library'){
  const result=searchLocalLibrary(state,q,requestMode,offline?.snapshot?.items.map(i=>i.track).filter(Boolean)||[]);
  return windows?{...result,entities:playlistMatches(q,result.entities)}:result;
 }
 if(catalogPage)return requestCatalog('browse',{type:catalogPage.type,id:catalogPage.id,cursor:options.cursor},options);
 if(effectiveSearchScope()==='catalog'&&!parseYoutube(q)){
  if(requestMode==='music'&&searchType==='songs'&&!options.cursor){
   const genreMatch=detectGenreQuery(q);
   if(genreMatch){
    let result=await requestCatalog('genre',{id:genreMatch.id,region:effectiveRegion()},options).catch(()=>null);
    if(!result?.tracks?.length){
     result=await requestCatalog('search',{q:genreMatch.searchQuery||`${genreMatch.label} music`,type:'songs',versions:searchVersions,region:effectiveRegion()},options);
    }
    if(result?.tracks?.length){
     return {
      ...result,
      tracks:rankGenreMusicTracks(result.tracks,genreMatch.id),
      title:q,
      notice:native?'':tr('Showing music in {genre}. Switch to Artists or Albums to search by name.',{genre:tr(genreMatch.label)})
     };
    }
   }
  }
  const songs=requestCatalog('search',{q,type:catalogSearchType(requestMode),versions:searchVersions,region:effectiveRegion(),cursor:options.cursor},options);
  if(requestMode!=='music'||catalogSearchType(requestMode)!=='songs'||options.cursor)return songs;
  // 0.6.29.1: a search that names an artist shows that artist above the songs.
  const artists=requestCatalog('search',{q,type:'artists',versions:'standard',region:effectiveRegion()},options).catch(()=>null);
  const playlistOptions=windows?{signal:AbortSignal.any([...(options.signal?[options.signal]:[]),AbortSignal.timeout(5000)])}:null;
  const onlinePlaylists=playlistOptions?requestCatalog('search',{q,type:'playlists'},playlistOptions).catch(()=>null):null;
  // 0.6.44: YouTube Music's highlighted top result, which can be a video the Songs filter never returns (Android only).
  const topResult=native?requestCatalog('search',{q,type:'top',region:effectiveRegion()},options).then(r=>r?.topResult||null).catch(()=>null):null;
  const [songsResult,artistResult,playlistResult,topTrack]=await Promise.all([songs,artists,onlinePlaylists,topResult]);
  const result=withTopResult(songsResult,topTrack);
  // 0.6.31: artists opened before on this device still show when the live artist lookup returns nothing.
  const top=matchingArtists(q,[...(artistResult?.entities||[]).map(cleanCatalogEntity).filter(Boolean),...loadKnownArtists()]);
  const lists=windows?playlistMatches(q,[...searchLocalLibrary(state,q,requestMode).entities,...(playlistResult?.entities||[])]):[];
  return top.length||lists.length?{...result,entities:[...top,...(result.entities||[]).filter(e=>!(e?.type==='artist'&&top.some(a=>a.id===e.id))),...lists]}:result;
 }
 return requestYoutube(q,requestMode,options);
}
function acceptSearchResult(result,requestMode){searchTracks=(result.tracks||[]).map(t=>safeTrack({...t,kind:requestMode})).filter(Boolean);if(native&&requestMode==='music'&&searchType==='songs'&&!catalogPage&&result.source==='youtube-music')searchTracks=mergeKnownTitleMatches(searchQuery,searchTracks,[...(state.history||[]),...(state.knownTracks||[]),...state.playlists.flatMap(p=>p.tracks)]);searchTop=null;const topIndex=result.top?searchTracks.findIndex(t=>t.id===result.top.id):-1;if(topIndex>=0&&!catalogPage){searchTracks.unshift(...searchTracks.splice(topIndex,1));searchTop={id:result.top.id,kind:result.top.kind==='video'?'video':'song'};}searchEntities=(result.entities||[]).map(e=>e.type==='playlist'?e:cleanCatalogEntity(e)).filter(Boolean);searchCursor=result.nextCursor||null;if(result.header)searchHeader=cleanCatalogHeader(result.header);searchSource=result.source||'youtube';searchNotice=native&&result.source==='youtube-music'?'':result.notice||'';}
async function openTrackArtist(track){
 const ref=trackArtistRef(track);if(!ref)return;
 if(mode!=='music'){await switchListeningMode('music');if(mode!=='music')return;}
 if(ref.id)return browseCatalog({type:'artist',id:ref.id,title:ref.name});
 let found=null;
 try{const r=await requestCatalog('search',{q:ref.name,type:'artists',versions:'standard',region:effectiveRegion()});found=matchingArtist(ref.name,(r?.entities||[]).map(cleanCatalogEntity).filter(Boolean));}catch{}
 if(found)return browseCatalog(found);
 searchScope='catalog';searchType='artists';$('search-input').value=ref.name;return search(ref.name);
}
async function openTrackAlbum(track){
 const ref=trackAlbumRef(track);if(!ref)return;
 if(mode!=='music'){await switchListeningMode('music');if(mode!=='music')return;}
 return browseCatalog({type:'album',id:ref.id,title:ref.title});
}
async function browseCatalog(entity){
 if(!entity||!['artist','album','podcast','playlist'].includes(entity.type))return;
 releaseSearchInput();searchHelper?.close();if(entity.type==='artist')rememberArtist(entity);const fromSearch=currentView==='search';recordNavigation();const snapshot=searchSnapshot();cancelSearch();searchTrail=fromSearch?[...snapshot.trail,snapshot]:[];searchScope='catalog';catalogPage={type:entity.type,id:entity.id,...(entity.songsOf?{songsOf:String(entity.songsOf).slice(0,300)}:{})};searchHeader=null;catalogSongsExpanded=false;searchEntities=[];searchTracks=[];searchTitle=entity.title;searchSource='youtube-music';loading=true;currentView='search';const seq=++searchSeq,requestMode=mode,request=new AbortController();searchAbort=request;$('main-panel').scrollTop=0;$('error-banner').classList.add('hidden');renderMain();
 try{const result=await requestVisibleSearch(searchQuery,requestMode,{signal:request.signal});if(seq!==searchSeq||mode!==requestMode||request.signal.aborted)return;acceptSearchResult(result,requestMode);searchTitle=(entity.keepTitle&&entity.title)||result.title||entity.title;if(entity.type==='artist'&&searchHeader?.thumbnail)rememberArtist({type:'artist',id:entity.id,title:searchHeader.title||entity.title,thumbnail:searchHeader.thumbnail});remember(searchTracks);persistSoon({passiveCloudSync:true});}
 catch(error){if(seq===searchSeq&&error.name!=='AbortError'){$('error-banner').textContent=tr(error.message);$('error-banner').classList.remove('hidden');}}
 finally{if(searchAbort===request)searchAbort=null;if(seq===searchSeq){loading=false;renderMain();}}
}
function viewTracks(){let tracks;if(currentView==='search')tracks=searchTracks;else if(currentView==='liked')tracks=librarySnapshot(state,mode).favorites;else if(currentView==='recent')tracks=state.history;else if(currentView==='offline')tracks=availableOfflineTracks(offline?.snapshot.items,mode,{savedOnly:native||windows});else tracks=state.playlists.find(p=>p.id===currentView)?.tracks||[];tracks=tracks.filter(t=>t.kind===mode);const s=$('sort-select').value;if(currentView!=='search'&&s!=='custom')tracks=[...tracks].sort((a,b)=>String(a[s]).localeCompare(String(b[s])));return tracks;}
function renderLibrary(){
 const view=librarySnapshot(state,mode),labels={music:[tr('Liked songs'),'music'],podcasts:[tr('Liked episodes'),'podcasts'],quran:[tr('Liked recitations'),'Quran']},[liked,label]=labels[mode];
 const item=(id,title,subtitle,name,count)=>`<button class="library-item ${currentView===id?'active':''}" data-view="${esc(id)}" title="${esc(title)}"><span class="library-art ${id==='liked'?'liked-art':'recent-art'}">${icon(name)}</span><span class="library-copy"><strong>${esc(title)}</strong><small>${esc(subtitle)}</small></span>${count===undefined?'':`<span class="library-count">${count}</span>`}</button>`;
 $('library-list').innerHTML=item('liked',liked,tr('Your favorites'),'heart',view.favorites.length)+`<div class="section-label">${tr("YOUR PLAYLISTS")}</div>`+view.playlists.map(p=>`<button class="library-item ${currentView===p.id?'active':''}" data-view="${esc(p.id)}" title="${esc(p.name)}"><span class="library-art art-${p.color%3}">${icon(mode==='podcasts'?'mic':mode==='quran'?'moon':'music')}</span><span class="library-copy"><strong>${esc(p.name)}</strong><small>${countLabel(p.visibleTracks.length,`{count} ${label} item`,`{count} ${label} items`)}${p.mixed?' · '+tr('Filtered'):''}</small></span></button>`).join('')+(view.playlists.length?'':`<p class="library-empty">${tr('Your playlists will appear here.')}</p>`)+'<div class="sidebar-divider"></div>'+(mode==='podcasts'?item('podcasts',tr('Followed shows'),tr('{count} followed',{count:(state.subscriptions||[]).length}),'mic'):'')+item('offline',tr(windows?'Downloads':'Available offline'),tr(`Saved ${label} on this device`),'import')+(windows?'':item('downloads',tr('Downloads'),tr('Manage files'),'settings'))+item('recent',tr('Recently played'),tr(`Your recent ${label}`),'clock')+item('home',tr(windows?'Home':'Discover'),tr('Find something to listen to'),windows?'home':'sparkles');
 const open=document.body.classList.contains('library-open');$('library-toggle').setAttribute('aria-expanded',String(open));$('library-toggle').setAttribute('aria-label',open?tr('Close library'):tr('Open library'));
 const sidebar=document.querySelector('.sidebar');sidebar.inert=!open;sidebar.setAttribute('aria-hidden',String(!open));
}
function renderTrackRows(tracks){
 return tracks.map((t,i)=>{
  const isTop=currentView==='search'&&!catalogPage&&searchTop&&i===0&&t.id===searchTop.id;
  const markup=`<div class="track-row ${current?.id===t.id?'playing':''}${isTop?' is-top-result':''}" data-track="${i}" data-track-id="${esc(t.id)}" data-track-kind="${esc(t.kind)}"><button class="track-number icon-button" data-play="${i}" aria-label="${esc(tr('Play {title}',{title:t.title}))}">${current?.id===t.id&&playing?icon('wave'):i+1}</button><div class="track-main"><span class="track-art-actions">${art(t)}<button class="track-art-queue" data-enqueue="${i}" aria-label="${esc(tr('Add {title} to queue',{title:t.title}))}" title="${tr("Add to queue")}">${icon('plus')}</button></span><button class="track-copy" data-play="${i}">${isTop?`<span class="top-result-kicker">${tr('Top result')} · ${tr(searchTop.kind==='video'?'Video':'Song')}</span>`:''}<strong class="track-title">${esc(t.title)}</strong><span class="track-artist">${esc(t.artist)}${catalogTrackDetail(t)?`<span class="track-catalog-detail">${esc(catalogTrackDetail(t))}</span>`:''}${offline?.completed(t.id)?`<span class="offline-indicator">${tr("Offline")}</span>`:''}${state.reactions[t.id]==='dislike'?' · '+tr('Disliked'):''}</span></button></div><span class="track-duration">${t.duration?formatTime(t.duration):''}</span><span class="row-actions"><button class="icon-button ${state.reactions[t.id]==='like'?'is-liked':''}" data-like="${i}" aria-label="${esc(tr(state.reactions[t.id]==='like'?'Unlike {title}':'Like {title}',{title:t.title}))}">${icon('heart')}</button><button class="icon-button" data-track-menu="${i}" aria-label="${esc(tr('Options for {title}',{title:t.title}))}">${icon('more')}</button></span></div>`;
  const p=state.playlists.find(item=>item.id===currentView);
  if(!androidPhone||(!p&&!['offline','liked','recent'].includes(currentView)))return markup;
  const removeLabel=currentView==='offline'?tr('Remove {title} from this device',{title:t.title}):
    currentView==='liked'?tr('Unlike {title}',{title:t.title}):tr('{action}: {title}',{action:tr('Remove'),title:t.title});
  return swipeRemoveRow(markup,i,esc(removeLabel),icon('trash'));
 }).join('');
}
function genreTitle(id,fallback){return tr(genreById(id)?.label||fallback);}
function renderGenrePage(){
 let page=$('genre-page'),playlistsSection=$('genre-playlists');
 if(!page){page=document.createElement('section');page.id='genre-page';page.className='genre-page';$('tracks-section').before(page);}
 if(!playlistsSection){playlistsSection=document.createElement('section');playlistsSection.id='genre-playlists';playlistsSection.className='genre-playlists-section hidden';$('tracks-section').after(playlistsSection);}
 const active=currentView==='search'&&catalogPage?.type==='genre';
 page.classList.toggle('hidden',!active);
 if(!active){playlistsSection.classList.add('hidden');return false;}
 const tracks=viewTracks(),playlists=searchEntities.filter(e=>e.type==='playlist');
 for(const element of [document.querySelector('.hero'),document.querySelector('.playlist-actions'),$('search-results-heading'),$('search-tools'),$('catalog-results'),$('search-more'),$('catalog-explanation')])element?.classList.add('hidden');
 $('catalog-results').innerHTML='';
 page.innerHTML=`<button class="button ghost" id="genre-home">← ${tr('All genres')}</button><header class="genre-heading"><div><p>${tr("GENRES")}</p><h1>${esc(genreTitle(catalogPage.id,searchTitle))}</h1></div>${!loading&&tracks.length?`<div class="genre-actions"><button class="button primary" id="genre-play">${icon('play')}${tr('Play all')}</button><button class="button secondary" id="genre-shuffle">${icon('shuffle')}${tr('Shuffle')}</button></div>`:''}</header>${loading?`<p role="status">${tr("Loading genre music…")}</p>`:!tracks.length&&!playlists.length?`<p>${tr("Music could not load right now.")}</p><button class="button secondary" id="genre-retry">${tr("Try again")}</button>`:tracks.length?`<h2 class="genre-section-sub">${tr('Songs in this genre')}</h2>`:''}`;
 $('genre-home').onclick=()=>showView('home');
 if($('genre-retry'))$('genre-retry').onclick=()=>search(searchTitle,{genre:catalogPage.id,record:false});
 if($('genre-play'))$('genre-play').onclick=action(()=>playTrack(tracks[0],tracks,0));
 if($('genre-shuffle'))$('genre-shuffle').onclick=action(()=>{const mixed=[...tracks].sort(()=>Math.random()-.5);return playTrack(mixed[0],mixed,0);});
 $('tracks-section').classList.toggle('hidden',loading||!tracks.length);
 $('track-list').innerHTML=!loading&&tracks.length?renderTrackRows(tracks):'';
 if(!loading&&playlists.length){
  playlistsSection.classList.remove('hidden');
  playlistsSection.innerHTML=`<div class="genre-section-head"><h2>${tr('Playlists in this genre')}</h2></div><div class="genre-playlist-grid">${playlists.map((e,i)=>`<button class="genre-playlist-card" data-genre-playlist="${i}">${e.thumbnail?`<img src="${esc(e.thumbnail)}" alt="" loading="lazy" referrerpolicy="no-referrer">`:`<span class="genre-playlist-art">${icon('music')}</span>`}<strong>${esc(e.title)}</strong><small>Playlist</small></button>`).join('')}</div>`;
  upgradeArtworkImages(playlistsSection,'img',600);
  playlistsSection.querySelectorAll('[data-genre-playlist]').forEach(button=>button.onclick=()=>browseCatalog(playlists[Number(button.dataset.genrePlaylist)]));
 }else{
  playlistsSection.classList.add('hidden');playlistsSection.innerHTML='';
 }
 offline?.hide();updateOfflineIndicators();return true;
}
function renderCatalogPage(){
 let page=$('catalog-page'),shelves=$('catalog-shelves');
 if(!page){page=document.createElement('section');page.id='catalog-page';page.className='catalog-page hidden';$('tracks-section').before(page);}
 if(!shelves){shelves=document.createElement('section');shelves.id='catalog-shelves';shelves.className='catalog-shelves hidden';$('tracks-section').after(shelves);}
 const active=currentView==='search'&&mode==='music'&&(catalogPage?.type==='artist'||catalogPage?.type==='album');
 page.classList.toggle('hidden',!active);shelves.classList.toggle('hidden',!active);
 document.body.classList.toggle('catalog-page-open',active);
 if(!active){page.innerHTML='';shelves.innerHTML='';return false;}
 const model=catalogPageModel({type:catalogPage.type,id:catalogPage.id,title:searchTitle,header:searchHeader,tracks:viewTracks(),entities:searchEntities});
 const shown=visibleCatalogTracks(model,catalogSongsExpanded);
 for(const element of [document.querySelector('.hero'),document.querySelector('.playlist-actions'),$('search-results-heading'),$('search-tools'),$('catalog-results'),$('search-more'),$('catalog-explanation')])element?.classList.add('hidden');
 $('catalog-results').innerHTML='';
 const status=loading?`<p class="catalog-status" role="status">${tr('Loading…')}</p>`:!model.tracks.length&&!model.releases.length?`<p class="catalog-status">${tr('Music could not load right now.')}</p><button class="button secondary" id="catalog-retry">${tr('Try again')}</button>`:'';
 page.innerHTML=renderCatalogHero(model,{esc,icon,loading,totalSeconds:model.type==='album'?model.tracks.reduce((sum,t)=>sum+(Number(t.duration)||0),0):0,formatTime})+status+(loading?'':renderTopSongsHead(model,{expanded:catalogSongsExpanded,esc}));
 upgradeArtworkImages(page,'[data-catalog-hero-art]',900);
 applyHeroAmbient(page.querySelector('.catalog-hero'),model.hero.thumbnail?{id:model.id||'',thumbnail:model.hero.thumbnail}:(model.tracks.find(t=>t?.thumbnail)||null));
 $('tracks-section').classList.toggle('hidden',loading||!shown.length);
 $('track-list').innerHTML=!loading&&shown.length?renderTrackRows(shown):'';
 shelves.innerHTML=loading?'':renderCatalogShelves(model,{esc,icon});
 if(!loading)upgradeArtworkImages(shelves,'img',600);
 const tracks=model.tracks;
 if($('catalog-play'))$('catalog-play').onclick=action(()=>playTrack(tracks[0],tracks,0));
 if($('catalog-shuffle'))$('catalog-shuffle').onclick=action(()=>{const mixed=[...tracks].sort(()=>Math.random()-.5);return playTrack(mixed[0],mixed,0);});
 if($('catalog-retry'))$('catalog-retry').onclick=()=>{const entity={type:catalogPage.type,id:catalogPage.id,title:searchTitle};searchTrail=searchTrail.slice(0,-1);browseCatalog(entity);};
 const openAllSongs=()=>browseCatalog({type:'playlist',id:model.allSongsId,title:model.hero.title,keepTitle:true,songsOf:model.hero.title});
 for(const id of ['catalog-all-songs','catalog-all-songs-wide'])if($(id))$(id).onclick=openAllSongs;
 if($('catalog-songs-toggle'))$('catalog-songs-toggle').onclick=()=>{catalogSongsExpanded=!catalogSongsExpanded;renderMain();$('catalog-songs-toggle')?.focus({preventScroll:true});};
 page.querySelector('[data-catalog-artist]')?.addEventListener('click',event=>browseCatalog({type:'artist',id:event.currentTarget.dataset.catalogArtist,title:model.hero.artist}));
 shelves.querySelectorAll('[data-catalog-release]').forEach(button=>button.onclick=()=>browseCatalog(model.releases[Number(button.dataset.catalogRelease)]));
 shelves.querySelectorAll('[data-catalog-related]').forEach(button=>button.onclick=()=>browseCatalog(model.related[Number(button.dataset.catalogRelated)]));
 offline?.hide();updateOfflineIndicators();return true;
}
function renderMain(){
 updateNavigationControls();
 renderSearchTools();
 document.body.classList.toggle('windows-downloads',windows&&currentView==='offline');
 const home=currentView==='home',downloads=currentView==='downloads',shows=currentView==='podcasts',libraryView=currentView==='library',results=currentView==='search'&&!catalogPage,collection=!home&&!downloads&&!shows&&!libraryView;
 $('mode-edit-interests').classList.toggle('hidden', androidPhone || !home);
 $('main-panel').classList.toggle('is-search-view',results);
 $('main-panel').classList.toggle('is-phone-search',androidPhone && results);
 $('search-results-heading').classList.toggle('hidden',!results);
 $('library-page').classList.toggle('hidden',!libraryView);renderBottomNavigation();
 $('home-page').classList.toggle('hidden',!home);$('offline-page').classList.toggle('hidden',!downloads);$('podcasts-page').classList.toggle('hidden',!shows);if(!shows)podcasts?.hide();
 for(const element of [document.querySelector('.hero'),document.querySelector('.playlist-actions')])element.classList.toggle('hidden',!collection||results);
 $('tracks-section').classList.toggle('hidden',!collection);
 $('discovery').classList.add('hidden');
 if(renderGenrePage()){$('discovery').classList.add('hidden');renderLibrary();updateTrackIndicators();return;}
 if(renderCatalogPage()){$('discovery').classList.add('hidden');renderLibrary();updateTrackIndicators();return;}
 if(home||downloads||shows||libraryView){$('track-list').innerHTML='';renderLibrary();if(libraryView){offline?.hide();library?.render();}else if(home){offline?.hide();discovery?.render();}else if(shows){offline?.hide();podcasts?.show();}else offline?.render();return;}
 offline?.hide();
 const tracks=viewTracks();renderResultsHeading(tracks);const p=state.playlists.find(p=>p.id===currentView);let title=p?.name||({liked:tr(mode==='music'?'Liked songs':mode==='podcasts'?'Liked episodes':'Liked recitations'),recent:tr('Recently played'),offline:native?tr('Downloaded songs'):tr(windows?'Downloads':'Available offline'),search:searchTitle}[currentView])||tr('Your listening space');$('hero-title').textContent=title;$('hero-eyebrow').textContent=catalogPage?.songsOf?tr('ALL SONGS'):catalogPage?.type==='playlist'?'PLAYLIST':currentView==='search'?tr('SEARCH RESULTS'):currentView==='liked'?tr('MADE OF YOUR FAVORITES'):tr('YOUR LISTENING SPACE');$('hero-description').textContent=p?.description||(catalogPage?.type==='playlist'?countLabel(tracks.length,'{count} song','{count} songs'):currentView==='search'?`${countLabel(tracks.length+searchEntities.length,'{count} result','{count} results')} · ${catalogPage?catalogPage.type==='genre'?tr('Genre music'):catalogPage.type==='artist'?tr('Artist page'):catalogPage.type==='podcast'?tr('Podcast show'):tr('Album page'):mode==='quran'?tr('Surahs / reciters'):mode==='podcasts'?tr('Podcast episodes'):effectiveSearchScope()==='library'?tr('Your library'):searchType==='artists'?tr('Artists'):searchType==='albums'?tr('Albums'):tr('Songs')}`:tr('A collection that sounds like you.'));$('hero-meta').innerHTML=`<span class="avatar small">G</span><strong>${catalogPage?.songsOf?esc(catalogPage.songsOf):catalogPage?.type==='playlist'?'Playlist':currentView==='search'?tr('Results'):tr('Your collection')}</strong><span>·</span><span>${countLabel(tracks.length,'{count} track','{count} tracks')}${tracks.length?' · '+formatTime(tracks.reduce((s,t)=>s+t.duration,0)):''}</span>`;
 const heroEl=document.querySelector('.hero');
 const heroKind=catalogPage?.type==='playlist'?'playlist':currentView==='offline'?'offline':currentView==='liked'?'liked':currentView==='recent'?'recent':p?'playlist':currentView==='search'?'search':'collection';
 if(heroEl)heroEl.dataset.heroKind=heroKind;
 const coverTrack=tracks.find(t=>t?.thumbnail)||null;
 const useIconBadge=heroKind==='offline'||heroKind==='liked'||heroKind==='recent'||!coverTrack;
 if(useIconBadge){
  const heroIcon=heroKind==='offline'?icon('import'):heroKind==='liked'?icon('heart'):heroKind==='recent'?icon('clock'):icon(mode==='quran'?'moon':mode==='podcasts'?'mic':'music');
  $('hero-art').className=`hero-art art-${p?.color%3||0} is-icon-hero`;
  $('hero-art').innerHTML=`<span class="hero-icon-badge">${heroIcon}</span>`;
 }else{
  $('hero-art').className=`hero-art art-${p?.color%3||0} has-cover`;
  $('hero-art').innerHTML=`<img class="hero-cover-img" src="${esc(coverTrack.thumbnail)}" alt="" referrerpolicy="no-referrer">`;
  const heroImg=$('hero-art').querySelector('.hero-cover-img');
  if(heroImg)heroImg.addEventListener('error',()=>{
   $('hero-art').className=`hero-art art-${p?.color%3||0} is-icon-hero`;
   $('hero-art').innerHTML=`<span class="hero-icon-badge">${icon(mode==='quran'?'moon':mode==='podcasts'?'mic':'music')}</span>`;
  },{once:true});
  upgradeArtworkImages($('hero-art'),'.hero-cover-img',600);
 }
 applyHeroAmbient(heroEl,coverTrack);
 $('collection-count').textContent=catalogPage?.songsOf?tr('Artist'):catalogPage?.type==='playlist'?'Playlist':currentView==='search'?tr('Search results'):tr('Saved on this device');$('add-tracks').innerHTML=icon(currentView==='search'?'plus':'search')+(currentView==='search'?tr('Add to playlist'):tr('Add music'));$('playlist-menu').style.visibility=p?'visible':'hidden';$('sort-select').classList.toggle('hidden',androidPhone&&currentView==='search');
 $('track-list').innerHTML=currentView==='search'&&loading?`<div class="empty-state"><span class="spinner"></span><h3>${tr('Finding your next favorite…')}</h3><p>${tr("Finding results. You can keep listening while this loads.")}</p></div>`:tracks.length?renderTrackRows(tracks):`<div class="empty-state">${icon(mode==='quran'?'moon':mode==='podcasts'?'mic':'music')}<h3>${currentView==='search'?tr('No results this time.'):tr('A little space for something good.')}</h3><p>${currentView==='search'?tr('Try another search, or paste a public YouTube link.'):tr(mode==='quran'?'Search for a recitation or import a public playlist to start collecting.':mode==='podcasts'?'Search for a podcast or import a public playlist to start collecting.':'Search YouTube or import a public playlist to start collecting.')}</p><button class="button secondary" id="empty-search">${icon('search')}${tr('Find something to listen to')}</button></div>`;
 renderSearchExtras(tracks);$('discovery').classList.add('hidden');renderLibrary();updateTrackIndicators();renderSearchMore();
}
const moods={music:[['Night drive','Late hours. Open roads.','synthwave chill night drive','01'],['Soft focus','A softer kind of concentration.','instrumental piano focus music','02'],['Slow mornings','Start on your own terms.','acoustic morning jazz music','03']],podcasts:[['A curious mind','Ideas to get lost in.','science podcast full episode','01'],['Good company','Conversations worth your time.','interview podcast full episode','02'],['A little perspective','Make space for another view.','history podcast full episode','03']],quran:[['A quiet moment','Recitation, at your pace.','Quran recitation Mishary Rashid Alafasy','01'],['Listen & reflect','A little time for reflection.','Quran recitation Abdul Basit','02'],['Surah collection','Find the surah you want.','Quran surah Ar Rahman recitation','03']]};
function renderDiscovery(){$('discovery-grid').innerHTML=moods[mode].map(([name,desc,q,n],i)=>`<button class="discovery-card" data-query="${esc(q)}"><span class="card-art art-${i}"><span>${n}</span>${icon(i===1?'sparkles':i===2?'sun':'moon')}</span><strong>${name}</strong><small>${desc}</small></button>`).join('');}
function renderQueue(){
 const ep=effectivePlayback();
 const sections=queueSections(ep.queue,ep.queueIndex,ep.track,{kind:activeQueueMode()}),upcoming=sections.selected;$('queue-count').textContent=countLabel(upcoming.length,'{count} track','{count} tracks');
 $('queue-badge').textContent=upcoming.length;
 $('queue-list').innerHTML=upcoming.slice(0,4).map((t,i)=>`<button class="queue-item" data-queue-id="${esc(t.queueId)}">${art(t,'queue-art')}<span><strong>${esc(t.title)}</strong><small>${esc(t.artist)}</small></span><span>${formatTime(t.duration)}</span></button>`).join('')||`<div class="queue-empty">${tr("Nothing lined up yet.")}<br>${tr("Add tracks with ⋯ or press and hold a result.")}</div>`;
 $('queue-list').insertAdjacentHTML('beforeend',`<button class="button secondary queue-preview-open" id="queue-preview-open">${icon('queue')}${tr('Open full queue')}${upcoming.length?' ('+upcoming.length+')':''}</button>`);
 $('sidebar-autoplay').checked=ep.autoplay;
 const suggestions=sections.suggestions;$('sidebar-autoplay-note').textContent=ep.autoplay?(suggestions.length?countLabel(suggestions.length,'{count} suggestion ready.','{count} suggestions ready.'):tr('New suggestions appear as you listen.')):tr('Off · Your selected tracks still play.');
 $('sidebar-autoplay-list').innerHTML=suggestions.slice(0,2).map(t=>`<button class="queue-item" data-sidebar-queue="${esc(t.queueId)}">${art(t,'queue-art')}<span><strong>${esc(t.title)}</strong><small>${esc(t.artist)}</small></span></button>`).join('');
 queuePanel?.render();
}
function renderTogetherTop(){const button=$('together-top');if(!button)return;const active=!!together?.isActive?.(),count=together?.participantCount?.()||0;button.hidden=!native&&!window.breezeTogether;button.classList.toggle('active',active);const label=active?tr('Breeze Together · {count}/4',{count}):tr('Breeze Together');button.setAttribute('aria-label',label);button.title=label;const badge=button.querySelector('.together-top-count');if(badge)badge.textContent=active&&count?String(count):'';}
let sidebarArtworkUrl;
function renderSidebarArtwork(track) {
 const mount=$('now-art'), thumbnail=track?.thumbnail;
 const desktop=!native&&!!window.meloDesktop;
 if(desktop&&thumbnail&&thumbnail===sidebarArtworkUrl)return;
 sidebarArtworkUrl=thumbnail;
 if(thumbnail){
  mount.innerHTML=`<img src="${esc(thumbnail)}" alt="" referrerpolicy="no-referrer"${desktop?' data-artwork':''}>`;
  if(desktop)upgradeArtworkImages(mount,'img',640,{desktop:true});
 }else{
  mount.innerHTML=`${icon('wave')}<span class="art-label">${tr("SOUND ON.")}<br>${tr("WORLD OFF.")}</span>`;
 }
}
function renderSidebarArtist(track){
 const label=track?.artist||tr('Your queue starts with a little curiosity.');
 const link=$('now-artist-link'), text=$('now-artist');
 link.hidden=!windows||!trackArtistRef(track);
 text.hidden=!link.hidden;
 text.textContent=link.textContent=label;
}
$('now-artist-link').onclick=action(()=>openTrackArtist(effectivePlayback().track));
if($('player-remote-pill'))$('player-remote-pill').onclick=()=>deviceConnect?.openPicker();
function renderPlayer(){
 const ep=effectivePlayback();
 const t=ep.track;
 const isPlaying=ep.playing,isPreparing=ep.preparing,phase=ep.playbackPhase,isShuffle=ep.shuffle,rep=ep.repeat;
 $('sidebar-lyrics').hidden=native||!window.meloDesktop||!t||isPodcastTrack(t);
 syncDesktopPlaybackRate();renderTogetherTop();
 const remotePill=$('player-remote-pill');
 if(remotePill){
  remotePill.hidden=!ep.isRemote||television;
  if(!remotePill.hidden)remotePill.innerHTML=`${icon('devices')}<span>${esc(tr('Playing on {name}',{name:ep.remoteDeviceName}))}</span>`;
 }
 document.documentElement.dataset.playbackState=!t?'idle':(isPlaying||isPreparing)?'playing':'paused';window.__breezePlaybackState={track:t||null,playing:!!isPlaying,preparing:!!isPreparing};window.dispatchEvent(new CustomEvent('breeze:playback',{detail:window.__breezePlaybackState}));for(const id of ['like-button','dislike-button','save-current','player-like','expand-player','download-current','current-options'])$(id).disabled=!t;$('player-title').textContent=t?.title||tr('A good moment starts here');$('player-artist').textContent=isPreparing?(phase==='recovering'?tr('Reconnecting…'):phase==='resolving'?tr('Finding audio…'):tr('Buffering audio…')):t?.artist||(ep.isRemote?tr('Controlling {name}',{name:ep.remoteDeviceName}):tr('Pick something to play'));$('player-cover').innerHTML=t?art(t,'inner-cover'):icon('music');$('play-button').innerHTML=isPreparing?'<span class="player-spinner"></span>':icon(isPlaying?'pause':'play');$('play-button').classList.toggle('is-loading',isPreparing);$('play-button').dataset.phase=phase;$('play-button').setAttribute('aria-busy',String(isPreparing));$('play-button').setAttribute('aria-label',isPreparing?tr('Cancel loading'):isPlaying?tr('Pause'):tr('Play'));$('play-button').title=isPreparing?tr('Loading audio · click to pause'):isPlaying?tr('Pause'):tr('Play');$('now-title').textContent=t?.title||tr('Find your next favorite');renderSidebarArtist(t);renderSidebarArtwork(t);const nextAccentKey=`${t?.id||''}|${t?.thumbnail||''}`;if(nextAccentKey!==lastAccentTrackKey){lastAccentTrackKey=nextAccentKey;refreshArtworkAccent(t);}$('quality-button').textContent=tr(state.settings.quality.toUpperCase());$('now-detail').textContent='';const liked=t&&state.reactions[t.id]==='like';$('like-button').classList.toggle('is-liked',!!liked);$('player-like').classList.toggle('is-liked',!!liked);$('dislike-button').classList.toggle('is-disliked',hasNegativeFeedback(t));$('dislike-button').setAttribute('aria-pressed',String(hasNegativeFeedback(t)));$('shuffle-button').classList.toggle('active',isShuffle);$('shuffle-button').setAttribute('aria-pressed',String(isShuffle));$('transport-shuffle').classList.toggle('active',isShuffle);$('repeat-button').classList.toggle('active',rep!=='off');$('repeat-button').setAttribute('aria-pressed',String(rep!=='off'));$('transport-shuffle').setAttribute('aria-pressed',String(isShuffle));$('repeat-button').title=tr(`Repeat ${rep}`);$('repeat-button').setAttribute('aria-label',tr(`Repeat ${rep}`));$('repeat-button').innerHTML=icon('repeat')+(rep==='one'?'<sup>1</sup>':'');$('personalization-note').textContent=state.settings.personalization?tr('Suggestions learn separately from your likes and listening in each category.'):tr('Personalization is off. Suggestions use only the listening mode you choose.');renderProgress();renderQueue();updateDownloadActions();if(!ep.isRemote)deviceConnect?.onPlaybackChange();
}
function renderProgress(){const ep=effectivePlayback();if(!seekControl?.isEditing)$('elapsed').textContent=formatTime(ep.currentTime);$('duration').textContent=formatTime(ep.duration);seekControl?.render();renderVolume();nowPlaying?.render();}
function renderVolume(){const ep=effectivePlayback();const raw=ep.isRemote?ep.volume:Number($('volume').value);const value=Math.min(1,Math.max(0,Number(raw)||0));if(ep.isRemote)$('volume').value=value;$('volume').style.setProperty('--volume-fill',`${value*100}%`);$('volume').setAttribute('aria-valuetext',`${Math.round(value*100)}%`);$('volume').title=`${tr('Volume')} ${Math.round(value*100)}%`;}
function renderBottomNavigation(){document.querySelectorAll('[data-main-view]').forEach(b=>{const selected=queuePanel?.isOpen?'queue':currentView==='downloads'&&!native?'downloads':['home','search'].includes(currentView)?'home':'library',active=b.dataset.mainView===selected;b.classList.toggle('active',active);b.setAttribute('aria-current',active?'page':'false');if(b.dataset.mainView==='queue')b.setAttribute('aria-expanded',String(!!queuePanel?.isOpen));});}
function showView(id){searchHelper?.close();if(id==='home'&&currentView!=='home'&&homeSyncStale)rebuildHomeNow();if(id!==currentView||id==='podcasts'&&mode!=='podcasts')recordNavigation();if(currentView==='search'&&id!=='search'){lastSearches.set(mode,searchSnapshot());cancelSearch();}if(id==='podcasts')setModeDisplay('podcasts');currentView=id;renderMain();$('main-panel').scrollTop=0;setLibraryOpen(false);}
function cancelSearch(){++searchSeq;searchAbort?.abort();searchAbort=null;searchMoreAbort?.abort();searchMoreAbort=null;searchCursor=null;searchMoreLoading=false;searchMoreError='';loading=false;}
function renderModeTabs(){
 for(const button of document.querySelectorAll('[data-mode],[data-drawer-mode]')){
  const key=button.dataset.mode||button.dataset.drawerMode;
  const enabled=isModeEnabled(state,key);
  button.classList.toggle('hidden',!enabled);
  button.disabled=!enabled;
  button.classList.toggle('active',key===mode);
  button.setAttribute('aria-pressed',String(key===mode));
 }
}
function setModeDisplay(next){mode=isModeEnabled(state,next)?next:firstEnabledMode(state);renderModeTabs();$('mode-hint').textContent=mode==='quran'?tr('A moment to reflect.'):mode==='podcasts'?tr('Stay a little curious.'):tr('A little more you.');}
function adoptPlaybackKind(){ /* Browsing and playback are independent. */ }
// 0.6.31: on the phone a search or an opened artist/album releases the search box, so the keyboard closes.
function releaseSearchInput(){const input=$('search-input');if(!television&&document.activeElement===input)input.blur();}
async function search(q,{record=true,genre=null}={}){
 searchHelper?.close();
 q=q.trim();if(!q)return;releaseSearchInput();if(mode==='podcasts'&&/^https:\/\//i.test(q)&&!parseYoutube(q)){showView('podcasts');return podcasts.preview(q).catch(error=>toast(error.message,'error'));}
 if(record&&(currentView!=='search'||searchQuery!==q))recordNavigation();
 searchMoreAbort?.abort();searchMoreAbort=null;searchCursor=null;searchQuery=q;searchMoreLoading=false;searchMoreError='';searchEntities=[];catalogPage=mode==='music'&&MUSIC_GENRES.some(([id])=>id===genre)?{type:'genre',id:genre}:null;searchTrail=[];searchNotice='';
 if(record&&!genre&&recordSearchHistory(state,q,mode)){persistSoon({passiveCloudSync:true});discovery?.render();}
 if(catalogPage?.type==='genre'){searchScope='catalog';searchType='songs';$('search-input').value='';}
 if(androidPhone&&!catalogPage)$('search-input').value=q;
 const requestMode=mode,seq=++searchSeq;searchAbort?.abort();const request=new AbortController();searchAbort=request;
 currentView='search';searchTitle=q;searchTracks=[];loading=true;$('error-banner').classList.add('hidden');renderMain();$('main-panel').scrollTop=0;
 try{
   const result=await requestVisibleSearch(q,requestMode,{signal:request.signal});
   if(seq!==searchSeq||requestMode!==mode||request.signal.aborted)return;
   acceptSearchResult(result,requestMode);searchTitle=result.title||q;remember(searchTracks);persistSoon({passiveCloudSync:true});
   if(desktopPlayer&&searchTracks[0])desktopPlayer.prepare(searchTracks[0],state.settings.quality,{idle:true});
 }catch(error){if(seq!==searchSeq||requestMode!==mode||error.name==='AbortError')return;$('error-banner').textContent=tr(error.message);$('error-banner').classList.remove('hidden');}
 finally{if(searchAbort===request)searchAbort=null;if(seq===searchSeq&&requestMode===mode){loading=false;renderMain();}}
}

function renderSearchMore(){
 const element=$('search-more');element.classList.toggle('hidden',currentView!=='search'||loading||(!searchTracks.length&&!searchEntities.length&&!searchCursor));
 if(element.classList.contains('hidden'))return;
 element.innerHTML=searchMoreLoading?`<p><span class="player-spinner"></span> ${tr("Loading more results…")}</p>`:searchMoreError?`<p>${esc(searchMoreError)}</p><button class="button secondary" id="more-results">${tr("Try again")}</button>`:searchCursor?`<button class="button secondary" id="more-results">${tr("Load more results")}</button><p>${tr("More results load as you scroll.")}</p>`:`<p>${tr('You’ve reached the available results.')}</p>`;
 const button=$('more-results');if(button)button.onclick=action(loadMoreResults);
}
async function loadMoreResults(){
 if(currentView!=='search'||loading||searchMoreLoading||!searchCursor)return;
 const seq=searchSeq,requestMode=mode,cursor=searchCursor,request=new AbortController();searchMoreAbort=request;searchMoreLoading=true;searchMoreError='';renderSearchMore();
 try{
   const result=await requestVisibleSearch(searchQuery,requestMode,{cursor,signal:request.signal});
   if(seq!==searchSeq||requestMode!==mode||currentView!=='search'||request.signal.aborted)return;
   const seen=new Set(searchTracks.map(t=>t.id)),fresh=(result.tracks||[]).map(t=>safeTrack({...t,kind:requestMode})).filter(t=>t&&!seen.has(t.id)&&(seen.add(t.id),true));
   searchTracks.push(...fresh);const entities=new Map(searchEntities.map(e=>[e.type+':'+e.id,e]));for(const value of result.entities||[]){const e=cleanCatalogEntity(value);if(e)entities.set(e.type+':'+e.id,e);}searchEntities=[...entities.values()];searchCursor=result.nextCursor&&result.nextCursor!==cursor?result.nextCursor:null;remember(fresh);persistSoon({passiveCloudSync:true});renderMain();
 }catch(error){if(seq===searchSeq&&requestMode===mode&&error.name!=='AbortError')searchMoreError=error.message||tr('Could not load more results. Try again.');}
 finally{if(searchMoreAbort===request)searchMoreAbort=null;if(seq===searchSeq&&requestMode===mode){searchMoreLoading=false;renderSearchMore();}}
}
async function requestSearch(q,requestMode,options={}){
 if(options.signal?.aborted)throw new DOMException('Search cancelled','AbortError');
 const region=effectiveRegion();
 const matched=requestMode==='music'?(GENRES.find(g=>(g.searchQuery||'').toLowerCase()===q.trim().toLowerCase()||(g.label+' music audio').toLowerCase()===q.trim().toLowerCase())||detectGenreQuery(q)):null;
 if(matched){
  const result=await requestCatalog('genre',{id:matched.id,region},options).catch(()=>null);
  if(options.signal?.aborted)throw new DOMException('Search cancelled','AbortError');
  if(result?.tracks?.length)return result;
 }
 const result=['music','podcasts'].includes(requestMode)&&!parseYoutube(q)?await requestCatalog('search',{q,type:requestMode==='podcasts'?'episodes':'songs',versions:'standard',region,cursor:options.cursor},options):await requestYoutube(q,requestMode,options);
 if(options.signal?.aborted)throw new DOMException('Search cancelled','AbortError');
 return {...result,tracks:(result.tracks||[]).map(t=>safeTrack({...t,kind:requestMode})).filter(Boolean)};
}

async function switchListeningMode(next){
 if(!['music','podcasts','quran'].includes(next)||!isModeEnabled(state,next)||next===mode)return;
 searchHelper?.close();
 recordNavigation();
 if(currentView==='search')lastSearches.set(mode,searchSnapshot());
 ++modeChangeSeq;cancelSearch();clearTimeout(hoverTimer);hoverRow=null;
 setModeDisplay(next);searchType=next==='podcasts'?'episodes':'songs';currentView='home';searchTracks=[];searchEntities=[];catalogPage=null;searchTitle=next==='quran'?'Quran':next==='podcasts'?'Podcasts':'Music';
 $('error-banner').classList.add('hidden');renderMain();renderQueue();discovery?.refresh();
}
let desktopFailureStreak=0;
const desktopPlayer = native ? null : new (await desktopPlayerModule).DesktopPlayer($('audio'), {
 resolve:(track,quality,options)=>api('/api/resolve',{id:track.id,track,quality,purpose:options.purpose||'playback',refresh:options.refresh},{signal:options.signal}),
 prepareSource:(resolved,_track,_quality,{signal,maxBytes})=>api('/api/prepare',{streamUrl:resolved.streamUrl,maxBytes}, {signal}),
 shouldPrepareAudio:()=>offline?.snapshot.settings.preparationEnabled===true&&navigator.onLine!==false&&!navigator.connection?.saveData,
 onState:snapshot=>{if(current?.id!==snapshot.trackId)return;const changed=playbackPhase!==snapshot.phase;playing=snapshot.playing;preparing=snapshot.loading;playbackPhase=snapshot.phase;currentTime=snapshot.currentTime;currentDuration=snapshot.duration;currentQualityLabel=snapshot.qualityLabel;if(changed){renderPlayer();updateTrackIndicators();together?.onLocalPlaybackChanged();}else renderProgress();if(!deviceConnect?.isControllingRemote())deviceConnect?.onPlaybackChange(changed?{immediate:true}:undefined);if(changed&&snapshot.phase==='playing'){const next=queue[queueIndex+1];if(next)desktopPlayer.prepare(next,state.settings.quality);}},
 onError:error=>{void advanceAfterDesktopFailure(error).catch(()=>toast(error.message,'error'));}
});
function updateTrackIndicators(){
 const ep=effectivePlayback(),t=ep.track;
 $('track-list').querySelectorAll('[data-track]').forEach(row=>{
   const id=row.dataset.trackId,title=row.querySelector('.track-title')?.textContent||'track';
   const selected=!!t&&!!id&&id===t.id&&row.dataset.trackKind===t.kind;
   row.classList.toggle('playing',selected);row.classList.toggle('is-loading',selected&&ep.preparing);
   const control=row.querySelector('.track-number');if(!control)return;
   control.innerHTML=selected&&ep.preparing?'<span class="player-spinner"></span>':'<span class="track-index">'+(Number(row.dataset.track)+1)+'</span><span class="row-play-icon">'+icon(selected&&ep.playing?'wave':'play')+'</span>';
   control.setAttribute('aria-label',(selected&&ep.preparing?'Loading ':selected&&ep.playing?'Playing ':'Play ')+title);
 });
}

let nativePlayIntent, togetherSpeakerOnly=false;
const togetherQueueAuthors=new Map();
function recordTogetherAuthors(tracks=[]){
 for(const t of tracks||[]){
  if(t?.queueId&&(t.addedBy||t.addedById)){
   togetherQueueAuthors.set(t.queueId,{addedBy:t.addedBy||'',addedById:t.addedById||''});
  }
 }
}
function annotateTogetherTrack(track){
 if(!track)return track;
 if(track.addedBy)return track;
 const meta=track.queueId?togetherQueueAuthors.get(track.queueId):null;
 return meta?.addedBy?{...track,addedBy:meta.addedBy,addedById:meta.addedById}:track;
}
function annotateTogetherQueue(tracks=[]){
 return (tracks||[]).map(annotateTogetherTrack);
}
function playCollectionTrack(track,index=null){
 if(!track)return;
 const tracks=viewTracks(),at=Number.isInteger(index)?index:tracks.indexOf(track);
 const collection=(native||windows)&&(currentView!=='search'||catalogPage?.type==='playlist')&&currentView!=='home'&&at>=0;
 return playTrack(track,collection?tracks:null,collection?at:null);
}
async function playTrack(t,newQueue=null,index=null,roomTarget=null,afterFailure=false,startPositionSec=0){
 if(!t)return;
 if(!afterFailure)desktopFailureStreak=0;
 if(!roomTarget&&deviceConnect?.isControllingRemote()){
  const ep=effectivePlayback(),targetKind=trackKind(t);
  let nextQueue=newQueue?normalizeQueue(newQueue):ep.queue.filter(item=>trackKind(item)===targetKind);
  let baseIdx=newQueue?-1:(ep.track&&trackKind(ep.track)===targetKind?nextQueue.findIndex(item=>item.queueId===ep.track.queueId):-1);
  let targetIndex;
  if(!newQueue&&!t.queueId&&ep.track?.id!==t.id){
   const played=baseIdx>=0?nextQueue.slice(0,baseIdx+1):[];
   nextQueue=[...played,queueEntry({...t,queueOrigin:'context'})];
   targetIndex=played.length;
  }else{
   targetIndex=Number.isInteger(index)&&nextQueue[index]?.id===t.id?index:t.queueId?nextQueue.findIndex(item=>item.queueId===t.queueId):ep.track?.id===t.id&&nextQueue[baseIdx]?.id===t.id?baseIdx:nextQueue.findIndex((item,i)=>i>baseIdx&&item.id===t.id);
   if(targetIndex<0){targetIndex=Math.min(Math.max(baseIdx+1,0),nextQueue.length);nextQueue.splice(targetIndex,0,queueEntry({...t,queueOrigin:'context'}));}
  }
  const chosen=nextQueue[targetIndex];
  const winStart=Math.max(0,nextQueue.length-100);
  deviceConnect.sendCommand('play',{track:chosen,queue:nextQueue.slice(winStart),index:targetIndex-winStart});
  return;
 }
 if(!roomTarget&&together?.isActive()&&!together.isHost()){
  if(!together.canControlPlayback()){toast(tr('Playback control is limited to the host.'),'error');return;}
  const nextQ=newQueue?annotateTogetherQueue(normalizeQueue(newQueue)):[...queue];
  const tIdx=Number.isInteger(index)&&nextQ[index]?.id===t.id?index:nextQ.findIndex(item=>item.id===t.id);
  return together.sendPlaybackCommand('play',{track:t,queue:nextQ,index:tIdx>=0?tIdx:undefined});
 }
 if(native&&!nativeReady)await ensureNativePlaybackState();
 if(current?.id!==t.id)recordCurrentListening();
 adoptPlaybackKind(t,newQueue||queue);
 let nextQueue,baseIndex=queueIndex;
 if(newQueue){
  nextQueue=annotateTogetherQueue(normalizeQueue(newQueue));
 }else if(!together?.isActive()){
  const targetKind=trackKind(t);
  const hasOther=queue.some(item=>trackKind(item)!==targetKind);
  if(hasOther){
   nextQueue=queue.filter(item=>trackKind(item)===targetKind);
   baseIndex=current&&trackKind(current)===targetKind?nextQueue.findIndex(item=>item.queueId===current.queueId):-1;
  }else{
   nextQueue=[...queue];
  }
 }else{
  nextQueue=[...queue];
 }
 let targetIndex;
 if(!newQueue&&!t.queueId&&!together?.isActive()&&current?.id!==t.id){
  const played=baseIndex>=0?nextQueue.slice(0,baseIndex+1):[];
  nextQueue=[...played,queueEntry({...t,queueOrigin:'context'})];
  targetIndex=played.length;
 }else{
  targetIndex=Number.isInteger(index)&&nextQueue[index]?.id===t.id?index:t.queueId?nextQueue.findIndex(item=>item.queueId===t.queueId):current?.id===t.id&&nextQueue[baseIndex]?.id===t.id?baseIndex:nextQueue.findIndex((item,i)=>i>baseIndex&&item.id===t.id);
  // 0.6.50: a song started directly is 'context' (where suggestions start); Add to queue / Play next stay 'manual'.
  if(targetIndex<0){targetIndex=Math.min(Math.max(baseIndex+1,0),nextQueue.length);nextQueue.splice(targetIndex,0,queueEntry({...t,queueOrigin:'context'}));}
 }
 t=nextQueue[targetIndex];
 const sameTrack=current?.id===t.id,sameSelection=sameTrack&&current?.queueId===t.queueId&&targetIndex===queueIndex;
 queue=nextQueue;queueIndex=targetIndex;++queueRevision;
 if(!roomTarget&&sameSelection&&(preparing||playing)){renderQueue();syncNativeQueue();return activePlayPromise;}
 if(!roomTarget&&sameSelection&&desktopPlayer?.loaded&&playbackPhase==='paused'){renderQueue();await desktopPlayer.resume();together?.onLocalPlaybackChanged({immediate:true});return;}
 deadlineExpired();const seq=++playSeq;
 const initialPosSec=roomTarget?Number(roomTarget.positionSec)||0:(Number(startPositionSec)>0?Number(startPositionSec):0);
 const resumeAt=['podcasts','quran'].includes(t.kind)?Number(state.resume?.[t.id]?.position)||0:0;
 current=t;pruneAutoplayQueue();listeningSample={id:t.id,position:0,at:Date.now(),started:false};currentQualityLabel='';currentTime=0;currentDuration=t.duration;playing=false;preparing=true;playbackPhase='resolving';renderPlayer();renderMain();updateTrackIndicators();
 activePlayPromise=(async()=>{
   try{
     let started;
     if(native){const selectedQueue=[...queue],selectedIndex=queueIndex,selectedQuality=state.settings.quality;await nativeCall('volume',{value:television?1:state.settings.volume});if(seq!==playSeq||roomTarget&&!roomTarget.isCurrentRoom())return;await nativeCall('play',{...(initialPosSec>0?{resumeAtMs:Math.round(initialPosSec*1000)}:{}),id:t.id,quality:selectedQuality,track:t,title:t.title,artist:t.artist,queue:selectedQueue,index:selectedIndex,repeat,shuffle,autoplay:state.settings.autoplay,autoplayContext:nativeAutoplayContext(t)});started=true;}
     else started=await desktopPlayer.play(t,state.settings.quality,{volume:state.settings.volume,restart:sameTrack&&!sameSelection,position:initialPosSec});
     if(seq!==playSeq||!started)return;
     if(!roomTarget&&!initialPosSec&&resumeAt>=5&&(!t.duration||resumeAt<t.duration-10))await seekTo(resumeAt);
     if(seq!==playSeq||current?.queueId!==t.queueId)return;
     if(native){preparing=false;playbackPhase=playing?'playing':'buffering';}
     state.history=[t,...state.history.filter(x=>x.id!==t.id)].slice(0,100);remember([t]);persistSoon({passiveCloudSync:true});historySyncSoon();setupMediaSession(t);renderPlayer();updateTrackIndicators();
     if(desktopPlayer)void prepareAutoplaySuggestions();
   }catch(error){
     if(seq!==playSeq)return;
     if(error.name==='AbortError'){
       if(error.playbackSnapshot){
         preparing=false;
         window.__nativeEvent(error.playbackSnapshot);
       }
       return;
     }
     preparing=false;playing=false;playbackPhase='error';renderPlayer();updateTrackIndicators();
     if(!/replaced|cancel/i.test(error.message))toast(error.message,'error');
   }
 })();
 return activePlayPromise;
}

function nativeActive(){return native&&!!current;}
async function pauseLocalPlayback(){
 if(!playing&&!preparing)return;
 ++playSeq;
 preparing=false;playing=false;playbackPhase=current?'paused':'idle';
 if(desktopPlayer)desktopPlayer.pause();
 else if(native)await nativeCall('pause');
 renderPlayer();updateTrackIndicators();
}
async function togglePlay(){
 if(deviceConnect?.isControllingRemote()){
  const ep=effectivePlayback();
  if(!ep.track){
   if(ep.queue.length)return playTrack(ep.queue[0],null,0);
   const tracks=viewTracks();
   if(tracks.length)return currentView==='search'&&!catalogPage?playTrack(tracks[0]):playTrack(tracks[0],tracks,0);
   toast(tr('Search for something to play first.'));
   return;
  }
  deviceConnect.sendCommand(ep.playing||ep.preparing?'pause':'resume');
  return;
 }
 if(together?.isActive()&&!together.isHost()){
  if(!together.canControlPlayback()){toast(tr('Playback control is limited to the host.'),'error');return;}
  return together.sendPlaybackCommand(together.getStatus().playback?.playing || together.getStatus().playback?.loading ? 'pause' : 'resume');
 }
 if(!current){if(queue.length)return playTrack(queue[0],null,0);const tracks=viewTracks();if(tracks.length)return currentView==='search'&&!catalogPage?playTrack(tracks[0]):playTrack(tracks[0],tracks,0);toast(tr('Search for something to play first.'));return;}
 if(deadlineExpired())return;
 if(desktopPlayer){if(preparing||playing){++playSeq;desktopPlayer.pause();}else await desktopPlayer.resume();together?.onLocalPlaybackChanged({immediate:true});return;}
 if(preparing){++playSeq;preparing=false;await nativeCall('pause');playing=false;playbackPhase='paused';}
 else if(playing){await nativeCall('pause');playing=false;playbackPhase='paused';}
 else{await nativeCall('resume');}
 renderPlayer();updateTrackIndicators();together?.onLocalPlaybackChanged({immediate:true});
}

async function nextTrack(manual=true){
 if(deviceConnect?.isControllingRemote()){deviceConnect.sendCommand('next');return;}
 if(together?.isActive()&&!together.isHost()){
  if(!together.canControlPlayback()){toast(tr('Playback control is limited to the host.'),'error');return;}
  return together.sendPlaybackCommand('next');
 }
 pruneAutoplayQueue();recordCurrentListening({skipped:manual,completed:!manual});if(native){await ensureNativePlaybackState();const r=await nativeCall('next',{autoplayContext:nativeAutoplayContext(current)});together?.onLocalPlaybackChanged({immediate:true});return r;}if(!queue.length)return;
 if(!manual&&repeat==='one')return playTrack(current,null,queueIndex);
 let i=shuffle&&queue.length>1?Math.floor(Math.random()*(queue.length-1)):queueIndex+1;if(shuffle&&i>=queueIndex)i++;
 if(i>=queue.length||queue[i]?.queueOrigin==='autoplay'&&(!state.settings.autoplay||repeat==='all')){
   if(repeat==='all')i=0;
   else if(state.settings.autoplay)return suggestNext();
   else {++playSeq;if(desktopPlayer)desktopPlayer.pause();else if(native)await nativeCall('pause');playing=false;preparing=false;playbackPhase='paused';renderPlayer();together?.onLocalPlaybackChanged({immediate:true});return;}
 }
 return playTrack(queue[i],null,i);
}
async function previousTrack(){if(deviceConnect?.isControllingRemote()){deviceConnect.sendCommand('previous');return;}if(together?.isActive()&&!together.isHost()){if(!together.canControlPlayback()){toast(tr('Playback control is limited to the host.'),'error');return;}return together.sendPlaybackCommand('previous');}if(currentTime>3)return seekTo(0);if(queueIndex>0)return playTrack(queue[queueIndex-1],null,queueIndex-1);}
async function seekTo(seconds, fromRoom=false){if(!Number.isFinite(seconds))return;if(!fromRoom&&deviceConnect?.isControllingRemote()){deviceConnect.sendCommand('seek',{seconds});return;}if(!fromRoom&&together?.isActive()&&!together.isHost()){if(!together.canControlPlayback()){toast(tr('Playback control is limited to the host.'),'error');return;}return together.sendPlaybackCommand('seek',{seconds});}if(nativeActive()){await nativeCall('seek',{seconds,roomReason:fromRoom||'user'});currentTime=seconds;}else if(desktopPlayer){if(!await desktopPlayer.seek(seconds))return;currentTime=$('audio').currentTime;}renderProgress();if(!fromRoom)together?.onLocalPlaybackChanged({immediate:true,reason:'seek'});}
function prepareAutoplaySuggestions(){
 const seed=autoplayAnchor();
 if(!desktopPlayer||!seed||!state.settings.autoplay||repeat==='all'||together?.getStatus().code)return;
 if(queueSections(queue,queueIndex,current).suggestions.length)return;
 if(autoplayLookup?.seed===seed.queueId)return autoplayLookup.promise;
 autoplayLookup?.controller.abort();
 const controller=new AbortController(),request={seed:seed.queueId,controller};
 const valid=()=>autoplayAnchor()?.queueId===seed.queueId&&state.settings.autoplay&&repeat!=='all'&&!together?.getStatus().code&&!controller.signal.aborted;
 const rank=tracks=>recommend(eligibleAutoplayTracks(tracks,seed.kind),state,seed.kind,[seed.id,...queue.map(t=>t.id)],{current:seed});
 autoplayLookup=request;
 request.promise=Promise.resolve().then(async()=>{
  let candidates=[];
  // 0.6.44: follow the playing song through YouTube Music's radio for it; taste only reorders.
  if(seed.kind==='music'&&seed.source==='youtube'&&/^[\w-]{11}$/.test(seed.id)&&navigator.onLine!==false){
   try{
    const signal=AbortSignal.any([controller.signal,AbortSignal.timeout(10000)]);
    // 0.6.48-0.6.50: blend the radios of the started song and songs added after it (up to seven; different artists first).
    const seeds=[seed,...mixSeedTracks(queue,seed,7,queueIndex)];
    const radios=await Promise.allSettled(seeds.map(s=>requestCatalog('radio',{id:s.id,region:effectiveRegion()},{signal})));
    if(!valid())return;
    const taken=new Set([seed.id,...queue.map(t=>t.id)]);
    const related=eligibleAutoplayTracks(interleaveTracks(radios.map(r=>r.status==='fulfilled'?r.value?.tracks||[]:[])).map(t=>safeTrack({...t,kind:'music'})).filter(Boolean),'music').filter(t=>!taken.has(t.id)&&!hasNegativeFeedback(t));
    remember(related);
    candidates=orderByTaste(related,state.settings.personalization===false?[]:tasteArtists(state,'music'));
   }catch(error){if(!valid())return;}
  }
  let pool=[...searchTracks,...state.knownTracks];
  if(navigator.onLine===false)pool=pool.filter(track=>offline?.completed(track.id));
  if(!candidates.length)candidates=rank(pool);
  if(!candidates.length&&navigator.onLine!==false){
   for(const query of recommendationQueries(state,seed.kind,{limit:2,current:seed,region:effectiveRegion()})){
    if(!valid())return;
    try{
     const signal=AbortSignal.any([controller.signal,AbortSignal.timeout(10000)]);
     const result=await requestSearch(query,seed.kind,{signal,purpose:'prefetch'});
     if(!valid())return;
     remember(result.tracks);
     candidates=rank(result.tracks);
     if(candidates.length)break;
    }catch(error){if(!valid())return;}
   }
  }
  if(!valid()||!candidates.length||deadlineExpired())return;
  const choices=uniqueAutoplaySuggestions(candidates,queue,seed).slice(0,Math.min(8,Math.max(0,1000-queue.length)));
  queue.push(...normalizeQueue(choices.map(track=>({...track,queueOrigin:'autoplay',autoplayChain:autoplayChain(seed)}))));
  renderQueue();refreshNextPreparation();
 }).finally(()=>{if(autoplayLookup===request)autoplayLookup=null;});
 return request.promise;
}
async function suggestNext(){
 const seed=current?.queueId;
 if(!seed||deadlineExpired())return;
 await prepareAutoplaySuggestions();
 if(current?.queueId!==seed||!state.settings.autoplay||deadlineExpired())return;
 const next=queueSections(queue,queueIndex,current).upcoming[0];
 if(next)return playTrack(next,null,queue.findIndex(track=>track.queueId===next.queueId));
 toast(tr('No related tracks found.'));
}
async function advanceAfterDesktopFailure(error){
 const failed=current,selection=playSeq;
 const active=()=>current?.queueId===failed?.queueId&&selection===playSeq&&playbackPhase==='error'&&!together?.getStatus().code;
 const offlineOnly=navigator.onLine===false||error.cause?.offline===true;
 if(!windows||!failed||!active()||repeat==='one'||desktopFailureStreak>=3||['NotAllowedError','SecurityError'].includes(error.cause?.name)){
  toast(error.message,'error');return;
 }
 const getNext=()=>queueSections(queue,queueIndex,current).upcoming.find(track=>
  (state.settings.autoplay||track.queueOrigin!=='autoplay')&&(!offlineOnly||offline?.completed(track.id)));
 if(!getNext()&&!offlineOnly&&state.settings.autoplay)await prepareAutoplaySuggestions();
 if(!active()||deadlineExpired())return;
 const next=getNext();
 if(!next){toast(error.message,'error');return;}
 desktopFailureStreak++;
 toast(tr('Skipped {title} because its audio could not play.',{title:failed.title}),'error');
 await playTrack(next,null,queue.findIndex(track=>track.queueId===next.queueId),null,true);
}

function setupMediaSession(t){if(native||!('mediaSession'in navigator))return;try{navigator.mediaSession.metadata=new MediaMetadata({title:t.title,artist:t.artist,album:'Breeze',artwork:t.thumbnail?[{src:t.thumbnail}]:[]});for(const [name,fn]of Object.entries({play:()=>{if(!playing&&!preparing)togglePlay();},pause:()=>{if(playing||preparing)togglePlay();},previoustrack:previousTrack,nexttrack:nextTrack,seekto:e=>seekTo(e.seekTime)}))navigator.mediaSession.setActionHandler(name,fn);}catch{}}
function hasNegativeFeedback(track){return !!track&&(state.reactions[track.id]==='dislike'||!!state.dismissedTracks?.[track.id]);}
function react(t,value){
 if(!t)return;
 const undo=value==='dislike'?hasNegativeFeedback(t):state.reactions[t.id]===value;
 state.reactions[t.id]=undo?undefined:value;
 if(state.dismissedTracks)delete state.dismissedTracks[t.id];
 remember([t]);persist();
 if(native)nativeCall('setReaction',{id:t.id,value:state.reactions[t.id]||''}).catch(()=>{});
 pruneAutoplayQueue();renderPlayer();renderMain();syncNativeQueue();
 if(value==='dislike'&&!undo)toast(tr('Removed from suggestions.'));
 // 0.6.30: liking a song on the phone keeps it offline too (Wi-Fi-only setting respected). Unliking keeps the file.
 if(value==='like'&&!undo&&native&&!television&&t.kind==='music'&&t.source==='youtube'&&offline&&!offline.saved(t.id))offline.add([t]).catch(error=>toast(error.message,'error'));
}
function setModalSheet(sheet){$('modal').classList.toggle('modal-sheet',!!sheet);$('modal-backdrop').classList.toggle('modal-sheet-open',!!sheet);}
function modal(title,html,{replace=false,sheet=false}={}){
 const body=$('modal-body'),scroll=replace?body.scrollTop:0;
 if(!replace){
  if(!$('modal-backdrop').classList.contains('hidden')){
   modalStack.push({title:$('modal-title').textContent,nodes:[...body.childNodes],cleanup:modalCleanup,focus:modalReturnFocus,active:document.activeElement,scroll:body.scrollTop,sheet:$('modal').classList.contains('modal-sheet')});
  }else{modalCleanup?.();modalStack=[];}
  modalCleanup=null;
  modalReturnFocus=document.activeElement;
 }
 $('modal-title').textContent=title;
 // 0.6.69 (Gus): on the phone the song "…" menu is a bottom sheet; every pop-up closes with a swipe down.
 if(!replace)setModalSheet(androidPhone&&sheet);
 body.innerHTML=html;
 $('modal-backdrop').classList.remove('hidden');
 $('modal-close').setAttribute('aria-label',tr(modalStack.length?'Back':'Close dialog'));
 $('modal-close').innerHTML=icon(modalStack.length?'previous':'close');
 body.scrollTop=scroll;
 syncLayers();
 hydrate(body);
 if(!replace)setTimeout(()=>(body.querySelector('input,button,select,summary')||$('modal-close')).focus(),0);
}
/**
 * 0.6.59: Settings → Clear history & preferences. The old button kept listening stats on the account, so they
 * came back after a sync. Each part sets a cleared-at mark that cloud sync carries to the account and the other
 * signed-in devices. Likes, playlists, downloads and settings are never touched.
 */
function openClearHistoryDialog(){
 const signedIn=!!cloudAccount?.getStatus?.()?.signedIn;
 const row=(id,label,hint,checked)=>`<label class="setting-row"><span><strong>${tr(label)}</strong><small>${tr(hint)}</small></span><input class="switch" id="${id}" type="checkbox" ${checked?'checked':''}></label>`;
 modal(tr('Clear history & preferences'),`<div class="clear-history-dialog">
  ${row('clear-part-listening','Listening history','Recently played, songs already played in the queue, and how much you listened to each song.',true)}
  ${row('clear-part-searches','Searches','Recent searches and artists you opened.',true)}
  ${row('clear-part-interests','Genres & interests','Genres, artists, topics and reciters you picked.',true)}
  ${row('clear-part-dislikes','Dislikes & hidden songs','Songs you disliked or hid from suggestions.',false)}
  <p class="form-hint">${tr(signedIn?'Clears it on every device signed in to your account.':'Only this device.')}</p>
  <p class="form-hint">${tr('Your likes, playlists, downloads and settings stay.')}</p>
  <button type="button" class="button primary" id="clear-history-confirm">${tr('Clear')}</button>
 </div>`);
 $('clear-history-confirm').onclick=()=>{
  const picked=id=>!!$(id)?.checked,listening=picked('clear-part-listening'),searches=picked('clear-part-searches'),interests=picked('clear-part-interests'),dislikes=picked('clear-part-dislikes');
  if(!listening&&!searches&&!interests&&!dislikes){closeModal();return;}
  const now=Date.now();
  if(listening){state.history=[];state.listeningStats={};state.historyClearedAt=now;seenClears.history=now;tasteCache={at:0,value:null};}
  if(searches){state.searchHistory={music:[],podcasts:[],quran:[]};state.searchClearedAt=now;seenClears.search=now;forgetKnownArtists();}
  if(interests){state.preferences={};ensurePreferenceState(state);}
  if(dislikes){for(const [id,value] of Object.entries(state.reactions||{}))if(value==='dislike')delete state.reactions[id];state.dismissedTracks={};if(native)nativeCall('syncReactions',{reactions:state.reactions}).catch(()=>{});}
  persist();closeModal();renderLibrary();if(['recent','home','search'].includes(currentView))renderMain();
  // 0.6.74 (Gus: "doesnt delete anything"): Home rebuilds its shelves (the clear markers are in its shelf key) and refetches
  // suggestions that came from the old history; the queue drops what was already played. Current and upcoming songs stay.
  discovery?.render();discovery?.refresh({force:true});
  if(listening&&queueIndex>0)void applyQueueEdit({action:'clearPlayed'}).catch(()=>{});
  if(signedIn)cloudAccount?.syncNow?.({initialMerge:false,quiet:true})?.catch?.(()=>{});
  toast(tr('Cleared.'));
 };
}
function closeModal(){closeMaterialMenu();modalCleanup?.();modalCleanup=null;const parent=modalStack.pop();if(parent){setModalSheet(parent.sheet);$('modal-title').textContent=parent.title;$('modal-body').replaceChildren(...parent.nodes);modalCleanup=parent.cleanup;modalReturnFocus=parent.focus;$('modal-body').scrollTop=parent.scroll;$('modal-close').setAttribute('aria-label',modalStack.length?tr('Back'):tr('Close dialog'));$('modal-close').innerHTML=icon(modalStack.length?'previous':'close');syncLayers();if(parent.active?.isConnected)parent.active.focus({preventScroll:true});const eqVal=document.querySelector('#settings-open-eq .m3-picker-value');if(eqVal)eqVal.textContent=equalizerSummaryLabel(state.settings.equalizer);return;}$('modal-backdrop').classList.add('hidden');setModalSheet(false);syncLayers();if(modalReturnFocus?.isConnected)modalReturnFocus.focus();if(health.androidUpdates)Promise.resolve().then(androidUpdates.maybeOffer);}
function createPlaylist(tracks=[]){modal(tr('A new collection'),`<form id="playlist-form"><label class="field">${tr("Playlist name")}<input id="playlist-name" maxlength="100" placeholder="${tr('A name, a mood, a little feeling…')}" required></label><label class="field">${tr("A few words about it")} <span class="subtle">${tr("(optional)")}</span><input id="playlist-description" maxlength="300" placeholder="${tr("What does this collection sound like?")}"></label><p class="form-hint">${tr("Your playlists belong to you. No YouTube or Google account needed.")}</p><div class="modal-footer"><button class="button primary" type="submit">${tr("Create playlist")}</button></div></form>`);$('playlist-form').onsubmit=e=>{e.preventDefault();const name=$('playlist-name').value.trim();if(!name)return;const id=crypto.randomUUID?.()||`playlist-${Date.now()}`;state.playlists.push({id,name,kind:tracks[0]?.kind||mode,description:$('playlist-description').value.trim(),tracks:[...tracks],color:state.playlists.length%3});persist();closeModal();showView(id);toast(tr('A little space, just for you. Playlist created.'));};}
function addToPlaylist(tracks){if(!tracks.length)return;modal(tr('Add to playlist'),`<div class="library-list">${librarySnapshot(state,tracks[0]?.kind||mode).playlists.map(p=>`<button class="library-item" data-add="${esc(p.id)}"><span class="library-art art-${p.color%3}">${icon('music')}</span><span class="library-copy"><strong>${esc(p.name)}</strong><small>${countLabel(p.visibleTracks.length,'{count} track','{count} tracks')}</small></span>${icon('plus')}</button>`).join('')}</div><button class="button secondary" id="save-new">${icon('plus')}${tr('Create a new playlist')}</button>`);$('modal-body').querySelectorAll('[data-add]').forEach(b=>b.onclick=()=>{const p=state.playlists.find(p=>p.id===b.dataset.add);const seen=new Set(p.tracks.map(t=>t.id));const fresh=tracks.filter(t=>!seen.has(t.id));p.tracks.push(...fresh);remember(fresh);persist();closeModal();renderLibrary();if(currentView===p.id)renderMain();toast(countLabel(fresh.length,'{count} track saved to {title}.','{count} tracks saved to {title}.',{title:p.name}));});$('save-new').onclick=()=>createPlaylist(tracks);}
function playlistOptions(playlistId) {
 const playlist = state.playlists.find(item => item.id === playlistId);
 if(!playlist)return;
 modal(tr('Playlist options'),`<div class="option-list">
   <button class="button secondary" id="edit-playlist">${icon('edit-interests')}${tr('Edit playlist')}</button>
   <button class="button danger" id="delete-playlist">${icon('trash')}${tr('Delete playlist')}</button>
  </div>`);
 $('edit-playlist').onclick=()=>editPlaylist(playlist,true);
 $('delete-playlist').onclick=()=>confirmPlaylistDeletion(playlist);
}
function editPlaylist(playlist, replace=false) {
 if(!playlist)return;
 modal(tr(replace?'Edit playlist':'Playlist options'),`<form id="edit-playlist-form">
   <label class="field">${tr('Playlist name')}<input id="rename-playlist" value="${esc(playlist.name)}" maxlength="100" required></label>
   <label class="field">${tr('A few words about it')}<input id="edit-playlist-description" value="${esc(playlist.description||'')}" maxlength="300"></label>
   <div class="modal-footer">${replace?'':`<button type="button" class="button danger" id="delete-playlist">${tr('Delete playlist')}</button>`}
    <button class="button primary" id="rename-save">${tr('Save changes')}</button>
   </div>
  </form>`,{replace});
 $('edit-playlist-form').onsubmit=event=>{
  event.preventDefault();
  const name=$('rename-playlist').value.trim();
  if(!name)return;
  playlist.name=name;
  playlist.description=$('edit-playlist-description').value.trim();
  persist();
  closeModal();
  renderMain();
 };
 if(!replace)$('delete-playlist').onclick=()=>confirmPlaylistDeletion(playlist);
 else $('rename-playlist').focus();
}
function confirmPlaylistDeletion(playlist, hasParent=true) {
 modal(tr('Delete this playlist?'),`<p>${tr('Remove')} <strong>${esc(playlist.name)}</strong> ${tr('and its track list from this device?')}</p>
  <div class="modal-footer">
   <button class="button secondary" id="delete-cancel">${tr('Keep it')}</button>
   <button class="button danger" id="delete-confirm">${tr('Delete playlist')}</button>
  </div>`);
 $('delete-cancel').onclick=closeModal;
 $('delete-confirm').onclick=()=>{
  state.playlists=state.playlists.filter(item=>item.id!==playlist.id);
  persist();
  closeModal();
  if(hasParent)closeModal();
  if(currentView===playlist.id)showView(androidPhone?'library':state.playlists[0]?.id||'liked');
  else renderMain();
 };
}
function removePlaylistTrack(playlist,track) {
 const index=playlist.tracks.indexOf(track);
 if(index<0)return;
 playlist.tracks.splice(index,1);
 persist();
 renderMain();
}
function trackMenu(t){
 if(!t)return;
 const playlist=state.playlists.find(p=>p.id===currentView),downloaded=offline?.saved(t.id)===true;
 const matches=playlist?.tracks.filter(item=>item.id===t.id);
 const playlistTrack=matches?.includes(t)?t:matches?.length===1?matches[0]:null;
 modal(t.title,`<div class="option-list"><button class="button primary" id="track-play">${icon('play')}${tr('Play now')}</button><button class="button secondary" id="track-next">${icon('next')}${tr('Play next')}</button><button class="button secondary" id="track-queue">${icon('queue')}${tr('Add to queue')}</button><button class="button secondary" id="track-save">${icon('plus')}${tr('Add to playlist')}</button>${trackArtistRef(t)?`<button class="button secondary" id="track-artist">${icon('music')}${tr('Go to artist')}</button>`:''}${trackAlbumRef(t)?`<button class="button secondary" id="track-album">${icon('library')}${tr('Go to album')}</button>`:''}${['youtube','podcast'].includes(t.source)?`<button class="button secondary" id="track-download">${icon(downloaded?'trash':'import')}${downloaded?tr('Remove download'):tr('Download audio')}</button>`:''}<button class="button ghost" id="track-dislike">${icon('dislike')}${hasNegativeFeedback(t)?tr('Undo dislike'):tr('Dislike')}</button>${playlistTrack?`<button class="button danger" id="track-remove">${icon('trash')}${tr('Remove from this playlist')}</button>`:''}</div>`,{sheet:true});
 $('track-play').onclick=action(async()=>{closeModal();await playCollectionTrack(t);});
 $('track-next').onclick=action(async()=>{await applyQueueEdit({action:'playNext',tracks:[t]});closeModal();toast(current?tr('This track will play next.'):tr('Added first in queue.'));});
 $('track-queue').onclick=action(async()=>{await enqueueTracks([t]);closeModal();});
 $('track-save').onclick=()=>addToPlaylist([t]);if($('track-artist'))$('track-artist').onclick=action(async()=>{closeModal();await openTrackArtist(t);});if($('track-album'))$('track-album').onclick=action(async()=>{closeModal();await openTrackAlbum(t);});if($('track-download'))$('track-download').onclick=action(async()=>{closeModal();if(downloaded)await offline.remove(t);else await offline.add([t]);});
 $('track-dislike').onclick=()=>{react(t,'dislike');closeModal();};if(playlistTrack)$('track-remove').onclick=()=>{closeModal();removePlaylistTrack(playlist,playlistTrack);};
}
function importDialog(){modal(tr('Bring a playlist along'),`<form id="import-form"><label class="field">${tr("Public YouTube playlist link")}<input id="import-url" type="url" placeholder="https://www.youtube.com/playlist?list=…" required></label><p class="form-hint">${tr("Imports the public track list into your own editable Breeze playlist. No account needed. Private playlists need their service account and aren't supported yet. Other services can be added later.")}</p><div class="modal-footer"><button class="button primary" id="import-submit">${tr("Import playlist")}</button></div></form>`);$('import-form').onsubmit=action(async e=>{e.preventDefault();const url=$('import-url').value.trim();if(!parseYoutube(url)?.list)throw new Error(tr('Paste a public YouTube playlist link containing a list ID.'));$('import-submit').disabled=true;$('import-submit').textContent=tr('Importing…');try{const r=native?await nativeCall('playlist',{url}):await api('/api/playlist?url='+encodeURIComponent(url));const tracks=(r.tracks||[]).map(t=>safeTrack({...t,kind:mode})).filter(Boolean);if(!tracks.length)throw new Error(tr('No accessible tracks were found in that playlist.'));const id=crypto.randomUUID?.()||`playlist-${Date.now()}`;state.playlists.push({id,kind:mode,name:r.title||tr('Imported playlist'),description:tr('Imported from YouTube · Your own editable copy'),color:state.playlists.length%3,tracks});remember(tracks);persist();closeModal();showView(id);toast(`${tr('Imported {count} tracks.',{count:tracks.length})} ${tr(r.notice||'First 100 tracks maximum per import.')}`);}finally{if($('import-submit')){$('import-submit').disabled=false;$('import-submit').textContent=tr('Import playlist');}}});}
async function setTimer(minutes){const d=minutes==null?null:timerDeadline(minutes);if(native)await nativeCall('timer',{deadline:d});deadline=d;try{sessionStorage.setItem('melo.timer',String(d||''));}catch{}renderTimer();toast(d?countLabel(Number(minutes),'Sleep timer set for {count} minute.','Sleep timer set for {count} minutes.'):tr('Sleep timer cancelled.'));closeModal();}
function deadlineExpired(){if(native)return false;if(deadline&&Date.now()>=deadline){deadline=null;++playSeq;preparing=false;sessionStorage.removeItem('melo.timer');{desktopPlayer?desktopPlayer.pause():$('audio').pause();if(native)nativeCall('pause').catch(()=>{});playing=false;renderPlayer();toast(tr('Your sleep timer finished. Rest easy.'));}renderTimer();return true;}return false;}
function renderTimer(){nowPlaying?.render();const remaining=deadline?Math.max(0,(deadline-Date.now())/1000):0;$('timer-button').classList.toggle('active',!!deadline);$('timer-button').title=deadline?tr('Sleep in {time}',{time:formatTime(remaining)}):tr('Sleep timer');$('timer-button').setAttribute('aria-label',$('timer-button').title);const e=$('timer-countdown');if(e)e.textContent=deadline?formatTime(remaining):tr('Settle in. We’ll take care of the pause.');}
function timerDialog(){modal(tr('A softer end to your day'),`<p class="form-hint">${tr("Stop playback after your chosen time.")} ${native?tr('Android runs this timer in the background player.'):tr('Keep Breeze running for the timer to stop desktop playback.')}</p>${native&&health.exactAlarmsAllowed===false?`<div class="notice" id="exact-alarm-notice"><strong>${tr("Allow precise sleep timers")}</strong><p>${tr("Android needs Alarms &amp; reminders access to stop playback on time while the screen is off.")}</p><button class="button secondary" id="allow-exact-alarm">${tr("Open Android timer access")}</button></div>`:''}<div class="timer-countdown" id="timer-countdown"></div><div class="preset-grid">${TIMER_PRESETS.map(n=>`<button class="preset-button" data-minutes="${n}">${n}<span>min</span></button>`).join('')}</div><form id="timer-form"><label class="field">${tr("Your own time, in minutes")}<input id="timer-minutes" type="number" min="1" max="1440" step="1" placeholder="${tr("e.g. 25")}" required></label><div class="modal-footer">${deadline?`<button class="button ghost" type="button" id="timer-cancel">${tr("Cancel timer")}</button>`:''}<button class="button primary">${tr("Start timer")}</button></div></form>`);renderTimer();if($('allow-exact-alarm'))$('allow-exact-alarm').onclick=action(async()=>{await nativeCall('requestExactAlarmPermission');});$('modal-body').querySelectorAll('[data-minutes]').forEach(b=>b.onclick=action(()=>setTimer(Number(b.dataset.minutes))));$('timer-form').onsubmit=action(e=>{e.preventDefault();return setTimer($('timer-minutes').value);});if($('timer-cancel'))$('timer-cancel').onclick=action(()=>setTimer(null));}
function qualityOptions(){return Object.entries(QUALITIES).map(([k,v])=>`<option value="${k}" ${state.settings.quality===k?'selected':''}>${tr(v.name)} · ${k==='ultra'?tr('best available source'):tr('up to {rate} kbps when available',{rate:v.cap})}</option>`).join('');}
async function usernameDialog({ returnToAccount = false } = {}) {
 await cloudAccount.identityReady;
 const owner = cloudAccount.getStatus().user?.id;
 const currentName = cloudAccount.getUsername();
 const after = cloudAccount.usernameChangeAfter();
 const locked = after > Date.now();
 if (locked) {
  const date = new Intl.DateTimeFormat(getLanguage(), {dateStyle:'long', timeStyle:'short'}).format(after);
  modal(tr('Username'), `<p><strong>${esc(currentName)}</strong></p><p class="form-hint" id="username-next-change">${esc(tr('You can change your username again on {date}.', {date}))}</p>`);
  return;
 }
 modal(tr(currentName ? 'Change username' : 'Choose your username'), `<form id="username-form">
  <label class="field">${esc(tr('Username'))}<input id="username-input" maxlength="40" autocomplete="nickname" placeholder="${esc(tr('Your name'))}" value="${esc(cloudAccount.pendingUsername() || currentName)}" required></label>
  <p class="form-hint">${esc(tr('People in Breeze Together will see this name.'))}</p>
  ${currentName ? `<p class="form-hint">${esc(tr('You can change your username once every 30 days.'))}</p>` : ''}
  <div class="modal-footer"><button type="submit" class="button primary">${esc(tr('Save username'))}</button></div></form>`);
 const form = $('username-form');
 const input = $('username-input');
 input.focus({preventScroll:true});
 input.setSelectionRange(input.value.length, input.value.length);
 form.onsubmit = action(async event => {
  event.preventDefault();
  if (owner !== cloudAccount.getStatus().user?.id) throw new Error(tr('The signed-in account changed.'));
  const button = form.querySelector('button');
  button.disabled = true;
  try {
   const saved = await cloudAccount.saveUsername(input.value);
   if (owner === cloudAccount.getStatus().user?.id) together?.updateUsername(saved);
   if (form.isConnected && !$('modal-backdrop').classList.contains('hidden')) {
    closeModal();
    if (returnToAccount) cloudAccount?.openDialog?.();
   }
  } finally { button.disabled = false; }
 });
}

function offerUsername() {
 if (cloudAccount.getUsername() || localStorage.getItem('breeze.username.prompted') ||
     !$('modal-backdrop').classList.contains('hidden') || nowPlaying?.isOpen || queuePanel?.isOpen) return;
 localStorage.setItem('breeze.username.prompted', '1');
 usernameDialog();
}

/** 0.6.46: "Report a problem": the listener's description plus recent Breeze logs, sent to Breeze cloud. */
function reportDialog(){
 const canSend=native||typeof window.meloDesktop?.sendReport==='function';
 modal(tr('Report a problem'),`<form id="report-form">
  <label class="field">${esc(tr('What is happening?'))}<textarea id="report-description" maxlength="4000" rows="6" required placeholder="${esc(tr('For example: the song stops after a minute, or autoplay picks the wrong songs.'))}"></textarea></label>
  <p class="form-hint">${esc(tr('Breeze sends what you write with your app version, device model and recent Breeze logs. Links, passwords and email addresses are removed first.'))}</p>
  ${canSend?'':`<p class="form-hint">${esc(tr('Reports can be sent from the Breeze app.'))}</p>`}
  <div class="modal-footer"><button type="submit" class="button primary" id="report-send" ${canSend?'':'disabled'}>${esc(tr('Send report'))}</button></div></form>`);
 const form=$('report-form'),input=$('report-description');
 form.onsubmit=action(async event=>{
  event.preventDefault();
  const description=input.value.trim();
  if(description.length<3)throw new Error(tr('Describe what is happening.'));
  const button=$('report-send');button.disabled=true;button.textContent=tr('Sending…');
  try{
   const payload={description,webLogs:redactReport(interfaceLog.text())};
   const result=native?await nativeCall('bugReport',payload):await window.meloDesktop.sendReport(payload);
   if(result?.error)throw new Error(result.error);
   if(!form.isConnected)return;
   modal(tr('Report sent'),`<p>${esc(tr('Thanks! Your report reached Breeze.'))}</p><p class="form-hint">${esc(tr('Reference: {reference}',{reference:result?.reference||''}))}</p><div class="modal-footer"><button type="button" class="button primary" id="report-done">${esc(tr('Done'))}</button></div>`,{replace:true});
   $('report-done').onclick=()=>closeModal();
  }finally{if(form.isConnected){button.disabled=false;button.textContent=tr('Send report');}}
 });
}
function equalizerSummaryLabel(input){
 const eq=normalizeEqualizer(input);
 if(!eq.enabled)return tr('Off');
 if(eq.preset.startsWith('autoeq:')){
  const match=findAutoEqPreset(eq.preset);
  if(match)return `AutoEq · ${match.brand} ${match.model}`;
 }
 const found=EQUALIZER_PRESET_LABELS.find(([id])=>id===eq.preset);
 return found?tr(found[1]):tr('Custom');
}
function renderPickerField({id,label,optionsHtml,selectedLabel,hint='',disabled=false,searchable=false}){
 return `<div class="field m3-picker-field">
  <select id="${id}" class="m3-picker-native" tabindex="-1" aria-hidden="true" ${disabled?'disabled':''}>${optionsHtml}</select>
  <button type="button" class="m3-picker-trigger" data-picker-for="${id}" data-picker-title="${esc(label)}" data-picker-search="${searchable?'1':''}" aria-haspopup="listbox" ${disabled?'disabled':''}>
   <span class="m3-picker-copy"><strong class="m3-picker-label">${esc(label)}</strong><small class="m3-picker-value">${esc(selectedLabel)}</small></span>
   <span class="m3-picker-chevron" aria-hidden="true">›</span>
  </button>
  ${hint?`<span class="form-hint">${hint}</span>`:''}
 </div>`;
}
let activeM3MenuReturnFocus=null;
function closeMaterialMenu(){
 const backdrop=$('m3-menu-backdrop');
 if(!backdrop||backdrop.classList.contains('hidden'))return false;
 backdrop.classList.add('hidden');
 backdrop.innerHTML='';
 const backTo=activeM3MenuReturnFocus;
 activeM3MenuReturnFocus=null;
 if(backTo?.isConnected)backTo.focus({preventScroll:true});
 return true;
}
function openMaterialMenu(selectEl,triggerBtn,{title='',searchable=false}={}){
 if(!selectEl||selectEl.disabled)return;
 let backdrop=$('m3-menu-backdrop');
 if(!backdrop){
  backdrop=document.createElement('div');
  backdrop.id='m3-menu-backdrop';
  backdrop.className='m3-menu-backdrop hidden';
  document.body.appendChild(backdrop);
 }
 activeM3MenuReturnFocus=triggerBtn||document.activeElement;
 const options=[...selectEl.options].map(opt=>({value:opt.value,label:opt.textContent||opt.label||opt.value,selected:opt.value===selectEl.value}));
 const useSearch=searchable||options.length>=10;
 const sheetHtml=`<div class="m3-menu-sheet${androidPhone?' is-sheet':''}" role="dialog" aria-modal="true" aria-label="${esc(title)}">
  ${androidPhone?'<div class="m3-menu-grab" aria-hidden="true"><span></span></div>':''}
  <div class="m3-menu-head"><h3>${esc(title)}</h3><button type="button" class="icon-button m3-menu-close" id="m3-menu-close" aria-label="${esc(tr('Close dialog'))}">${icon('close')}</button></div>
  ${useSearch?`<div class="m3-menu-search-wrap"><input type="search" class="m3-menu-search" id="m3-menu-search" placeholder="${esc(tr('Search options…'))}" autocomplete="off"></div>`:''}
  <div class="m3-menu-list" id="m3-menu-list" role="listbox"></div>
 </div>`;
 backdrop.innerHTML=sheetHtml;
 backdrop.classList.remove('hidden');
 const listEl=$('m3-menu-list'),searchEl=$('m3-menu-search'),sheetEl=backdrop.querySelector('.m3-menu-sheet');
 const renderItems=(query='')=>{
  const q=query.trim().toLowerCase();
  const filtered=q?options.filter(o=>o.label.toLowerCase().includes(q)):options;
  if(!filtered.length){
   listEl.innerHTML=`<p class="form-hint m3-menu-empty">${esc(tr('No matching options.'))}</p>`;
   return;
  }
  listEl.innerHTML=filtered.map(o=>`<button type="button" class="m3-menu-option${o.selected?' is-selected':''}" role="option" aria-selected="${o.selected}" data-m3-value="${esc(o.value)}"><span class="m3-menu-option-label">${esc(o.label)}</span>${o.selected?`<span class="m3-menu-option-check" aria-hidden="true">${icon('check')}</span>`:''}</button>`).join('');
  listEl.querySelectorAll('[data-m3-value]').forEach(btn=>{
   btn.onclick=()=>{
    const nextVal=btn.dataset.m3Value;
    selectEl.value=nextVal;
    const valEl=triggerBtn?.querySelector('.m3-picker-value');
    if(valEl)valEl.textContent=btn.querySelector('.m3-menu-option-label')?.textContent||nextVal;
    closeMaterialMenu();
    selectEl.dispatchEvent(new Event('change',{bubbles:true}));
   };
  });
 };
 renderItems('');
 backdrop.onclick=e=>{if(e.target===backdrop)closeMaterialMenu();};
 if($('m3-menu-close'))$('m3-menu-close').onclick=closeMaterialMenu;
 if(searchEl)searchEl.oninput=()=>renderItems(searchEl.value);
 if(androidPhone&&sheetEl){
  bindPlayerSwipeDown({layer:sheetEl,isEnabled:()=>true,isOpen:()=>!backdrop.classList.contains('hidden'),getScrollTop:e=>e.target.closest?.('.m3-menu-head,.m3-menu-grab')?0:(listEl?.scrollTop||0),allowButtonDrag:()=>true,onClose:closeMaterialMenu});
 }
 setTimeout(()=>(listEl.querySelector('.is-selected')||searchEl||listEl.querySelector('.m3-menu-option')||$('m3-menu-close'))?.focus(),0);
}
function bindMaterialPickers(root=$('modal-body')){
 if(!root)return;
 root.querySelectorAll('[data-picker-for]').forEach(trigger=>{
  const selectEl=$(trigger.dataset.pickerFor);
  if(!selectEl)return;
  const syncLabel=()=>{
   const selected=selectEl.selectedOptions?.[0]||[...selectEl.options].find(o=>o.value===selectEl.value);
   const valEl=trigger.querySelector('.m3-picker-value');
   if(valEl&&selected)valEl.textContent=selected.textContent;
   trigger.disabled=selectEl.disabled;
  };
  syncLabel();
  selectEl.addEventListener('change',syncLabel);
  trigger.onclick=()=>openMaterialMenu(selectEl,trigger,{title:trigger.dataset.pickerTitle||'',searchable:trigger.dataset.pickerSearch==='1'});
 });
}
function renderEqualizerCardHtml(){
 if(!native)return '';
 const eq=normalizeEqualizer(state.settings.equalizer);
 const activeAutoEq=eq.preset.startsWith('autoeq:')?findAutoEqPreset(eq.preset):null;
 const autoEqOption=activeAutoEq?`<option value="${esc(eq.preset)}" selected>${esc(`AutoEq · ${activeAutoEq.brand} ${activeAutoEq.model}`)}</option>`:'';
 const eqPresetOptions=EQUALIZER_PRESET_LABELS.map(([id,label])=>`<option value="${id}" ${eq.preset===id?'selected':''}>${esc(tr(label))}</option>`).join('')+autoEqOption;
 const selectedPresetLabel=activeAutoEq?`AutoEq · ${activeAutoEq.brand} ${activeAutoEq.model}`:tr(EQUALIZER_PRESET_LABELS.find(([id])=>id===eq.preset)?.[1]||'Custom');
 const eqBandsHtml=EQUALIZER_BAND_LABELS.map((freq,i)=>{
  const val=eq.bands[i]||0;
  const pct=((val+12)/24)*100;
  return `<label class="eq-band-row"><span class="eq-band-freq">${esc(freq)}</span><input class="eq-band-range" type="range" min="-12" max="12" step="1" value="${val}" data-eq-band="${i}" aria-label="${esc(tr('{freq} band',{freq}))}" style="--eq-fill:${pct}%" ${eq.enabled?'':'disabled'}><output class="eq-band-val" data-eq-value="${i}">${val>0?'+':''}${val} dB</output></label>`;
 }).join('');
 return `<div class="eq-card" id="settings-eq-card"><label class="setting-row"><span><strong>${tr('Equalizer')}</strong><small>${tr('Shape bass, vocals, and treble across 10 frequency bands.')}</small></span><input class="switch" id="settings-eq-enabled" type="checkbox" ${eq.enabled?'checked':''}></label><div class="eq-controls ${eq.enabled?'':'is-disabled'}" id="settings-eq-controls"><div class="eq-preset-row">${renderPickerField({id:'settings-eq-preset',label:tr('Equalizer preset'),optionsHtml:eqPresetOptions,selectedLabel:selectedPresetLabel,disabled:!eq.enabled,searchable:true})}<button type="button" class="button ghost eq-reset-btn" id="settings-eq-reset" ${eq.enabled?'':'disabled'}>${tr('Reset')}</button></div><div class="eq-autoeq-wrap"><label class="field eq-autoeq-field"><span>${tr('Headphone profile (AutoEq)')}</span><input type="search" id="settings-eq-autoeq-search" value="${activeAutoEq?esc(`${activeAutoEq.brand} ${activeAutoEq.model}`):''}" placeholder="${esc(tr('Search headphones (e.g. Sony, AirPods, Sennheiser)…'))}" autocomplete="off" ${eq.enabled?'':'disabled'}></label><div class="eq-autoeq-results" id="settings-eq-autoeq-results" hidden></div></div><div class="eq-bands">${eqBandsHtml}</div><p class="form-hint" id="settings-eq-unavailable" ${eqHardwareAvailable?'hidden':''}>${tr('Audio effects are unavailable on this output device.')}</p></div></div>`;
}
function bindEqualizerCard(){
 if(!$('settings-eq-card'))return;
 const syncEqUi=nextEq=>{
  const controls=$('settings-eq-controls'),presetEl=$('settings-eq-preset'),resetBtn=$('settings-eq-reset'),toggleEl=$('settings-eq-enabled'),searchEl=$('settings-eq-autoeq-search');
  if(toggleEl)toggleEl.checked=nextEq.enabled;
  if(controls)controls.classList.toggle('is-disabled',!nextEq.enabled);
  if(presetEl){
   const existingAuto=presetEl.querySelector('option[value^="autoeq:"]');
   if(existingAuto)existingAuto.remove();
   if(nextEq.preset.startsWith('autoeq:')){
    const match=findAutoEqPreset(nextEq.preset);
    if(match){
     const opt=document.createElement('option');
     opt.value=nextEq.preset;
     opt.textContent=`AutoEq · ${match.brand} ${match.model}`;
     presetEl.appendChild(opt);
    }
   }
   presetEl.value=nextEq.preset;
   presetEl.disabled=!nextEq.enabled;
   const trigger=document.querySelector('[data-picker-for="settings-eq-preset"]');
   if(trigger){
    trigger.disabled=!nextEq.enabled;
    const valEl=trigger.querySelector('.m3-picker-value');
    const selected=presetEl.selectedOptions?.[0]||[...presetEl.options].find(o=>o.value===presetEl.value);
    if(valEl&&selected)valEl.textContent=selected.textContent;
   }
  }
  if(resetBtn)resetBtn.disabled=!nextEq.enabled;
  if(searchEl){
   searchEl.disabled=!nextEq.enabled;
   if(!nextEq.enabled){const box=$('settings-eq-autoeq-results');if(box)box.hidden=true;}
  }
  for(let i=0;i<EQUALIZER_BAND_LABELS.length;i++){
   const slider=document.querySelector(`[data-eq-band="${i}"]`);
   const out=document.querySelector(`[data-eq-value="${i}"]`);
   const v=nextEq.bands[i]||0;
   if(slider){slider.value=String(v);slider.disabled=!nextEq.enabled;slider.style.setProperty('--eq-fill',`${((v+12)/24)*100}%`);}
   if(out)out.textContent=`${v>0?'+':''}${v} dB`;
  }
 };
 let eqSyncTimer=null;
 const pushEq=async(nextEq,immediate=true)=>{
  state.settings.equalizer=nextEq;
  syncEqUi(nextEq);
  persist();
  nowPlaying?.render();
  const send=()=>nativeCall('equalizer',nextEq).then(res=>{
   if(res&&typeof res==='object'&&typeof res.available==='boolean'){eqHardwareAvailable=res.available;const note=$('settings-eq-unavailable');if(note)note.hidden=eqHardwareAvailable;nowPlaying?.render();}
  }).catch(()=>{});
  if(immediate){clearTimeout(eqSyncTimer);await send();}
  else{clearTimeout(eqSyncTimer);eqSyncTimer=setTimeout(send,35);}
 };
 $('settings-eq-enabled').onchange=action(e=>pushEq(normalizeEqualizer({...state.settings.equalizer,enabled:e.target.checked}),true));
 $('settings-eq-preset').onchange=action(e=>{
  const preset=e.target.value;
  const auto=preset.startsWith('autoeq:')?findAutoEqPreset(preset):null;
  const bands=auto?[...auto.bands]:Object.hasOwn(EQUALIZER_PRESETS,preset)?[...EQUALIZER_PRESETS[preset]]:[...state.settings.equalizer.bands];
  return pushEq(normalizeEqualizer({enabled:state.settings.equalizer.enabled,preset,bands}),true);
 });
 $('settings-eq-reset').onclick=action(()=>{
  if($('settings-eq-autoeq-search'))$('settings-eq-autoeq-search').value='';
  if($('settings-eq-autoeq-results'))$('settings-eq-autoeq-results').hidden=true;
  return pushEq(normalizeEqualizer({enabled:state.settings.equalizer.enabled,preset:'flat',bands:[...EQUALIZER_PRESETS.flat]}),true);
 });
 const searchInput=$('settings-eq-autoeq-search'),resultsBox=$('settings-eq-autoeq-results');
 const renderAutoEqResults=query=>{
  if(!resultsBox)return;
  const list=searchAutoEqPresets(query,8);
  resultsBox.hidden=false;
  if(!list.length){
   resultsBox.innerHTML=`<p class="form-hint">${esc(tr('No matching headphone profiles.'))}</p>`;
   return;
  }
  resultsBox.innerHTML=list.map(p=>`<button type="button" class="eq-autoeq-item" data-autoeq-id="${esc(p.id)}"><strong>${esc(`${p.brand} ${p.model}`)}</strong><small>${esc(p.type)}</small></button>`).join('');
  resultsBox.querySelectorAll('[data-autoeq-id]').forEach(btn=>{
   btn.onclick=action(()=>{
    const picked=findAutoEqPreset(btn.dataset.autoeqId);
    if(!picked)return;
    if(searchInput)searchInput.value=`${picked.brand} ${picked.model}`;
    resultsBox.hidden=true;
    return pushEq(normalizeEqualizer({enabled:state.settings.equalizer.enabled,preset:`autoeq:${picked.id}`,bands:[...picked.bands]}),true);
   });
  });
 };
 if(searchInput){
  searchInput.oninput=()=>renderAutoEqResults(searchInput.value);
  searchInput.onfocus=()=>{if(!searchInput.disabled&&resultsBox?.hidden)renderAutoEqResults(searchInput.value);};
 }
 document.querySelectorAll('[data-eq-band]').forEach(slider=>{
  const handleBand=(immediate)=>{
   const idx=Number(slider.dataset.eqBand);
   const bands=[...state.settings.equalizer.bands];
   bands[idx]=Math.max(-12,Math.min(12,Math.round(Number(slider.value)||0)));
   const nextEq=normalizeEqualizer({enabled:state.settings.equalizer.enabled,bands});
   void pushEq(nextEq,immediate);
  };
  slider.oninput=()=>handleBand(false);
  slider.onchange=()=>handleBand(true);
 });
 bindMaterialPickers($('settings-eq-card'));
}
function openEqualizerDialog({returnToSettings=false}={}){
 if(!native)return;
 const footer=returnToSettings
  ?`<div class="modal-footer"><button type="button" class="button secondary" id="eq-modal-back">${esc(tr('Back to Settings'))}</button><button type="button" class="button primary" id="eq-modal-done">${esc(tr('Done'))}</button></div>`
  :`<div class="modal-footer"><button type="button" class="button primary" id="eq-modal-done">${esc(tr('Done'))}</button></div>`;
 modal(tr('Equalizer'),`${renderEqualizerCardHtml()}${footer}`);
 bindEqualizerCard();
 if($('eq-modal-back'))$('eq-modal-back').onclick=closeModal;
 if($('eq-modal-done'))$('eq-modal-done').onclick=closeModal;
}
const androidUpdates = createAndroidUpdates({
 $,tr,esc,modal,closeModal,action,nativeCall,television,
 canPrompt:()=>!document.hidden&&!window.__breezeTvAmbientActive&&$('modal-backdrop').classList.contains('hidden')
  &&!queuePanel?.isOpen&&!nowPlaying?.isOpen,
});
function settingsDialog({replace=false}={}){
 const themeChoices=themeChoicesList();
 const languageOptions=LANGUAGE_OPTIONS.map(([value,label])=>`<option value="${value}" ${state.settings.appLanguage===value?'selected':''}>${tr(label)}</option>`).join('');
 const activeLanguageLabel=tr(LANGUAGE_OPTIONS.find(([value])=>value===state.settings.appLanguage)?.[1]||'Follow system');
 const language = renderPickerField({id:'settings-language',label:tr('App language'),optionsHtml:languageOptions,selectedLabel:activeLanguageLabel});
 const activeIso=effectiveRegion();
 const regionOptions=REGION_OPTIONS.map(([value,label])=>{
  const text=value==='auto'&&activeIso?tr('Automatic ({region})',{region:activeIso}):tr(label);
  return `<option value="${value}" ${(state.settings.musicRegion||'auto')===value?'selected':''}>${esc(text)}</option>`;
 }).join('');
 const currentRegion=state.settings.musicRegion||'auto';
 const activeRegionLabel=currentRegion==='auto'&&activeIso?tr('Automatic ({region})',{region:activeIso}):tr(REGION_OPTIONS.find(([value])=>value===currentRegion)?.[1]||'Automatic');
 const regionPicker = renderPickerField({id:'settings-region',label:tr('Music region'),optionsHtml:regionOptions,selectedLabel:activeRegionLabel,hint:tr('Updates regional genres in Home without location access.'),searchable:true});
 const activeAccent=normalizeAccent(state.settings.accent);
 const activeAccentMeta=ACCENT_PRESETS.find(p=>p.id===activeAccent)||ACCENT_PRESETS[0];
 const themeDesc={light:'Clean white canvas',dark:'Soft greys, easy at night',oled:'Pure #000000 for OLED',system:'Follows device'};
 const activeTheme=television?resolvedTheme():state.settings.theme;
 const themeCards=`<div class="theme-options" role="group" aria-label="${esc(tr('Look'))}">${themeChoices.map(([themeId,label])=>`<button type="button" class="theme-option ${activeTheme===themeId?'active':''}" data-theme-choice="${themeId}" aria-pressed="${activeTheme===themeId}"><span class="theme-preview preview-${themeId}" aria-hidden="true"><span class="tp-top"><span class="tp-art"></span><span class="tp-lines"><span class="tp-bar"></span><span class="tp-sub"></span></span></span><span class="tp-pill"></span></span><span class="theme-option-label">${esc(tr(label))}</span><span class="theme-option-sub">${esc(tr(themeDesc[themeId]||''))}</span></button>`).join('')}</div>`;
 const accentSwatches=`<div class="accent-options" role="group" aria-label="${esc(tr('Accent color'))}">${ACCENT_PRESETS.map(p=>{
  const isArt=!!p.dynamic;
  const isAct=activeAccent===p.id;
  const styleAttr=isArt?(activeArtworkRgb?` style="--artwork-swatch:${rgbToHex(activeArtworkRgb)}"`:''):` style="--swatch-color:${p.swatch}"`;
  return `<button type="button" class="accent-swatch ${isArt?'is-artwork':''} ${isAct?'active':''}" data-accent-choice="${p.id}" aria-pressed="${isAct}" aria-label="${esc(tr(p.label))}" title="${esc(tr(p.label))}"${styleAttr}><span class="accent-dot-wrap"><span class="accent-dot" aria-hidden="true"></span></span><span class="accent-caption">${esc(tr(p.label))}</span></button>`;
 }).join('')}</div><p class="form-hint" id="settings-artwork-hint" ${activeAccent==='artwork'?'':'hidden'}>${esc(tr('Matches the currently playing cover art.'))}</p>`;
 const oledGlowRow=native?`<label class="setting-row appearance-glow-row"><span><strong>${esc(tr('OLED artwork glow'))}</strong><small>${esc(tr('Allow a soft artwork backdrop behind Now Playing on OLED black.'))}</small></span><input class="switch" id="settings-oled-glow" type="checkbox" ${state.settings.oledArtworkTint?'checked':''}></label>`:'';
 const liquidSearchRow=television?'':`<label class="setting-row appearance-glow-row"><span><strong>${esc(tr('Liquid glass search'))}</strong><small>${esc(tr('Translucent frosted glass search bar.'))}</small></span><input class="switch" id="settings-liquid-search" type="checkbox" ${state.settings.liquidGlassSearch!==false?'checked':''}></label>`;
 const introChoices=[['wave','Soundwave','Acoustic ripple'],['morph','Morphing','Wind ribbons'],['bloom','Icon bloom','Minimal splash'],['cinema','Cinema glass','Silky glow'],['random','Random','Different each time'],['off','Off','Instant launch']];
 const activeIntro=normalizeOpeningAnimation(state.settings.openingAnimation);
 const activeIntroMeta=introChoices.find(c=>c[0]===activeIntro)||introChoices[0];
 const introSection=native?`<div class="appearance-group"><div class="appearance-label-row"><span class="appearance-label">${esc(tr('Opening animation'))}</span><div class="appearance-intro-actions"><span class="appearance-value" id="settings-intro-name">${esc(tr(activeIntroMeta[1]))}</span><button type="button" class="button secondary appearance-intro-preview" id="settings-intro-preview" ${activeIntro==='off'?'hidden':''}>${esc(tr('Preview'))}</button></div></div><div class="intro-options" role="group" aria-label="${esc(tr('Opening animation'))}">${introChoices.map(([id,label,sub])=>`<button type="button" class="intro-option ${activeIntro===id?'active':''}" data-intro-choice="${id}" aria-pressed="${activeIntro===id}"><span class="intro-option-label">${esc(tr(label))}</span><span class="intro-option-sub">${esc(tr(sub))}</span></button>`).join('')}</div></div>`:'';
 const appearanceHtml=`<div class="appearance-panel"><div class="appearance-intro"><strong>${esc(tr('Make it yours'))}</strong><p>${esc(tr('Choose your look and accent color.'))}</p></div><div class="appearance-group"><div class="appearance-label-row"><span class="appearance-label">${esc(tr('Look'))}</span></div>${themeCards}${native?`<p class="form-hint">${esc(tr('OLED uses pure black backgrounds.'))}</p>`:''}</div><div class="appearance-group"><div class="appearance-label-row"><span class="appearance-label">${esc(tr('Accent color'))}</span><span class="appearance-value" id="settings-accent-name">${esc(tr(activeAccentMeta.label))}</span></div>${accentSwatches}</div>${introSection}${oledGlowRow}${liquidSearchRow}</div>`;
 const enabledModes=['music','podcasts','quran'].filter(m=>isModeEnabled(state,m));
 const tvModeOptions=enabledModes.map(m=>`<option value="${m}" ${m===mode?'selected':''}>${esc(m==='podcasts'?'Podcasts':tr(m==='quran'?'Quran':'Music'))}</option>`).join('');
 const tvModeLabel=mode==='podcasts'?'Podcasts':tr(mode==='quran'?'Quran':'Music');
 const tvModePicker=television&&enabledModes.length>1?renderPickerField({id:'settings-tv-mode',label:tr('Listening mode'),optionsHtml:tvModeOptions,selectedLabel:tvModeLabel}):'';
 const categoryRows=[['music','Music'],['podcasts','Podcasts'],['quran','Quran']].map(([key,label])=>`<label class="setting-row"><span><strong>${tr(label)}</strong></span><input class="switch" id="settings-mode-${key}" data-mode-toggle="${key}" type="checkbox" ${isModeEnabled(state,key)?'checked':''}></label>`).join('');
 const categories = categoriesUnlocked ? `<p class="form-hint">${tr('Choose which listening categories appear in Breeze.')}</p>${categoryRows}` : '';
 const eqSubmenuHtml=native?`<button type="button" class="m3-picker-trigger m3-submenu-trigger" id="settings-open-eq"><span class="m3-picker-copy"><strong class="m3-picker-label">${esc(tr('Equalizer'))}</strong><small class="m3-picker-value">${esc(equalizerSummaryLabel(state.settings.equalizer))}</small></span><span class="m3-picker-chevron" aria-hidden="true">›</span></button>`:'';
 const currentCrossfade=normalizeCrossfadeSeconds(state.settings.crossfadeSeconds);
 const crossfadeOptions=CROSSFADE_OPTIONS.map(sec=>{
  const label=sec===0?tr('Off'):tr('{count} seconds',{count:sec});
  return `<option value="${sec}" ${currentCrossfade===sec?'selected':''}>${esc(label)}</option>`;
 }).join('');
 const crossfadeLabel=currentCrossfade===0?tr('Off'):tr('{count} seconds',{count:currentCrossfade});
 const crossfadeHtml=native?renderPickerField({id:'settings-crossfade',label:tr('Crossfade'),optionsHtml:crossfadeOptions,selectedLabel:crossfadeLabel,hint:tr('Blends the end of one song into the next. Music only; off for podcasts, Quran, and Breeze Together.')}):'';
 const currentPodcastSpeed=normalizePodcastSpeed(state.settings.podcastSpeed);
 const podcastSpeedOptions=PODCAST_SPEEDS.map(rate=>`<option value="${rate}" ${Math.abs(currentPodcastSpeed-rate)<0.01?'selected':''}>${formatPlaybackSpeed(rate)}</option>`).join('');
 const podcastSpeedHtml=renderPickerField({id:'settings-podcast-speed',label:tr('Podcast speed'),optionsHtml:podcastSpeedOptions,selectedLabel:formatPlaybackSpeed(currentPodcastSpeed)});
 const currentQualityLabelText=tr(QUALITIES[state.settings.quality]?.name||'High');
 const qualityHtml=renderPickerField({id:'settings-quality',label:tr('Audio quality'),optionsHtml:qualityOptions(),selectedLabel:currentQualityLabelText,hint:tr('Selects an available audio-only source. Some tracks do not offer a low-bitrate stream; Breeze shows the actual source when a higher-bitrate fallback is needed. Ultra means the best available audio, not lossless. Changes apply to the next track.')});
 const audio= `${native?`<label class="setting-row"><span><strong>${tr('Volume normalization')}</strong><small>${tr('Balance quiet and loud audio. Your volume setting stays the same.')}</small></span><input class="switch" id="settings-normalization" type="checkbox" ${state.settings.normalization!==false&&health.normalizationAvailable!==false?'checked':''} ${health.normalizationAvailable===false?'disabled':''}></label>`:''}
   ${eqSubmenuHtml}
   ${crossfadeHtml}
   ${androidPhone?`<label class="setting-row"><span><strong>${tr('Lock-screen player')}</strong><small>${tr('Show full-screen artwork and controls on the lock screen while playing.')}</small></span><input class="switch" id="settings-lock-screen" type="checkbox" ${state.settings.lockScreenPlayer!==false&&health.lockScreenPlayer!==false?'checked':''}></label>${state.settings.lockScreenPlayer!==false&&health.lockScreenPlayer!==false&&health.overlayAllowed===false?`<div class="notice" id="lock-screen-overlay-notice"><strong>${tr('Allow lock-screen display')}</strong><p>${tr("Android needs Display over other apps permission to open Breeze automatically over your lock screen. On Xiaomi/Poco phones, also allow 'Show on Lock screen' in App info → Other permissions.")}</p><button type="button" class="button secondary" id="allow-lock-screen-overlay">${tr('Open Android display access')}</button></div>`:''}<button type="button" class="phone-settings-link" id="preview-lock-screen"><span>${tr('Preview lock-screen player')}</span></button>`:''}
   ${podcastSpeedHtml}
   <label class="field">${tr('Player volume')}<input id="settings-volume" type="range" min="0" max="1" step="0.01" value="${state.settings.volume}"></label>
   ${qualityHtml}`;
 const personalized = `<label class="setting-row"><span><strong>${tr('Personalized suggestions')}</strong><small>${tr('Learn from your likes and listening, separately for each category.')}</small></span><input class="switch" id="settings-personalization" type="checkbox" ${state.settings.personalization?'checked':''}></label>`;
 const autoplay = `<label class="setting-row"><span><strong>${tr('Keep the music going')}</strong><small>${tr('Play suggested tracks when your queue ends.')}</small></span><input class="switch" id="settings-autoplay" type="checkbox" ${state.settings.autoplay?'checked':''}></label>`;
 const shortcut = (id,label,symbol='') => `<button type="button" class="${androidPhone?'phone-settings-link':'button secondary'}" id="${id}">${symbol?icon(symbol):''}<span>${esc(tr(label))}</span></button>`;
 const accountStatus = cloudAccount?.getStatus?.();
 const accountLabel = accountStatus?.signedIn ? tr('Account · {name}', { name: accountStatus.user?.displayName || accountStatus.user?.email || '' }) : (television ? 'Sign in on TV' : 'Account & cloud sync');
 const accountButton = shortcut('settings-account', accountLabel, 'cloud');
 const timer = shortcut('settings-timer','Sleep timer');
 const interests = shortcut('settings-interests','Genres & interests');
 const guide = shortcut('settings-guide','Quick guide');
 const backups = shortcut('settings-backup','Backups & cloud');
 const downloads = shortcut('settings-downloads',windows?'Manage downloads':'Downloads & storage');
 const history = `<button type="button" class="${androidPhone?'phone-settings-link':'button ghost'}" id="clear-history">${tr('Clear history & preferences')}</button>
   <p class="form-hint">${tr('Your library saves on this device. Export a backup to keep another copy.')}</p>`;
 const openSection = replace ? $('modal-body').querySelector('[data-settings-section][open]')?.dataset.settingsSection : null;
 const expandable = (id,label,content) => `<details class="phone-settings-section" name="phone-settings" data-settings-section="${id}" ${openSection===id?'open':''}>
   <summary>${tr(label)}</summary>
   <div class="phone-settings-content">${content}</div>
  </details>`;
 const updateSettings = native && health.androidUpdates ? androidUpdates.settingsHtml() : '';
 const content = androidPhone ? `<div class="phone-settings">
   ${accountButton}
   ${expandable('listening','Your listening',timer + audio + autoplay)}
   ${expandable('discovery','Discovery',interests + regionPicker + personalized)}
   ${categoriesUnlocked?expandable('categories','Categories',categories):''}
   ${expandable('appearance','Appearance',appearanceHtml + language)}
   ${expandable('data','Your data',downloads + backups + history)}
   ${updateSettings?expandable('updates','Updates',updateSettings):''}
   ${guide}
  </div>` : `
   <section class="settings-section"><h3>${tr('Account')}</h3><div class="settings-actions">${accountButton}</div><p class="form-hint">${tr('Optional. Breeze works completely offline without an account.')}</p></section>
   <section class="settings-section">${tvModePicker}${language}${regionPicker}</section>
   <section class="settings-section" data-settings-section="appearance"><h3>${tr('Appearance')}</h3>${appearanceHtml}</section>
   ${categoriesUnlocked?`<section class="settings-section" data-settings-section="categories"><h3>${tr('Categories')}</h3>${categories}</section>`:''}
   <section class="settings-section"><h3>${tr('Your listening')}</h3>
    <div class="settings-actions">${timer}${interests}${guide}${television?'':backups}${downloads}</div>
    ${audio}${personalized}${autoplay}
   </section>
   <section class="settings-section"><h3>${tr('Your data')}</h3>${television?`<div class="settings-actions">${backups}</div>`:''}${history}</section>
   ${updateSettings?`<section class="settings-section"><h3>${tr('Updates')}</h3>${updateSettings}</section>`:''}
   ${television?'':`<section class="settings-section"><h3>${tr('Help')}</h3><div class="settings-actions"><button type="button" class="button secondary" id="settings-report">${icon('report')} ${tr('Report a problem')}</button></div></section>`}`;
 modal(tr('Settings'),`${content}
  ${television?`<button type="button" class="status-card tv-version-unlock" id="tv-version-status">${icon('check')} ${tr('Standalone Android player')} · Breeze ${health.version||'0.6.32'}</button>`:`<div class="status-card">${icon('check')} ${tr(native?'Standalone Android player':'Local Windows player')} · Breeze ${health.version||(native?'0.6.32':'0.6.3')}</div>`}`,{replace});
 if($('settings-tv-mode'))$('settings-tv-mode').onchange=e=>{
  const nextMode=e.target.value;
  if(nextMode===mode||!isModeEnabled(state,nextMode))return;
  const tab=document.querySelector(`[data-mode="${nextMode}"]`);
  if(tab&&!tab.disabled)tab.click();
  else{
   setModeDisplay(nextMode);
   if(currentView==='podcasts'&&nextMode!=='podcasts')currentView='home';
   renderMain();
   discovery?.refresh();
  }
 };
 androidUpdates.bindSettings();
 $('settings-language').onchange=async e=>{
  if(state.settings.appLanguage===e.target.value)return;
  state.settings.appLanguage=e.target.value;
  persist();
  await refreshLanguage();
  settingsDialog({replace:true});
 };
 if($('settings-region'))$('settings-region').onchange=e=>{
  const next=e.target.value;
  if(state.settings.musicRegion===next)return;
  state.settings.musicRegion=next;
  persist();
  discovery?.render();
  discovery?.refresh({force:true});
 };
 if($('settings-report'))$('settings-report').onclick=()=>reportDialog();
 if(replace)$('[data-picker-for="settings-language"]')?.focus({preventScroll:true});
 $('modal-body').querySelectorAll('[data-theme-choice]').forEach(b=>b.onclick=()=>{
  applyThemeChoice(b.dataset.themeChoice);
  $('modal-body').querySelectorAll('[data-theme-choice]').forEach(x=>{const act=x===b;x.classList.toggle('active',act);x.setAttribute('aria-pressed',String(act));});
 });
 $('modal-body').querySelectorAll('[data-accent-choice]').forEach(b=>b.onclick=()=>{
  const nextAccent=normalizeAccent(b.dataset.accentChoice);
  state.settings.accent=nextAccent;
  persist();
  $('modal-body').querySelectorAll('[data-accent-choice]').forEach(x=>{const act=x===b;x.classList.toggle('active',act);x.setAttribute('aria-pressed',String(act));});
  const meta=ACCENT_PRESETS.find(p=>p.id===nextAccent)||ACCENT_PRESETS[0];
  const nameEl=$('settings-accent-name');if(nameEl)nameEl.textContent=tr(meta.label);
  const hintEl=$('settings-artwork-hint');if(hintEl)hintEl.hidden=nextAccent!=='artwork';
  if(nextAccent==='artwork')refreshArtworkAccent(current);
  else applyAppearance();
 });
 if($('settings-oled-glow'))$('settings-oled-glow').onchange=e=>{
  state.settings.oledArtworkTint=e.target.checked;
  persist();
  applyAppearance();
 };
 if($('settings-liquid-search'))$('settings-liquid-search').onchange=e=>{
  state.settings.liquidGlassSearch=e.target.checked;
  persist();
  applyAppearance();
 };
 $('modal-body').querySelectorAll('[data-intro-choice]').forEach(b=>b.onclick=()=>{
  const nextIntro=normalizeOpeningAnimation(b.dataset.introChoice);
  state.settings.openingAnimation=nextIntro;
  persist();
  $('modal-body').querySelectorAll('[data-intro-choice]').forEach(x=>{const act=x===b;x.classList.toggle('active',act);x.setAttribute('aria-pressed',String(act));});
  const introNames={wave:'Soundwave',morph:'Morphing',bloom:'Icon bloom',cinema:'Cinema glass',random:'Random',off:'Off'};
  const nameEl=$('settings-intro-name');if(nameEl)nameEl.textContent=tr(introNames[nextIntro]||'Soundwave');
  const prevBtn=$('settings-intro-preview');if(prevBtn)prevBtn.hidden=nextIntro==='off';
  applyAppearance();
 });
 if($('settings-intro-preview'))$('settings-intro-preview').onclick=()=>{
  window.MeloNative?.previewIntro?.(normalizeOpeningAnimation(state.settings.openingAnimation));
 };
 $('modal-body').querySelectorAll('[data-mode-toggle]').forEach(cb=>cb.onchange=e=>{
  const key=cb.dataset.modeToggle;
  const next={...state.settings.enabledModes,[key]:e.target.checked};
  if(!next.music&&!next.podcasts&&!next.quran){
   e.target.checked=true;
   toast(tr('Keep at least one category enabled.'),'error');
   return;
  }
  state.settings.enabledModes=next;
  persist();
  renderModeTabs();
  if(!isModeEnabled(state,mode)){
   const fallback=firstEnabledMode(state);
   setModeDisplay(fallback);
   if(currentView==='podcasts'&&fallback!=='podcasts')currentView='home';
   renderMain();
   discovery?.refresh();
  }
  if(television)settingsDialog({replace:true});
 });
 if($('settings-normalization'))$('settings-normalization').onchange=action(async e=>{const enabled=e.target.checked;await nativeCall('normalization',{enabled});state.settings.normalization=enabled;persist();});
 if($('settings-open-eq'))$('settings-open-eq').onclick=()=>openEqualizerDialog({returnToSettings:true});
 bindMaterialPickers($('modal-body'));
 if($('settings-crossfade'))$('settings-crossfade').onchange=action(async e=>{const seconds=normalizeCrossfadeSeconds(e.target.value);await nativeCall('crossfade',{seconds});state.settings.crossfadeSeconds=seconds;persist();});
 if($('settings-podcast-speed'))$('settings-podcast-speed').onchange=action(e=>setPodcastSpeed(e.target.value));
 if($('settings-lock-screen'))$('settings-lock-screen').onchange=action(async e=>{const enabled=e.target.checked;await nativeCall('lockScreenPlayer',{enabled});state.settings.lockScreenPlayer=enabled;health.lockScreenPlayer=enabled;persist();settingsDialog({replace:true});});
 if($('allow-lock-screen-overlay'))$('allow-lock-screen-overlay').onclick=action(async()=>{const res=await nativeCall('requestOverlayPermission');if(res&&typeof res.allowed==='boolean'){health.overlayAllowed=res.allowed;if(res.allowed)$('lock-screen-overlay-notice')?.remove();}});
 if($('preview-lock-screen'))$('preview-lock-screen').onclick=action(()=>nativeCall('previewLockScreenPlayer'));
 $('settings-volume').style.setProperty('--volume-fill',`${Math.round(Math.max(0,Math.min(1,Number($('settings-volume').value)||0))*100)}%`);
 $('settings-volume').oninput=e=>{$('settings-volume').style.setProperty('--volume-fill',`${Math.round(Math.max(0,Math.min(1,Number(e.target.value)||0))*100)}%`);$('volume').value=e.target.value;$('volume').dispatchEvent(new Event('input',{bubbles:true}));};
 $('settings-timer').onclick=timerDialog;
 if($('settings-account'))$('settings-account').onclick=()=>cloudAccount?.openDialog();
 $('settings-interests').onclick=()=>discovery.showPreferences();
 $('settings-guide').onclick=quickGuide;
 $('settings-backup').onclick=action(backupDialog);
 if($('settings-downloads'))$('settings-downloads').onclick=()=>{if(windows){closeModal();showView('downloads');}else offline.settings();};
 $('settings-quality').onchange=e=>{state.settings.quality=e.target.value;refreshNextPreparation();syncNativeQueue();persist();renderPlayer();};
 $('settings-personalization').onchange=e=>{state.settings.personalization=e.target.checked;persist();renderPlayer();syncNativeQueue();discovery?.refresh({force:true});};
 $('settings-autoplay').onchange=action(e=>queuePanelAction({type:'autoplay',value:e.target.checked}));
 if($('tv-version-status'))$('tv-version-status').onclick=()=>{clearTimeout(logoTapTimer);logoTapTimer=setTimeout(()=>{logoTapCount=0;logoTapTimer=null;},3000);if(++logoTapCount>=11){logoTapCount=0;clearTimeout(logoTapTimer);logoTapTimer=null;categoriesUnlocked=true;toast(tr('Category visibility unlocked in Settings.'));settingsDialog({replace:true});}};
 $('clear-history').onclick=()=>openClearHistoryDialog();
}
function quickGuide(){
 modal(tr('A quick guide to Breeze'),`<ol class="quick-guide"><li><strong>${tr("Find and play.")}</strong> ${tr("Search by keywords or paste a YouTube link. Tap a song to play it; use the large play button to play a whole collection.")}</li><li><strong>${tr("Line up your next tracks.")}</strong> ${tr('Use the queue button on a thumbnail, hold a track, or choose Add to queue from its ⋯ menu. Play next puts it immediately after the current song.')}</li><li><strong>${tr("See what comes next.")}</strong> ${tr(androidPhone?'Open Queue from the bottom bar. Tap the pencil to edit the order or swipe left on a track to reveal Remove.':'The Queue button beside the playback controls opens the complete list. Use its arrows to reorder, or remove an entry.')}</li><li><strong>${tr("Add versus download.")}</strong> ${tr("Add to playlist keeps a track list. Download audio saves the actual audio for offline listening.")}</li><li><strong>${tr("Settle in.")}</strong> ${tr("Settings → Sleep timer stops playback after your chosen time. Device sync and remote control are paused in this release.")}</li></ol><div class="modal-footer"><button class="button secondary" id="guide-queue">${tr("Open queue")}</button><button class="button primary" id="guide-done">${tr("Got it")}</button></div>`);
 $('guide-done').onclick=closeModal;$('guide-queue').onclick=()=>{closeModal();queuePanel.open();};
}
function qualityDialog(){modal(tr('Listen your way'),`<label class="field">${tr("Audio quality")}<select id="quick-quality">${qualityOptions()}</select></label><p class="form-hint">${tr("Changes apply to the next track. The source determines the available bitrates. Higher-bitrate fallbacks are shown when a lower option isn't available. Ultra is source quality, not lossless.")}</p><div class="modal-footer"><button class="button primary" id="quality-done">${tr("Done")}</button></div>`);$('quick-quality').onchange=e=>{state.settings.quality=e.target.value;refreshNextPreparation();syncNativeQueue();persist();renderPlayer();};$('quality-done').onclick=closeModal;}
function exportBackup(){const data=JSON.stringify({...state,exportedAt:new Date().toISOString()},null,2);if(native){return nativeCall('export',{text:data,filename:`breeze-backup-${new Date().toISOString().slice(0,10)}.json`}).then(()=>toast(tr('Backup exported.')));}const url=URL.createObjectURL(new Blob([data],{type:'application/json'}));const a=document.createElement('a');a.href=url;a.download=`breeze-backup-${new Date().toISOString().slice(0,10)}.json`;a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);}
async function backupDialog(){let configured=false;if(!native){try{configured=!!(await api('/api/health')).backupConfigured;}catch{}}modal(tr('Your collection, kept close'),`<div class="cloud-card">${icon('cloud')}<div><h3>${tr("Filen is a good home for your backup.")}</h3><p>${tr("Save a Breeze backup into a folder synced by Filen Desktop. You can use OneDrive, Dropbox, or any synced folder too.")}</p></div></div><p class="form-hint">${tr("Backups include playlists, likes, preferences, and history. They do not contain downloaded music or account passwords. Restore is explicit and replaces this device’s collection. Device syncing is currently paused.")}</p><div class="option-list"><button class="button primary" id="backup-export">${icon('import')}${tr('Export backup file')}</button>${native?`<button class="button secondary" id="backup-native-import">${tr("Restore from a backup")}</button>`:`<label class="button secondary file-button">${tr("Restore from a backup")}<input id="backup-import" type="file" accept="application/json,.json" hidden></label>`}${window.meloDesktop?`<button class="button secondary" id="backup-folder">${tr("Choose a synced backup folder")}</button>`:''}${configured?`<label class="setting-row"><span><strong>${tr("Back up changes to your synced folder")}</strong><small>${tr("The cloud desktop client must be running.")}</small></span><input class="switch" id="backup-auto" type="checkbox" ${state.settings.cloudFolderEnabled?'checked':''}></label><button class="button secondary" id="backup-restore-cloud">${tr("Restore synced-folder backup")}</button>`:''}</div><p class="form-hint">${tr("A restore replaces this device’s library. Export your current library first if you want to keep both.")}</p>`);$('backup-export').onclick=action(exportBackup);if($('backup-native-import'))$('backup-native-import').onclick=action(async()=>{const restored=await nativeCall('import');if(restored){const parsed=typeof restored==='string'?JSON.parse(restored):restored;confirmRestore(validateState(parsed.state||parsed));}});if($('backup-import'))$('backup-import').onchange=action(async e=>{const f=e.target.files[0];if(!f)return;if(f.size>10*1024*1024)throw new Error(tr('Please select a backup smaller than 10 MB.'));const parsed=JSON.parse(await f.text());const restored=validateState(parsed.state||parsed);confirmRestore(restored);});if($('backup-auto'))$('backup-auto').onchange=e=>{state.settings.cloudFolderEnabled=e.target.checked;persist();};if($('backup-restore-cloud'))$('backup-restore-cloud').onclick=action(async()=>{const b=await api('/api/backup');confirmRestore(validateState(b.state));});if($('backup-folder'))$('backup-folder').onclick=action(async()=>{const result=await window.meloDesktop.chooseBackupFolder();if(result){state.settings.cloudFolderEnabled=true;persist();toast(tr('Synced-folder backups enabled.'));backupDialog();}});}
function confirmRestore(restored){modal(tr('Restore this collection?'),`<p>${tr('This backup has {contents}. It will replace the playlists, likes, settings, and history currently on this device.',{contents:`<strong>${countLabel(restored.playlists.length,'{count} playlist','{count} playlists')}</strong>`})}</p><div class="modal-footer"><button class="button secondary" id="restore-cancel">${tr("Keep current library")}</button><button class="button primary" id="restore-confirm">${tr("Restore backup")}</button></div>`);$('restore-cancel').onclick=closeModal;$('restore-confirm').onclick=()=>{state=restored;persist();setTheme();closeModal();setModeDisplay(mode);if(currentView==='podcasts'&&mode!=='podcasts')currentView='home';refreshLanguage();showView(state.playlists[0]?.id||'liked');renderPlayer();toast(tr('Your collection has been restored.'));};}

function nativeAutoplayContext(track=current){return {quran:{reciter:state.preferences.quran.reciter,reciters:state.preferences.quran.reciters},dislikedIds:Object.keys(state.reactions).filter(id=>state.reactions[id]==='dislike'),dismissedIds:Object.keys(state.dismissedTracks||{}),reciter:reciterForTrack(track)?.id||'',tasteArtists:state.settings.personalization===false||mode!=='music'?[]:cachedTasteArtists(),region:effectiveRegion()};}
// 0.6.59: favourite artists change slowly; a Next tap reuses the last minute's list instead of recounting history.
var tasteCache={at:0,value:null};
// 0.6.77 (Gus: "if they are synced … wouldnt it make sense to clear for the whole account?"): a clear made on another
// device cleans up here as well (Home, suggestions, the queue's played songs, remembered artists). History synced from
// another device rebuilds Home only when it is not being looked at: hidden, just opened or brought back (5 s), or on
// returning to Home. It never reshuffles while browsing.
var seenClears={history:state.historyClearedAt||0,search:state.searchClearedAt||0},homeSyncStale=false,homeLookedAt=Date.now(),appliedHistorySig='';
const historySig=()=>JSON.stringify((state.history||[]).slice(0,20).map(t=>t.id));
function rebuildHomeNow(){homeSyncStale=false;discovery?.rebuild?.();}
function afterCloudApply(){
 const historyCleared=state.historyClearedAt||0,searchCleared=state.searchClearedAt||0;
 if(historyCleared>seenClears.history){seenClears.history=historyCleared;tasteCache={at:0,value:null};homeSyncStale=true;void clearPlayedAfterSync().catch(()=>{});discovery?.refresh({force:true});}
 if(searchCleared>seenClears.search){seenClears.search=searchCleared;forgetKnownArtists();}
 const sig=historySig();if(sig!==appliedHistorySig){appliedHistorySig=sig;homeSyncStale=true;}
 if(homeSyncStale&&(document.hidden||Date.now()-homeLookedAt<5000))rebuildHomeNow();
}
// The first sync can finish before the page has read the native queue; wait for it before dropping played songs.
async function clearPlayedAfterSync(){if(native&&!nativeReady)await ensureNativePlaybackState();if(queueIndex>0&&!together?.isActive())await applyQueueEdit({action:'clearPlayed'});}
// 0.6.77: a played song reaches the account within 30 s (not 5 min), and anything waiting goes when Breeze is left.
function historySyncSoon(){cloudAccount?.onLocalChange?.({passive:true,delayMs:30000});}
document.addEventListener('visibilitychange',()=>{if(document.hidden){cloudAccount?.flushPassive?.();return;}homeLookedAt=Date.now();if(homeSyncStale&&currentView==='home')rebuildHomeNow();});
window.__breezeRefreshHome=()=>{if(currentView!=='home')showView('home');return discovery?.refreshHome?.();};
function cachedTasteArtists(){const now=Date.now();if(!tasteCache.value||now-tasteCache.at>60000)tasteCache={at:now,value:tasteArtists(state,'music')};return tasteCache.value;}
async function ensureNativePlaybackState(){if(!native||nativeReady)return;if(!nativePlaybackTask)nativePlaybackTask=nativeCall('playback').then(snapshot=>{window.__nativeEvent({...snapshot,type:'playback'});nativeReady=true;nativeCall('syncReactions',{reactions:state.reactions||{}}).catch(()=>{});}).finally(()=>{nativePlaybackTask=null;});return nativePlaybackTask;}
function syncNativeQueue(){
 if(!native||!nativeReady||lastNativeQueueRevision<0)return;
 const ticket=++nativeSettingsSeq,settings={quality:state.settings.quality,repeat,shuffle,autoplay:state.settings.autoplay,autoplayContext:nativeAutoplayContext()};
 const send=async attempt=>{const result=await nativeCall('queue',{sync:true,baseQueueRevision:lastNativeQueueRevision,...settings});if(ticket!==nativeSettingsSeq)return;if(result?.snapshot)window.__nativeEvent({...result.snapshot,type:'playback'});if(result?.accepted===false&&attempt===0)return send(1);};
 send(0).catch(()=>{});
}
var lastPlayerKey='',lastFullPlayerRender=0;
// 0.6.68 (Gus): "Play on doesn't update the lock-screen player … or even the notification player". While this phone
// controls another device, the phone's media session shows that device's song, play state and progress, and its
// buttons control that device. Sent only when something visible changes or the position jumps.
function syncRemoteSession(){
 if(!native||television)return;
 const ep=deviceConnect?.isControllingRemote()?effectivePlayback():null,t=ep?.isRemote?ep.track:null;
 if(!t?.id){if(remoteSessionKey!=='off'){remoteSessionKey='off';remoteSessionBase=null;void nativeCall('remoteSession',{active:false}).catch(()=>{});}return;}
 const now=Date.now(),position=Math.max(0,Number(ep.currentTime)||0),duration=Math.max(0,Number(ep.duration)||Number(t.duration)||0),moving=!!ep.playing&&!ep.preparing;
 const q=ep.queue||[],i=ep.queueIndex,canNext=(i>=0&&i<q.length-1)||(ep.repeat==='all'&&q.length>1)||ep.autoplay!==false;
 const key=JSON.stringify([t.queueId||'',t.id,t.title,t.artist,t.thumbnail,ep.remoteDeviceName,!!ep.playing,!!ep.preparing,Math.round(duration),canNext]);
 const expected=remoteSessionBase?remoteSessionBase.position+(remoteSessionBase.moving?(now-remoteSessionBase.at)/1000:0):-10;
 if(key===remoteSessionKey&&Math.abs(expected-position)<2.5)return;
 remoteSessionKey=key;remoteSessionBase={position,at:now,moving};
 const album=t.catalog?.album&&typeof t.catalog.album==='object'?{album:{id:String(t.catalog.album.id||''),title:String(t.catalog.album.title||'')}}:null;
 void nativeCall('remoteSession',{active:true,deviceName:String(ep.remoteDeviceName||''),playing:!!ep.playing,loading:!!ep.preparing,position,duration,canNext,canPrevious:true,
  track:{id:String(t.id),title:String(t.title||''),artist:String(t.artist||''),thumbnail:String(t.thumbnail||''),kind:String(t.kind||'music'),duration,...(album?{catalog:album}:{})}}).catch(()=>{});
}
function playerKey(){const ep=effectivePlayback(),t=ep.track;return JSON.stringify([ep.isRemote,ep.remoteDeviceName,t?.queueId,t?.id,t?.title,t?.artist,t?.thumbnail,t?.kind,ep.playing,ep.preparing,ep.playbackPhase,state.settings.quality,currentQualityLabel,t?state.reactions[t.id]||'':'',state.dismissedTracks?.[t?.id]?1:0,ep.shuffle,ep.repeat,ep.autoplay,state.settings.personalization,ep.volume,ep.queueIndex,ep.queue.length,deadline,!!together?.isActive?.(),together?.participantCount?.()||0]);}
window.__nativeEvent=event=>{
 if(typeof event==='string'){try{event=JSON.parse(event);}catch{return;}}
 if(event.type==='androidUpdates'){androidUpdates.accept(event);return;}
 if(event.type==='cloudDeepLink'){if(event.kind==='auth-callback')cloudAccount?.completeGoogleAuth({ticket:event.ticket,state:event.state});else if(event.kind==='tv-auth')cloudAccount?.openLinkTvDialog(event.code||'');else if(event.kind==='invite')cloudAccount?.openInviteSignup(event.code||'');return;}
 if(event.type==='togetherDeepLink'){together?.openDialog({code:event.code||''});return;}
 if(event.type==='remoteSessionCommand'){
  // 0.6.68 (Gus): the lock screen and notification follow Play on. Their buttons arrive here and go to the device being controlled.
  if(!deviceConnect?.isControllingRemote()||!deviceConnect.sendCommand(String(event.command||''),event.payload||{})){remoteSessionKey='';syncRemoteSession();}
  return;
 }
 if(event.type==='togetherControl'&&together?.isActive()){
  if(together.isHost())handleTogetherRemoteCommand(event).catch(error=>toast(error.message,'error'));
  else together.sendPlaybackCommand(event.command,event.payload);
  return;
 }
 if(event.type==='together'){together?.handleEvent(event);return;}
 if(event.type==='deviceRelay'){deviceConnect?.handleRelayEvent(event);return;}
 if(event.type==='localPlaybackProgress'){applyLocalProgress(event.progress);return;}
 if(event.type==='playback'){
   const priorNativeRevision=lastNativeQueueRevision;if(Number.isInteger(event.queueRevision)){if(event.queueRevision<lastNativeQueueRevision)return;lastNativeQueueRevision=event.queueRevision;}
   if(nativeModeTransition||preparing&&current&&(event.trackId!==current.id||current.queueId&&event.track?.queueId&&event.track.queueId!==current.queueId)&&(!Number.isInteger(event.queueRevision)||event.queueRevision<=priorNativeRevision))return;
   nativePlayIntent=event.playIntent??(event.playing||event.loading);
   if(togetherSpeakerOnly&&together?.isActive()&&!together.isHost())return;
   if(together?.isActive()&&!together.isHost()&&Array.isArray(event.queue))lastGuestNativeQueue=event.queue;
   const previousId=current?.id;const incoming=event.trackId?annotateTogetherTrack(queueEntry(event.track)):null;
   if(current&&incoming&&previousId!==incoming.id){
     const completed=currentDuration>0&&currentTime>=currentDuration-Math.min(2,currentDuration*.05);
     recordCurrentListening({completed});
     listeningSample={id:incoming.id,position:Number(event.currentTime)||0,at:Date.now(),started:false};
   }
   if(Array.isArray(event.queue)){queue=annotateTogetherQueue(normalizeQueue(event.queue));queueIndex=Number.isInteger(event.queueIndex)?event.queueIndex:queueIndex;}
   if(incoming){current=queue[queueIndex]?.queueId===incoming.queueId?queue[queueIndex]:incoming;}else if(!event.trackId&&!event.loading&&queue.length===0){current=null;queueIndex=-1;}
   if(typeof event.normalization==='boolean')state.settings.normalization=event.normalization;
   if(typeof event.lockScreenPlayer==='boolean')state.settings.lockScreenPlayer=event.lockScreenPlayer;
   if(Number.isFinite(Number(event.podcastSpeed))&&Number(event.podcastSpeed)>0)state.settings.podcastSpeed=normalizePodcastSpeed(event.podcastSpeed);
   if(Number.isFinite(Number(event.crossfadeSeconds)))state.settings.crossfadeSeconds=normalizeCrossfadeSeconds(event.crossfadeSeconds);
   if(event.equalizer&&typeof event.equalizer==='object'){state.settings.equalizer=normalizeEqualizer(event.equalizer);if(typeof event.equalizer.available==='boolean')eqHardwareAvailable=event.equalizer.available;}
   let reactionSynced=false;
   if(event.pendingReactions&&typeof event.pendingReactions==='object'){
     const ackIds=[];
     for(const [id,val] of Object.entries(event.pendingReactions)){
       if(val==='like'||val==='dislike')state.reactions[id]=val;
       else delete state.reactions[id];
       if(state.dismissedTracks)delete state.dismissedTracks[id];
       ackIds.push(id);
       reactionSynced=true;
     }
     if(ackIds.length){
       persist();
       nativeCall('ackReactions',{ids:ackIds}).catch(()=>{});
     }
   }
   if(typeof event.autoplay==='boolean'&&(event.trackId||event.queue?.length||event.autoplayConfigured))state.settings.autoplay=event.autoplay;
   if(event.trackId){if(QUALITIES[event.quality])state.settings.quality=event.quality;if(Number.isFinite(event.volume)){state.settings.volume=event.volume;$('volume').value=event.volume;}if(!pendingShuffleSeq)shuffle=!!event.shuffle;if(!pendingRepeatSeq&&['off','all','one'].includes(event.repeat))repeat=event.repeat;}
   currentQualityLabel=event.qualityLabel||'';if('deadline'in event)deadline=event.deadline||null;
   const prevPlaying=playing,prevPreparing=preparing;
   playing=!!event.playing;preparing=!!event.loading;playbackPhase=preparing?'buffering':playing?'playing':current?'paused':'idle';currentTime=Number(event.currentTime)||0;currentDuration=current?(Number(event.duration)||current.duration||0):0;
   if(current&&previousId!==current.id){remember([current]);state.history=[current,...state.history.filter(t=>t.id!==current.id)].slice(0,100);persistSoon({passiveCloudSync:true});historySyncSoon();}
   // 0.6.59: a song change redraws the list only where it shows history; elsewhere the playing marks move.
   const trackChanged=previousId!==current?.id;
   if((trackChanged||reactionSynced)&&(reactionSynced||currentView==='recent'||currentView==='home'))renderMain();
   // The once-a-second update only moves the clock unless something shown changed (the 0.6.55 trace:
   // a full player and queue redraw every second). A full redraw still runs every 15 s as a safety net.
   const key=playerKey();
   if(trackChanged||reactionSynced||Array.isArray(event.queue)||key!==lastPlayerKey){lastPlayerKey=key;lastFullPlayerRender=Date.now();renderPlayer();updateTrackIndicators();}
   else if(!window.__breezeTvAmbientActive){if(Date.now()-lastFullPlayerRender>15000){lastPlayerKey=key;lastFullPlayerRender=Date.now();renderPlayer();updateTrackIndicators();}else renderProgress();}
   if(!deviceConnect?.isControllingRemote()){
    const immediateChange=trackChanged||Array.isArray(event.queue)||prevPlaying!==playing||prevPreparing!==preparing;
    deviceConnect?.onPlaybackChange(immediateChange?{immediate:true,forceQueue:Array.isArray(event.queue)}:undefined);
   }
   together?.onLocalPlaybackChanged();
 }else if(event.type==='nextUnavailable'){toast(event.message||tr('No next track found. Add a song to the queue.'));}
 else if(event.type==='downloads'){offline?.update(event);}
 else if(event.type==='ended'){recordCurrentListening({completed:true});playing=false;preparing=false;renderPlayer();if(!event.nativeAutoplay&&!native&&!nativeModeTransition&&state.settings.autoplay&&event.nativeQueue)suggestNext().catch(error=>toast(error.message));}
 else if(event.type==='error'){playing=false;preparing=false;playbackPhase='error';renderPlayer();toast(event.message||event.error||tr('This track could not be played.'),'error');}
 else if(event.type==='timerExpired'){deadline=null;playing=false;preparing=false;renderTimer();renderPlayer();toast(tr('Your sleep timer finished. Rest easy.'));}
};


$('library-close').onclick=()=>setLibraryOpen(false);$('library-backdrop').onclick=()=>setLibraryOpen(false);
$('search-form').onsubmit=e=>{e.preventDefault();searchScope='catalog';search($('search-input').value);};
if(native){const b=document.querySelector('[data-main-view=downloads]');b.dataset.mainView='queue';b.setAttribute('data-i18n-aria-label',tr('Queue'));b.innerHTML=icon('queue')+'<span data-i18n="Queue"></span>';localizeStatic(b.parentElement);}
document.querySelectorAll('[data-main-view]').forEach(b=>b.onclick=()=>b.dataset.mainView==='queue'?queuePanel.open():showView(b.dataset.mainView));
document.querySelectorAll('[data-right-tab]').forEach(b=>b.onclick=()=>{document.querySelectorAll('[data-right-tab]').forEach(t=>t.setAttribute('aria-selected',String(t===b)));$('right-playing').hidden=b.dataset.rightTab!=='playing';$('right-queue').hidden=b.dataset.rightTab!=='queue';});
document.querySelectorAll('[data-right-tab]').forEach((b,i)=>b.addEventListener('keydown',e=>{const tabs=[...document.querySelectorAll('[data-right-tab]')];let next;if(e.key==='ArrowRight')next=(i+1)%tabs.length;else if(e.key==='ArrowLeft')next=(i+tabs.length-1)%tabs.length;else if(e.key===tr('Home'))next=0;else if(e.key==='End')next=tabs.length-1;else return;e.preventDefault();tabs[next].click();tabs[next].focus();}));
$('download-current').onclick=action(()=>{const t=effectivePlayback().track;return t&&offline.add([t]);});$('current-options').onclick=()=>{const t=effectivePlayback().track;return t&&trackMenu(t);};
if(windows){$('home-button').title=tr('Home');$('home-button').setAttribute('aria-label',tr('Home'));}
$('home-button').onclick=()=>{if(windows||androidPhone)showView('home');clearTimeout(logoTapTimer);logoTapTimer=setTimeout(()=>{logoTapCount=0;logoTapTimer=null;},3000);if(++logoTapCount>=11){logoTapCount=0;clearTimeout(logoTapTimer);logoTapTimer=null;categoriesUnlocked=true;toast(tr('Category visibility unlocked in Settings.'));}};$('library-list').onclick=e=>{const b=e.target.closest('[data-view]');if(b)showView(b.dataset.view);};
async function enqueueTracks(tracks){await applyQueueEdit({action:'enqueue',tracks});toast(tr('Added to queue'));}
if(androidPhone)bindSwipeRemove($('track-list'),(key,row)=>action(async()=>{
 const track=viewTracks()[Number(key)];
 if(!track||row.querySelector('[data-track-id]')?.dataset.trackId!==track.id)return;
 if(currentView==='offline')return offline.remove(track);
 if(currentView==='liked')return react(track,'like');
 if(currentView==='recent'){
  state.history.splice(state.history.indexOf(track),1);
  persist();
  renderMain();
  return;
 }
 const playlist=state.playlists.find(item=>item.id===currentView);
 if(playlist)removePlaylistTrack(playlist,track);
})());
bindTrackGestures($('track-list'),{play:index=>action(()=>playCollectionTrack(viewTracks()[index],Number(index)))(),enqueue:index=>action(()=>{const t=viewTracks()[index];return t&&enqueueTracks([t]);})()});
$('track-list').addEventListener('click',e=>{const b=e.target.closest('[data-like],[data-track-menu]');if(!b)return;const tracks=viewTracks();if(b.hasAttribute('data-like'))react(tracks[Number(b.dataset.like)],'like');else trackMenu(tracks[Number(b.dataset.trackMenu)]);});

let hoverRow=null,hoverTimer;
$('track-list').addEventListener('pointerover',e=>{if(!desktopPlayer||e.pointerType!=='mouse')return;const row=e.target.closest('[data-track]');if(!row||row===hoverRow)return;hoverRow=row;clearTimeout(hoverTimer);hoverTimer=setTimeout(()=>{const t=viewTracks()[Number(row.dataset.track)];if(t&&t.id!==current?.id)desktopPlayer.prepare(t,state.settings.quality,{idle:true});},250);});
$('track-list').addEventListener('pointerleave',()=>{hoverRow=null;clearTimeout(hoverTimer);});
$('track-list').addEventListener('click',e=>{if(e.target.closest('#empty-search')){$('search-input').focus();}});
$('discovery-grid').onclick=e=>{const b=e.target.closest('[data-query]');if(b){$('search-input').value=b.dataset.query;search(b.dataset.query);}};
document.querySelectorAll('[data-mode]').forEach(button=>button.onclick=action(()=>switchListeningMode(button.dataset.mode)));
document.querySelectorAll('[data-drawer-mode]').forEach(button=>button.onclick=action(async()=>{setDrawerOpen(false);await switchListeningMode(button.dataset.drawerMode);}));
$('play-all').onclick=action(()=>{const tracks=viewTracks();if(tracks.length)return currentView==='search'&&!catalogPage?playTrack(tracks[0]):playTrack(tracks[0],tracks,0);$('search-input').focus();toast(tr('Search or add a track to start listening.'));});
$('play-button').onclick=action(togglePlay);$('next-button').onclick=action(()=>nextTrack());$('previous-button').onclick=action(previousTrack);
for(const id of ['shuffle-button','transport-shuffle'])$(id).onclick=()=>{if(deviceConnect?.isControllingRemote()){const ep=effectivePlayback();deviceConnect.sendCommand('shuffle',{value:!ep.shuffle});return;}if(together?.isActive()&&!together.isHost()){if(!together.canControlPlayback()){toast(tr('Playback control is limited to the host.'),'error');return;}return together.sendPlaybackCommand('shuffle',{value:!shuffle});}shuffle=!shuffle;renderPlayer();if(native&&nativeReady){const seq=++pendingShuffleSeq;nativeCall('shuffle',{value:shuffle}).finally(()=>{if(pendingShuffleSeq===seq)pendingShuffleSeq=0;});}else syncNativeQueue();together?.onLocalPlaybackChanged({immediate:true});};$('repeat-button').onclick=()=>{if(deviceConnect?.isControllingRemote()){const ep=effectivePlayback(),nextRep=ep.repeat==='off'?'all':ep.repeat==='all'?'one':'off';deviceConnect.sendCommand('repeat',{value:nextRep});return;}if(together?.isActive()&&!together.isHost()){if(!together.canControlPlayback()){toast(tr('Playback control is limited to the host.'),'error');return;}const nextRep=repeat==='off'?'all':repeat==='all'?'one':'off';return together.sendPlaybackCommand('repeat',{value:nextRep});}repeat=repeat==='off'?'all':repeat==='all'?'one':'off';renderPlayer();if(native&&nativeReady){const seq=++pendingRepeatSeq;nativeCall('repeat',{value:repeat}).finally(()=>{if(pendingRepeatSeq===seq)pendingRepeatSeq=0;});}else syncNativeQueue();together?.onLocalPlaybackChanged({immediate:true});};
seekControl=bindSeekRange({input:$('seek'),getState:()=>{const ep=effectivePlayback();return {currentTime:ep.currentTime,duration:ep.duration,trackId:ep.track?.queueId||ep.track?.id,disabled:!ep.track};},onCommit:seekTo,onError:error=>{if(error.name!=='AbortError')toast(error.message,'error');},onPreview:seconds=>{$('elapsed').textContent=formatTime(seconds);},format:formatTime});
// 0.6.68 (Gus): Android TV has no volume bar; the TV remote sets the loudness, so Breeze plays at full level there.
if(television)state.settings.volume=1;
$('volume').value=state.settings.volume;$('audio').volume=state.settings.volume;$('volume').oninput=action(e=>setPlayerVolume(e.target.value));
$('like-button').onclick=$('player-like').onclick=()=>react(effectivePlayback().track,'like');$('dislike-button').onclick=()=>react(effectivePlayback().track,'dislike');$('save-current').onclick=()=>{const t=effectivePlayback().track;if(t)addToPlaylist([t]);else toast(tr('Play something first, then add it to a playlist.'));};
$('queue-list').onclick=action(e=>{if(e.target.closest('#queue-preview-open'))return queuePanel.open();const b=e.target.closest('[data-queue-id]');if(b)return applyQueueEdit({action:'select',queueId:b.dataset.queueId});});
$('download-collection').onclick=action(()=>offline.add(viewTracks()));
$('create-playlist').onclick=()=>createPlaylist();$('import-playlist').onclick=importDialog;$('playlist-menu').onclick=()=>editPlaylist(state.playlists.find(playlist=>playlist.id===currentView));$('add-tracks').onclick=()=>{if(currentView==='search'&&searchTracks.length)addToPlaylist(viewTracks());else $('search-input').focus();};$('sort-select').onchange=renderMain;
$('timer-button').onclick=timerDialog;$('settings-button').onclick=settingsDialog;$('quality-button').onclick=qualityDialog;$('cloud-button').onclick=action(backupDialog);
$('menu-toggle').onclick=()=>setDrawerOpen(!document.body.classList.contains('drawer-open'));
// 0.6.68 (Gus): on the phone the Breeze logo opens the side menu, and the "breeze." name goes Home
// (the 11 taps that unlock category visibility still count there). A swipe to the left closes the menu.
if(androidPhone){document.body.classList.add('phone-ui');bindPlayerSwipeDown({layer:$('modal'),isEnabled:()=>true,isOpen:()=>!$('modal-backdrop').classList.contains('hidden'),getScrollTop:event=>event.target.closest?.('.modal-header')?0:$('modal-body').scrollTop,allowButtonDrag:()=>true,onClose:()=>{if(!$('modal-backdrop').classList.contains('hidden'))closeModal();}});bindPlayerSwipeDown({layer:document.querySelector('.player-bar'),isEnabled:()=>true,isOpen:canEndSession,getScrollTop:()=>0,allowButtonDrag:()=>true,onClose:()=>endSession().catch(e=>toast(e.message,'error'))});}
if(androidPhone){const toggle=$('menu-toggle');toggle.removeAttribute('data-icon');toggle.classList.add('menu-logo');toggle.innerHTML='<span class="brand-mark"><img src="/breeze-icon.png" alt=""></span>';document.body.classList.add('logo-menu');}
if(androidPhone)(()=>{const drawer=$('app-drawer'),backdrop=$('drawer-backdrop');if(!drawer)return;let start=null;
 const begin=e=>{if(!document.body.classList.contains('drawer-open')||e.touches.length!==1)return;start={x:e.touches[0].clientX,y:e.touches[0].clientY,t:Date.now(),dx:0,horizontal:null};};
 const move=e=>{if(!start)return;const dx=e.touches[0].clientX-start.x,dy=e.touches[0].clientY-start.y;if(start.horizontal===null&&(Math.abs(dx)>8||Math.abs(dy)>8))start.horizontal=Math.abs(dx)>Math.abs(dy);if(!start.horizontal){if(start.horizontal===false)start=null;return;}start.dx=Math.min(0,dx);drawer.style.transition='none';drawer.style.transform=`translateX(${start.dx}px)`;if(e.cancelable)e.preventDefault();};
 const end=()=>{if(!start)return;const {dx,t,horizontal}=start;start=null;drawer.style.transition='';drawer.style.transform='';if(horizontal&&(dx<-Math.min(90,drawer.offsetWidth*.3)||(dx<-30&&dx/(Date.now()-t)<-0.5)))setDrawerOpen(false,{restoreFocus:false});};
 for(const layer of [drawer,backdrop].filter(Boolean)){layer.addEventListener('touchstart',begin,{passive:true});layer.addEventListener('touchmove',move,{passive:false});layer.addEventListener('touchend',end);layer.addEventListener('touchcancel',end);}
})();
$('together-top').onclick=()=>together?.openDialog();
$('drawer-close').onclick=()=>setDrawerOpen(false);
$('drawer-backdrop').onclick=()=>setDrawerOpen(false);
$('drawer-settings').onclick=()=>{setDrawerOpen(false);settingsDialog();};
$('drawer-report').onclick=()=>{setDrawerOpen(false);reportDialog();};
if($('drawer-account'))$('drawer-account').onclick=()=>{setDrawerOpen(false,{restoreFocus:false});cloudAccount?.openDialog();};
if($('topbar-account'))$('topbar-account').onclick=()=>cloudAccount?.openDialog();
$('theme-cycle').onclick=()=>{const themes=native?['light','dark','oled']:['light','dark'];applyThemeChoice(themes[(themes.indexOf(state.settings.theme)+1)%themes.length]);};
$('library-toggle').onclick=()=>setLibraryOpen(!document.body.classList.contains('library-open'));$('queue-toggle').onclick=()=>queuePanel.isOpen?queuePanel.close():queuePanel.open();$('close-queue').onclick=()=>queuePanel.close();
$('modal-close').onclick=closeModal;$('modal-backdrop').onclick=e=>{if(e.target===$('modal-backdrop'))closeModal();};
document.addEventListener('keydown',e=>{if(e.altKey&&(e.key==='ArrowLeft'||e.key==='ArrowRight')){e.preventDefault();if(e.key==='ArrowLeft')navigateBack();else navigateForward();return;}if((e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==='a'&&!e.target.closest('input,textarea,[contenteditable=true],[data-selectable]')){e.preventDefault();return;}const editable=!!e.target.closest('input,textarea,select,button,a,[contenteditable=true],[role=button]');if(e.key==='Escape'){e.preventDefault();navigateBack();return;}if(e.key==='Tab'&&!$('modal-backdrop').classList.contains('hidden')){const focusable=[...$('modal').querySelectorAll('button,input,select,a')].filter(e=>!e.disabled&&e.offsetParent!==null);const first=focusable[0],last=focusable.at(-1);if(e.shiftKey&&document.activeElement===first){e.preventDefault();last.focus();}else if(!e.shiftKey&&document.activeElement===last){e.preventDefault();first.focus();}}if(!editable&&!queuePanel?.isOpen&&!nowPlaying?.isOpen&&e.code==='Space'&&$('modal-backdrop').classList.contains('hidden')){e.preventDefault();action(togglePlay)();}if(!editable&&!queuePanel?.isOpen&&!nowPlaying?.isOpen&&$('modal-backdrop').classList.contains('hidden')&&e.key==='/'){e.preventDefault();$('search-input').focus();}});
$('audio').addEventListener('ended',action(()=>nextTrack(false)));


async function applyQueueEdit(input){
 if(deviceConnect?.isControllingRemote()){
  deviceConnect.sendCommand('queueEdit',input);
  return;
 }
 if(together?.isActive()&&!together.isHost()){
  if(input.action==='select'){
   if(!together.canControlPlayback()){toast(tr('Playback control is limited to the host.'),'error');return;}
   return together.sendPlaybackCommand('selectQueue',{queueId:input.queueId});
  }
  if((input.action==='move'||input.action==='clear')&&!together.canControlPlayback()){
   toast(tr('Playback control is limited to the host.'),'error');
   return;
  }
  return together.sendQueueAction(input.action,input);
 }
 let edited=input;
 if(together?.isActive()&&(input.action==='enqueue'||input.action==='playNext')&&Array.isArray(input.tracks)){
  const st=together.getStatus?.();
  const me=st?.participants?.find(p=>p.id===st.memberId);
  const tracks=input.tracks.map(t=>{
   const qid=t.queueId||(globalThis.crypto?.randomUUID?.()||`q-${Date.now().toString(36)}-${Math.random().toString(36).slice(2,8)}`);
   return t.addedBy?{...t,queueId:qid}:{...t,queueId:qid,addedBy:me?.displayName||'',addedById:st?.memberId||''};
  });
  recordTogetherAuthors(tracks);
  edited={...input,tracks};
 }
 // 0.6.65: adding a song that is already waiting among the suggestions (from its menu) takes that suggestion, so it
 // keeps its radio and the other suggestions stay.
 if((edited.action==='enqueue'||edited.action==='playNext')&&Array.isArray(edited.tracks)){
  const offered=new Map(queue.filter((t,i)=>i>queueIndex&&t.queueOrigin==='autoplay'&&t.autoplayChain).map(t=>[t.id,t.autoplayChain]));
  if(offered.size)edited={...edited,tracks:edited.tracks.map(t=>t&&!t.autoplayChain&&offered.has(t.id)?{...t,autoplayChain:offered.get(t.id)}:t)};
 }
 if(native&&!nativeReady)await ensureNativePlaybackState();
 if(edited.action==='select'){
   // 0.6.50: the tapped entry starts now and the rest keep their order (playEntryNow). The native player
   // receives the reordered queue with the play request, so it stays the owner of what plays next.
   if(!queue.some(t=>t.queueId===edited.queueId))throw new Error(tr('This queue entry has changed. Try again.'));
   const moved=playEntryNow(queue,queueIndex,edited.queueId);
   return playTrack(moved.tracks[moved.index],moved.tracks,moved.index);
 }
 ++queueRevision;
 if(native){
  const snapshot=await nativeCall('queueEdit',{...edited,autoplay:edited.action==='clear'?false:state.settings.autoplay,repeat:edited.action==='clear'?'off':repeat});
  if(Array.isArray(snapshot?.queue))window.__nativeEvent({...snapshot,type:'playback'});
 }
 else {const result=editQueue(queue,queueIndex,edited);queue=annotateTogetherQueue(result.tracks);queueIndex=result.index;}
 if(edited.action==='clear'){state.settings.autoplay=false;repeat='off';persist();renderPlayer();toast(tr('Upcoming queue cleared. Autoplay and repeat are off.'));}
 pruneAutoplayQueue();refreshNextPreparation();renderQueue();discovery?.render();
 together?.onLocalPlaybackChanged({immediate:true});
}
// 0.6.75 (Gus): "swiping down the player ends the session so the queue is clear and empty again". On the phone a swipe
// down on the mini player stops playback and empties the whole queue (played, current and upcoming), like the 6-hour
// fresh start. Not offered during Together or Play on, where the session belongs to someone else or another device.
function canEndSession(){return !!(current||queue.length)&&!together?.isActive()&&!deviceConnect?.isControllingRemote();}
async function endSession(){
 if(!canEndSession())return;
 recordCurrentListening();
 ++playSeq;++queueRevision;autoplayLookup?.controller.abort();
 // 0.6.76 (Gus): "when i close the session, i want the player gone". The idle phone player is hidden (CSS), so the
 // page goes idle in the same task as the swipe's slide-out, before waiting on the native player: no flash of the bar.
 current=null;queue=[];queueIndex=-1;currentTime=currentDuration=0;playing=preparing=false;playbackPhase='idle';
 renderPlayer();renderProgress();renderQueue();persistSoon({passiveCloudSync:true});
 if(native){await nativeCall('stop');nativeReady=false;await ensureNativePlaybackState();}else if(desktopPlayer)desktopPlayer.stop();else $('audio').pause();
 toast(tr('Session ended. The queue is empty.'));
}
function refreshNextPreparation(){if(desktopPlayer)return desktopPlayer.prepareNext(playing?queue[queueIndex+1]:null,state.settings.quality);}
async function queuePanelAction(input){
 if(input.type==='shuffle')return $('transport-shuffle').click();if(input.type==='repeat')return $('repeat-button').click();
 if(input.type==='next')return nextTrack();
 if(input.type==='autoplay'){
   if(deviceConnect?.isControllingRemote()){
    deviceConnect.sendCommand('autoplay',{value:!!input.value});
    renderQueue();
    return;
   }
   state.settings.autoplay=!!input.value;++queueRevision;
   if(desktopPlayer&&!state.settings.autoplay){
    autoplayLookup?.controller.abort();autoplayLookup=null;
    queue=queue.filter((track,index)=>index<=queueIndex||track.queueOrigin!=='autoplay');
    refreshNextPreparation();
   }
   persist();syncNativeQueue();renderQueue();
   if(desktopPlayer&&state.settings.autoplay)void prepareAutoplaySuggestions();
   return;
 }
 if(input.type==='like'){
  const ep=effectivePlayback();
  const track=ep.queue.find(t=>t.queueId===input.queueId)||(ep.track&&(ep.track.queueId===input.queueId||ep.track.id===input.trackId)?ep.track:null);
  if(track)react(track,'like');
  return;
 }
 if(input.type==='promote'){
  const ep=effectivePlayback();
  const track=ep.queue.find(t=>t.queueId===input.queueId);
  if(!track)return;
  // 0.6.65: on this device the suggestion moves into Up next in one step, keeping its radio, so the remaining
  // suggestions stay. Another device being controlled, or a Together host, gets the older add-then-remove pair.
  if(!deviceConnect?.isControllingRemote()&&!(together?.isActive()&&!together.isHost()))return applyQueueEdit({action:'promote',queueId:input.queueId});
  const {queueId:_drop,...cleanTrack}=track;
  await applyQueueEdit({action:'enqueue',tracks:[{...cleanTrack,queueOrigin:'manual'}]});
  // Android drops the suggestion copy itself once the same song is in Up next.
  if(effectivePlayback().queue.some(t=>t.queueId===input.queueId))await applyQueueEdit({action:'remove',queueId:input.queueId});
  return;
 }
 if(input.type==='moveUp'||input.type==='moveDown'){
   const ep=effectivePlayback(),q=ep.queue,qi=ep.queueIndex;
   const index=q.findIndex(t=>t.queueId===input.queueId),direction=input.type==='moveUp'?-1:1,target=index+direction;
   if(index<=qi||target<=qi||target>=q.length)return;
   if((q[index].queueOrigin==='autoplay')!==(q[target].queueOrigin==='autoplay'))return;
   const before=direction<0?q[target]?.queueId:q[target+1]?.queueId;
   return applyQueueEdit({action:'move',queueId:input.queueId,beforeId:before});
 }
 return applyQueueEdit({action:input.type==='play'?'select':input.type,queueId:input.queueId,beforeId:input.beforeId});
}

function lyricsDurationFor(track){return current&&track&&(track.id===current.id)&&currentDuration>0?currentDuration:(Number(track?.duration)||0);}
const lyricsController=createLyricsController({fetchLyrics:(track,{alternatives=false}={})=>{const duration=lyricsDurationFor(track);return native?nativeCall('lyrics',{title:track.title||'',artist:track.artist||'',album:track.album||'',duration,alternatives}):api('/api/lyrics?'+new URLSearchParams({title:track.title||'',artist:track.artist||'',album:track.album||'',duration:String(duration),...(alternatives?{alternatives:'1'}:{})}));}});
queuePanel=createQueuePanel({compact:androidPhone,getSnapshot:()=>{const ep=effectivePlayback();return {mode:activeQueueMode(),tracks:ep.queue,index:ep.queueIndex,current:ep.track,playing:ep.playing,shuffle:ep.shuffle,repeat:ep.repeat,autoplay:ep.autoplay,canFindNext:!ep.isRemote&&!!desktopPlayer&&!!ep.track&&ep.autoplay&&!together?.getStatus().code,reactions:state.reactions||{}};},onAction:queuePanelAction,icon,art,esc,toast,onVisibilityChange:opened=>{syncLayers();renderBottomNavigation();},isTopLayer:()=>$('modal-backdrop').classList.contains('hidden')});
nowPlaying=createNowPlaying({getSnapshot:()=>{const ep=effectivePlayback(),t=ep.track;return {current:t,podcastSpeed:state.settings.podcastSpeed,playing:ep.playing,shuffle:ep.shuffle,repeat:ep.repeat,phase:ep.playbackPhase,currentTime:ep.currentTime,duration:ep.duration,volume:ep.volume,quality:tr(ep.isRemote?ep.remoteDeviceName:currentQualityLabel||state.settings.quality.toUpperCase()),disliked:hasNegativeFeedback(t),notInterested:!!state.dismissedTracks?.[t?.id],downloaded:!!t&&offline?.saved(t.id)===true,canDownload:!!t&&['youtube','podcast'].includes(t.source),allowHighRes:state.settings.quality!=='low',liked:!!t&&state.reactions[t.id]==='like',timerDeadline:ep.isRemote?0:deadline,togetherActive:!!together?.isActive(),togetherCount:together?.participantCount?.()||0,equalizerAvailable:!ep.isRemote&&native&&eqHardwareAvailable!==false,equalizerEnabled:!!state.settings.equalizer?.enabled,devicesAvailable:!!cloudAccount?.getStatus?.()?.signedIn,remoteDeviceName:ep.remoteDeviceName};},onAction:nowPlayingAction,fetchLyrics:(track,opts)=>lyricsController.load(track,opts),peekLyrics:track=>lyricsController.peek(track),getArtworkTint:native?track=>fetchTrackAmbientRgb(track):null,icon,art,esc,toast,isTopLayer:()=>!queuePanel.isOpen&&$('modal-backdrop').classList.contains('hidden'),onVisibilityChange:opened=>{syncLayers();if(opened)together?.updateTvSidePanel();}});
const mobilePlayer=()=>native||!window.meloDesktop&&matchMedia('(max-width:760px)').matches;function updatePlayerEntry(){const el=$('open-now-playing');if(mobilePlayer()){el.setAttribute('role','button');el.setAttribute('tabindex','0');el.setAttribute('aria-label',tr('Expand now playing'));}else{el.removeAttribute('role');el.removeAttribute('tabindex');el.removeAttribute('aria-label');}}updatePlayerEntry();addEventListener('resize',updatePlayerEntry);$('open-now-playing').onclick=()=>{if(mobilePlayer())nowPlaying.open();};$('open-now-playing').onkeydown=e=>{if(mobilePlayer()&&['Enter',' '].includes(e.key)){e.preventDefault();nowPlaying.open();}};$('expand-player').onclick=()=>nowPlaying.open();
$('sidebar-lyrics').onclick=()=>nowPlaying.open({showLyrics:true});
$('sidebar-autoplay').onchange=action(e=>queuePanelAction({type:'autoplay',value:e.target.checked}));
$('sidebar-autoplay-list').onclick=action(e=>{const b=e.target.closest('[data-sidebar-queue]');if(b)return applyQueueEdit({action:'select',queueId:b.dataset.sidebarQueue});});
$('nav-back').onclick=navigateBack;$('nav-forward').onclick=navigateForward;

offline=createOffline({element:$('offline-page'),call:payload=>native?nativeCall('downloads',payload):api('/api/downloads',payload.action==='list'?null:payload),getMode:()=>mode,windows,getActiveTrackId:()=>current?.id,play:(t,tracks,index)=>playTrack(t,tracks,index),enqueue:enqueueTracks,remember,toast,modal,closeModal,icon,art,esc,native,swipeRemove:androidPhone,onChange:()=>{const key=availableOfflineTracks(offline?.snapshot.items,mode,{savedOnly:native||windows}).map(t=>t.id).join('|');if(key!==offlineLibraryKey){offlineLibraryKey=key;if(['offline','library'].includes(currentView))renderMain();}const allowed=offline?.snapshot.settings.preparationEnabled===true;if(allowed!==preparationAllowed){preparationAllowed=allowed;if(!allowed)desktopPlayer?.cancelPreparation();else refreshNextPreparation();}if(currentView!=='home'&&currentView!=='downloads')updateOfflineIndicators();nowPlaying?.render();updateDownloadActions();}});
discovery=createDiscovery({element:$('home-page'),beforeRefresh:()=>cloudAccount?.syncNow?.({initialMerge:false,quiet:true}),showHeader:!androidPhone&&!television,onPreferencesChange:syncNativeQueue,getState:()=>state,getMode:()=>mode,getRegion:effectiveRegion,search,requestSearch:(q,m,o)=>requestSearch(q,m,{...o,purpose:'prefetch'}),play:t=>playTrack(t),menu:trackMenu,enqueueTracks,remember,persist,icon,art,esc,toast,modal,closeModal,openPodcasts:()=>showView('podcasts')});
searchHelper=createSearchHelper({form:$('search-form'),input:$('search-input'),list:$('search-suggestions'),getMode:()=>mode,getScope:effectiveSearchScope,getState:()=>state,getOfflineTracks:()=>offline?.snapshot?.items.map(i=>i.track).filter(Boolean)||[],getRegion:effectiveRegion,getKnownArtists:()=>loadKnownArtists(),fetchSuggestions:async(q,{mode:reqMode,region,signal})=>(await requestCatalog('suggest',{q,mode:reqMode,region},{signal}))?.suggestions||[],onSelect:item=>{if(television)window.MeloNative?.dismissTvEditor?.();searchScope='catalog';const pictured=(item.type==='artist'||item.type==='album')?cleanCatalogEntity({type:item.type,id:item.id,title:item.text,thumbnail:item.thumbnail}):null;if(pictured){$('search-input').value=item.text;if(recordSearchHistory(state,item.text,mode))persist();browseCatalog(pictured);}else if(item.type==='genre'){$('search-input').value='';search(item.text,{genre:item.genreId});}else{$('search-input').value=item.text;search(item.text);}},tr,esc,icon});
window.__breezeTvLiveInput=value=>searchHelper?.refreshLive?.(value,{network:true});
window.__breezeTvCloseSuggestions=()=>searchHelper?.close?.();
$('mode-edit-interests').onclick=()=>discovery.showPreferences();
podcasts=createPodcasts({element:$('podcasts-page'),getState:()=>state,persist,request:p=>native?nativeCall('feeds',p):api('/api/feeds',p),play:t=>playTrack(t),enqueue:enqueueTracks,menu:trackMenu,remember,modal,closeModal,toast,icon,art,esc,onNavigate:recordNavigation,onChange:()=>{renderLibrary();discovery?.refresh();}});
library=createLibrary({element:$('library-page'),getState:()=>state,getMode:()=>mode,getOffline:()=>availableOfflineTracks(offline?.snapshot.items,mode,{savedOnly:!!native}),showView,createPlaylist,playlistMenu:androidPhone?playlistOptions:null,removePlaylist:androidPhone?id=>{
 const playlist=state.playlists.find(item=>item.id===id);
 if(playlist)confirmPlaylistDeletion(playlist,false);
}:null,play:t=>playTrack(t),enqueue:enqueueTracks,menu:trackMenu,icon,art,esc});
navigation=createNavigation({read:routeSnapshot,apply:restoreRoute,onChange:updateNavigationControls});
cloudAccount=createCloudAccount({getState:()=>state,setState:next=>{state=next;},persist,nativeCall,native,television,modal,closeModal,setModalCleanup:fn=>{modalCleanup=fn;},toast,icon,esc,tr,onStateApplied:()=>{if(!isModeEnabled(state,mode)){setModeDisplay(firstEnabledMode(state));if(currentView==='podcasts'&&mode!=='podcasts')currentView='home';}renderLibrary();renderMain();renderPlayer();syncNativeQueue();discovery?.refresh();podcasts?.render?.();afterCloudApply();},onUsernameChange:name=>together?.updateUsername(name),openClearHistoryDialog,openUsernameDialog:opts=>usernameDialog(opts),onStatusChange:()=>{renderDrawer();deviceConnect?.onAuthChange(cloudAccount?.getStatus?.());nowPlaying?.render();}});
async function handleTogetherSyncedTarget(target){
 const local=current;
 const wasSpeakerOnly=togetherSpeakerOnly;
 togetherSpeakerOnly=target.mode==='host-only';
 recordTogetherAuthors(target.queue);
 shuffle=Boolean(target.shuffle);
 repeat=target.repeat||'off';
 queue=annotateTogetherQueue(normalizeQueue(target.queue||[]));
 queueIndex=Number.isInteger(target.queueIndex)?target.queueIndex:-1;
 if(!target.track&&target.queueChanged&&native&&queue.length){
  await nativeCall('queue',{tracks:queue,index:-1,repeat,shuffle});
 }
 if(togetherSpeakerOnly||!target.track){
  if((!wasSpeakerOnly||!target.track)&&(playing||preparing||nativePlayIntent)){
   if(native)await nativeCall('pause');else desktopPlayer?.pause();
  }
  current=target.track?annotateTogetherTrack(queueEntry(target.track)):null;
  playing=!!current&&target.playing;preparing=false;
  playbackPhase=playing?'playing':current?'paused':'idle';
  currentTime=target.positionSec||0;currentDuration=current?.duration||0;
  renderPlayer();updateTrackIndicators();return;
 }
 const changed=wasSpeakerOnly||local?.id!==target.track.id||local?.queueId!==target.track.queueId;
 if(changed){
  await playTrack(annotateTogetherTrack(queueEntry(target.track)),queue,queueIndex,target);
  if(target.isCurrentRoom()&&!target.playing){if(native)await nativeCall('pause');else desktopPlayer?.pause();}
  return;
 }
 if(target.queueChanged&&native&&JSON.stringify(queue)!==JSON.stringify(lastGuestNativeQueue)){
  await nativeCall('queue',{tracks:queue,index:queueIndex,repeat,shuffle});
 }
 if(!target.isCurrentRoom())return;
 const running=native?(nativePlayIntent??(playing||preparing)):(playing||preparing);
 if(target.playing!==running){
  if(native)await nativeCall(target.playing?'resume':'pause');
  else if(target.playing)await desktopPlayer?.resume();else desktopPlayer?.pause();
 }
 if(!target.isCurrentRoom())return;
 if(target.reason==='seek'||target.reason==='drift'||
    (target.reason==='align'&&Math.abs(currentTime-target.positionSec)>3)){
  await seekTo(target.positionSec,target.reason);
 }
}
let lastGuestNativeQueue=[];
let desktopPrivateQueue=null;
function updateDesktopRoom(status){
 if(!desktopPlayer)return;
 if(status.active&&!desktopPrivateQueue){
  recordCurrentListening();
  desktopPrivateQueue={current,queue,queueIndex,currentTime,currentDuration,shuffle,repeat};
  ++playSeq;++queueRevision;
  autoplayLookup?.controller.abort();
  current=null;queue=[];queueIndex=-1;currentTime=currentDuration=0;
  playing=preparing=shuffle=false;repeat='off';playbackPhase='idle';
  desktopPlayer.stop();
 }else if(!status.code&&desktopPrivateQueue){
  const prior=desktopPrivateQueue;desktopPrivateQueue=null;
  ++playSeq;++queueRevision;
  current=null;
  desktopPlayer.stop();
  ({current,queue,queueIndex,currentTime,currentDuration,shuffle,repeat}=prior);
  playing=preparing=false;playbackPhase=current?'paused':'idle';
  desktopPlayer.cue(current,state.settings.quality,currentTime,currentDuration);
 }
}
async function handleTogetherRemoteCommand(msg){
 if(!msg)return;
 const payload=msg.payload||{};
 if(msg.command==='queueSync'){
  recordTogetherAuthors(payload.queue || payload.tracks);
  if((payload.op==='enqueue'||payload.op==='playNext')&&Array.isArray(payload.tracks)&&!payload.queue){
   const existing=new Set(queue.map(item=>item.queueId));
   const added=payload.tracks.filter(item=>!existing.has(item.queueId));
   if(added.length)await applyQueueEdit({action:payload.op,tracks:added});
  }else if((payload.op==='enqueue'||payload.op==='playNext')&&Array.isArray(payload.queue)){
   const existingIds=new Set(queue.map(item=>item.queueId));
   const added=payload.queue.filter(item=>item?.queueId&&!existingIds.has(item.queueId));
   if(added.length)await applyQueueEdit({action:payload.op,tracks:added});
  }else if(payload.op==='remove'&&payload.queueId){
   await applyQueueEdit({action:'remove',queueId:payload.queueId});
  }else if(payload.op==='move'&&payload.queueId){
   await applyQueueEdit({action:'move',queueId:payload.queueId,beforeId:payload.beforeId});
  }else if(payload.op==='clear'){
   await applyQueueEdit({action:'clear'});
  }
  return;
 }
 if(msg.command==='toggle')return togglePlay();
 if(msg.command==='pause'&&native)return nativeCall('pause');
 if(msg.command==='pause'){if(playing||preparing)return togglePlay();return;}
 if(msg.command==='resume'&&native)return nativeCall('resume');
 if(msg.command==='resume'){if(!playing&&!preparing)return togglePlay();return;}
 if(msg.command==='next')return nextTrack(true);
 if(msg.command==='previous')return previousTrack();
 if(msg.command==='seek'&&Number.isFinite(Number(payload.seconds)))return seekTo(Number(payload.seconds));
 if(msg.command==='play'&&payload.track){
  recordTogetherAuthors(payload.queue);
  return playTrack(annotateTogetherTrack(queueEntry(payload.track)),Array.isArray(payload.queue)?annotateTogetherQueue(normalizeQueue(payload.queue)):null,Number.isInteger(payload.index)?payload.index:null);
 }
 if(msg.command==='selectQueue'&&payload.queueId)return applyQueueEdit({action:'select',queueId:payload.queueId});
 if(msg.command==='shuffle'){shuffle=Boolean(payload.value);renderPlayer();syncNativeQueue();together?.onLocalPlaybackChanged({immediate:true});return;}
 if(msg.command==='repeat'&&['off','all','one'].includes(payload.value)){repeat=payload.value;renderPlayer();syncNativeQueue();together?.onLocalPlaybackChanged({immediate:true});return;}
}
together=createTogether({getPlayback:()=>({current,queue,queueIndex,playing,preparing,playIntent:native?nativePlayIntent:undefined,currentTime,repeat,shuffle}),platform:windows?'windows':undefined,transport:windows?window.breezeTogether?.request:null,identityReady:cloudAccount.identityReady,getUsername:()=>cloudAccount.getUsername(),saveUsername:name=>cloudAccount.saveUsername(name),nativeCall,native,television,modal,closeModal,setModalCleanup:fn=>{modalCleanup=fn;},toast,icon,esc,tr,onSharedQueueUpdate:(sharedQueue,sharedIndex)=>{recordTogetherAuthors(sharedQueue);queue=annotateTogetherQueue(normalizeQueue(sharedQueue||[]));queueIndex=Number.isInteger(sharedIndex)?sharedIndex:-1;renderQueue();},onSyncedPlaybackTarget:handleTogetherSyncedTarget,onRemotePlaybackCommand:handleTogetherRemoteCommand,onStateChange:status=>{if(!status.active||status.isHost)togetherSpeakerOnly=false;updateDesktopRoom(status);nowPlaying?.render();renderPlayer();}});
if(windows)window.breezeTogether?.onEvent(event=>{void together.handleEvent(event).catch(error=>toast(error.message,'error'));});
deviceConnect=createDeviceConnect({cloudAccount,nativeCall,native,television,getPlayback:()=>({current,track:current,queue,queueIndex,playing,loading:preparing,currentTime,duration:currentDuration,volume:Number($('volume').value),shuffle,repeat,autoplay:state.settings.autoplay,queueRevision}),onRemoteCommand:(cmd,payload)=>{
 if(cmd==='toggle')void togglePlay().then(()=>deviceConnect?.onPlaybackChange({immediate:true}));
 else if(cmd==='play'&&payload?.track){
  const list=Array.isArray(payload.queue)&&payload.queue.length?normalizeQueue(payload.queue):null;
  const idx=Number.isInteger(payload.index)?payload.index:null;
  void playTrack(queueEntry(payload.track),list,idx).then(()=>deviceConnect?.onPlaybackChange({immediate:true,forceQueue:true}));
 }
 else if(cmd==='play'&&!playing&&!preparing){const p=native?nativeCall('resume'):(desktopPlayer?desktopPlayer.resume():togglePlay());void Promise.resolve(p).then(()=>deviceConnect?.onPlaybackChange({immediate:true}));}
 else if(cmd==='resume'&&!playing&&!preparing){const p=native?nativeCall('resume'):(desktopPlayer?desktopPlayer.resume():togglePlay());void Promise.resolve(p).then(()=>deviceConnect?.onPlaybackChange({immediate:true}));}
 else if(cmd==='pause')void pauseLocalPlayback().then(()=>deviceConnect?.onPlaybackChange({immediate:true}));
 else if(cmd==='next')void nextTrack().then(()=>deviceConnect?.onPlaybackChange({immediate:true,forceQueue:true}));
 else if(cmd==='previous')void previousTrack().then(()=>deviceConnect?.onPlaybackChange({immediate:true,forceQueue:true}));
 else if(cmd==='seek'&&Number.isFinite(Number(payload?.seconds)))void seekTo(Number(payload.seconds)).then(()=>deviceConnect?.onPlaybackChange({immediate:true}));
 else if(cmd==='seekDelta'&&Number.isFinite(Number(payload?.seconds)))void seekByDelta(Number(payload.seconds)).then(()=>deviceConnect?.onPlaybackChange({immediate:true}));
 else if(cmd==='volume'&&Number.isFinite(Number(payload?.value)))void setPlayerVolume(Number(payload.value)).then(()=>deviceConnect?.onPlaybackChange({immediate:true}));
 else if(cmd==='podcastSpeed'&&Number.isFinite(Number(payload?.value)))void setPodcastSpeed(Number(payload.value));
 else if(cmd==='shuffle'){shuffle=typeof payload?.value==='boolean'?payload.value:!shuffle;renderPlayer();syncNativeQueue();deviceConnect?.onPlaybackChange({immediate:true});}
 else if(cmd==='repeat'){repeat=['off','all','one'].includes(payload?.value)?payload.value:(repeat==='off'?'all':repeat==='all'?'one':'off');renderPlayer();syncNativeQueue();deviceConnect?.onPlaybackChange({immediate:true});}
 else if(cmd==='autoplay'){
  state.settings.autoplay=typeof payload?.value==='boolean'?payload.value:!state.settings.autoplay;
  ++queueRevision;
  if(desktopPlayer&&!state.settings.autoplay){
   autoplayLookup?.controller.abort();autoplayLookup=null;
   queue=queue.filter((track,index)=>index<=queueIndex||track.queueOrigin!=='autoplay');
   refreshNextPreparation();
  }
  persistSoon({passiveCloudSync:true});syncNativeQueue();renderQueue();
  if(desktopPlayer&&state.settings.autoplay)void prepareAutoplaySuggestions();
  deviceConnect?.onPlaybackChange({immediate:true,forceQueue:true});
 }
 else if(cmd==='queueEdit'&&payload?.action)void applyQueueEdit(payload).then(()=>deviceConnect?.onPlaybackChange({immediate:true,forceQueue:true}));
},onTransferIn:async pb=>{
 const list=normalizeQueue(Array.isArray(pb.queue)&&pb.queue.length?pb.queue:(pb.track?[pb.track]:[]));
 const idx=Number.isInteger(pb.queueIndex)&&pb.queueIndex>=0&&pb.queueIndex<list.length?pb.queueIndex:0;
 const target=list[idx]||queueEntry(pb.track);
 if(!target)return;
 if(typeof pb.shuffle==='boolean')shuffle=pb.shuffle;
 if(['off','all','one'].includes(pb.repeat))repeat=pb.repeat;
 const startPos=Number(pb.currentTime)>2?Number(pb.currentTime):0;
 await playTrack(target,list,idx,null,false,startPos);
 if(pb.playing===false)await pauseLocalPlayback();
},onYield:()=>{void pauseLocalPlayback();},onRemoteDisconnected:name=>{toast(tr('{name} disconnected. Playing on this device.',{name}));renderPlayer();updateTrackIndicators();syncRemoteSession();},onProgressTick:()=>{renderProgress();syncRemoteSession();},onChange:()=>{renderPlayer();updateTrackIndicators();syncRemoteSession();// 0.6.67: an open Account → Devices list follows devices coming and going.
cloudAccount?.refreshDevicesDialog?.(JSON.stringify((deviceConnect?.getDevices()||[]).filter(d=>d.online).map(d=>[d.deviceId,d.deviceName,d.platform]).sort()));},modal,closeModal,toast,icon,esc,tr});
if(windows)window.breezeDevices?.onEvent(event=>deviceConnect?.handleRelayEvent(event));
let listeningSample={id:null,position:0,at:Date.now(),started:false},lastListeningSave=0;
function recordCurrentListening({skipped=false,completed=false}={}){
 if(!current)return;
 const now=Date.now(),same=listeningSample.id===current.id,elapsed=Math.max(0,(now-listeningSample.at)/1000),delta=same?currentTime-listeningSample.position:0;
 const seconds=delta>0&&delta<=elapsed+2?Math.min(delta,elapsed):0;
 const started=playing&&(!same||!listeningSample.started);
 const changed=recordListeningSignal(state,current,{seconds,position:currentTime,duration:currentDuration||current.duration,started,skipped,completed});
 listeningSample={id:current.id,position:currentTime,at:now,started:started||(same&&listeningSample.started)};
 if(changed&&(skipped||completed||now-lastListeningSave>60000)){lastListeningSave=now;persistSoon({passiveCloudSync:true});}
}
function updateDownloadActions(){const saved=!!current&&offline?.saved(current.id)===true;$('download-current').disabled=!current||saved;$('download-current').title=tr(saved?'Downloaded':'Download audio');const tracks=viewTracks();$('download-collection').disabled=!tracks.length||tracks.every(t=>offline?.saved(t.id));}
function updateOfflineIndicators(){document.querySelectorAll('#track-list [data-track-id]').forEach(row=>{const artist=row.querySelector('.track-artist');if(!artist)return;artist.querySelector('.offline-indicator')?.remove();if(offline.completed(row.dataset.trackId)){const badge=document.createElement('span');badge.className='offline-indicator';badge.textContent=tr('Offline');artist.append(badge);}});}
$('main-panel').addEventListener('scroll',()=>{const panel=$('main-panel');if(currentView==='search'&&!searchMoreError&&panel.scrollTop>0&&panel.scrollHeight-panel.scrollTop-panel.clientHeight<420)loadMoreResults();},{passive:true});

try{deadline=Number(sessionStorage.getItem('melo.timer'))||null;}catch{}
localizeStatic();
setModeDisplay(mode);
renderDrawer();
renderMain();renderPlayer();renderTimer();
// 0.6.68 (Gus: "make the new session after 6h … to make the player look fresh everyday"): when Breeze is opened or
// brought back and nothing has played for 6 hours, the phone or TV starts with an empty player and queue (the last
// songs stay in Recently played). Headphones, the notification and the widget never clear anything.
function nativeFreshStart(){if(!native||deviceConnect?.isControllingRemote()||together?.isActive())return Promise.resolve(false);return nativeCall('freshStart').then(r=>!!r?.cleared).catch(()=>false);}
async function initialize(){try{if(native){health=await nativeCall('health');renderDrawer();await nativeFreshStart();await ensureNativePlaybackState();await nativeCall('localPlaybackProgress').then(applyLocalProgress).catch(()=>{});$('mode-hint').textContent=tr('Standalone Android · Your space.');}else{if(!sessionToken){const session=await api('/api/session');sessionToken=session.token;}health=await api('/api/health');renderDrawer();if(!health.youtubeAvailable){$('error-banner').textContent=tr('YouTube adapter is not installed yet. Run Setup Breeze.cmd to enable search. The original demos still play offline.');$('error-banner').classList.remove('hidden');}}}catch(e){$('error-banner').textContent=tr(e.message);$('error-banner').classList.remove('hidden');}offline.refresh().catch(()=>{});discovery.refresh();}
cloudAccount.start().catch(()=>{});
initialize().then(()=>{if(health.androidUpdates)androidUpdates.start();return cloudAccount.identityReady;}).then(offerUsername).catch(()=>{});
setInterval(()=>{deadlineExpired();if((deadline||$('timer-countdown'))&&!window.__breezeTvAmbientActive)renderTimer();},500);
setInterval(()=>{recordCurrentListening();if(!document.hidden&&!television)offline.refresh().catch(()=>{});},5000);
window.addEventListener('breeze:ambient-wake',()=>{lastPlayerKey='';lastFullPlayerRender=0;renderPlayer();updateTrackIndicators();renderTimer();});
document.addEventListener('visibilitychange',()=>{if(!document.hidden){deadlineExpired();deviceConnect?.reconnectNow?.();if(native){nativeReady=false;nativeFreshStart().then(()=>ensureNativePlaybackState()).catch(()=>{});}if(native)nativeCall('health').then(r=>{health=r;if(health.exactAlarmsAllowed&&$('exact-alarm-notice'))$('exact-alarm-notice').remove();if(health.overlayAllowed&&$('lock-screen-overlay-notice'))$('lock-screen-overlay-notice').remove();}).catch(()=>{});cloudAccount?.onVisible();}});
window.addEventListener('pagehide',()=>{recordCurrentListening();persist();if(windows&&together?.getStatus().code)void window.breezeTogether.request('disconnect');});

// 0.6.59: with the keyboard open the page is shorter; the floating mini player and bottom bar sit a little lower
// then, so the search suggestions above them keep a gap. Tallest height is remembered per width (orientation).
if(androidPhone){const tallest=new Map();const fitKeyboard=()=>{const w=window.innerWidth,h=window.innerHeight,max=Math.max(tallest.get(w)||0,h);tallest.set(w,max);const typing=/^(INPUT|TEXTAREA)$/.test(document.activeElement?.tagName||'');document.documentElement.classList.toggle('keyboard-open',typing&&h<max*.8);};window.addEventListener('resize',fitKeyboard);document.addEventListener('focusin',fitKeyboard);document.addEventListener('focusout',()=>setTimeout(fitKeyboard,0));fitKeyboard();}
// 0.6.59: a pending save is written as soon as Breeze leaves the screen.
document.addEventListener('visibilitychange',()=>{if(document.visibilityState==='hidden')flushPersistSoon();});
window.addEventListener('pagehide',flushPersistSoon);
