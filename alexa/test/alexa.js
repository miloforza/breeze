import {execFileSync} from 'node:child_process';
import {createSign} from 'node:crypto';
import {mkdtempSync, readFileSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';

/** Plays Amazon: signs requests with certificates made for the test. */
export function amazon() {
  const dir = mkdtempSync(join(tmpdir(), 'alexa-'));
  const openssl = (...args) => execFileSync('openssl', args, {cwd: dir, stdio: 'pipe'});
  const read = name => readFileSync(join(dir, name), 'utf8');
  const make = (name, subject, extensions, issuer) => {
    writeFileSync(join(dir, `${name}.ext`), extensions);
    openssl('req', '-new', '-newkey', 'rsa:2048', '-nodes', '-keyout', `${name}.key`, '-out', `${name}.csr`, '-subj', `/CN=${subject}`);
    openssl('x509', '-req', '-in', `${name}.csr`, '-out', `${name}.pem`, '-days', '30', '-extfile', `${name}.ext`,
      ...(issuer ? ['-CA', `${issuer}.pem`, '-CAkey', `${issuer}.key`, '-CAcreateserial'] : ['-signkey', `${name}.key`]));
  };
  const ca = 'basicConstraints=critical,CA:TRUE';
  make('root', 'Test Root', ca);
  make('middle', 'Test Middle', ca, 'root');
  make('leaf', 'echo-api.amazon.com', 'subjectAltName=DNS:echo-api.amazon.com', 'middle');
  make('other', 'example.com', 'subjectAltName=DNS:example.com', 'middle');
  make('stranger', 'Stranger', ca);
  make('fake', 'echo-api.amazon.com', 'subjectAltName=DNS:echo-api.amazon.com', 'stranger');
  // Signed by a certificate that may not sign others.
  make('nested', 'echo-api.amazon.com', 'subjectAltName=DNS:echo-api.amazon.com', 'other');
  const files = {
    '/echo.api/good.pem': read('leaf.pem') + read('middle.pem'),
    '/echo.api/other.pem': read('other.pem') + read('middle.pem'),
    '/echo.api/fake.pem': read('fake.pem') + read('stranger.pem'),
    '/echo.api/nested.pem': read('nested.pem') + read('other.pem') + read('middle.pem'),
  };
  const keys = {good: 'leaf', other: 'other', fake: 'fake', nested: 'nested'};
  return {
    root: read('root.pem'),
    serve: url => files[new URL(url).pathname] ?? null,
    sign(body, {chain = 'good', url = `https://s3.amazonaws.com/echo.api/${chain}.pem`} = {}) {
      return {
        SignatureCertChainUrl: url,
        'Signature-256': createSign('RSA-SHA256').update(body).sign(read(`${keys[chain]}.key`), 'base64'),
      };
    },
  };
}

export const skill = 'amzn1.ask.skill.test';

export function message(request, {user = 'mum', application = skill, at = Date.now()} = {}) {
  return JSON.stringify({
    version: '1.0',
    context: {System: {application: {applicationId: application}, user: {userId: user}}},
    request: {requestId: 'r', locale: 'pt-BR', timestamp: new Date(at).toISOString(), ...request},
  });
}
