# Kupas Metadata

Menghapus lokasi GPS, prompt AI, C2PA, dan data kamera dari foto, video, audio, GIF, dan PDF tanpa kompresi ulang. Sebelum dihapus, aplikasi menampilkan dulu jejak AI dan data pribadi yang ada di metadata. Gratis untuk Mac, Windows, dan browser. Semua file diproses di perangkatmu, tidak di-upload.

**Pakai atau unduh:** https://kupasmeta.pages.dev

<picture><source srcset="aplikasi-gelap.png" media="(prefers-color-scheme: dark)"><img src="aplikasi-terang.png" width="640" alt="Tampilan aplikasi: area seret file dan daftar file yang sudah bersih"></picture>

Aplikasi Mac dan Windows mengecek versi baru ke GitHub saat dibuka dan setiap enam jam selama terbuka, lalu memperbarui diri setelah kamu klik "Perbarui".

Yang bisa dilakukan:

- Lihat isi metadatanya: prompt AI, lokasi, kamera, tanggal, dan lainnya
- Biarkan lokasi, kamera, tanggal, atau nama pembuat di foto dan video, sisanya dihapus
- Klik kanan file di Finder atau File Explorer, lalu pilih "Bersihkan dengan Kupas Metadata"
- Folder otomatis: file baru di folder pilihanmu langsung dibersihkan selama aplikasi terbuka
- Di Android, kirim foto ke versi browser yang sudah dipasang lewat tombol Bagikan
- Bahasa Indonesia dan Inggris

Format: JPG, PNG, WebP, HEIC, AVIF, GIF, MP4, MOV, M4V, MKV, WebM, MP3, M4A, WAV, FLAC, PDF. PDF yang terkunci kata sandi atau bertanda tangan digital tidak diubah. Watermark tak terlihat seperti SynthID tidak bisa dibaca atau dihapus, jadi "tidak ada jejak AI" bukan bukti bahwa file bukan buatan AI. Teks subtitle dan bab di dalam MP4/MOV ikut dihapus, karena drone menyimpan lokasi GPS di sana.

## Isi repo

- `index.html`, `app.html`: halaman unduhan dan versi browser (Cloudflare Pages)
- `kode/web`: mesin pembersih untuk semua versi, dan daftar kata bahasa Inggris
- `kode/mac`: aplikasi Mac (`bash build.sh`)
- `kode/windows`: aplikasi Windows dengan Tauri (`npx @tauri-apps/cli@2 build`). Dibuat dan diuji di Windows lewat `.github/workflows/windows.yml`

Font Bevan, Barlow, dan Noto Sans Balinese memakai SIL Open Font License 1.1, teksnya ada di `kode/windows/lisensi-font`.

Dibuat oleh [@yogasonry](https://www.instagram.com/yogasonry), 2026.
