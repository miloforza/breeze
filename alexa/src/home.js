import {DurableObject} from 'cloudflare:workers';

/** Alexa gives a skill about eight seconds in all. */
const patience = 6500;

async function digest(text) {
  return Buffer.from(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text))).toString('hex');
}

export function randomHex(bytes) {
  return Buffer.from(crypto.getRandomValues(new Uint8Array(bytes))).toString('hex');
}

/** The Echo may only be sent to YouTube's audio servers, whatever a device answers. */
export function audioUrl(text) {
  try {
    const url = new URL(text);
    return url.protocol === 'https:' && url.port === '' && !url.username && !url.password &&
      url.hostname.endsWith('.googlevideo.com') ? url.href : null;
  } catch {
    return null;
  }
}

/** One Alexa account: its paired Breeze, and the song its Echo plays. */
export class Home extends DurableObject {
  /** Questions Breeze has not answered yet. Waiting for one keeps this object in memory. */
  waiting = new Map();

  constructor(state, env) {
    super(state, env);
    // Answered by Cloudflare itself, so an idle phone costs nothing.
    state.setWebSocketAutoResponse(new WebSocketRequestResponsePair('ping', 'pong'));
  }

  async status() {
    const stored = await this.ctx.storage.get(['key', 'simple']);
    return {
      paired: stored.has('key'), connected: this.device() !== undefined,
      simple: (stored.get('simple') ?? 0) > Date.now(),
    };
  }

  /** Alexa refused the open question, which an older model of the skill does not know. Tried again later. */
  async simple(yes) {
    if (yes) await this.ctx.storage.put('simple', Date.now() + 2 * 60_000);
    else await this.ctx.storage.delete('simple');
  }

  /** Lets one Breeze in. The one paired before is out from then on. */
  async pair() {
    const secret = randomHex(32);
    await this.ctx.storage.put('key', await digest(secret));
    for (const socket of this.ctx.getWebSockets()) socket.close(4001, 'Another Breeze was paired');
    return secret;
  }

  async knows(secret) {
    const key = await this.ctx.storage.get('key');
    return key !== undefined && await digest(secret) === key;
  }

  /** Alexa offers a new code from then on. False for a phone that is not, or no longer, the paired one. */
  async forget(secret) {
    if (!await this.knows(secret)) return false;
    await this.ctx.storage.delete(['key', 'queue']);
    for (const socket of this.ctx.getWebSockets()) socket.close(4001, 'Disconnected');
    return true;
  }

  async fetch(request) {
    if (!await this.knows(request.headers.get('X-Breeze-Secret') ?? '')) return new Response('Not paired', {status: 401});
    // The newest connection counts: an older one may be a dead one nobody noticed yet.
    for (const socket of this.ctx.getWebSockets()) socket.close(4000, 'Connected again');
    const [client, server] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(server);
    server.serializeAttachment({since: Date.now()});
    return new Response(null, {status: 101, webSocket: client});
  }

  device() {
    return this.ctx.getWebSockets().filter(socket => socket.readyState === WebSocket.OPEN)
      .sort((a, b) => (b.deserializeAttachment()?.since ?? 0) - (a.deserializeAttachment()?.since ?? 0))[0];
  }

  /** Asks Breeze: {song}, or {problem: 'asleep' | 'slow' | 'nothing'}. */
  async ask(message, until) {
    const socket = this.device();
    if (!socket) return {problem: 'asleep'};
    const id = message.id ?? randomHex(8);
    let timer;
    const answer = await new Promise(resolve => {
      this.waiting.set(id, resolve);
      timer = setTimeout(resolve, Math.max(0, until - Date.now()), {problem: 'slow'});
      try {
        socket.send(JSON.stringify({...message, id}));
      } catch {
        resolve({problem: 'asleep'});
      }
    });
    clearTimeout(timer);
    this.waiting.delete(id);
    return answer;
  }

  /** Someone asked for a song. It starts a new queue; [prepare] gets what comes after it. */
  async find(query) {
    const id = randomHex(8);
    const {song, problem} = await this.ask({type: 'find', id, query}, Date.now() + patience);
    if (!song) return {problem};
    const item = {...song, token: randomHex(8)};
    // For an artist or a genre Breeze sends what follows right away.
    const {mix, items, ...first} = item;
    const queue = {id, index: 0, offset: 0, failures: 0, items: [first]};
    add(queue, items);
    await this.ctx.storage.put('queue', queue);
    return {song: {...first, mix}};
  }

