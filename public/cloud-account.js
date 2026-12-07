import {
  applyCloudDocumentToState,
  cloudDocumentComparable,
  mergeCloudDocuments,
  stateToCloudDocument,
  syncedStateComparable
} from './cloud-sync.js';
import { fillQr } from './qr.js';

const LOCAL_PROFILE = 'breeze.username.profile.v1';
const USERNAME_INTERVAL = 30 * 86400_000;
const LOCAL_USERNAME = 'breeze.username.v1';
const LEGACY_NAME = 'breeze.together.name.v1';
const pendingNameKey = id => 'breeze.username.pending.' + id;

const META_STORAGE_KEY = 'breeze.cloud.meta.v1';
const DEBOUNCE_PUSH_MS = 3500;
const PASSIVE_PUSH_MS = 5 * 60_000;
const FOREGROUND_SYNC_GAP_MS = 30_000;

function readMeta(storage) {
  try {
    const raw = storage?.getItem?.(META_STORAGE_KEY);
    if (!raw) return { serverRevision: 0, baselineDoc: null, lastSyncedAt: 0 };
    const parsed = JSON.parse(raw);
    return {
      serverRevision: Number.isInteger(parsed?.serverRevision) && parsed.serverRevision >= 0 ? parsed.serverRevision : 0,
      baselineDoc: parsed?.baselineDoc && parsed.baselineDoc.schemaVersion === 1 ? parsed.baselineDoc : null,
      lastSyncedAt: Number(parsed?.lastSyncedAt) || 0
    };
  } catch {
    return { serverRevision: 0, baselineDoc: null, lastSyncedAt: 0 };
  }
}

function writeMeta(storage, meta) {
  try {
    storage?.setItem?.(META_STORAGE_KEY, JSON.stringify(meta));
  } catch {
    // Storage full should never break local playback or state
  }
}

function clearMeta(storage) {
  try {
    storage?.removeItem?.(META_STORAGE_KEY);
  } catch {}
}

function formatTvCode(raw) {
  const clean = String(raw || '').toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 6);
  if (clean.length <= 3) return clean;
  return `${clean.slice(0, 3)}-${clean.slice(3, 6)}`;
}

