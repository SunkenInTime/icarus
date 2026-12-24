# Runs a driver build (tool\drive\build.ps1) through a script, the way a user
# would use the app, and reports what a user would notice: Flutter errors,
# a canvas whose coordinates something replaced, agents and lineup ends drawn
# away from their saved positions, steps that failed. The steps are listed at
# the top of lib/dev/drive/drive.dart.
#
#   tool\drive\run.ps1 -Exe E:\w\drive-exe -Script tool\drive\scripts\store-edits-pair-owner.json `
#     -Companion tool\drive\scripts\store-edits-pair-mate.json -Account <email> -CompanionAccount <b>
#
# -Companion runs a second instance at the same time, signed in to the same
# account, like a second device, or with -CompanionAccount to another one,
# like a teammate; the two wait for each other with the signal / waitSignal
# steps. Each instance keeps its library, its pictures and
# its sign-in under -Out, a new folder each run, so a run never signs the
# installed app
# in or out, and driver builds leave icarus: links with the installed app.
# The password comes from the test accounts file and only reaches the app's
# environment.
#
# Exits 0 when every instance finished its script with SUMMARY ... CLEAN and
# quit, 1 otherwise: a script without an exit step runs until
# -TimeoutSeconds, which fails it.
param(
  [Parameter(Mandatory)] [string]$Exe,
  [Parameter(Mandatory)] [string]$Script,
  [string]$Account,
  [string]$Companion,
  [string]$CompanionAccount,
  [string]$Out,
  [string]$AccountsFile = (Join-Path $HOME '.agents\secrets\icarus\test-accounts.md'),
  [int]$TimeoutSeconds = 900,
  [string]$HiveStore,
  [string]$SecondAccount,
  [ValidateSet('close')] [string]$EndsBy,
  [string]$ExitNotJudged
)
$ErrorActionPreference = 'Stop'
# New every run: the server refuses an item id another strategy holds.
$run = [guid]::NewGuid().ToString('N').Substring(0, 8)
if (-not $Out) { $Out = Join-Path (Split-Path -Parent (Resolve-Path $Exe)) "drive-$run" }
$Out = [System.IO.Path]::GetFullPath($Out)
# Signals and logs from an earlier run would pass for this one's.
if ((Test-Path -LiteralPath $Out) -and (Get-ChildItem -LiteralPath $Out -Force | Select-Object -First 1)) {
  throw "$Out is not empty; give each run a new -Out"
}
New-Item -ItemType Directory -Force -Path (Join-Path $Out 'signals') | Out-Null
$exePath = if ((Get-Item -LiteralPath $Exe).PSIsContainer) { Join-Path $Exe 'icarus.exe' } else { $Exe }
if ($HiveStore) {
  New-Item -ItemType Directory -Force -Path (Join-Path $Out 'store-main') | Out-Null
  Copy-Item -Path (Join-Path (Resolve-Path -LiteralPath $HiveStore) '*') -Destination (Join-Path $Out 'store-main') -Recurse
}

function Get-Password([string]$email) {
  $row = Get-Content -LiteralPath $AccountsFile |
    Where-Object { $_ -match ('^\|\s*' + [regex]::Escape($email) + '\s*\|') } |
    Select-Object -First 1
  if (-not $row) { throw "No row for $email in $AccountsFile" }
  $row.Split('|')[2].Trim()
}

