$base = Split-Path -Parent $MyInvocation.MyCommand.Path

# Pull the already-tested C# HID driver out of the PowerShell CLI script.
$cli = Get-Content -LiteralPath (Join-Path $base 'A09F-Mouse.ps1') -Raw
$startMarker = '$source = @' + "'"
$start = $cli.IndexOf($startMarker)
if ($start -lt 0) { throw 'Driver source marker not found' }
$end = $cli.IndexOf("'@" + [char]13, $start)
if ($end -lt 0) { $end = $cli.IndexOf("'@" + [char]10, $start) }
if ($end -lt 0) { throw 'Driver source end marker not found' }
$driver = $cli.Substring($start + $startMarker.Length, $end - ($start + $startMarker.Length))
$driver = [regex]::Replace($driver, '(?m)^using [^\r\n]*;\r?\n', '')

$part = Get-Content -LiteralPath (Join-Path $base 'AppForm.part.cs') -Raw
$part = [regex]::Replace($part, '(?m)^using [^\r\n]*;\r?\n', '')

$usings = @(
    'using System;'
    'using System.Collections.Generic;'
    'using System.Drawing;'
    'using System.IO;'
    'using System.Runtime.InteropServices;'
    'using System.Text;'
    'using System.Text.RegularExpressions;'
    'using System.Threading;'
    'using System.Windows.Forms;'
) -join "`r`n"

$sourcePath = Join-Path $base 'Impact Pro Lighting.cs'
Set-Content -LiteralPath $sourcePath -Value ($usings + "`r`n" + $driver + "`r`n" + $part) -Encoding UTF8

$csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$exe = Join-Path $base 'Impact Pro Lighting.exe'
$icon = Join-Path $base 'assets\app.ico'
if (Test-Path -LiteralPath $icon) {
    & $csc /nologo /target:winexe /out:$exe /win32icon:$icon /r:System.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll $sourcePath
} else {
    & $csc /nologo /target:winexe /out:$exe /r:System.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll $sourcePath
}
if ($LASTEXITCODE -ne 0) { throw "Compilation failed with exit code $LASTEXITCODE" }
Get-Item -LiteralPath $exe | Select-Object FullName, Length, LastWriteTime
