# Entry may start under Windows PowerShell 5.1; re-launch with pwsh.
#Requires -Version 5.1
<#
.SYNOPSIS
  Show the iPhone's Personal Hotspot screen over USB, so a Wi-Fi client (the Quest) can find the hotspot.

.DESCRIPTION
  With no Wi-Fi client joined, iOS stops advertising the hotspot's Wi-Fi name a short while after
  Hotspot turns on, even while this PC is tethered over USB: the Quest's Wi-Fi scan then does not
  list it. While Settings > Personal Hotspot is on screen, iOS advertises it again (the USB tether
  is not touched). A joined Wi-Fi client keeps it advertised too, so with this PC's Wi-Fi on the
  hotspot (the companion start joins it) the screen is not needed.

  Over USB the PC cannot open a Settings page, so this runs the iPhone shortcut -ShortcutName
  ("Hotspot Screen On": "Set Personal Hotspot" Turn On, then "Open URLs" prefs:root=INTERNET_TETHERING) through Loop Segments
  (usb\LoopSegmentsShortcutLink.ps1). Build 467+: Loop Segments is brought to the front without a
  restart and the running app opens the link (POST /open_url.json over the USB cable): a running
  export carries on, Keep Alive and :8765 stay up. Older builds: Loop Segments is relaunched with
  -openURL and quits itself 1.5 s later (Keep Alive and :8765 stop), which would kill a running
  export, so that fallback is skipped while one runs (exit 4).

  Steps:
   1. Quest already on adb over the hotspot (172.20.10.x), or this PC's Wi-Fi on the hotspot
      (172.20.10.0/28; a joined client keeps it advertised): nothing to do (-Force runs anyway).
      The USB tether does not count: it does not keep the Wi-Fi name advertised.
   2. Run the shortcut (phone must be unlocked).
   3. Wait up to -QuestWaitSec for the Quest to show on adb over the hotspot: adb devices, adb connect
      to its last address (%TEMP%\loopsegments-quest-last-adb.txt), then adb connect to every hotspot
      address that answers a ping, on each known adb port (the last address's, the one the Quest has
      on another network, questAdbPort). No adb: no wait. When the Quest is on adb over another
      network, its Wi-Fi name is shown (it will not move by itself: pick the iPhone in the headset).
      The shortcut launch is stopped after -LaunchTimeoutSec, the relaunch after -RelaunchTimeoutSec.
   4. Old-build fallback only (Loop Segments was restarted and quit): relaunch it over USB
      (Launch-LoopSegmentsViaUsb.ps1) so :8765 is back, unless -NoRelaunch (the companion start does
      that itself a moment later). Build 467+ keeps the app running, so there is nothing to relaunch.
   5. Quest joined within the wait, or this PC's Wi-Fi joined the hotspot during it (the playlist
      workflow's hotspot step joins it): send the phone to the Home Screen (leaves Settings > Personal
      Hotspot; a joined client keeps the hotspot advertised), unless -NoGoHome. After a PC join the
      wait for the Quest goes on with the phone at Home. Neither, or no wait (-QuestWaitSec 0): the
      screen stays open.

.PARAMETER ShortcutName
  iPhone shortcut that turns Personal Hotspot on and opens its screen (default "Hotspot Screen On").

.PARAMETER QuestWaitSec
  Seconds to wait for the Quest on adb over the hotspot after the screen opens (default 90; 0 = no wait).

.PARAMETER NoRelaunch
  Do not relaunch Loop Segments afterwards.

.PARAMETER Force
  Run the shortcut even when the Quest is already on adb over the hotspot, or this PC's Wi-Fi is on it.

.PARAMETER NoWaitEnter
  Never wait for Enter before closing.

.PARAMETER NoGoHome
  Leave the Personal Hotspot screen open after the Quest joins (default: go to the Home Screen).

