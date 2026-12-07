import assert from 'node:assert/strict';
import test from 'node:test';
import {createAndroidUpdates} from '../public/android-updates.js';
import {validateState} from '../public/domain.js';

function fixture(mode = 'unasked') {
 const nodes = new Map();
 const calls = [];
 const dialogs = [];
 let active = false;
 let state = {type: 'androidUpdates', mode, permission: false, check: 'idle', status: 'idle',
  promptReady: true, installedCode: 89, versionCode: 90};
 const mount = html => {
  nodes.clear();
  for (const [, id] of html.matchAll(/id="([^"]+)"/g)) nodes.set(id, {removeAttribute(name) { delete this[name]; }});
 };
 const updates = createAndroidUpdates({
  $: id => nodes.get(id), tr: message => message, esc: String,
  modal: (title, html) => { active = true; dialogs.push({title, html}); mount(html); },
  closeModal: () => { active = false; nodes.clear(); },
  action: fn => fn, canPrompt: () => !active, television: true,
  nativeCall: async (name, payload) => {
   calls.push({name, ...payload});
   if (payload.action === 'manual') state = {...state, mode: 'manual'};
   if (payload.action === 'settings') state = {...state, mode: 'inApp'};
   return state;
  },
 });
 return {
  updates, calls, dialogs, click: id => nodes.get(id).onclick(),
  hidden: id => nodes.get(id).hidden,
  value: id => nodes.get(id).value,
  settings() { active = true; mount(updates.settingsHtml()); updates.bindSettings(); },
  update(value) { state = {...state, ...value}; updates.accept(state); },
 };
}

test('declining the first prompt retains an Updates settings control and permits later opt-in', async () => {
 const f = fixture();
 f.updates.start();
 await Promise.resolve();
 assert.equal(f.dialogs[0].title, 'Enable in-app updates?');
 assert.match(f.dialogs[0].html, /Manual updates/);
 assert.match(f.dialogs[0].html, /Open Android settings/);
 await f.click('update-pref-manual');
 f.settings();
 await f.click('android-update-preference');
 await f.click('update-pref-android');
 assert.deepEqual(f.calls.map(call => call.action), ['status', 'manual', 'settings']);
});

test('Later makes no transfer and an already downloaded update offers installation', async () => {
 const f = fixture('inApp');
 f.updates.start();
 await Promise.resolve();
 f.update({permission: true, status: 'available', check: 'available', key: '89-key', version: '0.6.79'});
 assert.match(f.dialogs.at(-1).html, /Update now/);
 f.click('update-offer-later');
 assert.equal(f.calls.length, 1);
 f.update({status: 'ready'});
 assert.match(f.dialogs.at(-1).html, /Install update/);
 await f.click('update-offer-action');
 assert.deepEqual(f.calls.map(call => call.action), ['status', 'install']);
});

test('manual checks use the native force-check action and keep the GitHub manual route', async () => {
 const f = fixture('manual');
 f.updates.start();
 await Promise.resolve();
 f.settings();
 await f.click('android-update-check');
 await f.click('android-update-github');
 assert.deepEqual(f.calls.at(-2), {name: 'androidUpdates', action: 'check', key: undefined});
 assert.equal(f.calls.at(-1).url, 'https://github.com/azrofrazar/breeze/releases');
});

test('enabled updates distinguish the in-app download from the manual GitHub action', async () => {
 const f = fixture('inApp');
 f.updates.start();
 await Promise.resolve();
 f.settings();
 f.update({permission: true, status: 'available', check: 'available', key: '90-key', version: '0.6.80'});
 assert.equal(f.hidden('android-update-action'), false);
 assert.match(f.updates.settingsHtml(), />Manual update on GitHub</);
 await f.click('android-update-action');
 assert.equal(f.calls.at(-1).action, 'download');
 await f.click('android-update-github');
 assert.equal(f.calls.at(-1).url, 'https://github.com/azrofrazar/breeze/releases');
});

test('download progress is visible and retry disappears once that version is installed', async () => {
 const f = fixture('inApp');
 f.updates.start();
 await Promise.resolve();
 f.settings();
 f.update({permission: true, status: 'downloading', key: '90-key', downloadBytes: 40, downloadTotal: 100});
 assert.equal(f.hidden('android-update-progress'), false);
 assert.equal(f.value('android-update-progress'), 40);
 f.update({status: 'integrity', installedCode: 90});
 assert.equal(f.hidden('android-update-action'), true);
 assert.equal(f.hidden('android-update-progress'), true);
});

test('Android restores playlists without bundled demos and preserves real recordings and duplicates', () => {
 const studio = {id:'first-light', title:'First light', source:'local-demo'};
 const real = {id:'Abcdefgh123', title:'Saved track', source:'youtube'};
 const backup = {version:1, playlists:[{id:'p1', name:'Keep', tracks:[real, studio, real]}],
  knownTracks:[studio, real], history:[studio, real]};
 globalThis.MeloNative = {};
 try {
  const restored = validateState(backup);
  assert.deepEqual(restored.playlists[0].tracks.map(track => track.id), [real.id, real.id]);
  assert.deepEqual(restored.history.map(track => track.id), [real.id]);
  assert.deepEqual(restored.knownTracks.map(track => track.id), [real.id]);
 } finally {
  delete globalThis.MeloNative;
 }
 assert.equal(validateState(backup).playlists[0].tracks[1].id, studio.id);
});
