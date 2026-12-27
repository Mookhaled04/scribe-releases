$ErrorActionPreference = 'Stop'
$app = Join-Path $env:LOCALAPPDATA 'Programs\Scribe\Meet Scribe.exe'; $dir = Split-Path $app
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type 'using System;using System.Runtime.InteropServices;public class Sh{[DllImport("shell32.dll",CharSet=CharSet.Unicode)]public static extern void SHChangeNotify(int e,uint f,string a,IntPtr b);[DllImport("shell32.dll",EntryPoint="SHChangeNotify")]public static extern void All(int e,uint f,IntPtr a,IntPtr b);}'
function Bar($n) { $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $i = New-Object Drawing.Bitmap 700, 48; $g = [Drawing.Graphics]::FromImage($i); $g.CopyFromScreen([int]($b.Width / 2 - 350), $b.Height - 48, 0, 0, $i.Size); $i.Save("$PWD\shots\$n.png"); "picture $n" }
function CloseApp { Get-Process 'Meet Scribe' -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 4 }
function OpenApp($n) { Start-Process $app; Start-Sleep 14; Bar $n; CloseApp }
function Setup($f, $first) { $p = Start-Process $f -ArgumentList "$first/S /currentuser /D=$dir" -PassThru -Wait; if ($p.ExitCode) { throw "setup $($p.ExitCode)" } }
Setup (Get-Item old\*.exe).FullName ''; OpenApp '0-old-version'
Setup (Get-Item new\*.exe).FullName '--updated '; CloseApp; OpenApp '1-updated-nothing-done'
$lnk = Get-ChildItem "$env:APPDATA\Microsoft\Windows\Start Menu\Programs", ([Environment]::GetFolderPath('Desktop')) -Filter 'Scribe*.lnk' -Recurse
$lnk | ForEach-Object { "shortcut $($_.FullName) $($_.LastWriteTime)" }
switch ($env:HOW) {
  'tell-files' { foreach ($f in @($app) + $lnk.FullName) { [Sh]::SHChangeNotify(0x2000, 0x1005, $f, [IntPtr]::Zero) } }        # SHCNE_UPDATEITEM, path, flush
  'tell-all'   { [Sh]::All(0x08000000, 0x1000, [IntPtr]::Zero, [IntPtr]::Zero) }                                              # SHCNE_ASSOCCHANGED, flush
  'new-name'   { [Drawing.Icon]::ExtractAssociatedIcon($app) | Out-Null; Copy-Item icon-new.ico "$dir\resources\scribe-ice.ico"; $s = New-Object -ComObject WScript.Shell; foreach ($f in $lnk.FullName) { $l = $s.CreateShortcut($f); $l.IconLocation = "$dir\resources\scribe-ice.ico,0"; $l.Save() } }
}
Start-Sleep 5; OpenApp "2-after-$($env:HOW)"
