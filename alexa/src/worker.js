import {Home, Codes} from './home.js';
import {Refused, readAlexa} from './verify.js';
import {speech} from './speech.js';

export {Home, Codes};

const homeName = /^[0-9a-f]{64}$/;

export default {
  async fetch(request, env) {
    const {pathname} = new URL(request.url);
    if (pathname === '/alexa' && request.method === 'POST') return alexa(request, env);
    if (pathname === '/pair' && request.method === 'POST') return pair(request, env);
    if (pathname === '/forget' && request.method === 'POST') return forget(request, env);
    if (pathname === '/device' && request.headers.get('Upgrade') === 'websocket') return device(request, env);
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

async function alexa(request, env) {
  let message;
  try {
    message = await readAlexa(request, {skillId: env.SKILL_ID});
  } catch (error) {
    console.warn('Refused:', error instanceof Refused ? error.message : 'unreadable request');
    return new Response('Bad request', {status: 400});
  }
  try {
    return Response.json({version: '1.0', response: await answer(message, env)});
  } catch (error) {
    console.error('Failed:', error?.stack ?? error);
    const silent = message.request.type.startsWith('AudioPlayer.');
    return Response.json({version: '1.0', response: silent ? {} : say(speech.broken)});
  }
}

function say(ssml, {ask = false, directives} = {}) {
  return {
    outputSpeech: {type: 'SSML', ssml: `<speak>${ssml}</speak>`},
    ...(ask && {reprompt: {outputSpeech: {type: 'SSML', ssml: `<speak>${speech.unclear}</speak>`}}}),
    ...(directives && {directives}),
    shouldEndSession: !ask,
  };
}

function play(song) {
  return {
    type: 'AudioPlayer.Play',
    playBehavior: 'REPLACE_ALL',
    audioItem: {
      stream: {token: song.token, url: song.url, offsetInMilliseconds: song.offset ?? 0},
      metadata: {title: song.title, subtitle: song.artist},
    },
  };
}

const stop = {directives: [{type: 'AudioPlayer.Stop'}], shouldEndSession: true};

async function answer(message, env) {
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
    await home.report(event);
    return {};
  }
  if (request.type !== 'LaunchRequest' && request.type !== 'IntentRequest') return {};

  const intent = request.intent?.name;
  if (['AMAZON.PauseIntent', 'AMAZON.StopIntent', 'AMAZON.CancelIntent'].includes(intent)) return stop;
  const code = () => env.CODES.getByName('codes').make(name);
  // Maybe the phone is only offline, maybe it was disconnected. The code covers both: the pairing
  // there is stays good until the code is used. Open, so that the next words still come here.
  const asleep = async () => say(speech.asleep(await code()), {ask: true});
  const {paired, connected} = await home.status();
  if (intent === 'PairIntent' || !paired) return say(speech.code(await code()));

  switch (intent) {
    case 'PlayIntent': {
      const query = (request.intent.slots?.query?.value ?? '').trim().slice(0, 200);
      if (!query) return say(speech.unclear, {ask: true});
      const {song, problem} = await home.find(query);
      if (song) return say(speech.playing(song.title, song.artist), {directives: [play(song)]});
      if (problem === 'asleep') return asleep();
      return say(problem === 'nothing' ? speech.nothing(query) : speech[problem]);
    }
    case 'AMAZON.ResumeIntent': {
      const song = await home.song();
      return song ? {directives: [play(song)], shouldEndSession: true} : say(speech.noResume, {ask: true});
    }
    case 'AMAZON.StartOverIntent': {
      const song = await home.song();
      return song ? {directives: [play({...song, offset: 0})], shouldEndSession: true} : say(speech.noResume, {ask: true});
    }
    case 'AMAZON.HelpIntent': return say(speech.help, {ask: true});
    case 'AMAZON.NextIntent':
    case 'AMAZON.PreviousIntent': return say(speech.oneSong);
    // "Abre o Breeze", said again while it is open, ends up as something not understood.
    case 'AMAZON.FallbackIntent':
    case undefined: return connected ? say(speech.welcome, {ask: true}) : asleep();
    default: return connected ? say(speech.unclear, {ask: true}) : asleep();
  }
}
