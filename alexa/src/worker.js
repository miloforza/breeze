import {Home, Codes} from './home.js';
import {Refused, readAlexa} from './verify.js';
import {speech} from './speech.js';
import * as test from './sound.js';
import {understand} from './words.js';

export {Home, Codes};

const homeName = /^[0-9a-f]{64}$/;

export default {
  async fetch(request, env, ctx) {
    const {pathname} = new URL(request.url);
    if (pathname === '/alexa' && request.method === 'POST') return alexa(request, env, ctx);
    if (pathname === '/pair' && request.method === 'POST') return pair(request, env);
    if (pathname === '/forget' && request.method === 'POST') return forget(request, env);
    if (pathname === '/device' && request.headers.get('Upgrade') === 'websocket') return device(request, env);
    if (pathname.startsWith('/sound/') && ['GET', 'HEAD'].includes(request.method)) return test.sound(pathname.slice(7));
    return new Response('Not found', {status: 404});
  },
};

/** Breeze sends the code Alexa said, and gets the token it connects with. */
async function pair(request, env) {
  const {code} = await request.json().catch(() => ({})) ?? {};
  if (typeof code !== 'string' || !/^\d{6}$/.test(code)) return Response.json({error: 'code'}, {status: 400});
  const home = await env.CODES.getByName('codes').take(code);
  if (!home) return Response.json({error: 'code'}, {status: 403});
  const secret = await env.HOMES.getByName(home).pair();
  return Response.json({token: `${home}.${secret}`});
}

function device(request, env) {
  const {home, secret} = token(request);
  if (!home) return new Response('Not paired', {status: 401});
  const headers = new Headers(request.headers);
  headers.delete('Authorization');
  headers.set('X-Breeze-Secret', secret);
  return env.HOMES.getByName(home).fetch(new Request(request, {headers}));
}

/** Breeze was disconnected on the phone. Only the phone that is paired can say so. */
async function forget(request, env) {
  const {home, secret} = token(request);
  const known = home && await env.HOMES.getByName(home).forget(secret);
  return new Response(null, {status: known ? 204 : 401});
}

function token(request) {
  const [home, secret] = (request.headers.get('Authorization') ?? '').replace(/^Bearer /, '').split('.');
  return homeName.test(home) && secret ? {home, secret} : {};
}

async function alexa(request, env, ctx) {
  let message;
  try {
    message = await readAlexa(request, {skillId: env.SKILL_ID});
  } catch (error) {
    console.warn('Refused:', error instanceof Refused ? error.message : 'unreadable request');
    return new Response('Bad request', {status: 400});
  }
  try {
    return Response.json({version: '1.0', response: await answer(message, env, ctx, new URL(request.url).origin)});
  } catch (error) {
    console.error('Failed:', error?.stack ?? error);
    const silent = message.request.type.startsWith('AudioPlayer.');
    return Response.json({version: '1.0', response: silent ? {} : say(speech.broken)});
  }
}

/** Makes the next words, whatever they are, the answer to "o que você quer ouvir?". */
const listen = {
  type: 'Dialog.ElicitSlot', slotToElicit: 'query',
  updatedIntent: {name: 'PlayIntent', confirmationStatus: 'NONE', slots: {query: {name: 'query', confirmationStatus: 'NONE'}}},
};

function say(ssml, {ask = false, directives} = {}) {
  return {
    outputSpeech: {type: 'SSML', ssml: `<speak>${ssml}</speak>`},
    ...(ask && {reprompt: {outputSpeech: {type: 'SSML', ssml: `<speak>${speech.unclear}</speak>`}}}),
    ...(directives && {directives}),
    shouldEndSession: !ask,
  };
}

/** Now, or right after the song with the token `after`. The only place that hands an Echo a link. */
function play(song, after) {
  return {
    type: 'AudioPlayer.Play',
    playBehavior: after ? 'ENQUEUE' : 'REPLACE_ALL',
    audioItem: {
      stream: {
        token: song.token, url: song.url, offsetInMilliseconds: song.offset ?? 0,
        ...(after && {expectedPreviousToken: after}),
      },
      metadata: {title: song.title, subtitle: song.artist},
    },
  };
}

const stop = {directives: [{type: 'AudioPlayer.Stop'}], shouldEndSession: true};

/** The answer to news from the player. It cannot speak there, and only some news may be answered. */
async function onward(request, home, ctx) {
  const {token = '', currentPlaybackState: now} = request;
  switch (request.type) {
    case 'AudioPlayer.PlaybackStarted':
      ctx.waitUntil(home.prepare());
      return {};
    case 'AudioPlayer.PlaybackNearlyFinished': {
      const {song} = await home.near(1, token);
      return song ? {directives: [play(song, token)]} : {};
    }
    case 'AudioPlayer.PlaybackFailed': {
      const playing = now?.playerActivity === 'PLAYING' && now.token !== token ? now.token : undefined;
      const {song} = await home.instead(token, playing);
      return song ? {directives: [play(song, playing)]} : {};
    }
    default: return {};
  }
}

