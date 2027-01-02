# A copy that already runs 27.2.1 (how people have it) takes the quick update: it arrives while Scribe is open, and the next start has it.
$ErrorActionPreference = 'Stop'
$dir = Join-Path $env:LOCALAPPDATA 'Programs\Scribe'; $ud = Join-Path $env:APPDATA 'Meet Scribe'; $data = Join-Path $env:APPDATA 'Scribe'; $exe = "$dir\Meet Scribe.exe"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Shot($n) { $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $i = New-Object Drawing.Bitmap $b.Width, $b.Height; $g = [Drawing.Graphics]::FromImage($i); try { $g.CopyFromScreen(0, 0, 0, 0, $i.Size); $i.Save("$PWD\shots\$n.png") } catch { "no picture: $_" } }
function CloseApp { Get-Process 'Meet Scribe', 'Scribe Engine' -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 4 }
function Running { (Get-Content "$ud\last-version.json" -Raw | ConvertFrom-Json).running }
$want = (Get-Content win-update-test/hot1654/27.2.1-preview.1.hot-manifest.json -Raw | ConvertFrom-Json).version; "want $want"
$env:SCRIBE_HOT_UPDATE_LOCAL = '1'; $env:SCRIBE_HOT_UPDATE_URL = 'http://127.0.0.1:1/'
$p = Start-Process (Get-Item new\*.exe).FullName -ArgumentList "/S /currentuser /D=$dir" -PassThru -Wait; if ($p.ExitCode) { throw 'setup failed' }
Start-Process $exe; Start-Sleep 35; "first: $(Running)"; if ((Running) -ne '27.2.1-preview.1') { throw 'FAILED: not plain 27.2.1' }; Shot '1-plain'; CloseApp
Start-Process python -ArgumentList '-m http.server 47890 --bind 127.0.0.1 --directory win-update-test/hot1654' -WindowStyle Hidden -RedirectStandardError "$PWD\shots\feed.log"; Start-Sleep 3
Remove-Item Env:SCRIBE_HOT_UPDATE_URL, Env:SCRIBE_HOT_UPDATE_LOCAL   # the public feed, as people have it
Start-Process $exe; $ok = $false; foreach ($i in 1..40) { Start-Sleep 3; if (Get-ChildItem "$ud\hot-updates" -Recurse -Filter '*ui.hot.gz' -ErrorAction SilentlyContinue | Where-Object FullName -like "*$want*") { $ok = $true; "arrived after $($i * 3) s"; break } }
if (-not $ok) { Shot '2-none'; throw 'FAILED: the quick update did not arrive' }
Start-Sleep 6; CloseApp
Start-Process $exe; foreach ($n in 1..12) { Start-Sleep -Milliseconds 700; Shot ('3-start-{0:00}' -f $n) }
Start-Sleep 20; Shot '4-open'; "now: $(Running)"; if ((Running) -ne $want) { throw "FAILED: runs $(Running)" }
if (-not (Get-Process 'Meet Scribe' -ErrorAction SilentlyContinue | Where-Object MainWindowHandle -ne 0)) { throw 'FAILED: no window' }
$bad = Get-ChildItem $ud, $data -Recurse -Filter broken.json -ErrorAction SilentlyContinue; if ($bad) { Get-Content $bad; throw 'FAILED: dropped as broken' }
Get-ChildItem $ud, $data -Recurse -Filter *.log -ErrorAction SilentlyContinue | Select-String 'pageerror|Uncaught|render-process-gone' | Select-Object -First 10
CloseApp; 'PASS: a 27.2.1 copy took the quick update'
