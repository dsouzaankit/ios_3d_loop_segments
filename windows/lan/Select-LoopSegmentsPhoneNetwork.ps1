# Entry may start under Windows PowerShell 5.1; re-launch with pwsh.
#Requires -Version 5.1
<#
.SYNOPSIS
  Pick how this PC reaches the phone: the phone LAN Wi-Fi AP (10.0.100.2, "5pmY"), else iPhone USB
  tethering, else leave loop-segments-windows.json as it is.

.DESCRIPTION
  Run by the companion at start-up (before lan_config.json is written) and, with -Quit, at quit.

  Start-up:
   1. Wi-Fi AP. The AP counts as available when this PC gets an IPv4 on its /24 and the AP answers
      (ping, else tcp/23 or tcp/80). Already on that /24: just checked. Otherwise the saved Wi-Fi
      profile matching -WifiProfileMatch ("5pmY"; the 5 GHz one first) is connected with netsh
      (scan first; on "not available" rescan, at most -MaxRescans times, then the next profile).
      Once netsh accepts the connect, the PC gets up to -ConnectWaitSec for an IP. If no profile
      works the PC goes back to the Wi-Fi it was on.
      OK -> phoneLanHost = the phone's address on that Wi-Fi (-WifiPhoneHost; default: phoneLanHost
      if already on the AP's /24, else the first phoneLanHosts entry there, else 10.0.100.10).
   2. Else USB tethering: usb\Enable-IphoneTetheringViaUsb.ps1 -NoWaitEnter (saves the phone's
      tether IP, normally 172.20.10.1, as phoneLanHost on success).
   3. Tether failed too: loop-segments-windows.json is put back exactly as it was before step 1.

  -Quit: the companion has turned tethering off by then. If phoneLanHost still points at the
  tether (172.20.10.0/28) and no tether is up, it is set back to the Wi-Fi phone host (as in step 1),
  so later tools (deploy, rclone, Quest) aim at the phone LAN again. PC Wi-Fi is not touched.

  The json is only rewritten when phoneLanHost changes. With phoneLanHostSource=usb the companion
  still replaces phoneLanHost with the phone's USB-reported IP for its own session.

.PARAMETER WifiApHost
  The phone LAN AP (default 10.0.100.2). Its /24 is the phone LAN.

.PARAMETER WifiProfileMatch
  Wildcard text in the saved Wi-Fi profile name of that AP (default 5pmY). Ignored with -WifiProfile.

.PARAMETER WifiProfile
  Exact saved Wi-Fi profile to connect (default: matches of -WifiProfileMatch, 5 GHz first).

.PARAMETER WifiPhoneHost
  phoneLanHost to save when the AP is used (default: see step 1).

.PARAMETER ConnectWaitSec
  Seconds to wait for an IPv4 on the AP's /24 after netsh accepts a profile (default 7).

.PARAMETER MaxRescans
  Per profile: how many times to rescan and retry when netsh says it is not available
  (AP out of range, or a 5 GHz AP missing from the scan cache) before moving on (default 2).

.PARAMETER SkipWifi
  Do not try the AP (tether, else keep config).

.PARAMETER SkipTether
  Do not try USB tethering (AP, else keep config).

.PARAMETER Quit
  Quit-time mode (see above).

.PARAMETER NoWaitEnter
  Never wait for Enter before closing.

.EXITCODES
  0  Wi-Fi AP chosen (-Quit: done / nothing to do)
  3  USB tethering chosen
  4  Neither: loop-segments-windows.json left as it was

.EXAMPLE
  .\lan\Select-LoopSegmentsPhoneNetwork.ps1

.EXAMPLE
  .\lan\Select-LoopSegmentsPhoneNetwork.ps1 -Quit -NoWaitEnter
