# A quick update as people get it: an old public Scribe goes to 27.2 through its own update window, 27.2 finds the quick
# update by itself a moment after it opens, and the next start runs it. The feed is the packed files, served here.
$ErrorActionPreference = 'Stop'
$dir = Join-Path $env:LOCALAPPDATA 'Programs\Scribe'; $ud = Join-Path $env:APPDATA 'Meet Scribe'; $data = Join-Path $env:APPDATA 'Scribe'; $exe = "$dir\Meet Scribe.exe"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Shot($n) { $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $i = New-Object Drawing.Bitmap $b.Width, $b.Height; $g = [Drawing.Graphics]::FromImage($i); try { $g.CopyFromScreen(0, 0, 0, 0, $i.Size); $i.Save("$PWD\shots\$n.png") } catch { "no picture: $_" } }
function CloseApp { Get-Process 'Meet Scribe', 'Scribe Engine' -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 4 }
function Logs { Get-ChildItem "$data\logs\debug.log", "$ud\*.log", "$ud\logs\debug.log" -ErrorAction SilentlyContinue | ForEach-Object { Get-Content $_ } }
"the public feed"
$p = Start-Process (Get-Item old\*.exe).FullName -ArgumentList "/S /currentuser /D=$dir" -PassThru -Wait; if ($p.ExitCode) { throw 'old setup failed' }
Start-Process $exe; Start-Sleep 30; "1 running: $((Get-Content "$ud\last-version.json" -Raw))"; CloseApp
$tmp = New-Item -ItemType Directory (Join-Path $env:TEMP 'scribe-update-quick'); Copy-Item "$dir\resources\engine\setup\ScribeSetup.exe" $tmp
Start-Process "$tmp\ScribeSetup.exe" -WorkingDirectory $tmp -ArgumentList @('--update', '--payload', "`"$((Get-Item new\*.exe).FullName)`"", '--lang', 'en', '--dir', "`"$dir`"")
$got = $false
foreach ($i in 1..60) { Start-Sleep 3; if (Logs | Select-String -SimpleMatch 'staged 27.2.0-preview.1.1') { $got = $true; break } }
Shot '2-found'; "2 running: $((Get-Content "$ud\last-version.json" -Raw))"
Logs | Select-String 'Hot|quick' | Select-Object -Last 12 | ForEach-Object { $_.Line.Substring(0, [Math]::Min(240, $_.Line.Length)) }
if (-not $got) { throw 'FAILED: 27.2 did not find the quick update' }
CloseApp; Start-Process $exe; Start-Sleep 35; Shot '3-after'
$run = (Get-Content "$ud\last-version.json" -Raw | ConvertFrom-Json).running; "3 running: $run"
Logs | Select-String 'Hot|quick|NAV_TIMING|SPACE_IDLE|exception' | Select-Object -Last 12 | ForEach-Object { $_.Line.Substring(0, [Math]::Min(240, $_.Line.Length)) }
if ($run -ne '27.2.0-preview.1.1') { throw "FAILED: runs $run" }
if (-not (Get-Process 'Meet Scribe' -ErrorAction SilentlyContinue)) { throw 'FAILED: Scribe did not stay open' }
$bad = Get-ChildItem $ud, $data -Recurse -Filter broken.json -ErrorAction SilentlyContinue; if ($bad) { Get-Content $bad; throw 'FAILED: the quick update was dropped as broken' }
# a third start still runs it
CloseApp; Start-Process $exe; Start-Sleep 25; $run = (Get-Content "$ud\last-version.json" -Raw | ConvertFrom-Json).running; if ($run -ne '27.2.0-preview.1.1') { throw "FAILED: later runs $run" }
CloseApp
# the next quick update, over the one before it: dated, from the files packed here
$next = (Get-Content win-update-test/hot/27.2.0-preview.1.hot-manifest.json -Raw | ConvertFrom-Json).version; "next: $next"
Start-Process python -ArgumentList '-m http.server 47890 --bind 127.0.0.1 --directory win-update-test/hot' -WindowStyle Hidden; Start-Sleep 3
$env:SCRIBE_HOT_UPDATE_URL = 'http://127.0.0.1:47890/'; $env:SCRIBE_HOT_UPDATE_LOCAL = '1'
Start-Process $exe; $got = $false
foreach ($i in 1..40) { Start-Sleep 3; if (Logs | Select-String -SimpleMatch "staged $next") { $got = $true; break } }
Shot '4-next-found'; if (-not $got) { throw "FAILED: $next was not found over 27.2.0-preview.1.1" }
CloseApp; Start-Process $exe; foreach ($i in 1..9) { Start-Sleep 4; Shot "5-next-$i" }
$run = (Get-Content "$ud\last-version.json" -Raw | ConvertFrom-Json).running; "4 running: $run"; if ($run -ne $next) { throw "FAILED: runs $run" }
if (-not (Get-Process 'Meet Scribe' -ErrorAction SilentlyContinue)) { throw 'FAILED: Scribe did not stay open' }
$bad = Get-ChildItem $ud, $data -Recurse -Filter broken.json -ErrorAction SilentlyContinue; if ($bad) { Get-Content $bad; throw 'FAILED: dropped as broken' }
Logs | Select-String 'exception|Uncaught' | Select-Object -Last 8 | ForEach-Object { $_.Line.Substring(0, [Math]::Min(240, $_.Line.Length)) }
CloseApp; "PASS: quick update from $env:OLD"