.EXITCODES
  0  Quest on the hotspot (already, or joined within -QuestWaitSec), this PC's Wi-Fi already on it
     (screen not needed), or the screen opened with no wait
  1  The shortcut could not be run, or its launch hung past -LaunchTimeoutSec (stuck USB link)
     and was stopped
  2  No iPhone on USB
  3  Screen opened, but the Quest was not seen on adb over the hotspot within -QuestWaitSec
  4  Skipped: Loop Segments older than build 467 and an export is running (status.json manualRefresh);
     the fallback relaunch would kill it
  5  Screen opened (or not needed: PC Wi-Fi on the hotspot), but the Quest stayed on adb over another
     network (e.g. a saved Wi-Fi): it does not move to the hotspot by itself, so pick the iPhone in
     the headset's Wi-Fi list

.EXAMPLE
  .\usb\Open-IphoneHotspotScreen.ps1

.EXAMPLE
  .\usb\Open-IphoneHotspotScreen.ps1 -NoWaitEnter -QuestWaitSec 0 -NoRelaunch
#>
[CmdletBinding()]
param(
    [string] $ShortcutName = 'Hotspot Screen On',
    [int] $QuestWaitSec = 90,
    [switch] $NoRelaunch,
    [switch] $Force,
    [switch] $NoWaitEnter,
    [switch] $NoGoHome,
    [int] $LaunchTimeoutSec = 60,
    [int] $RelaunchTimeoutSec = 180
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$LibDir = Join-Path (Split-Path -Parent $PSScriptRoot) "lib"
. (Join-Path $LibDir "Get-LoopSegmentsPwsh.ps1")
Ensure-LoopSegmentsPwshHost -ScriptPath $PSCommandPath -BoundParameters $PSBoundParameters
. (Join-Path $LibDir "Get-LoopSegmentsPython.ps1")
. (Join-Path $LibDir "LoopSegments-Windows.ps1")
. (Join-Path $LibDir "Get-LoopSegmentsWifi.ps1")

. (Join-Path $PSScriptRoot 'LoopSegmentsShortcutLink.ps1')
$LaunchPs1 = Join-Path $PSScriptRoot 'Launch-LoopSegmentsViaUsb.ps1'
$LastAdbPath = Join-Path $env:TEMP 'loopsegments-quest-last-adb.txt'
$HotspotPrefix = '172.20.10.'

function Write-Hs([string] $Message, [string] $Color = 'Gray') {
    Write-Host "[hotspot-screen] $Message" -ForegroundColor $Color
}

function Exit-Hs([int] $Code) {
    if (-not $NoWaitEnter) {
        Write-Host ""
        Write-Host "Press Enter to close..." -ForegroundColor Yellow
        [void](Read-Host)
    }
    exit $Code
}

function Find-Adb {
    try {
        Initialize-LoopSegmentsWindowsConfig
        $p = [string](Get-LoopSegmentsWindowsSettings).questAdbExe
        if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    } catch {}
    $cmd = Get-Command -Name adb.exe -ErrorAction SilentlyContinue
    if ($cmd) { return [string]$cmd.Source }
    return $null
}

function Invoke-Timed([string] $Exe, [string[]] $Arguments, [int] $TimeoutSec) {
    # Any program with a time limit (LoopSegmentsShortcutLink.ps1): { Code; Lines; TimedOut }.
    Invoke-LoopSegmentsUsbPython -Runtime @{ Exe = $Exe; Prefix = @() } -ArgumentList $Arguments -TimeoutSec $TimeoutSec
}

function Invoke-AdbQuick([string[]] $Arguments, [int] $TimeoutSec = 5) {
    $r = Invoke-Timed $script:Adb $Arguments $TimeoutSec
    return ($r.Lines -join "`n")
}

function Test-QuestLine([string] $Line) {
    return ($Line -match '(?i)\bmodel:Quest' -or $Line -match '(?i)\bproduct:(hollywood|eureka|seacliff|panther|monterey)')
}

function Get-OnlineQuestSerials {
    @((Invoke-AdbQuick @('devices', '-l')) -split "`r?`n" |
        Where-Object { $_ -match '^\S+\s+device\b' -and (Test-QuestLine $_) } |
        ForEach-Object { ($_ -split '\s+')[0] })
}

function Add-QuestPort([string] $Serial) {
    # Wireless debugging keeps its port across networks (until a reboot / toggle), so the port seen on
    # another network is the one to try on the hotspot.
    if ($Serial -match ':(\d+)$') { [void]$script:QuestPorts.Add([int]$Matches[1]) }
}

function Get-HotspotLiveHosts {
    # Hotspot addresses (172.20.10.2-14, not this PC) that answer a ping.
    $mine = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -like "$HotspotPrefix*" } | ForEach-Object { $_.IPAddress })
    if ($mine.Count -eq 0) { return @() }
    $ips = @(2..14 | ForEach-Object { "$HotspotPrefix$_" } | Where-Object { $mine -notcontains $_ })
    @($ips | ForEach-Object -Parallel {
        if (Test-Connection -TargetName $_ -Count 1 -TimeoutSeconds 1 -Quiet -ErrorAction SilentlyContinue) { $_ }
    } -ThrottleLimit 16)
}

