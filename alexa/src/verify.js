import {X509Certificate, createVerify} from 'node:crypto';
import {roots} from './roots.js';

/** How old Amazon lets a request be. */
const tolerance = 150_000;
const trusted = roots.map(pem => new X509Certificate(pem));

/** The certificates that passed, by address. They are checked for age again on every use. */
const known = new Map();

export class Refused extends Error {}

/** Only Amazon can put a file where this address points. */
export function certificateUrl(text) {
  let url;
  try {
    url = new URL(text);
  } catch {
    throw new Refused('certificate address');
  }
  if (url.protocol !== 'https:' || url.hostname !== 's3.amazonaws.com' || url.port !== '' ||
      url.username || url.password || !url.pathname.startsWith('/echo.api/')) {
    throw new Refused('certificate address');
  }
  return url.href;
}

function current(certificate, now) {
  return Date.parse(certificate.validFrom) <= now && now <= Date.parse(certificate.validTo);
}

/** The signing certificate of a chain that starts at Alexa and ends at a root we trust. */
export function readChain(text, now) {
  const chain = (text.match(/-----BEGIN CERTIFICATE-----[^-]+-----END CERTIFICATE-----/g) ?? [])
    .slice(0, 6).map(pem => new X509Certificate(pem));
  const leaf = chain[0];
  if (!leaf) throw new Refused('no certificate');
  const names = (leaf.subjectAltName ?? '').split(',').map(name => name.trim());
  if (!names.includes('DNS:echo-api.amazon.com')) throw new Refused('certificate name');
  let last = leaf;
  for (const above of [...chain.slice(1), null]) {
    if (!current(last, now)) throw new Refused('certificate age');
    const root = trusted.find(r => current(r, now) && last.checkIssued(r) && last.verify(r.publicKey));
    if (root) return leaf;
    if (!above || !above.ca || !last.checkIssued(above) || !last.verify(above.publicKey)) break;
    last = above;
  }
  throw new Refused('certificate chain');
}

/**
 * Reads a request from Alexa, or throws [Refused] when Amazon did not sign it, it is old, or it is
 * for another skill. `skillId` may be several, with commas between them.
 */
export async function readAlexa(request, {skillId, now = Date.now(), load = fetch}) {
  if (!skillId) throw new Refused('no skill set up');
  const signature = request.headers.get('Signature-256');
  if (!signature) throw new Refused('no signature');
  const url = certificateUrl(request.headers.get('SignatureCertChainUrl') ?? '');
  const body = Buffer.from(await request.arrayBuffer());

  let leaf = known.get(url);
  if (!leaf || !current(leaf, now)) {
    const answer = await load(url);
    if (!answer.ok) throw new Refused('certificate missing');
    leaf = readChain(await answer.text(), now);
    if (known.size > 8) known.clear();
    known.set(url, leaf);
  }
  if (!createVerify('RSA-SHA256').update(body).verify(leaf.publicKey, signature, 'base64')) {
    throw new Refused('signature');
  }

  const message = JSON.parse(body.toString('utf8'));
  const sent = Date.parse(message.request?.timestamp);
  if (!(Math.abs(now - sent) <= tolerance)) throw new Refused('time');
  const application = (message.context?.System ?? message.session)?.application?.applicationId;
  if (!skillId.split(',').includes(application)) throw new Refused('another skill');
  return message;
}
