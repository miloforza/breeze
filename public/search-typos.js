const normalized=value=>String(value||'').normalize('NFKD').replace(/\p{M}/gu,'').toLowerCase().replace(/[^\p{L}\p{N}]/gu,'');
function distance(a,b){
 if(Math.abs(a.length-b.length)>2)return 3;
 let previous=Array.from({length:b.length+1},(_,i)=>i);
 for(let i=1;i<=a.length;i++){
  const row=[i];let minimum=i;
  for(let j=1;j<=b.length;j++){row[j]=Math.min(row[j-1]+1,previous[j]+1,previous[j-1]+(a[i-1]===b[j-1]?0:1));minimum=Math.min(minimum,row[j]);}
  if(minimum>2)return 3;previous=row;
 }
 return previous[b.length];
}
/** Recover close known titles without rewriting a query or starting extra requests. */
export function mergeKnownTitleMatches(query,results,known){
 const q=normalized(query);if(q.length<12||q.length>120)return results;
 const score=track=>distance(q,normalized(track.title));
 const merged=new Map(results.map(t=>[t.id,t]));
 for(const track of known||[])if(track?.kind==='music'&&track.source==='youtube'&&!merged.has(track.id)&&score(track)<=2)merged.set(track.id,track);
 return [...merged.values()].map((track,index)=>({track,index,score:score(track)})).sort((a,b)=>(a.score<=2?a.score:3)-(b.score<=2?b.score:3)||a.index-b.index).map(x=>x.track);
}
