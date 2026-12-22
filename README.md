# Bersihkan Metadata

Menghapus GPS, prompt, C2PA, dan metadata lain dari foto dan video tanpa kompresi ulang. Dibuat oleh [@yogasonry](https://www.instagram.com/yogasonry).

**Unduh:** lihat [Releases](https://github.com/yogasonry/bersihkan-metadata/releases/latest).

- `index.html`, `app.html`: halaman unduhan dan versi browser (Cloudflare Pages)
- `kode/web`: mesin pembersih versi browser dan Windows
- `kode/mac`: aplikasi Mac (`bash build.sh`)
- `kode/windows`: pembungkus Electron (salin `app.html` menjadi `index.html`, lalu `npm ci && npm run win`)

Watermark tak terlihat seperti SynthID tidak dihapus.
