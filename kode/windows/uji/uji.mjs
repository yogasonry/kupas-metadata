// Drives the running app through WebView2's debugging port.
import fs from 'fs'; import os from 'os'; import path from 'path'; import { execFileSync } from 'child_process';
const mode = process.argv[2], wait = t => new Promise(r => setTimeout(r, t)); let page, bad = 0; const versi = JSON.parse(fs.readFileSync('tauri.conf.json')).version.replace(/\.0$/, '');
const cek = (n, ok, x = '') => { console.log(ok ? 'ok   ' : 'GAGAL', n, x); if (!ok) bad++; };
for (let i = 0; i < 40 && !page; i++) { await wait(500); page = await fetch('http://127.0.0.1:9222/json').then(r => r.json()).then(l => l.find(p => p.type === 'page' && p.url.includes('tauri'))).catch(() => 0); }
const desk = n => execFileSync('powershell', ['-Command', `Add-Type -AssemblyName System.Windows.Forms,System.Drawing; $b=[Windows.Forms.Screen]::PrimaryScreen.Bounds; $i=New-Object Drawing.Bitmap $b.Width,$b.Height; [Drawing.Graphics]::FromImage($i).CopyFromScreen(0,0,0,0,$i.Size); $i.Save("$pwd\\hasil\\${n}.png")`]);
if (!page) { console.log('GAGAL tidak tersambung', await fetch('http://127.0.0.1:9222/json').then(r => r.text()).catch(e => String(e.cause ?? e))); desk('layar-gagal-' + mode); process.exit(1); }
const ws = new WebSocket(page.webSocketDebuggerUrl); await new Promise(r => ws.onopen = r); let id = 0; const back = new Map(); ws.onmessage = e => { const m = JSON.parse(e.data); back.get(m.id)?.(m.result); };
const send = (method, params = {}) => new Promise(r => { back.set(++id, r); ws.send(JSON.stringify({ id, method, params })); setTimeout(r, 15000); });
const js = async x => { const r = await send('Runtime.evaluate', { expression: x, awaitPromise: true, returnByValue: true }); return r?.exceptionDetails ? 'SALAH ' + r.exceptionDetails.exception?.description : r?.result?.value; };
const shot = async n => { const r = await send('Page.captureScreenshot'); fs.writeFileSync(`hasil/${n}.png`, Buffer.from(r.data, 'base64')); };
await wait(1500);
if (mode === 'pakai') {
  cek('garis atas tampil', await js("!$('tombol').hidden && document.body.classList.contains('jendela')")); await shot('awal'); desk('layar');
  await js('navigator.share = undefined'); { const [x, y] = JSON.parse(await js("(() => { const r = $('bagi').getBoundingClientRect(); return JSON.stringify([r.x + r.width / 2, r.y + r.height / 2]); })()")); for (const type of ['mousePressed', 'mouseReleased']) await send('Input.dispatchMouseEvent', { type, x, y, button: 'left', clickCount: 1 }); } await wait(400); const tersalin = execFileSync('powershell', ['-Command', 'Get-Clipboard']).toString().trim(); cek('bagikan menyalin tautan', (await js("$('kabar').textContent")) === 'Tautan disalin' && tersalin === 'https://kupasmeta.pages.dev', tersalin);
  const [x, y] = JSON.parse(await js("(() => { const r = $('salak').getBoundingClientRect(); return JSON.stringify([r.x + r.width / 2, r.y + r.height * .6]); })()"));
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y }); await wait(600); cek('teks salak', (await js("getComputedStyle($('ajak')).opacity")) === '1'); await shot('teks-salak'); await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: 5, y: 300 });
  const kotak = await js("[screenX, screenY, innerWidth, innerHeight, screen.availWidth, screen.availHeight].join()"), [kx, ky, kw, kh, aw, ah] = kotak.split(',').map(Number); cek('jendela muat di layar', kx >= 0 && ky >= 0 && kx + kw <= aw && ky + kh <= ah, kotak);
  // A tiny PNG with a Stable Diffusion prompt, dropped like a user would.
  await js(`(async () => { const c = document.createElement('canvas'); c.width = c.height = 40; c.getContext('2d').fillRect(5, 5, 20, 20); const b = new Uint8Array(await (await new Promise(r => c.toBlob(r))).arrayBuffer());
    const t = new TextEncoder().encode('tEXtparameters\\0x\\nSteps: 20, Sampler: Euler a, Seed: 1'), h = new Uint8Array(t.length + 8); let k = ~0; for (const x of t) { k ^= x; for (let i = 0; i < 8; i++) k = k >>> 1 ^ (k & 1 ? 0xEDB88320 : 0); }
    new DataView(h.buffer).setUint32(0, t.length - 4); h.set(t, 4); new DataView(h.buffer).setUint32(t.length + 4, ~k >>> 0); const d = new DataTransfer(); for (const n of ['uji-ai.png', 'uji-ai2.png', 'uji-ai3.png']) d.items.add(new File([b.subarray(0, 33), h, b.subarray(33)], n)); dispatchEvent(new DragEvent('drop', { dataTransfer: d, cancelable: true })); })()`);
  await wait(800); cek('jejak AI terbaca', (await js("document.querySelector('#list').innerText"))?.includes('Stable Diffusion')); await shot('cek');
  await js("$('all').click()"); await wait(2500); cek('bersih', (await js("$('sum').textContent")) === '3 dari 3 selesai'); await shot('bersih');
  await js("$('all').click()"); await wait(5000); const D = path.join(os.homedir(), 'Downloads'), got = fs.readdirSync(D).filter(f => f.includes('uji-ai')); cek('tersimpan di Downloads', got.length === 3, got.join(', '));
  cek('file tersimpan bersih', got.length && got.every(f => !fs.readFileSync(path.join(D, f)).includes('Steps')));
  cek('hasil bisa dilihat', (await js("items.every(i => i.saved && i.path)")) === true);
  await js("document.querySelector('#list li button').click()"); await wait(300); cek('detail', (await js("$('disi').innerText"))?.includes('Seed: 1')); await shot('detail'); await js("$('detail').close(); $('atur').click()"); await wait(500); await shot('pengaturan');
  await js("$('cekversi').click()"); await wait(6000); const tv = await js("$('tentang').textContent"); cek('detail versi', tv.startsWith(`Versi ${versi} untuk Windows. `) && /(Ini sudah|Ada versi|Belum bisa)/.test(tv), tv);
  await js("$('f-simpan-pilih').click()"); await wait(800); cek('folder simpan', (await js("$('f-simpan').textContent"))?.endsWith('simpan')); await js("$('b-en').click()"); await wait(300); await shot('inggris'); cek('bahasa Inggris', (await js("$('pick').textContent")) === 'Choose files'); await js("$('b-id').click(); $('f-simpan-awal').click(); $('pengaturan').close(); $('clear').click()"); await wait(500);
  // right-click while the app is open, and a file that lands in the automatic folder
  const kotor = fs.readFileSync(path.join(D, got[0]));
  fs.writeFileSync('klik/klik.png', kotor); execFileSync(process.env.KUPAS_APP, ['--bersihkan', path.resolve('klik/klik.png')]); fs.writeFileSync('otomatis/masuk.png', kotor); await wait(9000);
  cek('hasil tidak dibersihkan dua kali', !fs.readdirSync('otomatis/Bersih').some(f => f.includes('_bersih_bersih')));
  cek('klik kanan', fs.existsSync('klik/klik_bersih.png')); cek('folder otomatis', fs.existsSync('otomatis/Bersih/masuk_bersih.png') && !fs.existsSync('otomatis/Bersih/lama_bersih.png'), await js("$('list').innerText.replace(/\\n+/g, ' ')")); await shot('antrean');
  const w = await js('innerWidth'); await js("document.querySelector('[data-aksi=besar]').click()"); await wait(1200); cek('tombol besarkan', (await js('innerWidth')) > w); await shot('besar'); await js("document.querySelector('[data-aksi=besar]').click()"); await wait(800);
  await js("setTimeout(() => document.querySelector('[data-aksi=tutup]').click(), 200)"); await wait(600);
} else {
  for (let i = 0; i < 20 && await js("$('baru').hidden"); i++) await wait(500); cek('kabar versi', (await js("$('versi').textContent")) === 'Versi 9.0 sudah ada.'); await shot('versi');
  await js("window.jejak=[];new MutationObserver(()=>jejak.push([$('kemajuan').value,$('kemajuan').hidden,$('versi').textContent])).observe($('baru'),{subtree:true,childList:true,attributes:true});$('perbarui').click()");
  if (mode === 'baik') { let g = []; for (let i = 0; i < 60; i++) { await wait(100); try { g = await js('jejak') ?? g; } catch { break; } if (g.some(x => x[2].startsWith('Memasang'))) break; } const p = [...new Set(g.filter(x => !x[1] && x[2].startsWith('Mengunduh')).map(x => x[0]))]; cek('bar unduhan bergerak', p.length > 3 && p.every((x, i) => !i || x > p[i - 1]), p.join(' ')); cek('kabar memasang', g.some(x => x[2].startsWith('Memasang versi 9.0'))); await Promise.race([shot('memasang'), wait(800)]).catch(() => {}); }
  if (mode === 'buruk') { await wait(4000); cek('ditolak', (await js("$('versi').textContent"))?.includes('belum berhasil')); }
}
process.exit(bad ? 1 : 0);
