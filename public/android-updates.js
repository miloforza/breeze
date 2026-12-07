const RELEASES_URL = 'https://github.com/azrofrazar/breeze/releases';
const permissionTitle = 'Enable in-app updates?';
const permissionText = 'Breeze uses “Allow from this source” for official updates. Android will ask you to confirm each installation. Choose Manual updates to download updates yourself from GitHub.';
const offerTitle = 'A new Breeze version is available';

export function createAndroidUpdates({ $, tr, esc, modal, closeModal, action, nativeCall, canPrompt, television }) {
 let state = null;
 let started = false;
 let asked = false;
 const offered = new Set();

 function accept(next) {
  if (!next || next.type !== 'androidUpdates') return;
  state = next;
  if (started) {
   renderSettings();
   renderTransfer();
   maybeOffer();
  }
 }

 async function command(name, key) {
  accept(await nativeCall('androidUpdates', {action: name, key}));
 }

 function start() {
  started = true;
  command('status').catch(() => {});
 }

 function button(id, label, primary = false) {
  return '<button type="button" class="button ' + (primary ? 'primary' : 'secondary') +
   '" id="' + id + '">' + esc(tr(label)) + '</button>';
 }

 function openPreferences() {
  asked = true;
  modal(tr(permissionTitle), '<p>' + esc(tr(permissionText)) + '</p><div class="modal-footer android-update-modal-actions">' +
   button('update-pref-manual', 'Manual updates') + button('update-pref-android', 'Open Android settings', true) +
   '</div>');
  $('update-pref-manual').onclick = action(async () => {
   closeModal();
   await command('manual');
  });
  $('update-pref-android').onclick = action(async () => {
   closeModal();
   await command('settings');
  });
 }

 function openOffer(ready) {
  const key = state.key;
  const version = state.version;
  modal(tr(offerTitle), '<p>' + esc(tr('Breeze {version}', {version})) +
   '</p><div class="modal-footer android-update-modal-actions">' + button('update-offer-later', 'Later') +
   button('update-offer-action', ready ? 'Install update' : 'Update now', true) + '</div>');
  $('update-offer-later').onclick = closeModal;
  $('update-offer-action').onclick = action(async () => {
   if (!ready) offered.add(key + ':available');
   closeModal();
   if (!ready) openTransfer(version);
   await command(ready ? 'install' : 'download', key);
  });
 }

 function progressBar(id) {
  return '<progress id="' + id + '" class="android-update-progress" max="100" aria-label="' +
   esc(tr('Update download progress')) + '" hidden></progress>';
 }

 function progressLabel() {
  if (state.verifying || (state.status === 'downloading' && state.downloadTotal > 0 &&
      state.downloadBytes >= state.downloadTotal)) return tr('Verifying update…');
  if (state.status !== 'downloading') return '';
  return state.downloadTotal > 0 && state.downloadBytes > 0
   ? tr('Downloading update… {percent}%', {percent: Math.floor(100 * state.downloadBytes / state.downloadTotal)})
   : tr('Downloading update…');
 }

 function renderProgress(id) {
  const bar = $(id);
  if (!bar) return;
  bar.hidden = state.status !== 'downloading';
  if (state.downloadTotal > 0 && state.downloadBytes > 0) bar.value = 100 * state.downloadBytes / state.downloadTotal;
  else bar.removeAttribute('value');
 }

 function openTransfer(version) {
  modal(tr('Breeze {version}', {version}),
   '<p id="update-transfer-status" role="status">' + esc(tr('Downloading update…')) + '</p>' +
   progressBar('update-transfer-progress') + '<div class="modal-footer android-update-modal-actions">' +
   button('update-transfer-close', 'Continue listening') + '</div>');
  $('update-transfer-close').onclick = closeModal;
 }

 function renderTransfer() {
  const status = $('update-transfer-status');
  if (!state || !status) return;
  if (state.installerOpen || (state.status === 'ready' && !state.verifying)) {
   closeModal();
   return;
  }
  const error = ({
   integrity: 'The APK did not pass verification. Try downloading it again.',
   downloadFailed: 'The update could not be downloaded. Try again.',
  })[state.status];
  status.textContent = progressLabel() || tr(error || 'Downloading update…');
  renderProgress('update-transfer-progress');
 }

 function maybeOffer() {
  if (!state || !started || !state.promptReady || !canPrompt()) return;
  if (state.mode === 'unasked' && !asked) {
   openPreferences();
   return;
  }
  if (state.mode !== 'inApp' || !hasNewerAsset() || state.install || state.verifying || state.installerOpen) return;
  // Initial offers require a successful check in this session. An already downloaded file survives checks failing.
  const ready = state.status === 'ready';
  if (!ready && (state.status !== 'available' || state.check !== 'available')) return;
  const key = state.key + ':' + state.status + (ready ? ':' + (state.installerReturns || 0) : '');
  if (offered.has(key)) return;
  offered.add(key);
  openOffer(ready);
 }

 function hasNewerAsset() {
  return !!state?.key && state.versionCode > state.installedCode;
 }

 function settingsHtml() {
  return '<div id="android-update-settings"><p class="form-hint" id="android-update-mode"></p>' +
   '<p class="form-hint" id="android-update-status" role="status" hidden></p>' +
   progressBar('android-update-progress') +
   '<div class="settings-actions">' + button('android-update-check', 'Check for updates now') +
   button('android-update-preference', 'Update preferences') +
   button('android-update-action', 'Update now', true).replace('<button ', '<button hidden ') +
   button('android-update-github', 'Manual update on GitHub') + '</div>' +
   (television ? '<p class="form-hint" id="android-update-github-url">' + esc(RELEASES_URL) + '</p>' : '') + '</div>';
 }

 function bindSettings() {
  if (!$('android-update-settings')) return;
  $('android-update-check').onclick = action(() => command('check'));
  $('android-update-preference').onclick = openPreferences;
  $('android-update-github').onclick = action(() => nativeCall('openExternal', {url: RELEASES_URL}));
  $('android-update-action').onclick = action(() => command(state.status === 'ready' ? 'install' : 'download', state.key));
  renderSettings();
 }

 function renderSettings() {
  if (!state || !$('android-update-settings')) return;
  const inApp = state.mode === 'inApp';
  $('android-update-preference').textContent = tr(inApp ? 'Update preferences' : 'Enable in-app updates');
  $('android-update-mode').textContent = tr(inApp ? (state.permission ? 'In-app updates are enabled.'
   : 'Allow Breeze to install updates in Android settings.') : 'Download updates manually from GitHub.');
  const status = $('android-update-status');
  const progress = progressLabel();
  const label = state.check === 'checking' ? 'Checking for updates…' : ({
   settingsUnavailable: 'This device could not open Breeze’s Android install settings. Download the update from GitHub.',
   installerUnavailable: 'This device could not open the Android installer. Download the update from GitHub.',
  })[state.install] || (hasNewerAsset() && ({
   ready: 'Breeze {version} is ready to install.',
   available: 'Breeze {version} is available.',
   integrity: 'The APK did not pass verification. Try downloading it again.',
   downloadFailed: 'The update could not be downloaded. Try again.',
  })[state.status]) || ({
   current: 'Breeze is up to date.',
   installed: 'Breeze {version} is installed.',
   unavailable: 'The update feed is unavailable. Open GitHub to check manually.',
   limited: 'GitHub is limiting update checks. Try again later.',
   offline: 'Could not reach the update feed.',
   invalid: 'Breeze could not verify the release information.',
  })[state.check];
  status.hidden = !label && !progress;
  status.textContent = progress || (label ? tr(label, {version: state.version || state.installedVersion}) : '');
  renderProgress('android-update-progress');
  $('android-update-check').disabled = state.check === 'checking';
  const showManualUrl = !inApp || !state.permission
   || ['unavailable', 'limited', 'offline', 'invalid'].includes(state.check) || !!state.install;
  if ($('android-update-github-url')) $('android-update-github-url').hidden = !showManualUrl;
  const installButton = $('android-update-action');
  installButton.hidden = !inApp || !hasNewerAsset() || !['ready', 'available', 'integrity', 'downloadFailed'].includes(state.status);
  installButton.disabled = !!state.verifying || !!state.installerOpen;
  installButton.textContent = tr(state.status === 'ready' ? 'Install update' :
   state.status === 'available' ? 'Update now' : 'Retry download');
 }

 return {start, accept, maybeOffer, settingsHtml, bindSettings};
}
