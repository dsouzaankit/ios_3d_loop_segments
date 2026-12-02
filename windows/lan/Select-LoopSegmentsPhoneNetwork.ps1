# Entry may start under Windows PowerShell 5.1; re-launch with pwsh.
#Requires -Version 5.1
<#
.SYNOPSIS
  Bring up the network that the saved phoneLanHost points at: phone LAN Wi-Fi (10.0.100.x) or
  iPhone USB tethering (172.20.10.1). Any other phoneLanHost is used as it is.

.DESCRIPTION
  Run by the companion at start-up, before lan_config.json is written. It reads phoneLanHost from
  loop-segments-windows.json (the value left by the last session) and:

   - 10.0.100.x (the /24 of -WifiApHost, 10.0.100.2): this PC's Wi-Fi joins the phone LAN AP.
     Already on that /24: nothing to do. Otherwise it scans, then connects the saved profile
     matching -WifiProfileMatch ("5pmY"; the 5 GHz one first) with netsh, rescanning when netsh
     says "not available", for up to -ConnectWaitSec. If no profile gets an IP there, the PC goes
     back to the Wi-Fi it was on. Whether the AP answers (ping, else tcp/23 or tcp/80) is reported.
   - 172.20.10.x (USB tether, 172.20.10.0/28): runs usb\Enable-IphoneTetheringViaUsb.ps1
     -NoWaitEnter -GraceSec 0 (an already-up tether is used as it is; otherwise the "Hotspot On"
     shortcut runs at once, without the 8 s wait for the tether to come up by itself). With the
     tether up, usb\Open-IphoneHotspotScreen.ps1 then shows the iPhone's Personal Hotspot screen so
     the Quest can find the hotspot (skipped when the Quest is already on adb over it;
     hotspotScreenOnTetherStart = false turns it off).
   - Anything else (or empty): nothing is done.

  loop-segments-windows.json is never changed by this script: if the tether script rewrote it and
  then failed, it is put back exactly as it was. A failed switch does not try the other network.

.PARAMETER WifiApHost
  The phone LAN AP (default 10.0.100.2). Its /24 is the phone LAN.

.PARAMETER WifiProfileMatch
  Wildcard text in the saved Wi-Fi profile name of that AP (default 5pmY). Ignored with -WifiProfile.

.PARAMETER WifiProfile
  Exact saved Wi-Fi profile to connect (default: matches of -WifiProfileMatch, 5 GHz first).

.PARAMETER ConnectWaitSec
  Seconds to wait for an IPv4 on the AP's /24 after connecting a profile (default 25).

.PARAMETER NoWaitEnter
  Never wait for Enter before closing.

.EXITCODES
  0  phoneLanHost is on the phone LAN Wi-Fi and the PC is on it
  3  phoneLanHost is the USB tether and the tether is up
  4  phoneLanHost is something else: nothing done
  1  The Wi-Fi join or the tether failed (phoneLanHost unchanged)

.EXAMPLE
  .\lan\Select-LoopSegmentsPhoneNetwork.ps1
#>
[CmdletBinding()]
param(
    [string] $WifiApHost = '10.0.100.2',
    [string] $WifiProfileMatch = '5pmY',
    [string] $WifiProfile = '',
    [int] $ConnectWaitSec = 25,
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

$TetherPs1 = Join-Path $WindowsDir "usb\Enable-IphoneTetheringViaUsb.ps1"
$HotspotScreenPs1 = Join-Path $WindowsDir "usb\Open-IphoneHotspotScreen.ps1"

function Invoke-HotspotScreen {
    # Tether up: show the iPhone's Personal Hotspot screen so the Quest can find the hotspot (iOS stops
    # advertising it soon after Hotspot turns on). Skipped when the Quest is already on adb over it.
    # No Quest wait and no relaunch: the companion's USB launch opens Loop Segments again just after.
    # Soft: never changes the exit code. hotspotScreenOnTetherStart = false turns it off.
    $on = $true
    try { $on = [bool](Get-LoopSegmentsWindowsSettings).hotspotScreenOnTetherStart } catch {}
    if (-not $on) { return }
    if (-not (Test-Path -LiteralPath $HotspotScreenPs1)) { Write-Net "Missing $HotspotScreenPs1" Yellow; return }
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & (Get-LoopSegmentsPwshExe) -NoProfile -ExecutionPolicy Bypass -File $HotspotScreenPs1 -NoWaitEnter -QuestWaitSec 0 -NoRelaunch
    } catch {
        Write-Net "Hotspot screen: $($_.Exception.Message)" Yellow
    } finally {
        $ErrorActionPreference = $prev
        $global:LASTEXITCODE = 0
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
    Write-Net "phoneLanHost $phoneHost is the iPhone USB tether - turning tethering on..." Cyan
    if (-not (Test-Path -LiteralPath $TetherPs1)) {
        Write-Net "Missing $TetherPs1" Red
        Exit-Net 1
    }
    # The tether script saves the tether IP as phoneLanHost; on failure the json is put back.
    $snapshot = if (Test-Path -LiteralPath $ConfigPath) { [System.IO.File]::ReadAllBytes($ConfigPath) } else { $null }
    $code = 1
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        # -GraceSec 0: "Hotspot On" is safe to run when Hotspot is already on, and at start-up the phone
        # has usually been plugged in long enough that an already-on tether is up (checked first).
        & (Get-LoopSegmentsPwshExe) -NoProfile -ExecutionPolicy Bypass -File $TetherPs1 -NoWaitEnter -GraceSec 0
        if ($null -ne $LASTEXITCODE) { $code = [int]$LASTEXITCODE }
    } catch {
        Write-Net "Tether: $($_.Exception.Message)" Red
    } finally {
        $ErrorActionPreference = $prev
    }
    if ($code -eq 0) {
        Write-Net "Using USB tethering (phoneLanHost $(([string](Get-LoopSegmentsWindowsSettings).phoneLanHost)))." Green
        Invoke-HotspotScreen
        Exit-Net 3
    }
    if ($null -ne $snapshot) {
        $now = if (Test-Path -LiteralPath $ConfigPath) { [System.IO.File]::ReadAllBytes($ConfigPath) } else { $null }
        if ($null -eq $now -or -not [System.Linq.Enumerable]::SequenceEqual([byte[]]$now, [byte[]]$snapshot)) {
            [System.IO.File]::WriteAllBytes($ConfigPath, $snapshot)
            Write-Net "Restored $ConfigPath to how it was." DarkGray
        }
    }
    Write-Net "USB tethering failed (exit $code) - continuing with phoneLanHost $phoneHost." Yellow
    Exit-Net 1
}

Write-Net "phoneLanHost $(if ($phoneHost) { $phoneHost } else { '(empty)' }) is neither the phone LAN Wi-Fi nor the USB tether - using it as it is."
Exit-Net 4