async function answer(message, env, ctx, origin) {
  const {request} = message;
  // The account's id for this skill. Only its hash is kept.
  const user = (message.context?.System ?? message.session).user.userId;
  const name = Buffer.from(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(user))).toString('hex');
  const home = env.HOMES.getByName(name);

  if (request.type.startsWith('AudioPlayer.')) {
    const event = {
      kind: request.type.slice('AudioPlayer.'.length),
      token: request.token ?? '',
      offset: request.offsetInMilliseconds ?? request.currentPlaybackState?.offsetInMilliseconds ?? 0,
      error: request.error ? `${request.error.type}: ${request.error.message}`.slice(0, 500) : '',
    };
    // Whether an Echo could play is only ever said here. Which song it was stays out.
    console.log('Echo:', event.kind, event.offset, event.error.replace(/https?:\S+/g, '(link)'));
    if (test.isSound(event.token)) {
      const next = event.kind === 'PlaybackNearlyFinished' && test.after(origin, event.token);
      return next ? {directives: [play(next, event.token)]} : {};
    }
    await home.report(event);
    return onward(request, home, ctx);
  }
  if (request.type === 'SessionEndedRequest' && request.error) {
    console.warn('Alexa:', request.error.type, String(request.error.message).slice(0, 300));
    if (request.error.type === 'INVALID_RESPONSE') await home.simple(true);
    return {};
  }
  if (request.type !== 'LaunchRequest' && request.type !== 'IntentRequest') return {};

  let intent = request.intent?.name, query = '';
  if (intent === 'PlayIntent') {
    const words = understand((request.intent.slots?.query?.value ?? '').slice(0, 200));
    query = words.query;
    if (words.intent) intent = words.intent;
    // Only a model that knows the question sends this.
    if (request.dialogState) await home.simple(false);
  }
  if (['AMAZON.PauseIntent', 'AMAZON.StopIntent', 'AMAZON.CancelIntent'].includes(intent)) return stop;
  const code = () => env.CODES.getByName('codes').make(name);
  const {paired, connected, simple} = await home.status();
  // Maybe the phone is only offline, maybe it was disconnected. The code covers both: the pairing
  // there is stays good until the code is used. Open, so that the next words still come here.
  const asleep = async () => question(speech.asleep(await code()));
  const question = text => simple ? say(text === speech.welcome ? text + speech.example : text, {ask: true})
    : say(text, {ask: true, directives: [listen]});
  if (intent === 'PairIntent' || !paired) return say(speech.code(await code()));
  if (intent === 'SoundTest') {
    const {ssml, song} = test.first(origin);
    return say(ssml, {directives: [play(song)]});
  }
  if (intent === 'SongIntent') {
    // Without a word to the player: Alexa goes on with the music by herself after speaking.
    const song = await home.named(message.context?.AudioPlayer?.token);
    return song ? say(speech.song(song.title, song.artist)) : question(speech.noSong);
  }

  // Without a word: the music is the answer.
  const go = ({song, problem}, none) => {
    if (song) return {directives: [play(song)], shouldEndSession: true};
    if (problem === 'asleep') return asleep();
    return problem === 'slow' ? say(speech.slow) : question(none ?? speech.noNext);
  };
  const again = async () => {
    const {song, problem} = await home.song();
    return go({song: song && {...song, offset: 0}, problem}, speech.noResume);
  };

  switch (intent) {
    case 'PlayIntent': {
      if (!query) return question(speech.unclear);
      const {song, problem} = await home.find(query);
      if (song) {
        ctx.waitUntil(home.prepare());
        return say(song.mix ? speech.mix(song.mix) : speech.playing(song.title, song.artist), {directives: [play(song)]});
      }
      if (problem === 'asleep') return asleep();
      return problem === 'nothing' ? question(speech.nothing(query)) : say(speech[problem] ?? speech.slow);
    }
    case 'AMAZON.ResumeIntent': return go(await home.song(), speech.noResume);
    case 'AMAZON.StartOverIntent': return again();
    case 'AMAZON.HelpIntent': return question(speech.help);
    case 'AMAZON.NextIntent': return go(await home.step(1), speech.noNext);
    case 'AMAZON.PreviousIntent': {
      const before = await home.step(-1);
      return before.problem === 'end' ? again() : go(before);
    }
    // "Abre minha vitrola", said again while it is open, ends up as something not understood.
    case 'AMAZON.FallbackIntent':
    case 'LaunchRequest':
    case undefined: return connected ? question(speech.welcome) : asleep();
    default: return connected ? question(speech.unclear) : asleep();
  }
}
