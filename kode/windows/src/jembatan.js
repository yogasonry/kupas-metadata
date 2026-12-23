// What the page may ask the app: window buttons and updates.
(() => {
  const ask = (c, a) => window.__TAURI_INTERNALS__.invoke(c, a); let f = () => {}, v = '';
  window.jendela = { mac: navigator.userAgent.includes('Mac'), aksi: a => ask('jendela', { aksi: a }) };
  window.pembaruan = {
    dengar(g) { f = g; ask('cek').then(x => { if (x) { v = x; f({ state: 'ada', v }); } }).catch(() => {}); },
    async unduh() {
      f({ state: 'unduh', v, p: 0 }); const t = setInterval(() => ask('kemajuan').then(p => f({ state: 'unduh', v, p })), 300);
      let s = 'siap'; try { await ask('unduh'); } catch { s = 'gagal'; } clearInterval(t); setTimeout(() => f({ state: s, v }), 50);
    },
    pasang() { ask('pasang').catch(() => f({ state: 'gagal', v })); }
  };
})();
