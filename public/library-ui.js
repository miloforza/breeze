import {t as tr, countLabel} from './i18n.js';
import {librarySnapshot} from './library-model.js';
import {bindTrackGestures} from './track-gestures.js';
import {bindSwipeRemove,swipeRemoveRow} from './queue-gestures.js';

/** Collections and listening live here; download transfers have their own screen. */
export function createLibrary({element,getState,getMode,getOffline,showView,createPlaylist,playlistMenu,removePlaylist,play,enqueue,menu,icon,art,esc}){
 let query='',results=[];
 element.innerHTML=`<header class="collection-heading"><h1 data-i18n="Your library">Your library</h1><button class="icon-button" data-library-create aria-label="Create playlist" data-i18n-aria-label="Create playlist" title="Create playlist" data-i18n-title="Create playlist">${icon('plus')}</button></header><label class="library-search">${icon('search')}<input type="search" placeholder="Find in your library" data-i18n-placeholder="Find in your library" aria-label="Search your library" data-i18n-aria-label="Search your library"></label><div data-library-content></div>`;
 element.querySelector('input').oninput=e=>{query=e.target.value;renderContent();};
 element.querySelector('[data-library-create]').onclick=()=>createPlaylist();
 const content=element.querySelector('[data-library-content]');
 if(removePlaylist)bindSwipeRemove(content,removePlaylist);
 content.addEventListener('click',e=>{const view=e.target.closest('[data-library-view]');if(view&&!view.hasAttribute('data-library-playlist'))showView(view.dataset.libraryView);const option=e.target.closest('[data-library-menu]');if(option)menu(results[Number(option.dataset.libraryMenu)]);});
 bindTrackGestures(content,{play:i=>play(results[i]),enqueue:i=>enqueue([results[i]]),ignoreSelector:'[data-library-menu]'});
 if(playlistMenu)bindTrackGestures(content,{
  rowSelector:'[data-library-playlist]',
  indexFor:row=>row.dataset.libraryView,
  queueSelector:null,
  play:showView,
  hold:playlistMenu
 });
 function renderContent(){
  const state=getState(),mode=getMode(),view=librarySnapshot(state,mode),offline=getOffline(),q=query.trim().toLocaleLowerCase();
  const row=(id,title,subtitle,symbol,playlist=false)=>{
   const markup=`<button class="library-collection" data-library-view="${esc(id)}" ${playlist&&playlistMenu?'data-library-playlist':''}><span class="library-art art-${id==='liked'?1:id==='offline'?2:0}">${icon(symbol)}</span><span><strong>${esc(title)}</strong><small>${esc(subtitle)}</small></span></button>`;
   return playlist&&removePlaylist ? swipeRemoveRow(markup,esc(id),esc(tr('Delete playlist')),icon('trash')) : markup;
  };
  if(q){
   const tracks=[...view.favorites,...view.playlists.flatMap(p=>p.visibleTracks),...offline,...view.recent],seen=new Set();
   results=tracks.filter(t=>(t.title+' '+t.artist).toLocaleLowerCase().includes(q)&&!seen.has(t.id)&&seen.add(t.id));
   content.innerHTML=results.map((t,i)=>`<article class="library-result" data-track="${i}"><span class="track-art-actions">${art(t)}<button class="track-art-queue" data-enqueue="${i}" aria-label="${esc(tr('Add {title} to queue',{title:t.title}))}" title="${tr("Add to queue")}">${icon('plus')}</button></span><button class="library-result-title"><strong>${esc(t.title)}</strong><small>${esc(t.artist)}</small></button><button class="icon-button" data-library-menu="${i}" aria-label="${esc(tr('Options for {title}',{title:t.title}))}">${icon('more')}</button></article>`).join('')||`<p class="library-empty">${tr("No matching saved items.")}</p>`;
   return;
  }
  results=[];
  content.innerHTML=row('liked',mode==='music'?tr('Liked songs'):mode==='podcasts'?tr('Liked episodes'):tr('Liked recitations'),countLabel(view.favorites.length,'{count} item','{count} items'),'heart')+`<h2>${tr("Your playlists")}</h2>`+view.playlists.map(p=>row(p.id,p.name,`${countLabel(p.visibleTracks.length,'{count} item','{count} items')}${p.mixed?' · '+tr('This category'):''}`,mode==='podcasts'?'mic':mode==='quran'?'moon':'music',true)).join('')+(view.playlists.length?'':`<p class="library-empty">${tr("Create your first playlist with +.")}</p>`)+`<h2>${tr("On this device")}</h2>`+row('offline',globalThis.MeloNative?tr('Downloaded songs'):tr('Available offline'),countLabel(offline.length,'{count} item','{count} items'),'import')+(globalThis.MeloNative?row('downloads',tr('Manage downloads'),tr('Transfers and storage'),'settings'):'')+row('recent',tr('Recently played'),countLabel(view.recent.length,'{count} item','{count} items'),'clock')+(mode==='podcasts'?row('podcasts',tr('Followed shows'),countLabel((state.subscriptions||[]).length,'{count} show','{count} shows'),'mic'):'');
 }
 return {render(){renderContent();},clearSearch(){query='';element.querySelector('input').value='';renderContent();}};
}