function Get-QuestOnHotspot {
    # The Quest's adb serial (172.20.10.x:port) when it is on adb over the hotspot, else $null.
    # Tries the last address, then every live hotspot address on each known adb port.
    if (-not $script:Adb) { return $null }
    $onHotspot = { @(Get-OnlineQuestSerials | Where-Object { $_ -like "$HotspotPrefix*" }) | Select-Object -First 1 }
    $s = & $onHotspot
    if ($s) { return $s }
    $last = ''
    try { if (Test-Path -LiteralPath $LastAdbPath) { $last = (Get-Content -LiteralPath $LastAdbPath -Raw).Trim() } } catch {}
    if ($last -like "$HotspotPrefix*" -and $last -match '^\d{1,3}(\.\d{1,3}){3}:\d+$') {
        [void](Invoke-AdbQuick @('connect', $last) 3)
        $s = & $onHotspot
        if ($s) { return $s }
    }
    foreach ($ip in (Get-HotspotLiveHosts)) {
        foreach ($port in $script:QuestPorts) {
            $target = "${ip}:$port"
            if ($target -eq $last) { continue }
            if ((Invoke-AdbQuick @('connect', $target) 3) -match '(?i)\bconnected to\b') {
                $s = & $onHotspot
                if ($s) { return $s }
            }
        }
    }
    return $null
}

function Get-QuestElsewhere {
    # The Quest on adb but not over the hotspot: { Serial; Ssid } ('' = not on Wi-Fi), else $null.
    if (-not $script:Adb) { return $null }
    foreach ($s in (Get-OnlineQuestSerials | Where-Object { $_ -notlike "$HotspotPrefix*" })) {
        Add-QuestPort $s
        $st = Invoke-AdbQuick @('-s', $s, 'shell', 'cmd wifi status') 5
        $ssid = if ($st -match 'connected to "([^"]*)"') { $Matches[1] } else { '' }
        return [pscustomobject]@{ Serial = $s; Ssid = $ssid }
    }
    return $null
}

function Write-QuestElsewhere($Q) {
    $where = if ($Q.Ssid) { "on Wi-Fi '$($Q.Ssid)'" } else { 'not on Wi-Fi' }
    Write-Hs "Quest is $where ($($Q.Serial)), not the hotspot: it will not move by itself. In the headset: Wi-Fi > pick the iPhone." Yellow
}

function Get-PcHotspotWifi {
    # This PC's Wi-Fi state on the iPhone hotspot (Get-LoopSegmentsPcIphoneHotspotState) when its
    # Wi-Fi is on it, else $null. The USB tether does not count: it does not keep the SSID advertised.
    try {
        $s = Get-LoopSegmentsPcIphoneHotspotState
        if ($s.WifiIp) { return $s }
    } catch {}
    return $null
}

