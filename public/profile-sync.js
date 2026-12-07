import {validateState,safeTrack,MUSIC_GENRES,PODCAST_TOPICS,RECITERS} from './domain.js';
import {safeSubscription,FEED_ID} from './media-model.js';

export const PROFILE_CAPABILITIES={profile:1,mediaSchema:2};
export const PROFILE_LIMITS={bytes:4_000_000,records:40000,clock:1_000_000_000_000};
const forbidden=new Set(['__proto__','prototype','constructor']);
const deviceId=value=>typeof value==='string'&&/^[\w-]{1,80}$/.test(value)&&!forbidden.has(value);
const entryId=value=>typeof value==='string'&&value.length>0&&value.length<=100&&!/[\x00-\x1f]/.test(value)&&!forbidden.has(value);
const clone=value=>JSON.parse(JSON.stringify(value));
const same=(a,b)=>JSON.stringify(a)===JSON.stringify(b);
const finite=(value,max=1e8)=>typeof value==='number'&&Number.isFinite(value)&&value>=0&&value<=max;
const key=(...parts)=>parts.map(encodeURIComponent).join('/');
const parts=value=>value.split('/').map(decodeURIComponent);
const compare=(a,b)=>a[0]-b[0]||(a[1]<b[1]?-1:a[1]>b[1]?1:0);
const live=record=>record&&!record.deleted;
const emptyState=()=>({version:1,playlists:[],reactions:{},knownTracks:[],history:[],settings:{},listeningStats:{},resume:{}});
const prefFields={music:['genres','artists'],podcasts:['topics','shows'],quran:['reciters','surahs']};
const counters=['seconds','plays','skips','completions'];
function track(value){const t=safeTrack(value);return t?{id:t.id,title:t.title,artist:t.artist,duration:Math.min(1e8,t.duration),thumbnail:t.thumbnail,url:t.url,source:t.source,kind:t.kind,...(t.catalog?{catalog:t.catalog}:{}),...(t.podcast?{podcast:t.podcast,mediaUrl:t.mediaUrl}:{})}:null;}
function cleanValue(path,value){
 const [type,a,b,c]=path;
 if(type==='track'&&path.length===2){const t=track(value);if(t&&t.id===a)return t;}
 if(type==='subscription'&&path.length===2){const feed=safeSubscription(value);if(feed&&feed.id===a)return feed;}
 if(type==='reaction'&&path.length===2&&['like','dislike'].includes(value))return value;
 if(type==='playlist'&&path.length===3){if(b==='exists'&&value===true)return true;if(['name','description'].includes(b)&&typeof value==='string'&&value.length<=(b==='name'?100:300))return value;if(b==='color'&&finite(value,1e6))return value;if(b==='rank'&&finite(value,10000))return value;}
 if(['member','order'].includes(type)&&path.length===3){if(type==='member'&&value===true)return true;if(type==='order'&&finite(value,10000))return value;}
 if(type==='preference'&&path.length===4&&prefFields[a]?.includes(b)&&value===true){if(b==='genres'&&!MUSIC_GENRES.some(v=>v[0]===c)||b==='topics'&&!PODCAST_TOPICS.some(v=>v[0]===c)||b==='reciters'&&!RECITERS.some(v=>v.id===c)||b==='surahs'&&(!/^\d+$/.test(c)||Number(c)<1||Number(c)>114))throw new Error('Invalid shared interest.');return true;}
 if(type==='setting'&&path.length===2){if(['personalization','autoplay','allowRepeats'].includes(a)&&typeof value==='boolean')return value;if(a==='discovery'&&['familiar','balanced','discover'].includes(value))return value;if(a==='quranReciter'&&typeof value==='string'&&(value===''||RECITERS.some(r=>r.id===value)))return value;}
 if(type==='history'&&path.length===2&&value===true)return true;
 if(type==='completed'&&path.length===2&&finite(value,1e15))return value;
 if(type==='statsReset'&&path.length===2&&value===true)return true;
 if(type==='stats'&&path.length===3&&deviceId(b)&&value&&typeof value==='object'&&!Array.isArray(value)&&counters.every(field=>finite(value[field],field==='seconds'?1e8:1e6))&&finite(value.lastPlayed,1e15)&&['music','podcasts','quran'].includes(value.kind))return Object.fromEntries([...counters,'lastPlayed','kind'].map(field=>[field,value[field]]));
 if(type==='resume'&&path.length===2&&value&&typeof value==='object'&&finite(value.position)&&finite(value.duration)&&finite(value.updatedAt,1e15))return {position:value.duration?Math.min(value.position,value.duration):value.position,duration:value.duration,updatedAt:value.updatedAt};
 throw new Error('Unsupported shared-profile value.');
}
function validPath(path){
 if(!path.every(entryId))return false;
 const [type,a,b]=path;
 return ['track','reaction','history','statsReset','resume','completed'].includes(type)&&path.length===2
  ||type==='subscription'&&path.length===2&&FEED_ID.test(a)
  ||type==='playlist'&&path.length===3&&['exists','name','description','color','rank'].includes(b)
  ||['member','order','stats'].includes(type)&&path.length===3
  ||type==='preference'&&path.length===4&&prefFields[a]?.includes(b)
  ||type==='setting'&&path.length===2&&['personalization','autoplay','quranReciter','discovery','allowRepeats'].includes(a);
}
export function createProfile(){return {version:1,clock:0,records:{}};}
export function validateProfileDocument(input){
 if(!input||input.version!==1||!input.records||typeof input.records!=='object'||Array.isArray(input.records))throw new Error('This is not a supported Breeze shared profile.');
 const encoded=JSON.stringify(input);if(new TextEncoder().encode(encoded).byteLength>PROFILE_LIMITS.bytes)throw new Error('This shared profile is too large to sync.');
 const entries=Object.entries(input.records);if(entries.length>PROFILE_LIMITS.records)throw new Error('This shared profile contains too many changes.');
 const result=createProfile();
 for(const [name,raw] of entries.sort(([a],[b])=>a<b?-1:a>b?1:0)){
  let path;try{path=parts(name);}catch{throw new Error('Invalid shared-profile key.');}
  if(name!==key(...path)||!validPath(path)||!raw||typeof raw!=='object'||Array.isArray(raw)||!Array.isArray(raw.clock)||raw.clock.length!==2||!Number.isSafeInteger(raw.clock[0])||raw.clock[0]<1||raw.clock[0]>PROFILE_LIMITS.clock||!deviceId(raw.clock[1]))throw new Error('Invalid shared-profile change.');
  const value=raw.deleted===true?null:cleanValue(path,raw.value);
  result.records[name]={clock:[...raw.clock],value,...(raw.deleted===true?{deleted:true}:{})};result.clock=Math.max(result.clock,raw.clock[0]);
 }
 return result;
}
export function mergeProfiles(left,right){
 const a=validateProfileDocument(left),b=validateProfileDocument(right),records={...a.records};
 for(const [name,incoming] of Object.entries(b.records)){const old=records[name],order=old?compare(incoming.clock,old.clock):1;if(order>0||order===0&&JSON.stringify(incoming)>JSON.stringify(old))records[name]=incoming;}
 return validateProfileDocument({version:1,records});
}

