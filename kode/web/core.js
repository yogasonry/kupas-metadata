// Metadata cleaner. Compressed picture and sound data is never re-encoded.
globalThis.MetaClean = (() => {
  const PHOTO = ['jpg','jpeg','png','webp','heic','heif','avif'], VIDEO = ['mp4','mov','m4v','mkv','webm'], MORE = ['gif','pdf','mp3','m4a','wav','flac'];
  const enc = s => Uint8Array.from(s, c => c.charCodeAt(0));
  const tag = (b, i) => i >= 0 && i + 4 <= b.length ? String.fromCharCode(b[i], b[i+1], b[i+2], b[i+3]) : '';
  const bad = m => { throw new Error(m || 'Struktur file rusak'); };
  const be = (b, i, n) => {
    if (i < 0 || i + n > b.length) bad();
    let v = 0; for (let k = 0; k < n; k++) v = v * 256 + b[i+k];
    return v > Number.MAX_SAFE_INTEGER ? bad() : v;
  };
  const b32 = v => [v >>> 24 & 255, v >>> 16 & 255, v >>> 8 & 255, v & 255];
  const starts = (b, i, s) => { for (let k = 0; k < s.length; k++) if (b[i+k] !== s.charCodeAt(k)) return false; return true; };
  const oriTiff = o => [0x4D,0x4D,0,42,0,0,0,8,0,1,1,0x12,0,3,0,0,0,1,0,o,0,0,0,0,0,0];
  // What the user may choose to keep. A new block is built from just these fields, so nothing unknown survives.
  const FIELDS = { kamera: [0x10F,0x110,0xA433,0xA434,0x829A,0x829D,0x8827,0x9209,0x920A,0xA405], tanggal: [0x132,0x9003,0x9004,0x9010,0x9011,0x9012,0x9290,0x9291,0x9292], pembuat: [0x13B,0x8298] };
  const SIZE = [0,1,1,2,4,8,1,1,2,4,8,4,8];
  function dirs(t) {                                                // every entry of the main, Exif and GPS lists
    const le = t[0] === 0x49, n = (i, c) => { let v = 0; for (let k = 0; k < c; k++) v = v * 256 + (t[le ? i+c-1-k : i+k] || 0); return v; }, r = { le, main: [], exif: [], gps: [] };
    const dir = (at, to) => { if (at && at + 2 <= t.length) for (let k = 0, c = Math.min(n(at, 2), 512); k < c; k++) { const e = at+2+k*12, type = n(e+2, 2), count = n(e+4, 4), len = count * (SIZE[type] || 1), p = len > 4 ? n(e+8, 4) : e+8; to.push({ id: n(e, 2), type, count, v: t.subarray(p, p+len), at: n(e+8, 4) }); } };
    dir(n(4, 4), r.main); for (const e of r.main) if (e.id === 0x8769) dir(e.at, r.exif); else if (e.id === 0x8825) dir(e.at, r.gps);
    return r;
  }
  function tiff(src, ori, keep) {                                   // null when there is nothing to write
    if (!src || !keep.size) return ori === 1 ? null : oriTiff(ori);
    const d = dirs(src), whole = e => SIZE[e.type] && e.v.length === e.count * SIZE[e.type] && e.v.length < 2048, ids = ['kamera','tanggal','pembuat'].filter(k => keep.has(k)).flatMap(k => FIELDS[k]);
    const pick = l => l.filter(e => ids.includes(e.id) && whole(e) && !(e.type === 2 && AI.some(([, p]) => p.test(String.fromCharCode(...e.v)))));
    const num = (v, c) => { const r = []; for (let k = c-1; k >= 0; k--) r.push(Math.floor(v / 256 ** k) % 256); return d.le ? r.reverse() : r; };
    const main = pick(d.main), exif = pick(d.exif), gps = keep.has('lokasi') ? d.gps.filter(e => (e.id <= 6 || (keep.has('tanggal') && [7, 29].includes(e.id))) && whole(e)) : [];
    if (!main.length && !exif.length && !gps.some(e => e.id === 2)) return ori === 1 ? null : oriTiff(ori);
    if (ori !== 1) main.push({ id: 0x112, type: 3, count: 1, v: Uint8Array.from(num(ori, 2)) });
    const sub = [[0x8769, exif], [0x8825, gps]].filter(x => x[1].length); for (const [id, l] of sub) main.push({ id, type: 4, count: 1, l });
    const room = l => 6 + l.length*12 + l.reduce((a, e) => a + (e.v?.length > 4 ? e.v.length + e.v.length % 2 : 0), 0);
    let at = 8 + room(main); for (const e of main) if (e.l) { e.v = Uint8Array.from(num(at, 4)); e.start = at; at += room(e.l); }
    const out = new Uint8Array(at); out.set([...(d.le ? [0x49,0x49] : [0x4D,0x4D]), ...num(42, 2), ...num(8, 4)]);
    const put = (l, s) => { let x = s + 6 + l.length*12; out.set(num(l.length, 2), s); l.sort((a, b) => a.id - b.id).forEach((e, k) => { const i = s+2+k*12; out.set([...num(e.id, 2), ...num(e.type, 2), ...num(e.count, 4)], i);
      if (e.v.length > 4) { out.set(num(x, 4), i+8); out.set(e.v, x); x += e.v.length + e.v.length % 2; } else out.set(e.v, i+8); }); };
    put(main, 8); for (const e of main) if (e.l) put(e.l, e.start);
    return out;
  }
  const readOri = t => {
    try {
      const le = t[0] === 0x49, n = (i, c) => le ? be(t.slice(i, i+c).reverse(), 0, c) : be(t, i, c);
      const d = n(4, 4), c = n(d, 2);
      for (let k = 0; k < c; k++) if (n(d+2+k*12, 2) === 0x112) { const v = n(d+10+k*12, 2); return v >= 1 && v <= 8 ? v : 1; }
    } catch {} return 1;
  };

  // Reads what the cleaners are about to drop. Every cleaner hands its dropped parts to `see`, so the report matches the removal.
  const latin = new TextDecoder('latin1'), AI = [
    ['ditandai dibuat AI', /trainedAlgorithmicMedia/], ['ditandai diedit AI', /compositeWithTrainedAlgorithmicMedia/], ['label AIGC', /AIGC[\s\S]{0,24}(Label|GeneratingTool)|AIGC[\s\S]{0,4000}?ContentProducer/],
    ['Stable Diffusion', /Steps: \d+, Sampler: |Stable ?Diffusion/i], ['ComfyUI', /"class_type"|ComfyUI/], ['InvokeAI', /invokeai/i], ['NovelAI', /NovelAI/], ['Midjourney', /Midjourney/i],
    ['OpenAI', /OpenAI|ChatGPT|DALL.{1,3}E ?[23]/], ['Google AI', /(Made|Edited|Created) with Google AI|Google Generative AI/i], ['Adobe Firefly', /Adobe[ _]Firefly|Firefly (Image|Video)/i],
    ['Leonardo.Ai', /Leonardo\.Ai/i], ['Ideogram', /Ideogram ?AI|ideogram\.ai/i], ['Runway', /RunwayML|Runway AI/i], ['Kling', /Kling ?AI/i], ['Suno', /\bSuno (AI|v\d)|suno\.(ai|com)/i], ['Udio', /Udio AI|udio\.com/i], ['ElevenLabs', /Eleven ?Labs/i]];
  const uni = new TextDecoder('utf-8'), utf8 = b => { const t = uni.decode(b); return t.includes('\uFFFD') ? latin.decode(b) : t; };
  const high = latin.decode(Uint8Array.from({ length: 32 }, (_, i) => i + 128)), code = c => c.charCodeAt(0) > 255 ? 128 + high.indexOf(c) : c.charCodeAt(0);   // browsers read latin1 as windows-1252
  const utf16 = (b, le) => { let t = ''; for (let i = 0; i + 1 < b.length && i < 200000; i += 2) t += String.fromCharCode(le ? b[i] + b[i+1]*256 : b[i]*256 + b[i+1]); return t; };
  const wide = b => b[0] === 0xFF && b[1] === 0xFE ? utf16(b.subarray(2), true) : b[0] === 0xFE && b[1] === 0xFF ? utf16(b.subarray(2), false) : null;
  // zlib: built into browsers; the Mac app brings its own.
  const flow = async (S, b) => new Uint8Array(await new Response(new Blob([b]).stream().pipeThrough(new S('deflate'))).arrayBuffer());
  const inflate = async b => globalThis.__inflate ? new Uint8Array(__inflate(b.slice())) : flow(DecompressionStream, b), deflate = async b => globalThis.__deflate ? new Uint8Array(__deflate(b.slice())) : flow(CompressionStream, b);
  const NAMES = [['Prompt', /^(parameters|prompt|negative_prompt|invokeai_metadata|sd-metadata|dream|generation_data)$/], ['Workflow', /^workflow$/], ['Judul', /^(title|\xA9nam|tit2|tt2|inam|headline)$/], ['Pembuat', /^(artist|author|creator|\xA9art|aart|tpe1|tp1|iart|by-line|albumartist|composer|tcom|\xA9wrt)$/],
    ['Hak cipta', /^(copyright|rights|cprt|\xA9cpy|tcop|icop)$/], ['Album', /^(album|\xA9alb|talb|tal|iprd)$/], ['Keterangan', /^(comment|description|subject|keywords|\xA9cmt|\xA9des|desc|comm|com|icmt|caption|synopsis|purl)$/], ['Software', /^(software|encoder|creatortool|producer|\xA9too|\xA9swr|tsse|tenc|isft|encoded_by|writingapp|muxingapp)$/],
    ['Tanggal', /^(date|creation[_ ]?time|creationdate|createdate|moddate|modifydate|date_recorded|\xA9day|tdrc|tyer|icrd|year|datetimeoriginal)$/], ['Lokasi', /^(location.*|\xA9xyz)$/], ['Lirik', /^(lyrics|uslt|\xA9lyr)$/]];
  function reader() {
    const ai = new Set(), data = new Set(), rows = [], wait = [], have = {}; let all = '', camera = '', other = false;
    const see = {
      have,                                                         // raw values, for the fields a user keeps in a video
      note: x => data.add(x),
      row(label, v) { v = String(v).replace(/\r\n?/g, '\n').replace(/[\0-\x08\x0B-\x1F\x7F]/g, '').trim().slice(0, 20000); if (v && rows.length < 80 && !rows.some(r => r[0] === label && r[1] === v)) rows.push([label, v]); },
      // One named value, whatever the file calls it.
      item(k, v) {
        v = String(v).replace(/\0+$/, ''); if (!/\S/.test(v)) return; const low = k.toLowerCase().split(':').pop(), name = NAMES.find(x => x[1].test(low))?.[0]; all += '\n' + v; other = true;
        if (name === 'Tanggal') data.add('Tanggal'); if (name === 'Software') data.add('Software'); if (name === 'Pembuat' || name === 'Hak cipta') data.add('Nama pembuat');
        if (name === 'Lokasi') { const m = /([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)/.exec(v); if (m) { data.add('Lokasi GPS'); have.xyz ??= v.trim(); return see.row('Lokasi', +m[1] + ', ' + +m[2]); } }
        if ((name === 'Prompt' || /"class_type"/.test(v)) && v[0] === '{') try { let j = JSON.parse(v); if (typeof j.prompt === 'string') j = JSON.parse(j.prompt); else if (j.prompt && typeof j.prompt === 'object') j = j.prompt; const said = Object.values(j).flatMap(n => Object.entries(n.inputs || {}).filter(([k, x]) => /text|prompt/.test(k) && typeof x === 'string').map(x => x[1])); if (said.length) see.row('Prompt', [...new Set(said)].join('\n\n')); return see.row('Workflow', v); } catch {}
        see.row(name || k, v);
      },
      text(b) { const t = latin.decode(b.subarray(0, 1 << 22)).replace(/\0/g, ''); if (!/\S/.test(t)) return; all += '\n' + t; other = true;
        if (/<rdf:|<x:xmpmeta/.test(t)) for (const m of utf8(b.subarray(0, 1 << 22)).replace(/\0/g, '').matchAll(/(?:xmp|photoshop|dc|exif|tiff|pdf|xmpRights):(CreatorTool|CreateDate|DateTimeOriginal|Producer|creator|title|description|rights|Headline)(?:="([^"]{1,8000})"|>([\s\S]{1,8000}?)<\/\w+:\1>)/g)) { const v = (m[2] ?? m[3]).replace(/<[^>]*>/g, ' ').replace(/&#x([\da-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16))).replace(/&(lt|gt|amp|quot|apos);/g, (_, e) => ({ lt: '<', gt: '>', amp: '&', quot: '"', apos: "'" })[e]).replace(/[ \t]+/g, ' ').trim(); if (v) see.item(m[1], v); }
        const g = /claim_generator(?:_info)?[^ -~]*?([A-Z][\w .\/()-]{2,60})/.exec(t); if (g && /c2pa/.test(t)) see.row('Catatan asal C2PA', g[1]); },
      camera(x) { x = x.replace(/[^ -~]/g, '').trim(); if (x && x.length < 40 && !x.includes('{') && !camera.includes(x)) camera = x.startsWith(camera) ? x : camera + ' ' + x; },
      key(k, b) { see.text(b); if (k === 'parameters') ai.add('Stable Diffusion'); if (k === 'Software') data.add('Software'); if ((k === 'prompt' || k === 'workflow') && !/"class_type"/.test(all)) ai.add('prompt AI'); },
      // PNG text: plain (tEXt), packed (zTXt) or UTF-8, maybe packed (iTXt)
      png(t, k, d) {
        let p = k.length + 1, packed = t === 'zTXt'; if (packed) p++; else if (t === 'iTXt') { packed = d[p] === 1; p = d.indexOf(0, d.indexOf(0, p+2) + 1) + 1; if (!p) return; }
        const v = d.subarray(p), say = b => { const x = t === 'iTXt' ? utf8(b) : latin.decode(b); if (/^(XML:com\.adobe\.xmp|Raw profile)/.test(k)) see.text(b); else see.item(k, x); };
        if (packed) wait.push(inflate(v).then(say).catch(() => {})); else say(v);
      },
      exif(t) {
        const d = dirs(t), str = b => utf8(b).replace(/\0/g, '').trim(), num = (b, i, c) => { let v = 0; for (let k = 0; k < c; k++) v = v * 256 + (b[d.le ? i+c-1-k : i+k] || 0); return v; }, frac = (b, i = 0) => num(b, i, 4) / (num(b, i+4, 4) || 1);
        for (const { id, v, type } of [...d.main, ...d.exif]) {
          if (id === 0x10F || id === 0x110) see.camera(str(v)); else if (id === 0x131) { if (str(v)) data.add('Software'); } else if ((id === 0x132 || id === 0x9003) && /[1-9]/.test(str(v))) { data.add('Tanggal'); see.row('Tanggal', str(v).replace(/^(\d{4}):(\d\d):/, '$1-$2-')); }
          if ([0x10E,0x10F,0x110,0x131,0x13B,0x8298,0x9286,0x9C9B,0x9C9C,0x9C9D,0x9C9E,0x9C9F].includes(id)) see.text(v);
          if (id === 0x131) see.item('Software', str(v)); else if (id === 0x13B) see.item('Artist', str(v)); else if (id === 0x8298) see.item('Copyright', str(v)); else if (id === 0x10E) see.item('Description', str(v)); else if (id === 0xA434) see.row('Lensa', str(v)); else if (id === 0xA431 || id === 0xA435) { if (/[1-9]/.test(str(v))) see.row('Nomor seri', str(v)); }
          else if (id === 0x9286 && v.length > 8) { const u = starts(v, 0, 'UNICODE'), b = v.subarray(8), x = u ? utf16(b, b[0] !== 0) : utf8(b); if (/\S/.test(x.replace(/\0/g, ''))) see.item(/Steps: \d+|class_type/.test(x) ? 'parameters' : 'Comment', x); }
          else if (id >= 0x9C9B && id <= 0x9C9F) see.item(id === 0x9C9B ? 'Title' : id === 0x9C9D ? 'Author' : 'Comment', utf16(v, true));
          else if (id === 0x829A && v.length === 8 && frac(v)) see.row('Kecepatan rana', frac(v) < 1 ? '1/' + Math.round(1 / frac(v)) : frac(v) + ' s'); else if (id === 0x829D && v.length === 8) see.row('Bukaan', 'f/' + +frac(v).toFixed(1)); else if (id === 0x8827 && type === 3) see.row('ISO', num(v, 0, 2)); else if (id === 0x920A && v.length === 8) see.row('Panjang fokus', +frac(v).toFixed(1) + ' mm');
        }
        const g = i => d.gps.find(e => e.id === i)?.v, deg = b => frac(b) + frac(b, 8) / 60 + frac(b, 16) / 3600, a = g(2), o = g(4);
        if (a?.some(x => x)) { data.add('Lokasi GPS'); if (a.length === 24 && o?.length === 24) see.row('Lokasi', [[a, 1, 'S'], [o, 3, 'W']].map(([b, r, m]) => +((String.fromCharCode(g(r)?.[0]) === m ? -1 : 1) * deg(b)).toFixed(6)).join(', ')); }
      },
      async result() {
        await Promise.all(wait);
        for (const [k, p] of AI) if (p.test(all)) ai.add(k);
        if (/GPSLatitude|location\.ISO6709|\xA9xyz|loci|\bLOCATION/.test(all)) data.add('Lokasi GPS');
        if (/c2pa\.(claim|assertions|signature)|jumbc2pa|c2pa\.org/.test(all)) data.add('Catatan asal C2PA');
        const list = ['Lokasi GPS', ...(camera ? ['Kamera ' + camera.trim()] : []), 'Tanggal', 'Nama pembuat', 'Software', 'Catatan asal C2PA'].filter(x => data.has(x) || x.startsWith('Kamera '));
        list.push(...[...data].filter(x => !list.includes(x))); if (other && !list.length && !ai.size) list.push('Data lain');
        if (camera) see.row('Kamera', camera.trim());
        // What matters most comes first; facts without a value of their own still get a line.
        if (ai.size) rows.unshift(['Jejak AI', [...ai].join(', ')]); for (const x of data) if (!rows.some(r => r[0] === x || x.startsWith(r[0]) || (x === 'Nama pembuat' && /Pembuat|Hak cipta/.test(r[0])))) rows.push([x, 'Ada']);
        const order = ['Jejak AI','Prompt','Lokasi','Kamera','Lensa','Nomor seri','Tanggal','Pembuat','Hak cipta','Judul','Keterangan','Software','Catatan asal C2PA'], at = r => (order.indexOf(r[0]) + 1 || (r[0] === 'Workflow' ? 99 : 50));
        return { ai: [...ai], data: list, rows: rows.sort((a, b) => at(a) - at(b)) };
      } };
    return see;
  }

  function jpeg(b, see, keep) {
    const out = [b.subarray(0, 2)]; let i = 2, ori = 1, at = -1, ex = null;
    while (i + 1 < b.length) {
      if (b[i] !== 0xFF) bad('Struktur JPEG rusak');
      const m = b[i+1];
      if (m === 0xFF) { i++; continue; }
      if (m === 0xD9) {
        if (see && b.length > i+2) see.text(b.subarray(i+2));
        out.push(Uint8Array.of(0xFF, 0xD9));
        const x = tiff(ex, ori, keep); if (x) { const n = x.length + 8; out.splice(at, 0, Uint8Array.from([0xFF, 0xE1, n >> 8, n & 255, ...enc('Exif\0\0'), ...x])); }
        return out;
      }
      const len = be(b, i+2, 2), end = i + 2 + len;
      if (len < 2 || end > b.length) bad('Struktur JPEG rusak');
      let stay = true;
      if (m === 0xE0) stay = starts(b, i+4, 'JFIF\0');
      else if (m === 0xE2) stay = starts(b, i+4, 'ICC_PROFILE\0');
      else if (m === 0xEE) stay = starts(b, i+4, 'Adobe');
      else if ((m >= 0xE1 && m <= 0xEF) || m === 0xFE) stay = false;
      if (m === 0xE1 && !ex && starts(b, i+4, 'Exif\0\0')) { ex = b.slice(i+10, end); ori = readOri(ex); }
      if (at < 0 && m !== 0xE0) at = out.length;
      if (stay) out.push(b.subarray(i, end)); else if (see) starts(b, i+4, 'Exif\0\0') ? see.exif(b.slice(i+10, end)) : see.text(b.subarray(i+4, end));
      i = end;
      if (m === 0xDA) {
        const s = i;
        while (i + 1 < b.length && !(b[i] === 0xFF && b[i+1] !== 0 && b[i+1] !== 0xFF && !(b[i+1] >= 0xD0 && b[i+1] <= 0xD7))) i++;
        out.push(b.subarray(s, i));
      }
    }
    bad('JPEG tidak lengkap');
  }

  const PNG_KEEP = new Set('IHDR PLTE IDAT IEND tRNS iCCP sRGB gAMA cHRM cICP mDCV cLLI sBIT bKGD pHYs acTL fcTL fdAT'.split(' '));
  const crc = d => { let c = ~0; for (const x of d) { c ^= x; for (let k = 0; k < 8; k++) c = c & 1 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1; } return ~c >>> 0; };
  function png(b, see, keep) {
    const out = [b.subarray(0, 8)]; let i = 8, ori = 1, ex = null;
    while (i < b.length) {
      const len = be(b, i, 4), end = i + 12 + len, t = tag(b, i+4);
      if (end > b.length) bad('Struktur PNG rusak');
      if (t === 'eXIf') { ex = b.slice(i+8, end-4); ori = readOri(ex); }
      if (PNG_KEEP.has(t)) out.push(b.subarray(i, end));
      else if (see) { const d = b.subarray(i+8, end-4), z = d.indexOf(0); t === 'eXIf' ? see.exif(b.slice(i+8, end-4)) : t === 'tIME' ? see.note('Tanggal') : /^(tEXt|iTXt|zTXt)$/.test(t) && z > 0 ? (see.key(latin.decode(d.subarray(0, z)), d), see.png(t, latin.decode(d.subarray(0, z)), d)) : see.text(b.subarray(i+4, end-4)); }
      if (t === 'IEND') {
        if (see && b.length > end) see.text(b.subarray(end));
        const x = tiff(ex, ori, keep); if (x) { const c = [...enc('eXIf'), ...x]; out.splice(2, 0, Uint8Array.from([...b32(c.length-4), ...c, ...b32(crc(c))])); }
        return out;
      }
      i = end;
    }
    bad('PNG tidak lengkap');
  }

  function webp(b, see, keep) {
    const le = v => b32(v).reverse(), out = []; let i = 12, x = null, ori = 1, ex = null;
    while (i + 8 <= b.length) {
      const len = b[i+4] + b[i+5]*256 + b[i+6]*65536 + b[i+7]*16777216, end = i + 8 + len, t = tag(b, i);
      if (end > b.length) bad('Struktur WebP rusak');
      if (t === 'EXIF') { ex = starts(b, i+8, 'Exif\0\0') ? b.slice(i+14, end) : b.slice(i+8, end); ori = readOri(ex); }
      if (['VP8 ','VP8L','VP8X','ALPH','ANIM','ANMF','ICCP'].includes(t)) {
        const c = b.slice(i, end); if (t === 'VP8X') { x = c; c[8] &= ~0x0C; }
        out.push(c); if (len % 2) out.push(new Uint8Array(1));
      } else if (see) t === 'EXIF' ? see.exif(starts(b, i+8, 'Exif\0\0') ? b.slice(i+14, end) : b.slice(i+8, end)) : see.text(b.subarray(i, end));
      i = end + len % 2;
    }
    const e = x && tiff(ex, ori, keep); if (e) { x[8] |= 8; out.push(Uint8Array.from([...enc('EXIF'), ...le(e.length), ...e])); }
    const n = out.reduce((a, c) => a + c.length, 4);
    return [Uint8Array.from([...enc('RIFF'), ...le(n), ...enc('WEBP')]), ...out];
  }

  function boxes(b, from, to) {
    const r = []; let i = from;
    while (i + 8 <= to) {
      let n = be(b, i, 4), h = 8;
      if (n === 1) { n = be(b, i+8, 8); h = 16; } else if (n === 0) n = to - i;
      if (n < h || i + n > to) bad();
      r.push({ type: tag(b, i+4), start: i, body: i+h, end: i+n }); i += n;
    }
    return r;
  }
  const free = (b, x) => { b.set(enc('free'), x.start+4); b.fill(0, x.body, x.end); };

  // Phones append private data after the picture or video (Samsung sefd, motion photos), so only known boxes stay.
  const MEDIA = ['ftyp','styp','meta','moov','moof','mdat','mfra','sidx','ssix','prft','wide','pdin'];
  const times = (b, x) => b.fill(0, x.body+4, x.body + (b[x.body] === 1 ? 20 : 12));
  const dated = (b, x) => be(b, x.body + 4, b[x.body] === 1 ? 8 : 4) > 0;
  const scrub = (b, x, see, keep) => { for (const y of boxes(b, x.body, x.end)) {     // moving AVIF/HEIC: dates and user data
    if (['udta','meta','uuid'].includes(y.type)) { see?.text(b.subarray(y.body, y.end)); free(b, y); } else if (['mvhd','tkhd','mdhd'].includes(y.type)) { if (see && y.type === 'mvhd' && dated(b, y)) see.note('Tanggal'); if (!keep.has('tanggal')) times(b, y); } else if (['trak','mdia'].includes(y.type)) scrub(b, y, see, keep); } };

  function heif(src, see, keep) {
    const b = src.slice(), top = boxes(src, 0, src.length), meta = top.find(x => x.type === 'meta');
    const no = () => bad('Varian HEIC/AVIF ini belum didukung');
    if (!meta) no();
    for (const x of top) if (!MEDIA.includes(x.type)) { see?.text(b.subarray(x.body, x.end)); free(b, x); } else if (x.type === 'moov') scrub(b, x, see, keep);
    const kids = boxes(src, meta.body+4, meta.end), kid = t => kids.find(x => x.type === t), target = new Map();
    const iinf = kid('iinf');
    if (iinf) for (const e of boxes(src, iinf.body + 4 + (src[iinf.body] === 0 ? 2 : 4), iinf.end)) {
      const v = src[e.body], w = v === 3 ? 4 : 2; if (e.type !== 'infe' || v < 2) continue;
      const t = tag(src, e.body+6+w); if (['Exif','mime','uri '].includes(t)) target.set(be(src, e.body+4, w), t);
    }
    if (!target.size) return [b];
    const iloc = kid('iloc'), idat = kid('idat'); if (!iloc) bad();
    let p = iloc.body; const v = src[p]; p += 4;
    const take = n => { const r = n ? be(src, p, n) : 0; p += n; return r; };
    const s1 = take(1), s2 = take(1), ix = v > 0 ? s2 & 15 : 0;
    for (let c = take(v < 2 ? 2 : 4); c > 0; c--) {
      const id = take(v < 2 ? 2 : 4), method = v > 0 ? take(2) & 15 : 0; take(2);
      const base = take(s2 >> 4);
      for (let k = take(2); k > 0; k--) {
        take(ix); const off = take(s1 >> 4), len = take(s1 & 15);
        if (!target.has(id)) continue;
        if (method > 1 || !len) no();
        if (method === 1 && !idat) bad();
        const s = base + off + (method === 1 ? idat.body : 0); if (s + len > b.length) bad();
        if (see) target.get(id) === 'Exif' ? see.exif(src.slice(s + 4 + be(src, s, 4), s+len)) : see.text(src.subarray(s, s+len));
        const isExif = target.get(id) === 'Exif', kept = isExif && len > 8 && tiff(src.slice(s + 4 + be(src, s, 4), s+len), 1, keep), blank = [0,0,0,0,...(kept && kept.length + 4 <= len ? kept : oriTiff(1))];
        b.fill(isExif ? 0 : 32, s, s+len);
        if (isExif && len >= blank.length) b.set(blank, s);        // strict readers need a valid empty EXIF
      }
    }
    return [b];
  }

  const read = async (f, s, e) => new Uint8Array(await f.slice(s, Math.min(e, f.size)).arrayBuffer());

  // Applies same-length patches ({s, bytes} or {s, e} = zeros) to a file without loading it all.
  function patch(f, list) {
    list.sort((a, b) => a.s - b.s); const out = []; let at = 0;
    for (const p of list) {
      const e = p.bytes ? p.s + p.bytes.length : p.e;
      if (p.s < at || e > f.size) bad();
      if (p.s > at) out.push(f.slice(at, p.s));
      out.push(p.bytes || new Uint8Array(e - p.s)); at = e;
    }
    if (at < f.size) out.push(f.slice(at));
    return out;
  }

  // Named values in phone videos and audio: QuickTime key list (iPhone, Android), iTunes list, or ©-boxes.
  function named(b, x, see) {
    const s = x.body + (x.type === 'meta' && be(b, x.body, 4) === 0 ? 4 : 0); let k; try { k = boxes(b, s, x.end); } catch { return; }
    const keys = k.find(y => y.type === 'keys'), ilst = k.find(y => y.type === 'ilst'), names = keys ? boxes(b, keys.body+8, keys.end).map(y => latin.decode(b.subarray(y.body, y.end))) : [];
    const say = (n, v) => { if (!/\S/.test(v)) return; if (/make$|manufacturer$|\xA9mak/.test(n)) { see.have.mak ??= v; see.camera(v); } else if (/model$|\xA9mod/.test(n)) { see.have.mod ??= v; see.camera(v); } else see.item(n, v); };
    for (const y of k) if (y.type[0] === '\xA9' && y.end - y.body > 4) say(y.type, utf8(b.subarray(y.body+4, y.end))); else if (y.type === 'meta') named(b, y, see);
    const l = k.find(y => y.type === 'loci'); if (l) { const z = b.indexOf(0, l.body+6) + 2, g = i => ((be(b, i, 4) << 0) / 65536).toFixed(5), sign = x => (x[0] === '-' ? '' : '+') + x; if (z > 1 && z + 8 <= l.end) see.item('location', sign(g(z+4)) + sign(g(z)) + '/'); }
    if (ilst) for (const y of boxes(b, ilst.body, ilst.end)) { const kind = y.end - y.body > 16 ? be(b, y.body+8, 4) : 0; if (kind === 13 || kind === 14) { see.row('Gambar sampul', 'Ada'); continue; } if (kind !== 1) continue;
      let n = names[be(b, y.start+4, 4) - 1] || y.type; if (n === '----') continue; if (/\./.test(n)) n = n.split('.').slice(/location/.test(n) ? -2 : -1)[0]; say(n, utf8(b.subarray(y.body+16, y.end))); }
  }
  const box = (t, d) => [...b32(d.length + 8), ...enc(t), ...d];
  async function mp4(f, see, keep, sound) {
    see ??= keep.size ? reader() : undefined; const spare = [];
    const top = []; let i = 0;
    while (i + 8 <= f.size) {
      const h = await read(f, i, i+16); let n = be(h, 0, 4), k = 8;
      if (n === 1) { n = be(h, 8, 8); k = 16; } else if (n === 0) n = f.size - i;
      if (n < k || i + n > f.size) bad('Struktur video rusak atau tidak lengkap');
      top.push({ type: tag(h, 4), start: i, body: i+k, end: i+n }); i += n;
    }
    const mv = top.find(x => x.type === 'moov'); if (!mv) bad('File tidak punya indeks (moov)');
    const patches = [];
    for (const x of top) if (x.type === 'meta' || !MEDIA.includes(x.type)) {
      if (see) see.text(await read(f, x.body, Math.min(x.end, x.body + (1 << 22))));
      patches.push({ s: x.start+4, bytes: enc('free') }); if (x.end > x.body) patches.push({ s: x.body, e: x.end });
    }
    const b = await read(f, mv.start, mv.end), h = mv.body - mv.start, kids = boxes(b, h, b.length);
    const JUNK = ['udta','meta','uuid','free','skip'];
    if (kids.some(x => x.type === 'cmov')) bad('Video dengan indeks terkompresi belum didukung');
    const drop = x => { if (see) { see.text(b.subarray(x.body, x.end)); try { named(b, x, see); } catch {} } free(b, x); spare.push(x); };
    const fragmented = kids.some(x => x.type === 'mvex'), wipe = []; let vids = 0, sounds = 0;
    for (const x of kids) {
      if (JUNK.includes(x.type)) drop(x);
      else if (x.type === 'mvhd') { if (see && dated(b, x)) { see.note('Tanggal'); const w = b[x.body] === 1 ? 8 : 4, t = be(b, x.body+4, w) - 2082844800; if (t > 0) see.row('Tanggal', new Date(t * 1000).toISOString().replace('T', ' ').slice(0, 19) + ' UTC'); } if (!keep.has('tanggal')) times(b, x); }
      else if (x.type === 'trak') {
        const tk = boxes(b, x.body, x.end), mdia = tk.find(y => y.type === 'mdia'); if (!mdia) bad();
        const md = boxes(b, mdia.body, mdia.end), hd = md.find(y => y.type === 'hdlr'), minf = md.find(y => y.type === 'minf');
        if (!hd || !minf) bad();
        const mi = boxes(b, minf.body, minf.end), stbl = mi.find(y => y.type === 'stbl'); if (!stbl) bad();
        const st = boxes(b, stbl.body, stbl.end), get = t => st.find(y => y.type === t), kind = tag(b, hd.body+8);
        if (kind !== 'vide' && kind !== 'soun') {                  // GPS, timecode, chapter and data tracks
          if (fragmented) bad('Video ini punya track data yang belum didukung');
          const sz = get('stsz'), sc = get('stsc'), co = get('stco') || get('co64'); if (!sz || !sc || !co) bad('Track data belum didukung');
          const fix = be(b, sz.body+4, 4), cnt = be(b, sz.body+8, 4), w = co.type === 'co64' ? 8 : 4;
          const chunks = be(b, co.body+4, 4), runs = be(b, sc.body+4, 4); let s = 0, r = 0;
          for (let c = 1; c <= chunks && s < cnt; c++) {
            while (r + 1 < runs && be(b, sc.body+8+(r+1)*12, 4) <= c) r++;
            const per = be(b, sc.body+12+r*12, 4); let len = 0;
            for (let q = 0; q < per && s < cnt; q++, s++) len += fix || be(b, sz.body+12+s*4, 4);
            const o = be(b, co.body+8+(c-1)*w, w); if (len) wipe.push({ s: o, e: o+len });
          }
          see?.note(['text','sbtl','subt','clcp'].includes(kind) ? 'Teks/subtitle' : kind === 'tmcd' ? 'Timecode' : 'Data sensor');
          free(b, x); continue;
        }
        if (kind === 'vide') vids++; else sounds++;
        for (const y of tk) { if (JUNK.includes(y.type)) drop(y); else if (y.type === 'tref') free(b, y); if (y.type === 'tkhd' && !keep.has('tanggal')) times(b, y); }
        for (const y of md) { if (JUNK.includes(y.type)) drop(y); if (y.type === 'mdhd' && !keep.has('tanggal')) times(b, y); }
        for (const y of [hd, ...mi.filter(z => z.type === 'hdlr')]) b.fill(0, y.body+24, y.end);
        const sd = get('stsd');
        if (kind === 'vide' && sd) for (const e of boxes(b, sd.body+8, sd.end)) if (e.end >= e.start+82) b.fill(0, e.start+50, e.start+82);
      }
    }
    if (!vids && !(sound && sounds)) bad(sound ? 'Tidak ada suara di file ini' : 'Tidak ada gambar video di file ini');
    // Chosen fields go back into the space their old box left, so every offset stays valid.
    const text = (t, v) => { const d = [...enc(unescape(encodeURIComponent(v.trim())))].slice(0, 200); return box(t, [d.length >> 8, d.length & 255, 0x55, 0xC4, ...d]); }, w = see?.have || {}, back = [];
    if (keep.has('kamera')) { if (w.mak) back.push(...text('\xA9mak', w.mak)); if (w.mod) back.push(...text('\xA9mod', w.mod)); } if (keep.has('lokasi') && w.xyz) back.push(...text('\xA9xyz', w.xyz));
    if (back.length) { const u = box('udta', back), x = spare.find(x => kids.includes(x) && (x.end - x.start === u.length || x.end - x.start >= u.length + 8)); if (x) { b.fill(0, x.start, x.end); b.set(u, x.start); const r = x.end - x.start - u.length; if (r) b.set([...b32(r), ...enc('free')], x.start + u.length); } }
    patches.push({ s: mv.start, bytes: b });
    wipe.sort((a, c) => a.s - c.s); let last = null;
    for (const w of wipe) {
      if (!top.some(x => x.type === 'mdat' && w.s >= x.body && w.e <= x.end)) bad();
      if (last && w.s <= last.e) last.e = Math.max(last.e, w.e); else patches.push(last = w);
    }
    return patch(f, patches);
  }

  // Matroska / WebM
  const vint = (b, i, id) => {
    let n = 1, m = 0x80; while (n <= 8 && !(b[i] & m)) { n++; m >>= 1; }
    if (n > 8 || i + n > b.length) bad('Struktur MKV/WebM rusak');
    let v = id ? b[i] : b[i] & (m-1), ones = (b[i] & (m-1)) === m-1;
    for (let k = 1; k < n; k++) { v = v * 256 + b[i+k]; if (b[i+k] !== 255) ones = false; }
    return { v, n, unknown: !id && ones };
  };
  const el = (b, i) => { const a = vint(b, i, true), s = vint(b, i + a.n); return { id: a.v, start: i, body: i+a.n+s.n, end: i+a.n+s.n+s.v, unknown: s.unknown }; };
  const els = (b, i, to) => { const r = []; while (i < to) { const x = el(b, i); if (x.unknown || x.end > to) bad('Struktur MKV/WebM rusak'); r.push(x); i = x.end; } return r; };
  const voidHead = L => {
    if (L < 9) return Uint8Array.of(0xEC, 0x80 | (L-2));
    const h = new Uint8Array(9); h[0] = 0xEC; h[1] = 1; let v = L - 9; for (let k = 8; k > 1; k--) { h[k] = v % 256; v = Math.floor(v / 256); } return h;
  };
  const toVoid = (b, x) => { b.fill(0, x.start, x.end); b.set(voidHead(x.end - x.start), x.start); };
  const TAGS = 0x1254C367, CHAP = 0x1043A770, ATT = 0x1941A469, INFO = 0x1549A966, TRACKS = 0x1654AE6B, SEEK = 0x114D9B74, CLUSTER = 0x1F43B675, CUES = 0x1C53BB6B, CRC = 0xBF, VOID = 0xEC;
  // Tags are name/value pairs, nested
  const tagsOf = (b, i, to, see) => { try { for (const x of els(b, i, to)) if (x.id === 0x7373) tagsOf(b, x.body, x.end, see); else if (x.id === 0x67C8) { const l = els(b, x.body, x.end), g = id => { const y = l.find(z => z.id === id); return y ? utf8(b.subarray(y.body, y.end)) : ''; }; if (!/^(DURATION|_STATISTICS|NUMBER_OF|BPS)/.test(g(0x45A3))) see.item(g(0x45A3), g(0x4487)); tagsOf(b, x.body, x.end, see); } } catch {} };
  async function mkv(f, see, keep) {
    const at = async i => { const h = await read(f, i, i+16), x = el(h, 0); return { id: x.id, start: i, body: i+x.body, end: i+x.end, unknown: x.unknown }; };
    const head = await at(0), seg = await at(head.end); if (seg.id !== 0x18538067) bad('Struktur MKV/WebM rusak');
    const end = seg.unknown ? f.size : Math.min(seg.end, f.size), P = []; let i = seg.body;
    while (i + 2 <= end) {
      const x = await at(i);
      if (x.unknown) { if (x.id !== CLUSTER) bad('Struktur MKV/WebM rusak'); i = x.body; continue; }   // live recordings
      if (x.end > end) { if (x.id === CLUSTER || [0xA3,0xA0].includes(x.id)) break; bad('Struktur MKV/WebM rusak'); }
      if ([TAGS, CHAP, ATT, CRC, VOID].includes(x.id)) {
        if (see && x.id !== CRC && x.id !== VOID) { if (x.id === CHAP) see.note('Bab'); const t = await read(f, x.body, Math.min(x.end, x.body + (1 << 22))); see.text(t); if (x.id === TAGS) tagsOf(t, 0, t.length, see); }
        const h = voidHead(x.end - x.start); P.push({ s: x.start, bytes: h });
        if (x.end > x.start + h.length) P.push({ s: x.start+h.length, e: x.end });
      } else if ([INFO, TRACKS, SEEK].includes(x.id)) {
        const b = await read(f, x.start, x.end);
        for (const y of els(b, x.body - x.start, b.length)) {
          if (y.id === CRC || y.id === VOID) toVoid(b, y);
          else if (x.id === INFO) {
            if (see && y.id === 0x4461) { see.note('Tanggal'); const t = b.subarray(y.body, y.end); if (t.length === 8 && t[0] < 128) see.row('Tanggal', new Date(978307200000 + be(t, 0, 4) * 4294.967296 + be(t, 4, 4) / 1e6).toISOString().replace('T', ' ').slice(0, 19) + ' UTC'); } else if (see && [0x7BA9, 0x7384, 0x4D80, 0x5741].includes(y.id)) { see.text(b.subarray(y.body, y.end)); see.item(y.id === 0x7BA9 ? 'title' : y.id === 0x7384 ? 'Nama file lama' : 'writingapp', utf8(b.subarray(y.body, y.end))); }
            if ([0x7BA9, 0x4461, 0x7384].includes(y.id) && !(y.id === 0x4461 && keep.has('tanggal'))) toVoid(b, y);
            if ([0x4D80, 0x5741].includes(y.id)) b.fill(0, y.body, y.end);       // required fields: keep, but empty
          } else if (x.id === TRACKS && y.id === 0xAE) { for (const z of els(b, y.body, y.end)) if (z.id === 0x536E) toVoid(b, z); }
          else if (x.id === SEEK && y.id === 0x4DBB) {
            const s = els(b, y.body, y.end).find(z => z.id === 0x53AB);
            if (s && [TAGS, CHAP, ATT].includes(be(b, s.body, s.end - s.body))) toVoid(b, y);
          }
        }
        P.push({ s: x.start, bytes: b });
      }
      i = x.end;
    }
    if (see && end < f.size) see.text(await read(f, end, end + (1 << 22)));
    return patch(f.slice(0, end), P);                              // drops anything appended after the video
  }

  function gif(b, see) {
    const out = [], table = i => b[i] & 128 ? 3 << ((b[i] & 7) + 1) : 0, chain = i => { while (b[i]) { i += b[i] + 1; if (i >= b.length) bad('GIF tidak lengkap'); } return i + 1; };
    let i = 13 + table(10), from = 0; const cut = (s, e) => { out.push(b.subarray(from, s)); from = e; };
    while (i < b.length) {
      if (b[i] === 0x3B) { if (see && b.length > i+1) see.text(b.subarray(i+1)); out.push(b.subarray(from, i+1)); return out; }
      if (b[i] === 0x2C) { i = chain(i + 11 + table(i+9)); continue; }
      if (b[i] !== 0x21) bad('Struktur GIF rusak');
      const e = chain(i+2), app = b[i+1] === 0xFF ? latin.decode(b.subarray(i+3, i+14)) : '';
      if (b[i+1] === 0xFE || (b[i+1] === 0xFF && !['NETSCAPE2.0','ANIMEXTS1.0','ICCRGBG1012'].includes(app))) {
        if (see) { let t = [], k = i+2; if (/^XMP/.test(app)) t = [...b.subarray(i+14, e)]; else while (b[k]) { t.push(...b.subarray(k+1, k+1+b[k])); k += b[k] + 1; } t = Uint8Array.from(t); see.text(t); if (!app) see.item('comment', utf8(t)); }
        cut(i, e);
      }
      i = e;
    }
    bad('GIF tidak lengkap');
  }

  // Sound: tags sit around the audio, or in their own blocks. The audio itself is copied as is.
  function id3(b, see) {
    const v = b[3], safe = i => b[i]*2097152 + b[i+1]*16384 + b[i+2]*128 + b[i+3], old = v === 2, H = old ? 6 : 10; see.text(b); let i = 10; if (b[5] & 64) i += v === 4 ? safe(10) : be(b, 10, 4) + 4;
    while (i + H < b.length && b[i]) {
      const t = latin.decode(b.subarray(i, i + (old ? 3 : 4))), n = old ? be(b, i+3, 3) : v === 4 ? safe(i+4) : be(b, i+4, 4), d = b.subarray(i+H, i+H+n); i += H + n; if (!n) continue;
      const say = (x, e) => (e === 1 ? wide(x) ?? utf16(x, true) : e === 2 ? utf16(x, false) : e === 3 ? utf8(x) : latin.decode(x)), pair = (x, e) => { const s = say(x, e).split('\0').map(y => y.replace(/^\uFEFF/, '')); return [s[0], s.slice(1).join(' ')]; };
      if (/^(APIC|PIC)$/.test(t)) see.row('Gambar sampul', 'Ada'); else if (/^(TXXX|TXX)$/.test(t)) see.item(...pair(d.subarray(1), d[0])); else if (/^(COMM|COM|USLT|ULT)$/.test(t)) see.item(t, pair(d.subarray(4), d[0])[1]); else if (t[0] === 'T') see.item(t, say(d.subarray(1), d[0])); else if (t !== 'PRIV') see.row(t, 'Ada');
    }
  }
  async function mp3(f, see) {
    let s = 0, e = f.size, h;
    while (starts(h = await read(f, s, s+10), 0, 'ID3')) { const n = 10 + h[6]*2097152 + h[7]*16384 + h[8]*128 + h[9] + (h[5] & 16 ? 10 : 0); if (s + n > e) bad('Struktur MP3 rusak'); if (see) id3(await read(f, s, s+n), see); s += n; }
    for (let again = true; again;) {
      again = false; const t = await read(f, Math.max(s, e-128), e), p = t.length - 32;
      if (t.length === 128 && starts(t, 0, 'TAG')) { if (see) { see.text(t.subarray(3)); see.item('title', latin.decode(t.subarray(3, 33))); see.item('artist', latin.decode(t.subarray(33, 63))); } e -= 128; again = true; }
      else if (p >= 0 && starts(t, p, 'APETAGEX')) { const n = t[p+12] + t[p+13]*256 + t[p+14]*65536 + t[p+15]*16777216 + (t[p+23] & 128 ? 32 : 0); if (n < 32 || e - n < s) bad('Struktur MP3 rusak'); see?.text(await read(f, e-n, e)); e -= n; again = true; }
      else if (t.length > 9 && starts(t, t.length-9, 'LYRICS200')) { const n = +latin.decode(t.subarray(t.length-15, t.length-9)) + 15; if (!(n > 15) || e - n < s) bad('Struktur MP3 rusak'); see?.text(await read(f, e-n, e)); e -= n; again = true; }
    }
    const a = await read(f, s, Math.min(e, s + 65536)); let k = 0; while (k + 1 < a.length && !(a[k] === 0xFF && (a[k+1] & 0xE0) === 0xE0)) k++; if (k + 1 >= a.length) bad('Tidak ada suara di file ini');
    return [f.slice(s, e)];
  }
  async function wav(f, see) {
    const out = [], le = v => b32(v).reverse(); let i = 12, n = 4, sound = false;
    while (i + 8 <= f.size) {
      const h = await read(f, i, i+8), t = tag(h, 0), len = h[4] + h[5]*256 + h[6]*65536 + h[7]*16777216; let e = i + 8 + len;
      if (e > f.size) { if (t !== 'data') bad('Struktur WAV rusak'); e = f.size; }
      if (['fmt ','data','fact'].includes(t)) { if (t === 'data') sound = true; const r = e - i - 8; out.push(Uint8Array.from([...enc(t), ...le(r)]), f.slice(i+8, e)); n += 8 + r; if (r % 2) { out.push(new Uint8Array(1)); n++; } }
      else if (see) { const d = await read(f, i+8, Math.min(e, i + 8 + (1 << 22))); if (/^id3 $/i.test(t) && starts(d, 0, 'ID3')) id3(d, see); else if (t !== 'JUNK' && t !== 'PAD ') { see.text(d); if (t === 'LIST' && tag(d, 0) === 'INFO') for (let k = 4; k + 8 <= d.length;) { const m = d[k+4] + d[k+5]*256 + d[k+6]*65536; see.item(tag(d, k), utf8(d.subarray(k+8, k+8+m))); k += 8 + m + m % 2; } } }
      i = e + len % 2;
    }
    if (!sound) bad('Tidak ada suara di file ini');
    return [Uint8Array.from([...enc('RIFF'), ...le(n), ...enc('WAVE')]), ...out];
  }
  async function flac(f, see) {
    let i = 0, h = await read(f, 0, 10); if (starts(h, 0, 'ID3')) { const n = 10 + h[6]*2097152 + h[7]*16384 + h[8]*128 + h[9]; if (see) id3(await read(f, 0, n), see); i = n; h = await read(f, i, i+4); } if (!starts(h, 0, 'fLaC')) bad('Struktur FLAC rusak');
    const keep = []; i += 4;
    for (let last = false; !last;) {
      h = await read(f, i, i+4); const n = be(h, 1, 3), t = h[0] & 127, e = i + 4 + n; last = h[0] > 127; if (e > f.size) bad('Struktur FLAC rusak');
      if (t === 0 || t === 3) keep.push((await read(f, i, e)).slice());
      else if (see && t !== 1) { const d = await read(f, i+4, e); see.text(d); if (t === 6) see.row('Gambar sampul', 'Ada'); if (t === 4) { const le = p => d[p] + d[p+1]*256 + d[p+2]*65536 + d[p+3]*16777216; let p = 4 + le(0); for (let c = le(p), k = (p += 4, 0); k < c && p + 4 <= d.length; k++) { const m = le(p), x = utf8(d.subarray(p+4, p+4+m)), q = x.indexOf('='); if (q > 0) see.item(x.slice(0, q), x.slice(q+1)); p += 4 + m; } } }
      i = e;
    }
    if (!keep.length || (keep[0][0] & 127) !== 0) bad('Struktur FLAC rusak');
    keep.forEach((k, n) => { k[0] = (k[0] & 127) | (n === keep.length-1 ? 128 : 0); });
    return [enc('fLaC'), ...keep, f.slice(i)];
  }

  // PDF: blanked in place, so the page contents and the index stay exactly where they are.
  async function pdf(src, see) {
    const b = src.slice(), S = latin.decode(b), no = m => bad(m || 'PDF jenis ini belum didukung');
    if (/\/ByteRange\s*\[/.test(S)) no('PDF bertanda tangan digital tidak diubah, supaya tanda tangannya tetap sah'); if (/\/Encrypt\s+\d+\s+\d+\s+R|\/Encrypt\s*<</.test(S)) no('PDF terkunci kata sandi, buka dulu kuncinya');
    const info = new Set([...S.matchAll(/\/Info\s+(\d+)\s+\d+\s+R/g)].map(m => +m[1])), found = new Set(), refs = new Map(); let dry = true;      // refs: values kept in objects of their own (Apple does this)
    // End of a << >> dictionary, minding strings and comments.
    const str = (T, i) => { let d = 0; for (; i < T.length; i++) { const c = T[i]; if (c === '\\') i++; else if (c === '(') d++; else if (c === ')' && !--d) return i + 1; } no('Struktur PDF rusak'); };
    const dict = (T, i) => { let d = 0; for (; i < T.length;) { if (T[i] === '(') i = str(T, i); else if (T[i] === '%') { while (i < T.length && !/[\r\n]/.test(T[i])) i++; } else if (T.startsWith('<<', i)) { d++; i += 2; } else if (T.startsWith('>>', i)) { i += 2; if (!--d) return i; } else i++; } no('Struktur PDF rusak'); };
    const value = r => { let x; if (r[0] === '<') { const h = r.slice(1, -1).replace(/\s/g, ''); x = (h.match(/../g) || []).map(y => parseInt(y, 16)); } else { x = []; const q = r.slice(1, -1); for (let i = 0; i < q.length; i++) { if (q[i] !== '\\') { x.push(code(q[i])); continue; } const o = /^[0-7]{1,3}/.exec(q.slice(i+1, i+4)); if (o) { x.push(parseInt(o[0], 8) & 255); i += o[0].length; } else { i++; const m = { n: 10, r: 13, t: 9, b: 8, f: 12 }[q[i]]; if (q[i] !== '\n' && q[i] !== '\r') x.push(m ?? code(q[i])); } } }
      const u = Uint8Array.from(x); return wide(u) ?? utf8(u); };
    // Every text value in an Info dictionary becomes spaces.
    const show = (name, v) => see?.item(name === 'Creator' ? 'Software' : name, /Date$/.test(name) ? v.replace(/^D:(\d{4})(\d\d)?(\d\d)?(\d\d)?(\d\d)?.*/, (_, y, m, d, h, n) => y + (m ? '-' + m : '') + (d ? '-' + d : '') + (h ? ` ${h}:${n || '00'}` : '')) : v);
    const text = (T, i, name, put) => { const z = T[i] === '(' ? str(T, i) : T[i] === '<' ? T.indexOf('>', i) + 1 : 0; if (z && !dry && /\S/.test(T.slice(i+1, z-1))) { show(name, value(T.slice(i, z))); put(i+1, z-1); } return z; };
    const empty = (T, i, e, put) => { let name = ''; for (i += 2; i < e;) { const m = /^\/([^\s\/<>()[\]%]+)/.exec(T.slice(i, i+80)); if (m) { name = m[1]; i += m[0].length; } else if (T[i] === '(' || (T[i] === '<' && T[i+1] !== '<')) { const z = text(T, i, name, put); if (!z) no(); i = z; } else { const r = name && /^(\d+)\s+\d+\s+R\b/.exec(T.slice(i, i+30)); if (r) { refs.set(+r[1], name); i += r[0].length; } else i++; } } };
    const re = /(\d+)\s+(\d+)\s+obj\b\s*/g; const scan = async () => { let m; re.lastIndex = 0; while ((m = re.exec(S))) {
      let i = re.lastIndex; const num = +m[1]; if (!S.startsWith('<<', i)) { if (refs.has(num)) text(S, i, refs.get(num), (s, z) => b.fill(32, s, z)); continue; }
      const e = dict(S, i), D = S.slice(i, e), st = /^\s*stream(\r\n|\n|\r)/.exec(S.slice(e, e+40));
      if (info.has(num) && !st) { found.add(num); empty(S, i, e, (s, z) => b.fill(32, s, z)); }
      re.lastIndex = e; if (!st) continue;
      const s = e + st[0].length, L = /\/Length\s+(\d+)(?!\s+\d+\s+R)/.exec(D); let z = L ? s + +L[1] : -1; if (z < 0 || /\S/.test(S.slice(z, S.indexOf('endstream', z)))) { z = S.indexOf('endstream', s); if (z < 0) no('PDF tidak lengkap'); if (S[z-1] === '\n') z--; if (S[z-1] === '\r') z--; }
      re.lastIndex = z; const small = /\/Type\s*\/ObjStm\b/.test(D); if (dry && !small) continue; const flate = /\/Filter\s*\[?\s*\/(FlateDecode|Fl)\b\s*\]?/.exec(D);
      if (/\/Type\s*\/Metadata\b/.test(D) || /^\s*<\?xpacket/.test(S.slice(s, s+40)) || (/\/Type\s*\/EmbeddedFile\b/.test(D) && /jumb[\s\S]{0,40}c2pa|c2pa\.(claim|assertions)/.test(S.slice(s, Math.min(z, s+200000))))) {
        if (see) { let t = src.subarray(s, z); if (flate) t = await inflate(t.slice()).catch(() => t); see.text(t); }
        if (flate) b.fill(32, i + flate.index, i + flate.index + flate[0].length); else if (/\/Filter/.test(D)) no(); b.fill(32, s, z);
      } else if (/\/Filter\s*\[?\s*\/(DCTDecode|DCT)\b/.test(D) && b[s] === 0xFF && b[s+1] === 0xD8) {     // photos inside the PDF
        for (let k = s+2; k + 4 < z && b[k] === 0xFF && b[k+1] !== 0xDA;) { const c = b[k+1], n = be(b, k+2, 2), q = k + 2 + n; if (n < 2 || q > z) break; if (c === 0xE1 || c === 0xED || c === 0xFE || c === 0xEB) { if (see) starts(b, k+4, 'Exif\0\0') ? see.exif(b.slice(k+10, q)) : see.text(b.slice(k+4, q)); b.fill(0, k+4, q); } k = q; }
      } else if (small && info.size) {
        const N = +/\/N\s+(\d+)/.exec(D)?.[1], F = +/\/First\s+(\d+)/.exec(D)?.[1]; if (!flate && /\/Filter/.test(D)) no();
        const t = flate ? await inflate(src.slice(s, z)).catch(() => no()) : src.slice(s, z), T = latin.decode(t), head = T.slice(0, F).trim().split(/\s+/).map(Number); let hit = false;
        for (let k = 0; k < N; k++) if (!info.has(head[k*2]) && refs.has(head[k*2])) text(T, F + head[k*2+1], refs.get(head[k*2]), (x, y) => { hit = true; t.fill(32, x, y); }); else if (info.has(head[k*2])) { const o = F + head[k*2+1]; if (/\/(DecodeParms|DP)\b/.test(D) || !T.startsWith('<<', o)) no(); found.add(head[k*2]); empty(T, o, dict(T, o), (x, y) => { hit = true; t.fill(32, x, y); }); }
        if (hit) { const p = flate ? await deflate(t) : t; if (p.length > z - s) no(); b.fill(32, s, z); b.set(p, s); if (L) b.set(enc(String(p.length).padStart(L[1].length, '0')), i + L.index + L[0].length - L[1].length); }
      }
    } };
    await scan(); dry = false; await scan();
    if ([...info].some(n => !found.has(n) && new RegExp('(^|\\D)' + n + '\\s+0\\s+obj').test(S))) no();
    return [b];
  }

  async function verify(blob) {
    const marks = ['c2pa.claim', 'c2pa.assertions', 'c2pa.signature', 'http://ns.adobe.com/xap/1.0/\0'], dec = new TextDecoder('latin1'), N = 1 << 24;
    for (let i = 0; i < blob.size; i += N) {
      const s = dec.decode(await read(blob, i, i + N + 64));
      if (marks.some(m => s.includes(m))) bad('Masih ada metadata tersisa, hasil dibatalkan');
    }
  }
  const ext = n => n.includes('.') ? n.split('.').pop().toLowerCase() : '';
  async function strip(file, name, see, keep = new Set()) {
    const h = await read(file, 0, 16), e = ext(name); let parts;
    if (![...PHOTO, ...VIDEO, ...MORE].includes(e)) bad('Format tidak didukung');
    if (VIDEO.includes(e)) parts = be(h, 0, 4) === 0x1A45DFA3 ? await mkv(file, see, keep) : /^(ftyp|moov|mdat|wide|free|skip)$/.test(tag(h, 4)) ? await mp4(file, see, keep) : bad('Format video tidak dikenali');
    else if (e === 'm4a') parts = tag(h, 4) === 'ftyp' ? await mp4(file, see, keep, true) : bad('Format audio tidak dikenali');
    else if (e === 'mp3') parts = await mp3(file, see);
    else if (e === 'wav') parts = tag(h, 0) === 'RIFF' && tag(h, 8) === 'WAVE' ? await wav(file, see) : bad('Format audio tidak dikenali');
    else if (e === 'flac') parts = await flac(file, see);
    else if (e === 'pdf') { if (file.size > 5e8) bad('PDF terlalu besar, batasnya 500 MB'); const b = new Uint8Array(await file.arrayBuffer()); parts = latin.decode(b.subarray(0, 1024)).includes('%PDF-') ? await pdf(b, see) : bad('Format PDF tidak dikenali'); }
    else {
      const b = new Uint8Array(await file.arrayBuffer());
      parts = b[0] === 0xFF && b[1] === 0xD8 ? jpeg(b, see, keep) : /^GIF8[79]a$/.test(latin.decode(b.subarray(0, 6))) ? gif(b, see) : starts(b, 0, '\x89PNG\r\n\x1a\n') ? png(b, see, keep)
        : tag(b, 0) === 'RIFF' && tag(b, 8) === 'WEBP' ? webp(b, see, keep) : tag(b, 4) === 'ftyp' ? heif(b, see, keep) : bad('Format foto tidak dikenali');
    }
    return parts;
  }
  // keep: any of 'lokasi', 'kamera', 'tanggal', 'pembuat'. Without it everything goes.
  async function clean(file, name, keep = []) {
    const out = new Blob(await strip(file, name, undefined, new Set(keep)), { type: file.type || 'application/octet-stream' });
    await verify(out); return out;
  }
  // { ai: traces of AI tools, data: other private data, rows: [name, value] } found in the metadata; nothing is changed.
  async function inspect(file, name) { const see = reader(); await strip(file, name, see); return see.result(); }
  const outName = (n, tail = '_bersih') => n.replace(/(\.[^.]*)?$/, m => tail + m), accept = [...PHOTO, 'gif', ...VIDEO, 'mp3','m4a','wav','flac','pdf'];
  return { clean, inspect, outName, isVideo: n => VIDEO.includes(ext(n)), known: n => accept.includes(ext(n)), accept: accept.map(x => '.' + x).join(',') };
})();
