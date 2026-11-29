# End-to-end check of the Cincilo helper for Windows on a CI runner (a throw-away
# machine): start the helper under its session file name, wait for a connection
# request, read nothing from a person's device, click Accept (or Decline), and
# capture the runner's own screen before and after.
# The controller runs on ANOTHER machine (workflow "Control probe").
param(
  [Parameter(Mandatory = $true)][string]$Code,
  [string]$Answer = 'accept'
)
$ErrorActionPreference = 'Stop'
$out = Join-Path $PWD 'e2e-out'; New-Item -ItemType Directory -Force $out | Out-Null
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class W {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, UIntPtr e);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
}
"@
$script:n = 0
function Shot([string]$name) {
  $script:n++
  $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size); $g.Dispose()
  $bmp.Save((Join-Path $out ('{0:d2}-{1}.png' -f $script:n, $name)), [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}
function HelperWindows {
  $pids = @(Get-Process | Where-Object { $_.ProcessName -match '^(rustdesk|cincilo-help)' } | ForEach-Object { [uint32]$_.Id })
  $found = New-Object System.Collections.ArrayList
  $cb = [W+EnumProc] { param($h, $l)
    $p = 0; [void][W]::GetWindowThreadProcessId($h, [ref]$p)
    if ($pids -contains $p -and [W]::IsWindowVisible($h)) {
      $sb = New-Object System.Text.StringBuilder 256; [void][W]::GetWindowText($h, $sb, 256)
      $r = New-Object W+RECT; [void][W]::GetWindowRect($h, [ref]$r)
      [void]$found.Add([pscustomobject]@{ H = $h; Title = $sb.ToString(); L = $r.L; T = $r.T; W = $r.R - $r.L; Ht = $r.B - $r.T })
    }
    return $true }
  [void][W]::EnumWindows($cb, [IntPtr]::Zero)
  return $found
}
function Click([int]$x, [int]$y) {
  [void][W]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 300
  [W]::mouse_event(0x2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 80
  [W]::mouse_event(0x4, 0, 0, 0, [UIntPtr]::Zero)
}

$exe = Join-Path $PWD ("cincilo-help-{0}.exe" -f $Code)
Copy-Item (Join-Path $PWD 'cincilo-help.exe') $exe
Write-Output "== start the helper as a customer would (double-click on the downloaded file)"
Start-Process -FilePath $exe
$main = $null
for ($i = 0; $i -lt 40 -and -not $main; $i++) { Start-Sleep -Seconds 3; $main = HelperWindows | Where-Object { $_.Title -eq 'Cincilo' } | Select-Object -First 1 }
if (-not $main) { Shot 'no-helper-window'; throw 'the helper window never appeared' }
Write-Output ("helper window: {0}x{1}" -f $main.W, $main.Ht)
Start-Sleep -Seconds 6; Shot 'helper-ready'

Write-Output "== wait for a connection request"
$cm = $null
for ($i = 0; $i -lt 150 -and -not $cm; $i++) { Start-Sleep -Seconds 3; $cm = HelperWindows | Where-Object { $_.Title -match '^\d+ - ' } | Select-Object -First 1 }
if (-not $cm) { Shot 'no-request'; throw 'no connection request arrived' }
Write-Output ("request window: {0}x{1}" -f $cm.W, $cm.Ht)
Start-Sleep -Seconds 12   # let the prompt ask the session who is connecting
[void][W]::ShowWindow($cm.H, 9); [void][W]::SetForegroundWindow($cm.H); Start-Sleep -Seconds 1
Shot 'request'

# Buttons sit at the bottom of the 300x490 window: Accept on the left, Decline on the right.
$y = [int]($cm.T + $cm.Ht * 0.92)
if ($Answer -eq 'decline') {
  Click ([int]($cm.L + $cm.W * 0.72)) $y; Start-Sleep -Seconds 6; Shot 'declined'
  Write-Output 'RESULT: declined'; exit 0
}
Write-Output "== accept"
Click ([int]($cm.L + $cm.W * 0.28)) $y
Start-Sleep -Seconds 15; Shot 'accepted'
# Show something that changes, so the controller's captures can be compared.
$note = Join-Path $out 'note.txt'; ("Cincilo control test " + (Get-Date).ToUniversalTime().ToString('HH:mm:ss') + " UTC") | Set-Content $note
Start-Process notepad.exe $note; Start-Sleep -Seconds 25; Shot 'notepad-open'
$w = HelperWindows | Where-Object { $_.Title -match '^\d+ - ' } | Select-Object -First 1
if ($w) { [void][W]::ShowWindow($w.H, 9); [void][W]::SetForegroundWindow($w.H); Start-Sleep -Seconds 2; Shot 'connected-window' }
# Leave time for the controller to click into Notepad and type, then show the result.
Start-Sleep -Seconds 95
$np = Get-Process notepad -ErrorAction SilentlyContinue | Select-Object -First 1
if ($np) { [void][W]::ShowWindow($np.MainWindowHandle, 9); [void][W]::SetForegroundWindow($np.MainWindowHandle); Start-Sleep -Seconds 2 }
Shot 'after-expert-typed'
Write-Output 'done'
