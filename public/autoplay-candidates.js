// The transport may be YouTube even when discovery came from the song catalog.
// Manual saved/pasted tracks remain playable; only automatic music selection is gated.
export function eligibleAutoplayTracks(tracks,mode){
 return (Array.isArray(tracks)?tracks:[]).filter(track=>mode!=='music'||(
  track?.kind==='music'&&track.catalog?.provider==='youtube-music'&&
  ['art-track','catalog-song'].includes(track.catalog.evidence)&&track.catalog.recordingType==='audio'
 ));
}

/**
 * 0.6.44: artists the listener likes, for autoplay to lean towards while it follows the playing
 * song. Liked songs count most; listening time adds weight and skips take some away.
 * Returns at most `limit` artists with weights from 0 to 1, strongest first.
 */
export function tasteArtists(state,mode='music',limit=40){
 const tracks=new Map();
 for(const t of [...(state?.knownTracks||[]),...(state?.history||[]),...(state?.playlists||[]).flatMap(p=>p?.tracks||[])])if(t?.id&&!tracks.has(t.id))tracks.set(t.id,t);
 const scores=new Map();
 const add=(track,weight)=>{
  if(!track||track.kind!==mode||!(weight>0))return;
  const people=track.catalog?.artists?.length?track.catalog.artists:String(track.artist||'').replace(/\s*-\s*Topic\s*$/i,'').split(',').map(name=>({name}));
  for(const person of people){
   const name=String(person?.name||'').trim().slice(0,200);if(!name||/^(youtube( music)?|unknown( artist)?)$/i.test(name))continue;
   const id=/^UC[\w-]{22}$/.test(person?.id||'')?person.id:'',key=id||name.toLowerCase(),entry=scores.get(key)||{id,name,score:0};
   entry.score+=weight;if(id&&!entry.id)entry.id=id;scores.set(key,entry);
  }
 };
 for(const [id,reaction] of Object.entries(state?.reactions||{}))if(reaction==='like')add(tracks.get(id),3);
 for(const [id,stats] of Object.entries(state?.listeningStats||{})){
  const weight=Math.log1p((Number(stats?.seconds)||0)/60)+0.5*(Number(stats?.completions)||0)-0.5*(Number(stats?.skips)||0);
  add(tracks.get(id),weight);
 }
 const ranked=[...scores.values()].sort((a,b)=>b.score-a.score).slice(0,limit),top=ranked[0]?.score||1;
 return ranked.map(a=>({id:a.id,name:a.name,weight:Math.round(a.score/top*100)/100})).filter(a=>a.weight>0);
}

/**
 * 0.6.44: keeps the related order for the playing song but lets artists the listener likes move
 * up by up to four places (the same rule as Android).
 */
export function orderByTaste(tracks,taste=[]){
 const weights=new Map();for(const a of taste){if(a.id)weights.set('id:'+a.id,Math.max(weights.get('id:'+a.id)||0,a.weight));if(a.name)weights.set('name:'+a.name.toLowerCase(),Math.max(weights.get('name:'+a.name.toLowerCase())||0,a.weight));}
 const like=t=>{let best=0;const people=t.catalog?.artists?.length?t.catalog.artists:[{name:t.artist}];for(const p of people){best=Math.max(best,weights.get('id:'+(p?.id||''))||0,weights.get('name:'+String(p?.name||'').trim().toLowerCase())||0);}return best;};
 return (tracks||[]).map((track,index)=>({track,score:index-4*like(track)})).sort((a,b)=>a.score-b.score).map(item=>item.track);
}

const creatorsOf=track=>{
 const ids=(track?.catalog?.artists||[]).map(a=>a?.id?`id:${a.id}`:'').filter(Boolean);
 const names=String(track?.artist||'').replace(/\s+-\s+Topic\s*$/i,'').split(',').map(n=>n.trim().toLowerCase()).filter(n=>n&&!/^(youtube( music)?|unknown( artist)?)$/.test(n)).map(n=>`name:${n}`);
 return new Set([...ids,...names]);
};
/** 0.6.50: where the current listening run began: the last song or list the listener started (queueOrigin
 *  'context') at or before the playing entry. Older queues without one start at the playing entry. */
export function listeningStart(queue,index){
 const list=Array.isArray(queue)?queue:[],last=Math.min(Number.isInteger(index)&&index>=0?index:list.length-1,list.length-1);
 for(let i=last;i>=0;i--)if(list[i]?.queueOrigin==='context')return i;
 return Math.max(0,last);
}
/** 0.6.48-0.6.50: songs to blend with the anchor's radio, newest first: the song the listener started plus songs
 *  they added to the queue after it (Add to queue / Play next). Earlier history and suggestions are left out, so a
 *  song started on its own gets its own radio. Different artists come first, then the other picks. */
/** 0.6.65: a suggestion the listener moved into Up next. It came from the radio already playing, so it neither
 *  moves the suggestions on to follow it nor adds a radio of its own to the blend. */
export function takenSuggestion(track){return !!track&&track.queueOrigin!=='autoplay'&&typeof track.autoplayChain==='string'&&track.autoplayChain!=='';}
/** 0.6.46/0.6.65: where suggestions are anchored: the last upcoming song the listener chose themself (not a
 *  suggestion they took), or the playing entry when there is none. */
export function autoplayAnchorIndex(queue,index){
 const list=Array.isArray(queue)?queue:[];
 for(let i=list.length-1;i>index&&i>=0;i--){const t=list[i];if(t&&t.queueOrigin!=='autoplay'&&!takenSuggestion(t))return i;}
 return index;
}
export function mixSeedTracks(queue,anchor,max=7,index){
 const list=Array.isArray(queue)?queue:[],start=listeningStart(list,index),recent=[],ids=new Set([anchor?.id]);
 for(let i=list.length-1,scanned=0;i>=start&&scanned<80;i--,scanned++){
  const t=list[i];
  if(!t||t.queueOrigin==='autoplay'||(i!==start&&(t.queueOrigin!=='manual'||takenSuggestion(t)))||ids.has(t.id)||t.kind!=='music'||t.source!=='youtube'||!/^[\w-]{11}$/.test(t.id))continue;
  ids.add(t.id);recent.push(t);
 }
 const out=[],seen=new Set(creatorsOf(anchor));
 for(const t of recent){if(out.length>=max)break;const own=creatorsOf(t);if(!own.size||[...own].some(c=>seen.has(c)))continue;own.forEach(c=>seen.add(c));out.push(t);}
 for(const t of recent){if(out.length>=max)break;if(!out.includes(t))out.push(t);}
 return out;
}
/** One from each list in turn (first list first), skipping repeats. */
export function interleaveTracks(lists){
 const out=[],ids=new Set(),longest=Math.max(0,...lists.map(l=>l?.length||0));
 for(let i=0;i<longest;i++)for(const list of lists){const t=list?.[i];if(t&&!ids.has(t.id)){ids.add(t.id);out.push(t);}}
 return out;
}
