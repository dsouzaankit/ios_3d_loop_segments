# Entry may start under Windows PowerShell 5.1; re-launch with pwsh.
#Requires -Version 5.1
<#
.SYNOPSIS
  Turn on iPhone USB tethering (Personal Hotspot) when the phone is on USB.

.DESCRIPTION
  pymobiledevice3 / lockdown has no Personal Hotspot switch, so this goes through
  two one-time iPhone shortcuts:

    Shortcuts > + > "Set Personal Hotspot" (Turn On), then "Open URLs" prefs:root=INTERNET_TETHERING
                  > name it "Hotspot Screen On" (also used by usb\Open-IphoneHotspotScreen.ps1)
    "Hotspot Off Unless Held" (import link and steps: windows_tools README.md, Set-HotspotHold.ps1):
                  turns Hotspot off unless hotspot_hold.txt says a session on this PC still uses it

  (Other names: pass -ShortcutName / -OffShortcutName.)

  The script has Loop Segments open shortcuts://run-shortcut?name=Hotspot%20Screen%20On
  (usb\LoopSegmentsShortcutLink.ps1). Build 467+: Loop Segments is brought to the front without a
  restart and the running app opens the link (POST /open_url.json over the USB cable), so a running
  export carries on. Older builds: Loop Segments is relaunched with -openURL (it quits itself after),
  which kills a running export, so that fallback is skipped while one runs (exit 4).
  With Hotspot on, iOS adds the USB network interface and Windows brings up "Apple Mobile Device Ethernet" (172.20.10.x). The script waits for
  that adapter to get an IPv4, then sends the phone back to the Home Screen.

  A shortcut is only run when it is needed: to turn on, only when no tether is up after
  waiting -GraceSec (a phone whose Hotspot is already on brings the USB adapter up by itself
  in that time, so Loop Segments is not restarted for nothing); with -Off, only while the
  tether is up.

  On success the phone's tether IP (the adapter's gateway, normally 172.20.10.1) is saved
  as phoneLanHost in loop-segments-windows.json, and a DONE / FAILED summary is printed
  (PC adapter IP, phone IP, phoneLanHost change, whether the :8765 LAN page answers).
  A direct run then waits for Enter; -Watch prints the summary (with a beep) and keeps watching.

  The phone must be unlocked (USB launch fails on a locked phone).

  -Watch keeps running and does this each time an iPhone is plugged in.

  -Off does the reverse (the companion runs it on quit): if the PC is on the iPhone hotspot
  ("Apple Mobile Device Ethernet" up, or the PC's Wi-Fi on 172.20.10.0/28), it runs the
  "Hotspot Off Unless Held" shortcut, waits for both to go down, and goes Home. Not on the hotspot,
  or a session still holds it (hotspot_hold.txt has a time ahead) = nothing to do (exit 0). Still on
  after -WaitSec: the shortcut is run once more, since a hold released just before can take a moment
  to reach the phone through iCloud. phoneLanHost is left as it is. Once the hotspot is gone, Windows moves the PC's
  Wi-Fi to another saved network by itself (auto-connect); this script does not pick one.

.PARAMETER ShortcutName
  iPhone shortcut that turns Hotspot on: "Set Personal Hotspot" Turn On (default "Hotspot Screen On",
  which then opens the Personal Hotspot screen; the phone is sent Home once the tether is up).

.PARAMETER Off
  Turn Hotspot off instead (only when the PC is on the iPhone hotspot: USB tether or Wi-Fi).

.PARAMETER OffShortcutName
  -Off: shortcut that turns Hotspot off (default "Hotspot Off Unless Held"). With any other name
  hotspot_hold.txt is not checked, so a plain "Set Personal Hotspot" Turn Off shortcut always turns it off.

.PARAMETER WaitSec
  How long to wait for the tether adapter to come up (or, with -Off, go down) after
  running the shortcut (default 40).

.PARAMETER GraceSec
  Before running the shortcut, wait this long for the tether to come up by itself
  (Hotspot already on). Default 8; 0 = run the shortcut straight away.

.PARAMETER Watch
  Keep running; turn tethering on whenever an iPhone is newly plugged in.

.PARAMETER PollSec
  -Watch: seconds between USB checks (default 3).

.PARAMETER NoGoHome
  Leave the Shortcuts app in front instead of going to the Home Screen.

.PARAMETER UsbBackSec
  Turning Hotspot on or off drops the iPhone off USB for a few seconds. Before going Home, wait
  up to this long for it to be back on USB (default 30); not back = Home skipped. Build 470+ needs
  no USB step: the shortcut is opened with an x-callback back to Loop Segments, which then goes Home
  by itself (the USB Home below is only the fallback for older builds). A failed Home
  press (the drop can start after the shortcut returns) is retried, waiting for USB each time,
  until this runs out.

.PARAMETER NoWaitEnter
  Never wait for Enter before closing.

.PARAMETER LaunchTimeoutSec
  Stop a pymobiledevice3 step (the shortcut launch, the Home step, the USB check) that has not
  finished after this many seconds (default 60): a dead USB link (usbmux list = []) hangs it for good.

.EXITCODES
  0  Tether adapter up (already, or after the shortcut); -Off: hotspot down / PC was not on it / held
  1  Shortcut / launch failed, or adapter did not come up (-Off: go down) in time
  2  No USB iPhone
  4  Skipped: Loop Segments older than build 467 and an export is running (the relaunch would kill it)

.EXAMPLE
  .\Enable-IphoneTetheringViaUsb.ps1

.EXAMPLE
  .\Enable-IphoneTetheringViaUsb.ps1 -Watch

.EXAMPLE
  .\Enable-IphoneTetheringViaUsb.ps1 -Off
#>
[CmdletBinding()]
param(
    [string] $ShortcutName = 'Hotspot Screen On',
    [switch] $Off,
    [string] $OffShortcutName = 'Hotspot Off Unless Held',
    [int] $WaitSec = 40,
    [int] $GraceSec = 8,
    [switch] $Watch,
    [int] $PollSec = 3,
    [switch] $NoGoHome,
    [switch] $NoWaitEnter,
    [int] $LaunchTimeoutSec = 60,
    [int] $UsbBackSec = 30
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

$WindowsLib = Join-Path (Split-Path -Parent $PSScriptRoot) "lib\LoopSegments-Windows.ps1"
if (-not (Test-Path -LiteralPath $WindowsLib)) {
    throw "Missing $WindowsLib"
}
. $WindowsLib

$OpenPy = Join-Path $PSScriptRoot 'Open-LinkViaLoopSegments.py'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Get-LoopSegmentsWifi.ps1')
. (Join-Path $PSScriptRoot 'LoopSegmentsShortcutLink.ps1')
$TetherAdapterMatch = 'Apple Mobile Device Ethernet*'

function Write-Tether([string] $Message, [string] $Color = 'Gray') {
    Write-Host "[tether] $Message" -ForegroundColor $Color
}

function Wait-EnterToClose {
    if ($NoWaitEnter -or $Watch) { return }
    Write-Host ""
    Write-Host "Press Enter to close..." -ForegroundColor Yellow
    [void](Read-Host)
}

function Get-TetherState {
    # Returns $null (no adapter), or { Name; Status; IPv4 } (IPv4 '' until DHCP is done).
    $ad = Get-NetAdapter -ErrorAction SilentlyContinue |
        Where-Object { $_.InterfaceDescription -like $TetherAdapterMatch } |
        Select-Object -First 1
    if ($null -eq $ad) { return $null }
    $ip = ''
    if ($ad.Status -eq 'Up') {
        $addr = Get-NetIPAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -notlike '169.254.*' } |
            Select-Object -First 1
        if ($addr) { $ip = $addr.IPAddress }
    }
    $gw = ''
    if ($ip) {
        # The phone is the tether network's gateway (normally 172.20.10.1).
        $route = Get-NetRoute -InterfaceIndex $ad.ifIndex -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($route -and $route.NextHop -ne '0.0.0.0') { $gw = [string]$route.NextHop }
    }
    [pscustomobject]@{ Name = $ad.Name; Status = [string]$ad.Status; IPv4 = $ip; PhoneIp = $gw }
}

function Complete-Tethering($State, [string] $How) {
    # Save the phone's tether IP as phoneLanHost and print a summary. Returns 0.
    $phoneIp = if ($State.PhoneIp) { $State.PhoneIp } else { '172.20.10.1' }
    $saved = ''
    try {
        Initialize-LoopSegmentsWindowsConfig
        $settings = Get-LoopSegmentsWindowsSettings
        $old = [string]$settings.phoneLanHost
        if ($old -ne $phoneIp) {
            $settings.phoneLanHost = $phoneIp
            Save-LoopSegmentsWindowsSettings -Settings $settings -Quiet
            $saved = "updated ($(if ($old) { $old } else { 'empty' }) -> $phoneIp)"
        } else {
            $saved = 'already set'
        }
        if ([string]$settings.phoneLanHostSource -eq 'usb') {
            $saved += "; NOTE phoneLanHostSource=usb, so the companion replaces it with the phone's Wi-Fi IP at start"
        }
    } catch {
        $saved = "NOT saved: $($_.Exception.Message)"
    }
    $port = 8765
    try { $port = Get-LoopSegmentsLanPort } catch {}
    $lan = 'not answering (Loop Segments LAN page not running?)'
    try {
        if (Test-LoopSegmentsLanHttpLooksLikeApp -HostName $phoneIp -Port $port) { $lan = 'answering' }
    } catch {}

    [console]::Beep(880, 150)
    Write-Host ''
    Write-Host '==================== iPhone USB tethering: DONE ====================' -ForegroundColor Green
    Write-Host "  How:          $How"
    Write-Host "  PC adapter:   '$($State.Name)'  $($State.IPv4)"
    Write-Host "  Phone IP:     $phoneIp"
    Write-Host "  phoneLanHost: $saved  ($(Get-LoopSegmentsWindowsConfigPath))"
    Write-Host "  LAN page:     http://${phoneIp}:$port/  $lan"
    Write-Host '=====================================================================' -ForegroundColor Green
    return 0
}

function Write-TetherFailed([string] $Why) {
    Write-Host ''
    Write-Host '=================== iPhone USB tethering: FAILED ===================' -ForegroundColor Red
    Write-Host "  $Why"
    Write-Host '  phoneLanHost: unchanged'
    Write-Host '=====================================================================' -ForegroundColor Red
}

function Wait-TetherUp([int] $Seconds, [switch] $Quiet) {
    # Poll until the adapter has an IPv4; returns the state or $null.
    $deadline = (Get-Date).AddSeconds([Math]::Max(1, $Seconds))
    $shown = ''
    while ((Get-Date) -lt $deadline) {
        $s = Get-TetherState
        if ($s -and $s.Status -eq 'Up' -and $s.IPv4) { return $s }
        if (-not $Quiet) {
            $now = if ($null -eq $s) { 'no adapter yet' } else { "'$($s.Name)' $($s.Status), waiting for DHCP" }
            if ($now -ne $shown) { Write-Tether $now DarkGray; $shown = $now }
        }
        Start-Sleep -Seconds 1
    }
    return $null
}

function Get-UsbIphoneSerials {
    # Plugged-in iPhones per Windows PnP (cheap; no Python). Apple VID 05AC, iPhone PIDs 12xx,
    # composite device only (no &MI_ interface entries).
    @(Get-CimInstance Win32_PnPEntity -Filter "DeviceID LIKE 'USB\\VID_05AC&PID_12%'" -ErrorAction SilentlyContinue |
        Where-Object { $_.DeviceID -notmatch '&MI_' -and $_.Status -eq 'OK' } |
        ForEach-Object { ($_.DeviceID -split '\\')[-1] } |
        Sort-Object -Unique)
}

function Wait-UsbIphoneBack {
    # Turning Hotspot on/off drops the iPhone off USB for a few seconds (usbmux re-enumerates it).
    # Returns $true once usbmuxd lists a USB iPhone again, $false after -UsbBackSec.
    $deadline = (Get-Date).AddSeconds([Math]::Max(1, $UsbBackSec))
    $waited = $false
    while ($true) {
        if ($null -ne (Get-UsbIphone)) {
            if ($waited) { Write-Tether 'iPhone is back on USB.' DarkGray }
            return $true
        }
        if ((Get-Date) -ge $deadline) { return $false }
        if (-not $waited) {
            Write-Tether "iPhone dropped off USB (Hotspot change) - waiting up to ${UsbBackSec}s for it to come back before Home..." DarkGray
            $waited = $true
        }
        Start-Sleep -Seconds 2
    }
}

function Invoke-GoHome {
    if ($NoGoHome) { return }
    if ($script:AppGoesHome) {
        # Build 470+: Shortcuts reopens Loop Segments when the shortcut ends, and the app goes Home itself.
        Write-Tether 'Home: Loop Segments goes to the Home Screen itself when the shortcut ends (no USB step).' DarkGray
        return
    }
    # The drop off USB can start only after the shortcut returns: the iPhone is still listed, then
    # the Home press fails with NoDeviceConnectedError (2026-12-03 23:28: phone left on All
    # Shortcuts). So retry until -UsbBackSec runs out, waiting for USB again before each try.
    $code = "import asyncio,sys; sys.path.insert(0, r'$PSScriptRoot'); from loopsegments_dvt import go_home; asyncio.run(go_home())"
    $deadline = (Get-Date).AddSeconds([Math]::Max(1, $UsbBackSec))
    $tries = 0
    $r = $null
    while ($true) {
        if (-not (Wait-UsbIphoneBack)) {
            Write-Tether "iPhone not back on USB within ${UsbBackSec}s - Home skipped (Shortcuts stays in front)." DarkYellow
            return
        }
        $tries++
        $r = Invoke-LoopSegmentsUsbPython -Runtime $script:rt -ArgumentList @('-c', $code) -TimeoutSec $LaunchTimeoutSec
        if ($r.Code -eq 0) {
            if ($tries -gt 1) { Write-Tether "Home Screen step OK (try $tries)." DarkGray }
            return
        }
        if ($r.TimedOut -or (Get-Date) -ge $deadline) { break }
        # Dropping off USB, or just back and lockdown still refuses for a moment.
        Write-Tether "Home Screen step failed (try $tries): $(($r.Lines | Select-Object -Last 1)) - retrying..." DarkGray
        Start-Sleep -Seconds 3
    }
    Write-Tether "Home Screen step failed after $tries tries (ignored; Shortcuts stays in front): $(($r.Lines | Select-Object -Last 1))" DarkYellow
}

function Get-UsbIphone {
    # First USB iPhone per usbmuxd, or $null.
    $list = Invoke-LoopSegmentsUsbPython -Runtime $script:rt -ArgumentList @('-m', 'pymobiledevice3', 'usbmux', 'list') -TimeoutSec $LaunchTimeoutSec
    if ($list.TimedOut) { Write-Tether "usbmux list did not answer within ${LaunchTimeoutSec}s. $StuckUsbHint" Red }
    $devices = @()
    try { $devices = @(($list.Lines -join "`n") | ConvertFrom-Json) } catch { $devices = @() }
    @($devices | Where-Object { $_.ConnectionType -eq 'USB' }) | Select-Object -First 1
}

function Invoke-ShortcutViaLoopSegments([string] $Name) {
    # Runs an iPhone shortcut through Loop Segments (usb\LoopSegmentsShortcutLink.ps1). Returns
    # { Code; Message }: 0 ok, 1 failed, 2 no USB iPhone, 4 skipped (export running, old build).
    # Build 467+: the running app opens the link, no restart. Older builds: relaunch with the link.
    Write-Tether "Running shortcut '$Name' via Loop Segments..."
    $r = Invoke-LoopSegmentsShortcutLink -Runtime $script:rt -Name $Name -TimeoutSec $LaunchTimeoutSec -ThenHome:(-not $NoGoHome) -Log { param($m, $c) Write-Tether $m $c }
    $script:AppGoesHome = ($r.Code -eq 0 -and $r.PSObject.Properties['AppGoesHome'] -and [bool]$r.AppGoesHome)
    if ($r.Code -eq 0) {
        $how = if ($r.How -eq 'running') { 'the running app opened it (no restart)' } else { 'Loop Segments relaunched with the link (it quits itself)' }
        if ($script:AppGoesHome) { $how += '; it goes Home when the shortcut ends' }
        Write-Tether "Shortcut '$Name' opened: $how." DarkGray
        return $r
    }
    if ($r.TimedOut) { $r.Message = "$($r.Message) $StuckUsbHint" }
    return $r
}

function Get-HotspotHoldUntil {
    # The time in hotspot_hold.txt (windows_tools\Set-HotspotHold.ps1) if it is still ahead, else $null.
    $file = if ($env:WINDOWS_TOOLS_HOTSPOT_HOLD_FILE) { $env:WINDOWS_TOOLS_HOTSPOT_HOLD_FILE }
    else { Join-Path $env:USERPROFILE 'iCloudDrive\iCloud~is~workflow~my~workflows\hotspot_hold.txt' }
    try { $text = [IO.File]::ReadAllText($file).Trim() } catch { return $null }
    $until = [datetime]::MinValue
    $ok = [datetime]::TryParseExact($text, 'yyyyMMddHHmm', [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::None, [ref]$until)
    if ($ok -and $until -gt (Get-Date)) { return $until }
    return $null
}

function Disable-Tethering {
    # Turn Hotspot off if the PC is on the iPhone hotspot (USB tether or Wi-Fi). Returns 0 / 1 / 2 / 4.
    $h = Get-LoopSegmentsPcIphoneHotspotState
    if (-not $h.Any) {
        Write-Tether 'Not on the iPhone hotspot (no USB tether, Wi-Fi not on 172.20.10.x) - nothing to turn off.' Green
        return 0
    }
    $on = @()
    if ($h.WifiIp) { $on += "Wi-Fi '$($h.WifiProfile)' $($h.WifiIp)" }
    if ($h.UsbUp) { $on += "USB tether $($h.UsbIp)" }
    if ($OffShortcutName -eq 'Hotspot Off Unless Held') {
        $until = Get-HotspotHoldUntil
        if ($until) {
            Write-Tether "On the iPhone hotspot ($($on -join ', ')), but a session still holds it (until $($until.ToString('HH:mm')), renewed while it runs) - left on. Who: windows_tools\Set-HotspotHold.ps1" Yellow
            return 0
        }
    }
    Write-Tether "On the iPhone hotspot ($($on -join ', ')) - turning Personal Hotspot off..."
    if ($null -eq (Get-UsbIphone)) {
        Write-Tether 'On the hotspot but usbmuxd sees no USB iPhone - skipped.' Yellow
        return 2
    }
    foreach ($try in 1, 2) {
        $sc = Invoke-ShortcutViaLoopSegments $OffShortcutName
        if ($sc.Code -ne 0) {
            Write-Tether $sc.Message $(if ($sc.Code -eq 4) { 'Yellow' } else { 'Red' })
            return $(if ($sc.Code -in 2, 4) { $sc.Code } else { 1 })
        }
        $deadline = (Get-Date).AddSeconds([Math]::Max(5, $WaitSec))
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Seconds 1
            if (-not (Get-LoopSegmentsPcIphoneHotspotState).Any) {
                Invoke-GoHome
                Write-Tether "Personal Hotspot off (shortcut '$OffShortcutName'); the PC is off the hotspot (Windows picks the next saved Wi-Fi)." Green
                return 0
            }
        }
        # A hold released just before may not have reached the phone through iCloud yet.
        if ($try -eq 1) { Write-Tether "Still on the hotspot after ${WaitSec}s - running the shortcut once more..." DarkYellow }
    }
    Write-Tether "PC still on the iPhone hotspot after running '$OffShortcutName' twice. Check the shortcut, and that hotspot_hold.txt on the phone (Files > iCloud Drive > Shortcuts) says 0." Red
    Invoke-GoHome
    return 1
}

function Enable-Tethering {
    # One attempt. Returns an exit code (0 / 1 / 2).
    $s = Get-TetherState
    if ($s -and $s.Status -eq 'Up' -and $s.IPv4) {
        return (Complete-Tethering $s 'already tethered')
    }
    # Hotspot already on: the adapter shows up by itself a few seconds after plug-in.
    # Wait for that first, so Loop Segments is not restarted for nothing.
    if ($GraceSec -gt 0) {
        Write-Tether "Waiting up to ${GraceSec}s for the tether to come up by itself..."
        $s = Wait-TetherUp -Seconds $GraceSec -Quiet
        if ($s) { return (Complete-Tethering $s 'Hotspot was already on') }
    }

    $usb = Get-UsbIphone
    if ($null -eq $usb) {
        if (@(Get-UsbIphoneSerials).Count -gt 0) {
            # Windows has the phone on USB but usbmuxd lists nothing: AMDS is wedged, not unplugged.
            Write-TetherFailed "Windows sees the iPhone on USB but usbmux lists none. $StuckUsbHint"
        } else {
            Write-TetherFailed 'No iPhone on USB (plug in, unlock, Trust this computer).'
        }
        return 2
    }
    Write-Tether "iPhone on USB: $($usb.DeviceName) (iOS $($usb.ProductVersion))"

    $sc = Invoke-ShortcutViaLoopSegments $ShortcutName
    if ($sc.Code -ne 0) {
        Write-TetherFailed $sc.Message
        return $(if ($sc.Code -in 2, 4) { $sc.Code } else { 1 })
    }

    $s = Wait-TetherUp -Seconds ([Math]::Max(5, $WaitSec))
    if ($s) {
        Invoke-GoHome
        return (Complete-Tethering $s "shortcut '$ShortcutName'")
    }

    Write-TetherFailed "Tether adapter did not come up within ${WaitSec}s after running '$ShortcutName'."
    Write-Host @"
  Check on the iPhone:
   - Shortcuts has a shortcut named '$ShortcutName' with "Set Personal Hotspot" (Turn On)
     (run it once by hand; allow it if iOS asks).
   - Settings > Personal Hotspot works with your carrier plan.
  On the PC: "Apple Mobile Device Ethernet" needs Apple's driver (iTunes / Apple Devices).
"@ -ForegroundColor Yellow
    return 1
}

# ---------------------------------------------------------------------------

$script:AppGoesHome = $false
$script:rt = Get-LoopSegmentsPythonRuntime -RequirePymobiledevice3
if ($null -eq $script:rt) {
    Write-Tether 'No Python with pymobiledevice3.' Red
    Write-Host (Get-LoopSegmentsPythonInstallHint)
    Wait-EnterToClose
    exit 1
}
if (-not (Test-Path -LiteralPath $OpenPy)) {
    throw "Missing $OpenPy"
}

if ($Off) {
    $code = Disable-Tethering
    Wait-EnterToClose
    exit $code
}

if (-not $Watch) {
    $code = Enable-Tethering
    Wait-EnterToClose
    exit $code
}

Write-Tether "Watching for an iPhone on USB (every ${PollSec}s; Ctrl+C to stop)..." Cyan
$seen = @{}       # serial -> $true while plugged in
$lastTry = @{}    # serial -> time of the last attempt (Hotspot on re-enumerates the USB device)
$cooldown = [TimeSpan]::FromSeconds([Math]::Max(60, $WaitSec + 20))
while ($true) {
    $now = Get-UsbIphoneSerials
    foreach ($serial in $now) {
        if ($seen.ContainsKey($serial)) { continue }
        $seen[$serial] = $true
        if ($lastTry.ContainsKey($serial) -and ((Get-Date) - $lastTry[$serial]) -lt $cooldown) { continue }
        Write-Tether "iPhone plugged in ($serial)." Cyan
        $lastTry[$serial] = Get-Date
        [void](Enable-Tethering)
    }
    foreach ($serial in @($seen.Keys)) {
        if ($now -notcontains $serial) {
            $seen.Remove($serial)
            Write-Tether "iPhone unplugged ($serial)." DarkGray
        }
    }
    Start-Sleep -Seconds ([Math]::Max(1, $PollSec))
}
