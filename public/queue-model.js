import {safeTrack} from './domain.js';

const origins=new Set(['manual','context','autoplay']);
const validId=value=>typeof value==='string'&&/^[\w-]{1,80}$/.test(value);
const freshId=()=>globalThis.crypto?.randomUUID?.()||`q-${Date.now().toString(36)}-${Math.random().toString(36).slice(2)}`;

/** Candidate admission excludes every queued recording, including played history. */
export function uniqueAutoplaySuggestions(candidates=[],queued=[],current=null){
  const seen=new Set((Array.isArray(queued)?queued:[]).map(t=>t?.id).filter(Boolean));
  if(current?.id)seen.add(current.id);
  return (Array.isArray(candidates)?candidates:[]).filter(track=>track?.id&&!seen.has(track.id)&&seen.add(track.id));
}

/** Normalizes track kind to 'music', 'podcasts', or 'quran'. */
export function trackKind(track){
  if(track?.kind==='podcasts'||track?.source==='podcast')return 'podcasts';
  if(track?.kind==='quran')return 'quran';
  return 'music';
}

/** Manual duplicate occurrences remain independent; suggestions are a distinct section. */
export function queueSections(input=[],index=-1,current=null,{kind=null}={}){
  const filterKind=['music','podcasts','quran'].includes(kind)?kind:null;
  const tracks=Array.isArray(input)?input.filter(Boolean):[];
  const cursor=Number.isInteger(index)?Math.max(-1,Math.min(tracks.length-1,index)):-1;
  let actualCurrent=current||tracks[cursor]||null;
  let previouslyPlayed=tracks.slice(0,Math.max(0,cursor));
  const tail=tracks.slice(cursor+1);
  let selected=tail.filter(track=>track.queueOrigin!=='autoplay');
  const reserved=tracks.filter((track,i)=>i<=cursor||track.queueOrigin!=='autoplay');
  let suggestions=uniqueAutoplaySuggestions(tail.filter(track=>track.queueOrigin==='autoplay'),reserved,actualCurrent);
  const allowed=new Set(suggestions);
  let upcoming=tail.filter(track=>track.queueOrigin!=='autoplay'||allowed.has(track));
  if(filterKind){
    const matches=track=>trackKind(track)===filterKind;
    actualCurrent=actualCurrent&&matches(actualCurrent)?actualCurrent:null;
    previouslyPlayed=previouslyPlayed.filter(matches);
    selected=selected.filter(matches);
    suggestions=suggestions.filter(matches);
    upcoming=upcoming.filter(matches);
  }
  return {tracks,index:cursor,current:actualCurrent,previouslyPlayed,selected,suggestions,upcoming};
}

export function queueEntry(input,origin='manual',used=new Set()){
  const track=safeTrack(input);if(!track)return null;
  let queueId=validId(input.queueId)?input.queueId:freshId();while(used.has(queueId))queueId=freshId();used.add(queueId);
  const addedBy=typeof input.addedBy==='string'&&input.addedBy.trim()?input.addedBy.trim().slice(0,40):'';
  const addedById=typeof input.addedById==='string'&&input.addedById.trim()?input.addedById.trim().slice(0,80):'';
  // 0.6.48: which radio a suggestion came from. Dropping it made every queue sync look like a new pick,
  // so suggestions were thrown away and re-fetched on each skip.
  const autoplayChain=typeof input.autoplayChain==='string'&&/^[\w:.-]{1,200}$/.test(input.autoplayChain)?input.autoplayChain:'';
  return {...track,queueId,queueOrigin:origins.has(input.queueOrigin)?input.queueOrigin:origin,...(addedBy?{addedBy}:{}),...(addedById?{addedById}:{}),...(autoplayChain?{autoplayChain}:{})};
}
/** 0.6.50: start this exact entry now. It moves to just after the current entry and becomes current, so the
 *  current entry goes into history and every other entry keeps its relative order (A playing, B C D up next:
 *  tap D -> D plays, A is history, B C still up next). Works for upcoming and previously played entries. */
