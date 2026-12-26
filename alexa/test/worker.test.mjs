import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import test, {after, before} from 'node:test';
import {Miniflare, Response, convertV4MiniflareOptions} from 'miniflare';
import {amazon, message, skill} from './alexa.js';

const signer = amazon();
const source = name => readFileSync(new URL(`../src/${name}`, import.meta.url), 'utf8');
let mf;

before(async () => {
  mf = new Miniflare(convertV4MiniflareOptions({
    modules: [
      {type: 'ESModule', path: 'worker.js', contents: source('worker.js')},
      {type: 'ESModule', path: 'home.js', contents: source('home.js')},
      {type: 'ESModule', path: 'verify.js', contents: source('verify.js')},
      {type: 'ESModule', path: 'speech.js', contents: source('speech.js')},
      // The one thing the test changes: which root counts as Amazon's.
      {type: 'ESModule', path: 'roots.js', contents: `export const roots = [${JSON.stringify(signer.root)}];`},
    ],
    compatibilityDate: '2026-12-01',
    compatibilityFlags: ['nodejs_compat'],
    bindings: {SKILL_ID: skill},
    durableObjects: {HOMES: {className: 'Home', useSQLite: true}, CODES: {className: 'Codes', useSQLite: true}},
    outboundService: request => {
      const file = signer.serve(request.url);
      return file ? new Response(file) : new Response('', {status: 404});
    },
  }));
  await mf.ready;
});
after(() => mf.dispose());

const at = path => `http://breeze.test${path}`;

async function send(body, signing) {
  return mf.dispatchFetch(at('/alexa'), {method: 'POST', body, headers: signer.sign(body, signing)});
}
async function ask(request, options) {
  const answer = await send(message(request, options));
  assert.equal(answer.status, 200);
  return (await answer.json()).response;
}
const play = query => ({type: 'IntentRequest', intent: {name: 'PlayIntent', slots: {query: {value: query}}}});
const intent = name => ({type: 'IntentRequest', intent: {name}});
const spoken = response => response.outputSpeech?.ssml ?? '';

async function code(user) {
  return spoken(await ask(intent('PairIntent'), {user})).match(/>(\d{6})</)[1];
}
const enter = value => mf.dispatchFetch(at('/pair'), {method: 'POST', body: JSON.stringify({code: value})});

async function connect(token) {
  const answer = await mf.dispatchFetch(at('/device'), {headers: {Upgrade: 'websocket', Authorization: `Bearer ${token}`}});
  if (!answer.webSocket) return {status: answer.status};
  const socket = answer.webSocket, got = [], waiting = [];
  socket.addEventListener('message', ({data}) => {
    const value = JSON.parse(data);
    waiting.length ? waiting.shift()(value) : got.push(value);
  });
  const closed = new Promise(resolve => socket.addEventListener('close', event => resolve(event.code)));
  socket.accept();
  return {
    status: 101, closed, socket,
    next: () => got.length ? Promise.resolve(got.shift()) : new Promise(resolve => waiting.push(resolve)),
    send: value => socket.send(JSON.stringify(value)),
  };
}
async function paired(user) {
  const {token} = await (await enter(await code(user))).json();
  return {token, device: await connect(token)};
}
const url = 'https://rr1---sn-abc.googlevideo.com/videoplayback?itag=140&expire=1';

