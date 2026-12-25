// Run from breeze-next with node tool/fixtures.mjs after auditing upstream changes.
import {writeFileSync} from 'node:fs';
import {stateToCloudDocument, mergeCloudDocuments} from '../../public/cloud-sync.js';
import {queueEdit, projectedPosition} from '../../public/together-wire.js';
import {boundQueueWindow} from '../../public/devices.js';
import {mergeProfiles, captureProfile, createProfile} from '../../public/profile-sync.js';
import {parseLrc} from '../../public/lyrics.js';
import {feedId, episodeId} from '../../public/media-model.js';
const song = {id:'abcdefghijk',title:'A',artist:'B',duration:180};
const second = {...song,id:'12345678901',title:'Second'};
const state = {version:1,playlists:[{id:'p',name:'P',tracks:[song,song]}],
  settings:{theme:'oled',volume:.5,autoplay:false,musicRegion:'BR'},
  reactions:{[song.id]:'like'},history:[song],searchHistory:{music:['Jazz']},
  preferences:{music:{genres:['jazz'],artists:['B']}},
  dismissedTracks:{[second.id]:5}};
const left = stateToCloudDocument(state,null,1000);
const right = stateToCloudDocument({...state,playlists:[{id:'p',name:'Both',tracks:[second]}],reactions:{},history:[],searchHistory:{}},left,2000);
const merged = mergeCloudDocuments(left,right,{initialMerge:true});
const queue = Array.from({length:140},(_,n)=>({queueId:'q'+n}));
const before=queue.slice(0,4), after=[before[0],before[3],before[1],before[2]];
const playback={playing:true,positionSec:10,updatedAtServerMs:1000};
const p={version:1,clock:1,records:{'reaction/abcdefghijk':{clock:[1,'a'],value:'like'}}};
const q={version:1,clock:1,records:{'reaction/abcdefghijk':{clock:[1,'b'],value:null,deleted:true}}};
const url='https://radio.example/show.xml',lrc='[offset:+250]\n[00:04.2][00:01:750] Chorus\n[00:02.50] Verse';
writeFileSync('test/fixtures/legacy.json',JSON.stringify({captured:captureProfile(createProfile(),null,state,"dev"),state,left,right,merged,before,after,edit:queueEdit(before,after),playback,position:projectedPosition(playback,2500),window:boundQueueWindow(queue,45),p,q,profile:mergeProfiles(p,q),url,feed:feedId(url),episode:episodeId(url,'abc',''),lrc,lines:parseLrc(lrc)},null,2)+'\n');
