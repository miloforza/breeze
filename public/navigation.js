/** In-app browsing history; playback state is deliberately never captured or restored. */
export function createNavigation({read,apply,onChange=()=>{},limit=40}={}){
 if(typeof read!=='function'||typeof apply!=='function')throw new TypeError('Navigation needs state readers and restorers.');
 const previous=[],next=[];let restoring=false;
 const notify=()=>onChange({canBack:previous.length>0,canForward:next.length>0});
 const save=()=>read();
 return {
  record(){if(restoring)return;const state=save();if(previous.at(-1)?.key===state.key)previous[previous.length-1]=state;else previous.push(state);if(previous.length>limit)previous.shift();next.length=0;notify();},
  back(){if(!previous.length)return false;const state=previous.pop();next.push(save());restoring=true;try{apply(state);}finally{restoring=false;notify();}return true;},
  forward(){if(!next.length)return false;const state=next.pop();previous.push(save());restoring=true;try{apply(state);}finally{restoring=false;notify();}return true;},
  get canBack(){return previous.length>0;},get canForward(){return next.length>0;},get restoring(){return restoring;},notify
 };
}