test('one song by voice, then stop and continue', async () => {
  const {device} = await paired('one');
  const answer = ask(play('marisa monte'), {user: 'one'});
  const question = await device.next();
  assert.equal(question.type, 'find');
  assert.equal(question.query, 'marisa monte');
  device.send({type: 'song', id: question.id, url, title: 'Ainda Bem', artist: 'Marisa & Monte'});
  const response = await answer;
  assert.match(spoken(response), /Tocando Ainda Bem, de Marisa &#38; Monte/);
  assert.equal(response.shouldEndSession, true);
  const {stream} = response.directives[0].audioItem;
  assert.equal(response.directives[0].type, 'AudioPlayer.Play');
  assert.equal(stream.url, url);
  assert.equal(stream.offsetInMilliseconds, 0);

  assert.deepEqual(await ask(intent('AMAZON.PauseIntent'), {user: 'one'}),
    {directives: [{type: 'AudioPlayer.Stop'}], shouldEndSession: true});
  assert.deepEqual(await ask({type: 'AudioPlayer.PlaybackStopped', token: stream.token, offsetInMilliseconds: 4200}, {user: 'one'}), {});
  const report = await device.next();
  assert.deepEqual([report.type, report.kind, report.offset, report.title], ['report', 'PlaybackStopped', 4200, 'Ainda Bem']);

  const resumed = await ask(intent('AMAZON.ResumeIntent'), {user: 'one'});
  assert.equal(resumed.directives[0].audioItem.stream.offsetInMilliseconds, 4200);
});

test('Breeze hears why the Echo could not play', async () => {
  const {device} = await paired('failing');
  assert.deepEqual(await ask({
    type: 'AudioPlayer.PlaybackFailed', token: 'x',
    error: {type: 'MEDIA_ERROR_INVALID_REQUEST', message: '403'}, currentPlaybackState: {offsetInMilliseconds: 0},
  }, {user: 'failing'}), {});
  assert.equal((await device.next()).error, 'MEDIA_ERROR_INVALID_REQUEST: 403');
});

test('says so when Breeze is closed, silent, or finds nothing', async () => {
  const {device} = await paired('quiet');
  const slow = await ask(play('a'), {user: 'quiet'});
  assert.match(spoken(slow), /demorou demais/);
  await device.next();
  const nothing = ask(play('xyz <b>'), {user: 'quiet'});
  device.send({type: 'song', id: (await device.next()).id});
  assert.match(spoken(await nothing), /Não encontrei xyz &#60;b&#62;/);
  device.socket.close(1000);
  await device.closed;
  const away = await ask(play('a'), {user: 'quiet'});
  assert.match(spoken(away), /não está conectado.*>\d{6}</);
  assert.equal(away.shouldEndSession, false);
});

test('without a phone there is a code in every answer, and the old pairing holds until it is used', async () => {
  const user = 'lost';
  const {token, device} = await paired(user);
  assert.match(spoken(await ask({type: 'LaunchRequest'}, {user})), /O que você quer ouvir/);
  device.socket.close(1000);
  await device.closed;
  const said = [];
  for (const request of [{type: 'LaunchRequest'}, intent('AMAZON.FallbackIntent'), play('a'), intent('PairIntent')]) {
    said.push(spoken(await ask(request, {user})).match(/>(\d{6})</)?.[1]);
  }
  assert.ok(said[0]);
  assert.equal(new Set(said).size, 1);
  assert.equal((await connect(token)).status, 101);
  assert.match(spoken(await ask({type: 'LaunchRequest'}, {user})), /O que você quer ouvir/);
  assert.equal((await enter(said[0])).status, 200);
  assert.equal((await connect(token)).status, 401);
});

test('the Echo is never sent anywhere but YouTube', async () => {
  const {device} = await paired('links');
  for (const bad of ['http://a.googlevideo.com/x', 'https://evil.example/x', 'https://googlevideo.com.evil.example/',
    'https://evil.example/.googlevideo.com', 'https://u@a.googlevideo.com/', 'https://a.googlevideo.com:8443/']) {
    const answer = ask(play('a'), {user: 'links'});
    device.send({type: 'song', id: (await device.next()).id, url: bad});
    assert.equal((await answer).directives, undefined, bad);
  }
});

test('a code works once, for its own account, and guessing ends it', async () => {
  const first = await code('codes');
  assert.equal((await enter(first)).status, 200);
  assert.equal((await enter(first)).status, 403);
  const second = await code('codes');
  for (let i = 0; i < 5; i++) assert.equal((await enter(second === '000000' ? '000001' : '000000')).status, 403);
  assert.equal((await enter(second)).status, 403);
  assert.equal((await enter('12345')).status, 400);
});

test('only the newest paired Breeze may connect', async () => {
  const old = await paired('pairs');
  const fresh = await paired('pairs');
  assert.equal(await old.device.closed, 4001);
  assert.equal((await connect(old.token)).status, 401);
  assert.equal(fresh.device.status, 101);
  assert.equal((await connect(`${'0'.repeat(64)}.x`)).status, 401);
  assert.equal((await connect('nonsense')).status, 401);
  const again = await connect(fresh.token);
  assert.equal(await fresh.device.closed, 4000);
  assert.equal(again.status, 101);
});

test('one account cannot use the Breeze of another', async () => {
  await paired('mine');
  assert.match(spoken(await ask(play('a'), {user: 'somebody else'})), /digite este código/);
});

test('refuses what Amazon did not sign for this skill', async () => {
  const good = message(play('a'));
  assert.equal((await send(good)).status, 200);
  assert.equal((await mf.dispatchFetch(at('/alexa'), {method: 'POST', body: good})).status, 400);
  const headers = signer.sign(good);
  assert.equal((await mf.dispatchFetch(at('/alexa'), {method: 'POST', body: good.replace('"a"', '"b"'), headers})).status, 400);
  assert.equal((await send(message(play('a'), {application: 'another'}))).status, 400);
  assert.equal((await send(message(play('a'), {at: Date.now() - 200_000}))).status, 400);
  assert.equal((await send(message(play('a'), {at: Date.now() + 200_000}))).status, 400);
  for (const chain of ['other', 'fake', 'nested']) assert.equal((await send(good, {chain})).status, 400, chain);
  for (const address of ['http://s3.amazonaws.com/echo.api/good.pem', 'https://s3.amazonaws.com/EcHo.aPi/good.pem',
    'https://evil.example/echo.api/good.pem', 'https://s3.amazonaws.com:563/echo.api/good.pem',
    'https://s3.amazonaws.com/echo.api/../bucket/good.pem', '']) {
    assert.equal((await send(good, {url: address})).status, 400, address);
  }
});

test('a phone that disconnects is forgotten, but an earlier one cannot disconnect the next', async () => {
  const forget = token => mf.dispatchFetch(at('/forget'), {method: 'POST', headers: token && {Authorization: `Bearer ${token}`}});
  const first = await paired('leaver');
  const second = await paired('leaver');
  assert.equal((await forget(first.token)).status, 401);
  assert.equal((await forget()).status, 401);
  assert.match(spoken(await ask({type: 'LaunchRequest'}, {user: 'leaver'})), /O que você quer ouvir/);
  assert.equal((await forget(second.token)).status, 204);
  assert.equal(await second.device.closed, 4001);
  assert.match(spoken(await ask({type: 'LaunchRequest'}, {user: 'leaver'})), />\d{6}</);
  assert.equal((await connect(second.token)).status, 401);
});

/** A Breeze that finds everything, except the songs in `bad`. */
async function player(user, {count = 4, bad = []} = {}) {
  const {device} = await paired(user), asked = [];
  const id = n => `track-${String(n).padStart(5, '0')}`;
  const link = (n, life = 6 * 3600) => `https://a.googlevideo.com/videoplayback?id=${id(n)}&expire=${Math.floor(Date.now() / 1000) + life}`;
  (async () => {
    for (;;) {
      const message = await device.next();
      asked.push(message);
      if (message.type === 'find') device.send({type: 'song', id: message.id, track: id(0), title: 'Song 0', artist: 'A', url: link(0)});
      if (message.type === 'link') {
        const n = Number(message.track.slice(6));
        device.send({type: 'song', id: message.id, ...(!bad.includes(n) && {url: link(n)})});
      }
      if (message.type === 'more') {
        const last = Number(message.track.slice(6));
        device.send({type: 'queue', id: message.id, items: Array.from({length: Math.max(1, count - last + 1)}, (_, i) => ({
          track: id(last + i), title: `Song ${last + i}`, artist: 'A',
        }))});
      }
    }
  })();
  const say = request => ask(request, {user});
  const event = (kind, token, rest) => say({type: `AudioPlayer.${kind}`, token, offsetInMilliseconds: 0, ...rest});
  const which = response => Number(response.directives?.[0]?.audioItem?.stream.url.match(/id=track-(\d+)/)?.[1] ?? -1);
  const token = response => response.directives[0].audioItem.stream.token;
  const settle = () => new Promise(resolve => setTimeout(resolve, 200));
  const first = await say(play('a'));
  await settle();
  return {device, asked, say, event, which, token, settle, first};
}

test('goes on to the next song by itself, even with the phone gone', async () => {
  const {device, asked, event, which, token, settle, first} = await player('radio');
  assert.equal(which(first), 0);
  await event('PlaybackStarted', token(first));
  await settle();
  assert.equal(asked.filter(message => message.type === 'more' && message.title === 'Song 0').length, 1);
  device.socket.close(1000);
  await device.closed;
  const second = await event('PlaybackNearlyFinished', token(first));
  assert.equal(which(second), 1);
  assert.equal(second.outputSpeech, undefined);
  assert.equal(second.directives[0].playBehavior, 'ENQUEUE');
  assert.equal(second.directives[0].audioItem.stream.expectedPreviousToken, token(first));
  await event('PlaybackFinished', token(first));
  await event('PlaybackStarted', token(second));
  const third = await event('PlaybackNearlyFinished', token(second));
  assert.equal(which(third), 2);
  await event('PlaybackStarted', token(third));
  // Only so many are ready. The music ends, without a fuss.
  assert.deepEqual(await event('PlaybackNearlyFinished', token(third)), {});
});

test('next and previous, by voice', async () => {
  const {say, event, which, token, settle, first} = await player('voice', {count: 3});
  await event('PlaybackStarted', token(first));
  const second = await say(intent('AMAZON.NextIntent'));
  assert.equal(which(second), 1);
  assert.equal(second.directives[0].playBehavior, 'REPLACE_ALL');
  assert.equal(second.outputSpeech, undefined);
  // The old song stops because of it, which must not move the new one.
  await event('PlaybackStopped', token(first), {offsetInMilliseconds: 5000});
  await event('PlaybackStarted', token(second));
  await settle();
  await event('PlaybackStopped', token(second), {offsetInMilliseconds: 7000});
  const resumed = await say(intent('AMAZON.ResumeIntent'));
  assert.deepEqual([which(resumed), resumed.directives[0].audioItem.stream.offsetInMilliseconds], [1, 7000]);
  assert.equal(which(await say(intent('AMAZON.PreviousIntent'))), 0);
  // Before the first there is only the first, from the start.
  const again = await say(intent('AMAZON.PreviousIntent'));
  assert.deepEqual([which(again), again.directives[0].audioItem.stream.offsetInMilliseconds], [0, 0]);
  for (const n of [1, 2, 3]) assert.equal(which(await say(intent('AMAZON.NextIntent'))), n);
  assert.match(spoken(await say(intent('AMAZON.NextIntent'))), /Ainda não tenho a próxima/);
});

test('leaves out songs that cannot be played, and gives up when none can', async () => {
  const {event, which, token, settle, first} = await player('broken', {count: 9, bad: [1, 3]});
  await event('PlaybackStarted', token(first));
  await settle();
  const failed = {error: {type: 'MEDIA_ERROR_UNKNOWN', message: 'x'}};
  // One fetched ahead fails while the song before it still plays.
  const second = await event('PlaybackNearlyFinished', token(first));
  assert.equal(which(second), 2);
  const other = await event('PlaybackFailed', token(second), {...failed, currentPlaybackState: {token: token(first), playerActivity: 'PLAYING'}});
  assert.equal(which(other), 4);
  assert.equal(other.directives[0].audioItem.stream.expectedPreviousToken, token(first));
  await event('PlaybackStarted', token(other));
  const next = await event('PlaybackFailed', token(other), failed);
  assert.deepEqual([which(next), next.directives[0].playBehavior], [5, 'REPLACE_ALL']);
  await event('PlaybackStarted', token(next));
  assert.deepEqual(await event('PlaybackFailed', token(next), failed), {});
});

test('a link that has run out is asked for again', async () => {
  const {device} = await paired('old link');
  const answer = ask(play('a'), {user: 'old link'});
  const old = `https://a.googlevideo.com/x?expire=${Math.floor(Date.now() / 1000) + 60}`;
  device.send({type: 'song', id: (await device.next()).id, track: 'aaaaaaaaaaa', title: 'T', artist: 'A', url: old});
  await answer;
  assert.equal((await device.next()).type, 'more');
  const resumed = ask(intent('AMAZON.ResumeIntent'), {user: 'old link'});
  const question = await device.next();
  assert.deepEqual([question.type, question.track], ['link', 'aaaaaaaaaaa']);
  device.send({type: 'song', id: question.id, url});
  assert.equal((await resumed).directives[0].audioItem.stream.url, url);
});
