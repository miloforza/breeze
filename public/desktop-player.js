/** One audio element, one selected track, and one cancellable source lookup. */
export class DesktopPlayer {
  constructor(audio, {resolve, prepareSource, shouldPrepareAudio = () => false, onState = () => {}, onError = () => {}, startupTimeout = 20000, recoveryTimeout = 35000, recoveryDelay = 250} = {}) {
    this.audio = audio; this.resolve = resolve; this.onState = onState; this.onError = onError;
    this.startupTimeout = startupTimeout; this.recoveryTimeout = recoveryTimeout; this.recoveryDelay = recoveryDelay; this.generation = 0; this.phase = 'idle';
    this.recoveryAttempts = 0; this.operationDeadline = 0; this.resumePosition = 0; this.loadingGeneration = null;
    this.prepareSource=prepareSource;this.shouldPrepareAudio=shouldPrepareAudio;this.preparation=null;this.prepared=new Map();
    this.cache = new Map(); this.track = null; this.quality = null; this.sourceTask = null;
    this.expectedSource = ''; this.loaded = false; this.wantedPlay = false; this.error = '';
    this.listeners = [];
    this.listen('playing', () => { if (this.acceptsAudio() && this.wantedPlay) {if(this.timings&&!this.timings.playingMs)this.timings.playingMs=Math.round(performance.now()-this.timings.startedAt);this.setPhase('playing');} });
    this.listen('loadstart',()=>{if(this.acceptsAudio()&&this.timings)this.timings.loadStartMs=Math.round(performance.now()-this.timings.startedAt);});
    this.listen('loadeddata',()=>{if(this.acceptsAudio()&&this.timings&&!this.timings.decodedMs)this.timings.decodedMs=Math.round(performance.now()-this.timings.startedAt);});
    this.listen('seeking',()=>{if(this.acceptsAudio())this.lastProgressAt=Date.now();});
    this.listen('seeked',()=>{if(this.acceptsAudio()){this.lastPosition=this.audio.currentTime;this.lastProgressAt=Date.now();this.emit();}});
    this.listen('waiting', () => { if (this.acceptsAudio() && this.wantedPlay) this.setPhase('buffering'); });
    this.listen('stalled', () => { if (this.acceptsAudio() && this.wantedPlay) this.setPhase('buffering'); });
    this.listen('pause', () => { if (this.acceptsAudio() && !this.wantedPlay && this.phase !== 'error') this.setPhase('paused'); });
    this.listen('timeupdate', () => { if (this.acceptsAudio()) this.emit(); });
    this.listen('timeupdate', () => { if (this.acceptsAudio() && this.audio.currentTime !== this.lastPosition) { this.lastPosition = this.audio.currentTime; this.lastProgressAt = Date.now(); } });
    this.listen('ended', () => { if (this.acceptsAudio()) { this.wantedPlay = false; this.setPhase('ended'); } });
    this.listen('durationchange', () => { if (this.acceptsAudio()) this.emit(); });
    this.listen('error', () => {
      if (!this.acceptsAudio() || !this.loaded || !this.wantedPlay || this.phase === 'error') return;
      if (this.loadingGeneration === this.generation) return;
      void this.recover(new Error('This audio stream could not be opened.'));
    });
    this.watchdog = setInterval(() => {
      if (!this.wantedPlay || !this.loaded || !this.acceptsAudio() || !this.lastProgressAt) return;
      const stalledFor = Date.now() - this.lastProgressAt;
      if (this.loadingGeneration === this.generation) return;
      if (stalledFor > this.startupTimeout) void this.recover(new Error('The audio stream stopped responding.'));
      else if (stalledFor > 4000 && this.phase === 'playing') this.setPhase('buffering');
    }, 1000);
  }
  listen(name, handler) { this.audio.addEventListener(name, handler); this.listeners.push([name, handler]); }
  key(track = this.track, quality = this.quality) { return `${track?.source}:${track?.id}:${quality}`; }
  acceptsAudio() { return !!this.expectedSource && this.audio.src === this.expectedSource; }
  snapshot() {
    return {trackId:this.track?.id, phase:this.phase, playing:this.phase === 'playing',
      loading:['resolving','buffering','recovering'].includes(this.phase), currentTime:this.track && (this.restoringPosition || !this.loaded) ? this.resumePosition : this.loaded ? this.audio.currentTime || 0 : 0,
      duration:Number.isFinite(this.audio.duration) && this.audio.duration > 0 ? this.audio.duration : this.duration || this.track?.duration || 0,
      qualityLabel:this.qualityLabel || '', error:this.error,...(this.timings?{timings:{resolveMs:this.timings.resolveMs,loadStartMs:this.timings.loadStartMs,decodedMs:this.timings.decodedMs,playingMs:this.timings.playingMs}}:{})};
  }
  emit() {
    try { this.onState(this.snapshot()); }
    catch (error) { console.error('Breeze playback view could not update.', error); }
  }
  setPhase(phase) { this.phase = phase; this.emit(); }
  fail(error) {
    if (this.phase === 'error') return;
    this.wantedPlay = false; this.error = /Press Play/i.test(error.message) ? error.message : `${error.message || 'Playback could not continue.'} Press Play to try again.`; this.setPhase('error');
    this.audio.pause(); this.cache.delete(this.key()); this.onError(new Error(this.error,{cause:error}));
  }
  cancelLookup(exceptKey = '') {
    if (this.sourceTask && this.sourceTask.key !== exceptKey) { this.sourceTask.controller.abort(); this.sourceTask = null; }
  }
  async source(track, quality, refresh = false, purpose = 'playback') {
    const key = this.key(track, quality); const cached = this.cache.get(key);
    if(refresh)this.prepared.delete(key);
    if (!refresh && cached?.expires > Date.now()) return cached.value;
    if (!refresh && this.sourceTask?.key === key) {
      if(purpose==='playback'&&this.sourceTask.purpose==='prefetch'){
        const pending=this.sourceTask;pending.purpose='playback';
        // The backend promotes the shared lookup; it does not start a second extractor.
        Promise.resolve().then(()=>this.resolve(track,quality,{signal:pending.controller.signal,refresh:false,purpose:'playback'})).catch(()=>{});
      }
      return this.sourceTask.promise;
    }
    this.cancelLookup();
    const controller = new AbortController();
    const task = {key, controller, purpose};
    task.promise = Promise.resolve().then(() => this.resolve(track, quality, {signal:controller.signal, refresh, purpose})).then(value => {
      if (controller.signal.aborted) throw new DOMException('Selection changed', 'AbortError');
      this.cache.set(key, {value, expires:Date.now() + 3 * 60000});
      if (this.cache.size > 30) this.cache.delete(this.cache.keys().next().value);
      return value;
    }).finally(() => { if (this.sourceTask === task) this.sourceTask = null; });
    this.sourceTask = task;
    return task.promise;
  }
  cancelPreparation(exceptKey='') {if(this.preparation&&this.preparation.key!==exceptKey){this.preparation.controller.abort();this.preparation=null;}}
  prepareNext(track,quality){
    const key=track?this.key(track,quality):'';this.cancelPreparation(key);
    if(this.sourceTask?.purpose==='prefetch'&&this.sourceTask.key!==key)this.cancelLookup();
    return track?this.prepare(track,quality):Promise.resolve();
  }
  prepare(track, quality, {idle = false, initialAudio = !idle} = {}) {
    if (!track || track.source === 'local-demo' || this.sourceTask || ['resolving','buffering','recovering'].includes(this.phase) || !idle && this.phase !== 'playing') return Promise.resolve();
    const key=this.key(track,quality);this.cancelPreparation(key);
    if(this.preparation?.key===key)return this.preparation.promise;
    const controller=new AbortController(),task={key,controller};
    task.promise=this.source(track, quality, false, 'prefetch').then(async resolved=>{
      if(controller.signal.aborted||!initialAudio||!this.prepareSource||!this.shouldPrepareAudio(track,quality)||this.prepared.get(key)>Date.now())return resolved;
      const maxBytes={low:65536,medium:131072,high:262144,ultra:524288}[quality]||262144;
      const result=await this.prepareSource(resolved,track,quality,{signal:controller.signal,maxBytes});
      if(!controller.signal.aborted&&result?.prepared){this.prepared.clear();this.prepared.set(key,Date.now()+75000);if(this.prepared.size>30)this.prepared.delete(this.prepared.keys().next().value);}return resolved;
    }).catch(()=>{}).finally(()=>{if(this.preparation===task)this.preparation=null;});
    this.preparation=task;return task.promise;
  }
  play(track, quality, {volume = this.audio.volume, refresh = false, restart = false, position = 0} = {}) {
    const key = this.key(track, quality);
    refresh ||= key === this.key() && this.phase === 'error';
    if (!refresh && !restart && key === this.key() && ['resolving','buffering','recovering'].includes(this.phase)) return this.loadingPromise;
    if (!refresh && !restart && key === this.key() && this.phase === 'playing') return Promise.resolve(true);
    const generation = ++this.generation;
    this.cancelSeek?.();this.cancelPreparation(key);this.timings={startedAt:performance.now()};
    this.cancelWait?.();
    this.cancelLookup(key); this.wantedPlay = false; this.expectedSource = ''; this.loaded = false;
    this.audio.pause(); this.audio.removeAttribute('src'); this.audio.load();
    this.track = track; this.quality = quality; this.duration = track.duration; this.error = ''; this.qualityLabel = '';
    this.recoveryAttempts = 0; this.operationDeadline = Date.now() + this.recoveryTimeout; this.resumePosition = Math.max(0,Number(position)||0); this.restoringPosition = false;
    this.audio.volume = Math.max(0, Math.min(1, volume));
    this.wantedPlay = true; this.setPhase('resolving');
    this.loadingPromise = this.load(track, quality, generation, refresh, this.resumePosition);
    return this.loadingPromise;
  }
  remainingTime() { return Math.max(0, this.operationDeadline - Date.now()); }
  retryable(error) {
    return this.track?.source !== 'local-demo' && this.recoveryAttempts < 1 && this.remainingTime() > this.recoveryDelay &&
      globalThis.navigator?.onLine !== false && error?.offline !== true && error?.permanent !== true &&
      !['NotAllowedError','SecurityError'].includes(error?.name);
  }
  resetAudio() {
    this.cancelSeek?.(); this.expectedSource = ''; this.loaded = false;
    this.audio.pause(); this.audio.removeAttribute('src'); this.audio.load();
  }
  beginRecovery(error, position) {
    if (!this.retryable(error)) return false;
    this.recoveryAttempts++; this.cancelPreparation(); this.cancelLookup(); this.cache.delete(this.key());
    this.resumePosition = Math.max(0, Number(position) || 0); this.resetAudio(); this.error = ''; this.setPhase('recovering');
    return true;
  }
  waitDelay() {
    return new Promise((resolve,reject) => {
      const cleanup=()=>{clearTimeout(timer);if(this.cancelWait===cancel)this.cancelWait=null;};
      const cancel=()=>{cleanup();reject(new DOMException('Playback canceled','AbortError'));};
      const timer=setTimeout(()=>{cleanup();resolve();},Math.min(this.recoveryDelay,this.remainingTime())); this.cancelWait=cancel;
    });
  }
  async recover(error, {reuseDeadline=false} = {}) {
    if (!this.track || !this.wantedPlay || this.loadingGeneration === this.generation || this.phase === 'recovering') return false;
    if(!reuseDeadline)this.operationDeadline = Date.now() + this.recoveryTimeout;
    const position = this.audio.currentTime || this.lastPosition || 0;
    if (!this.beginRecovery(error, position)) { this.fail(error); return false; }
    const generation=++this.generation;
    this.timings={startedAt:performance.now()};
    this.loadingPromise=(async()=>{try{await this.waitDelay();if(generation!==this.generation||!this.wantedPlay)return false;return await this.load(this.track,this.quality,generation,true,this.resumePosition);}catch(failure){if(generation===this.generation&&this.wantedPlay)this.fail(failure);return false;}})();
    return this.loadingPromise;
  }
  waitForResult(promise, timeout, message, onTimeout=()=>{}) {
    return new Promise((resolve,reject)=>{
      let settled=false;
      const finish=(error,value)=>{if(settled)return;settled=true;clearTimeout(timer);if(this.cancelWait===cancel)this.cancelWait=null;error?reject(error):resolve(value);};
      const cancel=()=>finish(new DOMException('Playback canceled','AbortError'));
      const timer=setTimeout(()=>{finish(new Error(message));onTimeout();},Math.max(1,timeout));this.cancelWait=cancel;
      Promise.resolve(promise).then(value=>finish(null,value),error=>finish(error));
    });
  }
  async load(track, quality, generation, refresh, position=0) {
    this.loadingGeneration=generation;
    try {
      while (generation===this.generation && this.wantedPlay) {
        try {
          if (!this.remainingTime()) throw new Error('The audio connection took too long.');
          const resolved = track.source === 'local-demo' ? {streamUrl:track.url,duration:track.duration,qualityLabel:'Original ambient demo · 36 seconds'} :
            await this.waitForResult(this.source(track,quality,refresh),Math.min(this.startupTimeout,this.remainingTime()),'The audio source did not respond in time.',()=>this.cancelLookup());
          if (generation!==this.generation || !this.wantedPlay) return false;
          if (!resolved?.streamUrl) throw new Error('No playable audio stream was returned.');
          this.timings.resolveMs=Math.round(performance.now()-this.timings.startedAt);
          this.duration=resolved.duration||track.duration; this.qualityLabel=resolved.qualityLabel;
          this.audio.src=resolved.streamUrl; this.expectedSource=this.audio.src; this.loaded=true;
          this.resumePosition=position; this.restoringPosition=position>0; this.lastPosition=position; this.lastProgressAt=Date.now();
          this.audio.load(); this.setPhase(this.recoveryAttempts?'recovering':'buffering');
          if (position>0) {
            const restored=await this.seek(position,{timeout:Math.min(12000,this.remainingTime())});
            if (generation!==this.generation || !this.wantedPlay) return false;
            if (!restored) throw new Error('The previous listening position could not be restored.');
            this.restoringPosition=false;
          }
          await this.waitForPlayback(Math.min(this.startupTimeout,this.remainingTime()));
          if (generation!==this.generation || !this.wantedPlay) return false;
          // Decoded playback, rather than a click or a play request, owns this state.
          if (!this.audio.paused && this.audio.readyState>=2) this.setPhase('playing');
          return true;
        } catch(error) {
          if (generation!==this.generation || !this.wantedPlay) return false;
          position=Math.max(position,Number(this.audio.currentTime)||0);
          if (!this.beginRecovery(error,position)) { this.fail(error); return false; }
          await this.waitDelay(); refresh=true;
        }
      }
      return false;
    } catch(error) {
      if(generation===this.generation&&this.wantedPlay)this.fail(error);return false;
    } finally {
      if(this.loadingGeneration===generation)this.loadingGeneration=null;
    }
  }
  waitForPlayback(timeout = this.startupTimeout) {
    return new Promise((resolve, reject) => {
      let settled = false;
      const cancel = () => finish(new DOMException('Playback canceled', 'AbortError'));
      const mediaError=()=>finish(new Error('This audio stream could not be opened.'));
      const finish = error => { if (settled) return; settled = true; clearTimeout(timer); this.audio.removeEventListener('error',mediaError); if (this.cancelWait === cancel) this.cancelWait = null; error ? reject(error) : resolve(); };
      const timer = setTimeout(() => finish(new Error('The audio stream did not start.')), Math.max(1,timeout));
      this.cancelWait = cancel;
      this.audio.addEventListener('error',mediaError);
      Promise.resolve(this.audio.play()).then(() => finish(), error => finish(error));
    });
  }
  pause() {
    ++this.generation; this.wantedPlay = false; this.cancelWait?.(); this.cancelLookup();this.cancelPreparation();this.cancelSeek?.(); this.audio.pause();
    if (this.phase === 'resolving') { this.loaded = false; this.expectedSource = ''; }
    this.setPhase('paused');
  }
  stop() {
    this.pause(); this.expectedSource = ''; this.loaded = false; this.track = null;
    this.duration = 0; this.qualityLabel = ''; this.error = ''; this.lastProgressAt = 0; this.resumePosition=0; this.restoringPosition=false;
    this.audio.removeAttribute('src'); this.audio.load(); this.setPhase('idle');
  }
  cue(track, quality, position, duration = track?.duration) {
    this.stop();
    if (!track) return;
    this.track = track;
    this.quality = quality;
    this.duration = duration;
    this.resumePosition = Math.max(0, Number(position) || 0);
    this.setPhase('paused');
  }
  async resume() {
    if (!this.track) return false;
    if (!this.loaded || this.restoringPosition || this.phase === 'error' || !this.expectedSource || this.audio.error) return this.play(this.track, this.quality, {refresh:this.phase === 'error' || !!this.audio.error,position:this.restoringPosition||!this.loaded?this.resumePosition:this.audio.currentTime});
    const generation = ++this.generation; this.wantedPlay = true; this.error = ''; this.recoveryAttempts=0; this.operationDeadline=Date.now()+this.recoveryTimeout; this.setPhase('buffering');
    this.lastProgressAt = Date.now();
    this.loadingGeneration=generation;
    try { await this.waitForPlayback(Math.min(this.startupTimeout,this.remainingTime())); return generation === this.generation && this.wantedPlay; }
    catch (error) { if (generation === this.generation && this.wantedPlay) {this.loadingGeneration=null;return this.recover(error,{reuseDeadline:true});} return false; }
    finally {if(this.loadingGeneration===generation)this.loadingGeneration=null;}
  }
  seek(seconds,{timeout=12000}={}) {
    const requested=Number(seconds);if(!Number.isFinite(requested)||!this.loaded||!this.acceptsAudio())return Promise.resolve(false);
    this.cancelSeek?.();const source=this.expectedSource;
    return new Promise((resolve,reject)=>{
      let assigned=false,settled=false,target=requested;
      const cleanup=()=>{clearTimeout(timer);for(const name of ['loadedmetadata','seeked','error','timeupdate'])this.audio.removeEventListener(name,check);if(this.cancelSeek===cancel)this.cancelSeek=null;};
      const finish=(result,error)=>{if(settled)return;settled=true;cleanup();error?reject(error):resolve(result);};
      const cancel=()=>finish(false);
      const check=()=>{
        if(this.expectedSource!==source||!this.acceptsAudio())return finish(false);
        if(this.audio.error)return finish(false);
        if(!assigned){if(this.audio.readyState<1)return;const length=Number.isFinite(this.audio.duration)&&this.audio.duration>0?this.audio.duration:this.duration||this.track?.duration;target=Math.max(0,Math.min(requested,Number.isFinite(length)&&length>0?Math.max(0,length-.05):requested));assigned=true;this.lastProgressAt=Date.now();try{this.audio.currentTime=target;}catch(error){return finish(false,error);}}
        if(!this.audio.seeking&&Math.abs(this.audio.currentTime-target)<1){this.lastProgressAt=Date.now();this.lastPosition=this.audio.currentTime;this.emit();finish(true);}
      };
      const timer=setTimeout(()=>finish(false,new Error('This position could not be loaded. Try seeking again.')),timeout);
      this.cancelSeek=cancel;for(const name of ['loadedmetadata','seeked','error','timeupdate'])this.audio.addEventListener(name,check);check();
    });
  }
  destroy() { this.pause(); clearInterval(this.watchdog); for (const [name, handler] of this.listeners) this.audio.removeEventListener(name, handler); }
}
