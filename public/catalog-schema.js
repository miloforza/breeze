// Optional catalogue metadata; playback IDs and existing libraries remain unchanged.
export const ARTIST_ID=/^UC[\w-]{22}$/;
export const ALBUM_ID=/^(?:MPRE[\w-]{4,100}|OLAK[\w-]{8,100})$/;
const text=(value,max=200)=>typeof value==='string'?value.trim().slice(0,max):'';
export function safeThumbnail(value){
  try{const u=new URL(value);if(u.protocol==='https:'&&!u.username&&!u.password&&!u.port&&(u.hostname==='ytimg.com'||u.hostname.endsWith('.ytimg.com')||['img.youtube.com','lh3.googleusercontent.com','yt3.googleusercontent.com','lh3.ggpht.com','yt3.ggpht.com'].includes(u.hostname)))return u.href;}catch{}return '';
}
export function safeYoutubePodcastMetadata(value){
  if(!value||value.provider!=='youtube-music'||value.evidence!=='catalog-episode')return undefined;
  const result={provider:'youtube-music',evidence:'catalog-episode'};
  if(/^MPSP[\w-]{1,156}$/.test(value.show?.id||'')&&text(value.show?.title,300))result.show={id:value.show.id,title:text(value.show.title,300)};
  return result;
}
export function catalogVersion(title){
  const found=String(title||'').match(/\b(?:slowed(?:\s*(?:and|\+|&)\s*reverb)?|sped\s*up|nightcore|reverb|remix|mix(?:ed)?|live|cover|karaoke|instrumental|acoustic|remaster(?:ed)?|edit|radio\s*edit|extended|[a-z]+\s+version)\b/gi);
  return found?[...new Set(found.map(x=>x.toLowerCase()))].join(' · ').slice(0,100):'';
}
export function safeCatalog(value){
  if(!value||typeof value!=='object'||value.provider!=='youtube-music')return undefined;
  const artists=(Array.isArray(value.artists)?value.artists:[]).slice(0,10).map(a=>({id:ARTIST_ID.test(a?.id||'')?a.id:'',name:text(a?.name)})).filter(a=>a.name);
  const result={provider:'youtube-music',artists,recordingType:['audio','video','unknown'].includes(value.recordingType)?value.recordingType:'unknown',evidence:['art-track','catalog-song','catalog-video','unknown'].includes(value.evidence)?value.evidence:'unknown'};
  if(ALBUM_ID.test(value.album?.id||'')&&text(value.album?.title))result.album={id:value.album.id,title:text(value.album.title,300)};
  if(text(value.version,100))result.version=text(value.version,100);
  if(typeof value.explicit==='boolean')result.explicit=value.explicit;
  return result;
}
