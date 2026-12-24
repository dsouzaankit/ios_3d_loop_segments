# Entry may start under Windows PowerShell 5.1; re-launch with pwsh.
#Requires -Version 5.1
<#
.SYNOPSIS
  Force-open Loop Segments on a USB-connected iPhone via pymobiledevice3.

.DESCRIPTION
  Uses Apple lockdown / DVT (same family of tooling as Xcode), not LAN and not
  pcloud_web_companion. Phone must be plugged in over USB, trusted, and visible to
  iTunes / Apple Mobile Device Support.

  Bundle ID: com.loopsegments.app (AltStore/Sideloadly may append a team
  suffix, e.g. com.loopsegments.app.5FYG76BYQL - this script auto-detects).

  Prefer Python 3.9-3.12 (prebuilt wheels). Python 3.14 often fails to install
  pymobiledevice3 without Microsoft C++ Build Tools.

  One-time phone setup (iOS 16+):
    Settings -> Privacy & Security -> Developer Mode -> On (reboot if prompted)
    Then from this PC (USB connected):
      py -3.12 -m pymobiledevice3 amfi enable-developer-mode
      py -3.12 -m pymobiledevice3 mounter auto-mount

  Install tool once:
      py -3.12 -m pip install -U pymobiledevice3

  iOS 17+: launch tries DVT --userspace first (no admin). core-device
  --userspace often times out on the RSD handshake (iOS 26); that is a
  fallback, not a failure if DVT then launches. If both fail, start an
  elevated tunneld in another window:
      py -3.12 -m pymobiledevice3 remote tunneld
  then re-run this script with -UseTunneld.

  DVT launch uses --no-kill-existing so a running export (Keep Alive / lock
  screen) is foregrounded instead of killed. -ForceRelaunch omits that flag.

.PARAMETER BundleId
  App bundle id (default com.loopsegments.app).

.PARAMETER SkipMount
  Do not check or mount the Developer Disk Image before launch. It is still
  mounted if missing when DVT launch fails and core-device (which needs it) is next.

.PARAMETER UseTunneld
  Pass --tunnel '' so DVT uses a running pymobiledevice3 remote tunneld.

.PARAMETER ListOnly
  Only list USB devices; do not launch.

.PARAMETER SkipUnlockProbe
  Do not run Probe-IphoneUnlock.py before launch.

.PARAMETER ForceRelaunch
  Launch even if Loop Segments is already the foreground app (USB DVT proclist).
  Also omits --no-kill-existing so DVT may restart the process.

.PARAMETER EnsureAltServer
  Opt-in: print/start AltServer for AltStore ~7-day refresh. Default skips (SideStore).

.PARAMETER SkipAltServer
  Deprecated alias for the default (skip AltServer). Ignored if -EnsureAltServer is set.

.EXITCODES
  0  Launched, already foreground (skipped relaunch), or ListOnly ok
  1  Launch/trust/generic failure
  2  No USB device / app not found
  3  Phone is passcode-locked (unlock and retry)

.EXAMPLE
  .\Launch-LoopSegmentsViaUsb.ps1

.EXAMPLE
  .\Launch-LoopSegmentsViaUsb.ps1 -UseTunneld

.EXAMPLE
  .\Launch-LoopSegmentsViaUsb.ps1 -EnsureAltServer
