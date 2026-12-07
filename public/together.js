import { applyQueueEdit, projectedPosition, queueEdit } from './together-wire.js';
import { fillQr } from './qr.js';
const MEMBER_ID_KEY = 'breeze.together.member.v1';
export const TOGETHER_EMOJIS = Object.freeze(['🔥', '❤️', '👏', '🎵', '🙌', '😂']);

function readPref(storage, key, fallback = '') {
  try { return storage?.getItem?.(key) || fallback; } catch { return fallback; }
}

function writePref(storage, key, val) {
  try { storage?.setItem?.(key, String(val)); } catch {}
}

function formatCode(raw) {
  const clean = String(raw || '').toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 6);
  return clean.length === 6 ? `${clean.slice(0, 3)}-${clean.slice(3, 6)}` : clean;
}

export function createTogether({
  getPlayback,
  getUsername = () => '',
  saveUsername,
  identityReady,
  nativeCall,
  native = false,
  television = false,
  platform = television ? 'android-tv' : 'android-phone',
  modal,
  closeModal,
  setModalCleanup,
  toast,
  icon,
  esc,
  tr,
  onRemotePlaybackCommand,
  onSyncedPlaybackTarget,
  onSharedQueueUpdate,
  onStateChange,
  storage = typeof localStorage !== 'undefined' ? localStorage : null,
  transport = null
} = {}) {
  let memberId = readPref(storage, MEMBER_ID_KEY);
  if (!memberId) {
    memberId = (globalThis.crypto?.randomUUID?.() || `m-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`);
    writePref(storage, MEMBER_ID_KEY, memberId);
  }

  let session = null; // { code, formattedCode, qrUri, joinUrl, role: 'host'|'guest', state, clockOffsetMs, bestRttMs }
  let pingTimer = null;
  let hostSyncTimer = null;
  let lastBroadcast = null;
  let nextSeq = 0, reconnectTimer, confirmTimer;
  let roomWork = Promise.resolve();
  let pendingWork = 0;
  let driftSince = 0, settleUntil = 0;
  const commandIds = new Set();
  const visiblePanel = () => globalThis.document?.querySelector('#modal-backdrop:not(.hidden) #modal-body .together-shell');
  function enqueueRoomWork(run) {
    const owner = session;
    pendingWork++;
    const task = roomWork.then(() => { if (owner === session && owner?.confirmed) return run(); });
    roomWork = task.catch(error => toast?.(error.message, 'error')).finally(() => { pendingWork--; });
    return roomWork;
  }

  const callNative = async (action, payload = {}) => {
    if (transport) return transport(action, payload);
    if (native && typeof nativeCall === 'function') {
      return nativeCall('together', { action, ...payload });
    }
    throw new Error(tr('Breeze Together requires Android or a configured server.'));
  };

  async function participantName(input) {
    const saved = getUsername();
    if (saved) return saved.slice(0, 40);
    const name = input?.trim().replace(/\s+/g, ' ');
    if (!name || name.length > 40) throw new Error(tr('Enter a username of 1 to 40 characters.'));
    await saveUsername?.(name);
    return name;
  }

  function updateUsername(name) {
    if (!session?.connectArgs || !name || name === session.connectArgs.displayName) return;
    session.connectArgs.displayName = name;
    if (session.confirmed) sendWs({ type: 'rename', displayName: name });
    else session.renamePending = true;
  }

  function isActive() {
    return Boolean(session?.confirmed && !session.state?.ended);
  }

  function isHost() {
    return isActive() && session.state.hostId === memberId;
  }

  function canControlPlayback() {
    if (!isActive()) return true;
    return isHost() || Boolean(session.state.guestsCanControl);
  }

  function mode() {
    return session?.state?.mode || 'synced';
  }

  function participantCount() {
    return session?.state?.participants?.length || 0;
  }

  function publicStatus() {
    return {
      active: isActive(),
      isHost: isHost(),
      code: session?.code || '',
      formattedCode: session?.formattedCode || '',
      qrUri: session?.qrUri || '',
      joinUrl: session?.joinUrl || '',
      mode: mode(),
      guestsCanControl: Boolean(session?.state?.guestsCanControl),
      canControlPlayback: canControlPlayback(),
      participantCount: participantCount(),
      maxParticipants: 4,
      participants: session?.state?.participants || [],
      playback: session?.state?.playback || null,
      memberId
    };
  }

  function notifyChange() {
    updateTvSidePanel();
    if (visiblePanel() && (isActive() || document.getElementById('together-session-root'))) {
      renderActiveModal();
    }
    try { onStateChange?.(publicStatus()); } catch {}
  }

  function stopTimers() {
    clearTimeout(reconnectTimer);
    clearTimeout(confirmTimer);
    clearInterval(pingTimer);
    pingTimer = null;
    clearTimeout(hostSyncTimer);
    hostSyncTimer = null;
  }

  function sendWs(message) {
    if (!session) return Promise.resolve();
    const owner = session;
    const ordered = !['ping', 'recover'].includes(message.type);
    return callNative('send', { connection: owner.connection, message: ordered ? { ...message, seq: ++nextSeq } : message })
      .then(result => { if (result?.sent === false && session === owner) connectionLost(); })
      .catch(() => { if (session === owner) connectionLost(); });

  }

  function startPingLoop() {
    clearInterval(pingTimer);
    sendWs({ type: 'ping', clientSentAt: Date.now() });
    pingTimer = setInterval(() => {
      if (!session) return clearInterval(pingTimer);
      sendWs({ type: 'ping', clientSentAt: Date.now() });
    }, 15_000);
  }

  function spawnFloatingReaction(emoji, actorName = '') {
    if (!emoji || typeof document === 'undefined') return;
    const host = document.querySelector('#breeze-now-playing:not([hidden]) [data-together-reactions]')
      || document.getElementById('breeze-together-float-root')
      || (() => {
        const el = document.createElement('div');
        el.id = 'breeze-together-float-root';
        el.className = 'breeze-together-reactions';
        document.body.append(el);
        return el;
      })();

    const item = document.createElement('span');
    item.className = 'together-float-emoji';
    item.style.left = `${14 + Math.floor(Math.random() * 72)}%`;
    item.innerHTML = `<span class="together-float-glyph">${esc(emoji)}</span>${actorName ? `<small>${esc(actorName)}</small>` : ''}`;
    host.append(item);
    setTimeout(() => item.remove(), 2200);
  }

  function describeActivity(activity) {
    if (!activity) return '';
    const who = activity.actorName || tr('Someone');
    switch (activity.kind) {
      case 'joined': return tr('{name} joined the session.', { name: who });
      case 'left': return tr('{name} left the session.', { name: who });
      case 'kicked': return tr('{name} was removed from the session.', { name: who });
      case 'host_transferred': return tr('{name} is now the host.', { name: who });
      case 'mode_changed': return tr(activity.mode === 'host-only' ? 'Switched to Host speaker / TV.' : 'Switched to Listen together.');
      case 'permissions_changed': return tr(activity.guestsCanControl ? 'Guests can now control playback.' : 'Playback control is now host-only.');
      case 'queue_added': return tr('{name} added {title}.', { name: who, title: activity.trackTitle || tr('a track') });
      case 'queue_play_next': return tr('{name} set {title} to play next.', { name: who, title: activity.trackTitle || tr('a track') });
      case 'queue_removed': return tr('{name} removed {title}.', { name: who, title: activity.trackTitle || tr('a track') });
      case 'queue_cleared': return tr('{name} cleared upcoming tracks.', { name: who });
      case 'ended': return tr('The Breeze Together session ended.');
      default: return '';
    }
  }

  function targetFor(state, reason, queueChanged) {
    const pb = state.playback || {};
    return {
      ...pb, mode: state.mode, reason, queueChanged, playing: Boolean(pb.playing || pb.loading),
      positionSec: state.mode === 'host-only' ? Number(pb.positionSec) || 0 :
        projectedPosition(pb, Date.now() + session.clockOffsetMs)
    };
  }

  function applyGuest(state, reason, queueChanged = false) {
    const owner = session;
    const target = targetFor(state, reason, queueChanged);
    target.isCurrentRoom = () => owner === session && owner.confirmed && !isHost();
    settleUntil = Date.now() + 6000;
    driftSince = 0;
    return enqueueRoomWork(async () => {
      if (queueChanged) onSharedQueueUpdate?.(target.queue || [], target.queueIndex ?? -1);
      await onSyncedPlaybackTarget?.(target);
    });
  }

  function checkGuestDrift() {
    const pb = session.state.playback, local = getPlayback?.();
    if (!pb || !local || pendingWork || Date.now() < settleUntil || mode() !== 'synced' ||
        !pb.playing || pb.loading || !local.playing || local.preparing ||
        (local.current?.queueId || local.current?.id) !== (pb.track?.queueId || pb.track?.id)) {
      driftSince = 0;
      return;
    }
    const gap = projectedPosition(pb, Date.now() + session.clockOffsetMs) - local.currentTime;
    if (Math.abs(gap) < 6) { driftSince = 0; return; }
    if (!driftSince || Math.sign(driftSince) !== Math.sign(gap)) driftSince = Date.now() * Math.sign(gap);
    if (Date.now() - Math.abs(driftSince) < 8000) return;
    applyGuest(session.state, 'drift');
    settleUntil = Date.now() + 30000;
  }

  function reportError(message) {
    const error = visiblePanel()?.querySelector('#together-error');
    if (error) { error.textContent = tr(message); error.classList.remove('hidden'); }
    else toast?.(tr(message), 'error');
  }

  async function connect(owner) {
    owner.connection = globalThis.crypto?.randomUUID?.() || String(Date.now() + Math.random());
    owner.confirmed = false;
    owner.recovering = false;
    clearTimeout(confirmTimer);
    confirmTimer = setTimeout(() => { if (session === owner && !owner.confirmed) connectionLost(); }, 15000);
    await callNative('connect', { ...owner.connectArgs, connection: owner.connection });
  }

  function connectionLost(status = 0) {
    if (!session || session.retryPending) return;
    const owner = session;
    stopTimers();
    owner.confirmed = false;
    owner.connection = null;
    if (owner.everConfirmed && ![404, 409].includes(status) && owner.retries < 4) {
      owner.retryPending = true;
      reconnectTimer = setTimeout(() => {
        owner.retryPending = false;
        if (session === owner) connect(owner).catch(() => connectionLost());
      }, 500 * 2 ** owner.retries++);
    } else {
      session = null;
      callNative('disconnect').catch(() => {});
    }
    notifyChange();
    reportError(status === 404 ? 'Session not found or expired.' :
      status === 409 ? 'This session is full (4/4).' : 'Could not connect to Breeze Together.');
  }

  async function handleEvent(ev) {
    if (!ev || !session || (ev.room && ev.room !== session.code) ||
        (ev.connection && ev.connection !== session.connection)) return;
    if (ev.event === 'open') return;
    if (ev.event === 'error') { connectionLost(ev.status); return; }
    if (ev.event === 'close') {
      if (ev.code === 1000 || ev.code === 4003) return leaveSession({ quiet: true });
      connectionLost();
      return;
    }
    if (ev.event !== 'message' || !ev.data) return;
    const msg = ev.data;

    if (msg.type === 'pong') {
      const rtt = Math.max(0, Date.now() - (Number(msg.clientSentAt) || Date.now()));
      if (session && rtt <= (session.bestRttMs || Infinity) * 1.5 + 40) {
        const midpoint = (Number(msg.clientSentAt) || Date.now()) + rtt / 2;
        session.clockOffsetMs = Number(msg.serverTimeMs) - midpoint;
        session.bestRttMs = Math.min(session.bestRttMs || rtt, rtt);
      }
      return;
    }

    if (['welcome', 'snapshot', 'state', 'delta'].includes(msg.type)) {
      const welcome = msg.type === 'welcome';
      if (!welcome && !session.confirmed) return;
      const previous = session.state;
      const rev = msg.rev ?? msg.state?.rev;
      if ((session.confirmed || !welcome) && Number.isInteger(rev) && rev <= previous?.rev &&
          !(msg.type === 'snapshot' && rev === previous.rev)) return;
      let state = msg.state;
      if (msg.type === 'delta') {
        if (session.recovering) return;
        const { playback, queueEdit: edit, ...metadata } = msg.changes;
        const queue = edit ? applyQueueEdit(previous.playback.queue, edit) : previous.playback.queue;
        if (msg.base !== previous.rev || !queue) {
          session.recovering = true;
          return sendWs({ type: 'recover' });
        }
        state = { ...previous, ...metadata, rev, playback: playback ? { ...playback, queue } : previous.playback };
      }
      if (!state || state.code !== session.code) return;
      if (welcome && !state.participants?.some(p => p.id === memberId)) return;
      const wasHost = isHost();
      if (welcome || msg.type === 'snapshot') {
        clearTimeout(confirmTimer);
        session.confirmed = session.everConfirmed = true;
        session.recovering = false;
        session.retries = 0;
        if (welcome) session.protocol = msg.protocol || 1;
        if (msg.serverTimeMs) session.clockOffsetMs = msg.serverTimeMs - Date.now();
      }
      session.state = state;
      session.role = state.hostId === memberId ? 'host' : 'guest';
      if (welcome) {
        if (session.renamePending) {
          session.renamePending = false;
          if (state.participants.find(p => p.id === memberId)?.displayName !== session.connectArgs.displayName) {
            sendWs({ type: 'rename', displayName: session.connectArgs.displayName });
          }
        }
        startPingLoop();
        toast?.(tr(isHost() ? 'Breeze Together started · Code {code}' : 'Joined Breeze Together · {code}', { code: session.formattedCode }));
      }
      if (msg.activity) {
        const label = describeActivity(msg.activity);
        if (label && msg.activity.actorId !== memberId) toast?.(label);
      }
      const full = welcome || msg.type === 'snapshot';
      const queueChanged = full || Boolean(msg.changes?.queueEdit) ||
        (msg.type === 'state' && Boolean(queueEdit(previous?.playback?.queue, state.playback.queue)));
      if (state.participants.length > 1 && !session.arrivalDismissed) {
        session.arrivalDismissed = true;
        if (visiblePanel()) closeModal?.();
      }
      notifyChange();
      if (isHost()) {
        if (full || !wasHost) {
          lastBroadcast = null;
          pushHostState();
        }
      } else if (full || msg.changes?.playback || previous?.mode !== state.mode || msg.type === 'state') {
        let reason = msg.reason || (full || previous?.mode !== state.mode ? 'align' : 'state');
        const old = previous?.playback, pb = state.playback;
        if (session.protocol === 1 && !full && old?.track?.id === pb.track?.id && old?.playing === pb.playing &&
            !pb.loading && Math.abs(projectedPosition(old, pb.updatedAtServerMs) - pb.positionSec) > 4) reason = 'seek';
        if (msg.type === 'state' && !queueChanged && previous?.mode === state.mode && reason === 'state' &&
            old?.track?.queueId === pb.track?.queueId && old?.track?.id === pb.track?.id &&
            old?.playing === pb.playing && old?.loading === pb.loading) return;
        return applyGuest(state, reason, queueChanged);
      }
      return;
    }
    if (msg.type === 'command' && isHost()) {
      if (msg.commandId) {
        if (commandIds.has(msg.commandId)) return;
        commandIds.add(msg.commandId);
        if (commandIds.size > 256) commandIds.delete(commandIds.values().next().value);
      }
      const sharedQueue = msg.command === 'queueSync' ? session.state.playback.queue : null;
      return enqueueRoomWork(async () => {
        if (sharedQueue && lastBroadcast) lastBroadcast.queue = sharedQueue;
        await onRemotePlaybackCommand?.(msg);
      });
    }

    if (msg.type === 'reaction' && msg.reaction) {
      spawnFloatingReaction(msg.reaction.emoji, msg.reaction.actorName);
      return;
    }

    if (msg.type === 'kicked') {
      toast?.(msg.message || tr('You were removed by the session host.'), 'error');
      await leaveSession({ quiet: true });
      return;
    }

    if (msg.type === 'ended') {
      toast?.(tr('The Breeze Together session ended.'));
      await leaveSession({ quiet: true });
      return;
    }

    if (msg.type === 'error' && msg.message) {
      toast?.(msg.message, 'error');
    }
  }

  function buildHostPlaybackSnapshot() {
    const pb = getPlayback?.() || {};
    return {
      track: pb.current || null,
      queue: (pb.queue || []).map(t => ({
        ...t,
        ...(t.addedBy ? { addedBy: t.addedBy } : {}),
        ...(t.addedById ? { addedById: t.addedById } : {})
      })),
      queueIndex: Number.isInteger(pb.queueIndex) ? pb.queueIndex : -1,
      playing: Boolean(pb.playIntent ?? (pb.playing || pb.preparing)),
      loading: Boolean(pb.preparing && (pb.playIntent ?? true)),
      positionSec: Number(pb.currentTime) || 0,
      repeat: pb.repeat || 'off',
      shuffle: Boolean(pb.shuffle)
    };
  }

  function pushHostState(reason) {
    if (!isHost()) return;
    const playback = buildHostPlaybackSnapshot();
    const { queue, positionSec, ...transport } = playback;
    const signature = JSON.stringify(transport);
    const edit = queueEdit(lastBroadcast?.queue || [], queue);
    if (!edit && signature === lastBroadcast?.signature && reason !== 'seek') return;
    const message = { type: 'sync', reason, playback };
    if (session.protocol === 2) {
      message.playback = { ...transport, positionSec };
      if (!lastBroadcast) message.playback.queue = queue;
      else if (edit) message.queueEdit = edit;
    }
    lastBroadcast = { signature, queue };
    sendWs(message);
  }

  function onLocalPlaybackChanged({ immediate = false, reason } = {}) {
    if (!isActive()) return;
    if (!isHost()) { checkGuestDrift(); return; }
    clearTimeout(hostSyncTimer);
    if (immediate) pushHostState(reason);
    else hostSyncTimer = setTimeout(() => pushHostState(), 80);
  }

  async function startConnection(owner, displayName, claimHost) {
    stopTimers();
    lastBroadcast = null;
    commandIds.clear();
    owner.retries = 0;
    owner.connectArgs = { code: owner.code, memberId, displayName, platform, claimHost };
    try { await connect(owner); }
    catch (error) {
      if (session === owner) { stopTimers(); session = null; }
      throw error;
    }
    return publicStatus();
  }

  async function hostSession({ displayName, mode: selectedMode = 'synced', guestsCanControl = true } = {}) {
    const cleanName = await participantName(displayName);
    const created = await callNative('createRoom', {
      mode: selectedMode,
      guestsCanControl
    });
    session = {
      code: created.code,
      formattedCode: created.formattedCode || formatCode(created.code),
      qrUri: created.qrUri || `breeze://together/${created.code}`,
      joinUrl: created.joinUrl || '',
      role: 'host',
      state: {
        code: created.code,
        hostId: memberId,
        mode: created.mode || selectedMode,
        guestsCanControl: Boolean(created.guestsCanControl ?? guestsCanControl),
        participants: [{ id: memberId, displayName: cleanName, platform, isHost: true }],
        playback: { track: null, queue: [], queueIndex: -1, playing: false, positionSec: 0 }
      },
      clockOffsetMs: 0,
      bestRttMs: Infinity
    };
    return startConnection(session, cleanName, true);
  }

  async function joinSession({ code, displayName } = {}) {
    const cleanCode = String(code || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
    if (cleanCode.length !== 6) {
      throw new Error(tr('Enter the 6-character Breeze Together code.'));
    }
    const cleanName = await participantName(displayName);

    const summary = await callNative('inspectRoom', { code: cleanCode });
    if (summary && summary.participantCount >= 4) {
      throw new Error(tr('This session is full (4/4).'));
    }
    session = {
      code: cleanCode,
      formattedCode: summary?.formattedCode || formatCode(cleanCode),
      qrUri: `breeze://together/${cleanCode}`,
      joinUrl: '',
      role: 'guest',
      state: {
        code: cleanCode,
        hostId: '',
        mode: summary?.mode || 'synced',
        guestsCanControl: Boolean(summary?.guestsCanControl),
        participants: [],
        playback: {}
      },
      clockOffsetMs: 0,
      bestRttMs: Infinity
    };
    return startConnection(session, cleanName, false);
  }

  async function leaveSession({ quiet = false } = {}) {
    stopTimers();
    const hadSession = Boolean(session);
    session = null;
    lastBroadcast = null;
    try { await callNative('disconnect'); } catch {}
    notifyChange();
    if (hadSession && !quiet) {
      toast?.(tr('Left the Breeze Together session.'));
    }
  }

  async function endSession() {
    if (!isHost()) return;
    await sendWs({ type: 'end' });
    await leaveSession({ quiet: true });
    toast?.(tr('Ended the Breeze Together session.'));
  }

  function sendQueueAction(op, payload = {}) {
    if (!isActive()) return false;
    sendWs({ type: 'queue', op, ...payload });
    return true;
  }

  function sendPlaybackCommand(command, payload = {}) {
    if (!isActive() || !canControlPlayback()) return false;
    sendWs({ type: 'command', command, payload });
    return true;
  }

  function sendReaction(emoji) {
    if (!isActive() || !TOGETHER_EMOJIS.includes(emoji)) return;
    sendWs({ type: 'react', emoji });
    spawnFloatingReaction(emoji, session?.connectArgs?.displayName);
  }

  function updateTvSidePanel() {
    if (typeof document === 'undefined') return;
    const slot = document.querySelector('#breeze-now-playing [data-together-tv]');
    if (!slot) return;
    if (!television || !isActive()) {
      slot.hidden = true;
      slot.innerHTML = '';
      slot.closest('.breeze-playing-content')?.classList.remove('has-together-tv');
      return;
    }
    const st = publicStatus();
    const modeLabel = st.mode === 'host-only' ? tr('Host speaker / TV') : tr('Listen together');
    slot.hidden = false;
    slot.closest('.breeze-playing-content')?.classList.add('has-together-tv');
    slot.innerHTML = `
      <span class="eyebrow">${esc(tr('Breeze Together'))}</span>
      <div class="together-tv-qr"></div>
      <strong class="together-tv-code">${esc(st.formattedCode)}</strong>
      <span class="together-tv-mode">${esc(modeLabel)} · ${st.participantCount}/4</span>
      <div class="together-pill-list">${st.participants.map(p => `<span class="together-pill ${p.isHost ? 'is-host' : ''}">${esc(p.displayName)}</span>`).join('')}</div>
    `;
    fillQr(slot.querySelector('.together-tv-qr'), st.qrUri, { margin: 16, fallback: icon('scan') });
  }

  function renderActiveModal() {
    if (!isActive()) return openLobbyModal();
    const st = publicStatus();
    const replace = Boolean(visiblePanel());
    const hostControls = st.isHost ? `
      <div class="together-host-settings">
        <label class="setting-row">
          <span><strong>${esc(tr('Let guests control playback'))}</strong><small>${esc(tr('When off, guests can still add tracks to the queue.'))}</small></span>
          <input class="switch" type="checkbox" id="together-guest-control" ${st.guestsCanControl ? 'checked' : ''}>
        </label>
      </div>
    ` : `<p class="form-hint">${esc(st.mode === 'host-only' ? tr('Audio plays on the host device. Everyone can queue tracks.') : tr('Audio plays in sync on all joined devices.'))}</p>`;

    modal(tr('Breeze Together'), `
      <div class="together-shell" id="together-session-root">
        <div class="together-invite-card">
          <div class="together-qr-box" id="together-qr"></div>
          <div class="together-invite-copy">
            <span class="eyebrow">${esc(tr('SESSION CODE'))} · ${st.participantCount}/4</span>
            <strong class="together-code" id="together-code">${esc(st.formattedCode)}</strong>
            <!-- 0.6.71 (Gus): no Copy link button; the workers.dev link is too long. Share the code or QR instead. -->
          </div>
        </div>
        <div class="together-participants">
          <h3>${esc(tr('In this session'))} (${st.participantCount}/4)</h3>
          <div class="together-pill-list">
            ${st.participants.map(p => `
              <span class="together-pill ${p.isHost ? 'is-host' : ''}">
                <span>${esc(p.displayName)}${p.isHost ? ` · ${esc(tr('Host'))}` : ''}</span>
                ${st.isHost && !p.isHost ? `<button type="button" class="together-kick" data-together-kick="${esc(p.id)}" aria-label="${esc(tr('Remove {name}', { name: p.displayName }))}">×</button>` : ''}
              </span>
            `).join('')}
          </div>
        </div>
        ${hostControls}
        <div class="together-reactions-bar" role="group" aria-label="${esc(tr('Send a reaction'))}">
          ${TOGETHER_EMOJIS.map(e => `<button type="button" class="together-emoji-btn" data-together-emoji="${e}">${e}</button>`).join('')}
        </div>
        <div class="modal-footer">
          <button type="button" class="button secondary" id="together-leave">${esc(tr('Leave session'))}</button>
          ${st.isHost ? `<button type="button" class="button danger" id="together-end">${esc(tr('End for everyone'))}</button>` : ''}
        </div>
      </div>
    `, { replace });

    setModalCleanup?.(() => {});
    fillQr(document.getElementById('together-qr'), st.qrUri, { margin: 16, fallback: icon('scan') });
    document.getElementById('together-leave').onclick = () => leaveSession().then(() => closeModal?.());
    if (document.getElementById('together-end')) {
      document.getElementById('together-end').onclick = () => endSession().then(() => closeModal?.());
    }
    const gcToggle = document.getElementById('together-guest-control');
    if (gcToggle) {
      gcToggle.onchange = e => sendWs({ type: 'setGuestControl', guestsCanControl: e.target.checked });
    }
    document.querySelectorAll('[data-together-kick]').forEach(btn => {
      btn.onclick = () => sendWs({ type: 'kick', targetId: btn.dataset.togetherKick });
    });
    document.querySelectorAll('[data-together-emoji]').forEach(btn => {
      btn.onclick = () => sendReaction(btn.dataset.togetherEmoji);
    });
  }

  function openLobbyModal({ prefillCode = '' } = {}) {
    if (isActive()) return renderActiveModal();
    const replace = Boolean(visiblePanel());
    const savedName = getUsername();
    modal(tr('Breeze Together'), `
      <div class="together-shell" id="together-lobby-root">
        <p class="form-hint">${esc(tr('Listen together with up to 4 people. No account required.'))}</p>
        ${savedName ? `<p class="form-hint" id="together-username">${esc(tr('Joining as {name}', { name: savedName }))}</p>` :
          `<label class="field">${esc(tr('Username'))}
            <input id="together-name-input" type="text" maxlength="40" autocomplete="nickname" placeholder="${esc(tr('Your name'))}">
          </label>`}
        <section class="together-card">
          <h3>${esc(tr('Host a session'))}</h3>
          <label class="setting-row">
            <span><strong>${esc(tr('Let guests control playback'))}</strong><small>${esc(tr('Guests can pause, skip, or reorder the queue.'))}</small></span>
            <input class="switch" type="checkbox" id="together-lobby-guest-control" checked>
          </label>
          <button type="button" class="button primary" id="together-start-btn">${esc(tr('Start session'))}</button>
        </section>
        <section class="together-card">
          <h3>${esc(tr('Join a session'))}</h3>
          <form id="together-join-form">
            <label class="field">${esc(tr('Session code'))}
              <input id="together-code-input" type="text" maxlength="10" placeholder="ABC-DEF" value="${esc(formatCode(prefillCode))}" required>
            </label>
            <div class="together-join-actions">
              ${native && !television ? `<button type="button" class="button secondary" id="together-scan-qr">${icon('scan')}<span>${esc(tr('Scan QR code'))}</span></button>` : ''}
              <button type="submit" class="button primary" id="together-join-btn">${esc(tr('Join'))}</button>
            </div>
          </form>
        </section>
        <p class="cloud-form-error hidden" id="together-error" role="alert"></p>
      </div>
    `, { replace });

    const errEl = document.getElementById('together-error');
    const showErr = msg => {
      if (!errEl) return;
      errEl.textContent = msg;
      errEl.classList.remove('hidden');
    };
    document.getElementById('together-start-btn').onclick = async () => {
      errEl?.classList.add('hidden');
      const btn = document.getElementById('together-start-btn');
      btn.disabled = true;
      try {
        await hostSession({
          displayName: document.getElementById('together-name-input')?.value || '',
          guestsCanControl: document.getElementById('together-lobby-guest-control')?.checked !== false
        });
      } catch (err) {
        showErr(tr(err.message) || tr('Could not start Breeze Together.'));
      } finally {
        if (btn?.isConnected) btn.disabled = false;
      }
    };
    const scanBtn = document.getElementById('together-scan-qr');
    if (scanBtn) {
      scanBtn.onclick = async () => {
        errEl?.classList.add('hidden');
        try {
          const res = await nativeCall('scanTogetherQr', {});
          if (res?.permissionDenied) return showErr(tr('Camera access was not allowed. Enter the 6-character session code instead.'));
          if (res?.cancelled || !res?.code) return;
          document.getElementById('together-code-input').value = formatCode(res.code);
          await joinSession({
            code: res.code,
            displayName: document.getElementById('together-name-input')?.value || ''
          });
        } catch (err) {
          showErr(tr(err.message) || tr('Could not scan session QR code.'));
        }
      };
    }
    document.getElementById('together-join-form').onsubmit = async e => {
      e.preventDefault();
      errEl?.classList.add('hidden');
      const joinBtn = document.getElementById('together-join-btn');
      joinBtn.disabled = true;
      try {
        await joinSession({
          code: document.getElementById('together-code-input')?.value || '',
          displayName: document.getElementById('together-name-input')?.value || ''
        });
      } catch (err) {
        showErr(tr(err.message) || tr('Could not join session.'));
      } finally {
        if (joinBtn?.isConnected) joinBtn.disabled = false;
      }
    };
  }

  async function openDialog({ code = '' } = {}) {
    if (identityReady) await identityReady;
    if (isActive()) renderActiveModal();
    else openLobbyModal({ prefillCode: code });
  }

  return {
    isActive,
    isHost,
    canControlPlayback,
    mode,
    participantCount,
    getStatus: publicStatus,
    openDialog,
    updateUsername,
    hostSession,
    joinSession,
    leaveSession,
    endSession,
    handleEvent,
    onLocalPlaybackChanged,
    sendQueueAction,
    sendPlaybackCommand,
    sendReaction,
    updateTvSidePanel
  };
}