export function playEntryNow(tracks,index,queueId){
  const items=Array.isArray(tracks)?[...tracks]:[];let cursor=Number.isInteger(index)?Math.min(Math.max(index,-1),items.length-1):-1;
  const from=items.findIndex(t=>t?.queueId===queueId);if(from<0)throw new Error('This queue entry has changed. Try again.');
  if(from===cursor)return {tracks:items,index:cursor};
  const [entry]=items.splice(from,1);if(from<cursor)cursor--;items.splice(cursor+1,0,entry);return {tracks:items,index:cursor+1};
}
export function normalizeQueue(items,origin='context'){
  const used=new Set();return (Array.isArray(items)?items:[]).slice(0,1000).map(item=>queueEntry(item,origin,used)).filter(Boolean);
}
export function editQueue(tracks,index,edit){
  const items=normalizeQueue(tracks),cursor=Number.isInteger(index)?Math.min(Math.max(index,-1),items.length-1):-1;
  if(!edit||typeof edit.action!=='string')throw new Error('Choose a queue action.');
  const upcoming=()=>items.slice(cursor+1),find=id=>items.findIndex(t=>t.queueId===id);
  if(edit.action==='enqueue'||edit.action==='playNext'){
    const used=new Set(items.map(t=>t.queueId));const added=(edit.tracks||[]).map(t=>queueEntry({...t,queueOrigin:'manual'},'manual',used)).filter(Boolean);
    if(items.length+added.length>1000)throw new Error('The queue is full. Remove a few items first.');
    const auto=items.findIndex((t,i)=>i>cursor&&t.queueOrigin==='autoplay');const at=edit.action==='playNext'?cursor+1:auto<0?items.length:auto;
    items.splice(at,0,...added);return {tracks:items,index:cursor};
  }
  if(edit.action==='clear')return {tracks:items.slice(0,cursor+1),index:cursor};
  if(edit.action==='clearPlayed'){if(cursor<=0)return {tracks:items,index:cursor};return {tracks:items.slice(cursor),index:0};}
  const from=find(edit.queueId);if(from<0)throw new Error('This queue entry has changed. Try again.');
  if(edit.action==='select')return playEntryNow(items,cursor,edit.queueId);
  if(edit.action==='removePlayed'){if(from>=cursor)throw new Error('Only previously played tracks can be removed here.');items.splice(from,1);return {tracks:items,index:cursor-1};}
  if(from<=cursor)throw new Error('Only upcoming tracks can be moved or removed.');
  if(edit.action==='remove'){items.splice(from,1);return {tracks:items,index:cursor};}
  if(edit.action==='promote'){
    // 0.6.65: a suggestion joins Up next in place. It keeps its queue ID and the radio it came from, so the other
    // suggestions stay as they are and the listener can keep picking from them.
    if(items[from].queueOrigin!=='autoplay')throw new Error('That suggestion is no longer available.');
    const [item]=items.splice(from,1);const auto=items.findIndex((t,i)=>i>cursor&&t.queueOrigin==='autoplay');
    items.splice(auto<0?items.length:auto,0,{...item,queueOrigin:'manual'});return {tracks:items,index:cursor};
  }
  if(edit.action==='move'){
    if(edit.beforeId===edit.queueId)return {tracks:items,index:cursor};
    let target=edit.beforeId?find(edit.beforeId):items.length;
    if(target<0||target<=cursor)throw new Error('Choose an upcoming position in the queue.');
    const sourceAuto=items[from].queueOrigin==='autoplay';
    const firstAuto=items.findIndex((t,i)=>i>cursor&&t.queueOrigin==='autoplay');
    if(target<items.length&&sourceAuto!==(items[target].queueOrigin==='autoplay')&&!(!sourceAuto&&target===firstAuto))throw new Error('Move tracks within their queue section.');
    if(!sourceAuto&&target===items.length&&upcoming().some(t=>t.queueOrigin==='autoplay'))target=items.findIndex((t,i)=>i>cursor&&t.queueOrigin==='autoplay');
    const [item]=items.splice(from,1);if(target>from)target--;items.splice(target,0,item);return {tracks:items,index:cursor};
  }
  throw new Error('This queue action is not available.');
}