/** Capture differences from the last locally applied state, never from a stale remote copy. */
export function captureProfile(document,previousState,nextState,actor){
 if(!deviceId(actor))throw new Error('A stable device ID is required for profile sync.');
 const result=validateProfileDocument(document),before=validateState(previousState||emptyState()),after=validateState(nextState);
 const put=(name,value,deleted=false)=>{if(result.clock>=PROFILE_LIMITS.clock)throw new Error('The profile change counter is exhausted.');result.records[name]={clock:[++result.clock,actor],value:deleted?null:value,...(deleted?{deleted:true}:{})};};
 const changedMap=(old,next,fn)=>{for(const id of new Set([...Object.keys(old),...Object.keys(next)]))if(!same(old[id],next[id]))fn(id,next[id],old[id]);};
 const oldTracks=new Map([...before.knownTracks,...before.history,...before.playlists.flatMap(p=>p.tracks)].map(t=>[t.id,track(t)]));
 const newTracks=new Map([...after.knownTracks,...after.history,...after.playlists.flatMap(p=>p.tracks)].map(t=>[t.id,track(t)]));
 for(const [id,t] of newTracks)if(!same(oldTracks.get(id),t)||!result.records[key('track',id)])put(key('track',id),t);
 changedMap(before.reactions,after.reactions,(id,value)=>put(key('reaction',id),value,!value));
 changedMap(Object.fromEntries(before.subscriptions.map(f=>[f.id,f])),Object.fromEntries(after.subscriptions.map(f=>[f.id,f])),(id,value)=>put(key('subscription',id),value,!value));
 const oldPlaylists=Object.fromEntries(before.playlists.map(p=>[p.id,p])),newPlaylists=Object.fromEntries(after.playlists.map(p=>[p.id,p]));
 for(const id of new Set([...Object.keys(oldPlaylists),...Object.keys(newPlaylists)])){
  const old=oldPlaylists[id],next=newPlaylists[id];if(!next){put(key('playlist',id,'exists'),null,true);continue;}
  if(!old)put(key('playlist',id,'exists'),true);
  for(const field of ['name','description','color'])if(!old||!same(old[field],next[field]))put(key('playlist',id,field),next[field]);
  const oldRank=before.playlists.findIndex(p=>p.id===id),rank=after.playlists.findIndex(p=>p.id===id);if(oldRank!==rank)put(key('playlist',id,'rank'),rank);
  const oldIds=new Map((old?.tracks||[]).map((t,i)=>[t.id,i])),newIds=new Map(next.tracks.map((t,i)=>[t.id,i]));
  for(const trackId of new Set([...oldIds.keys(),...newIds.keys()])){
   if(!newIds.has(trackId))put(key('member',id,trackId),null,true);
   else{if(!oldIds.has(trackId))put(key('member',id,trackId),true);if(oldIds.get(trackId)!==newIds.get(trackId))put(key('order',id,trackId),newIds.get(trackId));}
  }
 }
 for(const [category,fields] of Object.entries(prefFields))for(const field of fields){
  const old=new Set(before.preferences[category][field].map(String)),next=new Set(after.preferences[category][field].map(String));
  for(const value of new Set([...old,...next]))if(old.has(value)!==next.has(value))put(key('preference',category,field,value),true,!next.has(value));
 }
 for(const field of ['personalization','autoplay','discovery','allowRepeats'])if(!previousState||before.settings[field]!==after.settings[field])put(key('setting',field),after.settings[field]);
 if(!previousState||before.preferences.quran.reciter!==after.preferences.quran.reciter)put(key('setting','quranReciter'),after.preferences.quran.reciter);
 const oldHistory=new Set(before.history.map(t=>t.id)),nextHistory=new Set(after.history.map(t=>t.id));
 for(const id of oldHistory)if(!nextHistory.has(id))put(key('history',id),null,true);
 for(const t of [...after.history].reverse())if(!oldHistory.has(t.id)||t.id===after.history[0]?.id&&t.id!==before.history[0]?.id)put(key('history',t.id),true);
 changedMap(before.resume,after.resume,(id,value)=>put(key('resume',id),value,!value));
 changedMap(before.completedEpisodes,after.completedEpisodes,(id,value)=>put(key('completed',id),value,value===undefined));
 changedMap(before.listeningStats,after.listeningStats,(id,value,old)=>{
  const reset=!value||old&&counters.some(field=>value[field]<old[field]);
  if(reset)put(key('statsReset',id),true);
  if(!value)return;
  const resetRecord=result.records[key('statsReset',id)],component=result.records[key('stats',id,actor)];
  const baseline=live(component)&&(!resetRecord||compare(component.clock,resetRecord.clock)>0)?component.value:null;
  const totals=Object.fromEntries(counters.map(field=>[field,Math.min(field==='seconds'?1e8:1e6,(baseline?.[field]||0)+Math.max(0,value[field]-(reset?0:old?.[field]||0)))]));
  put(key('stats',id,actor),{...totals,lastPlayed:value.lastPlayed,kind:value.kind});
 });
 return validateProfileDocument(result);
}

