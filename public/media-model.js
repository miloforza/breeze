// Shared, bounded media DTOs. Keep this module browser and Android WebView safe.
export const MEDIA_SCHEMA_VERSION=2;
export const FEED_LIMITS={feeds:60,episodes:200,xmlBytes:4_000_000};
export const PODCAST_ID=/^pod-[a-f0-9]{32}$/;
export const FEED_ID=/^feed-[a-f0-9]{32}$/;
export const isTrackId=id=>typeof id==='string'&&(/^[\w-]{11}$/.test(id)||PODCAST_ID.test(id));
const text=(v,max)=>typeof v==='string'?v.replace(/[\x00-\x08\x0b\x0c\x0e-\x1f]/g,'').trim().slice(0,max):'';
const number=(v,max)=>Number.isFinite(Number(v))?Math.max(0,Math.min(max,Number(v))):0;
export function canonicalPublicUrl(value){
 try{if(typeof value!=='string'||value.length>2048)return '';const u=new URL(value.trim()),h=u.hostname.toLowerCase();
  if(u.protocol!=='https:'||u.username||u.password||u.port||!h.includes('.')||h.endsWith('.')||h.startsWith('[')||/^[\d.]+$/.test(h)||/(?:^|\.)(?:localhost|local|internal|home|arpa|onion)$/.test(h)||!/^[-a-z0-9.]+$/.test(h))return '';
  u.hash='';return u.href;
 }catch{return '';}
}
export const safePublicImageUrl=value=>canonicalPublicUrl(value);
// Small synchronous SHA-256 avoids platform-specific identity implementations.
export function sha256(value){
 const data=new TextEncoder().encode(value),length=data.length,padded=new Uint8Array(Math.ceil((length+9)/64)*64);padded.set(data);padded[length]=128;
 const view=new DataView(padded.buffer);view.setUint32(padded.length-4,length*8);view.setUint32(padded.length-8,Math.floor(length/0x20000000));
 const k=[0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2];
 const h=[0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19],w=new Uint32Array(64),r=(v,n)=>(v>>>n)|(v<<(32-n));
 for(let offset=0;offset<padded.length;offset+=64){for(let i=0;i<16;i++)w[i]=view.getUint32(offset+i*4);for(let i=16;i<64;i++){const a=w[i-15],b=w[i-2];w[i]=(w[i-16]+(r(a,7)^r(a,18)^(a>>>3))+w[i-7]+(r(b,17)^r(b,19)^(b>>>10)))>>>0;}
  let [a,b,c,d,e,f,g,j]=h;for(let i=0;i<64;i++){const t1=(j+(r(e,6)^r(e,11)^r(e,25))+((e&f)^(~e&g))+k[i]+w[i])>>>0,t2=((r(a,2)^r(a,13)^r(a,22))+((a&b)^(a&c)^(b&c)))>>>0;j=g;g=f;f=e;e=(d+t1)>>>0;d=c;c=b;b=a;a=(t1+t2)>>>0;}[a,b,c,d,e,f,g,j].forEach((v,i)=>h[i]=(h[i]+v)>>>0);
 }return h.map(n=>n.toString(16).padStart(8,'0')).join('');
}
export const feedId=url=>'feed-'+sha256(url).slice(0,32);
export const episodeId=(url,guid,enclosure)=>'pod-'+sha256(url+'\n'+(guid||enclosure)).slice(0,32);
export function safePodcastTrack(value){
 if(!value||value.source!=='podcast'||typeof value.title!=='string'||!PODCAST_ID.test(value.id||''))return null;
 const p=value.podcast||{},url=canonicalPublicUrl(value.mediaUrl||value.url),feedUrl=canonicalPublicUrl(p.feedUrl),guid=text(p.guid,1000);
 if(!url||!feedUrl||value.id!==episodeId(feedUrl,guid,url)||p.feedId!==feedId(feedUrl))return null;
 const date=Date.parse(p.publishedAt),podcast={feedId:p.feedId,feedUrl,feedTitle:text(p.feedTitle,300),guid,publishedAt:Number.isFinite(date)?new Date(date).toISOString():'',description:text(p.description,1000),mimeType:/^(?:audio\/[a-z0-9.+-]+|application\/ogg)$/i.test(p.mimeType||'')?p.mimeType.toLowerCase():'',byteLength:number(p.byteLength,2*1024*1024*1024)};
 return {id:value.id,title:text(value.title,300)||'Podcast episode',artist:text(value.artist,200)||podcast.feedTitle||'Podcast',duration:number(value.duration,604800),thumbnail:safePublicImageUrl(value.thumbnail),url,mediaUrl:url,source:'podcast',kind:'podcasts',podcast};
}
export function safeSubscription(value){
 if(!value||typeof value!=='object')return null;const url=canonicalPublicUrl(value.url);if(!url||value.id!==feedId(url))return null;
 const validator=(v,max)=>typeof v==='string'&&!/[\r\n]/.test(v)?v.slice(0,max):'';
 return {id:value.id,url,title:text(value.title,300)||'Podcast feed',author:text(value.author,200),description:text(value.description,1000),image:safePublicImageUrl(value.image),episodeCount:Math.floor(number(value.episodeCount??value.episodes?.length,FEED_LIMITS.episodes)),etag:validator(value.etag,400),lastModified:validator(value.lastModified,128),updatedAt:number(value.updatedAt,1e15),metadataCached:value.metadataCached===true};
}
export function safeFeed(value){
 const metadata=safeSubscription(value);if(!metadata)return null;const seen=new Set(),episodes=(Array.isArray(value.episodes)?value.episodes:[]).slice(0,FEED_LIMITS.episodes).map(safePodcastTrack).filter(t=>t&&t.podcast.feedId===metadata.id&&!seen.has(t.id)&&seen.add(t.id));return {...metadata,episodes,episodeCount:episodes.length};
}
