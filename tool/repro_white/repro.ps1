param(
  [Parameter(Mandatory)] [string]$Exe,
  [Parameter(Mandatory)] [string]$Out
)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$exePath = Join-Path (Resolve-Path -LiteralPath $Exe) 'icarus.exe'
$log = Join-Path $Out 'observations.txt'
function Note([string]$text) { $text; Add-Content -Path $log -Value "$(Get-Date -Format HH:mm:ss.fff) $text" }

Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class Win {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsHungAppWindow(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  public static List<IntPtr> Of(uint pid) {
    var found = new List<IntPtr>();
    EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p); if (p == pid) found.Add(h); return true; }, IntPtr.Zero);
    return found;
  }
}
'@

function Describe-Windows([System.Diagnostics.Process]$p, [string]$label) {
  $p.Refresh()
  if ($p.HasExited) { Note "  $label pid $($p.Id): exited with $($p.ExitCode)"; return $null }
  $visibleRunner = $null
  foreach ($h in [Win]::Of([uint32]$p.Id)) {
    $cls = New-Object System.Text.StringBuilder 256; [void][Win]::GetClassName($h, $cls, 256)
    if ($cls.ToString() -ne 'FLUTTER_RUNNER_WIN32_WINDOW') { continue }
    $title = New-Object System.Text.StringBuilder 512; [void][Win]::GetWindowText($h, $title, 512)
    $r = New-Object Win+RECT; [void][Win]::GetWindowRect($h, [ref]$r)
    $style = [Win]::GetWindowLong($h, -16)
    $caption = ($style -band 0x00C00000) -eq 0x00C00000
    $visible = [Win]::IsWindowVisible($h)
    Note ("  $label pid $($p.Id): runner window visible=$visible title='$title' native-caption=$caption hung=$([Win]::IsHungAppWindow($h)) rect=($($r.L),$($r.T))-($($r.R),$($r.B))")
    if ($visible) { $visibleRunner = $r }
  }
  return $visibleRunner
}

function Shot([string]$name, $rect) {
  $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $bmp = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
  $path = Join-Path $Out "$name.png"
  $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
  if ($rect) {
    $samples = foreach ($fy in 0.35, 0.6, 0.85) {
      foreach ($fx in 0.25, 0.5, 0.75) {
        $x = [int]($rect.L + ($rect.R - $rect.L) * $fx); $y = [int]($rect.T + ($rect.B - $rect.T) * $fy)
        if ($x -ge 0 -and $y -ge 0 -and $x -lt $bounds.Width -and $y -lt $bounds.Height) {
          $c = $bmp.GetPixel($x, $y); '#{0:X2}{1:X2}{2:X2}' -f $c.R, $c.G, $c.B
        }
      }
    }
    Note "  screenshot $name.png; window body pixels: $($samples -join ' ')"
  } else {
    Note "  screenshot $name.png"
  }
  $g.Dispose(); $bmp.Dispose()
}

function Launch([string]$store, [string]$stall) {
  if ($stall) { $env:ICARUS_REPRO_STALL = $stall } else { Remove-Item Env:ICARUS_REPRO_STALL -ErrorAction SilentlyContinue }
  $p = Start-Process -FilePath $exePath -PassThru -ArgumentList @("`"--hive-store-dir=$store`"")
  $null = $p.Handle
  Remove-Item Env:ICARUS_REPRO_STALL -ErrorAction SilentlyContinue
  return $p
}

function Stop-Mine($procs) { foreach ($p in $procs) { if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force; $p.WaitForExit() } } }


function Wait-Window($p, [int]$seconds) {
  for ($i = 0; $i -lt $seconds; $i++) { Start-Sleep 1; $p.Refresh(); if ($p.HasExited -or $p.MainWindowHandle -ne 0) { return } }
}

function Fresh([string]$name) { $s = Join-Path $Out "store-$name"; New-Item -ItemType Directory -Force -Path $s | Out-Null; return $s }

Note 'A. baseline, no stall'
$store = Fresh 'a'
$a = Launch $store $null
Wait-Window $a 90; Start-Sleep 8
Shot 'a-baseline' (Describe-Windows $a 'first')
Stop-Mine @($a)

Note 'F. no stall, opened twice a second apart'
$store = Fresh 'f'
$f1 = Launch $store $null
Start-Sleep 1
$f2 = Launch $store $null
$exited = $f2.WaitForExit(20000)
Note " second launch exited=$exited"
Start-Sleep 2
Shot 'f-1-just-after-second-launch' (Describe-Windows $f1 'first')
Start-Sleep 25
Shot 'f-2-thirty-seconds-in' (Describe-Windows $f1 'first')
Stop-Mine @($f1, $f2)

Note 'B. stall=hang, nobody opens it again'
$store = Fresh 'b'
$b1 = Launch $store 'hang'
Start-Sleep 8
Note ' 8 s after launch:'
Shot 'b-1-at-8s' (Describe-Windows $b1 'first')
Start-Sleep 12
Note ' 20 s after launch:'
Shot 'b-2-at-20s' (Describe-Windows $b1 'first')
$b2 = Launch $store 'hang'
$exited = $b2.WaitForExit(20000)
Note " second launch exited=$exited"
Start-Sleep 3
Shot 'b-3-after-second-launch' (Describe-Windows $b1 'first')
Note 'D. a launch with no stall while the stuck one runs'
$b3 = Launch $store $null
$exited = $b3.WaitForExit(30000)
Note " third launch exited=$exited"
Start-Sleep 3
Shot 'd-after-healthy-launch' (Describe-Windows $b1 'first')
Note 'G. closing the stuck window'
$b1.Refresh()
$null = $b1.CloseMainWindow()
$closed = $b1.WaitForExit(20000)
Note " first process exited after close=$closed$(if ($closed) { " code $($b1.ExitCode)" })"
Stop-Mine @($b1, $b2, $b3)

Note 'E. stall=hang, opened again after 3 s'
$store = Fresh 'e'
$e1 = Launch $store 'hang'
Start-Sleep 3
$e2 = Launch $store 'hang'
$exited = $e2.WaitForExit(20000)
Note " second launch exited=$exited"
Start-Sleep 2
Shot 'e-2s-after-second-launch' (Describe-Windows $e1 'first')
Stop-Mine @($e1, $e2)

Note 'C. stall=throw'
$store = Fresh 'c'
$c1 = Launch $store 'throw'
Start-Sleep 8
Note ' 8 s after launch:'
Shot 'c-1-at-8s' (Describe-Windows $c1 'first')
$c2 = Launch $store 'throw'
$exited = $c2.WaitForExit(20000)
Note " second launch exited=$exited"
Start-Sleep 3
Shot 'c-2-after-second-launch' (Describe-Windows $c1 'first')
Stop-Mine @($c1, $c2)

foreach ($s in 'a', 'b', 'c', 'e', 'f') {
  $logFile = Join-Path $Out "store-$s\icarus_debug.log"
  if (Test-Path $logFile) { Copy-Item $logFile (Join-Path $Out "debug-log-$s.txt") }
}
Note 'DONE'
