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
    return {paired: await this.ctx.storage.get('key') !== undefined, connected: this.device() !== undefined};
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
    await this.ctx.storage.delete(['key', 'song']);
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

  /** Asks Breeze for a song: {song}, or {problem: 'asleep' | 'slow' | 'nothing'}. */
  async find(query) {
    const socket = this.device();
    if (!socket) return {problem: 'asleep'};
    const id = randomHex(8);
    let timer;
    const answer = await new Promise(resolve => {
      this.waiting.set(id, resolve);
      timer = setTimeout(resolve, patience, {problem: 'slow'});
      try {
        socket.send(JSON.stringify({type: 'find', id, query}));
      } catch {
        resolve({problem: 'asleep'});
      }
    });
    clearTimeout(timer);
    this.waiting.delete(id);
    if (answer.song) await this.ctx.storage.put('song', answer.song);
    return answer;
  }

  webSocketMessage(socket, text) {
    if (typeof text !== 'string' || text.length > 16384) return;
    let message;
    try {
      message = JSON.parse(text);
    } catch {
      return;
    }
    if (message?.type !== 'song') return;
    const resolve = this.waiting.get(message.id);
    if (!resolve) return;
    const url = audioUrl(message.url);
    resolve(url ? {
      song: {
        token: randomHex(8), url,
        title: String(message.title ?? '').slice(0, 200), artist: String(message.artist ?? '').slice(0, 200),
      },
    } : {problem: 'nothing'});
  }

  webSocketClose() {}
  webSocketError() {}

  /** The song to continue, and from where. */
  async song() {
    return await this.ctx.storage.get('song') ?? null;
  }

  /** What the Echo said about playing. Breeze shows it, so a failure can be understood. */
  async report(event) {
    const song = await this.song();
    if (song && song.token === event.token) {
      if (event.kind === 'PlaybackStopped') await this.ctx.storage.put('song', {...song, offset: event.offset});
      if (event.kind === 'PlaybackFinished') await this.ctx.storage.put('song', {...song, offset: 0});
    }
    try {
      this.device()?.send(JSON.stringify({type: 'report', ...event, title: song?.token === event.token ? song.title : ''}));
    } catch {
      // Breeze went away. Playing does not need it any more.
    }
  }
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
