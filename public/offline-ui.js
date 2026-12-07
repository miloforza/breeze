import {t as tr, countLabel} from './i18n.js';
import {QUALITIES, formatTime} from './domain.js';
import {bindSwipeRemove,swipeRemoveRow} from './queue-gestures.js';

const size = bytes => { const n=Number(bytes)||0; return n>=1073741824?`${(n/1073741824).toFixed(1)} GB`:n>=1048576?`${(n/1048576).toFixed(1)} MB`:`${Math.round(n/1024)} KB`; };

/** Downloads belong to the device playing audio. No media enters cloud backups. */
export function createOffline({element,call,getMode,windows=false,play,enqueue,remember,toast,modal,closeModal,icon,art,esc,native,swipeRemove=false,getActiveTrackId=()=>null,onChange=()=>{}}) {
  let snapshot={items:[],settings:{wifiOnly:true,cacheEnabled:true,preparationEnabled:!!native,cacheLimitMb:512,downloadQuality:'high'}},tab='saved',query='',busy=false,visible=false;
  const run=fn=>async e=>{try{await fn(e);}catch(error){toast(error.message||tr('The download could not be updated.'),'error');}};
  const title=windows?'Manage downloads':'Downloads';
  const intro=windows?'Manage transfers and storage. Play saved audio from Library → Downloads.':'Manage transfers and storage. Listen from Library → Available offline.';
  element.innerHTML=`<div class="offline-heading"><div><h1 data-i18n="${esc(title)}">${tr(title)}</h1><p class="subtle" data-i18n="${esc(intro)}">${tr(intro)}</p></div><button class="button secondary" data-offline-settings>${icon('settings')}<span data-i18n="Storage &amp; downloads">Storage &amp; downloads</span></button></div><div class="offline-toolbar"><div class="offline-tabs"><button data-offline-tab="saved" class="active" data-i18n="Saved downloads">Saved downloads</button><button data-offline-tab="cache" data-i18n="Recent cache">Recent cache</button></div><label class="offline-search">${icon('search')}<input type="search" placeholder="Search offline audio…" data-i18n-placeholder="Search offline audio…" aria-label="Search downloaded audio" data-i18n-aria-label="Search downloaded audio"></label></div><p class="form-hint" data-offline-summary role="status"></p><div data-offline-list></div>`;
  element.querySelector('input').oninput=e=>{query=e.target.value;renderList();};
  element.querySelector('[data-offline-settings]').onclick=()=>settings();
  element.querySelectorAll('[data-offline-tab]').forEach(button=>button.onclick=()=>{tab=button.dataset.offlineTab;element.querySelectorAll('[data-offline-tab]').forEach(b=>b.classList.toggle('active',b===button));renderList();});
  function completed(id){return snapshot.items.some(item=>item.id===id&&item.status==='complete');}
  function saved(id){return snapshot.items.some(item=>item.id===id&&item.saved===true&&item.status==='complete');}
  function tracks(){return snapshot.items.filter(item=>item.saved&&item.status==='complete'&&item.track?.kind===getMode()).map(item=>item.track);}
  function update(value){if(!value||!Array.isArray(value.items))return;snapshot={...snapshot,...value,settings:{...snapshot.settings,...value.settings}};remember(snapshot.items.map(i=>i.track).filter(Boolean));if(visible)renderList();onChange(snapshot);}
  async function refresh(){if(busy)return;busy=true;try{update(await call({action:'list'}));}finally{busy=false;}}
  const list=element.querySelector('[data-offline-list]');
  if(swipeRemove)bindSwipeRemove(list,id=>run(()=>remove(id))());
  function renderList(){
    const filtered=snapshot.items.filter(item=>!!item.saved===(tab==='saved')&&item.track?.kind===getMode()&&(`${item.track.title} ${item.track.artist}`).toLowerCase().includes(query.toLowerCase()));
    const bytes=snapshot.items.reduce((n,item)=>n+(Number(item.bytes)||0),0),ready=snapshot.items.filter(i=>i.saved&&i.status==='complete').length;
    element.querySelector('[data-offline-summary]').textContent=[countLabel(ready,'{count} saved download','{count} saved downloads'),tr('{stored} stored',{stored:size(bytes)}),tr(getMode()==='quran'?'Quran':getMode()==='podcasts'?'Podcasts':'Music'),...(tab==='cache'?[tr('Cache can be cleared automatically; save an item to keep it.')]:[])].join(' · ');
    list.innerHTML=filtered.length?filtered.map(item=>{
      const t=item.track,complete=item.status==='complete',percentage=item.totalBytes?Math.min(100,Math.round(item.bytes/item.totalBytes*100)):null;
      const cap=QUALITIES[item.quality]?.cap,estimated=!item.totalBytes&&!complete&&Number.isFinite(cap)&&t.duration?` · ${tr('estimated {size}',{size:size(t.duration*cap*125)})}`:'';
      const status=complete?tr('Available offline'):item.status==='downloading'?`${tr('Downloading')}${percentage===null?'':` · ${percentage}%`}`:item.status==='queued'?tr('Waiting to download'):item.status==='paused'?tr('Paused'):item.status==='error'?tr(item.error||'Download failed'):tr('Preparing…');
      const markup=`<article class="offline-item" data-offline-id="${esc(item.id)}"><div class="offline-cover-visual">${art(t)}</div><div class="offline-copy"><strong>${esc(t.title)}</strong><small>${esc(t.artist)}${t.duration?' · '+formatTime(t.duration):''}</small><span class="offline-state ${complete?'complete':''}">${esc(status)} · ${size(item.bytes)}${item.totalBytes>item.bytes?' / '+size(item.totalBytes):estimated}${item.qualityLabel?' · '+esc(item.qualityLabel):''}</span>${item.status==='downloading'?`<progress ${percentage===null?'':`value="${percentage}" max="100"`} aria-label="${tr("Download progress")}"></progress>`:''}</div><div class="offline-actions">${!item.saved&&complete?`<button class="button secondary" data-offline-action="add">${tr("Keep")}</button>`:''}${['queued','downloading'].includes(item.status)?`<button class="icon-button" data-offline-action="pause" aria-label="${tr("Pause download")}">${icon('pause')}</button>`:item.status==='paused'||item.status==='error'?`<button class="button secondary" data-offline-action="resume">${tr(item.status==='error'?'Retry':'Resume')}</button>`:''}<button class="icon-button" data-offline-action="remove" aria-label="${esc(tr('Remove {title} from this device',{title:t.title}))}">${icon('trash')}</button></div></article>`;
      return swipeRemove ? swipeRemoveRow(markup,esc(item.id),esc(tr('Remove {title} from this device',{title:t.title})),icon('trash')) : markup;
    }).join(''):`<div class="empty-state">${icon('import')}<h3>${query?tr('No matching downloads.'):tab==='saved'?tr('Take your favorites with you.'):tr('Recent listening will appear here.')}</h3><p>${query?tr('Try a different title or artist.'):tab==='saved'?'Open a track’s options and choose Download audio, or download a whole collection.':tr('When enabled, the recent cache saves audio in the background within your storage limit. Only completed items can play offline.')}</p></div>`;
    list.querySelectorAll('[data-offline-action]').forEach(button=>button.onclick=run(async()=>{const item=snapshot.items.find(i=>i.id===button.closest('[data-offline-id]').dataset.offlineId);if(!item)return;button.disabled=true;try{if(button.dataset.offlineAction==='remove')await remove(item.id);else update(await call({action:button.dataset.offlineAction,id:item.id,track:item.track,quality:item.quality}));}finally{if(button.isConnected)button.disabled=false;}}));
  }
  async function remove(trackOrId){
    const id=typeof trackOrId==='string'?trackOrId:trackOrId?.id;
    if(!id)throw new Error(tr('Choose a downloaded song to remove.'));
    if(completed(id)&&getActiveTrackId()===id)throw new Error(tr('Change tracks before removing this download.'));
    update(await call({action:'remove',id}));
    toast(tr('Download removed.'));
    return snapshot;
  }
  async function add(tracksToAdd){
    const unique=[...new Map(tracksToAdd.filter(t=>['youtube','podcast'].includes(t?.source)).map(t=>[t.id,t])).values()];
    if(!unique.length){toast(tr('These original demos are already available offline.'));return;}
    let count=0;
    for(const track of unique){if(saved(track.id)||snapshot.items.some(i=>i.id===track.id&&i.saved&&['queued','downloading'].includes(i.status)))continue;update(await call({action:'add',track,quality:snapshot.settings.downloadQuality||'high'}));count++;}
    if(!count){toast(unique.every(t=>saved(t.id))?tr('Already downloaded.'):tr('Already in downloads.'));return;}
    const message=count===1?tr('Audio added to downloads.'):tr('{count} items added to downloads.',{count});
    toast(snapshot.settings.wifiOnly&&native?message+' '+tr('Waiting for Wi-Fi if needed.'):message);
  }
  function settings(){
    const s=snapshot.settings;
    modal(tr('Downloads & storage'),`<p class="form-hint">${tr("Audio is stored on this device. Your saved downloads are protected from automatic cache cleanup.")}</p><label class="field">${tr("Download quality")}<select id="offline-quality">${Object.entries(QUALITIES).map(([k,v])=>`<option value="${k}" ${s.downloadQuality===k?'selected':''}>${tr(v.name)} · ${k==='ultra'?tr('best available'):tr('up to {rate} kbps when available',{rate:v.cap})}</option>`).join('')}</select></label><p class="form-hint">${tr("Separate from streaming quality. Existing downloads keep their current quality; remove and download again to change it. The source determines available formats.")}</p><label class="setting-row"><span><strong>${tr("Allow downloads on mobile data")}</strong><small>${native?tr('Wi-Fi is always allowed. Also allows saved downloads, recent cache and preparation on mobile data.'):tr('On Windows, downloads use your current connection.')}</small></span><input class="switch" id="offline-mobile" type="checkbox" ${!s.wifiOnly?'checked':''} ${native?'':'disabled'}></label><label class="setting-row"><span><strong>${tr("Cache recent listening")}</strong><small>${tr("Saves audio in the background for faster replay. This uses data and storage.")}</small></span><input class="switch" id="offline-cache" type="checkbox" ${s.cacheEnabled?'checked':''}></label><label class="setting-row"><span><strong>${tr("Prepare the next track")}</strong><small>${native?tr('Prepares a small amount of upcoming audio using your Wi-Fi and cache preferences.'):tr('Uses this connection for a small audio head start. Turn off when limiting data; search previews still prepare metadata only.')}</small></span><input class="switch" id="offline-prepare" type="checkbox" ${s.preparationEnabled?'checked':''}></label><label class="field">${tr("Recent cache limit")}<select id="offline-limit">${[128,256,512,1024,2048].map(n=>`<option value="${n}" ${Number(s.cacheLimitMb)===n?'selected':''}>${n>=1024?n/1024+' GB':n+' MB'}</option>`).join('')}</select></label><div class="offline-storage-detail">${tr("Saved audio:")} ${size(snapshot.items.filter(i=>i.saved).reduce((n,i)=>n+(Number(i.bytes)||0),0))}<br>${tr("Recent cache:")} ${size(snapshot.items.filter(i=>!i.saved).reduce((n,i)=>n+(Number(i.bytes)||0),0))}</div><p class="form-hint">${tr("Partially downloaded items need to finish before they are available offline. New searches and refreshing suggestions require internet.")}</p><div class="modal-footer"><button class="button ghost" id="offline-clear">${tr("Clear recent cache")}</button><button class="button primary" id="offline-save">${tr("Save settings")}</button></div>`);
    document.getElementById('offline-mobile').onchange=run(async event=>{
      const toggle=event.target,save=document.getElementById('offline-save');
      toggle.disabled=true;save.disabled=true;
      try{update(await call({action:'configure',settings:{wifiOnly:!toggle.checked}}));}
      catch(error){toggle.checked=!snapshot.settings.wifiOnly;throw error;}
      finally{toggle.disabled=false;save.disabled=false;}
    });
    document.getElementById('offline-save').onclick=run(async()=>{const button=document.getElementById('offline-save');button.disabled=true;try{update(await call({action:'configure',settings:{downloadQuality:document.getElementById('offline-quality').value,wifiOnly:!document.getElementById('offline-mobile').checked,cacheEnabled:document.getElementById('offline-cache').checked,preparationEnabled:document.getElementById('offline-prepare').checked,cacheLimitMb:Number(document.getElementById('offline-limit').value)}}));closeModal();toast(tr('Download settings saved.'));}catch(error){button.disabled=false;throw error;}});
    document.getElementById('offline-clear').onclick=run(async()=>{update(await call({action:'clearCache'}));closeModal();toast(tr('Recent cache cleared. Your saved downloads are kept.'));});
  }
  return {update,refresh,add,remove,settings,completed,saved,tracks,get snapshot(){return snapshot;},render(){visible=true;renderList();refresh().catch(e=>toast(e.message,'error'));},hide(){visible=false;}};
}