function Start-Instance([string]$name, [string]$scriptPath, [string]$email, [string]$second) {
  $env:LOCALAPPDATA = Join-Path $Out "appdata-$name"
  $env:ICARUS_DRIVE_SCRIPT = (Resolve-Path $scriptPath).Path
  $env:ICARUS_DRIVE_LOG = Join-Path $Out "$name.log"
  $env:ICARUS_DRIVE_RUN = $run
  $env:ICARUS_DRIVE_OUT = $Out
  $env:ICARUS_DRIVE_SIGNALS = Join-Path $Out 'signals'
  $env:ICARUS_DRIVE_SESSION = Join-Path $Out "session-$name.json"
  $env:ICARUS_DRIVE_SET_CLIPBOARD = Join-Path $PSScriptRoot 'set-clipboard.ps1'
  $env:ICARUS_DRIVE_EMAIL = $email
  $env:ICARUS_DRIVE_EMAIL_2 = $second
  $appArgs = @('"--hive-store-dir={0}"' -f (Join-Path $Out "store-$name"))
  try {
    $env:ICARUS_DRIVE_PASSWORD = if ($email) { Get-Password $email } else { $null }
    $env:ICARUS_DRIVE_PASSWORD_2 = if ($second) { Get-Password $second } else { $null }
    $process = Start-Process -FilePath $exePath -PassThru `
      -ArgumentList $appArgs `
      -RedirectStandardOutput (Join-Path $Out "$name-app.out") `
      -RedirectStandardError (Join-Path $Out "$name-app.err")
    $null = $process.Handle
    $process
  } finally {
    $env:ICARUS_DRIVE_PASSWORD = $null
    $env:ICARUS_DRIVE_PASSWORD_2 = $null
  }
}

function Get-SharedHash([string]$file) {
  for ($try = 1; $try -le 40; $try++) {
    try {
      $stream = [System.IO.File]::Open($file, 'Open', 'Read', 'ReadWrite, Delete')
      try {
        return [BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash($stream))
      } finally {
        $stream.Dispose()
      }
    } catch [System.IO.IOException] {
      Start-Sleep -Milliseconds 250
    }
  }
  throw "Could not read $file to compare Hive's library files"
}

$hiveLibrary = @{}
$names = @('main') + $(if ($Companion) { @('companion') } else { @() })
foreach ($name in $names) {
  foreach ($box in 'strategy_box.hive', 'folder_box.hive') {
    $file = Join-Path $Out "store-$name\$box"
    $hiveLibrary[$file] = if (Test-Path -LiteralPath $file) { Get-SharedHash $file } else { 'absent' }
  }
}

$originalAppData = $env:LOCALAPPDATA
$instances = [ordered]@{}
try {
  $instances.main = Start-Instance 'main' $Script $Account $SecondAccount
  if ($Companion) {
    $email = if ($CompanionAccount) { $CompanionAccount } else { $Account }
    $instances.companion = Start-Instance 'companion' $Companion $email
  }
} catch {
  if ($instances.main) { Stop-Process -Id $instances.main.Id -ErrorAction SilentlyContinue }
  throw
} finally {
  $env:LOCALAPPDATA = $originalAppData
}

$clean = $true
foreach ($name in $instances.Keys) {
  $process = $instances[$name]
  Wait-Process -Id $process.Id -Timeout $TimeoutSeconds -ErrorAction SilentlyContinue
  $timedOut = -not $process.HasExited
  if ($timedOut) {
    Stop-Process -Id $process.Id
    "${name}: timed out after $TimeoutSeconds s"
    $clean = $false
  }
  $log = Join-Path $Out "$name.log"
  $lines = if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log } else { @() }
  $lines | Where-Object { $_ -match ' (FAIL|FLUTTER-ERROR|MISPLACED) ' } | ForEach-Object { "${name}: $_" }
  $summary = $lines | Where-Object { $_ -match ' SUMMARY ' } | Select-Object -Last 1
  "${name}: $(if ($summary) { $summary } else { 'no SUMMARY (the script never finished)' })"
  if ($EndsBy -eq 'close' -and $name -eq 'main') {
    $why = @()
    if (-not ($lines | Where-Object { $_ -match ' WINDOW asked to close$' })) { $why += 'its window was never asked to close' }
    if ($summary) { $why += 'it was still open at the end of its script' }
    if ($lines | Where-Object { $_ -match ' (FAIL|FLUTTER-ERROR|MISPLACED) ' }) { $why += 'a step failed' }
    if ($timedOut) { $why += 'it timed out' }
    elseif ($process.ExitCode -ne 0 -and $ExitNotJudged) { "${name}: exit $($process.ExitCode) not judged: $ExitNotJudged" }
    elseif ($process.ExitCode -ne 0) { $why += "it exited with $($process.ExitCode)" }
    if ($why.Count -eq 0) {
      "${name}: closed the app after its window was asked to close"
    } else {
      "${name}: did not close the app as its script means to: $($why -join '; ')"
      $clean = $false
    }
  } elseif (-not $timedOut -and $process.ExitCode -ne 0) {
    "${name}: the app quit with exit code $($process.ExitCode)"
    $clean = $false
  } elseif (-not ($summary -match 'CLEAN$')) {
    $clean = $false
  }
}
foreach ($file in $hiveLibrary.Keys) {
  $before = $hiveLibrary[$file]
  $now = if (Test-Path -LiteralPath $file) { Get-SharedHash $file } else { 'absent' }
  if ($now -ne $before) {
    if ($before -eq 'absent') {
      "the store mode created the Hive library file $file"
    } else {
      "the store mode changed the Hive library file $file"
    }
    $clean = $false
  }
}
"logs and shots: $Out"
exit $(if ($clean) { 0 } else { 1 })
