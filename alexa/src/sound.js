/**
 * A test, to be taken out again: "teste de som" plays our own short sound four ways, to find out
 * why an Echo plays skills quieter than its own music. 1 is inside Alexa's speech, 2 to 4 are music:
 * as loud as our songs, much quieter, and loud again as MP3. Made with ffmpeg, no one's music.
 */
const files = {'1.mp3': 'audio/mpeg', '2.m4a': 'audio/mp4', '3.m4a': 'audio/mp4', '4.mp3': 'audio/mpeg'};
const source = 'https://raw.githubusercontent.com/miloforza/breeze/bb6ac047cee90345266bd99312ee3bbc192b2326/alexa/sound-test/';

/** Echos want the right type, which GitHub does not send. */
export async function sound(name) {
  if (!Object.hasOwn(files, name)) return new Response('Not found', {status: 404});
  const answer = await fetch(source + name, {cf: {cacheEverything: true, cacheTtl: 3600}});
  if (!answer.ok) return new Response('Not available', {status: 502});
  const bytes = await answer.arrayBuffer();
  return new Response(bytes, {headers: {'Content-Type': files[name], 'Content-Length': String(bytes.byteLength)}});
}

const names = Object.keys(files);
export const isSound = token => /^sound-\d$/.test(token);

function clip(origin, at) {
  return {token: `sound-${at + 1}`, url: `${origin}/sound/${names[at]}`, title: `Som ${at + 1}`, artist: 'Teste'};
}

export const first = origin => ({
  ssml: `Som um. <audio src="${origin}/sound/${names[0]}"/>`, song: clip(origin, 1),
});

/** The sound after the one with this token, if there is one. */
export function after(origin, token) {
  const at = Number(token.slice(-1));
  return at < names.length ? clip(origin, at) : null;
}