  async queue() {
    return await this.ctx.storage.get('queue') ?? {id: '', index: 0, offset: 0, failures: 0, items: []};
  }

  /** Changes the queue as it is now, which may not be how it was before Breeze was asked. */
  async change(edit) {
    const queue = await this.queue();
    edit(queue);
    await this.ctx.storage.put('queue', queue);
  }

  /**
   * The song `by` places from the one with this token, or from the current one, with a link that
   * still works. {song} or {problem}, where 'end' means there is none. Songs without a link go.
   */
  async near(by, token) {
    const until = Date.now() + patience;
    for (;;) {
      const {index, items} = await this.queue();
      const from = token ? items.findIndex(item => item.token === token) : index;
      const item = from < 0 ? undefined : items[from + by];
      if (!item) return {problem: 'end'};
      if (!item.track || fresh(item.url)) return {song: item};
      const {song, problem} = await this.ask({type: 'link', track: item.track}, until);
      const gone = problem === 'nothing' || problem === 'busy' && (item.busy ?? 0) > 0;
      await this.change(queue => {
        const at = queue.items.findIndex(({token}) => token === item.token);
        if (at < 0) return;
        if (song) queue.items[at].url = song.url;
        else if (gone && by !== 0) drop(queue, at);
        else if (problem === 'busy') queue.items[at].busy = 1;
      });
      if (song) return {song: {...item, url: song.url}};
      if (!gone || by === 0) return {problem: problem === 'busy' ? 'slow' : problem};
    }
  }

  /** Next or previous, by voice. */
  async step(by) {
    const {song, problem} = await this.near(by);
    if (song) await this.change(queue => move(queue, song.token));
    return {song, problem};
  }

  /** The song with this token, or the current one, to say what it is. */
  async named(token) {
    const {index, items} = await this.queue();
    const song = items.find(item => item.token === token) ?? items[index];
    return song?.title ? {title: song.title, artist: song.artist} : null;
  }

  /** The song to continue, and from where. */
  async song() {
    const [{song, problem}, {offset}] = [await this.near(0), await this.queue()];
    return song ? {song: {...song, offset}} : {problem};
  }

  /** A song would not play. The one to try instead, unless several in a row failed. */
  async instead(token, playing) {
    let failures = 0;
    await this.change(queue => { failures = ++queue.failures; });
    if (failures > 2) return {problem: 'nothing'};
    // It may have been fetched ahead, while the one before it still plays.
    if (playing) await this.change(queue => drop(queue, queue.items.findIndex(item => item.token === token)));
    return this.near(1, playing || token);
  }

  /** Has links ready before they are needed, so that music goes on while the phone is away. */
  async prepare() {
    if (this.preparing) return this.preparing;
    this.preparing = (async () => {
      for (let by = 1; by <= ahead; by++) if ((await this.near(by)).problem) break;
      const {id, index, items} = await this.queue();
      const last = items.at(-1);
      if (!last?.track || items.length - index > 5) return;
      // Asked a moment ago: that answer is still on its way.
      if (this.asked?.track === last.track && Date.now() - this.asked.at < 20_000) return;
      this.asked = {track: last.track, at: Date.now()};
      this.device()?.send(JSON.stringify({type: 'more', id, track: last.track, title: last.title, artist: last.artist}));
    })().catch(() => {}).finally(() => { this.preparing = undefined; });
    return this.preparing;
  }

  async webSocketMessage(socket, data) {
    if (typeof data !== 'string' || data.length > 65536) return;
    let message;
    try {
      message = JSON.parse(data);
    } catch {
      return;
    }
    if (message?.type === 'queue') return this.extend(message);
    if (message?.type !== 'song') return;
    const url = audioUrl(message.url);
    this.waiting.get(message.id)?.(url ? {song: {...track(message), url, mix: text(message.mix), items: message.items}} : {problem: message.busy === true ? 'busy' : 'nothing'});
  }