#>
[CmdletBinding()]
param(
    [string] $WifiApHost = '10.0.100.2',
    [string] $WifiProfileMatch = '5pmY',
    [string] $WifiProfile = '',
    [string] $WifiPhoneHost = '',
    [int] $ConnectWaitSec = 7,
    [int] $MaxRescans = 2,
    [switch] $SkipWifi,
    [switch] $SkipTether,
    [switch] $Quit,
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
$DefaultWifiPhoneHost = '10.0.100.10'
$TetherAdapterMatch = 'Apple Mobile Device Ethernet*'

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

function Test-TetherUp {
    $null -ne (Get-NetAdapter -ErrorAction SilentlyContinue |
        Where-Object { $_.InterfaceDescription -like $TetherAdapterMatch -and $_.Status -eq 'Up' })
}

function Resolve-WifiPhoneHost($Settings) {
    if ($WifiPhoneHost) { return $WifiPhoneHost.Trim() }
    $current = ([string]$Settings.phoneLanHost).Trim()
    if ($current -and (Test-InSubnet $current $WifiApHost 24)) { return $current }
    foreach ($raw in @($Settings.phoneLanHosts)) {
        if ($null -eq $raw) { continue }
        $e = ConvertTo-LoopSegmentsPhoneHostEntry -Raw $raw
        if ($e -and (Test-InSubnet ([string]$e.Host) $WifiApHost 24)) { return [string]$e.Host }
    }
    return $DefaultWifiPhoneHost
}

function Set-PhoneLanHost([string] $NewHost, [string] $Why) {
    $settings = Get-LoopSegmentsWindowsSettings
    $old = ([string]$settings.phoneLanHost).Trim()
    if ($old -eq $NewHost) {
        Write-Net "phoneLanHost already $NewHost ($Why)." Green
        return
    }
    $settings.phoneLanHost = $NewHost
    Save-LoopSegmentsWindowsSettings -Settings $settings -Quiet
    Write-Net "phoneLanHost $(if ($old) { $old } else { '(empty)' }) -> $NewHost ($Why) in $(Get-LoopSegmentsWindowsConfigPath)" Green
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
    if ($ip) { Write-Net "PC already on the AP's /24 ($ip)."; return $ip }

    $profiles = @(Get-ApProfiles)
    if ($profiles.Count -eq 0) {
        Write-Net "No saved Wi-Fi profile matching '$(if ($WifiProfile) { $WifiProfile } else { "*$WifiProfileMatch*" })'." Yellow
        return ''
    }
    $before = (Get-LoopSegmentsWifiState).Current
    if (Request-LoopSegmentsWifiScan) { Start-Sleep -Seconds 4 }
    foreach ($p in $profiles) {
        Write-Net "Connecting Wi-Fi to '$p' (want an IP on $WifiApHost /24, up to ${ConnectWaitSec}s once accepted)..."
        $start = Get-Date
        $accepted = $false
        $refusal = ''
        for ($try = 0; -not $accepted; $try++) {
            $out = (Invoke-LoopSegmentsNetsh wlan connect "name=$p") -join ' '
            if ($out -match '(?i)completed successfully') { $accepted = $true; break }
            $refusal = $out.Trim()
            if ($try -ge $MaxRescans) { break }
            # Not in the scan cache yet (5 GHz APs often missing): rescan and retry.
            [void](Request-LoopSegmentsWifiScan)
            Start-Sleep -Seconds 3
        }
        if ($accepted) {
            $until = (Get-Date).AddSeconds([Math]::Max(3, $ConnectWaitSec))
            while ((Get-Date) -lt $until) {
                Start-Sleep -Seconds 1
                $ip = Get-LoopSegmentsPcIpv4OnSubnet -HostIp $WifiApHost -PrefixLength 24
                if ($ip) {
                    Write-Net ("PC is on '{0}' ({1}) after {2:N1}s." -f $p, $ip, ((Get-Date) - $start).TotalSeconds) Green
                    return $ip
                }
            }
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

if ($Quit) {
    $settings = Get-LoopSegmentsWindowsSettings
    $current = ([string]$settings.phoneLanHost).Trim()
    if (-not (Test-InSubnet $current '172.20.10.0' 28)) {
        Write-Net "phoneLanHost $current is not the USB tether - left as it is."
        Exit-Net 0
    }
    if (Test-TetherUp) {
        Write-Net "USB tethering still up - phoneLanHost $current left as it is." Yellow
        Exit-Net 0
    }
    Set-PhoneLanHost (Resolve-WifiPhoneHost $settings) 'tether is off; back to the phone LAN Wi-Fi'
    Exit-Net 0
}

# Snapshot: a failed tether must leave the json exactly as it was.
$snapshot = if (Test-Path -LiteralPath $ConfigPath) { [System.IO.File]::ReadAllBytes($ConfigPath) } else { $null }

# 1. Phone LAN Wi-Fi AP
if (-not $SkipWifi) {
    Write-Net "Checking the phone LAN Wi-Fi AP $WifiApHost ..." Cyan
    $pcIp = Connect-ApWifi
    if ($pcIp) {
        $how = Test-ApAnswers
        if ($how) {
            $settings = Get-LoopSegmentsWindowsSettings
            $phoneHost = Resolve-WifiPhoneHost $settings
            Write-Net "AP $WifiApHost answers ($how) from $pcIp." Green
            Set-PhoneLanHost $phoneHost 'phone LAN Wi-Fi AP'
            $port = 8765
            try { $port = Get-LoopSegmentsLanPort } catch {}
            $lan = 'not answering yet'
            try { if (Test-LoopSegmentsLanHttpLooksLikeApp -HostName $phoneHost -Port $port) { $lan = 'answering' } } catch {}
            Write-Net "Using Wi-Fi. LAN page http://${phoneHost}:$port/ $lan" Green
            Exit-Net 0
        }
        Write-Net "PC is on $pcIp but AP $WifiApHost does not answer." Yellow
    } else {
        Write-Net "Phone LAN Wi-Fi AP not reachable from this PC." Yellow
    }
}

# 2. USB tethering
if (-not $SkipTether) {
    if (-not (Test-Path -LiteralPath $TetherPs1)) {
        Write-Net "Missing $TetherPs1" Red
    } else {
        Write-Net "Falling back to iPhone USB tethering..." Cyan
        $code = 1
        $prev = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & (Get-LoopSegmentsPwshExe) -NoProfile -ExecutionPolicy Bypass -File $TetherPs1 -NoWaitEnter
            if ($null -ne $LASTEXITCODE) { $code = [int]$LASTEXITCODE }
        } catch {
            Write-Net "Tether: $($_.Exception.Message)" Red
        } finally {
            $ErrorActionPreference = $prev
        }
        if ($code -eq 0) {
            Write-Net "Using USB tethering (phoneLanHost $(([string](Get-LoopSegmentsWindowsSettings).phoneLanHost)))." Green
            Exit-Net 3
        }
        Write-Net "USB tethering failed (exit $code)." Yellow
    }
}

# 3. Keep the json as it was
if ($null -ne $snapshot) {
    $now = if (Test-Path -LiteralPath $ConfigPath) { [System.IO.File]::ReadAllBytes($ConfigPath) } else { $null }
    if ($null -eq $now -or -not [System.Linq.Enumerable]::SequenceEqual([byte[]]$now, [byte[]]$snapshot)) {
        [System.IO.File]::WriteAllBytes($ConfigPath, $snapshot)
        Write-Net "Restored $ConfigPath to how it was." DarkGray
    }
}
Write-Net "Neither Wi-Fi AP nor USB tethering - keeping loop-segments-windows.json (phoneLanHost $(([string](Get-LoopSegmentsWindowsSettings).phoneLanHost)))." Yellow
Exit-Net 4