export function applyProfile(document,currentState){
 const doc=validateProfileDocument(document),base=validateState(currentState);if(!Object.keys(doc.records).length)return base;
 const lookup=(...path)=>doc.records[key(...path)],value=(fallback,...path)=>live(lookup(...path))?lookup(...path).value:fallback;
 const rows=Object.entries(doc.records).map(([name,record])=>({path:parts(name),record})),membersByPlaylist=new Map(),componentsByTrack=new Map();
 for(const {path:p,record} of rows){if(p[0]==='member'){const list=membersByPlaylist.get(p[1])||[];list.push(p[2]);membersByPlaylist.set(p[1],list);}if(p[0]==='stats'){const list=componentsByTrack.get(p[1])||[];list.push(record);componentsByTrack.set(p[1],list);}}
 const metadata=new Map([...base.knownTracks,...base.history,...base.playlists.flatMap(p=>p.tracks)].map(t=>[t.id,t]));
 for(const {path:p,record} of rows)if(p[0]==='track'&&live(record))metadata.set(p[1],record.value);
 const playlistIds=new Set(base.playlists.map(p=>p.id));for(const {path:p} of rows)if(p[0]==='playlist')playlistIds.add(p[1]);
 const playlists=[];
 for(const id of playlistIds){const old=base.playlists.find(p=>p.id===id),exists=lookup('playlist',id,'exists');if(exists?.deleted||!old&&!live(exists))continue;
  const members=new Set([...(old?.tracks.map(t=>t.id)||[]),...(membersByPlaylist.get(id)||[])]);
  const ordered=[...members].filter(trackId=>!lookup('member',id,trackId)?.deleted&&metadata.has(trackId)).sort((a,b)=>value(old?.tracks.findIndex(t=>t.id===a)??1e6,'order',id,a)-value(old?.tracks.findIndex(t=>t.id===b)??1e6,'order',id,b)||(a<b?-1:1));
  playlists.push({id,name:value(old?.name||'Shared playlist','playlist',id,'name'),description:value(old?.description||'','playlist',id,'description'),color:value(old?.color||0,'playlist',id,'color'),tracks:ordered.map(trackId=>metadata.get(trackId))});
 }
 playlists.sort((a,b)=>value(base.playlists.findIndex(p=>p.id===a.id),'playlist',a.id,'rank')-value(base.playlists.findIndex(p=>p.id===b.id),'playlist',b.id,'rank')||(a.id<b.id?-1:1));
 const reactions={...base.reactions},resume={...base.resume},completedEpisodes={...base.completedEpisodes},history=new Set(base.history.map(t=>t.id)),stats={...base.listeningStats},preferences=clone(base.preferences),subscriptions=new Map(base.subscriptions.map(f=>[f.id,f]));
 const statsIds=new Set();
 for(const {path:[type,a,b,c],record} of rows){
  if(type==='reaction'){if(record.deleted)delete reactions[a];else reactions[a]=record.value;}
  if(type==='subscription'){if(record.deleted)subscriptions.delete(a);else subscriptions.set(a,record.value);}
  if(type==='resume'){if(record.deleted)delete resume[a];else resume[a]=record.value;}
  if(type==='completed'){if(record.deleted)delete completedEpisodes[a];else completedEpisodes[a]=record.value;}
  if(type==='history'){if(record.deleted)history.delete(a);else history.add(a);}
  if(type==='preference'){const values=new Set(preferences[a][b].map(String));if(record.deleted)values.delete(c);else values.add(c);preferences[a][b]=[...values].sort().map(v=>b==='surahs'?Number(v):v);}
  if(type==='stats'||type==='statsReset')statsIds.add(a);
 }
 for(const id of statsIds){
  const reset=lookup('statsReset',id),components=(componentsByTrack.get(id)||[]).filter(record=>live(record)&&(!reset||compare(record.clock,reset.clock)>0));
  if(!components.length){delete stats[id];continue;}
  components.sort((a,b)=>compare(b.clock,a.clock));const total={seconds:0,plays:0,skips:0,completions:0,lastPlayed:0,kind:components[0].value.kind};
  for(const component of components){for(const field of counters)total[field]=Math.min(field==='seconds'?1e8:1e6,total[field]+component.value[field]);total.lastPlayed=Math.max(total.lastPlayed,component.value.lastPlayed);}
  stats[id]=total;
 }
 preferences.quran.reciter=value(preferences.quran.reciter,'setting','quranReciter');
 const historyTracks=[...history].filter(id=>metadata.has(id)).sort((a,b)=>compare(lookup('history',b)?.clock||[0,''],lookup('history',a)?.clock||[0,''])||(a<b?-1:1)).slice(0,100).map(id=>metadata.get(id));
 const result=validateState({...base,playlists,reactions,subscriptions:[...subscriptions.values()],preferences,listeningStats:stats,resume,completedEpisodes,history:historyTracks,knownTracks:[...metadata.values()].slice(-10000),settings:{...base.settings,personalization:value(base.settings.personalization,'setting','personalization'),autoplay:value(base.settings.autoplay,'setting','autoplay'),discovery:value(base.settings.discovery,'setting','discovery'),allowRepeats:value(base.settings.allowRepeats,'setting','allowRepeats')}});
 result.settings={...currentState.settings,...result.settings};return result;
}