  /** What Breeze would play next. Too late if something else was asked for meanwhile. */
  async extend({id, items}) {
    if (!Array.isArray(items) || (await this.queue()).id !== id) return;
    await this.change(queue => add(queue, items));
    await this.prepare();
  }

  webSocketClose() {}
  webSocketError() {}

  /** What the Echo said about playing. Breeze shows it, so a failure can be understood. */
  async report(event) {
    let song = {title: ''};
    await this.change(queue => {
      const at = queue.items.findIndex(item => item.token === event.token);
      if (at < 0) return;
      const {track, title, artist} = queue.items[at];
      song = {track, title, artist};
      if (event.kind === 'PlaybackStarted') move(queue, event.token, event.offset);
      // News of a song that has been left behind already no longer counts.
      if (event.token !== queue.items[queue.index].token) return;
      if (event.kind === 'PlaybackStopped') queue.offset = event.offset;
      if (event.kind === 'PlaybackStopped' && event.offset > 0) queue.failures = 0;
      if (event.kind === 'PlaybackFinished') queue.offset = queue.failures = 0;
    });
    try {
      this.device()?.send(JSON.stringify({type: 'report', ...event, ...song}));
    } catch {
      // Breeze went away. Playing does not need it any more.
    }
  }
}

/** How many songs have their link ready, and how many played ones stay for "previous". */
const ahead = 2, behind = 10;

const text = value => String(value ?? '').slice(0, 200);
const track = message => ({
  track: /^[\w-]{11}$/.test(message?.track) ? message.track : '', title: text(message?.title), artist: text(message?.artist),
});

/** YouTube's links say themselves until when they work. */
function fresh(url) {
  if (!url) return false;
  const until = Number(new URL(url).searchParams.get('expire'));
  return !until || until * 1000 > Date.now() + 15 * 60_000;
}

function add(queue, items) {
  if (!Array.isArray(items)) return;
  const known = new Set(queue.items.map(item => item.track));
  for (const item of items.slice(0, 50).map(track)) {
    if (!item.track || known.has(item.track) || queue.items.length >= 60) continue;
    known.add(item.track);
    queue.items.push({...item, token: randomHex(8)});
  }
}

function move(queue, token, offset = 0) {
  const at = queue.items.findIndex(item => item.token === token);
  if (at < 0) return;
  const old = Math.max(0, at - behind);
  queue.items.splice(0, old);
  queue.index = at - old;
  queue.offset = offset;
}

function drop(queue, at) {
  if (at < 0 || at === queue.index) return;
  queue.items.splice(at, 1);
  if (at < queue.index) queue.index--;
}

/** The codes Alexa has said and nobody has typed yet. */
export class Codes extends DurableObject {
  static life = 10 * 60_000;
  static tries = 5;

  async make(home) {
    const now = Date.now();
    const codes = await this.valid(now);
    // Someone may be typing the last one right now, so it is said again while there is time left.
    const last = Object.entries(codes).find(([, entry]) => entry.home === home && entry.until > now + Codes.life / 2);
    if (last) return last[0];
    for (const [code, entry] of Object.entries(codes)) if (entry.home === home) delete codes[code];
    let code;
    do {
      code = String(crypto.getRandomValues(new Uint32Array(1))[0] % 1_000_000).padStart(6, '0');
    } while (codes[code]);
    codes[code] = {home, until: now + Codes.life};
    await this.ctx.storage.put({codes, wrong: 0});
    return code;
  }

  /** The Alexa account a code was said to, once. A few wrong guesses end every code. */
  async take(code) {
    const codes = await this.valid(Date.now());
    const entry = Object.hasOwn(codes, code) ? codes[code] : null;
    if (entry) {
      delete codes[code];
      await this.ctx.storage.put('codes', codes);
      return entry.home;
    }
    const wrong = (await this.ctx.storage.get('wrong') ?? 0) + 1;
    await this.ctx.storage.put(wrong >= Codes.tries ? {codes: {}, wrong: 0} : {wrong});
    return null;
  }

  async valid(now) {
    const codes = await this.ctx.storage.get('codes') ?? {};
    return Object.fromEntries(Object.entries(codes).filter(([, entry]) => entry.until > now));
  }
}