export function createCloudAccount({
  getState,
  setState,
  persist,
  nativeCall,
  native = false,
  television = false,
  modal,
  closeModal,
  setModalCleanup,
  toast,
  icon,
  esc,
  tr,
  onStateApplied,
  onStatusChange,
  onUsernameChange,
  openUsernameDialog,
  // 0.6.71 (Gus): the Account page also offers app.js's Clear history & preferences dialog (likes are never touched).
  openClearHistoryDialog,
  storage = typeof localStorage !== 'undefined' ? localStorage : null,
  transport = null
} = {}) {
  // Username and Clear history work without an account, so the signed-in and offline Account views share them.
  const usernameButton = () => `<button type="button" class="button secondary" id="cloud-username-open">${icon('users')}<span>${esc(getUsername() ? tr('Username · {name}', { name: getUsername() }) : tr('Choose your username'))}</span></button>`;
  const clearHistoryButton = () => `<button type="button" class="button secondary" id="cloud-clear-history">${icon('trash')}<span>${tr('Clear history & preferences')}</span></button>`;
  const bindLocalActions = () => {
    const usernameBtn = document.getElementById('cloud-username-open');
    if (usernameBtn) usernameBtn.onclick = () => openUsernameDialog?.({ returnToAccount: true });
    const clearBtn = document.getElementById('cloud-clear-history');
    if (clearBtn) clearBtn.onclick = () => openClearHistoryDialog?.();
  };
  const callCloud = async (kind, action, payload = {}) => {
    if (transport) return transport(kind, action, payload);
    if (native && typeof nativeCall === 'function') {
      const bridge = kind === 'sync' ? 'cloudSync' : kind === 'codes' ? 'backupCodes' : 'cloudAuth';
      return nativeCall(bridge, { action, ...payload });
    }
    throw new Error(tr('Cloud accounts are not configured in this build yet.'));
  };

  let resolveIdentity;
  const identityReady = new Promise(resolve => { resolveIdentity = resolve; });
  let status = {
    signedIn: false,
    configured: false,
    googleEnabled: false,
    user: null,
    syncState: 'idle', // idle | syncing | synced | offline
    lastSyncedAt: 0
  };
  let meta = readMeta(storage);
  let lastSyncedSig = meta.baselineDoc ? JSON.stringify(syncedStateComparable(applyCloudDocumentToState(getState(), meta.baselineDoc))) : '';
  let pushTimer = null;
  let passiveTimer = null, passiveDue = 0;
  let reloadDevices = null;
  let lastDevicesSignature = '';
  let devicesRefreshTimer = null;
  let startRetries = 0;
  let inFlightSync = null;
  let activeCleanup = null;
  let awaitingGoogle = false;

  const notifyStatus = () => {
    try { onStatusChange?.(getStatus()); } catch {}
  };

  function localProfile() {
    try { return JSON.parse(storage?.getItem(LOCAL_PROFILE)) || {}; }
    catch { return {}; }
  }

  function usernameChangeAfter() {
    return Number(status.signedIn ? status.user?.usernameChangeAfter : localProfile().changeAfter) || 0;
  }

  function pendingUsername() {
    return status.signedIn ? storage?.getItem(pendingNameKey(status.user.id)) || '' : '';
  }

  function getUsername() {
    if (status.signedIn && status.user) {
      return status.user.displayName?.trim() || '';
    }
    const local = localProfile().name ?? storage?.getItem(LOCAL_USERNAME);
    if (local != null) return local;
    const legacy = storage?.getItem(LEGACY_NAME)?.trim() || '';
    const name = ['Listener', 'Ouvinte', 'Android TV', 'Host'].includes(legacy) ? '' : legacy;
    if (legacy) {
      storage.setItem(LOCAL_USERNAME, name);
      storage.removeItem(LEGACY_NAME);
    }
    return name;
  }

  async function saveUsername(value) {
    const name = value.trim().replace(/\s+/g, ' ');
    if (!name || name.length > 40) throw new Error(tr('Enter a username of 1 to 40 characters.'));
    const current = getUsername();
    if (current === name) {
      if (status.signedIn) storage.removeItem(pendingNameKey(status.user.id));
      return current;
    }
    if (usernameChangeAfter() > Date.now()) throw new Error(tr('Username changes are limited to once every 30 days.'));
    if (!status.signedIn) {
      storage.setItem(LOCAL_PROFILE, JSON.stringify({name, changeAfter: current ? Date.now() + USERNAME_INTERVAL : 0}));
      notifyStatus();
      return name;
    }
    const id = status.user.id;
    const key = pendingNameKey(id);
    storage.setItem(key, name);
    notifyStatus();
    // An older pull may already have passed the profile update in this sync.
    if (inFlightSync) await inFlightSync;
    if (status.user?.id === id && storage.getItem(key)) await syncNow();
    if (status.user?.id === id && storage.getItem(key) === name) {
      toast?.(tr('Rename queued. Your current name stays in use until your account confirms.'));
    }
    return getUsername();
  }

  async function syncUsername(profile) {
    const id = status.user?.id;
    if (!id) return;
    const before = getUsername();
    if (profile?.id === id) status.user = profile;
    const key = pendingNameKey(id);
    const name = storage?.getItem(key);
    if (!name) {
      if (before !== getUsername()) onUsernameChange?.(getUsername());
      return;
    }
    try {
      const result = await callCloud('auth', 'updateUsername', { userId: id, displayName: name });
      if (result?.user?.id !== id) return;
      if (status.user?.id === id) {
        status.user = result.user;
        if (result.cooldown) toast?.(tr('Username changes are limited to once every 30 days.'), 'error');
      }
      if (storage.getItem(key) === name) storage.removeItem(key);
    } catch {
      // Older servers and offline devices keep the account-scoped edit for the next sync.
    }
    if (status.user?.id === id && before !== getUsername()) onUsernameChange?.(getUsername());
  }

  function getStatus() {
    return {
      ...status,
      lastSyncedAt: meta.lastSyncedAt || status.lastSyncedAt || 0,
      serverRevision: meta.serverRevision || 0
    };
  }

  function clearActiveUiTimer() {
    if (typeof activeCleanup === 'function') {
      try { activeCleanup(); } catch {}
    }
    activeCleanup = null;
  }

  function applyServerResult(finalDoc, revision) {
    const currentState = getState();
    const currentSig = JSON.stringify(syncedStateComparable(currentState));
    const mergedState = applyCloudDocumentToState(currentState, finalDoc);
    const mergedSig = JSON.stringify(syncedStateComparable(mergedState));

    meta = {
      serverRevision: Number.isInteger(revision) ? revision : meta.serverRevision,
      baselineDoc: finalDoc,
      lastSyncedAt: Date.now()
    };
    lastSyncedSig = mergedSig;
    writeMeta(storage, meta);

    if (mergedSig !== currentSig) {
      setState(mergedState);
      persist({ fromCloudSync: true });
      onStateApplied?.();
    }
  }

  async function pushWithConflictRetry(localDoc, remoteRevision, remoteDoc, { initialMerge = false } = {}) {
    let workingBase = remoteRevision;
    let workingMerged = remoteDoc
      ? mergeCloudDocuments(localDoc, remoteDoc, { initialMerge })
      : localDoc;

    for (let attempt = 0; attempt < 2; attempt++) {
      const res = await callCloud('sync', 'push', {
        baseRevision: workingBase,
        document: workingMerged
      });
      if (!res?.conflict) {
        return {
          revision: res?.revision ?? (workingBase + 1),
          document: res?.document || workingMerged
        };
      }
      workingBase = Number(res.revision) || 0;
      const conflictDoc = res.document || null;
      workingMerged = conflictDoc
        ? mergeCloudDocuments(localDoc, conflictDoc, { initialMerge })
        : workingMerged;
    }
    throw new Error(tr('Could not finish syncing because another device updated your library at the same time. Please try again.'));
  }

  async function performSync({ initialMerge = false, quiet = true } = {}) {
    if (!status.signedIn) return false;
    clearTimeout(pushTimer);
    pushTimer = null;
    clearTimeout(passiveTimer);
    passiveTimer = null;

    status.syncState = 'syncing';
    notifyStatus();

    try {
      const pull = await callCloud('sync', 'pull');
      if (pull?.sessionExpired) {
        await handleSessionExpired();
        return false;
      }

      await syncUsername(pull?.user);
      const now = Date.now();
      const localDoc = stateToCloudDocument(getState(), meta.baselineDoc, now);
      const remoteRev = Number(pull?.revision) || 0;
      const remoteDoc = pull?.document || null;

      let finalDoc;
      let finalRev = remoteRev;

      if (!remoteDoc) {
        const pushed = await pushWithConflictRetry(localDoc, 0, null, { initialMerge });
        finalDoc = pushed.document;
        finalRev = pushed.revision;
      } else {
        const merged = mergeCloudDocuments(localDoc, remoteDoc, { initialMerge });
        const remoteComparable = JSON.stringify(cloudDocumentComparable(remoteDoc));
        const mergedComparable = JSON.stringify(cloudDocumentComparable(merged));
        const shouldPush = remoteRev === 0 || mergedComparable !== remoteComparable || initialMerge;

        if (shouldPush) {
          const pushed = await pushWithConflictRetry(localDoc, remoteRev, remoteDoc, { initialMerge });
          finalDoc = pushed.document;
          finalRev = pushed.revision;
        } else {
          finalDoc = merged;
        }
      }

      applyServerResult(finalDoc, finalRev);
      status.syncState = 'synced';
      notifyStatus();
      return true;
    } catch (error) {
      status.syncState = 'offline';
      notifyStatus();
      if (!quiet) {
        toast?.(error.message || tr('Could not reach Breeze Cloud. Your library stays saved on this device.'), 'error');
      }
      return false;
    }
  }

  function syncNow(options = {}) {
    if (!status.signedIn) return Promise.resolve(false);
    if (inFlightSync) return inFlightSync;
    inFlightSync = performSync(options).finally(() => {
      inFlightSync = null;
    });
    return inFlightSync;
  }

  async function handleSessionExpired() {
    clearTimeout(pushTimer);
    pushTimer = null;
    clearTimeout(passiveTimer);
    passiveTimer = null;
    clearMeta(storage);
    meta = { serverRevision: 0, baselineDoc: null, lastSyncedAt: 0 };
    lastSyncedSig = '';
    status = {
      ...status,
      signedIn: false,
      user: null,
      syncState: 'idle',
      lastSyncedAt: 0
    };
    notifyStatus();
    toast?.(tr('Your Breeze account session expired. Your local library stays on this device.'), 'error');
  }

  async function start() {
    if (!native && !transport) {
      status = { ...status, signedIn: false, configured: false, syncState: 'idle' };
      notifyStatus();
      resolveIdentity();
      return getStatus();
    }
    try {
      // Status check reads local persisted auth state ONLY — zero network requests when signed out.
      const res = await callCloud('auth', 'status');
      status = {
        signedIn: !!res?.signedIn && !!res?.user,
        configured: !!res?.configured,
        googleEnabled: !!res?.googleEnabled,
        user: res?.user || null,
        syncState: res?.signedIn ? (meta.lastSyncedAt ? 'synced' : 'idle') : 'idle',
        lastSyncedAt: meta.lastSyncedAt || 0
      };
      // Earlier versions also cached the account name as a device-wide room name.
      if (status.signedIn && storage?.getItem(LEGACY_NAME) === status.user.displayName) {
        storage.removeItem(LEGACY_NAME);
      }
      resolveIdentity();
      notifyStatus();
      if (status.signedIn) {
        await syncNow({ initialMerge: false, quiet: true });
      }
    } catch {
      resolveIdentity();
      status = { ...status, signedIn: false, syncState: 'idle' };
      notifyStatus();
      // 0.6.67: this check only reads the sign-in saved on the device. If it fails (the app is still starting), it
      // tries again a few times instead of leaving the account looking signed out until the next launch.
      if (startRetries < 3) {
        startRetries++;
        setTimeout(() => { if (!status.signedIn) void start(); }, 2000 * startRetries);
      }
    }
    return getStatus();
  }

  function onLocalChange({ passive = false, delayMs = PASSIVE_PUSH_MS } = {}) {
    if (!status.signedIn) return;
    if (passive) {
      // 0.6.77: listening history asks for 30 s; an earlier deadline replaces a later one, never the reverse.
      const due = Date.now() + delayMs;
      if (pushTimer || (passiveTimer && passiveDue <= due)) return;
      clearTimeout(passiveTimer);
      passiveDue = due;
      passiveTimer = setTimeout(() => {
        passiveTimer = null;
        syncNow({ initialMerge: false, quiet: true });
      }, delayMs);
      return;
    }
    let nextSig = '';
    try {
      nextSig = JSON.stringify(syncedStateComparable(getState()));
    } catch {
      return;
    }
    if (nextSig === lastSyncedSig) return;
    clearTimeout(passiveTimer);
    passiveTimer = null;
    clearTimeout(pushTimer);
    pushTimer = setTimeout(() => {
      syncNow({ initialMerge: false, quiet: true });
    }, DEBOUNCE_PUSH_MS);
  }

  /** 0.6.77: leaving Breeze sends what was waiting for the passive timer. */
  function flushPassive() {
    if (!status.signedIn || !passiveTimer) return;
    clearTimeout(passiveTimer);
    passiveTimer = null;
    syncNow({ initialMerge: false, quiet: true });
  }

  function onVisible() {
    if (!status.signedIn) return;
    const elapsed = Date.now() - (meta.lastSyncedAt || 0);
    if (elapsed >= FOREGROUND_SYNC_GAP_MS) {
      syncNow({ initialMerge: false, quiet: true });
    }
  }

  async function finishSignIn(authResult, { quiet = false, awaitSync = true } = {}) {
    if (!authResult?.user) return;
    meta = { serverRevision: 0, baselineDoc: null, lastSyncedAt: 0 };
    lastSyncedSig = '';
    writeMeta(storage, meta);
    status = {
      ...status,
      signedIn: true,
      configured: true,
      user: authResult.user,
      syncState: 'syncing',
      lastSyncedAt: 0
    };
    notifyStatus();
    const syncJob = syncNow({ initialMerge: true, quiet: true }).then(ok => {
      if (document.getElementById('cloud-account-root')) openAccountDialog();
      if (!quiet) {
        toast?.(ok
          ? tr('Signed in. Your library has been synced.')
          : tr('Signed in. Sync will finish automatically when connected.'));
      }
      return ok;
    });
    if (awaitSync) await syncJob;
  }

  async function signOut() {
    clearTimeout(pushTimer);
    pushTimer = null;
    clearTimeout(passiveTimer);
    passiveTimer = null;
    clearActiveUiTimer();
    try {
      await callCloud('auth', 'logout');
    } catch {}
    clearMeta(storage);
    meta = { serverRevision: 0, baselineDoc: null, lastSyncedAt: 0 };
    lastSyncedSig = '';
    status = {
      ...status,
      signedIn: false,
      user: null,
      syncState: 'idle',
      lastSyncedAt: 0
    };
    notifyStatus();
    toast?.(tr('Signed out. Your local library and downloads remain on this device.'));
  }

  async function completeGoogleAuth({ ticket, state }) {
    if (!ticket || !state) return;
    awaitingGoogle = false;
    try {
      const res = await callCloud('auth', 'googleExchange', { ticket, state });
      await finishSignIn(res);
      if (document.getElementById('cloud-account-root')) {
        openAccountDialog();
      }
    } catch (error) {
      toast?.(error.message || tr('Google sign-in could not be completed.'), 'error');
    }
  }

  const openModal = (title, html) => {
    const insideCloud = !!document.querySelector('#modal-body .cloud-account-shell');
    modal(title, html, { replace: insideCloud });
  };

  function openAccountDialog() {
    clearActiveUiTimer();
    const s = getStatus();
    const user = s.user;
    if (!user) return openDialog();
    const initial = esc((user.displayName || user.email || 'B').trim().slice(0, 1).toUpperCase());
    const syncLabel = s.syncState === 'syncing'
      ? tr('Syncing…')
      : s.syncState === 'offline'
        ? tr('Offline · Changes saved locally')
        : s.lastSyncedAt
          ? tr('Synced · {time}', { time: new Date(s.lastSyncedAt).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }) })
          : tr('Cloud sync ready');

    openModal(tr('Account & cloud sync'), `
      <div class="cloud-account-shell" id="cloud-account-root">
        <div class="cloud-profile-card">
          <span class="cloud-profile-avatar">${initial}</span>
          <div class="cloud-profile-copy">
            <strong>${esc(user.displayName || user.email)}</strong>
            <small>${esc(user.email)}</small>
            <span class="cloud-sync-pill" data-sync-state="${esc(s.syncState)}">${esc(syncLabel)}</span>
          </div>
        </div>
        <p class="form-hint">${tr('Syncs playlists, likes, followed podcasts, interests, and history across your devices. Theme, quality, volume, and downloads stay on this device.')}</p>
        ${television ? '' : user.hasPassword === false ? `
          <div class="cloud-card" id="cloud-security-card">
            <h3>${esc(tr('Password & backup codes'))}</h3>
            <p>${esc(tr('You sign in with Google, so Google looks after your password.'))}</p>
          </div>` : `
          <div class="cloud-card" id="cloud-security-card">
            <h3>${esc(tr('Password & backup codes'))}</h3>
            <p id="cloud-backup-summary">${esc(tr('Checking your backup codes…'))}</p>
            <div class="backup-actions">
              <button type="button" class="button secondary" id="cloud-backup-open">${esc(tr('Backup codes'))}</button>
              <button type="button" class="button ghost" id="cloud-password-open">${esc(tr('Change password'))}</button>
            </div>
          </div>`}
        <div class="option-list">
          <button type="button" class="button primary" id="cloud-sync-now" ${s.syncState === 'syncing' ? 'disabled' : ''}>${icon('cloud')}<span>${tr('Sync now')}</span></button>
          ${usernameButton()}
          <button type="button" class="button secondary" id="cloud-devices-open">${icon('devices')}<span>${tr('Devices')}</span></button>
          ${clearHistoryButton()}
          ${television ? '' : `<button type="button" class="button secondary" id="cloud-link-tv">${icon('scan')}<span>${tr('Link a TV')}</span></button>`}
          <button type="button" class="button ghost" id="cloud-sign-out"><span>${tr('Sign out')}</span></button>
        </div>
        <p class="form-hint">${tr('Signing out keeps your local playlists, preferences, and downloads on this device.')}</p>
      </div>
    `);

    const syncBtn = document.getElementById('cloud-sync-now');
    if (syncBtn) syncBtn.onclick = async () => {
      syncBtn.disabled = true;
      await syncNow({ initialMerge: false, quiet: false });
      if (document.getElementById('cloud-account-root')) openAccountDialog();
    };
    bindLocalActions();
    const devicesBtn = document.getElementById('cloud-devices-open');
    if (devicesBtn) devicesBtn.onclick = () => openDevicesDialog();
    const linkTvBtn = document.getElementById('cloud-link-tv');
    if (linkTvBtn) linkTvBtn.onclick = () => openLinkTvDialog();
    const signOutBtn = document.getElementById('cloud-sign-out');
    if (signOutBtn) signOutBtn.onclick = async () => {
      signOutBtn.disabled = true;
      await signOut();
      closeModal?.();
    };
    const backupBtn = document.getElementById('cloud-backup-open');
    if (backupBtn) {
      backupBtn.onclick = () => openBackupCodesDialog();
      document.getElementById('cloud-password-open').onclick = () => openChangePasswordDialog();
      callCloud('auth', 'backupStatus').then(info => {
        const summary = document.getElementById('cloud-backup-summary');
        if (!summary || !document.getElementById('cloud-account-root')) return;
        if (!info?.total) {
          summary.textContent = tr('No backup codes yet. Set them up so you can get back in if you forget your password.');
          backupBtn.textContent = tr('Set up backup codes');
          backupBtn.classList.replace('secondary', 'primary');
        } else {
          summary.textContent = tr('{unused} of {total} unused · made {date}', {
            unused: info.unused, total: info.total, date: formatDay(info.createdAt)
          });
        }
      }).catch(() => {
        const summary = document.getElementById('cloud-backup-summary');
        if (summary) summary.textContent = tr('Backup codes and password changes need a connection.');
      });
    }
  }

  // ----- 0.6.53: backup codes, password changes and password resets -----

  function formatDay(ms) {
    return ms ? new Date(ms).toLocaleDateString([], { day: 'numeric', month: 'short', year: 'numeric' }) : '';
  }

  const codeKey = code => String(code || '').replace(/[^A-Za-z0-9]/g, '').toUpperCase();

  /** The text of the TXT/PDF file and of Share/Copy. Used codes are marked. */
  function backupCodesLines({ codes, createdAt, email, usedCodes = [] }) {
    const used = new Set(usedCodes.map(codeKey));
    return [
      tr('Breeze backup codes'),
      tr('Account: {email}', { email }),
      tr('Made: {date}', { date: formatDay(createdAt) }),
      '',
      ...codes.map((code, i) => `${i + 1}. ${code}${used.has(codeKey(code)) ? ` (${tr('used')})` : ''}`),
      '',
      tr('Each code works once. Keep this file private.'),
      tr('Forgot your password? In Breeze, choose Sign in → Forgot password? and enter one of these codes.')
    ];
  }

  /**
   * Shows backup codes with Download PDF, Download TXT, Share and Copy.
   * mode 'new': straight after they were made; Continue unlocks once "I've saved" is ticked.
   * mode 'view': codes saved on this phone, opened with the screen lock.
   */
  function openBackupCodesScreen({ codes, createdAt, email, mode = 'new', usedCodes = [], noScreenLock = false, onDone = null }) {
    clearActiveUiTimer();
    const used = new Set(usedCodes.map(codeKey));
    const isNew = mode === 'new';
    openModal(tr(isNew ? 'Save your backup codes' : 'Backup codes'), `
      <div class="cloud-account-shell" id="cloud-backup-root" data-mode="${esc(mode)}">
        ${isNew ? `<p class="cloud-backup-lead">${esc(tr("Breeze doesn't collect your phone number or send emails, so we can't reset your password for you. If you forget it, one of these codes is the only way back in. Each code works once."))}</p>` : ''}
        <ol class="cloud-backup-codes" aria-label="${esc(tr('Backup codes'))}">
          ${codes.map(code => `<li class="${used.has(codeKey(code)) ? 'used' : ''}"><code>${esc(code)}</code>${used.has(codeKey(code)) ? `<small>${esc(tr('used'))}</small>` : ''}</li>`).join('')}
        </ol>
        <div class="cloud-backup-actions">
          <button type="button" class="button secondary" data-backup-save="pdf">${esc(tr('Download PDF'))}</button>
          <button type="button" class="button secondary" data-backup-save="txt">${esc(tr('Download TXT'))}</button>
          <button type="button" class="button secondary" id="cloud-backup-share">${esc(tr('Share'))}</button>
          <button type="button" class="button secondary" id="cloud-backup-copy">${esc(tr('Copy'))}</button>
        </div>
        <p class="form-hint">${isNew
          ? `<strong>${esc(tr('Save a copy somewhere safe now:'))}</strong> ${esc(tr("a password manager, a private note, or printed out. You can also see these codes anytime in Breeze under Account → Backup codes, using your phone's screen lock. But if you lose this phone or reset it, they'll be gone from there too."))}`
          : esc(tr('Keep a copy somewhere other than this phone, too. If you lose this phone or reset it, these codes are gone from it.'))}</p>
        ${noScreenLock ? `<p class="notice">${esc(tr('This phone has no screen lock, so anyone holding it can open these codes. Set a screen lock in Android settings.'))}</p>` : ''}
        ${isNew ? `
          <div class="notice cloud-backup-warning"><strong>${esc(tr('If you lose your password and all of these codes, you may lose this account'))}</strong> ${esc(tr('and everything saved only to it: your synced playlists, likes and listening history. Songs and downloads already on your devices stay there.'))}</div>
          <label class="cloud-backup-confirm"><input type="checkbox" id="cloud-backup-saved"> <span>${esc(tr("I've saved my backup codes somewhere safe"))}</span></label>` : ''}
        <div class="modal-footer">
          <button type="button" class="button primary" id="cloud-backup-done" ${isNew ? 'disabled' : ''}>${esc(tr(isNew ? 'Continue' : 'Done'))}</button>
        </div>
      </div>
    `);

    const lines = () => backupCodesLines({ codes, createdAt, email, usedCodes });
    document.querySelectorAll('[data-backup-save]').forEach(btn => {
      btn.onclick = async () => {
        const format = btn.dataset.backupSave;
        try {
          const res = await callCloud('codes', 'file', { format, filename: `breeze-backup-codes.${format}`, title: tr('Breeze backup codes'), lines: lines() });
          if (res?.ok) toast?.(tr(format === 'pdf' ? 'Saved the PDF.' : 'Saved the text file.'));
        } catch (error) {
          if (!/cancel/i.test(error.message || '')) toast?.(tr(error.message || 'Could not save the file.'), 'error');
        }
      };
    });
    document.getElementById('cloud-backup-share').onclick = () => {
      callCloud('codes', 'share', { title: tr('Breeze backup codes'), text: lines().join('\n') })
        .catch(error => toast?.(tr(error.message || 'Could not share.'), 'error'));
    };
    document.getElementById('cloud-backup-copy').onclick = async () => {
      try {
        await callCloud('codes', 'copy', { text: lines().join('\n') });
        toast?.(tr('Backup codes copied.'));
      } catch (error) {
        toast?.(tr(error.message || 'Could not copy.'), 'error');
      }
    };
    const done = document.getElementById('cloud-backup-done');
    const saved = document.getElementById('cloud-backup-saved');
    if (saved) saved.onchange = () => { done.disabled = !saved.checked; };
    done.onclick = () => {
      if (typeof onDone === 'function') onDone();
      else openAccountDialog();
    };
  }

  /** Account → Backup codes: what is set up, the codes saved on this phone, and making a new set. */
  async function openBackupCodesDialog() {
    clearActiveUiTimer();
    const user = status.user;
    if (!user) return openDialog();
    openModal(tr('Backup codes'), `
      <div class="cloud-account-shell" id="cloud-backup-manage">
        <p class="form-hint" id="cloud-backup-state">${esc(tr('Checking your backup codes…'))}</p>
        <button type="button" class="button primary hidden" id="cloud-backup-view">${esc(tr('View codes'))}</button>
        <form id="cloud-backup-new-form">
          <p class="form-hint" id="cloud-backup-new-hint">${esc(tr('Enter your password to make a new set of 8 codes.'))}</p>
          <label class="field" id="cloud-backup-password-field">${esc(tr('Current password'))}
            <input id="cloud-backup-password" type="password" maxlength="128" autocomplete="current-password">
          </label>
          <p class="cloud-form-error hidden" id="cloud-backup-error" role="alert"></p>
          <div class="modal-footer">
            <button type="button" class="button secondary" id="cloud-backup-back">${esc(tr('Back'))}</button>
            <button type="submit" class="button secondary" id="cloud-backup-make">${esc(tr('Make new codes'))}</button>
          </div>
        </form>
      </div>
    `);
    const stateEl = document.getElementById('cloud-backup-state');
    const errEl = document.getElementById('cloud-backup-error');
    const showErr = msg => { errEl.textContent = tr(msg); errEl.classList.remove('hidden'); };
    document.getElementById('cloud-backup-back').onclick = () => openAccountDialog();

    let info = null;
    let local = null;
    try {
      [info, local] = await Promise.all([
        callCloud('auth', 'backupStatus'),
        callCloud('auth', 'backupLocal', { email: user.email }).catch(() => null)
      ]);
    } catch (error) {
      if (!document.getElementById('cloud-backup-manage')) return;
      stateEl.textContent = tr(error.message || 'Could not reach Breeze Cloud right now.');
    }
    if (!document.getElementById('cloud-backup-manage')) return;
    const viewBtn = document.getElementById('cloud-backup-view');
    const makeBtn = document.getElementById('cloud-backup-make');
    let savedHere = false;
    if (info) {
      savedHere = !!local?.saved && Number(local.createdAt) === Number(info.createdAt) && info.unused > 0;
      if (!info.total) {
        stateEl.textContent = tr("You don't have backup codes yet. Without them, a forgotten password can't be reset.");
        makeBtn.textContent = tr('Set up backup codes');
        makeBtn.classList.replace('secondary', 'primary');
      } else {
        const summary = tr('{unused} of {total} unused · made {date}', { unused: info.unused, total: info.total, date: formatDay(info.createdAt) });
        stateEl.textContent = savedHere
          ? summary
          : `${summary}. ${tr("Your backup codes aren't on this phone. If you saved them somewhere, they still work. Otherwise, make new ones.")}`;
        document.getElementById('cloud-backup-new-hint').textContent = tr('Enter your password to make a new set of 8 codes. Your old codes will stop working.');
      }
      if (savedHere) {
        // 0.6.54: this phone holds the current codes, so the fingerprint/PIN prompt replaces the password.
        document.getElementById('cloud-backup-password-field').classList.add('hidden');
        document.getElementById('cloud-backup-new-hint').textContent = tr('Confirm with your fingerprint or PIN to make a new set of 8 codes. Your old codes will stop working.');
        viewBtn.classList.remove('hidden');
        viewBtn.onclick = async () => {
          try {
            const res = await callCloud('codes', 'reveal', { email: user.email, title: tr('View backup codes'), subtitle: tr('Confirm it’s you') });
            const usedSlots = new Set((info.slots || []).filter(s => s.used).map(s => s.slot));
            const usedCodes = (res.codes || []).filter((_, i) => usedSlots.has(i + 1));
            openBackupCodesScreen({ codes: res.codes, createdAt: res.createdAt, email: user.email, mode: 'view', usedCodes, noScreenLock: !!res.noScreenLock, onDone: () => openBackupCodesDialog() });
          } catch (error) {
            if (!/cancel/i.test(error.message || '')) showErr(error.message || 'Could not open the backup codes.');
          }
        };
      }
    }

    const usePassword = () => {
      savedHere = false;
      document.getElementById('cloud-backup-password-field').classList.remove('hidden');
      document.getElementById('cloud-backup-new-hint').textContent = tr('Enter your password to make a new set of 8 codes. Your old codes will stop working.');
    };
    document.getElementById('cloud-backup-new-form').onsubmit = async e => {
      e.preventDefault();
      errEl.classList.add('hidden');
      let proof;
      if (savedHere) {
        try {
          const res = await callCloud('codes', 'reveal', { email: user.email, title: tr('Make new backup codes'), subtitle: tr('Confirm it’s you') });
          const usedSlots = new Set((info?.slots || []).filter(s => s.used).map(s => s.slot));
          const backupCode = (res.codes || []).find((_, i) => !usedSlots.has(i + 1));
          if (!backupCode) { usePassword(); return showErr('Enter your current password.'); }
          proof = { backupCode };
        } catch (error) {
          if (!/cancel/i.test(error.message || '')) showErr(error.message || 'Could not open the backup codes.');
          return;
        }
      } else {
        const currentPassword = document.getElementById('cloud-backup-password').value;
        if (!currentPassword) return showErr('Enter your current password.');
        proof = { currentPassword };
      }
      makeBtn.disabled = true;
      try {
        const res = await callCloud('auth', 'backupRegenerate', { ...proof, email: user.email });
        openBackupCodesScreen({ codes: res.codes, createdAt: res.createdAt, email: user.email, mode: 'new', onDone: () => openAccountDialog() });
      } catch (error) {
        // The saved codes were replaced elsewhere: fall back to the password.
        if (proof.backupCode) usePassword();
        showErr(error.message || 'Could not make new backup codes.');
        makeBtn.disabled = false;
      }
    };
  }

  /** Account → Change password: needs the current one, and signs out your other devices. */
  function openChangePasswordDialog() {
    clearActiveUiTimer();
    openModal(tr('Change password'), `
      <div class="cloud-account-shell" id="cloud-password-root">
        <form id="cloud-password-form">
          <label class="field">${esc(tr('Current password'))}
            <input id="cloud-password-current" type="password" maxlength="128" autocomplete="current-password" required>
          </label>
          <label class="field">${esc(tr('New password'))}
            <input id="cloud-password-new" type="password" minlength="8" maxlength="128" autocomplete="new-password" placeholder="${esc(tr('At least 8 characters'))}" required>
          </label>
          <label class="field">${esc(tr('Confirm new password'))}
            <input id="cloud-password-new-confirm" type="password" minlength="8" maxlength="128" autocomplete="new-password" required>
          </label>
          <p class="form-hint">${esc(tr('Your other devices will be signed out. This phone stays signed in.'))}</p>
          <p class="cloud-form-error hidden" id="cloud-password-error" role="alert"></p>
          <div class="modal-footer">
            <button type="button" class="button secondary" id="cloud-password-back">${esc(tr('Back'))}</button>
            <button type="submit" class="button primary" id="cloud-password-submit">${esc(tr('Change password'))}</button>
          </div>
        </form>
      </div>
    `);
    const errEl = document.getElementById('cloud-password-error');
    const showErr = msg => { errEl.textContent = tr(msg); errEl.classList.remove('hidden'); };
    document.getElementById('cloud-password-back').onclick = () => openAccountDialog();
    document.getElementById('cloud-password-form').onsubmit = async e => {
      e.preventDefault();
      errEl.classList.add('hidden');
      const currentPassword = document.getElementById('cloud-password-current').value;
      const newPassword = document.getElementById('cloud-password-new').value;
      const confirm = document.getElementById('cloud-password-new-confirm').value;
      if (newPassword.length < 8) return showErr('Password must be between 8 and 128 characters.');
      if (newPassword !== confirm) return showErr("The passwords don't match.");
      const btn = document.getElementById('cloud-password-submit');
      btn.disabled = true;
      try {
        const res = await callCloud('auth', 'changePassword', { currentPassword, newPassword });
        toast?.(tr(res?.signedOutDevices ? 'Password changed. Your other devices were signed out.' : 'Password changed.'));
        openAccountDialog();
      } catch (error) {
        showErr(error.message || 'Could not change your password.');
        btn.disabled = false;
      }
    };
  }

  /** Sign in → Forgot password?: a backup code (or a reset code you were given) sets a new password. */
  function openForgotPasswordDialog(prefillEmail = '') {
    clearActiveUiTimer();
    openModal(tr('Reset your password'), `
      <div class="cloud-account-shell" id="cloud-forgot-root">
        <p class="form-hint">${esc(tr('Enter one of your backup codes, or a reset code you were given, and choose a new password. This signs you out on your other devices.'))}</p>
        <form id="cloud-forgot-form">
          <label class="field">${esc(tr('Email'))}
            <input id="cloud-forgot-email" type="email" maxlength="254" autocomplete="email" value="${esc(prefillEmail)}" placeholder="you@example.com" required>
          </label>
          <label class="field">${esc(tr('Backup code'))}
            <input id="cloud-forgot-code" type="text" maxlength="20" autocomplete="one-time-code" autocapitalize="characters" spellcheck="false" placeholder="K7NP4-X2MQ8" required>
          </label>
          <button type="button" class="button ghost hidden" id="cloud-forgot-saved">${esc(tr('Use a code saved on this phone'))}</button>
          <div class="cloud-backup-pick hidden" id="cloud-forgot-pick"></div>
          <label class="field">${esc(tr('New password'))}
            <input id="cloud-forgot-new" type="password" minlength="8" maxlength="128" autocomplete="new-password" placeholder="${esc(tr('At least 8 characters'))}" required>
          </label>
          <label class="field">${esc(tr('Confirm new password'))}
            <input id="cloud-forgot-confirm" type="password" minlength="8" maxlength="128" autocomplete="new-password" required>
          </label>
          <p class="cloud-form-error hidden" id="cloud-forgot-error" role="alert"></p>
          <div class="modal-footer">
            <button type="button" class="button secondary" id="cloud-forgot-back">${esc(tr('Back'))}</button>
            <button type="submit" class="button primary" id="cloud-forgot-submit">${esc(tr('Reset password'))}</button>
          </div>
        </form>
      </div>
    `);
    const errEl = document.getElementById('cloud-forgot-error');
    const showErr = msg => { errEl.textContent = tr(msg); errEl.classList.remove('hidden'); };
    const emailEl = document.getElementById('cloud-forgot-email');
    const codeEl = document.getElementById('cloud-forgot-code');
    const savedBtn = document.getElementById('cloud-forgot-saved');
    const pick = document.getElementById('cloud-forgot-pick');
    document.getElementById('cloud-forgot-back').onclick = () => openPhoneAuthDialog();

    // Offer the codes this phone keeps for that email (opened with the screen lock).
    const checkSaved = async () => {
      const email = emailEl.value.trim();
      pick.classList.add('hidden');
      if (!email) { savedBtn.classList.add('hidden'); return; }
      const local = await callCloud('auth', 'backupLocal', { email }).catch(() => null);
      if (emailEl.value.trim() === email) savedBtn.classList.toggle('hidden', !local?.saved);
    };
    emailEl.onchange = checkSaved;
    checkSaved();
    savedBtn.onclick = async () => {
      try {
        const res = await callCloud('codes', 'reveal', { email: emailEl.value.trim(), title: tr('View backup codes'), subtitle: tr('Confirm it’s you') });
        const used = new Set((res.usedCodes || []).map(codeKey));
        const choices = (res.codes || []).filter(code => !used.has(codeKey(code)));
        pick.innerHTML = choices.length
          ? `<p class="form-hint">${esc(tr('Tap a code to use it.'))}</p>${choices.map(code => `<button type="button" class="button secondary" data-code="${esc(code)}"><code>${esc(code)}</code></button>`).join('')}`
          : `<p class="form-hint">${esc(tr('All the codes saved on this phone were used.'))}</p>`;
        pick.classList.remove('hidden');
        pick.querySelectorAll('[data-code]').forEach(btn => {
          btn.onclick = () => { codeEl.value = btn.dataset.code; pick.classList.add('hidden'); document.getElementById('cloud-forgot-new')?.focus(); };
        });
      } catch (error) {
        if (!/cancel/i.test(error.message || '')) showErr(error.message || 'Could not open the backup codes.');
      }
    };

    document.getElementById('cloud-forgot-form').onsubmit = async e => {
      e.preventDefault();
      errEl.classList.add('hidden');
      const email = emailEl.value.trim();
      const code = codeEl.value.trim();
      const newPassword = document.getElementById('cloud-forgot-new').value;
      const confirm = document.getElementById('cloud-forgot-confirm').value;
      if (!email || !code) return showErr('Enter your email and a backup code.');
      if (newPassword.length < 8) return showErr('Password must be between 8 and 128 characters.');
      if (newPassword !== confirm) return showErr("The passwords don't match.");
      const btn = document.getElementById('cloud-forgot-submit');
      btn.disabled = true;
      try {
        const res = await callCloud('auth', 'resetPassword', {
          email, code, newPassword,
          deviceName: television ? 'Android TV' : 'Android',
          platform: television ? 'android-tv' : 'android-phone'
        });
        finishSignIn(res, { quiet: true });
        openAccountDialog();
        const left = Number(res?.backupCodesLeft);
        toast?.(res?.via === 'backup-code' && left <= 2
          ? tr('Password reset. You have {count} backup codes left. Make new ones in Account → Backup codes.', { count: left })
          : tr('Password reset. You’re signed in.'));
      } catch (error) {
        showErr(error.message || 'Could not reset your password.');
        btn.disabled = false;
      }
    };
  }

  function openLinkTvDialog(prefillCode = '') {
    clearActiveUiTimer();
    if (!status.signedIn) {
      openPhoneAuthDialog({ afterAuth: () => openLinkTvDialog(prefillCode) });
      return;
    }

    openModal(tr('Link a TV'), `
      <div class="cloud-account-shell" id="cloud-link-tv-root">
        <p class="form-hint">${tr('Open Settings → Sign in on TV in Breeze on your television, then scan its QR code or type the 6-character code shown on screen.')}</p>
        ${native && !television ? `<button type="button" class="button primary" id="cloud-scan-tv-qr">${icon('scan')}<span>${tr('Scan TV QR code')}</span></button>` : ''}
        <form id="cloud-tv-approve-form">
          <label class="field">${tr('TV code')}
            <input id="cloud-tv-approve-code" type="text" autocomplete="one-time-code" maxlength="10" placeholder="ABC-DEF" value="${esc(formatTvCode(prefillCode))}" required>
          </label>
          <p class="cloud-form-error hidden" id="cloud-tv-approve-error" role="alert"></p>
          <div class="modal-footer">
            <button type="button" class="button secondary" id="cloud-tv-approve-back">${tr('Back')}</button>
            <button type="submit" class="button primary" id="cloud-tv-approve-submit">${tr('Approve TV')}</button>
          </div>
        </form>
      </div>
    `);

    const errEl = document.getElementById('cloud-tv-approve-error');
    const showErr = msg => {
      if (!errEl) return;
      errEl.textContent = msg;
      errEl.classList.remove('hidden');
    };
    const approveCode = async rawCode => {
      const code = String(rawCode || '').replace(/[^A-Za-z0-9]/g, '').toUpperCase();
      if (code.length !== 6) {
        showErr(tr('Enter the 6-character code shown on your TV.'));
        return;
      }
      const btn = document.getElementById('cloud-tv-approve-submit');
      const scanEl = document.getElementById('cloud-scan-tv-qr');
      if (btn) btn.disabled = true;
      if (scanEl) scanEl.disabled = true;
      try {
        const res = await callCloud('auth', 'deviceApprove', { userCode: code });
        toast?.(tr('Approved {device}. Your TV will sign in shortly.', { device: res?.deviceName || 'Android TV' }));
        openAccountDialog();
      } catch (error) {
        showErr(error.message || tr('Could not approve this TV code.'));
      } finally {
        if (btn) btn.disabled = false;
        if (scanEl) scanEl.disabled = false;
      }
    };

    const scanBtn = document.getElementById('cloud-scan-tv-qr');
    if (scanBtn) scanBtn.onclick = async () => {
      try {
        const res = await nativeCall('scanAccountQr', {});
        if (res?.cancelled) return;
        if (res?.code) {
          const input = document.getElementById('cloud-tv-approve-code');
          if (input) input.value = formatTvCode(res.code);
          toast?.(tr('Connecting TV…'));
          await approveCode(res.code);
        }
      } catch (error) {
        showErr(error.message || tr('Could not scan QR code.'));
      }
    };

    document.getElementById('cloud-tv-approve-back').onclick = () => openAccountDialog();
    document.getElementById('cloud-tv-approve-form').onsubmit = async e => {
      e.preventDefault();
      await approveCode(document.getElementById('cloud-tv-approve-code')?.value || '');
    };
  }

  function openTvSignInDialog() {
    clearActiveUiTimer();
    openModal(tr('Sign in on TV'), `
      <div class="cloud-account-shell cloud-tv-auth" id="cloud-tv-signin-root">
        <div class="cloud-tv-grid">
          <div class="cloud-tv-qr-box" id="cloud-tv-qr" aria-label="${esc(tr('TV sign-in QR code'))}">
            <span class="player-spinner"></span>
          </div>
          <div class="cloud-tv-copy">
            <span class="eyebrow">${esc(tr('FAST TV SIGN-IN'))}</span>
            <p class="cloud-tv-code" id="cloud-tv-code">···-···</p>
            <p class="form-hint" id="cloud-tv-status">${esc(tr('Creating sign-in code…'))}</p>
            <p class="form-hint">${esc(tr('Open Breeze on your phone → Menu → Account → Link a TV, and scan this QR code or enter the 6-character code.'))}</p>
            <div class="cloud-tv-actions">
              <button type="button" class="button primary hidden" id="cloud-tv-retry">${esc(tr('Generate new code'))}</button>
              <button type="button" class="button secondary" id="cloud-tv-email">${esc(tr('Sign in with email instead'))}</button>
            </div>
          </div>
        </div>
        <p class="form-hint">${esc(tr('Optional. Breeze works completely offline without an account.'))}</p>
      </div>
    `);

    if (!status.configured && !transport) {
      const statusEl = document.getElementById('cloud-tv-status');
      const codeEl = document.getElementById('cloud-tv-code');
      const qrEl = document.getElementById('cloud-tv-qr');
      if (codeEl) codeEl.textContent = '---';
      if (qrEl) qrEl.innerHTML = icon('cloud');
      if (statusEl) statusEl.textContent = tr('Cloud server address is not configured in this build yet.');
      return;
    }

    let alive = true;
    let pollTimer = null;
    activeCleanup = () => {
      alive = false;
      clearTimeout(pollTimer);
      pollTimer = null;
    };
    setModalCleanup?.(activeCleanup);

    const startDeviceFlow = async () => {
      clearTimeout(pollTimer);
      pollTimer = null;
      const retryBtn = document.getElementById('cloud-tv-retry');
      const statusEl = document.getElementById('cloud-tv-status');
      const codeEl = document.getElementById('cloud-tv-code');
      const qrEl = document.getElementById('cloud-tv-qr');
      retryBtn?.classList.add('hidden');
      if (statusEl) statusEl.textContent = tr('Creating sign-in code…');

      try {
        const started = await callCloud('auth', 'deviceStart', { deviceName: 'Android TV' });
        if (!alive || !document.getElementById('cloud-tv-signin-root')) { clearActiveUiTimer(); return; }
        if (codeEl) codeEl.textContent = started.formattedCode || formatTvCode(started.userCode);
        fillQr(qrEl, started.qrUri || started.verificationUri, { margin: 12, fallback: icon('scan') });
        if (statusEl) statusEl.textContent = tr('Waiting for approval from your phone…');

        const pollEveryMs = Math.min(1500, Math.max(1000, (Number(started.interval) || 1) * 1000));
        const scheduleNextPoll = () => {
          if (!alive || !document.getElementById('cloud-tv-signin-root')) {
            clearActiveUiTimer();
            return;
          }
          pollTimer = setTimeout(async () => {
            if (!alive || !document.getElementById('cloud-tv-signin-root')) {
              clearActiveUiTimer();
              return;
            }
            try {
              const poll = await callCloud('auth', 'devicePoll', { deviceCode: started.deviceCode });
              if (!alive || !document.getElementById('cloud-tv-signin-root')) return;
              if (poll?.status === 'approved' && poll?.user) {
                clearActiveUiTimer();
                if (qrEl) qrEl.innerHTML = '<span class="player-spinner"></span>';
                if (statusEl) statusEl.textContent = tr('Approved! Signing you in…');
                void finishSignIn(poll, { awaitSync: false });
                openAccountDialog();
                return;
              }
              if (poll?.status === 'expired') {
                clearTimeout(pollTimer);
                pollTimer = null;
                if (statusEl) statusEl.textContent = tr('Code expired. Generate a new code.');
                retryBtn?.classList.remove('hidden');
                return;
              }
            } catch {
              // Keep polling quietly on brief network hiccups
            }
            scheduleNextPoll();
          }, pollEveryMs);
        };
        scheduleNextPoll();
      } catch (error) {
        if (!alive) return;
        if (statusEl) statusEl.textContent = error.message || tr('Could not reach Breeze Cloud right now.');
        if (qrEl) qrEl.innerHTML = icon('cloud');
        retryBtn?.classList.remove('hidden');
      }
    };

    document.getElementById('cloud-tv-retry').onclick = () => startDeviceFlow();
    document.getElementById('cloud-tv-email').onclick = () => {
      clearActiveUiTimer();
      openPhoneAuthDialog({ allowTvBack: true });
    };
    startDeviceFlow();
  }

  function openPhoneAuthDialog({ mode = 'login', afterAuth = null, allowTvBack = false, inviteCode = '' } = {}) {
    clearActiveUiTimer();
    let activeTab = mode === 'register' ? 'register' : 'login';
    const configured = status.configured || !!transport;

    openModal(tr('Breeze account'), `
      <div class="cloud-account-shell" id="cloud-auth-root">
        <div class="cloud-offline-note">
          ${icon('cloud')}
          <div>
            <strong>${esc(tr('Optional cloud sync'))}</strong>
            <p>${esc(tr('Optional. Breeze works completely offline without an account. Sign in only if you want to sync playlists, likes, podcasts, and preferences across devices.'))}</p>
          </div>
        </div>
        ${usernameButton()}
        ${clearHistoryButton()}
        ${!configured ? `
          <div class="notice" id="cloud-not-configured">
            <strong>${esc(tr('Cloud server not linked yet'))}</strong>
            <p>${esc(tr('This offline build does not have a Breeze Cloud URL configured yet. Your local playlists, preferences, and downloads continue working on this device.'))}</p>
          </div>
        ` : `
          <div class="cloud-auth-tabs" role="tablist">
            <button type="button" role="tab" id="cloud-tab-login" aria-selected="${activeTab === 'login'}" class="${activeTab === 'login' ? 'active' : ''}">${esc(tr('Sign in'))}</button>
            <button type="button" role="tab" id="cloud-tab-register" aria-selected="${activeTab === 'register'}" class="${activeTab === 'register' ? 'active' : ''}">${esc(tr('Create account'))}</button>
          </div>
          ${status.googleEnabled && !television ? `
            <button type="button" class="button secondary cloud-google-button" id="cloud-google-btn">
              <span>${esc(tr('Continue with Google'))}</span>
            </button>
            <p class="form-hint ${activeTab === 'register' ? '' : 'hidden'}" id="cloud-google-invite-hint">${esc(tr('New to Breeze? Enter your invite code below first, then continue with Google.'))}</p>
            <p class="form-hint hidden" id="cloud-google-waiting">${esc(tr('Finish signing in inside your browser and return to Breeze…'))}</p>
          ` : ''}
          <form id="cloud-auth-form">
            <label class="field ${activeTab === 'register' ? '' : 'hidden'}" id="cloud-invite-field">${esc(tr('Invite code'))}
              <input id="cloud-invite-code" type="text" maxlength="300" autocomplete="off" autocapitalize="characters" spellcheck="false" value="${esc(inviteCode)}" placeholder="K7NP-4X2M">
              <span class="form-hint">${esc(tr('Breeze accounts are invite-only. Paste the invite link or code you received.'))}</span>
            </label>
            <label class="field ${activeTab === 'register' ? '' : 'hidden'}" id="cloud-name-field">${esc(tr('Display name'))}
              <input id="cloud-display-name" type="text" maxlength="40" autocomplete="nickname" value="${esc(getUsername())}" placeholder="${esc(tr('Your name'))}">
            </label>
            <label class="field">${esc(tr('Email'))}
              <input id="cloud-email" type="email" maxlength="254" autocomplete="email" placeholder="you@example.com" required>
            </label>
            <label class="field">${esc(tr('Password'))}
              <input id="cloud-password" type="password" minlength="8" maxlength="128" autocomplete="${activeTab === 'register' ? 'new-password' : 'current-password'}" placeholder="${esc(tr('At least 8 characters'))}" required>
            </label>
            <label class="field ${activeTab === 'register' ? '' : 'hidden'}" id="cloud-confirm-field">${esc(tr('Confirm password'))}
              <input id="cloud-password-confirm" type="password" minlength="8" maxlength="128" autocomplete="new-password">
            </label>
            <p class="form-hint ${activeTab === 'register' ? '' : 'hidden'}" id="cloud-register-codes-note">${esc(tr("Breeze doesn't send emails. After you sign up you'll get backup codes. They're the only way to reset a forgotten password."))}</p>
            ${television ? '' : `<button type="button" class="cloud-link-button ${activeTab === 'login' ? '' : 'hidden'}" id="cloud-forgot-link">${esc(tr('Forgot password?'))}</button>`}
            <p class="cloud-form-error hidden" id="cloud-auth-error" role="alert"></p>
            <div class="modal-footer">
              ${allowTvBack ? `<button type="button" class="button secondary" id="cloud-back-tv">${esc(tr('Back to TV QR code'))}</button>` : ''}
              <button type="submit" class="button primary" id="cloud-auth-submit">${esc(tr(activeTab === 'register' ? 'Create account' : 'Sign in'))}</button>
            </div>
          </form>
        `}
      </div>
    `);

    bindLocalActions();
    if (!configured) return;

    const setTab = nextTab => {
      activeTab = nextTab;
      document.getElementById('cloud-tab-login')?.classList.toggle('active', nextTab === 'login');
      document.getElementById('cloud-tab-login')?.setAttribute('aria-selected', String(nextTab === 'login'));
      document.getElementById('cloud-tab-register')?.classList.toggle('active', nextTab === 'register');
      document.getElementById('cloud-tab-register')?.setAttribute('aria-selected', String(nextTab === 'register'));
      document.getElementById('cloud-name-field')?.classList.toggle('hidden', nextTab !== 'register');
      document.getElementById('cloud-invite-field')?.classList.toggle('hidden', nextTab !== 'register');
      document.getElementById('cloud-google-invite-hint')?.classList.toggle('hidden', nextTab !== 'register');
      document.getElementById('cloud-confirm-field')?.classList.toggle('hidden', nextTab !== 'register');
      document.getElementById('cloud-register-codes-note')?.classList.toggle('hidden', nextTab !== 'register');
      document.getElementById('cloud-forgot-link')?.classList.toggle('hidden', nextTab !== 'login');
      const pass = document.getElementById('cloud-password');
      if (pass) pass.setAttribute('autocomplete', nextTab === 'register' ? 'new-password' : 'current-password');
      const submit = document.getElementById('cloud-auth-submit');
      if (submit) submit.textContent = tr(nextTab === 'register' ? 'Create account' : 'Sign in');
      document.getElementById('cloud-auth-error')?.classList.add('hidden');
    };

    document.getElementById('cloud-tab-login').onclick = () => setTab('login');
    document.getElementById('cloud-tab-register').onclick = () => setTab('register');
    if (document.getElementById('cloud-back-tv')) {
      document.getElementById('cloud-back-tv').onclick = () => openTvSignInDialog();
    }
    const forgotLink = document.getElementById('cloud-forgot-link');
    if (forgotLink) forgotLink.onclick = () => openForgotPasswordDialog(document.getElementById('cloud-email')?.value.trim() || '');

    const errEl = document.getElementById('cloud-auth-error');
    const showError = msg => {
      if (!errEl) return;
      errEl.textContent = tr(msg);
      errEl.classList.remove('hidden');
    };

    const googleBtn = document.getElementById('cloud-google-btn');
    if (googleBtn) {
      googleBtn.onclick = async () => {
        googleBtn.disabled = true;
        errEl?.classList.add('hidden');
        try {
          awaitingGoogle = true;
          // A brand-new Google account needs the invite; existing accounts ignore it.
          const invite = activeTab === 'register' ? (document.getElementById('cloud-invite-code')?.value.trim() || '') : '';
          await callCloud('auth', 'googleStart', { deviceName: 'Android', ...(invite ? { inviteCode: invite } : {}) });
          document.getElementById('cloud-google-waiting')?.classList.remove('hidden');
        } catch (error) {
          awaitingGoogle = false;
          showError(error.message || tr('Could not start Google sign-in.'));
        } finally {
          googleBtn.disabled = false;
        }
      };
    }

    document.getElementById('cloud-auth-form').onsubmit = async e => {
      e.preventDefault();
      errEl?.classList.add('hidden');
      const email = document.getElementById('cloud-email')?.value.trim() || '';
      const password = document.getElementById('cloud-password')?.value || '';
      const displayName = document.getElementById('cloud-display-name')?.value.trim() || '';
      const inviteValue = document.getElementById('cloud-invite-code')?.value.trim() || '';
      if (activeTab === 'register' && !inviteValue) {
        showError('Enter the invite code or link you received.');
        return;
      }
      if (activeTab === 'register' && !displayName) {
        showError(tr('Enter a username of 1 to 40 characters.'));
        return;
      }
      if (activeTab === 'register' && password.length < 8) {
        showError(tr('Password must be between 8 and 128 characters.'));
        return;
      }
      if (activeTab === 'register' && password !== (document.getElementById('cloud-password-confirm')?.value || '')) {
        showError("The passwords don't match.");
        return;
      }
      const submitBtn = document.getElementById('cloud-auth-submit');
      if (submitBtn) submitBtn.disabled = true;
      try {
        const res = await callCloud('auth', activeTab, {
          email,
          password,
          ...(activeTab === 'register' && displayName ? { displayName } : {}),
          ...(activeTab === 'register' ? { inviteCode: inviteValue } : {}),
          deviceName: television ? 'Android TV' : 'Android',
          platform: television ? 'android-tv' : 'android-phone'
        });
        if (Array.isArray(res?.backupCodes) && res.backupCodes.length) {
          // A new account: show its backup codes first, while sync finishes in the background.
          finishSignIn(res);
          openBackupCodesScreen({
            codes: res.backupCodes,
            createdAt: res.backupCodesCreatedAt,
            email: res.user?.email || email,
            mode: 'new',
            onDone: typeof afterAuth === 'function' ? afterAuth : () => openAccountDialog()
          });
          return;
        }
        await finishSignIn(res);
        if (typeof afterAuth === 'function') afterAuth();
        else openAccountDialog();
      } catch (error) {
        showError(error.message || tr('Could not sign in right now.'));
      } finally {
        if (submitBtn) submitBtn.disabled = false;
      }
    };
  }

  /** Opens Create account with the invite from a breeze://invite or /i# link already filled in. */
  function openInviteSignup(code = '') {
    if (status.signedIn) {
      toast?.(tr('You already have a Breeze account on this device.'));
      openAccountDialog();
      return;
    }
    const clean = String(code || '').toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 8);
    openPhoneAuthDialog({ mode: 'register', inviteCode: clean.length === 8 ? `${clean.slice(0, 4)}-${clean.slice(4)}` : '' });
  }

  function openDevicesDialog() {
    clearActiveUiTimer();
    const platformName = p => (p === 'android-tv' ? 'Android TV' : p === 'windows' ? 'Windows PC' : 'Android Phone');
    const renderList = items => {
      const box = document.getElementById('cloud-devices-list');
      if (!box) return;
      if (!items.length) {
        box.innerHTML = `<p class="form-hint">${esc(tr('No signed-in devices found.'))}</p>`;
        return;
      }
      box.innerHTML = items.map(d => `
        <div class="cloud-device-row" data-device-id="${esc(d.id)}">
          <span class="cloud-device-icon">${icon('devices')}</span>
          <div class="cloud-device-copy">
            <strong>${esc(d.deviceName)}${d.current ? ` <em>(${esc(tr('This device'))})</em>` : ''}</strong>
            <small>${esc(platformName(d.platform))} · <span class="cloud-device-status ${d.online ? 'is-online' : ''}">${esc(tr(d.online ? 'Online' : 'Offline'))}</span></small>
          </div>
          <div class="cloud-device-actions">
            <button type="button" class="button ghost cloud-device-rename" data-rename-device="${esc(d.id)}" data-device-name="${esc(d.deviceName)}">${esc(tr('Rename'))}</button>
            ${d.current ? '' : `<button type="button" class="button ghost cloud-device-remove" data-remove-device="${esc(d.id)}">${esc(tr('Remove'))}</button>`}
          </div>
        </div>`).join('');
      box.querySelectorAll('[data-rename-device]').forEach(btn => {
        btn.onclick = () => {
          const id = btn.dataset.renameDevice;
          const prevName = btn.dataset.deviceName || '';
          openModal(tr('Rename device'), `
            <div class="cloud-account-shell" id="cloud-device-rename-root">
              <form id="cloud-device-rename-form">
                <label class="field">${esc(tr('Device name'))}<input id="cloud-device-name-input" maxlength="60" value="${esc(prevName)}" required></label>
                <div class="modal-footer">
                  <button type="button" class="button secondary" id="cloud-device-rename-back">${esc(tr('Back'))}</button>
                  <button type="submit" class="button primary">${esc(tr('Save'))}</button>
                </div>
              </form>
            </div>`);
          document.getElementById('cloud-device-rename-back').onclick = () => openDevicesDialog();
          document.getElementById('cloud-device-rename-form').onsubmit = async e => {
            e.preventDefault();
            const nextName = document.getElementById('cloud-device-name-input').value.trim();
            if (!nextName) return;
            try {
              await callCloud('auth', 'deviceRename', { deviceId: id, deviceName: nextName });
              toast?.(tr('Device renamed.'));
              openDevicesDialog();
            } catch (err) {
              toast?.(err.message || tr('Could not rename device.'), 'error');
            }
          };
        };
      });
      box.querySelectorAll('[data-remove-device]').forEach(btn => {
        btn.onclick = async () => {
          const id = btn.dataset.removeDevice;
          btn.disabled = true;
          try {
            await callCloud('auth', 'deviceRemove', { deviceId: id });
            toast?.(tr('Device removed.'));
            openDevicesDialog();
          } catch (err) {
            btn.disabled = false;
            toast?.(err.message || tr('Could not remove device.'), 'error');
          }
        };
      });
    };

    openModal(tr('Devices'), `
      <div class="cloud-account-shell" id="cloud-devices-root">
        <p class="form-hint">${esc(tr('Devices signed into your Breeze account can play and control your music from Play on.'))}</p>
        <div id="cloud-devices-list" class="cloud-devices-list"><span class="player-spinner"></span></div>
        <div class="modal-footer">
          <button type="button" class="button secondary" id="cloud-devices-back">${esc(tr('Back'))}</button>
        </div>
      </div>
    `);
    document.getElementById('cloud-devices-back').onclick = () => openAccountDialog();
    const load = ({ refresh = false } = {}) => callCloud('auth', 'devicesList')
      .then(res => {
        if (!document.getElementById('cloud-devices-root')) return;
        // 0.6.67: a refresh keeps the remote's place on the same device row and button.
        const focused = refresh ? document.activeElement?.closest?.('[data-rename-device],[data-remove-device]') : null;
        const focusSelector = focused ? (focused.dataset.renameDevice ? `[data-rename-device="${CSS.escape(focused.dataset.renameDevice)}"]` : `[data-remove-device="${CSS.escape(focused.dataset.removeDevice)}"]`) : '';
        renderList(res?.devices || []);
        if (focusSelector) document.querySelector(focusSelector)?.focus({ preventScroll: true });
      })
      .catch(err => {
        if (refresh) return;
        const box = document.getElementById('cloud-devices-list');
        if (box) box.innerHTML = `<p class="form-hint">${esc(err.message || tr('Could not load devices right now.'))}</p>`;
      });
    reloadDevices = () => load({ refresh: true });
    load();
  }

  /** 0.6.67: an open Devices list reloads when a device comes online, signs in or goes offline, instead of keeping
   *  the list it was opened with. Called with the live device roster's signature; repeated calls are coalesced. */
  function refreshDevicesDialog(signature = '') {
    if (signature === lastDevicesSignature) return;
    lastDevicesSignature = signature;
    if (typeof document === 'undefined' || !document.getElementById('cloud-devices-root') || !reloadDevices) return;
    clearTimeout(devicesRefreshTimer);
    devicesRefreshTimer = setTimeout(() => { if (document.getElementById('cloud-devices-root')) reloadDevices?.(); }, 600);
  }

  function openDialog() {
    if (status.signedIn) openAccountDialog();
    else if (television) openTvSignInDialog();
    else openPhoneAuthDialog();
  }

  return {
    getStatus,
    identityReady,
    getUsername,
    usernameChangeAfter,
    pendingUsername,
    saveUsername,
    start,
    syncNow,
    signOut,
    onLocalChange,
    onVisible,
    flushPassive,
    completeGoogleAuth,
    openDialog,
    openInviteSignup,
    openLinkTvDialog,
    callAuth: (action, payload = {}) => callCloud('auth', action, payload),
    refreshDevicesDialog,
    isAwaitingGoogle: () => awaitingGoogle
  };
}