function Invoke-GoHome {
    # Quest joined: the Personal Hotspot screen is no longer needed (a joined client keeps the hotspot
    # advertised), so leave Settings for the Home Screen (DVT launch of SpringBoard, no kill).
    if ($NoGoHome) { return }
    $code = "import asyncio,sys; sys.path.insert(0, r'$PSScriptRoot'); from loopsegments_dvt import go_home; asyncio.run(go_home())"
    $r = Invoke-LoopSegmentsUsbPython -Runtime $rt -ArgumentList @('-c', $code) -TimeoutSec $LaunchTimeoutSec
    if ($r.Code -ne 0 -and -not $r.TimedOut) {
        Start-Sleep -Seconds 3   # lockdown can refuse for a moment right after a USB re-enumeration
        $r = Invoke-LoopSegmentsUsbPython -Runtime $rt -ArgumentList @('-c', $code) -TimeoutSec $LaunchTimeoutSec
    }
    if ($r.Code -eq 0) { Write-Hs 'Phone sent to the Home Screen (Personal Hotspot screen closed).' Green; return }
    Write-Hs "Home Screen step failed (ignored): $(($r.Lines | Select-Object -Last 1))" DarkYellow
}

function Invoke-Relaunch {
    # Only after the old-build fallback (Loop Segments relaunched with the link, then quit itself).
    if ($NoRelaunch -or -not $script:Restarted) { return }
    Write-Hs "Relaunching Loop Segments over USB (brings :8765 back)..."
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $r = Invoke-Timed (Get-LoopSegmentsPwshExe) @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $LaunchPs1) $RelaunchTimeoutSec
    } finally {
        $ErrorActionPreference = $prev
    }
    if ($r.Code -eq 0) { Write-Hs "Loop Segments relaunched." Green; return }
    if ($r.TimedOut) {
        Write-Hs "Loop Segments relaunch did not finish within ${RelaunchTimeoutSec}s (USB link stuck?): open it on the phone." Yellow
        return
    }
    $r.Lines | Select-Object -Last 4 | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }
    Write-Hs "Loop Segments relaunch failed (exit $($r.Code)): open it on the phone." Yellow
}

# ---------------------------------------------------------------------------

$script:Adb = Find-Adb
if (-not $script:Adb) { Write-Hs "adb not found: the Quest cannot be checked or waited for." DarkYellow }

$script:QuestPorts = [System.Collections.Generic.List[int]]::new()
try { if (Test-Path -LiteralPath $LastAdbPath) { Add-QuestPort ((Get-Content -LiteralPath $LastAdbPath -Raw).Trim()) } } catch {}
$elsewhere = Get-QuestElsewhere   # also learns the Quest's current adb port
try { $p = [int](Get-LoopSegmentsWindowsSettings).questAdbPort; if ($p -gt 0) { [void]$script:QuestPorts.Add($p) } } catch {}
$script:QuestPorts = [System.Collections.Generic.List[int]]@($script:QuestPorts | Select-Object -Unique)

$quest = Get-QuestOnHotspot
if ($quest -and -not $Force) {
    Write-Hs "Quest already on the hotspot ($quest) - Hotspot screen not needed." Green
    Exit-Hs 0
}
if (-not $Force) {
    # This PC's Wi-Fi on the hotspot: a joined client keeps iOS advertising it, so the Quest can find
    # it without the Settings screen. (The USB tether does not do that, so it does not count.)
    $pcHs = Get-PcHotspotWifi
    if ($pcHs) {
        Write-Hs "PC Wi-Fi is on the iPhone hotspot '$($pcHs.WifiProfile)' ($($pcHs.WifiIp)) - it stays advertised, Hotspot screen not needed." Green
        # A Quest on another network does not move by itself: name it (exit 5, as after the screen).
        if ($elsewhere) { Write-QuestElsewhere $elsewhere; Exit-Hs 5 }
        Exit-Hs 0
    }
}
if ($elsewhere) { Write-QuestElsewhere $elsewhere }

