/**
 * Signed-in multi-device presence and Spotify-Connect-style "Play on" handoff/remote control.
 * Strictly dormant (zero network or WebSocket calls) when signed out.
 */
export function boundQueueWindow(queue = [], queueIndex = -1, max = 100) {
  const list = Array.isArray(queue) ? queue.filter(Boolean) : [];
  if (list.length <= max) {
    return {
      queue: list,
      queueIndex: Number.isInteger(queueIndex) ? Math.max(-1, Math.min(list.length - 1, queueIndex)) : -1
    };
  }
  const idx = Number.isInteger(queueIndex) ? Math.max(0, Math.min(list.length - 1, queueIndex)) : 0;
  const start = Math.max(0, Math.min(idx - 20, list.length - max));
  const slice = list.slice(start, start + max);
  return {
    queue: slice,
    queueIndex: Number.isInteger(queueIndex) && queueIndex >= 0 ? idx - start : -1
  };
}

export function createDeviceConnect({
  cloudAccount,
  nativeCall,
  native = false,
  television = false,
  getPlayback,
  onRemoteCommand,
  onTransferIn,
  onYield,
  onRemoteDisconnected = () => {},
  onProgressTick = () => {},
  onChange = () => {},
  modal,
  closeModal,
  toast,
  icon = () => '',
  esc = s => String(s ?? ''),
  tr = s => s
} = {}) {
  let connected = false;
  let connecting = false;
  let myDeviceId = '';
  let devices = [];
  let activeDeviceId = '';
  let controllingDeviceId = '';
  // 0.6.68 (Gus: "the phone is no longer playing on TV"): a relay drop (a Wi-Fi/mobile switch, a reconnect) used to
  // end Play on at once while the TV kept playing (Gus switched to another app and came back to find it gone). Control
  // now waits up to 10 minutes for the relay to return; the roster after reconnecting ends it if the device went offline.
  const RELAY_GRACE_MS = 10 * 60 * 1000;
  let relayGraceTimer = null;
  let localSocket = null;
  let lastStateSentAt = 0;
  let stateTimer = null;
  let reconnectTimer = null;
  let remoteTickTimer = null;
  let backoffMs = 1500;
  let signedIn = false;

  let lastPublishedSig = '';
  let lastPublishedQueueRev = -1;
  let lastPublishedTime = 0;
  let lastPublishedAt = 0;
  let lastPublishedPlaying = false;
  let lastRosterSig = '';
  let optimistic = null;

  const isDesktopBridge = () => !native && typeof window !== 'undefined' && typeof window.breezeDevices?.request === 'function';

  function currentRemoteDevice() {
    if (!controllingDeviceId || controllingDeviceId === myDeviceId) return null;
    return devices.find(d => d.deviceId === controllingDeviceId && d.online) || null;
  }

  function sendRaw(message) {
    if (!connected) return false;
    if (native && typeof nativeCall === 'function') {
      nativeCall('deviceRelay', { action: 'send', message }).catch(() => {});
      return true;
    }
    if (isDesktopBridge()) {
      window.breezeDevices.request('send', { message }).catch(() => {});
      return true;
    }
    if (localSocket && localSocket.readyState === 1) {
      localSocket.send(JSON.stringify(message));
      return true;
    }
    return false;
  }

  function getRemotePlayback() {
    const dev = currentRemoteDevice();
    if (!dev) return null;
    const raw = dev.playback || {};
    const now = Date.now();
    const useOptimistic = optimistic
      && optimistic.targetId === dev.deviceId
      && (now - optimistic.setAt < 3000)
      && ((Number(raw.updatedAt) || 0) <= optimistic.baseUpdatedAt);
    const merged = useOptimistic ? { ...raw, ...optimistic.patch } : raw;
    const playing = !!merged.playing;
    const loading = !!merged.loading;
    const duration = Math.max(0, Number(merged.duration) || Number(merged.track?.duration) || 0);
    const baseTime = Math.max(0, Number(merged.currentTime) || 0);
    // 0.6.68 (Gus: the Play on timer went 1:23 … 1:26 … 1:28): updatedAt is the other device's clock, and the
    // TV and phone were measured about 4 s apart. Progress now counts from when this device received the state,
    // by its own clock. An optimistic patch is stamped by this device, so it keeps its own time.
    const baseAt = (useOptimistic ? Number(optimistic.patch.updatedAt) : Number(raw.receivedAt)) || now;
    const interpolated = playing && !loading
      ? Math.min(duration || Infinity, baseTime + Math.max(0, (now - baseAt) / 1000))
      : baseTime;
    const queue = Array.isArray(merged.queue) ? merged.queue : [];
    const queueIndex = Number.isInteger(merged.queueIndex)
      ? Math.max(-1, Math.min(queue.length - 1, merged.queueIndex))
      : (merged.track ? 0 : -1);
    return {
      deviceId: dev.deviceId,
      deviceName: dev.deviceName,
      platform: dev.platform,
      track: merged.track || null,
      playing,
      loading,
      currentTime: interpolated,
      duration,
      volume: Number.isFinite(Number(merged.volume)) ? Math.min(1, Math.max(0, Number(merged.volume))) : 0.7,
      shuffle: !!merged.shuffle,
      repeat: ['one', 'all'].includes(merged.repeat) ? merged.repeat : 'off',
      autoplay: merged.autoplay !== false,
      queueRevision: Number(merged.queueRevision) || 0,
      queueCount: Number(merged.queueCount) || queue.length,
      queue,
      queueIndex,
      // The other device's own stamp (used to tell states apart); progress counts from receivedAt.
      updatedAt: Number(merged.updatedAt) || baseAt,
      receivedAt: baseAt
    };
  }

  function syncRemoteTick() {
    const rp = getRemotePlayback();
    const want = !!rp && rp.playing && !rp.loading;
    if (want && !remoteTickTimer) {
      remoteTickTimer = setInterval(() => {
        // 0.6.68: this called isControllingRemote(), which exists only on the returned object, so it threw every
        // second and the Play on timer moved only when a new state arrived (Gus: 1:23 … 1:26 … 1:28).
        if (!currentRemoteDevice()) {
          clearInterval(remoteTickTimer);
          remoteTickTimer = null;
          return;
        }
        onProgressTick();
      }, 1000);
    } else if (!want && remoteTickTimer) {
      clearInterval(remoteTickTimer);
      remoteTickTimer = null;
    }
  }

  function applyOptimistic(patch = {}) {
    const dev = currentRemoteDevice();
    if (!dev) return;
    const cur = getRemotePlayback() || {};
    const now = Date.now();
    optimistic = {
      targetId: dev.deviceId,
      setAt: now,
      baseUpdatedAt: Number(dev.playback?.updatedAt) || 0,
      patch: {
        ...(optimistic?.targetId === dev.deviceId ? optimistic.patch : {}),
        currentTime: cur.currentTime || 0,
        updatedAt: now,
        ...patch
      }
    };
    syncRemoteTick();
    changed();
  }

  function publishState({ immediate = false, forceQueue = false } = {}) {
    if (!signedIn || !connected || typeof getPlayback !== 'function' || currentRemoteDevice()) return;
    const pb = getPlayback() || {};
    const active = !!pb.playing || !!pb.loading;
    const track = pb.track || null;
    const queue = Array.isArray(pb.queue) ? pb.queue : [];
    const queueRev = Number.isInteger(pb.queueRevision) ? pb.queueRevision : 0;
    const currentTime = Number(pb.currentTime) || 0;
    const sig = JSON.stringify([
      active,
      track?.id || '',
      track?.queueId || '',
      !!pb.playing,
      !!pb.loading,
      Math.round((Number.isFinite(Number(pb.volume)) ? Number(pb.volume) : 0.7) * 100),
      !!pb.shuffle,
      pb.repeat || 'off',
      pb.autoplay !== false,
      queueRev,
      queue.length
    ]);
    const now = Date.now();
    const expectedTime = lastPublishedAt > 0
      ? (lastPublishedPlaying ? lastPublishedTime + (now - lastPublishedAt) / 1000 : lastPublishedTime)
      : currentTime;
    const jumped = lastPublishedAt > 0 && Math.abs(currentTime - expectedTime) > 2.5;
    const queueChanged = queueRev !== lastPublishedQueueRev || lastPublishedQueueRev < 0 || immediate || forceQueue;

    if (!immediate && !forceQueue && sig === lastPublishedSig && !jumped) return;

    const wait = immediate ? 0 : Math.max(0, 350 - (now - lastStateSentAt));
    clearTimeout(stateTimer);
    stateTimer = setTimeout(() => {
      if (!signedIn || !connected || currentRemoteDevice()) return;
      const latest = getPlayback() || {};
      const sendNow = Date.now();
      const latestQueue = Array.isArray(latest.queue) ? latest.queue : [];
      const latestRev = Number.isInteger(latest.queueRevision) ? latest.queueRevision : 0;
      const latestTime = Number(latest.currentTime) || 0;
      const latestActive = !!latest.playing || !!latest.loading;
      const sendQueue = queueChanged || latestRev !== lastPublishedQueueRev;
      const bounded = sendQueue ? boundQueueWindow(latestQueue, latest.queueIndex, 100) : null;

      lastStateSentAt = sendNow;
      lastPublishedSig = JSON.stringify([
        latestActive,
        latest.track?.id || '',
        latest.track?.queueId || '',
        !!latest.playing,
        !!latest.loading,
        Math.round((Number.isFinite(Number(latest.volume)) ? Number(latest.volume) : 0.7) * 100),
        !!latest.shuffle,
        latest.repeat || 'off',
        latest.autoplay !== false,
        latestRev,
        latestQueue.length
      ]);
      lastPublishedQueueRev = latestRev;
      lastPublishedTime = latestTime;
      lastPublishedAt = sendNow;
      lastPublishedPlaying = !!latest.playing && !latest.loading;

      sendRaw({
        type: 'state',
        active: latestActive,
        playback: {
          track: latest.track || null,
          playing: !!latest.playing,
          loading: !!latest.loading,
          currentTime: latestTime,
          duration: Number(latest.duration) || 0,
          volume: Number.isFinite(Number(latest.volume)) ? Number(latest.volume) : 0.7,
          shuffle: !!latest.shuffle,
          repeat: latest.repeat || 'off',
          autoplay: latest.autoplay !== false,
          queueRevision: latestRev,
          queueCount: latestQueue.length,
          ...(bounded ? { queue: bounded.queue, queueIndex: bounded.queueIndex } : {}),
          updatedAt: sendNow
        }
      });
    }, wait);
  }

  // 0.6.67: every change also redraws an open Play on list.
  function changed() { onChange(); refreshOpenPicker(); }

  function rosterSignature() {
    const others = devices
      .filter(d => d.deviceId !== myDeviceId && d.online)
      .map(d => [
        d.deviceId,
        d.deviceName,
        d.platform,
        !!d.active,
        d.playback?.track?.id || '',
        d.playback?.track?.queueId || '',
        !!d.playback?.playing,
        !!d.playback?.loading,
        !!d.playback?.shuffle,
        d.playback?.repeat || 'off',
        d.playback?.autoplay !== false,
        Number(d.playback?.updatedAt) || 0,
        Number(d.playback?.queueRevision) || 0,
        Number(d.playback?.queueCount) || 0
      ]);
    return JSON.stringify([connected, controllingDeviceId, activeDeviceId, others]);
  }

  function handleMessage(data) {
    if (!data || typeof data !== 'object') return;
    if (data.type === 'devices') {
      const prevById = new Map(devices.map(d => [d.deviceId, d]));
      const prevTarget = controllingDeviceId
        ? prevById.get(controllingDeviceId)
        : null;
      const receivedAt = Date.now();
      // 0.6.68: a state keeps the time it first arrived; the roster is re-sent for other devices' changes too.
      const stamped = d => {
        if (!d?.playback) return d;
        const prev = prevById.get(d.deviceId)?.playback;
        const same = prev && Number(prev.updatedAt) === Number(d.playback.updatedAt) && Number(prev.receivedAt) > 0;
        return { ...d, playback: { ...d.playback, receivedAt: same ? prev.receivedAt : receivedAt } };
      };
      devices = (Array.isArray(data.devices) ? data.devices : []).map(stamped).map(d => {
        if (!d?.playback || (Array.isArray(d.playback.queue) && d.playback.queue.length)) return d;
        const prev = prevById.get(d.deviceId);
        const prevQueue = prev?.playback?.queue;
        if (!Array.isArray(prevQueue) || !prevQueue.length) return d;
        const sameRev = Number(d.playback.queueRevision) === Number(prev.playback.queueRevision);
        const sameTrackAndCount = (Number(d.playback.queueCount) || 0) > 0 && d.playback.track?.id === prev.playback.track?.id;
        if (!sameRev && !sameTrackAndCount) return d;
        const retainedIndex = Number.isInteger(d.playback.queueIndex) && d.playback.queueIndex >= 0
          ? d.playback.queueIndex
          : prev.playback.queueIndex;
        return {
          ...d,
          playback: {
            ...d.playback,
            queue: prevQueue,
            queueIndex: retainedIndex
          }
        };
      });
      activeDeviceId = String(data.activeDeviceId || '');

      let targetLostName = '';
      if (controllingDeviceId && !devices.some(d => d.deviceId === controllingDeviceId && d.online)) {
        targetLostName = prevTarget?.deviceName || 'Remote device';
        controllingDeviceId = '';
        optimistic = null;
      }

      if (optimistic && controllingDeviceId) {
        const dev = currentRemoteDevice();
        if (dev && (Number(dev.playback?.updatedAt) || 0) > optimistic.baseUpdatedAt) {
          optimistic = null;
        }
      }

      syncRemoteTick();
      const nextSig = rosterSignature();
      if (targetLostName) {
        lastRosterSig = nextSig;
        onRemoteDisconnected?.(targetLostName);
        changed();
        return;
      }
      if (nextSig !== lastRosterSig) {
        lastRosterSig = nextSig;
        changed();
      }
      return;
    }
    if (data.type === 'command') {
      if (controllingDeviceId) {
        controllingDeviceId = '';
        optimistic = null;
        syncRemoteTick();
      }
      onRemoteCommand?.(data.command, data.payload || {});
      return;
    }
    if (data.type === 'transfer') {
      controllingDeviceId = '';
      optimistic = null;
      syncRemoteTick();
      Promise.resolve(onTransferIn?.(data.playback || {})).finally(() => {
        publishState({ immediate: true, forceQueue: true });
        lastRosterSig = rosterSignature();
        changed();
      });
      return;
    }
    if (data.type === 'yield') {
      if (data.toDeviceId && data.toDeviceId !== myDeviceId) {
        const alreadyTarget = controllingDeviceId === data.toDeviceId;
        controllingDeviceId = data.toDeviceId;
        if (!alreadyTarget) optimistic = null;
        syncRemoteTick();
        onYield?.(data.toDeviceId, data.toDeviceName || '');
        if (!alreadyTarget && data.toDeviceName) toast?.(tr('Playing on {name}', { name: data.toDeviceName }));
        lastRosterSig = rosterSignature();
        changed();
      }
    }
  }

  function handleRelayEvent(ev) {
    if (!ev || typeof ev !== 'object') return;
    if (ev.event === 'open') {
      clearTimeout(relayGraceTimer);
      relayGraceTimer = null;
      connected = true;
      connecting = false;
      backoffMs = 1500;
      lastPublishedSig = '';
      lastPublishedQueueRev = -1;
      publishState({ immediate: true, forceQueue: true });
      lastRosterSig = rosterSignature();
      changed();
    } else if (ev.event === 'message') {
      handleMessage(ev.data);
    } else if (ev.event === 'close') {
      connected = false;
      connecting = false;
      const lostTarget = currentRemoteDevice()?.deviceName || '';
      if (lostTarget && signedIn && ev.code !== 4001) {
        // Keep controlling while the relay reconnects; the next roster confirms the device or ends control.
        if (!relayGraceTimer) relayGraceTimer = setTimeout(() => {
          relayGraceTimer = null;
          if (connected || !controllingDeviceId) return;
          const name = currentRemoteDevice()?.deviceName || lostTarget;
          controllingDeviceId = '';
          optimistic = null;
          syncRemoteTick();
          lastRosterSig = rosterSignature();
          onRemoteDisconnected?.(name);
          changed();
        }, RELAY_GRACE_MS);
        changed();
        scheduleReconnect();
        return;
      }
      controllingDeviceId = '';
      optimistic = null;
      syncRemoteTick();
      lastRosterSig = rosterSignature();
      if (lostTarget) onRemoteDisconnected?.(lostTarget);
      changed();
      if (signedIn && ev.code !== 4001) scheduleReconnect();
    }
  }

  function scheduleReconnect() {
    clearTimeout(reconnectTimer);
    if (!signedIn) return;
    const wait = backoffMs;
    backoffMs = Math.min(30000, backoffMs * 2);
    reconnectTimer = setTimeout(() => { void connect(); }, wait);
  }

  async function connect() {
    if (!signedIn || connecting || connected) return;
    if (typeof cloudAccount?.callAuth !== 'function') return;
    connecting = true;
    try {
      const res = await cloudAccount.callAuth('deviceTicket', {});
      if (!signedIn || !res?.wsUrl) { connecting = false; return; }
      myDeviceId = String(res.deviceId || '');
      if (native && typeof nativeCall === 'function') {
        await nativeCall('deviceRelay', { action: 'connect', wsUrl: res.wsUrl });
      } else if (isDesktopBridge()) {
        await window.breezeDevices.request('connect', { wsUrl: res.wsUrl });
      } else if (typeof WebSocket === 'function') {
        localSocket?.close?.(1000, 'Reconnect');
        const ws = new WebSocket(res.wsUrl);
        localSocket = ws;
        ws.addEventListener('open', () => handleRelayEvent({ event: 'open' }));
        ws.addEventListener('message', e => { try { handleRelayEvent({ event: 'message', data: JSON.parse(e.data) }); } catch {} });
        ws.addEventListener('close', e => handleRelayEvent({ event: 'close', code: e.code }));
      }
    } catch {
      connecting = false;
      if (signedIn) scheduleReconnect();
    }
  }

  function disconnect() {
    clearTimeout(stateTimer);
    clearTimeout(reconnectTimer);
    clearInterval(remoteTickTimer);
    clearTimeout(relayGraceTimer);
    relayGraceTimer = null;
    stateTimer = null;
    reconnectTimer = null;
    remoteTickTimer = null;
    connected = false;
    connecting = false;
    controllingDeviceId = '';
    optimistic = null;
    devices = [];
    activeDeviceId = '';
    lastPublishedSig = '';
    lastPublishedQueueRev = -1;
    lastRosterSig = '';
    if (native && typeof nativeCall === 'function') {
      nativeCall('deviceRelay', { action: 'disconnect' }).catch(() => {});
    } else if (isDesktopBridge()) {
      window.breezeDevices.request('disconnect', {}).catch(() => {});
    } else {
      localSocket?.close?.(1000, 'Signed out');
      localSocket = null;
    }
    changed();
  }

  function disconnectRemote() {
    if (!controllingDeviceId) return false;
    controllingDeviceId = '';
    optimistic = null;
    syncRemoteTick();
    lastRosterSig = rosterSignature();
    publishState({ immediate: true, forceQueue: true });
    changed();
    return true;
  }

  function onAuthChange(status) {
    const next = !!status?.signedIn;
    if (next === signedIn) return;
    signedIn = next;
    if (signedIn) void connect();
    else disconnect();
  }

  function sendCommand(command, payload = {}) {
    const target = currentRemoteDevice();
    if (!target) return false;
    const sent = sendRaw({ type: 'command', targetDeviceId: target.deviceId, command, payload });
    if (!sent) return false;

    const cur = getRemotePlayback() || {};
    if (command === 'pause') {
      applyOptimistic({ playing: false, loading: false });
    } else if (command === 'resume') {
      applyOptimistic({ playing: true });
    } else if (command === 'toggle') {
      applyOptimistic({ playing: !cur.playing, loading: false });
    } else if (command === 'seek' && Number.isFinite(Number(payload?.seconds))) {
      applyOptimistic({ currentTime: Math.max(0, Number(payload.seconds)) });
    } else if (command === 'seekDelta' && Number.isFinite(Number(payload?.seconds))) {
      const lim = cur.duration > 0 ? cur.duration : Infinity;
      applyOptimistic({ currentTime: Math.max(0, Math.min(lim, (cur.currentTime || 0) + Number(payload.seconds))) });
    } else if (command === 'volume' && Number.isFinite(Number(payload?.value))) {
      applyOptimistic({ volume: Math.min(1, Math.max(0, Number(payload.value))) });
    } else if (command === 'shuffle') {
      applyOptimistic({ shuffle: typeof payload?.value === 'boolean' ? payload.value : !cur.shuffle });
    } else if (command === 'repeat') {
      const nextRep = ['off', 'all', 'one'].includes(payload?.value)
        ? payload.value
        : (cur.repeat === 'off' ? 'all' : cur.repeat === 'all' ? 'one' : 'off');
      applyOptimistic({ repeat: nextRep });
    } else if (command === 'autoplay') {
      applyOptimistic({ autoplay: typeof payload?.value === 'boolean' ? payload.value : !cur.autoplay });
    } else if (command === 'play' && payload?.track) {
      const q = Array.isArray(payload.queue) && payload.queue.length ? payload.queue : [payload.track];
      const idx = Number.isInteger(payload.index) ? payload.index : 0;
      applyOptimistic({
        track: payload.track,
        queue: q,
        queueIndex: idx,
        queueCount: q.length,
        currentTime: 0,
        duration: Number(payload.track.duration) || 0,
        playing: true,
        loading: true
      });
    }
    return true;
  }

  function transferTo(targetDeviceId) {
    const pb = getPlayback?.() || {};
    const target = devices.find(d => d.deviceId === targetDeviceId);
    if (!target) return false;
    if (targetDeviceId === myDeviceId) {
      const remotePb = getRemotePlayback();
      const remoteId = currentRemoteDevice()?.deviceId || '';
      controllingDeviceId = '';
      optimistic = null;
      syncRemoteTick();
      if (remotePb?.track) {
        onTransferIn?.({
          ...remotePb,
          playing: true
        });
        if (remoteId) sendRaw({ type: 'command', targetDeviceId: remoteId, command: 'pause', payload: {} });
      }
      lastRosterSig = rosterSignature();
      publishState({ immediate: true, forceQueue: true });
      changed();
      return true;
    }

    const localActive = !!pb.playing || !!pb.preparing;
    const targetPlaying = !!target.playback?.playing && !!target.playback?.track;
    const shouldHandOff = !!pb.track && (localActive || !targetPlaying);

    controllingDeviceId = targetDeviceId;
    optimistic = null;
    if (shouldHandOff) {
      onYield?.(targetDeviceId, target.deviceName);
      const bounded = boundQueueWindow(pb.queue, pb.queueIndex, 100);
      const transferPb = {
        track: pb.track,
        queue: bounded.queue,
        queueIndex: bounded.queueIndex,
        currentTime: Number(pb.currentTime) || 0,
        duration: Number(pb.duration) || Number(pb.track.duration) || 0,
        playing: true,
        shuffle: !!pb.shuffle,
        repeat: pb.repeat || 'off'
      };
      sendRaw({
        type: 'transfer',
        targetDeviceId,
        playback: transferPb
      });
      applyOptimistic({
        ...transferPb,
        loading: true
      });
      toast?.(tr('Playing on {name}', { name: target.deviceName }));
    } else {
      toast?.(tr('Controlling {name}', { name: target.deviceName }));
      syncRemoteTick();
      lastRosterSig = rosterSignature();
      changed();
    }
    return true;
  }

  function platformLabel(p) {
    return p === 'android-tv' ? 'Android TV' : p === 'windows' ? 'Windows PC' : 'Android Phone';
  }

  function openPicker() {
    if (!signedIn || typeof modal !== 'function') return;
    modal(tr('Play on'), pickerMarkup());
    bindPicker();
  }

  /** 0.6.67: an open Play on list follows devices coming online, signing in or closing, instead of keeping the
   *  list it was opened with. The focused device (TV remote) keeps focus when it is still listed. */
  function refreshOpenPicker() {
    const list = typeof document === 'undefined' ? null : document.getElementById('devices-picker-list');
    if (!list) return;
    const focused = document.activeElement?.closest?.('[data-pick-device],[data-disconnect-remote]');
    const focusKey = focused ? (focused.dataset.pickDevice ? 'pick:' + focused.dataset.pickDevice : 'disconnect') : '';
    const holder = document.createElement('div');
    holder.innerHTML = pickerMarkup().trim();
    list.replaceWith(holder.firstElementChild);
    bindPicker();
    if (focusKey) {
      const again = focusKey === 'disconnect'
        ? document.querySelector('[data-disconnect-remote]')
        : [...document.querySelectorAll('[data-pick-device]')].find(b => 'pick:' + b.dataset.pickDevice === focusKey);
      (again || document.querySelector('[data-pick-device]'))?.focus({ preventScroll: true });
    }
  }

  function pickerMarkup() {
    const otherOnline = devices.filter(d => d.deviceId !== myDeviceId && d.online);
    const remoteDev = currentRemoteDevice();
    const currentIsLocal = !remoteDev;
    const listHtml = `
      <div class="devices-picker-list" id="devices-picker-list">
        <button type="button" class="devices-picker-item ${currentIsLocal ? 'active' : ''}" data-pick-device="${esc(myDeviceId || 'local')}">
          <span class="devices-picker-icon">${icon('devices')}</span>
          <span class="devices-picker-copy">
            <strong>${esc(tr('This device'))}</strong>
            <small>${esc(television ? 'Android TV' : native ? 'Android Phone' : 'Windows PC')}</small>
          </span>
          ${currentIsLocal ? `<span class="devices-active-dot" aria-hidden="true"></span>` : ''}
        </button>
        ${otherOnline.map(d => {
          const isTarget = controllingDeviceId === d.deviceId;
          const nowTitle = d.playback?.track?.title ? ` · ${d.playback.track.title}` : '';
          return `<button type="button" class="devices-picker-item ${isTarget ? 'active' : ''}" data-pick-device="${esc(d.deviceId)}">
            <span class="devices-picker-icon">${icon('devices')}</span>
            <span class="devices-picker-copy">
              <strong>${esc(d.deviceName)}</strong>
              <small>${esc(platformLabel(d.platform))}${esc(nowTitle)}</small>
            </span>
            ${isTarget ? `<span class="devices-active-dot" aria-hidden="true"></span>` : ''}
          </button>`;
        }).join('')}
        ${remoteDev ? `<div class="devices-picker-footer"><button type="button" class="button ghost devices-disconnect-btn" data-disconnect-remote>${esc(tr('Disconnect remote'))}</button><p class="form-hint">${esc(tr('Stop controlling {name} without pausing it.', { name: remoteDev.deviceName }))}</p></div>` : ''}
        ${otherOnline.length ? '' : `<p class="form-hint">${esc(tr('Open Breeze signed into your account on your TV or PC to play and control playback there.'))}</p>`}
      </div>`;
    return listHtml;
  }

  function bindPicker() {
    document.querySelectorAll('[data-pick-device]').forEach(btn => {
      btn.onclick = () => {
        const id = btn.dataset.pickDevice;
        if (id === 'local' || id === myDeviceId) {
          transferTo(myDeviceId);
        } else {
          transferTo(id);
        }
        closeModal?.();
      };
    });
    const discBtn = document.querySelector('[data-disconnect-remote]');
    if (discBtn) {
      discBtn.onclick = () => {
        disconnectRemote();
        closeModal?.();
      };
    }
  }

  return {
    onAuthChange,
    onPlaybackChange: (opts = {}) => publishState(opts),
    handleRelayEvent,
    isConnected: () => connected,
    isControllingRemote: () => !!currentRemoteDevice(),
    // 0.6.68: Breeze came back to the front; reconnect now instead of waiting out the backoff (up to 30 s).
    reconnectNow: () => {
      if (!signedIn || connected || connecting) return false;
      clearTimeout(reconnectTimer);
      backoffMs = 1500;
      void connect();
      return true;
    },
    activeTarget: () => currentRemoteDevice(),
    getRemotePlayback,
    getDevices: () => [...devices],
    sendCommand,
    transferTo,
    disconnectRemote,
    openPicker
  };
}
