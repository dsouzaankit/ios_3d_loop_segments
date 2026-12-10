#Requires -Version 7.0
<#
.SYNOPSIS
  If the companion console dies without a graceful marker, close Chromium/Skybox shares and sync profile.

.DESCRIPTION
  Started by _run_chromium.ps1 while waiting on Chromium. When the parent PowerShell
  PID exits without writing the graceful-exit marker, this script force-closes the
  profile Chromium, unmaps Skybox AirScreen Add-folders, quits SKYBOX VR
  if this companion session started it, stops phone rclone mount+DLNA, uploads
  the profile zip to the repo path, and clears local AppData (same finish path as a
  normal companion exit).
#>
param(
    [Parameter(Mandatory = $true)] [int] $ParentPid,
    [Parameter(Mandatory = $true)] [string] $ProfileDir,
    [Parameter(Mandatory = $true)] [string] $RepoProfileDir,
    [Parameter(Mandatory = $true)] [string] $GracefulMarkerPath,
    [switch] $SkipProfileSync,
    [switch] $KeepLocalProfile,
    [Parameter(Mandatory = $false)]
    [switch] $SkipGoHome,
    [switch] $KeepExportRunningOnQuit
)

$ErrorActionPreference = "Continue"

$WindowsLib = Join-Path (Split-Path -Parent $PSScriptRoot) "lib"
$PwshHelper = Join-Path $WindowsLib "Get-LoopSegmentsPwsh.ps1"
if (Test-Path -LiteralPath $PwshHelper) {
    . $PwshHelper
}
$SkyboxHelper = Join-Path $WindowsLib "Get-LoopSegmentsSkybox.ps1"
if (Test-Path -LiteralPath $SkyboxHelper) {
    . $SkyboxHelper
}
$WindowsSettingsLib = Join-Path $WindowsLib "LoopSegments-Windows.ps1"
if (Test-Path -LiteralPath $WindowsSettingsLib) {
    . $WindowsSettingsLib
}
$QuestHooks = Join-Path (Split-Path -Parent $PSScriptRoot) "quest\QuestCompanionHooks.ps1"
if (Test-Path -LiteralPath $QuestHooks) {
    . $QuestHooks
}
$ProfileSyncHelper = Join-Path $PSScriptRoot "_chromium_profile_sync.ps1"
if (Test-Path -LiteralPath $ProfileSyncHelper) {
    . $ProfileSyncHelper
}

function Test-LocalHasContent {
    param([string] $Dir)
    if (-not (Test-Path -LiteralPath $Dir)) { return $false }
    if (Test-Path -LiteralPath (Join-Path $Dir "Default")) { return $true }
    $any = @(Get-ChildItem -LiteralPath $Dir -Force -ErrorAction SilentlyContinue)
    return ($any.Count -gt 0)
}

