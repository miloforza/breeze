const modes=new Set(['music','podcasts','quran']);
export function playlistVisibleInMode(playlist,mode){
  if(!modes.has(mode))return false;
  const tracks=Array.isArray(playlist?.tracks)?playlist.tracks:[];
  return tracks.length?tracks.some(track=>track.kind===mode):(modes.has(playlist?.kind)?playlist.kind:'music')===mode;
}
export function librarySnapshot(state,mode){
  const known=new Map();
  for(const track of [...(state.knownTracks||[]),...(state.history||[]),...(state.playlists||[]).flatMap(p=>p.tracks||[])])if(track?.kind===mode)known.set(track.id,track);
  return {
    favorites:[...known.values()].filter(track=>state.reactions?.[track.id]==='like'),
    recent:(state.history||[]).filter(track=>track.kind===mode),
    playlists:(state.playlists||[]).filter(p=>playlistVisibleInMode(p,mode)).map(p=>({...p,visibleTracks:p.tracks.filter(track=>track.kind===mode),mixed:p.tracks.some(track=>track.kind!==mode)}))
  };
}
/** Only complete, available device files enter the live offline collection. */
export function availableOfflineTracks(items,mode,{savedOnly=false}={}){
 const tracks=new Map();
 for(const item of Array.isArray(items)?items:[])if(item?.status==='complete'&&(!savedOnly||item.saved===true)&&item.track?.kind===mode&&item.track.id)tracks.set(item.track.id,item.track);
 return [...tracks.values()];
}
