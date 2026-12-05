// A personal iPhone build connects to the same loopback-only renderer as the Simulator.
import { execFileSync } from 'node:child_process';
import { randomBytes, timingSafeEqual, X509Certificate } from 'node:crypto';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync, renameSync } from 'node:fs';
import { request as forward } from 'node:http';
import { createServer } from 'node:https';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const directory = fileURLToPath(new URL('../data/iphone/', import.meta.url));
const config = fileURLToPath(new URL('../../app/Config/Phone.local.xcconfig', import.meta.url));
const hostname = execFileSync('/usr/sbin/scutil', ['--get', 'LocalHostName'], { encoding: 'utf8' }).trim() + '.local';
if (!/^[a-z\d-]+\.local$/iu.test(hostname)) throw new Error('The Mac needs a local network hostname.');
const upstreamPort = Number(process.env.PORT ?? 8787);
const phonePort = Number(process.env.TEXT_MOTION_PHONE_PORT ?? 8788);
mkdirSync(directory, { recursive: true, mode: 0o700 });

function pairing() {
  const path = join(directory, 'pairing.json');
  try { return JSON.parse(readFileSync(path, 'utf8')); }
  catch (error) { if (error.code !== 'ENOENT') throw error; }
  const temp = mkdtempSync(join(directory, 'certificate-'));
  try {
    const key = join(temp, 'key.pem'), cert = join(temp, 'cert.pem');
    const extensions = join(temp, 'tls.cnf');
    writeFileSync(extensions, '[req]\ndistinguished_name=dn\nx509_extensions=server\n[dn]\n[server]\n' +
      'subjectAltName=DNS:' + hostname + '\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\n');
    execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-sha256', '-days', '365',
      '-config', extensions, '-subj', '/CN=' + hostname, '-keyout', key, '-out', cert], { stdio: 'ignore' });
    const credentials = { key: readFileSync(key, 'utf8'), cert: readFileSync(cert, 'utf8'),
      token: randomBytes(32).toString('hex') };
    try { writeFileSync(path, JSON.stringify(credentials), { mode: 0o600, flag: 'wx' }); }
    catch (error) {
      if (error.code !== 'EEXIST') throw error;
      return JSON.parse(readFileSync(path, 'utf8'));
    }
    return credentials;
  } finally { rmSync(temp, { recursive: true, force: true }); }
}
const { key, cert, token } = pairing();
const authorization = Buffer.from('Bearer ' + token);
const fingerprint = new X509Certificate(cert).fingerprint256.replaceAll(':', '').toLowerCase();
const service = createServer({ key, cert, minVersion: 'TLSv1.2' }, (req, res) => {
  const supplied = Buffer.from(req.headers.authorization ?? '');
  if (supplied.length !== authorization.length || !timingSafeEqual(supplied, authorization)) {
    res.writeHead(401).end(); return;
  }
  if (!['GET','POST'].includes(req.method) || !/^\/projects(?:\/[A-Za-z0-9.-]+)*$/u.test(req.url)) {
    res.writeHead(404).end(); return;
  }
  const headers = {};
  for (const name of ['idempotency-key','content-type','content-length']) {
    if (req.headers[name]) headers[name] = req.headers[name];
  }
  const upstream = forward({ hostname: '127.0.0.1', port: upstreamPort, path: req.url, method: req.method, headers }, reply => {
    res.writeHead(reply.statusCode, reply.headers);
    reply.on('error', () => res.destroy());
    reply.pipe(res);
  });
  upstream.on('error', () => {
    if (res.headersSent) { res.destroy(); return; }
    res.writeHead(503, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ error: { message: 'Start the Text Motion render service on the paired Mac.', retryable: true } }));
  });
  res.on('close', () => upstream.destroy());
  req.pipe(upstream);
});
service.on('error', error => { console.error(error.message); process.exitCode = 1; });
service.listen(phonePort, '0.0.0.0', () => {
  const text = Object.entries({ HOST: hostname, PORT: phonePort, PIN: fingerprint, TOKEN: token })
    .map(([key, value]) => 'TEXT_MOTION_' + key + '[sdk=iphoneos*] = ' + value).join('\n') + '\n';
  const temp = config + '.' + process.pid;
  writeFileSync(temp, text, { mode: 0o600 });
  renameSync(temp, config);
  console.log('Text Motion iPhone connection ready on ' + hostname + ':' + phonePort + '. Build the app for your iPhone in Xcode.');
});
