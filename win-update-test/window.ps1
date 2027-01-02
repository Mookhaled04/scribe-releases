# The update as people get it: the old, public Scribe's own update window (resources\engine\setup\ScribeSetup.exe,
# started as src/update_window.js starts it) puts the new version in and has to open it. Then every Scribe
# shortcut has to lead to a file that exists, and has to open Scribe.
param([ValidateSet('installer', 'swap')][string]$Way)
$ErrorActionPreference = 'Stop'
$dir = Join-Path $env:LOCALAPPDATA 'Programs\Scribe'; $ud = Join-Path $env:APPDATA 'Meet Scribe'; $want = $env:NEW.TrimStart('v')
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Shot($n) { $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $i = New-Object Drawing.Bitmap $b.Width, $b.Height; $g = [Drawing.Graphics]::FromImage($i); try { $g.CopyFromScreen(0, 0, 0, 0, $i.Size); $i.Save("$PWD\shots\$n.png") } catch { "no picture: $_" } }
function Install($file, $to) { $p = Start-Process $file -ArgumentList "/S /currentuser /D=$to" -PassThru -Wait; if ($p.ExitCode) { throw "$file exited $($p.ExitCode)" } }
function Running { @(Get-Process 'Meet Scribe', 'Scribe' -ErrorAction SilentlyContinue) }
function CloseApp { Get-Process 'Meet Scribe', 'Scribe', 'Scribe Engine' -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 4 }
function Shortcuts {
  $sh = New-Object -ComObject WScript.Shell
  Get-ChildItem ([Environment]::GetFolderPath('Desktop')), ([Environment]::GetFolderPath('Programs')) -Recurse -Filter *.lnk | ForEach-Object {
    $t = $sh.CreateShortcut($_.FullName).TargetPath; if ($t -like "$dir*") { [pscustomobject]@{ Link = $_.FullName; Target = $t; Ok = Test-Path $t } } }
}
$new = (Get-Item new\*.exe).FullName
if ($Way -eq 'swap') { Install $new $dir; Copy-Item $dir "$env:RUNNER_TEMP\next" -Recurse; CloseApp; $u = Get-Item "$dir\Uninstall*.exe"; Start-Process $u.FullName -ArgumentList "/S _?=$dir" -Wait; Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
Install (Get-Item old\*.exe).FullName $dir
"old: $((Get-Item "$dir\Meet Scribe.exe").VersionInfo.FileVersion)"; 'shortcuts before:'; Shortcuts | Format-Table -Auto | Out-String -Width 220
Start-Process "$dir\Meet Scribe.exe"; Start-Sleep 30; if (-not (Running)) { throw 'the old Scribe did not open' }
CloseApp
$tmp = New-Item -ItemType Directory (Join-Path $env:TEMP "scribe-update-$Way"); Copy-Item "$dir\resources\engine\setup\ScribeSetup.exe" $tmp
$a = @('--update', '--payload', "`"$new`"", '--lang', 'en', '--dir', "`"$dir`"")
if ($Way -eq 'swap') { Copy-Item "$env:RUNNER_TEMP\next" "$dir.next" -Recurse; $a += @('--swap-from', "`"$dir.next`"") }
$t0 = Get-Date; $w = Start-Process "$tmp\ScribeSetup.exe" -ArgumentList $a -WorkingDirectory $tmp -PassThru
$open = $null
foreach ($i in 1..90) { Start-Sleep 2; if ($i % 10 -eq 0) { Shot "$Way-$($i * 2)s" }
  $r = Running; if ($r.Count -and ($r | Where-Object MainWindowHandle -ne 0)) { $open = [int]((Get-Date) - $t0).TotalSeconds; break } }
if ($null -eq $open) { Shot "$Way-not-open"; throw 'FAILED: the update window did not open Scribe within 3 minutes' }
"Scribe's window is open $open s after Restart"; Start-Sleep 20; Shot "$Way-open"
$v = (Get-Content "$ud\last-version.json" -Raw | ConvertFrom-Json).version; "version that runs: $v"; if ($v -ne $want) { throw "FAILED: runs $v" }
if (-not (Running)) { throw 'FAILED: Scribe did not stay open' }
if (-not $w.HasExited) { $w.WaitForExit(60000) | Out-Null }; "the update window closed: $($w.HasExited)"; if (-not $w.HasExited) { throw 'FAILED: the update window is still on screen' }
$s = @(Shortcuts); $s | Format-Table -Auto | Out-String -Width 220
if (-not $s.Count -or ($s | Where-Object { -not $_.Ok })) { throw 'FAILED: a shortcut leads to a file that is not there' }
CloseApp; foreach ($l in $s) { Start-Process explorer.exe "`"$($l.Link)`""; Start-Sleep 20; if (-not (Running)) { throw "FAILED: $($l.Link) did not open Scribe" }; "opens Scribe: $($l.Link)"; CloseApp }
"PASS: update window, $Way, from $env:OLD"
