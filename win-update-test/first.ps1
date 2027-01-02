# The first start of 27.2.1 fetches its quick update and opens once more with it. The update here is a test one, served
# on this machine: it changes Scribe's icon, the updater and the speech engine's code.
$ErrorActionPreference = 'Stop'
$dir = Join-Path $env:LOCALAPPDATA 'Programs\Scribe'; $ud = Join-Path $env:APPDATA 'Meet Scribe'; $data = Join-Path $env:APPDATA 'Scribe'; $exe = "$dir\Meet Scribe.exe"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Shot($n) { $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $i = New-Object Drawing.Bitmap $b.Width, $b.Height; $g = [Drawing.Graphics]::FromImage($i); try { $g.CopyFromScreen(0, 0, 0, 0, $i.Size); $i.Save("$PWD\shots\$n.png") } catch { "no picture: $_" } }
function CloseApp { Get-Process 'Meet Scribe', 'Scribe Engine' -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 4 }
function Running { (Get-Content "$ud\last-version.json" -Raw | ConvertFrom-Json).running }
function Icons { $sh = New-Object -ComObject WScript.Shell
  Get-ChildItem ([Environment]::GetFolderPath('Desktop')), ([Environment]::GetFolderPath('Programs')) -Recurse -Filter *.lnk | ForEach-Object { $l = $sh.CreateShortcut($_.FullName); if ($l.TargetPath -eq $exe) { [pscustomobject]@{ Link = $_.Name; Icon = $l.IconLocation; File = ($l.IconLocation -replace ',-?\d+$', '') } } } }
$m = Get-Content win-update-test/hot/27.2.1-preview.1.hot-manifest.json -Raw | ConvertFrom-Json; $want = $m.version
$log = "$PWD\shots\feed.log"
Start-Process python -ArgumentList '-m http.server 47890 --bind 127.0.0.1 --directory win-update-test/hot' -WindowStyle Hidden -RedirectStandardError $log; Start-Sleep 3
$p = Start-Process (Get-Item old\*.exe).FullName -ArgumentList "/S /currentuser /D=$dir" -PassThru -Wait; if ($p.ExitCode) { throw 'old setup failed' }
Start-Process $exe; Start-Sleep 30; "old runs: $(Running)"; CloseApp; 'icons before:'; Icons | Format-Table Link, Icon | Out-String -Width 220
$env:SCRIBE_HOT_UPDATE_URL = 'http://127.0.0.1:47890/'; $env:SCRIBE_HOT_UPDATE_LOCAL = '1'
$tmp = New-Item -ItemType Directory (Join-Path $env:TEMP 'scribe-update-first'); Copy-Item "$dir\resources\engine\setup\ScribeSetup.exe" $tmp
$t0 = Get-Date
$w = Start-Process "$tmp\ScribeSetup.exe" -WorkingDirectory $tmp -PassThru -ArgumentList @('--update', '--payload', "`"$((Get-Item new\*.exe).FullName)`"", '--lang', 'en', '--dir', "`"$dir`"")
$open = $null
foreach ($i in 1..90) { Start-Sleep 2; if ((Running) -like '27.2.1*' -and (Get-Process 'Meet Scribe' -ErrorAction SilentlyContinue | Where-Object MainWindowHandle -ne 0)) { $open = [int]((Get-Date) - $t0).TotalSeconds; break } }
if ($null -eq $open) { Shot '1-not-open'; throw 'FAILED: 27.2.1 did not open' }
"open $open s after Restart, runs $(Running)"; if ((Running) -ne $want) { throw "FAILED: its first start runs $(Running), not $want" }
Start-Sleep 20; Shot '1-open'
if (-not (Get-Process 'Meet Scribe' -ErrorAction SilentlyContinue)) { throw 'FAILED: Scribe did not stay open' }
if (-not $w.HasExited) { $w.WaitForExit(60000) | Out-Null }; if (-not $w.HasExited) { Shot '1-window-stuck'; throw 'FAILED: the update window is still on screen' }; 'the update window closed by itself'
$i = @(Icons); 'icons after:'; $i | Format-Table Link, Icon | Out-String -Width 220
if (-not $i.Count -or ($i | Where-Object { $_.File -notlike "$ud\icons\*" -or -not (Test-Path $_.File) })) { throw 'FAILED: a shortcut does not show the new icon' }
# the engine's own Python takes the speech engine from the update, as main hands it over
$py = Get-Item "$dir\resources\python\Scribe Engine.exe"; $gz = Get-ChildItem "$ud\hot-updates" -Recurse -Filter '*py.hot.gz' | Where-Object FullName -like "*$want*" | Select-Object -First 1
"engine update: $($gz.FullName)"
$env:SCRIBE_HOT_PYTHON = $gz.FullName; $env:SCRIBE_HOT_PYTHON_SHA256 = ($m.files | Where-Object name -eq 'py.hot.gz').sha256
Push-Location "$dir\resources\engine"
Set-Content "$env:TEMP\ask.py" "import sys, os; sys.path.insert(0, os.getcwd())`nfrom scribe_core import stt_engine, stt_runtime`nopen(sys.argv[1], 'w').write(str(getattr(stt_engine, 'QUICK_TEST', False)))"
$q = Start-Process $py.FullName -ArgumentList "`"$env:TEMP\ask.py`" `"$env:TEMP\ask.txt`"" -Wait -PassThru -WindowStyle Hidden; Pop-Location
$said = Get-Content "$env:TEMP\ask.txt" -ErrorAction SilentlyContinue; "speech engine from the update: $said (exit $($q.ExitCode))"; if ($said -ne 'True') { throw 'FAILED: the speech engine is the installed one' }
Remove-Item Env:SCRIBE_HOT_PYTHON, Env:SCRIBE_HOT_PYTHON_SHA256
# the next starts are ordinary: one process tree, no second fetch-and-reopen
CloseApp; $n = (Get-Content $log | Select-String 'hot-manifest').Count; Start-Process $exe; Start-Sleep 30; Shot '2-again'; "again: $(Running)"; if ((Running) -ne $want) { throw "FAILED: later runs $(Running)" }
$bad = Get-ChildItem $ud, $data -Recurse -Filter broken.json -ErrorAction SilentlyContinue; if ($bad) { Get-Content $bad; throw 'FAILED: the quick update was dropped as broken' }
CloseApp
# without it (an organization takes it away, or the next full version): the program's own icon again
Remove-Item "$ud\hot-updates\active.json"; $env:SCRIBE_HOT_UPDATE_URL = 'http://127.0.0.1:1/'; Start-Process $exe; Start-Sleep 30; "without it: $(Running)"; if ((Running) -ne '27.2.1-preview.1') { throw "FAILED: runs $(Running)" }
$i = @(Icons); $i | Format-Table Link, Icon | Out-String -Width 220; if ($i | Where-Object { $_.File -like "$ud\icons\*" }) { throw 'FAILED: a shortcut still shows the icon of an update that is gone' }
CloseApp; "PASS: first start with its quick update, from $env:OLD"