function Stop-ProfileChrome {
    param([string] $Dir)
    $needle = if ($Dir) { $Dir.Replace('/', '\') } else { "" }
    $procs = @(Get-CimInstance Win32_Process -Filter "Name = 'chrome.exe'" -ErrorAction SilentlyContinue |
        Where-Object {
            if (-not $_.CommandLine) { return $false }
            $cmd = $_.CommandLine.Replace('/', '\')
            if ($needle -and ($cmd.IndexOf($needle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)) {
                return $true
            }
            return ($cmd -match '(?i)pcloud_web_companion[\\/]+chromium-profile')
        })
    foreach ($proc in $procs) {
        Stop-Process -Id $proc.ProcessId -Force -ErrorAction SilentlyContinue
    }
    if ($procs.Count -gt 0) {
        Start-Sleep -Seconds 1
    }
}

function Sync-Upload {
    param([string] $Src, [string] $Dst)
    if (-not (Get-Command Sync-LoopSegmentsChromiumProfile -ErrorAction SilentlyContinue)) {
        Write-Warning "[watchdog] Profile zip helper missing - skip upload"
        return
    }
    $zip = Join-Path (Split-Path -Parent $Dst) "chromium-profile.zip"
    Sync-LoopSegmentsChromiumProfile -Direction Upload `
        -LocalProfileDir $Src `
        -RepoProfileDir $Dst `
        -RepoProfileZip $zip `
        -Skip:$SkipProfileSync
}

function Clear-Local {
    param([string] $Dir)
    if ($KeepLocalProfile) { return }
    if (-not (Test-Path -LiteralPath $Dir)) {
        New-Item -ItemType Directory -Force -Path $Dir | Out-Null
        return
    }
    Get-ChildItem -LiteralPath $Dir -Force -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
}

# Wait until parent console/script process is gone.
while ($true) {
    $alive = Get-Process -Id $ParentPid -ErrorAction SilentlyContinue
    if (-not $alive) { break }
    Start-Sleep -Milliseconds 500
}

# Brief pause so a graceful parent finish can write its marker after sync.
Start-Sleep -Seconds 2

if (Test-Path -LiteralPath $GracefulMarkerPath) {
    Remove-Item -LiteralPath $GracefulMarkerPath -Force -ErrorAction SilentlyContinue
    exit 0
}

# Ungraceful close (console X, kill, crash): finish the companion session.
Write-Host "[watchdog] Parent gone without graceful marker - clearing Quest Browser history, turning the Quest proximity sensor back on, closing Chromium, dropping Skybox shares, quitting Skybox if we started it, syncing profile"
if (-not $KeepExportRunningOnQuit -and (Get-Command Suspend-LoopSegmentsPhoneExport -ErrorAction SilentlyContinue)) {
    # Same as a graceful finish: pause a running phone export first (clip -> Paused, queue holds).
    $wdHost = ''
    $wdPort = 0
    try {
        $wdLan = Get-Content -LiteralPath (Join-Path $PSScriptRoot "lan_config.json") -Raw | ConvertFrom-Json
        $wdHost = [string]$wdLan.phoneLanHost
        if ($null -ne $wdLan.lanPort -and [int]$wdLan.lanPort -gt 0) { $wdPort = [int]$wdLan.lanPort }
    } catch {}
    try { [void](Suspend-LoopSegmentsPhoneExport -HostName $wdHost -Port $wdPort -LogPrefix '[watchdog]') } catch {}
}
if (Get-Command Start-QuestCleanupOnExit -ErrorAction SilentlyContinue) {
    try { Start-QuestCleanupOnExit -LanUrl (Get-QuestCompanionLanUrl -ExtensionDir $PSScriptRoot) } catch {}
}
Stop-ProfileChrome -Dir $ProfileDir
# RGB webcam: release the dead companion's hold (windows_tools Set-RgbWebcam.ps1). Back on only if
# no 3d_playlist_local workflow still holds it and a hold turned it off. Never throws.
$rgbScript = $null
try {
    . (Join-Path $WindowsLib "WindowsToolsPath.ps1")
    $rgbScript = Get-WindowsToolsScript -Name "Set-RgbWebcam.ps1"
} catch {}
if ($rgbScript) {
    try {
        $r = @(& $rgbScript -Release -HolderPid $ParentPid -NoPrompt -PassThru -Quiet 3>$null 6>$null |
            Where-Object { $_ -and $_.PSObject.Properties['Ok'] }) | Select-Object -Last 1
        if ($r) { Write-Host "[watchdog] RGB webcam: $($r.Message)" }
    } catch {
        Write-Host "[watchdog] RGB webcam: $($_.Exception.Message)"
    }
}
if (Get-Command Remove-LoopSegmentsSkyboxRcloneFolderMapping -ErrorAction SilentlyContinue) {
    try { Remove-LoopSegmentsSkyboxRcloneFolderMapping } catch {}
}
if (Get-Command Stop-LoopSegmentsSkybox -ErrorAction SilentlyContinue) {
    try { Stop-LoopSegmentsSkybox -OnlyIfCompanionStarted } catch {}
}
if (Get-Command Stop-LoopSegmentsPhoneRcloneMount -ErrorAction SilentlyContinue) {
    try { [void](Stop-LoopSegmentsPhoneRcloneMount) } catch {}
}
Start-Sleep -Milliseconds 500
Sync-Upload -Src $ProfileDir -Dst $RepoProfileDir
Clear-Local -Dir $ProfileDir

# Quest cleanup ran in the background during the profile sync; finish it before exiting.
if (Get-Command Wait-QuestCleanupOnExit -ErrorAction SilentlyContinue) { try { Wait-QuestCleanupOnExit } catch {} }

$homePs1 = Join-Path (Split-Path -Parent $PSScriptRoot) "usb\Go-IphoneHomeViaUsb.ps1"
if (-not $SkipGoHome -and (Test-Path -LiteralPath $homePs1)) {
    # Mount/DLNA already stopped above; run Home in-process (no new pwsh).
    Write-Host "[watchdog] USB Home if Loop Segments is still foreground..."
    try {
        & $homePs1 -NoWaitEnter
    } catch {
        $msg = [string]$_.Exception.Message
        if ($msg -notmatch 'HOME_USB_EXIT:') {
            Write-Host "[watchdog] Home: $msg"
        }
    }
}
exit 0
