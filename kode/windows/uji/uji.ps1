$ErrorActionPreference = 'Stop'; $bad = 0
function Cek($n, $ok) { "$(if ($ok) {'ok   '} else {'GAGAL'}) $n"; if (-not $ok) { $script:bad++ } }
$setup = Resolve-Path hasil/Kupas-Metadata-Windows.exe; $new = "$env:LOCALAPPDATA\Kupas Metadata\kupas-metadata.exe"; $old = "$env:LOCALAPPDATA\Programs\kupas-metadata"
# 1. install over version 2.3
Invoke-WebRequest https://github.com/yogasonry/kupas-metadata/releases/download/v2.3/Kupas-Metadata-Windows.exe -OutFile lama.exe
Start-Process ./lama.exe '/S' -Wait; Start-Sleep 5; Cek '2.3 terpasang' (Test-Path "$old\*.exe")
Start-Process $setup '/S' -Wait; Start-Sleep 10; Cek 'versi baru terpasang' (Test-Path $new); Cek '2.3 terhapus' (-not (Test-Path "$old\*.exe"))
Get-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\* | Where-Object DisplayName -like '*Kupas*' | Format-Table DisplayName, DisplayVersion
"ukuran pemasang: {0:N1} MB, terpasang: {1:N1} MB" -f ((Get-Item $setup).Length/1MB), ((Get-ChildItem (Split-Path $new) -Recurse | Measure-Object Length -Sum).Sum/1MB)
# 2. the installed app: check, clean, save, window buttons
$env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = '--remote-debugging-port=9222'
$p = Start-Process $new -PassThru; node uji/uji.mjs pakai; Cek 'pakai aplikasi' ($LASTEXITCODE -eq 0)
Start-Sleep 2; Cek 'tombol tutup' $p.HasExited; if (-not $p.HasExited) { $p | Stop-Process }
# 3. self-update from a local release (the test copy sits where the real app is installed)
$server = Start-Process node 'uji/server.mjs' -PassThru -NoNewWindow; Start-Sleep 2
foreach ($m in 'buruk', 'baik') {
  Copy-Item uji/uji.exe $new -Force; $env:KUPAS_UJI = "http://127.0.0.1:8795/$m/latest"; $h = (Get-FileHash $new).Hash
  $p = Start-Process $new -PassThru; node uji/uji.mjs $m; Cek "pembaruan $m" ($LASTEXITCODE -eq 0); Start-Sleep 20
  $changed = (Get-FileHash $new).Hash -ne $h; $run = Get-Process kupas-metadata -ErrorAction SilentlyContinue
  Cek "$m berkas $(if ($changed) {'berganti'} else {'tetap'}), aplikasi jalan" (($changed -eq ($m -eq 'baik')) -and $run)
  if ($m -eq 'baik') { Cek 'dibuka ulang' ($run.Id -ne $p.Id) }
  Get-Process kupas-metadata -ErrorAction SilentlyContinue | Stop-Process; Start-Sleep 2
}
$server | Stop-Process; "masalah: $bad"; exit $bad
