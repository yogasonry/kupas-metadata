$ErrorActionPreference = 'Stop'; $bad = 0
function Cek($n, $ok) { "$(if ($ok) {'ok   '} else {'GAGAL'}) $n"; if (-not $ok) { $script:bad++ } }
$setup = Resolve-Path hasil/Kupas-Metadata-Windows.exe; $new = "$env:LOCALAPPDATA\Kupas Metadata\kupas-metadata.exe"
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\dedcbc16-44ee-58ab-889b-59e2f8384890'
# 1. install over version 2.3
Invoke-WebRequest https://github.com/yogasonry/kupas-metadata/releases/download/v2.3/Kupas-Metadata-Windows.exe -OutFile lama.exe
Start-Process ./lama.exe '/S' -Wait; Start-Sleep 5; $u = Get-ItemProperty $key -ErrorAction SilentlyContinue; "$($u.DisplayName) $($u.QuietUninstallString)"
$old = if ($u) { Split-Path ($u.QuietUninstallString -replace '^"([^"]+)".*', '$1') } else { 'tidak-ada' }; Cek '2.3 terpasang' (Test-Path "$old\Kupas Metadata.exe")
Start-Process $setup '/S' -Wait; Start-Sleep 10; Cek 'versi baru terpasang' (Test-Path $new); Cek '2.3 terhapus' ($u -and -not (Test-Path "$old\Kupas Metadata.exe") -and -not (Test-Path $key))
Get-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\* | Where-Object DisplayName -like '*Kupas*' | Format-Table DisplayName, DisplayVersion
"ukuran pemasang: {0:N1} MB, terpasang: {1:N1} MB" -f ((Get-Item $setup).Length/1MB), ((Get-ChildItem (Split-Path $new) -Recurse | Measure-Object Length -Sum).Sum/1MB)
# 2. the released app opens (it has no debugging port), then the same app as a test build is used: check, clean, save, window buttons
$p = Start-Process $new -PassThru; Start-Sleep 8; $p.Refresh(); Cek 'aplikasi rilis terbuka' ((-not $p.HasExited) -and $p.MainWindowTitle -eq 'Kupas Metadata')
Add-Type -AssemblyName System.Windows.Forms, System.Drawing; $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $i = New-Object Drawing.Bitmap $b.Width, $b.Height; [Drawing.Graphics]::FromImage($i).CopyFromScreen(0, 0, 0, 0, $i.Size); $i.Save("$pwd\hasil\layar-rilis.png")
[void]$p.CloseMainWindow(); Start-Sleep 3; Cek 'aplikasi rilis tertutup' $p.HasExited; if (-not $p.HasExited) { $p | Stop-Process }
$env:KUPAS_ARGUMEN = '--remote-debugging-port=9222 --disable-features=msWebOOUI,msPdfOOUI,msSmartScreenProtection'
$p = Start-Process (Resolve-Path uji/uji.exe) -PassThru; node uji/uji.mjs pakai; Cek 'pakai aplikasi' ($LASTEXITCODE -eq 0)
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