#>
[CmdletBinding()]
param(
    [string] $BundleId = "com.loopsegments.app",
    [switch] $SkipMount,
    [switch] $UseTunneld,
    [switch] $ListOnly,
    [switch] $SkipUnlockProbe,
    [switch] $ForceRelaunch,
    [switch] $EnsureAltServer,
    [switch] $SkipAltServer
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$PwshHelper = Join-Path (Split-Path -Parent $PSScriptRoot) "lib\Get-LoopSegmentsPwsh.ps1"
if (-not (Test-Path -LiteralPath $PwshHelper)) {
    throw "Missing $PwshHelper"
}
. $PwshHelper
Ensure-LoopSegmentsPwshHost -ScriptPath $PSCommandPath -BoundParameters $PSBoundParameters

$PythonHelper = Join-Path (Split-Path -Parent $PSScriptRoot) "lib\Get-LoopSegmentsPython.ps1"
if (-not (Test-Path -LiteralPath $PythonHelper)) {
    throw "Missing shared Python helper: $PythonHelper"
}
. $PythonHelper

$AltServerHelper = Join-Path (Split-Path -Parent $PSScriptRoot) "lib\Get-LoopSegmentsAltServer.ps1"
if (-not (Test-Path -LiteralPath $AltServerHelper)) {
    throw "Missing shared AltServer helper: $AltServerHelper"
}
. $AltServerHelper

function Get-PythonRuntime {
    Get-LoopSegmentsPythonRuntime
}

function Invoke-PythonRuntime {
    param(
        [Parameter(Mandatory = $true)] $Runtime,
        [Parameter(Mandatory = $true)] [string[]] $ArgumentList
    )
    Invoke-LoopSegmentsPythonRuntime -Runtime $Runtime -ArgumentList $ArgumentList
}

function Write-CommandLines {
    param([string[]] $Lines)
    foreach ($line in $Lines) {
        if ($line) { Write-Host $line }
    }
}

function Write-PymobileAttemptOutput {
    param(
        [string[]] $Lines,
        [switch] $CollapseIfFailed
    )
    if (-not $CollapseIfFailed) {
        Write-CommandLines -Lines $Lines
        return
    }
    $blob = @($Lines) -join "`n"
    if ($blob -notmatch 'Traceback \(most recent call last\)') {
        Write-CommandLines -Lines $Lines
        return
    }
    # The exception is the last unindented "SomeError: ..." line; long ones wrap to the end.
    $err = $null
    $clean = @($Lines | ForEach-Object { "$_" -replace '\x1b\[[0-9;]*m', '' })
    for ($i = $clean.Count - 1; $i -ge 0; $i--) {
        if ($clean[$i] -match '^[\w.]*(Error|Exception)\b') {
            $err = ($clean[$i..($clean.Count - 1)] -join ' ') -replace '\s+', ' '
            if ($err.Length -gt 500) { $err = $err.Substring(0, 500) + '...' }
            break
        }
    }
    if (-not $err -and $blob -match 'TimeoutError') { $err = 'TimeoutError' }
    if (-not $err) { $err = 'pymobiledevice3 error' }
    Write-Host ("  skipped ({0}) — trying next launch method." -f $err.Trim()) -ForegroundColor DarkGray
}

$rt = Get-PythonRuntime
if (-not $rt) {
    throw @"
Python not found (need 3.9-3.13; prefer 3.12).

$(Get-LoopSegmentsPythonInstallHint)
"@
}

Write-Host "Using $($rt.Display) ($($rt.Exe))"
$importCheck = Invoke-PythonRuntime -Runtime $rt -ArgumentList @(
    "-c",
    "import pymobiledevice3; print('import-ok')"
)
if ($importCheck.ExitCode -ne 0 -or ($importCheck.Lines -join " ") -notmatch "import-ok") {
    Write-CommandLines -Lines $importCheck.Lines
    throw @"
pymobiledevice3 not installed for $($rt.Display).

$(Get-LoopSegmentsPythonInstallHint)
"@
}
Write-Host "pymobiledevice3 import OK"

# AltServer is opt-in (-EnsureAltServer) for AltStore; SideStore is the default.
$script:DoAltServer = $EnsureAltServer -and -not $SkipAltServer
[void](Write-LoopSegmentsAltServerNotice -AlwaysStatus -EnsureStarted -EnsureAltServer:$script:DoAltServer)

function Invoke-UsbmuxList {
    Write-Host "Listing USB / usbmux devices..."
    Write-Host ("> $($rt.Display) -m pymobiledevice3 usbmux list") -ForegroundColor DarkGray
    $result = Invoke-PythonRuntime -Runtime $rt -ArgumentList @("-m", "pymobiledevice3", "usbmux", "list")
    Write-CommandLines -Lines $result.Lines
    return $result
}

$list = Invoke-UsbmuxList
if (-not (Test-LoopSegmentsUsbmuxListHasDevice -ExitCode $list.ExitCode -Lines $list.Lines)) {
    Write-Host ""
    Write-Host "iPhone USB detection failed (no usbmux device)." -ForegroundColor Yellow
    if ($script:DoAltServer) {
        Write-Host "Trying AltServer start/ensure, then one retry..." -ForegroundColor Yellow
        [void](Start-LoopSegmentsAltServer -WaitSeconds 4)
        Start-Sleep -Seconds 2
        $list = Invoke-UsbmuxList
        if (Test-LoopSegmentsUsbmuxListHasDevice -ExitCode $list.ExitCode -Lines $list.Lines) {
            Write-Host "USB device visible after AltServer recovery." -ForegroundColor Green
        }
    }
    if (-not (Test-LoopSegmentsUsbmuxListHasDevice -ExitCode $list.ExitCode -Lines $list.Lines)) {
        Write-Host @"

usbmux still empty. Plug in USB, unlock, Trust This Computer, keep Apple Mobile Device Support running.
Refresh Loop Segments via SideStore (LocalDevVPN) or AltStore (-EnsureAltServer) before the ~7-day cert dies.

$(Get-LoopSegmentsAppUnavailableResolution)

"@ -ForegroundColor Yellow
        exit 2
    }
}

if ($ListOnly) { return }

if (-not $SkipUnlockProbe) {
    $probeScript = Join-Path $PSScriptRoot "Probe-IphoneUnlock.py"
    if (Test-Path -LiteralPath $probeScript) {
        Write-Host "Checking phone unlock state..."
        $probe = Invoke-PythonRuntime -Runtime $rt -ArgumentList @($probeScript)
        Write-CommandLines -Lines $probe.Lines
        if ($probe.ExitCode -eq 3 -or (($probe.Lines -join "`n") -match "PHONE_LOCKED|PasswordRequired")) {
            Write-Host @"

Phone is LOCKED (passcode). Unlock the iPhone, leave it on the Home Screen, then retry.
Chromium / pcloud_web_companion will not start until this succeeds (exit code 3).

"@ -ForegroundColor Yellow
            exit 3
        }
        if ($probe.ExitCode -eq 2) {
            exit 2
        }
    }
}

# Resolve installed bundle id (AltStore appends .TEAMID to CFBundleIdentifier).
$resolveScript = Join-Path $PSScriptRoot "Resolve-LoopSegmentsBundleId.py"
if (-not (Test-Path -LiteralPath $resolveScript)) {
    throw "Missing $resolveScript"
}

Write-Host "Resolving installed bundle id for '$BundleId'..."
$resolve = Invoke-PythonRuntime -Runtime $rt -ArgumentList @($resolveScript, $BundleId)
Write-CommandLines -Lines $resolve.Lines
if ($resolve.ExitCode -ne 0) {
    Write-Host "Loop Segments not found on device. Install/refresh via SideStore or AltStore, then retry." -ForegroundColor Yellow
    Write-Host (Get-LoopSegmentsAppUnavailableResolution) -ForegroundColor Yellow
    exit 2
}
$resolvedBundleId = (
    $resolve.Lines |
        Where-Object { $_ -and ($_ -notmatch "^(CANDIDATE|NOT_FOUND|Traceback|  File )") -and ($_ -match '^[\w.]+$') } |
        Select-Object -Last 1
)
if (-not $resolvedBundleId) {
    throw "Could not resolve bundle id."
}
if ($resolvedBundleId -ne $BundleId) {
    Write-Host "Using installed id: $resolvedBundleId (AltStore/Sideloadly suffix)" -ForegroundColor Cyan
}
$BundleId = $resolvedBundleId

if (-not $ForceRelaunch) {
    $fgScript = Join-Path $PSScriptRoot "Probe-LoopSegmentsForeground.py"
    if (Test-Path -LiteralPath $fgScript) {
        Write-Host "Checking whether Loop Segments is already foreground (USB DVT proclist)..."
        $fg = Invoke-PythonRuntime -Runtime $rt -ArgumentList @($fgScript, $BundleId)
        Write-CommandLines -Lines $fg.Lines
        $fgBlob = ($fg.Lines -join "`n")
        if ($fg.ExitCode -eq 0 -or $fgBlob -match '(?m)^FOREGROUND\b') {
            Write-Host "Loop Segments already foreground over USB - skipping relaunch." -ForegroundColor Green
            exit 0
        }
        Write-Host "Not foreground (or probe inconclusive) - will launch." -ForegroundColor DarkGray
    }
}

function Get-DdiMountState {
    # 'mounted', 'missing', or 'unknown' when the list itself failed.
    $r = Invoke-PythonRuntime -Runtime $rt -ArgumentList @("-m", "pymobiledevice3", "mounter", "list")
    if ($r.ExitCode -ne 0) { return 'unknown' }
    if (($r.Lines -join "`n") -match '"IsMounted"\s*:\s*true') { return 'mounted' }
    return 'missing'
}

function Invoke-DdiAutoMount {
    Write-Host "Mounting Developer Disk Image (auto-mount)..."
    $r = Invoke-PythonRuntime -Runtime $rt -ArgumentList @("-m", "pymobiledevice3", "mounter", "auto-mount")
    Write-CommandLines -Lines $r.Lines
    if (($r.Lines -join "`n") -match "already mounted") {
        Write-Host "Developer Disk Image already mounted (ok)."
    } elseif ($r.ExitCode -ne 0) {
        Write-Host "auto-mount failed (exit $($r.ExitCode)); continuing - try -SkipMount if DDI is up." -ForegroundColor Yellow
    }
}

if (-not $SkipMount) {
    if ((Get-DdiMountState) -eq 'mounted') {
        Write-Host "Developer Disk Image already mounted - skipping auto-mount."
    } else {
        Invoke-DdiAutoMount
    }
}

$dvtKill = @()
if (-not $ForceRelaunch) {
    $dvtKill = @('--no-kill-existing')
}

$launchAttempts = @()
if ($UseTunneld) {
    $launchAttempts += , @{
        Label   = "dvt launch --tunnel ''"
        CliArgs = @("developer", "dvt", "launch", $BundleId) + $dvtKill + @("--tunnel", "")
    }
    $launchAttempts += , @{
        Label   = "core-device launch-application --tunnel ''"
        CliArgs = @("developer", "core-device", "launch-application", $BundleId, "_", "--tunnel", "")
    }
}
# DVT userspace first: core-device --userspace often times out on the RSD
# handshake (iOS 26) even when DVT can launch.
$launchAttempts += , @{
    Label   = "dvt launch --userspace"
    CliArgs = @("developer", "dvt", "launch", $BundleId) + $dvtKill + @("--userspace")
}
$launchAttempts += , @{
    Label   = "core-device launch-application --userspace"
    CliArgs = @("developer", "core-device", "launch-application", $BundleId, "_", "--userspace")
}
$launchAttempts += , @{
    Label   = "dvt launch"
    CliArgs = @("developer", "dvt", "launch", $BundleId) + $dvtKill
}

$ok = $false
$lastErr = 0
$allOutput = New-Object System.Collections.Generic.List[string]
# iOS 26 offers DVT launch without the DDI, but core-device needs it, and a phone
# restart drops it. Most callers pass -SkipMount, so check only on reaching core-device.
$checkDdi = [bool]$SkipMount
foreach ($attempt in $launchAttempts) {
    if ($checkDdi -and $attempt.CliArgs -contains 'core-device') {
        $checkDdi = $false
        if ((Get-DdiMountState) -eq 'missing') {
            Write-Host "core-device needs the Developer Disk Image, which is not mounted (phone restarted?)."
            Invoke-DdiAutoMount
        }
    }
    Write-Host "Trying $($attempt.Label)..."
    $result = Invoke-PythonRuntime -Runtime $rt -ArgumentList (@("-m", "pymobiledevice3") + $attempt.CliArgs)
    foreach ($line in $result.Lines) { [void]$allOutput.Add($line) }
    $lastErr = $result.ExitCode
    $joined = ($result.Lines -join "`n")
    if ($joined -match "Process launched with pid") {
        Write-PymobileAttemptOutput -Lines $result.Lines
        $ok = $true
        break
    }
    if ($result.ExitCode -eq 0 -and $joined -notmatch "Traceback|DTXNsError|CoreDeviceError|failed to launch|RequestDenied|Request to launch") {
        Write-PymobileAttemptOutput -Lines $result.Lines
        $ok = $true
        break
    }
    Write-PymobileAttemptOutput -Lines $result.Lines -CollapseIfFailed
}

if (-not $ok) {
    $blob = $allOutput -join "`n"
    Write-Host ""
    if ($blob -match "PasswordRequired|PasswordProtected|enter password|device is locked|phone is locked|please unlock") {
        Write-Host @"
Phone appears LOCKED during launch. Unlock the iPhone and retry.
Exit code 3 (pcloud_web_companion / Chromium will not start).

Bundle id used: $BundleId
"@ -ForegroundColor Yellow
        exit 3
    }
    if ($blob -match "not been explicitly trusted|invalid code signature|inadequate entitlements|FBSOpenApplicationErrorDomain|RequestDenied") {
        Write-Host @"
Launch blocked by iOS trust/signature (not a USB/script bug). App may be past the ~7-day sideload window.

$(Get-LoopSegmentsAppUnavailableResolution)

Bundle id used: $BundleId
"@ -ForegroundColor Yellow
    } else {
        Write-Host @"
Launch failed (last exit $lastErr). Check:

  1. Phone unlocked; USB Trusted.
  2. Developer Mode On (Settings -> Privacy & Security).
  3. Developer cert trusted (Settings -> General -> VPN & Device Management).
  4. If the app became unavailable (~7-day expiry), use the resolution below.
  5. iOS 17+: elevated $($rt.Display) -m pymobiledevice3 remote tunneld
     then .\Launch-LoopSegmentsViaUsb.ps1 -UseTunneld -SkipMount

$(Get-LoopSegmentsAppUnavailableResolution)

Bundle id used: $BundleId
"@ -ForegroundColor Yellow
    }
    exit 1
}

Write-Host "Launched $BundleId." -ForegroundColor Green
