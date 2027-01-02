param([string]$Kind)
$ErrorActionPreference = 'Stop'
$data = Join-Path $env:APPDATA 'Scribe'; $ud = Join-Path $env:APPDATA 'Meet Scribe'; $app = Join-Path $env:LOCALAPPDATA 'Programs\Scribe\Meet Scribe.exe'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Shot($n) { $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $i = New-Object Drawing.Bitmap $b.Width, $b.Height; $g = [Drawing.Graphics]::FromImage($i); try { $g.CopyFromScreen(0, 0, 0, 0, $i.Size); $i.Save("$PWD\shots\$n.png") } catch { "no picture: $_" } }
# the same command line as our setup window (installer-ui/Setup.cs): /D= last and unquoted
$dir = Split-Path $app
function Setup($file, $first) {
  $p = Start-Process $file -ArgumentList "$first/S /currentuser /D=$dir" -PassThru -Wait
  "setup $(Split-Path -Leaf $file) exit $($p.ExitCode)"
  if ($p.ExitCode -ne 0) { throw "$file exited $($p.ExitCode)" }
  if (-not (Test-Path $app)) { Get-ChildItem (Split-Path $dir) -ErrorAction SilentlyContinue | Out-String; throw "$file installed nothing in $dir" }
}
# 27.2 runs as Scribe.exe; Meet Scribe.exe stays and opens it
function Running { @(Get-Process 'Scribe', 'Meet Scribe' -ErrorAction SilentlyContinue) }
function CloseApp { Get-Process 'Scribe', 'Meet Scribe', 'Scribe Engine' -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 4 }
function Logs($n) { New-Item -ItemType Directory -Force "shots\$n" | Out-Null; Get-ChildItem "$data\logs", $ud -Filter *.log -Recurse -ErrorAction SilentlyContinue | Copy-Item -Destination "shots\$n" -ErrorAction SilentlyContinue; Copy-Item "$data\logs\migration-v4.json" "shots\$n" -ErrorAction SilentlyContinue }
if ($Kind -eq 'update') {
  python win-update-test\old_library.py make $data
  Setup (Get-Item old\*.exe).FullName ''
  "installed: $((Get-Item $app).VersionInfo.ProductVersion)"
  Start-Process $app; Start-Sleep 40; Shot '1-old'
  if (-not (Running)) { throw 'the old Scribe did not stay open' }
  Get-Content "$ud\last-version.json" -ErrorAction SilentlyContinue
  CloseApp; Logs 'old'
  Setup (Get-Item new\*.exe).FullName '--updated '   # as electron-updater runs it
} else { Setup (Get-Item new\*.exe).FullName '' }
CloseApp
$before = Get-Date
Start-Process $app
foreach ($i in 1..30) { Start-Sleep 3; if ($Kind -eq 'clean' -and $i -ge 12) { break }; if ($Kind -eq 'update' -and (Test-Path "$data\logs\migration-v4.json")) { Start-Sleep 12; break } }
Shot '2-new'
$alive = (Running).Count; Running | Group-Object Name | ForEach-Object { "  $($_.Count) x $($_.Name)" }
"processes: $alive"; $v = (Get-Content "$ud\last-version.json" -Raw | ConvertFrom-Json).version; "version that ran: $v"
Get-Content "$data\logs\migration-v4.json" -ErrorAction SilentlyContinue
Logs 'new'
if (-not $alive) { throw 'the new Scribe did not stay open' }
if ("v$v" -ne $env:NEW) { throw "expected $env:NEW, ran $v" }
if ($Kind -eq 'update') {
  python win-update-test\old_library.py check $data; if ($LASTEXITCODE) { throw 'calls are missing after the update' }
  # opened a second time: nothing is moved again and nothing is lost
  CloseApp; Start-Process $app; Start-Sleep 25; Shot '3-again'
  python win-update-test\old_library.py check $data; if ($LASTEXITCODE) { throw 'calls are missing after opening it again' }
}
$yml = Get-Content (Join-Path (Split-Path $app) 'resources\app-update.yml') -Raw; if ($yml -notmatch 'provider: github') { throw 'the installed app does not look for updates on GitHub' }
CloseApp; "PASS: $Kind"
