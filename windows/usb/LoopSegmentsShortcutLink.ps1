# Runs an iPhone shortcut over USB through Loop Segments. Dot-sourced by usb\Enable-IphoneTetheringViaUsb.ps1
# and usb\Open-IphoneHotspotScreen.ps1 (both load lib\LoopSegments-Windows.ps1 first).
#
#   1. Open-LinkInRunningLoopSegments.py (build 467+): Loop Segments is brought to the front WITHOUT a
#      restart, and the running app opens the link (POST /open_url.json over the USB cable). A running
#      export carries on; the app keeps running.
#   2. Only when that route is not there (build older than 467, or :8765 not answering over USB):
#      Open-LinkViaLoopSegments.py, the old relaunch with -openURL. That kills the running app, so it is
#      skipped while the phone's status.json says an export is running (code 4).

$script:LsShortcutRunningPy = Join-Path $PSScriptRoot 'Open-LinkInRunningLoopSegments.py'
$script:LsShortcutRelaunchPy = Join-Path $PSScriptRoot 'Open-LinkViaLoopSegments.py'
$StuckUsbHint = "The USB link to the phone is stuck: if 'py -3.12 -m pymobiledevice3 usbmux list' shows [], restart 'Apple Mobile Device Service' (admin), then replug the iPhone."

function Invoke-LoopSegmentsUsbPython {
    # Runs Python (Get-LoopSegmentsPythonRuntime result) with a time limit: a dead USB link (usbmux
    # list = []) can hang pymobiledevice3 for good. -StdIn is written to its stdin (then closed).
    # Returns { Code; Lines; TimedOut }; Code -1 and the process tree killed on timeout.
    param(
        [Parameter(Mandatory = $true)] $Runtime,
        [string[]] $ArgumentList,
        [int] $TimeoutSec = 60,
        [string] $StdIn = $null
    )
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $Runtime.Exe
    foreach ($a in (@(@($Runtime.Prefix) | Where-Object { $_ }) + $ArgumentList)) { [void]$psi.ArgumentList.Add([string]$a) }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $psi.WorkingDirectory = $PSScriptRoot
    $p = [System.Diagnostics.Process]::Start($psi)
    $out = $p.StandardOutput.ReadToEndAsync()
    $err = $p.StandardError.ReadToEndAsync()
    try {
        if ($null -ne $StdIn) { $p.StandardInput.WriteLine($StdIn) }
        $p.StandardInput.Close()
    } catch {}
    if (-not $p.WaitForExit([Math]::Max(1, $TimeoutSec) * 1000)) {
        try { $p.Kill($true) } catch {}
        return [pscustomobject]@{ Code = -1; Lines = @("TIMEOUT after ${TimeoutSec}s"); TimedOut = $true }
    }
    $p.WaitForExit()
    $lines = @((([string]$out.Result) + "`n" + ([string]$err.Result)) -split "`r?`n" | Where-Object { $_ -ne '' })
    return [pscustomobject]@{ Code = $p.ExitCode; Lines = $lines; TimedOut = $false }
}

function Test-LoopSegmentsPhoneExportRunning {
    # $true while the phone's status.json says an export is running (manualRefresh), else $false.
    # Not reachable (Loop Segments not running / suspended): $false.
    try {
        Initialize-LoopSegmentsWindowsConfig
        foreach ($entry in @(Get-LoopSegmentsPhoneHostEntries)) {
            try {
                $status = Invoke-LoopSegmentsPhoneLANJson -Entry $entry -RelativePath 'status.json' -TimeoutSec 4
                $flag = $status.PSObject.Properties['manualRefresh']
                if ($flag -and [bool]$flag.Value) { return $true }
            } catch {}
        }
    } catch {}
    return $false
}

function Get-LoopSegmentsShortcutAuthValue {
    # "Basic ..." for the phone's LAN login (first phone host's password, else webdavPassword).
    try {
        Initialize-LoopSegmentsWindowsConfig
        $pw = ''
        try { $pw = [string](@(Get-LoopSegmentsPhoneHostEntries)[0].Password) } catch {}
        return [string](Get-LoopSegmentsPhoneWebDavAuthHeader -PasswordOverride $pw).Authorization
    } catch {
        return ''
    }
}

