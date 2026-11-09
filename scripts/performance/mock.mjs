import http from 'node:http';
import https from 'node:https';
import { readFileSync } from 'node:fs';

// TAR-334: controlled integration fixture only; never forwards requests.
const sessions = new Set();
function handle(req, res) {
  const mode = JSON.parse(readFileSync('/secrets/case.json', 'utf8')).mode;
  res.setHeader('Content-Type', 'application/json');
  if (req.url === '/bff/auth/csrf') {
    if (mode !== 'bad-csrf') res.setHeader('Set-Cookie', 'XSRF-TOKEN=csrf-fixture; Path=/; Secure; SameSite=Lax');
    res.writeHead(204).end();
    return;
  }
  if (req.url === '/bff/auth/login') {
    let body = '';
    req.on('data', chunk => { body += chunk; });
    req.on('end', () => {
      let account;
      try { account = JSON.parse(body); } catch { res.writeHead(400).end('{}'); return; }
      if (req.headers['x-xsrf-token'] !== 'csrf-fixture'
          || !req.headers.cookie?.includes('XSRF-TOKEN=csrf-fixture')
          || req.headers.origin !== 'https://quipu.local'
          || account.password !== 'SYNTHETIC_CANARY_PASSWORD') {
        res.writeHead(403).end('{}'); return;
      }
      const token = `SYNTHETIC_TOKEN_${account.documentNumber}`;
      sessions.add(token);
      res.setHeader('Set-Cookie', `sessionToken=${token}; Path=/; Secure; HttpOnly; SameSite=Lax`);
      res.end(JSON.stringify({ role: 'ADMIN', mustChangePassword: false }));
    });
    return;
  }
  const refund = req.url.startsWith('/bff/admin/refunds?month=2026-11&limit=20');
  if (refund) {
    const token = /sessionToken=([^;]+)/.exec(req.headers.cookie || '')?.[1];
    if (!sessions.has(token) || req.headers.origin !== 'https://quipu.local') {
      res.writeHead(401).end('{}'); return;
    }
  } else if (req.url !== '/actuator/health') { res.writeHead(404).end('{}'); return; }
  if (mode === 'timeout') { setTimeout(() => res.end('{}'), 11000); return; }
  if (mode === 'redirect') {
    res.writeHead(302, { Location: '/actuator/health' }).end('{}'); return;
  }
  if (/^status-/.test(mode)) {
    res.writeHead(Number(mode.slice(7))).end(JSON.stringify({ message: 'SYNTHETIC_BODY_CANARY' })); return;
  }
  if (mode === 'bad-body') { res.end('{}'); return; }
  res.end(JSON.stringify(refund ? { content: [{ note: 'SYNTHETIC_BODY_CANARY' }], totalCount: 1, nextCursor: null }
    : { status: 'UP' }));
}
http.createServer(handle).listen(8080, '0.0.0.0');
https.createServer({ key: readFileSync('/secrets/key.pem'), cert: readFileSync('/secrets/ca.pem') }, handle)
  .listen(8443, '0.0.0.0');
