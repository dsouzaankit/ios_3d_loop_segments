# Entry may start under Windows PowerShell 5.1; re-launch with pwsh.
#Requires -Version 5.1
<#
.SYNOPSIS
  Bring up the network that the saved phoneLanHost points at: phone LAN Wi-Fi (10.0.100.x) or
  the iPhone's Personal Hotspot over the PC's Wi-Fi (172.20.10.1). Any other phoneLanHost is used as it is.

.DESCRIPTION
  Run by the companion at start-up, before lan_config.json is written. It reads phoneLanHost from
  loop-segments-windows.json (the value left by the last session) and:

   - 10.0.100.x (the /24 of -WifiApHost, 10.0.100.2): this PC's Wi-Fi joins the phone LAN AP.
     Already on that /24: nothing to do. Otherwise it scans, then connects the saved profile
     matching -WifiProfileMatch ("5pmY"; the 5 GHz one first) with netsh, rescanning when netsh
     says "not available", for up to -ConnectWaitSec. If no profile gets an IP there, the PC goes
     back to the Wi-Fi it was on. Whether the AP answers (ping, else tcp/23 or tcp/80) is reported.
   - 172.20.10.x (iPhone Personal Hotspot, 172.20.10.0/28): this PC's Wi-Fi joins the hotspot
     (lib\Get-LoopSegmentsWifi.ps1). Its saved profile is the one named like the USB iPhone
     (usbmux DeviceName; ' and U+2019 count as the same), else one containing pcWifiIphoneHotspot
     ("iPhone"). Already on it: nothing to do. SSID in range (Hotspot already on): netsh connect.
     Otherwise usb\Open-IphoneHotspotScreen.ps1 runs in the background (hidden; the "Hotspot
     Screen On" shortcut: Hotspot on, then its Settings screen, which keeps iOS advertising the
     SSID until a client joins; the phone goes Home as soon as this PC's Wi-Fi joins, and the
     script then waits up to -HotspotScreenQuestWaitSec for the Quest). Meanwhile this script
     scans for up to -HotspotInRangeSec for the SSID, then netsh connect and up to -ConnectWaitSec
     for a 172.20.10.x address. The SSID in range is the proof Hotspot is on (a carrier may block
     it). The USB tether ("Apple Mobile Device Ethernet") is not used: after the iPhone
     re-enumerates (re-Trust, replug) it often stays "Disconnected" with Hotspot on.
     hotspotScreenOnTetherStart = false: no shortcut; only a hotspot that is already on is joined.
   - Anything else: nothing is done. Empty: nothing either; the companion then looks for the phone
     on the network this PC is on.

  loop-segments-windows.json is never changed by this script: if anything rewrote it during the
  hotspot step, it is put back exactly as it was. A failed switch does not try the other network.

.PARAMETER WifiApHost
  The phone LAN AP (default 10.0.100.2). Its /24 is the phone LAN.

.PARAMETER WifiProfileMatch
  Wildcard text in the saved Wi-Fi profile name of that AP (default 5pmY). Ignored with -WifiProfile.

.PARAMETER WifiProfile
  Exact saved Wi-Fi profile to connect (default: matches of -WifiProfileMatch, 5 GHz first).

.PARAMETER ConnectWaitSec
  Seconds to wait for an IPv4 after connecting a profile: on the AP's /24, or 172.20.10.x on the
  iPhone hotspot (default 25).

.PARAMETER HotspotInRangeSec
  After starting the "Hotspot Screen On" shortcut, seconds to wait for the iPhone hotspot's SSID
  to be in range (default 60: the shortcut launch over USB alone can take ~20 s).

.PARAMETER HotspotScreenQuestWaitSec
  The background usb\Open-IphoneHotspotScreen.ps1's wait for the Quest on adb over the hotspot
  (default 90). The phone goes Home as soon as this PC's Wi-Fi joins, whatever this is.

.PARAMETER NoWaitEnter
  Never wait for Enter before closing.

.EXITCODES
  0  phoneLanHost is on the phone LAN Wi-Fi and the PC is on it
  3  phoneLanHost is the iPhone hotspot and the PC's Wi-Fi is on it
  4  phoneLanHost is something else: nothing done
  1  The Wi-Fi join or the "Hotspot Screen On" shortcut failed (phoneLanHost unchanged)

.EXAMPLE
  .\lan\Select-LoopSegmentsPhoneNetwork.ps1
#>
[CmdletBinding()]
param(
    [string] $WifiApHost = '10.0.100.2',
    [string] $WifiProfileMatch = '5pmY',
    [string] $WifiProfile = '',
    [int] $ConnectWaitSec = 25,
    [int] $HotspotInRangeSec = 60,
    [int] $HotspotScreenQuestWaitSec = 90,
    [switch] $NoWaitEnter
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$PwshHelper = Join-Path (Split-Path -Parent $PSScriptRoot) "lib\Get-LoopSegmentsPwsh.ps1"
if (-not (Test-Path -LiteralPath $PwshHelper)) {
    throw "Missing $PwshHelper"
}
. $PwshHelper
Ensure-LoopSegmentsPwshHost -ScriptPath $PSCommandPath -BoundParameters $PSBoundParameters

$WindowsDir = Split-Path -Parent $PSScriptRoot
. (Join-Path $WindowsDir "lib\LoopSegments-Windows.ps1")
. (Join-Path $WindowsDir "lib\Get-LoopSegmentsWifi.ps1")

$HotspotScreenPs1 = Join-Path $WindowsDir "usb\Open-IphoneHotspotScreen.ps1"
$HotspotScreenLog = Join-Path $env:TEMP 'loopsegments-hotspot-screen-start.log'

function Start-HotspotScreen {
    # Turn Hotspot on and show its Settings screen ("Hotspot Screen On", usb\Open-IphoneHotspotScreen.ps1),
    # hidden, in the background: iOS keeps advertising the SSID while that screen is open, so this PC's
    # scan finds it; the script sends the phone Home as soon as this PC's Wi-Fi joins. No relaunch: the
    # companion's USB launch opens Loop Segments again just after. Output: $HotspotScreenLog.
    # Returns the process, or $null.
    if (-not (Test-Path -LiteralPath $HotspotScreenPs1)) { Write-Net "Missing $HotspotScreenPs1" Red; return $null }
    $args2 = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$HotspotScreenPs1`"", '-NoWaitEnter',
        '-QuestWaitSec', "$([Math]::Max(0, $HotspotScreenQuestWaitSec))", '-NoRelaunch')
    try {
        $p = Start-Process -FilePath (Get-LoopSegmentsPwshExe) -ArgumentList $args2 -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput $HotspotScreenLog -RedirectStandardError "$HotspotScreenLog.err"
        [void]$p.Handle   # keeps ExitCode readable after it exits
        return $p
    } catch {
        Write-Net "Hotspot screen: $($_.Exception.Message)" Red
        return $null
    }
}

function Write-HotspotScreenLog {
    # The background script's lines so far, stdout then stderr (its window is hidden).
    foreach ($f in @($HotspotScreenLog, "$HotspotScreenLog.err")) {
        try {
            foreach ($l in @(Get-Content -LiteralPath $f -ErrorAction Stop)) {
                if ($l.Trim()) { Write-Net "  $($l.Trim())" DarkGray }
            }
        } catch {}
    }
}

function Write-Net([string] $Message, [string] $Color = 'Gray') {
    Write-Host "[net] $Message" -ForegroundColor $Color
}

function Exit-Net([int] $Code) {
    if (-not $NoWaitEnter) {
        Write-Host ""
        Write-Host "Press Enter to close..." -ForegroundColor Yellow
        [void](Read-Host)
    }
    exit $Code
}

function Test-InSubnet([string] $Ip, [string] $Net, [int] $Prefix) {
    try {
        $a = [System.Net.IPAddress]::Parse($Ip.Trim()).GetAddressBytes()
        $b = [System.Net.IPAddress]::Parse($Net.Trim()).GetAddressBytes()
    } catch { return $false }
    if ($a.Length -ne 4 -or $b.Length -ne 4) { return $false }
    $toU = { param($x) ([uint64]$x[0] -shl 24) -bor ([uint64]$x[1] -shl 16) -bor ([uint64]$x[2] -shl 8) -bor [uint64]$x[3] }
    $all = [uint64][uint32]::MaxValue
    $mask = ($all -shl (32 - $Prefix)) -band $all
    return (((& $toU $a) -band $mask) -eq ((& $toU $b) -band $mask))
}

function Test-ApAnswers {
    # Ping first; some APs drop ICMP, so tcp/23 (telnet, used by the restart scripts) or tcp/80.
    try {
        if (Test-Connection -TargetName $WifiApHost -Count 2 -TimeoutSeconds 1 -Quiet -ErrorAction SilentlyContinue) { return 'ping' }
    } catch {}
    foreach ($port in 23, 80) {
        $c = [System.Net.Sockets.TcpClient]::new()
        try {
            if ($c.ConnectAsync($WifiApHost, $port).Wait(1500) -and $c.Connected) { return "tcp/$port" }
        } catch {} finally { $c.Dispose() }
    }
    return ''
}

function Get-ApProfiles {
    $wifi = Get-LoopSegmentsWifiState
    if ($WifiProfile) { return @($wifi.Profiles | Where-Object { $_ -eq $WifiProfile }) }
    $m = @($wifi.Profiles | Where-Object { $_ -like "*$WifiProfileMatch*" })
    # 5 GHz first: the 2.4 GHz twin is slower for phone LAN copies.
    return @(@($m | Where-Object { $_ -match '(?i)5\s*g' }) + @($m | Where-Object { $_ -notmatch '(?i)5\s*g' }))
}

function Connect-ApWifi {
    # Returns the PC's IPv4 on the AP's /24 once connected, else ''. Restores the previous Wi-Fi on failure.
    $ip = Get-LoopSegmentsPcIpv4OnSubnet -HostIp $WifiApHost -PrefixLength 24
    if ($ip) { Write-Net "PC already on the phone LAN ($ip)."; return $ip }

    $profiles = @(Get-ApProfiles)
    if ($profiles.Count -eq 0) {
        Write-Net "No saved Wi-Fi profile matching '$(if ($WifiProfile) { $WifiProfile } else { "*$WifiProfileMatch*" })'." Yellow
        return ''
    }
    $before = (Get-LoopSegmentsWifiState).Current
    Write-Net "Scanning Wi-Fi..."
    if (Request-LoopSegmentsWifiScan) { Start-Sleep -Seconds 4 }
    foreach ($p in $profiles) {
        Write-Net "Connecting Wi-Fi to '$p' (want an IP on $WifiApHost /24, up to ${ConnectWaitSec}s)..."
        $until = (Get-Date).AddSeconds([Math]::Max(5, $ConnectWaitSec))
        $accepted = $false
        $refusal = ''
        while ((Get-Date) -lt $until) {
            if (-not $accepted) {
                $out = (Invoke-LoopSegmentsNetsh wlan connect "name=$p") -join ' '
                if ($out -match '(?i)completed successfully') {
                    $accepted = $true
                } else {
                    # Not in the scan cache yet (5 GHz APs often missing): rescan and retry.
                    $refusal = $out.Trim()
                    [void](Request-LoopSegmentsWifiScan)
                    Start-Sleep -Seconds 3
                    continue
                }
            }
            Start-Sleep -Seconds 2
            $ip = Get-LoopSegmentsPcIpv4OnSubnet -HostIp $WifiApHost -PrefixLength 24
            if ($ip) { Write-Net "PC is on '$p' ($ip)." Green; return $ip }
        }
        if ($accepted) { Write-Net "  '$p' connected but gave no IP on that /24." DarkGray }
        elseif ($refusal) { Write-Net "  '$p' not in range: $refusal" DarkGray }
    }
    if ($before -and $profiles -notcontains $before) {
        Write-Net "Going back to Wi-Fi '$before'." DarkGray
        [void](Invoke-LoopSegmentsNetsh wlan connect "name=$before")
    }
    return ''
}

# ---------------------------------------------------------------------------

Initialize-LoopSegmentsWindowsConfig
$ConfigPath = Get-LoopSegmentsWindowsConfigPath
$phoneHost = ([string](Get-LoopSegmentsWindowsSettings).phoneLanHost).Trim()
$port = 8765
try { $port = Get-LoopSegmentsLanPort } catch {}

if ($phoneHost -and (Test-InSubnet $phoneHost $WifiApHost 24)) {
    Write-Net "phoneLanHost $phoneHost is on the phone LAN Wi-Fi - joining AP $WifiApHost ..." Cyan
    $pcIp = Connect-ApWifi
    if (-not $pcIp) {
        Write-Net "Could not join the phone LAN Wi-Fi - continuing with phoneLanHost $phoneHost." Yellow
        Exit-Net 1
    }
    $how = Test-ApAnswers
    if ($how) { Write-Net "AP $WifiApHost answers ($how)." Green }
    else { Write-Net "AP $WifiApHost does not answer ping / tcp 23 / tcp 80 (PC is on $pcIp)." Yellow }
    $lan = 'not answering yet'
    try { if (Test-LoopSegmentsLanHttpLooksLikeApp -HostName $phoneHost -Port $port) { $lan = 'answering' } } catch {}
    Write-Net "Using Wi-Fi. LAN page http://${phoneHost}:$port/ $lan" Green
    Exit-Net 0
}

if ($phoneHost -and (Test-InSubnet $phoneHost '172.20.10.0' 28)) {
    # The iPhone is 172.20.10.1 over Wi-Fi as well as over the USB tether, so phoneLanHost stays as it is.
    Write-Net "phoneLanHost $phoneHost is the iPhone hotspot - joining its Wi-Fi..." Cyan
    $snapshot = if (Test-Path -LiteralPath $ConfigPath) { [System.IO.File]::ReadAllBytes($ConfigPath) } else { $null }
    $nameMatch = 'iPhone'
    try { $nameMatch = [string](Get-LoopSegmentsWindowsSettings).pcWifiIphoneHotspot } catch {}
    # The hotspot's SSID is the iPhone's name. Read it before the shortcut: turning Hotspot on drops
    # the phone off USB for a few seconds. A locked / untrusted phone gives none: name match only.
    $names = @(Get-LoopSegmentsUsbIphoneNames)
    if ($names.Count -gt 0) { Write-Net "iPhone on USB: $($names -join ', ')" DarkGray }
    else { Write-Net "usbmux lists no iPhone (locked / not trusted?) - hotspot profile by name match '$nameMatch'." DarkGray }
    $log = { param($m, $c) Write-Net $m $(if ($c) { $c } else { 'Gray' }) }

    # Already on it, or Hotspot already on (its SSID in range): no shortcut needed.
    $r = Connect-LoopSegmentsPcWifiToIphone -DeviceNames $names -NameMatch $nameMatch -InRangeWaitSec 0 -WaitSec $ConnectWaitSec -Log $log
    if (-not $r.Ip -and @($r.Profiles).Count -gt 0 -and -not $r.InRange) {
        $on = $true
        try { $on = [bool](Get-LoopSegmentsWindowsSettings).hotspotScreenOnTetherStart } catch {}
        if (-not $on) {
            $r.Message += ' hotspotScreenOnTetherStart = false: the shortcut is not run.'
        } else {
            Write-Net "Hotspot not in range - turning it on with its Settings screen (shortcut 'Hotspot Screen On', in the background)..." Cyan
            $hs = Start-HotspotScreen
            if ($hs) {
                # Scan until the SSID shows (or the shortcut fails: no phone, locked, old build busy).
                $until = (Get-Date).AddSeconds([Math]::Max(10, $HotspotInRangeSec))
                $failed = $false
                while ((Get-Date) -lt $until) {
                    $r = Connect-LoopSegmentsPcWifiToIphone -DeviceNames $names -NameMatch $nameMatch -InRangeWaitSec 0 -WaitSec $ConnectWaitSec -Log $log
                    if ($r.Ip -or $r.InRange) { break }
                    if ($hs.HasExited -and $hs.ExitCode -in 1, 2, 4) { $failed = $true; break }
                    Start-Sleep -Seconds 2
                }
                if (-not $r.Ip) {
                    if ($failed) { $r.Message = "the 'Hotspot Screen On' shortcut failed (exit $($hs.ExitCode))." }
                    elseif (-not $r.InRange) { $r.Message = "the iPhone hotspot did not come into range within ${HotspotInRangeSec}s (carrier blocks Hotspot, or the shortcut is slow)." }
                }
                Write-HotspotScreenLog
            }
        }
    }
    if ($null -ne $snapshot) {
        $now = if (Test-Path -LiteralPath $ConfigPath) { [System.IO.File]::ReadAllBytes($ConfigPath) } else { $null }
        if ($null -eq $now -or -not [System.Linq.Enumerable]::SequenceEqual([byte[]]$now, [byte[]]$snapshot)) {
            [System.IO.File]::WriteAllBytes($ConfigPath, $snapshot)
            Write-Net "Restored $ConfigPath to how it was." DarkGray
        }
    }
    if ($r.Ip) {
        $how = if ($r.Already) { 'already on it' } else { 'joined' }
        Write-Net "PC Wi-Fi is on the iPhone hotspot '$($r.Profile)' ($($r.Ip), $how); not using the USB tether (Apple Mobile Device Ethernet)." Green
        $lan = 'not answering yet'
        try { if (Test-LoopSegmentsLanHttpLooksLikeApp -HostName $phoneHost -Port $port) { $lan = 'answering' } } catch {}
        Write-Net "Using the iPhone hotspot. LAN page http://${phoneHost}:$port/ $lan" Green
        Exit-Net 3
    }
    Write-Net "Could not join the iPhone hotspot Wi-Fi: $($r.Message) Continuing with phoneLanHost $phoneHost." Yellow
    Exit-Net 1
}

if (-not $phoneHost) {
    Write-Net "phoneLanHost is empty - staying on this PC's current network; the companion looks for the phone there."
    Exit-Net 4
}
Write-Net "phoneLanHost $phoneHost is neither the phone LAN Wi-Fi nor the iPhone hotspot - using it as it is."
Exit-Net 4