$rt = Get-LoopSegmentsPythonRuntime -RequirePymobiledevice3
if ($null -eq $rt) {
    Write-Hs 'No Python with pymobiledevice3.' Red
    Write-Host (Get-LoopSegmentsPythonInstallHint)
    Exit-Hs 1
}

Write-Hs "Opening the Personal Hotspot screen (shortcut '$ShortcutName' via Loop Segments)..." Cyan
$script:Restarted = $false
$sc = Invoke-LoopSegmentsShortcutLink -Runtime $rt -Name $ShortcutName -TimeoutSec $LaunchTimeoutSec -Log { param($m, $c) Write-Hs $m $c }
if ($sc.Code -ne 0) {
    $msg = $sc.Message
    if ($sc.TimedOut) { $msg += " $StuckUsbHint" }
    if ($sc.Code -eq 4) { $msg += ' Or open Settings > Personal Hotspot on the phone.' }
    Write-Hs $msg $(if ($sc.Code -eq 4) { 'Yellow' } else { 'Red' })
    Exit-Hs $sc.Code
}
$script:Restarted = ($sc.How -eq 'relaunch')
$how = if ($script:Restarted) { 'Loop Segments relaunched with the link; it quits itself' } else { 'the running Loop Segments opened it, no restart' }
Write-Hs "Personal Hotspot screen open ($how): the iPhone advertises its hotspot again (keep the phone unlocked)." Green

if ($QuestWaitSec -le 0 -or -not $script:Adb) {
    Invoke-Relaunch
    Exit-Hs 0
}

Write-Hs "Waiting up to ${QuestWaitSec}s for the Quest on adb over the hotspot (switch its Wi-Fi on / pick the iPhone)..."
$deadline = (Get-Date).AddSeconds($QuestWaitSec)
$quest = $null
$lastElsewhere = if ($elsewhere) { "$($elsewhere.Serial)|$($elsewhere.Ssid)" } else { '' }
$wentHome = $false
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 3
    $quest = Get-QuestOnHotspot
    if ($quest) { break }
    # This PC's Wi-Fi joined the hotspot: a joined client keeps it advertised, so the screen is no
    # longer needed. Home now (not after the Quest, whose Wi-Fi may be off for minutes); keep waiting.
    if (-not $wentHome) {
        $pcHs = Get-PcHotspotWifi
        if ($pcHs) {
            Write-Hs "PC Wi-Fi joined the iPhone hotspot '$($pcHs.WifiProfile)' ($($pcHs.WifiIp)) - it stays advertised; Home Screen now, still waiting for the Quest." Green
            Invoke-GoHome
            $wentHome = $true
        }
    }
    # Keep the screen open (you may switch in the headset), but say so when the Quest is elsewhere.
    $elsewhere = Get-QuestElsewhere
    $key = if ($elsewhere) { "$($elsewhere.Serial)|$($elsewhere.Ssid)" } else { '' }
    if ($elsewhere -and $key -ne $lastElsewhere) { Write-QuestElsewhere $elsewhere }
    $lastElsewhere = $key
}
if ($quest) {
    Write-Hs "Quest joined the hotspot ($quest)." Green
} elseif ($elsewhere) {
    $where = if ($elsewhere.Ssid) { "on Wi-Fi '$($elsewhere.Ssid)'" } else { 'not on Wi-Fi' }
    Write-Hs "Quest still $where after ${QuestWaitSec}s - pick the iPhone in the headset's Wi-Fi list (run this again if it no longer lists it)." Yellow
} else {
    Write-Hs "Quest not seen on adb within ${QuestWaitSec}s (asleep, Wi-Fi off, or joined with adb off)." Yellow
}

Invoke-Relaunch
if ($quest -and -not $wentHome) { Invoke-GoHome }
Exit-Hs $(if ($quest) { 0 } elseif ($elsewhere) { 5 } else { 3 })
