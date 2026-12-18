# Entry may start under Windows PowerShell 5.1 (file association); re-launch with pwsh.
<#
.SYNOPSIS
  Start integrated pcloud_web_companion Chromium helper (USB-launches Loop Segments first).

.DESCRIPTION
  Wrapper around _run_chromium.ps1 in this folder.
  Before Chromium starts, if the PC default gateway is not on the same subnet as
  the phone LAN page IP, reboots Wi-Fi on that current gateway (scripts under
  P:\all_scripts\5g_router_reboot), waits for this PC to get a new LAN IP, and
  retries up to 3 rounds until the gateway shares the app LAN subnet (then waits for
  Enter if still wrong); then
  prints phone LAN status, USB-launches Loop Segments to foreground the app
  (unless -SkipUsbLaunch), then attempts an rclone WebDAV mount (unless
  -SkipRcloneMount) when LAN is up. rclone serve dlna for phone WebDAV (Quest
  Skybox Network; never AirScreen of L:) is off by default because DLNA has no
  password: pass -EnableRcloneDlna to start it. Then probes LAN throughput off the mount (unless
  -SkipLanThroughput). If throughput is below
  minLanThroughputMbps (default 40), reboots Wi-Fi on other known routers (not the
  current gateway), waits to settle, and re-measures - up to 2 retries. Chromium
  stays open (this PC's AP is not bounced).
  AltServer is skipped by default (SideStore); pass -EnsureAltServer for AltStore.
  Exit code 3 (phone locked) aborts Chromium. No USB / other USB failures abort only when
  phone LAN is also down; if LAN is up, warns and continues.
  On any error / non-zero exit, waits for a single Enter so a double-clicked console
  does not close immediately (child scripts use -NoWaitEnter / -NoWaitEnterOnFatal
  so you are not prompted twice).
  On finish, POSTs `/wifi_www_probe.json` (on-device Wi-Fi-only www) before USB Home;
  on fail, bounces the phone LAN AP (`-BouncePhoneLanAp`). USB Home runs only if
  Loop Segments is still the foreground app (skipped when already backgrounded or lock screen).

  Prefer: .\Run-PCloudWebCompanion.ps1 (PowerShell 7). Opening this .ps1 under 5.1 re-launches pwsh.

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1 -SkipUsbLaunch

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1 -SkipRcloneMount

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1 -EnableRcloneDlna

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1 -SkipGatewayReboot

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1 -SkipLanThroughput

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1 -SkipLowThroughputGatewayReboot

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1 -SkipGoHome

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1 -SkipWifiWwwProbeOnQuit

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1 -NoDarkMode

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1 -SkipSkybox

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1 -SkipVirtualDesktop

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1 -SkipClashMdnsRoute

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1 -EnsureAltServer

.EXAMPLE
  .\Run-PCloudWebCompanion.ps1 -SkipOpenLanTabOnStart
#>
[CmdletBinding()]
param(
    [switch] $RecreateVenv,
    [switch] $ForceDeps,
    [switch] $NoLaunch,
    [switch] $SkipUsbLaunch,
    [switch] $UsbLaunchMount,
    [switch] $SkipRcloneMount,
    [switch] $SkipRcloneDlna,
    [switch] $EnableRcloneDlna,
    [switch] $SkipGatewayReboot,
    [switch] $SkipLanThroughput,
    [switch] $SkipWanThroughput,
    [switch] $SkipLowThroughputGatewayReboot,
    [switch] $SkipProfileSync,
    [switch] $DetachChromium,
    [switch] $KeepLocalProfile,
    [switch] $SkipGoHome,
    [switch] $SkipWifiWwwProbeOnQuit,
    [switch] $KeepExportRunningOnQuit,
    [switch] $TetherOffOnQuit,
    [switch] $SkipTetherOffOnQuit,
    [switch] $SkipNetworkSelect,
    [switch] $NoDarkMode,
    [switch] $SkipSkybox,
    [switch] $SkipVirtualDesktop,
    [switch] $SkipClashMdnsRoute,
    [switch] $EnsureAltServer,
    [switch] $SkipOpenLanTabOnStart,
    [switch] $KeepRgbWebcam,
    [switch] $AllowPcSleep,
    [switch] $NoTranscript,
    [string] $StartUrl = "https://my.pcloud.com"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$PwshHelper = Join-Path (Split-Path -Parent $PSScriptRoot) "lib\Get-LoopSegmentsPwsh.ps1"
if (-not (Test-Path -LiteralPath $PwshHelper)) {
    throw "Missing $PwshHelper"
}
. $PwshHelper
Ensure-LoopSegmentsPwshHost -ScriptPath $PSCommandPath -BoundParameters $PSBoundParameters

function Wait-EnterOnError {
    param([int] $ExitCode = 1)
    Write-Host ""
    Write-Host "Press Enter to close..." -ForegroundColor Yellow
    try {
        [void][Console]::ReadLine()
    } catch {
        Read-Host | Out-Null
    }
    exit $ExitCode
}

try {
    $target = Join-Path $PSScriptRoot "_run_chromium.ps1"
    if (-not (Test-Path -LiteralPath $target)) {
        throw "Missing $target"
    }

    $forward = @{
        RecreateVenv                    = $RecreateVenv
        ForceDeps                       = $ForceDeps
        NoLaunch                        = $NoLaunch
        SkipUsbLaunch                   = $SkipUsbLaunch
        UsbLaunchMount                  = $UsbLaunchMount
        SkipRcloneMount                 = $SkipRcloneMount
        SkipRcloneDlna                  = $SkipRcloneDlna
        EnableRcloneDlna                = $EnableRcloneDlna
        SkipGatewayReboot               = $SkipGatewayReboot
        SkipLanThroughput               = $SkipLanThroughput
        SkipWanThroughput               = $SkipWanThroughput
        SkipLowThroughputGatewayReboot  = $SkipLowThroughputGatewayReboot
        SkipProfileSync                 = $SkipProfileSync
        DetachChromium                  = $DetachChromium
        KeepLocalProfile                = $KeepLocalProfile
        SkipGoHome                       = $SkipGoHome
        SkipWifiWwwProbeOnQuit           = $SkipWifiWwwProbeOnQuit
        KeepExportRunningOnQuit          = $KeepExportRunningOnQuit
        TetherOffOnQuit                  = $TetherOffOnQuit
        SkipTetherOffOnQuit              = $SkipTetherOffOnQuit
        SkipNetworkSelect                = $SkipNetworkSelect
        NoDarkMode                       = $NoDarkMode
        SkipSkybox                      = $SkipSkybox
        SkipVirtualDesktop              = $SkipVirtualDesktop
        SkipClashMdnsRoute              = $SkipClashMdnsRoute
        EnsureAltServer                 = $EnsureAltServer
        SkipOpenLanTabOnStart           = $SkipOpenLanTabOnStart
        KeepRgbWebcam                   = $KeepRgbWebcam
        AllowPcSleep                    = $AllowPcSleep
        NoTranscript                    = $NoTranscript
        NoWaitEnterOnFatal              = $true
        StartUrl                        = $StartUrl
    }

    & $target @forward
    $code = 0
    if ($null -ne $LASTEXITCODE) { $code = [int]$LASTEXITCODE }
    if ($code -ne 0) {
        Write-Host "[Run-PCloudWebCompanion] Failed (exit $code)." -ForegroundColor Red
        Wait-EnterOnError -ExitCode $code
    }
    exit 0
} catch {
    Write-Host ""
    Write-Host "[Run-PCloudWebCompanion] $($_.Exception.Message)" -ForegroundColor Red
    if ($_.ScriptStackTrace) {
        Write-Host $_.ScriptStackTrace -ForegroundColor DarkGray
    }
    Wait-EnterOnError -ExitCode 1
}
