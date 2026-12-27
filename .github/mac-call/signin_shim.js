'use strict';
// Test sign-in for the Mac test call (never part of the app). The runner's local Scribe Cloud
// (cloud/dev/owner_stack.js) has no browser sign-in, so this stands in for the browser step:
// /v1/auth/start sends the browser straight back to the app's own loopback callback with the
// local cloud's throwaway owner token. Every other request is passed through to the local cloud.
//   node signin_shim.js <port> <local cloud url>      token in SCRIBE_TEST_TOKEN
const http = require('node:http');
const port = Number(process.argv[2]);
const upstream = new URL(process.argv[3]);
const token = process.env.SCRIBE_TEST_TOKEN || '';
if (!port || !token) { console.error('usage: SCRIBE_TEST_TOKEN=... node signin_shim.js <port> <url>'); process.exit(2); }

http.createServer((req, res) => {
  const url = new URL(req.url, 'http://127.0.0.1');
  if (req.method === 'GET' && url.pathname === '/v1/auth/start' && url.searchParams.get('redirect')) {
    const back = new URL(url.searchParams.get('redirect'));
    // only the app's own loopback callback, as the real server does
    if (back.hostname !== '127.0.0.1' || back.pathname !== '/cloud/callback') { res.writeHead(400); res.end(); return; }
    back.searchParams.set('token', token);
    console.log('SIGNIN redirect to the app callback on port', back.port);
    res.writeHead(302, { location: back.href, 'cache-control': 'no-store' });
    res.end();
    return;
  }
  const out = http.request({ host: upstream.hostname, port: upstream.port, method: req.method, path: req.url,
    headers: { ...req.headers, host: upstream.host } }, (up) => { res.writeHead(up.statusCode, up.headers); up.pipe(res); });
  out.on('error', (e) => { res.writeHead(502); res.end(e.message); });
  req.pipe(out);
  console.log('PROXY', req.method, url.pathname);
}).listen(port, '127.0.0.1', () => console.log(`SHIM_READY http://127.0.0.1:${port} -> ${upstream.href}`));
