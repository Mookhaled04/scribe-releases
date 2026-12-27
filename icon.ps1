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
Start-Process $app; Start-Sleep 14; Bar '2-open-before'
node -e "const {refreshShellIcons:r}=require('./icon_refresh.js');console.log('asked',r({log:(...a)=>{console.log(...a);process.exit(0)}}));setTimeout(()=>{console.log('no answer in 20 s');process.exit(1)},20000)"
if ($LASTEXITCODE) { throw 'the refresh did not finish' }
Start-Sleep 6; Bar '3-still-open-after'; CloseApp; OpenApp '4-opened-again'