function Invoke-LoopSegmentsShortcutLink {
    # Runs shortcut -Name. Returns { Code; How; Line; Message; TimedOut }:
    #   Code 0 opened (How 'running' = no restart; 'relaunch' = old path, Loop Segments restarted and quit),
    #        1 failed, 2 no USB iPhone, 4 skipped (old path only: an export is running).
    #   Message: why it failed / was skipped ('' on success).
    #   -ThenHome (build 470+): the app opens the shortcut with an x-callback back to itself and goes
    #   to the Home Screen when it ends (no USB step; a Hotspot change drops the phone off usbmux).
    #   AppGoesHome (Code 0 only): $true when the app confirmed it will do that.
    param(
        [Parameter(Mandatory = $true)] $Runtime,
        [Parameter(Mandatory = $true)] [string] $Name,
        [int] $TimeoutSec = 60,
        [switch] $ThenHome,
        [scriptblock] $Log = { param($m, $c) Write-Host $m }
    )
    $link = 'shortcuts://run-shortcut?name=' + [uri]::EscapeDataString($Name)
    $pick = { param($r) $l = [string]($r.Lines | Where-Object { $_ -match '^[A-Z_]+(\t|$)' } | Select-Object -Last 1); if (-not $l) { $l = [string]($r.Lines | Select-Object -Last 1) }; $l -replace "`t", ': ' }

    $runArgs = @($script:LsShortcutRunningPy, $link)
    if ($ThenHome) { $runArgs += '--then-home' }
    $r = Invoke-LoopSegmentsUsbPython -Runtime $Runtime -ArgumentList $runArgs -TimeoutSec $TimeoutSec -StdIn (Get-LoopSegmentsShortcutAuthValue)
    $line = & $pick $r
    if ($r.Code -eq 0) {
        return [pscustomobject]@{ Code = 0; How = 'running'; Line = $line; Message = ''; TimedOut = $false; AppGoesHome = ($line -like 'OPENED: then-home*') }
    }
    if ($r.TimedOut) {
        return [pscustomobject]@{ Code = 1; How = ''; Line = $line; Message = "The shortcut step did not finish within ${TimeoutSec}s and was stopped: the USB link to the phone is stuck."; TimedOut = $true }
    }
    if ($r.Code -eq 2) {
        return [pscustomobject]@{ Code = 2; How = ''; Line = $line; Message = "No iPhone on USB: $line"; TimedOut = $false }
    }
    if ($r.Code -ne 3) {
        $hint = if ($line -like 'FOREGROUND_FAILED*' -or $line -like 'NOT_IN_FRONT*') { ' Is the phone unlocked?' } elseif ($line -like 'NOT_INSTALLED*') { ' Loop Segments must be installed.' } else { '' }
        return [pscustomobject]@{ Code = 1; How = ''; Line = $line; Message = "Could not run shortcut '$Name': $line.$hint"; TimedOut = $false }
    }

    # Route not there (build < 467, or :8765 not answering over USB): the old relaunch, unless exporting.
    & $Log "Running Loop Segments cannot open the link ($line) - falling back to a relaunch with the link." DarkYellow
    if (Test-LoopSegmentsPhoneExportRunning) {
        return [pscustomobject]@{ Code = 4; How = ''; Line = $line; Message = "An export is running on the phone, and the fallback relaunch would kill it: skipped. Update Loop Segments (build 467+), or run shortcut '$Name' on the phone by hand."; TimedOut = $false }
    }
    $r = Invoke-LoopSegmentsUsbPython -Runtime $Runtime -ArgumentList @($script:LsShortcutRelaunchPy, $link) -TimeoutSec $TimeoutSec
    $line = & $pick $r
    if ($r.Code -eq 0) {
        return [pscustomobject]@{ Code = 0; How = 'relaunch'; Line = $line; Message = ''; TimedOut = $false }
    }
    if ($r.TimedOut) {
        return [pscustomobject]@{ Code = 1; How = ''; Line = $line; Message = "The shortcut launch did not finish within ${TimeoutSec}s and was stopped: the USB link to the phone is stuck."; TimedOut = $true }
    }
    if ($r.Code -eq 2) {
        return [pscustomobject]@{ Code = 2; How = ''; Line = $line; Message = "No iPhone on USB: $line"; TimedOut = $false }
    }
    $hint = if ($line -like 'NOT_INSTALLED*') { 'Loop Segments (build 428+) must be installed - it opens the link.' } else { 'Is the phone unlocked?' }
    return [pscustomobject]@{ Code = 1; How = ''; Line = $line; Message = "Could not open the shortcut link: $line. $hint"; TimedOut = $false }
}
