// Metadata cleaner. Compressed picture and sound data is never re-encoded.
globalThis.MetaClean = (() => {
  const PHOTO = ['jpg','jpeg','png','webp','heic','heif','avif'], VIDEO = ['mp4','mov','m4v','mkv','webm'];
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
    ['Leonardo.Ai', /Leonardo\.Ai/i], ['Ideogram', /Ideogram ?AI|ideogram\.ai/i], ['Runway', /RunwayML|Runway AI/i], ['Kling', /Kling ?AI/i]];
  function reader() {
    const ai = new Set(), data = new Set(); let all = '', camera = '', other = false;
    const see = {
      note: x => data.add(x),
      text(b) { const t = latin.decode(b.subarray(0, 1 << 22)).replace(/\0/g, ''); if (/\S/.test(t)) { all += '\n' + t; other = true; } },
      camera(x) { x = x.replace(/[^ -~]/g, '').trim(); if (x && x.length < 40 && !x.includes('{') && !camera.includes(x)) camera = x.startsWith(camera) ? x : camera + ' ' + x; },
      key(k, b) { see.text(b); if (k === 'parameters') ai.add('Stable Diffusion'); if (k === 'Software') data.add('Software'); if ((k === 'prompt' || k === 'workflow') && !/"class_type"/.test(all)) ai.add('prompt AI'); },
      exif(t) {
        const le = t[0] === 0x49, n = (i, c) => { let v = 0; for (let k = 0; k < c; k++) v = v * 256 + (t[le ? i+c-1-k : i+k] || 0); return v; }, size = [0,1,1,2,4,8,1,1,2,4,8,4,8];
        const dir = (at, f) => { if (at && at + 2 <= t.length) for (let k = 0, c = Math.min(n(at, 2), 512); k < c; k++) { const e = at+2+k*12, len = n(e+4, 4) * (size[n(e+2, 2)] || 1), p = len > 4 ? n(e+8, 4) : e+8; f(n(e, 2), t.subarray(p, p+len), n(e+8, 4)); } };
        const str = b => latin.decode(b).replace(/\0/g, '').trim();
        const main = (id, v, at) => {
          if (id === 0x10F || id === 0x110) see.camera(str(v)); else if (id === 0x131) { if (str(v)) data.add('Software'); } else if ((id === 0x132 || id === 0x9003) && /[1-9]/.test(str(v))) data.add('Tanggal');
          else if (id === 0x8769) dir(at, (i, w) => { if (i !== 0x8769) main(i, w, 0); }); else if (id === 0x8825) dir(at, (i, w) => { if (i === 2 && w.some(x => x)) data.add('Lokasi GPS'); });
          if ([0x10E,0x10F,0x110,0x131,0x13B,0x8298,0x9286,0x9C9B,0x9C9C,0x9C9D,0x9C9E,0x9C9F].includes(id)) see.text(v);
        };
        dir(n(4, 4), main);
      },
      result() {
        for (const [k, p] of AI) if (p.test(all)) ai.add(k);
        if (/GPSLatitude|location\.ISO6709|\xA9xyz|loci|\bLOCATION/.test(all)) data.add('Lokasi GPS');
        if (/c2pa\.(claim|assertions|signature)|jumbc2pa|c2pa\.org/.test(all)) data.add('Catatan asal C2PA');
        const list = ['Lokasi GPS', ...(camera ? ['Kamera ' + camera.trim()] : []), 'Tanggal', 'Software', 'Catatan asal C2PA'].filter(x => data.has(x) || x.startsWith('Kamera '));
        list.push(...[...data].filter(x => !list.includes(x))); if (other && !list.length && !ai.size) list.push('Data lain');
        return { ai: [...ai], data: list };
      } };
    return see;
  }

  function jpeg(b, see) {
    const out = [b.subarray(0, 2)]; let i = 2, ori = 1, at = -1;
    while (i + 1 < b.length) {
      if (b[i] !== 0xFF) bad('Struktur JPEG rusak');
      const m = b[i+1];
      if (m === 0xFF) { i++; continue; }
      if (m === 0xD9) {
        if (see && b.length > i+2) see.text(b.subarray(i+2));
        out.push(Uint8Array.of(0xFF, 0xD9));
        if (ori !== 1) { const p = [...enc('Exif\0\0'), ...oriTiff(ori)]; out.splice(at, 0, Uint8Array.from([0xFF,0xE1,0,p.length+2,...p])); }
        return out;
      }
      const len = be(b, i+2, 2), end = i + 2 + len;
      if (len < 2 || end > b.length) bad('Struktur JPEG rusak');
      let keep = true;
      if (m === 0xE0) keep = starts(b, i+4, 'JFIF\0');
      else if (m === 0xE2) keep = starts(b, i+4, 'ICC_PROFILE\0');
      else if (m === 0xEE) keep = starts(b, i+4, 'Adobe');
      else if ((m >= 0xE1 && m <= 0xEF) || m === 0xFE) keep = false;
      if (m === 0xE1 && ori === 1 && starts(b, i+4, 'Exif\0\0')) ori = readOri(b.slice(i+10, end));
      if (at < 0 && m !== 0xE0) at = out.length;
      if (keep) out.push(b.subarray(i, end)); else if (see) starts(b, i+4, 'Exif\0\0') ? see.exif(b.slice(i+10, end)) : see.text(b.subarray(i+4, end));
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
  function png(b, see) {
    const out = [b.subarray(0, 8)]; let i = 8, ori = 1;
    while (i < b.length) {
      const len = be(b, i, 4), end = i + 12 + len, t = tag(b, i+4);
      if (end > b.length) bad('Struktur PNG rusak');
      if (t === 'eXIf') ori = readOri(b.slice(i+8, end-4));
      if (PNG_KEEP.has(t)) out.push(b.subarray(i, end));
      else if (see) { const d = b.subarray(i+8, end-4), z = d.indexOf(0); t === 'eXIf' ? see.exif(b.slice(i+8, end-4)) : t === 'tIME' ? see.note('Tanggal') : /^[tiz]TXt$/.test(t) && z > 0 ? see.key(latin.decode(d.subarray(0, z)), d) : see.text(b.subarray(i+4, end-4)); }
      if (t === 'IEND') {
        if (see && b.length > end) see.text(b.subarray(end));
        if (ori !== 1) { const c = [...enc('eXIf'), ...oriTiff(ori)]; out.splice(2, 0, Uint8Array.from([...b32(c.length-4), ...c, ...b32(crc(c))])); }
        return out;
      }
      i = end;
    }
    bad('PNG tidak lengkap');
  }

  function webp(b, see) {
    const le = v => b32(v).reverse(), out = []; let i = 12, x = null, ori = 1;
    while (i + 8 <= b.length) {
      const len = b[i+4] + b[i+5]*256 + b[i+6]*65536 + b[i+7]*16777216, end = i + 8 + len, t = tag(b, i);
      if (end > b.length) bad('Struktur WebP rusak');
      if (t === 'EXIF') ori = readOri(starts(b, i+8, 'Exif\0\0') ? b.slice(i+14, end) : b.slice(i+8, end));
      if (['VP8 ','VP8L','VP8X','ALPH','ANIM','ANMF','ICCP'].includes(t)) {
        const c = b.slice(i, end); if (t === 'VP8X') { x = c; c[8] &= ~0x0C; }
        out.push(c); if (len % 2) out.push(new Uint8Array(1));
      } else if (see) t === 'EXIF' ? see.exif(starts(b, i+8, 'Exif\0\0') ? b.slice(i+14, end) : b.slice(i+8, end)) : see.text(b.subarray(i, end));
      i = end + len % 2;
    }
    if (x && ori !== 1) { x[8] |= 8; const e = oriTiff(ori); out.push(Uint8Array.from([...enc('EXIF'), ...le(e.length), ...e])); }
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
  const scrub = (b, x, see) => { for (const y of boxes(b, x.body, x.end)) {     // moving AVIF/HEIC: dates and user data
    if (['udta','meta','uuid'].includes(y.type)) { see?.text(b.subarray(y.body, y.end)); free(b, y); } else if (['mvhd','tkhd','mdhd'].includes(y.type)) { if (see && y.type === 'mvhd' && dated(b, y)) see.note('Tanggal'); times(b, y); } else if (['trak','mdia'].includes(y.type)) scrub(b, y, see); } };

  function heif(src, see) {
    const b = src.slice(), top = boxes(src, 0, src.length), meta = top.find(x => x.type === 'meta');
    const no = () => bad('Varian HEIC/AVIF ini belum didukung');
    if (!meta) no();
    for (const x of top) if (!MEDIA.includes(x.type)) { see?.text(b.subarray(x.body, x.end)); free(b, x); } else if (x.type === 'moov') scrub(b, x, see);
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
        const isExif = target.get(id) === 'Exif', blank = [0,0,0,0,...oriTiff(1)];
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

  // Camera names in phone videos: QuickTime key list (iPhone) or ©mak / ©mod.
  function named(b, x, see) {
    const s = x.body + (x.type === 'meta' && be(b, x.body, 4) === 0 ? 4 : 0); let k; try { k = boxes(b, s, x.end); } catch { return; }
    const keys = k.find(y => y.type === 'keys'), ilst = k.find(y => y.type === 'ilst'), str = (a, e) => latin.decode(b.subarray(a, e));
    for (const y of k) if (y.type === '\xA9mak' || y.type === '\xA9mod') see.camera(str(y.body+4, y.end)); else if (y.type === 'meta') named(b, y, see);
    if (keys && ilst) { const names = boxes(b, keys.body+8, keys.end).map(y => str(y.body, y.end));
      for (const y of boxes(b, ilst.body, ilst.end)) if (/\.(make|model)$/.test(names[be(b, y.start+4, 4) - 1])) see.camera(str(y.body+16, y.end)); }
  }
  async function mp4(f, see) {
    const top = []; let i = 0;
    while (i + 8 <= f.size) {
      const h = await read(f, i, i+16); let n = be(h, 0, 4), k = 8;
      if (n === 1) { n = be(h, 8, 8); k = 16; } else if (n === 0) n = f.size - i;
      if (n < k || i + n > f.size) bad('Struktur video rusak atau tidak lengkap');
      top.push({ type: tag(h, 4), start: i, body: i+k, end: i+n }); i += n;
    }
    const mv = top.find(x => x.type === 'moov'); if (!mv) bad('Video tidak punya indeks (moov)');
    const patches = [];
    for (const x of top) if (x.type === 'meta' || !MEDIA.includes(x.type)) {
      if (see) see.text(await read(f, x.body, Math.min(x.end, x.body + (1 << 22))));
      patches.push({ s: x.start+4, bytes: enc('free') }); if (x.end > x.body) patches.push({ s: x.body, e: x.end });
    }
    const b = await read(f, mv.start, mv.end), h = mv.body - mv.start, kids = boxes(b, h, b.length);
    const JUNK = ['udta','meta','uuid','free','skip'];
    if (kids.some(x => x.type === 'cmov')) bad('Video dengan indeks terkompresi belum didukung');
    const drop = x => { if (see) { see.text(b.subarray(x.body, x.end)); try { named(b, x, see); } catch {} } free(b, x); };
    const fragmented = kids.some(x => x.type === 'mvex'), wipe = []; let vids = 0;
    for (const x of kids) {
      if (JUNK.includes(x.type)) drop(x);
      else if (x.type === 'mvhd') { if (see && dated(b, x)) see.note('Tanggal'); times(b, x); }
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
        if (kind === 'vide') vids++;
        for (const y of tk) { if (JUNK.includes(y.type)) drop(y); else if (y.type === 'tref') free(b, y); if (y.type === 'tkhd') times(b, y); }
        for (const y of md) { if (JUNK.includes(y.type)) drop(y); if (y.type === 'mdhd') times(b, y); }
        for (const y of [hd, ...mi.filter(z => z.type === 'hdlr')]) b.fill(0, y.body+24, y.end);
        const sd = get('stsd');
        if (kind === 'vide' && sd) for (const e of boxes(b, sd.body+8, sd.end)) if (e.end >= e.start+82) b.fill(0, e.start+50, e.start+82);
      }
    }
    if (!vids) bad('Tidak ada gambar video di file ini');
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
  async function mkv(f, see) {
    const at = async i => { const h = await read(f, i, i+16), x = el(h, 0); return { id: x.id, start: i, body: i+x.body, end: i+x.end, unknown: x.unknown }; };
    const head = await at(0), seg = await at(head.end); if (seg.id !== 0x18538067) bad('Struktur MKV/WebM rusak');
    const end = seg.unknown ? f.size : Math.min(seg.end, f.size), P = []; let i = seg.body;
    while (i + 2 <= end) {
      const x = await at(i);
      if (x.unknown) { if (x.id !== CLUSTER) bad('Struktur MKV/WebM rusak'); i = x.body; continue; }   // live recordings
      if (x.end > end) { if (x.id === CLUSTER || [0xA3,0xA0].includes(x.id)) break; bad('Struktur MKV/WebM rusak'); }
      if ([TAGS, CHAP, ATT, CRC, VOID].includes(x.id)) {
        if (see && x.id !== CRC && x.id !== VOID) { if (x.id === CHAP) see.note('Bab'); see.text(await read(f, x.body, Math.min(x.end, x.body + (1 << 22)))); }
        const h = voidHead(x.end - x.start); P.push({ s: x.start, bytes: h });
        if (x.end > x.start + h.length) P.push({ s: x.start+h.length, e: x.end });
      } else if ([INFO, TRACKS, SEEK].includes(x.id)) {
        const b = await read(f, x.start, x.end);
        for (const y of els(b, x.body - x.start, b.length)) {
          if (y.id === CRC || y.id === VOID) toVoid(b, y);
          else if (x.id === INFO) {
            if (see && y.id === 0x4461) see.note('Tanggal'); else if (see && [0x7BA9, 0x7384, 0x4D80, 0x5741].includes(y.id)) see.text(b.subarray(y.body, y.end));
            if ([0x7BA9, 0x4461, 0x7384].includes(y.id)) toVoid(b, y);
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

  async function verify(blob) {
    const marks = ['c2pa.claim', 'c2pa.assertions', 'c2pa.signature', 'http://ns.adobe.com/xap/1.0/\0'], dec = new TextDecoder('latin1'), N = 1 << 24;
    for (let i = 0; i < blob.size; i += N) {
      const s = dec.decode(await read(blob, i, i + N + 64));
      if (marks.some(m => s.includes(m))) bad('Masih ada metadata tersisa, hasil dibatalkan');
    }
  }
  const ext = n => n.includes('.') ? n.split('.').pop().toLowerCase() : '';
  async function strip(file, name, see) {
    const h = await read(file, 0, 16), e = ext(name); let parts;
    if (![...PHOTO, ...VIDEO].includes(e)) bad('Format tidak didukung');
    if (VIDEO.includes(e)) parts = be(h, 0, 4) === 0x1A45DFA3 ? await mkv(file, see) : /^(ftyp|moov|mdat|wide|free|skip)$/.test(tag(h, 4)) ? await mp4(file, see) : bad('Format video tidak dikenali');
    else {
      const b = new Uint8Array(await file.arrayBuffer());
      parts = b[0] === 0xFF && b[1] === 0xD8 ? jpeg(b, see) : starts(b, 0, '\x89PNG\r\n\x1a\n') ? png(b, see)
        : tag(b, 0) === 'RIFF' && tag(b, 8) === 'WEBP' ? webp(b, see) : tag(b, 4) === 'ftyp' ? heif(b, see) : bad('Format foto tidak dikenali');
    }
    return parts;
  }
  async function clean(file, name) {
    const out = new Blob(await strip(file, name), { type: file.type || 'application/octet-stream' });
    await verify(out); return out;
  }
  // { ai: traces of AI tools, data: other private data } found in the metadata; nothing is changed.
  async function inspect(file, name) { const see = reader(); await strip(file, name, see); return see.result(); }
  const outName = n => n.replace(/(\.[^.]*)?$/, m => '_bersih' + m);
  return { clean, inspect, outName, isVideo: n => VIDEO.includes(ext(n)), accept: [...PHOTO, ...VIDEO].map(x => '.' + x).join(',') };
})();
