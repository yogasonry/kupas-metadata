import http from 'http'; import fs from 'fs'; import crypto from 'crypto';
const b = fs.readFileSync('hasil/Kupas-Metadata-Windows.exe'), name = 'Kupas-Metadata-Windows.exe';
http.createServer((q, r) => { const m = q.url.split('/')[1];
  if (!q.url.endsWith('latest')) return r.writeHead(200, { 'Content-Length': b.length }).end(b);
  r.end(JSON.stringify({ tag_name: 'v9.0', assets: [{ name, size: b.length, digest: 'sha256:' + (m === 'baik' ? crypto.createHash('sha256').update(b).digest('hex') : '0'.repeat(64)), browser_download_url: `http://127.0.0.1:8795/${m}/${name}` }] })); }).listen(8795, '127.0.0.1');
