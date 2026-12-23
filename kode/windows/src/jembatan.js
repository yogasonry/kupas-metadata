// What the page may ask the app: window buttons and updates.
(() => {
  const ask = (c, a) => window.__TAURI_INTERNALS__.invoke(c, a); let f = () => {}, v = '';
  window.jendela = { mac: navigator.userAgent.includes('Mac'), aksi: a => ask('jendela', { aksi: a }) };
  window.pembaruan = {
    // on opening, every six hours, and when coming back after an hour
    dengar(g) { f = g; let last = 0; const cek = () => { if (v) return; last = Date.now(); ask('cek').then(x => { if (x) { v = x; f({ state: 'ada', v }); } }).catch(() => {}); };
      cek(); setInterval(cek, 21600000); addEventListener('focus', () => { if (Date.now() - last > 3600000) cek(); }); },
    async cek() { if (!v) { const x = await ask('cek'); if (x) { v = x; f({ state: 'ada', v }); } } return v; },
    async unduh() {
      f({ state: 'unduh', v, p: 0 }); const t = setInterval(() => ask('kemajuan').then(p => f({ state: 'unduh', v, p })), 300);
      let s = 'siap'; try { await ask('unduh'); } catch { s = 'gagal'; } clearInterval(t); setTimeout(() => f({ state: s, v }), 50);
    },
    pasang() { ask('pasang').catch(() => f({ state: 'gagal', v })); }
  };
  // Reading queued files and writing results, 8 MB at a time.
  const N = 8 << 20; let ada = () => {};
  window.aplikasi = {
    dengar(g) { ada = g; }, ada: () => ada(), antrean: () => ask('antrean'), folder: (guna, aksi) => ask('folder', { guna, aksi }), lihat: jalur => ask('lihat', { jalur }),
    async muat(x) { const p = []; for (let i = 0; i < x.ukuran;) { const d = await ask('baca', { id: x.id, dari: i }); if (!d.byteLength) break; p.push(new Blob([d])); i += d.byteLength; } return new File(p, x.nama); },
    async simpan(blob, nama, id) {
      const nomor = await ask('tulis_buka', { nama, id: id ?? null }); let jadi = false;
      try { for (let i = 0; i < blob.size; i += N) await window.__TAURI_INTERNALS__.invoke('tulis', new Uint8Array(await blob.slice(i, i + N).arrayBuffer()), { headers: { nomor: String(nomor) } }); jadi = true; }
      finally { var jalur = await ask('tulis_tutup', { nomor, jadi }); } return jalur;
    } };
})();
