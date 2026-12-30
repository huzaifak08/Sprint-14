# With the installed app open: opening it again shows the open window, and the
# window comes back with the size and place it had. Leaves it open, maximized.
param([Parameter(Mandatory)][string]$Exe)
$ErrorActionPreference = 'Stop'
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class Win {
  [StructLayout(LayoutKind.Sequential)] public struct Rect { public int L, T, R, B; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr w, out Rect r);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr w, int x, int y, int cx, int cy, bool paint);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr w, int how);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr w);
  [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr w);
}
'@

function Until($what, [scriptblock]$ready) {
  for ($i = 0; $i -lt 60; $i++) {
    if (& $ready) { "OK $what"; return }
    Start-Sleep -Milliseconds 500
  }
  throw "Never happened: $what"
}
function Window { (Get-Process digital_munshi).MainWindowHandle }
function Place {
  $r = New-Object Win+Rect
  [void][Win]::GetWindowRect((Window), [ref]$r)
  "$($r.L),$($r.T) $($r.R - $r.L)x$($r.B - $r.T)"
}
function Reopen {
  $app = Get-Process digital_munshi
  [void]$app.CloseMainWindow()
  if (-not $app.WaitForExit(20000)) { throw 'It does not close' }
  Start-Process $Exe
  Until 'opens again' { (Get-Process digital_munshi -ErrorAction Ignore).MainWindowHandle }
  Start-Sleep 3 # it is shown with its first picture
}

if (-not [Win]::IsZoomed((Window))) { throw 'The first time it should be maximized' }

$first = (Get-Process digital_munshi).Id
[void][Win]::ShowWindow((Window), 6) # minimize
Until 'is minimized' { [Win]::IsIconic((Window)) }
$second = Start-Process $Exe -PassThru
if (-not $second.WaitForExit(20000)) { throw 'A second copy stays open' }
Until 'the open window comes back' { -not [Win]::IsIconic((Window)) }
if ((Get-Process digital_munshi).Id -ne $first) { throw 'Not the same app' }

[void][Win]::ShowWindow((Window), 9) # restore
[void][Win]::MoveWindow((Window), 60, 40, 200, 100, $true)
$least = Place
if ($least -notmatch ' 760x560$') { throw "It gets too small: $least" }
"OK not smaller than $least"

[void][Win]::MoveWindow((Window), 50, 30, 900, 650, $true)
$place = Place
Reopen
if ((Place) -ne $place) { throw "It was at $place and opens at $(Place)" }
"OK opens where it was, at $place"

[void][Win]::ShowWindow((Window), 3) # maximize
Reopen
if (-not [Win]::IsZoomed((Window))) { throw 'It was maximized and opens smaller' }
'OK opens maximized again'
