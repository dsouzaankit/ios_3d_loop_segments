#Requires -Version 7.0
# Shared per-PC settings for Loop Segments windows scripts (lib/, setup/, usb/, rclone/, ...).
# This file lives in windows\lib\; config JSON stays in windows\ (parent of lib).
# Capture windows\ at load time so config paths stay correct even when callers live in a subfolder
# (dot-sourced $PSScriptRoot would otherwise follow the caller).
# Requires PowerShell 7+: entry scripts re-launch via Get-LoopSegmentsPwsh.ps1 when opened under 5.1.
$script:LoopSegmentsWindowsRoot = Split-Path -Parent $PSScriptRoot

$script:LoopSegmentsPwshHelper = Join-Path $PSScriptRoot 'Get-LoopSegmentsPwsh.ps1'
if ((Test-Path -LiteralPath $script:LoopSegmentsPwshHelper) -and -not (Get-Command Get-LoopSegmentsPwshExe -ErrorAction SilentlyContinue)) {
    . $script:LoopSegmentsPwshHelper
}

function Get-LoopSegmentsWindowsConfigPath {
    Join-Path $script:LoopSegmentsWindowsRoot 'loop-segments-windows.json'
}

function Get-LoopSegmentsWindowsExamplePath {
    Join-Path $script:LoopSegmentsWindowsRoot 'loop-segments-windows.example.json'
}

function Get-DefaultLoopSegmentsWindowsSettings {
    [ordered]@{
        # Empty = the companion looks for the phone on the network this PC is on (Find-LoopSegmentsPhoneOnPcNetwork);
        # Setup / lan\Discover-LoopSegmentsLanHost.ps1 save it from whichever iPhone is on USB. No built-in
        # phone IP, so a new phone or network is never aimed at an old one.
        phoneLanHost            = ''
        phoneLanHosts           = @()
        lanPort                 = 8765
        mountDriveLetter        = 'L'
        rcloneRemoteName        = 'loopsegments'
        rcloneConfigPath        = ''
        rcloneExe               = ''
        winfspDllPath           = ''
        skipWinFspCheck         = $false
        # Below this measured LAN Mbps, companion/measure reboots other routers and re-checks (up to 2 retries).
        minLanThroughputMbps    = 40
        # Super-config (before companion startup): "config" (default) = force saved phoneLanHost;
        # "usb" = keep phone's current Wi-Fi IP (pcapd). Config phoneLanHost is never overwritten by USB path.
        phoneLanHostSource      = 'config'
        # Mirrored bool for older callers (kept in sync with phoneLanHostSource).
        preferUsbPhoneLanHost   = $false
        dlnaFolder              = ''
        # rclone serve dlna (phone WebDAV → Quest/Skybox Network).
        rcloneDlnaAddr          = ':7879'
        rcloneDlnaName          = 'Loop Segments'
        virtualDesktopStreamerExe = ''
        # LAN page "Open on Quest" (quest\Watch-LoopSegmentsQuestLanTab.ps1): adb over Wi-Fi target.
        # Empty questAdbHost = only already-connected / mDNS-paired headsets. Empty questAdbExe = auto.
        questAdbHost            = ''
        questAdbPort            = 5555
        questAdbSerial          = ''
        questAdbExe             = ''
        # Headset not seen over mDNS for this many seconds (with no adb device connected at all):
        # restart the PC's adb server once so it rediscovers the headset (at most every 5 min). 0 = off.
        questAdbRediscoverSec   = 60
        # Companion quit could not delete the Quest Browser history (headset not worn / not on adb):
        # a background helper retries once the headset is worn, for up to this many minutes. 0 = off.
        questHistoryRetryMinutes = 120
        # Companion quit: switch the Quest's Wi-Fi off as the last Quest step (sleeping headset does not
        # drain on Wi-Fi or hop networks). You switch it on in the headset before the next session.
        questWifiOffOnExit      = $true
        # Companion start on the iPhone hotspot (phoneLanHost 172.20.10.x): the PC's Wi-Fi joins the
        # hotspot's saved profile. First the profile named like the USB iPhone (usbmux DeviceName),
        # else one whose name contains this text. Empty = only the usbmux name.
        pcWifiIphoneHotspot     = 'iPhone'
        # Companion start on the iPhone hotspot: show the iPhone's Personal Hotspot screen (shortcut
        # "Hotspot Screen On", usb\Open-IphoneHotspotScreen.ps1) so the Quest can find the hotspot.
        hotspotScreenOnTetherStart = $true
        # LAN page "Open on Quest" on the iPhone hotspot (page URL on 172.20.10.0/28): run the same
        # hotspot-screen script first (shortcut, Quest wait), then open the page.
        hotspotScreenOnQuestOpen = $true
        # Open on Quest: the Quest gets no answer from the phone on the same Wi-Fi: have the phone switch its
        # Wi-Fi off and on (this PC's Bluetooth, the phone's 'Toggle Wifi, Flash' shortcut), then open the page again.
        questPhoneWifiReset     = $true
        # The .local name this PC answers to during that reset. Must match the URL in the 'Toggle Wifi, Flash' shortcut.
        questPhoneWifiResetterPcName = 'togglehost-pc.local'
        # The iPhone's name in this PC's Bluetooth list, checked at companion start. '' = any iPhone.
        phoneBluetoothName      = ''
        # deploy.ps1 USB install: Windows Wi-Fi profile to move the PC to while SideStore installs (off the
        # phoneLanHost subnet, with www). Empty = first saved profile in range that is off that subnet.
        ipaInstallWifiProfile   = ''
        # Companion extension, iPhone hotspot only: pCloud folder it crawls (pCloud API) for a 375 MB+ video
        # for its startup WAN speed test by direct link. Copied into lan_config.json at start.
        wanSeedFolder           = '/p_cld_media'
                questSendLanLogin       = $true
        # Companion startup: keep Quest Browser's insecure-origin chrome://flags entry on the phone LAN origin(s).
        questEnsureInsecureOriginFlag = $true
        # Companion close: delete the Quest Browser history entries on the phone LAN page and the control page.
        questClearHistoryOnExit = $true
        # If that selective delete fails: clear ALL history from this dialog range instead
        # (hour, day, week, fourweeks, all; "none" = no fallback).
        questClearHistoryFallback = 'day'
        # Companion close: close Quest Browser tabs on the phone LAN page (before the history clear).
        questCloseLanTabsOnExit = $true
        # Companion session: hold the Quest proximity sensor off (headset stays awake and on adb), turn it back on at cleanup.
        questKeepAwakeDuringSession = $true
        # Companion session: lock this PC when the xr page enters VR / AR (Enter VR / Enter AR) on the Quest
        # (quest_tools Watch-QuestXrLock.ps1, shared with a 3d_playlist_local workflow's). The watcher reads
        # this itself, as quest_tools' lockPcOnXrEnter fallback (quest-tools.json wins).
        questLockPcOnXrEnter = $true
        # Companion session (its keep-awake job, so questKeepAwakeDuringSession must be on): once the phone's
        # Keep Alive has run out (its 60 min session, not an export's) and the phone has not answered for this
        # many minutes since, and no 3d_playlist_local workflow runs, close the companion's Chromium so its
        # normal quit runs (as if you closed it). 0 = never.
        companionCloseAfterKeepAliveMinutes = 5
        # This repo's tiles (quest\LoopSegmentsControlTiles.ps1) on the shared Quest control page that quest_tools
        # hosts on this PC's LAN address (QuestControlHost.ps1); the phone LAN login also signs in to it.
        questControlPage        = $true
        questControlPort        = 18766
        # Open on Quest also opens the control page in its own Quest Browser tab.
        questControlPageOnQuest = $true
        # Control page SKYBOX Push / Update / Clear buttons, and removal of the server at companion close.
        questSkyboxWebDav       = $true
        # (3d_playlist_local's Quest session settings live in that repo: individual_transcode\quest\playlist-quest.json;
        # it still reads older questPlaylist* keys from this file when they are set.)
        webdavUser              = 'admin'
        webdavPassword          = ''
        iCloudDownloads         = ''
        # PC-signed USB install: empty = auto (lib\Get-LoopSegmentsSigning.ps1 Find-LoopSegmentsZsign).
        zsignExe                = ''
        notes                   = ''
    }
}

function Resolve-LoopSegmentsPhoneLanHostSourceValue {
    param(
        $Source,
        $PreferUsb
    )
    $raw = if ($null -eq $Source) { '' } else { ([string]$Source).Trim().ToLowerInvariant() }
    if ($raw -eq 'usb' -or $raw -eq 'current' -or $raw -eq 'phone') { return 'usb' }
    if ($raw -eq 'config' -or $raw -eq 'saved' -or $raw -eq 'json') { return 'config' }
    if ($null -ne $PreferUsb) {
        return $(if ([bool]$PreferUsb) { 'usb' } else { 'config' })
    }
    return 'config'
}

function Sync-LoopSegmentsPhoneLanHostSourceFields {
    param([hashtable] $Settings)
    if ($null -eq $Settings) { return $Settings }
    $source = $null
    $prefer = $null
    if ($Settings -is [System.Collections.IDictionary]) {
        if ($Settings.Contains('phoneLanHostSource')) { $source = $Settings['phoneLanHostSource'] }
        if ($Settings.Contains('preferUsbPhoneLanHost')) { $prefer = $Settings['preferUsbPhoneLanHost'] }
    }
    $resolved = Resolve-LoopSegmentsPhoneLanHostSourceValue -Source $source -PreferUsb $prefer
    $Settings['phoneLanHostSource'] = $resolved
    $Settings['preferUsbPhoneLanHost'] = ($resolved -eq 'usb')
    return $Settings
}

function Get-LoopSegmentsPhoneLanHostSource {
    $settings = Get-LoopSegmentsWindowsSettings
    return [string]$settings.phoneLanHostSource
}

function Test-LoopSegmentsPreferUsbPhoneLanHost {
    return ((Get-LoopSegmentsPhoneLanHostSource) -eq 'usb')
}

function Set-LoopSegmentsPhoneLanHostSourcePreference {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('usb', 'config')]
        [string] $Source,
        [switch] $Quiet
    )
    $settings = Get-LoopSegmentsWindowsSettings
    $settings.phoneLanHostSource = $Source.ToLowerInvariant()
    $settings.preferUsbPhoneLanHost = ($settings.phoneLanHostSource -eq 'usb')
    Save-LoopSegmentsWindowsSettings -Settings $settings -Quiet:$Quiet
    return $settings
}

function Get-LoopSegmentsWebDAVCredentials {
    param(
        [string] $UserOverride = '',
        [string] $PasswordOverride = ''
    )
    $settings = Get-LoopSegmentsWindowsSettings
    $user = if (-not [string]::IsNullOrWhiteSpace($UserOverride)) {
        $UserOverride.Trim()
    } elseif (-not [string]::IsNullOrWhiteSpace([string]$settings.webdavUser)) {
        [string]$settings.webdavUser
    } else {
        'admin'
    }
    $password = if (-not [string]::IsNullOrWhiteSpace($PasswordOverride)) {
        $PasswordOverride
    } elseif ($null -ne $settings.webdavPassword -and [string]$settings.webdavPassword.Length -gt 0) {
        [string]$settings.webdavPassword
    } else {
        # No built-in fallback: the password lives only in this PC's private json (copy it from the app's Export screen).
        Write-Warning 'webdavPassword is missing in windows\loop-segments-windows.json; phone WebDAV calls will be refused.'
        ''
    }
    return @{ User = $user; Password = $password }
}

function Read-LoopSegmentsWindowsConfigFile {
    param([string] $Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
        return $raw | ConvertFrom-Json
    } catch {
        Write-Warning "Could not parse $Path : $($_.Exception.Message)"
        return $null
    }
}

function Merge-LoopSegmentsWindowsSettings {
    param($FromFile)
    $merged = Get-DefaultLoopSegmentsWindowsSettings
    if ($null -eq $FromFile) { return $merged }
    foreach ($prop in $FromFile.PSObject.Properties) {
        if ($merged.Contains($prop.Name)) {
            $merged[$prop.Name] = $prop.Value
        }
    }
    return $merged
}

function Get-LoopSegmentsWindowsSettings {
    $path = Get-LoopSegmentsWindowsConfigPath
    $fromFile = Read-LoopSegmentsWindowsConfigFile -Path $path
    $merged = Merge-LoopSegmentsWindowsSettings -FromFile $fromFile
    Sync-LoopSegmentsPhoneLanHostSourceFields -Settings $merged
}

function Save-LoopSegmentsWindowsSettings {
    param(
        [hashtable] $Settings,
        [switch] $Quiet
    )
    $Settings = Sync-LoopSegmentsPhoneLanHostSourceFields -Settings $Settings
    $path = Get-LoopSegmentsWindowsConfigPath
    $ordered = [ordered]@{}
    foreach ($key in (Get-DefaultLoopSegmentsWindowsSettings).Keys) {
        $ordered[$key] = $Settings[$key]
    }
    $json = $ordered | ConvertTo-Json -Depth 4
    Set-Content -LiteralPath $path -Value $json -Encoding UTF8
    if (-not $Quiet) {
        Write-Host "Saved: $path"
    }
}

function Resolve-LoopSegmentsPath {
    param([string] $Path)
    $t = ([string]$Path).Trim().Trim('"')
    if ([string]::IsNullOrWhiteSpace($t)) { return '' }
    return [System.IO.Path]::GetFullPath(
        [Environment]::ExpandEnvironmentVariables(
            ($t -replace '/', [System.IO.Path]::DirectorySeparatorChar)
        )
    )
}

function Get-DefaultRcloneConfigPath {
    Join-Path $env:APPDATA 'rclone\rclone.conf'
}

function Get-StandardRcloneConfigCandidatePaths {
    @(
        (Get-DefaultRcloneConfigPath)
        (Join-Path $env:LOCALAPPDATA 'rclone\rclone.conf')
        (Join-Path $env:USERPROFILE '.config\rclone\rclone.conf')
    )
}

function Test-IsStandardRcloneConfigPath {
    param([string] $Path)
    $resolved = Resolve-LoopSegmentsPath $Path
    if ([string]::IsNullOrWhiteSpace($resolved)) { return $false }
    foreach ($candidate in Get-StandardRcloneConfigCandidatePaths) {
        if ($resolved -eq (Resolve-LoopSegmentsPath $candidate)) { return $true }
    }
    return $false
}

function Ensure-RcloneConfigFile {
    param([string] $ConfigPath)
    $path = Resolve-LoopSegmentsPath $ConfigPath
    if ([string]::IsNullOrWhiteSpace($path)) {
        throw 'Ensure-RcloneConfigFile: ConfigPath is required.'
    }
    if (Test-Path -LiteralPath $path) { return $path }
    $configDir = Split-Path -Parent $path
    if (-not [string]::IsNullOrWhiteSpace($configDir) -and -not (Test-Path -LiteralPath $configDir)) {
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
    }
    New-Item -ItemType File -Path $path -Force | Out-Null
    Write-Verbose "Created blank rclone config: $path"
    return $path
}

function Test-RcloneConfigPathForeignUser {
    param([string] $Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    if ($Path -match '(?i)^[A-Za-z]:\\Users\\([^\\]+)\\') {
        return ($Matches[1] -ne $env:USERNAME)
    }
    return $false
}

function Find-RcloneConfigPath {
    $settings = Get-LoopSegmentsWindowsSettings
    $override = Resolve-LoopSegmentsPath $settings.rcloneConfigPath
    if (-not [string]::IsNullOrWhiteSpace($override)) {
        # Copied json from another PC/user: ignore foreign absolute paths.
        if (Test-RcloneConfigPathForeignUser $override) {
            Write-Warning "Ignoring rcloneConfigPath from another Windows user; using auto-detect. Clear it with setup\Set-LoopSegmentsWindows.ps1 or setup\Setup-LoopSegmentsWindows.ps1."
            $override = $null
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($override)) {
        if (Test-Path -LiteralPath $override) { return $override }
        if (Test-IsStandardRcloneConfigPath $override) {
            return (Ensure-RcloneConfigFile -ConfigPath $override)
        }
        throw @"
rcloneConfigPath not found: $override

  Set rcloneConfigPath to "" in loop-segments-windows.json for auto (%APPDATA%\rclone\rclone.conf), or create that file, or fix the path if this json was copied from another PC.
  Tip: .\setup\Setup-LoopSegmentsWindows.ps1 clears foreign/stale absolute paths.
"@
    }
    if (-not [string]::IsNullOrWhiteSpace($env:RCLONE_CONFIG)) {
        $envPath = Resolve-LoopSegmentsPath $env:RCLONE_CONFIG
        if (Test-Path -LiteralPath $envPath) { return $envPath }
        if (Test-IsStandardRcloneConfigPath $envPath) {
            return (Ensure-RcloneConfigFile -ConfigPath $envPath)
        }
    }
    $rcloneExe = Find-RcloneExecutable
    if ($rcloneExe) {
        try {
            $fromRclone = (& $rcloneExe config file 2>$null | Out-String).Trim()
            if (-not [string]::IsNullOrWhiteSpace($fromRclone)) {
                $resolved = Resolve-LoopSegmentsPath $fromRclone
                if (Test-Path -LiteralPath $resolved) { return $resolved }
                if (Test-IsStandardRcloneConfigPath $resolved) {
                    return (Ensure-RcloneConfigFile -ConfigPath $resolved)
                }
            }
        } catch {
            # ignore
        }
    }
    foreach ($candidate in Get-StandardRcloneConfigCandidatePaths) {
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    return (Get-DefaultRcloneConfigPath)
}

function Find-RcloneExecutable {
    $settings = Get-LoopSegmentsWindowsSettings
    $override = Resolve-LoopSegmentsPath $settings.rcloneExe
    if (-not [string]::IsNullOrWhiteSpace($override)) {
        if (Test-Path -LiteralPath $override) { return $override }
        throw "rcloneExe not found: $override"
    }
    $cmd = Get-Command rclone -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Get-RcloneInvocation {
    $exe = Find-RcloneExecutable
    if (-not $exe) {
        throw 'rclone not found on PATH. Set rcloneExe in loop-segments-windows.json or install https://rclone.org/install/'
    }
    $configPath = Ensure-RcloneConfigFile -ConfigPath (Find-RcloneConfigPath)
    return @{
        Exe        = $exe
        ConfigPath = $configPath
        PrefixArgs = @('--config', $configPath)
    }
}

function Get-LoopSegmentsRcloneMountLogPath {
    # Local NTFS — rclone --log-file on P: (pCloud) fails with "cannot find the file specified".
    Join-Path $env:TEMP 'loopsegments-rclone-mount.log'
}

function Get-LoopSegmentsRcloneMountLogArchivePath {
    Join-Path $script:LoopSegmentsWindowsRoot 'rclone\loopsegments-rclone-mount.log'
}

function Clear-LoopSegmentsRcloneMountLog {
    # rclone writes on Temp. On quit/abort/next start, copy the last log to P: then delete Temp.
    $src = Get-LoopSegmentsRcloneMountLogPath
    $dst = Get-LoopSegmentsRcloneMountLogArchivePath
    try {
        if ((Test-Path -LiteralPath $src) -and ((Get-Item -LiteralPath $src).Length -gt 0)) {
            Copy-Item -LiteralPath $src -Destination $dst -Force -ErrorAction Stop
        }
    } catch {
        return
    }
    for ($i = 0; $i -lt 6; $i++) {
        try {
            if (Test-Path -LiteralPath $src) {
                Remove-Item -LiteralPath $src -Force -ErrorAction Stop
            }
            if (-not (Test-Path -LiteralPath $src)) { return }
        } catch {}
        Start-Sleep -Milliseconds 200
    }
    try {
        if (Test-Path -LiteralPath $src) {
            Set-Content -LiteralPath $src -Value '' -Encoding utf8
        }
    } catch {}
}

function Register-LoopSegmentsRcloneLogConsoleGuard {
    param([int] $RclonePid = 0)
    $src = Get-LoopSegmentsRcloneMountLogPath
    $dst = Get-LoopSegmentsRcloneMountLogArchivePath
    if (-not ('LoopSegmentsRcloneLogGuard' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
public static class LoopSegmentsRcloneLogGuard {
    public static string Src;
    public static string Dst;
    public static int RclonePid;
    public delegate bool HandlerRoutine(uint dwCtrlType);
    static HandlerRoutine _keep;
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetConsoleCtrlHandler(HandlerRoutine handler, bool add);
    public static void Register(string src, string dst, int rclonePid) {
        Src = src;
        Dst = dst;
        RclonePid = rclonePid;
        if (_keep == null) {
            _keep = OnCtrl;
            SetConsoleCtrlHandler(_keep, true);
        }
    }
    public static void SetRclonePid(int pid) { RclonePid = pid; }
    static bool OnCtrl(uint dwCtrlType) {
        try {
            if (RclonePid > 0) {
                try { Process.GetProcessById(RclonePid).Kill(); } catch {}
                Thread.Sleep(250);
            }
            if (!string.IsNullOrEmpty(Src) && File.Exists(Src) && new FileInfo(Src).Length > 0 && !string.IsNullOrEmpty(Dst)) {
                File.Copy(Src, Dst, true);
            }
            if (!string.IsNullOrEmpty(Src) && File.Exists(Src)) {
                try { File.Delete(Src); } catch {}
            }
        } catch {}
        return false;
    }
}
'@
    }
    [LoopSegmentsRcloneLogGuard]::Register($src, $dst, $RclonePid)
}

function Start-LoopSegmentsConsoleNoActivate {
    # New console without stealing focus (SW_SHOWMINNOACTIVE). Minimized on the taskbar.
    # -Hidden: no console window (background host; use for rclone serve dlna from companion).
    param(
        [Parameter(Mandatory = $true)][string] $FilePath,
        [string] $ArgumentList = '',
        [string] $WorkingDirectory = '',
        [switch] $Hidden
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $ArgumentList
    if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        $psi.WorkingDirectory = $WorkingDirectory
    }
    if ($Hidden) {
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
        return [System.Diagnostics.Process]::Start($psi)
    }
    if (-not ('LoopSegmentsShowWindow' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LoopSegmentsShowWindow {
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    public const int SW_SHOWMINNOACTIVE = 7;
}
'@ | Out-Null
    }
    $psi.UseShellExecute = $true
    $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Minimized
    $proc = [System.Diagnostics.Process]::Start($psi)
    if ($null -eq $proc) { return $null }
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 50
        try { $proc.Refresh() } catch {}
        if ($proc.HasExited) { break }
        if ($proc.MainWindowHandle -ne [IntPtr]::Zero) { break }
    }
    if ($proc.MainWindowHandle -ne [IntPtr]::Zero) {
        [void][LoopSegmentsShowWindow]::ShowWindow($proc.MainWindowHandle, 7)
    }
    return $proc
}

function Invoke-LoopSegmentsRclone {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]] $RcloneArgs)
    $inv = Get-RcloneInvocation
    $all = @()
    if ($inv.PrefixArgs) { $all += $inv.PrefixArgs }
    if ($RcloneArgs) { $all += $RcloneArgs }
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $inv.Exe @all
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prev
    if ($code -ne 0) { $global:LASTEXITCODE = $code }
    return $code
}

function Get-LoopSegmentsLANHost {
    param(
        [string] $Override = '',
        # When phoneLanHost is empty, read Wi-Fi IPv4 from USB-connected phone (pcapd).
        [switch] $AllowDiscover
    )
    $resolved = [string]$Override
    if (-not [string]::IsNullOrWhiteSpace($resolved)) {
        $resolved = $resolved.Trim()
    }
    if ([string]::IsNullOrWhiteSpace($resolved)) {
        $resolved = (Get-LoopSegmentsWindowsSettings).phoneLanHost
    }
    if ([string]::IsNullOrWhiteSpace($resolved)) {
        # Empty phoneLanHost: the address the companion found on this PC's network at its last start.
        $resolved = Get-LoopSegmentsCompanionLanHost
    }
    if ([string]::IsNullOrWhiteSpace($resolved) -and $AllowDiscover) {
        $resolved = Update-LoopSegmentsLANHostFromDiscovery -Quiet
    }
    if ([string]::IsNullOrWhiteSpace($resolved)) {
        throw @"
phoneLanHost is required.

  Copy loop-segments-windows.example.json to loop-segments-windows.json
  Run: .\setup\Set-LoopSegmentsLANHost.ps1            # USB phone Wi-Fi IP via pcapd
  Or:  .\setup\Set-LoopSegmentsLANHost.ps1 <phone-ip>
  Or:  .\lan\Discover-LoopSegmentsLanHost.ps1
"@
    }
    return ([string]$resolved).Trim()
}

function Test-LoopSegmentsLanHttpLooksLikeApp {
    param(
        [Parameter(Mandatory = $true)][string] $HostName,
        [int] $Port = 8765,
        [int] $TimeoutMs = 2000
    )
    $hostClean = $HostName.Trim().TrimEnd('/')
    if ($hostClean -match '^https?://') {
        try { $hostClean = ([Uri]$hostClean).Host } catch {}
    }
    if ([string]::IsNullOrWhiteSpace($hostClean) -or $Port -le 0) { return $false }

    $lanAuth = Get-LoopSegmentsPhoneWebDavAuthHeader
    $paths = @('/status.json', '/')
    foreach ($path in $paths) {
        $resp = $null
        try {
            $req = [System.Net.HttpWebRequest]::Create("http://${hostClean}:${Port}${path}")
            $req.Method = 'GET'
            $req.Timeout = $TimeoutMs
            $req.ReadWriteTimeout = $TimeoutMs
            $req.Proxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy()
            $req.UserAgent = 'LoopSegments-LanDiscover/1.0'
            $req.KeepAlive = $false
            foreach ($key in $lanAuth.Keys) { $req.Headers[$key] = [string]$lanAuth[$key] }
            if ($path -eq '/') {
                $req.Accept = 'text/html,application/xhtml+xml'
            }
            $resp = $req.GetResponse()
            $reader = New-Object System.IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
            try {
                $body = $reader.ReadToEnd()
            } finally {
                $reader.Close()
            }
            if ([string]::IsNullOrWhiteSpace($body)) { continue }
            if ($body.Length -gt 16000) { $body = $body.Substring(0, 16000) }
            # Reject Parking LAN logs on the same port if present on the subnet.
            if ($body -match 'Parking\s*[—\-]\s*LAN logs' -or $body -match '(?i)webautoparking') {
                continue
            }
            if ($path -eq '/status.json') {
                if ($body -match '"workingSourcePlayback"' -or
                    $body -match '"exportElapsedSeconds"' -or
                    $body -match '"backgroundFillPercent"' -or
                    $body -match 'pcld_ios_media') {
                    return $true
                }
                try {
                    $json = $body | ConvertFrom-Json
                    if ($null -ne $json.workingSourcePlayback -or
                        $null -ne $json.exportStartedAt -or
                        $null -ne $json.playbackStatusHTML) {
                        return $true
                    }
                } catch {}
            } else {
                if ($body -match 'Loop Segments' -and $body -match 'LAN (monitor|export)') {
                    return $true
                }
            }
        } catch {
            # try next path
        } finally {
            if ($null -ne $resp) {
                try { $resp.Close() } catch {}
                try { $resp.Dispose() } catch {}
            }
        }
    }
    return $false
}

function Get-LoopSegmentsIphoneLanIpv4ScriptPath {
    $repoRoot = Split-Path -Parent $script:LoopSegmentsWindowsRoot
    $candidates = @(
        (Join-Path (Split-Path -Parent $repoRoot) 'env_setup\lan\Get-IphoneLanIpv4.py')
        'P:\all_scripts\iOS apps\env_setup\lan\Get-IphoneLanIpv4.py'
        # Legacy path (pre env_setup/lan move)
        (Join-Path (Split-Path -Parent $repoRoot) 'env_setup\altserver_refresh\lan\Get-IphoneLanIpv4.py')
        'P:\all_scripts\iOS apps\env_setup\altserver_refresh\lan\Get-IphoneLanIpv4.py'
    )
    foreach ($c in $candidates) {
        if (-not [string]::IsNullOrWhiteSpace($c) -and (Test-Path -LiteralPath $c)) {
            return $c
        }
    }
    return $null
}

function Test-LoopSegmentsSameIpv4Slash24 {
    param(
        [Parameter(Mandatory = $true)][string] $IpA,
        [Parameter(Mandatory = $true)][string] $IpB
    )
    try {
        $a = [System.Net.IPAddress]::Parse($IpA.Trim()).GetAddressBytes()
        $b = [System.Net.IPAddress]::Parse($IpB.Trim()).GetAddressBytes()
        if ($a.Length -ne 4 -or $b.Length -ne 4) { return $false }
        return ($a[0] -eq $b[0] -and $a[1] -eq $b[1] -and $a[2] -eq $b[2])
    } catch {
        return $false
    }
}

function Get-LoopSegmentsPcLanIpv4Addresses {
    $skipAlias = '(?i)loopback|clash|meta|mihomo|wintun|wireguard|nord|mullvad|vpn|tap-windows|tun\b|vethernet|hyper-v|docker|wsl|virtualbox|vmware|localdevvpn|stosvpn|zerotier|hamachi|radmin'
    $out = [System.Collections.Generic.List[string]]::new()
    try {
        $addrs = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object {
                $_.IPAddress -and
                $_.IPAddress -notmatch '^(127\.|169\.254\.|198\.18\.)' -and
                ($_.PrefixOrigin -ne 'WellKnown') -and
                (-not ($_.InterfaceAlias -and $_.InterfaceAlias -match $skipAlias))
            }
        foreach ($a in @($addrs)) {
            $ip = [string]$a.IPAddress
            if ($ip -and -not ($out -contains $ip)) { [void]$out.Add($ip) }
        }
    } catch {}
    return @($out.ToArray())
}

function Test-LoopSegmentsIpOnPcNetwork {
    param([string] $Ip)
    if ([string]::IsNullOrWhiteSpace($Ip)) { return $false }
    foreach ($pc in @(Get-LoopSegmentsPcLanIpv4Addresses)) {
        if (Test-LoopSegmentsSameIpv4Slash24 -IpA $pc -IpB $Ip) { return $true }
    }
    return $false
}

function Get-LoopSegmentsCompanionLanHost {
    # phoneLanHost from the companion's lan_config.json, only while it is on a network this PC is on now
    # (so an address left from another network is never used). '' otherwise.
    $path = Join-Path $script:LoopSegmentsWindowsRoot 'pcloud_web_companion\lan_config.json'
    if (-not (Test-Path -LiteralPath $path)) { return '' }
    try {
        $ip = ([string](Get-Content -LiteralPath $path -Raw | ConvertFrom-Json).phoneLanHost).Trim()
        if (Test-LoopSegmentsIpOnPcNetwork -Ip $ip) { return $ip }
    } catch {}
    return ''
}

function Select-LoopSegmentsLanServer {
    # Which of these addresses is the phone app's LAN server ('' = none)? All are asked at once, within one
    # time limit. Told by the login name (realm) in its 401, not by an open port: a TUN proxy (Clash / mihomo)
    # accepts a connection to every address. No login is sent: a scan can meet any device.
    param(
        [Parameter(Mandatory = $true)][string[]] $Ips,
        [int] $Port = 8765,
        [int] $TimeoutMs = 3000
    )
    Add-Type -AssemblyName System.Net.Http
    $handler = [System.Net.Http.HttpClientHandler]::new()
    $handler.UseProxy = $false
    $handler.AllowAutoRedirect = $false
    $client = [System.Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromMilliseconds($TimeoutMs)
    try {
        $probes = @(foreach ($ip in $Ips) {
            [pscustomobject]@{
                Ip   = $ip
                Task = $client.GetAsync("http://${ip}:${Port}/status.json", [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead)
            }
        })
        $until = [datetime]::UtcNow.AddMilliseconds($TimeoutMs + 500)
        do {
            $left = 0
            foreach ($p in $probes) {
                if (-not $p.Task.IsCompleted) { $left++; continue }
                if ([string]$p.Task.Status -ne 'RanToCompletion') { continue }
                if ([string]$p.Task.Result.Headers.WwwAuthenticate -match 'realm="Loop Segments LAN"') { return $p.Ip }
            }
            if ($left) { Start-Sleep -Milliseconds 100 }
        } while ($left -and [datetime]::UtcNow -lt $until)
        return ''
    } finally {
        $client.Dispose()
    }
}

function Find-LoopSegmentsPhoneOnPcNetwork {
    # The phone's IPv4 on a network this PC is on now (empty phoneLanHost): every address of each PC /24
    # is asked on the LAN port (Select-LoopSegmentsLanServer). Nothing answers (app closed): the address over
    # USB, if it is on one of those /24s. '' when not found.
    param(
        [int] $Port = 0,
        # Repeat the port scan for up to this long (the app was just opened).
        [int] $WaitSec = 0,
        [switch] $SkipUsb
    )
    if ($Port -le 0) { $Port = Get-LoopSegmentsLanPort }
    $until = [datetime]::UtcNow.AddSeconds($WaitSec)
    do {
        $pcIps = @(Get-LoopSegmentsPcLanIpv4Addresses)
        if ($pcIps.Count -eq 0) { return '' }
        $nets = @($pcIps | ForEach-Object { $_.Substring(0, $_.LastIndexOf('.')) } | Select-Object -Unique)
        $ips = @(foreach ($net in $nets) { foreach ($h in 1..254) { "$net.$h" } }) | Where-Object { $pcIps -notcontains $_ }
        $found = Select-LoopSegmentsLanServer -Ips $ips -Port $Port
        if ($found) { return $found }
        $again = [datetime]::UtcNow -lt $until
        if ($again) { Start-Sleep -Seconds 2 }
    } while ($again)
    if (-not $SkipUsb) {
        try {
            $usb = Get-LoopSegmentsIphoneLanIpv4ViaUsb -Quiet
            if ($usb.Ok -and (Test-LoopSegmentsIpOnPcNetwork -Ip $usb.Ip)) { return ([string]$usb.Ip).Trim() }
        } catch {}
    }
    return ''
}

function Find-LoopSegmentsPhoneIpByWifiMac {
    # The USB iPhone's IPv4 on a network this PC is on, found by its Wi-Fi hardware address: read the
    # address over USB (LoopSegments-UsbInfo.py wifi-assoc; iOS uses a private address per network,
    # this is the current one), ping every host of each PC /24 once so Windows resolves them, then
    # look the address up in the neighbour (ARP) table. $null when the phone is not on Wi-Fi or not
    # on any network of this PC. Needs no traffic from the phone.
    param(
        [Parameter(Mandatory = $true)] $Runtime,
        [Parameter(Mandatory = $true)][string] $InfoPy,
        [switch] $Quiet
    )
    $a = Invoke-LoopSegmentsPythonRuntime -Runtime $Runtime -ArgumentList @($InfoPy, 'wifi-assoc')
    $line = @($a.Lines | Where-Object { $_ -match '^ASSOCIATED\t' }) | Select-Object -Last 1
    if (-not $line -or $line -notmatch 'mac=([0-9a-fA-F:]{17})') { return $null }
    $mac = $Matches[1].ToUpperInvariant().Replace(':', '-')
    $pcIps = @(Get-LoopSegmentsPcLanIpv4Addresses)
    if (-not $pcIps) { return $null }
    if (-not $Quiet) { Write-Host "[lan-discover] USB: phone Wi-Fi address $mac - looking it up on this PC's network(s)…" }
    # Two sweeps: a sleeping phone can answer the first address request too late (seen right after
    # this PC switched networks), the second one, slower, usually catches it.
    foreach ($pingMs in 400, 1000) {
        $tasks = [System.Collections.Generic.List[object]]::new()
        foreach ($pc in $pcIps) {
            $p = $pc.Split('.')
            foreach ($h in 1..254) {
                $ip = "$($p[0]).$($p[1]).$($p[2]).$h"
                if ($ip -ne $pc) { [void]$tasks.Add([System.Net.NetworkInformation.Ping]::new().SendPingAsync($ip, $pingMs)) }
            }
        }
        try { [void][System.Threading.Tasks.Task]::WaitAll($tasks.ToArray(), $pingMs + 2600) } catch {}
        # Only an entry on one of this PC's current /24s: the table can keep entries from a network the
        # PC has left.
        foreach ($n in @(Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue)) {
            if ($n.LinkLayerAddress -ne $mac -or $n.State -in @('Unreachable', 'Incomplete')) { continue }
            $nIp = [string]$n.IPAddress
            foreach ($pc in $pcIps) {
                if (Test-LoopSegmentsSameIpv4Slash24 -IpA $pc -IpB $nIp) { return $nIp }
            }
        }
    }
    return $null
}

function Get-LoopSegmentsIphoneLanIpv4ViaUsb {
    param([switch] $Quiet)

    $pyHelper = Join-Path $PSScriptRoot 'Get-LoopSegmentsPython.ps1'
    if ((Test-Path -LiteralPath $pyHelper) -and -not (Get-Command Get-LoopSegmentsPythonRuntime -ErrorAction SilentlyContinue)) {
        . $pyHelper
    }
    if (-not (Get-Command Get-LoopSegmentsPythonRuntime -ErrorAction SilentlyContinue)) {
        return [pscustomobject]@{ Ok = $false; Ip = $null; Source = $null; ExitCode = 1; Error = 'Get-LoopSegmentsPython.ps1 not loaded' }
    }

    $scriptPath = Get-LoopSegmentsIphoneLanIpv4ScriptPath
    if ([string]::IsNullOrWhiteSpace($scriptPath)) {
        return [pscustomobject]@{
            Ok       = $false
            Ip       = $null
            Source   = $null
            ExitCode = 1
            Error    = 'Missing env_setup\lan\Get-IphoneLanIpv4.py'
        }
    }

    $rt = Get-LoopSegmentsPythonRuntime -RequirePymobiledevice3
    if ($null -eq $rt) {
        $rt = Get-LoopSegmentsPythonRuntime
    }
    if ($null -eq $rt) {
        return [pscustomobject]@{
            Ok       = $false
            Ip       = $null
            Source   = $null
            ExitCode = 1
            Error    = 'No suitable Python runtime (need 3.12 + pymobiledevice3)'
        }
    }

    # First: the phone's own address on en0 (Wi-Fi) from the DVT network monitor. Exact; pcapd below
    # sniffs packets and can pick a peer (this PC, a headset). Empty when nothing is open on Wi-Fi.
    $netmonPy = Join-Path $script:LoopSegmentsWindowsRoot 'usb\LoopSegments-UsbInfo.py'
    if (Test-Path -LiteralPath $netmonPy) {
        if (-not $Quiet) {
            Write-Host "[lan-discover] USB: reading the phone's Wi-Fi IPv4 from its network monitor ($($rt.Display))…"
        }
        $nm = Invoke-LoopSegmentsPythonRuntime -Runtime $rt -ArgumentList @($netmonPy, 'wifi-ip')
        $nmLine = @($nm.Lines | Where-Object { $_ -match '^WIFI_IP\t' }) | Select-Object -Last 1
        if ($nmLine -and $nmLine -match '^WIFI_IP\t(\d+\.\d+\.\d+\.\d+)') {
            return [pscustomobject]@{
                Ok       = $true
                Ip       = $Matches[1]
                Source   = 'usb-dvt-netmon'
                ExitCode = 0
                Error    = ''
            }
        }

        # Second (no Wi-Fi traffic, e.g. idle on the phone LAN, which has no gateway): the phone's
        # Wi-Fi hardware address over USB, then this PC's neighbour table after one ping sweep of its
        # own /24s. Exact when the phone is on a network this PC is on.
        $arpIp = Find-LoopSegmentsPhoneIpByWifiMac -Runtime $rt -InfoPy $netmonPy -Quiet:$Quiet
        if ($arpIp) {
            return [pscustomobject]@{
                Ok       = $true
                Ip       = $arpIp
                Source   = 'usb-mac-arp'
                ExitCode = 0
                Error    = ''
            }
        }
    }

    if (-not $Quiet) {
        Write-Host "[lan-discover] USB pcapd: reading phone Wi-Fi IPv4 ($($rt.Display))…"
    }
    # pcapd often sees this PC as a peer: never report the PC's own addresses as the phone.
    if ([string]::IsNullOrWhiteSpace($env:LOOP_SEGMENTS_EXCLUDE_LAN_IPS)) {
        $env:LOOP_SEGMENTS_EXCLUDE_LAN_IPS = (@(Get-LoopSegmentsPcLanIpv4Addresses) -join ',')
    }

    $result = Invoke-LoopSegmentsPythonRuntime -Runtime $rt -ArgumentList @('-u', $scriptPath)
    $jsonLine = @($result.Lines | Where-Object { $_.Trim().StartsWith('{') }) | Select-Object -Last 1
    $errText = (@($result.Lines | Where-Object { $_ -notmatch '^\s*\{' })) -join "`n"
    $ip = $null
    $source = $null
    if ($jsonLine) {
        try {
            $obj = $jsonLine | ConvertFrom-Json
            if ($obj.ip) { $ip = [string]$obj.ip }
            if ($obj.source) { $source = [string]$obj.source }
            if ($obj.ok -eq $true -and $ip) {
                return [pscustomobject]@{
                    Ok       = $true
                    Ip       = $ip.Trim()
                    Source   = $source
                    ExitCode = [int]$result.ExitCode
                    Error    = $errText
                }
            }
        } catch {}
    }
    return [pscustomobject]@{
        Ok       = $false
        Ip       = $ip
        Source   = $source
        ExitCode = [int]$result.ExitCode
        Error    = $errText
    }
}

function Update-LoopSegmentsLANHostFromDiscovery {
    param(
        [switch] $Force,
        [switch] $Quiet,
        [int] $Port = 0
    )
    Initialize-LoopSegmentsWindowsConfig
    $settings = Get-LoopSegmentsWindowsSettings
    if ($Port -le 0) { $Port = Get-LoopSegmentsLanPort }
    $current = ([string]$settings.phoneLanHost).Trim()

    if (-not $Force -and -not [string]::IsNullOrWhiteSpace($current)) {
        if (Test-LoopSegmentsLanHttpLooksLikeApp -HostName $current -Port $Port) {
            if (-not $Quiet) {
                Write-Host "[lan-discover] keep configured $current (reachable on :$Port)"
            }
            return $current
        }
        if (-not $Quiet) {
            Write-Warning "[lan-discover] configured $current not reachable — reading the phone Wi-Fi IP over USB…"
        }
    } elseif (-not $Quiet) {
        Write-Host "[lan-discover] resolving phone Wi-Fi IP via USB (network monitor, then ARP by Wi-Fi address, then pcapd)"
    }

    $usb = Get-LoopSegmentsIphoneLanIpv4ViaUsb -Quiet:$Quiet
    if (-not $usb.Ok -or [string]::IsNullOrWhiteSpace($usb.Ip)) {
        if (-not $Quiet) {
            $hint = if ($usb.Error) { $usb.Error.Trim() } else { "exit $($usb.ExitCode)" }
            Write-Warning "[lan-discover] USB did not return a phone Wi-Fi IP ($hint). Plug in USB, unlock phone, join Wi-Fi."
        }
        return $null
    }

    $pick = $usb.Ip.Trim()
    $pcIps = @(Get-LoopSegmentsPcLanIpv4Addresses)
    $onSame = $false
    foreach ($pc in $pcIps) {
        if (Test-LoopSegmentsSameIpv4Slash24 -IpA $pick -IpB $pc) {
            $onSame = $true
            break
        }
    }
    if (-not $Quiet) {
        if ($onSame) {
            Write-Host "[lan-discover] phone $pick and PC appear on the same /24"
        } else {
            $pcList = if ($pcIps.Count -gt 0) { $pcIps -join ', ' } else { '(none)' }
            Write-Warning "[lan-discover] phone $pick not on PC /24 ($pcList) — run lan\Invoke-LoopSegmentsPhoneLanRecoverIfNeeded.ps1 (or companion recover) to align subnet"
        }
    }

    if ($pick -ne $current) {
        $settings.phoneLanHost = $pick
        Save-LoopSegmentsWindowsSettings -Settings $settings -Quiet:$Quiet
        if (-not $Quiet) {
            Write-Host "[lan-discover] phoneLanHost -> $pick (source=$($usb.Source))"
        }
    } elseif (-not $Quiet) {
        Write-Host "[lan-discover] phoneLanHost already $pick"
    }
    return $pick
}

function Get-LoopSegmentsMountDriveLetter {
    param([string] $Override = '')
    if (-not [string]::IsNullOrWhiteSpace($Override)) {
        $o = $Override.Trim().ToUpperInvariant()
        if ($o.Length -lt 1) { return 'L' }
        return $o.Substring(0, 1)
    }
    $letter = [string](Get-LoopSegmentsWindowsSettings).mountDriveLetter
    if ([string]::IsNullOrWhiteSpace($letter)) { return 'L' }
    $letter = $letter.Trim().ToUpperInvariant()
    if ($letter.Length -lt 1) { return 'L' }
    return $letter.Substring(0, 1)
}

function Get-LoopSegmentsOccupiedDriveLetters {
    $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $drives = @()
    try {
        $rawDrives = [System.IO.DriveInfo]::GetDrives()
        if ($null -ne $rawDrives) { $drives = @($rawDrives | Where-Object { $null -ne $_ }) }
    } catch { $drives = @() }
    foreach ($d in $drives) {
        if ($null -eq $d) { continue }
        try {
            $name = [string]$d.Name
            if ($name.Length -ge 1) {
                [void]$set.Add($name.Substring(0, 1))
            }
        } catch { }
    }
    Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | ForEach-Object {
        $n = [string]$_.Name
        if ($n.Length -eq 1) { [void]$set.Add($n) }
    }
    # Comma prevents PowerShell from enumerating an empty HashSet into $null.
    return ,$set
}

function Test-LoopSegmentsRcloneCommandLineIsOurMount {
    param([string] $CommandLine)
    $cmd = [string]$CommandLine
    if ([string]::IsNullOrWhiteSpace($cmd) -or $cmd -notmatch '(?i)\bmount\b') {
        return $false
    }
    $remote = 'loopsegments'
    if (Get-Command Get-LoopSegmentsRcloneRemoteName -ErrorAction SilentlyContinue) {
        try {
            $resolved = [string](Get-LoopSegmentsRcloneRemoteName)
            if (-not [string]::IsNullOrWhiteSpace($resolved)) {
                $remote = $resolved.Trim()
            }
        } catch { }
    }
    $remoteToken = [regex]::Escape("${remote}:")
    return [bool]($cmd -match $remoteToken)
}

function Test-LoopSegmentsRcloneCommandLineIsOurDlna {
    param(
        [string] $CommandLine,
        [string] $RemoteName = ''
    )
    $cmd = [string]$CommandLine
    if ([string]::IsNullOrWhiteSpace($cmd)) { return $false }
    if ($cmd -notmatch '(?i)\bserve\b' -or $cmd -notmatch '(?i)\bdlna\b') {
        return $false
    }
    $remote = 'loopsegments'
    if (-not [string]::IsNullOrWhiteSpace($RemoteName)) {
        $remote = $RemoteName.Trim()
    } elseif (Get-Command Get-LoopSegmentsRcloneRemoteName -ErrorAction SilentlyContinue) {
        try {
            $resolved = [string](Get-LoopSegmentsRcloneRemoteName)
            if (-not [string]::IsNullOrWhiteSpace($resolved)) {
                $remote = $resolved.Trim()
            }
        } catch { }
    }
    $remoteToken = [regex]::Escape("${remote}:")
    if ($cmd -match $remoteToken) { return $true }
    if ($cmd -match '(?i)LoopSegments') { return $true }
    if ($cmd -match '(?i)--name[= ]"?Loop Segments"?') { return $true }
    return $false
}

function Get-LoopSegmentsRcloneDlnaAddr {
    param([string] $Override = '')
    if (-not [string]::IsNullOrWhiteSpace($Override)) { return $Override.Trim() }
    $settings = Get-LoopSegmentsWindowsSettings
    $raw = ''
    try { $raw = [string]$settings.rcloneDlnaAddr } catch { $raw = '' }
    if ([string]::IsNullOrWhiteSpace($raw)) { return ':7879' }
    return $raw.Trim()
}

function Get-LoopSegmentsRcloneDlnaName {
    param([string] $Override = '')
    if (-not [string]::IsNullOrWhiteSpace($Override)) { return $Override.Trim() }
    $settings = Get-LoopSegmentsWindowsSettings
    $raw = ''
    try { $raw = [string]$settings.rcloneDlnaName } catch { $raw = '' }
    if ([string]::IsNullOrWhiteSpace($raw)) { return 'Loop Segments' }
    return $raw.Trim()
}

function Stop-LoopSegmentsPhoneRcloneDlna {
    <#
    .SYNOPSIS
      Kill phone rclone serve dlna + Serve-LoopSegmentsRcloneDlna.ps1 consoles in-process.
    #>
    param(
        [string] $RemoteName = '',
        [switch] $Quiet
    )

    $remote = if (-not [string]::IsNullOrWhiteSpace($RemoteName)) {
        $RemoteName.Trim()
    } else {
        try { Get-LoopSegmentsRcloneRemoteName } catch { 'loopsegments' }
    }
    $stoppedRclone = 0
    $stoppedPs = 0
    $selfPid = $PID

    Get-LoopSegmentsWin32Processes -Name 'rclone.exe' | ForEach-Object {
        $cmd = [string]$_.CommandLine
        if (-not (Test-LoopSegmentsRcloneCommandLineIsOurDlna -CommandLine $cmd -RemoteName $remote)) { return }
        if (-not $Quiet) {
            Write-Host "[rclone-dlna] Kill serve dlna rclone PID $($_.ProcessId)"
        }
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
        $stoppedRclone++
    }

    Get-LoopSegmentsWin32Processes | Where-Object {
        $_.ProcessId -ne $selfPid -and
        $_.Name -match '(?i)^(powershell|pwsh)(\.exe)?$' -and
        [string]$_.CommandLine -match 'Serve-LoopSegmentsRcloneDlna\.ps1'
    } | ForEach-Object {
        if (-not $Quiet) {
            Write-Host "[rclone-dlna] Kill DLNA console PID $($_.ProcessId)"
        }
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
        $stoppedPs++
    }

    if (($stoppedRclone -gt 0 -or $stoppedPs -gt 0) -and -not $Quiet) {
        Write-Host "[rclone-dlna] Stopped phone DLNA serve (${stoppedRclone} rclone, ${stoppedPs} console)"
        Start-Sleep -Milliseconds 400
    }

    return [pscustomobject]@{
        Rclone     = $stoppedRclone
        PowerShell = $stoppedPs
    }
}

function Get-LoopSegmentsWin32Processes {
    param([string] $Name = '')
    # Get-CimInstance returns $null when nothing matches. @($null) is a 1-element
    # array, so foreach would call methods on $null ("You cannot call a method on a null-valued expression").
    $raw = $null
    try {
        if ([string]::IsNullOrWhiteSpace($Name)) {
            $raw = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue
        } else {
            $raw = Get-CimInstance Win32_Process -Filter "Name = '$Name'" -ErrorAction SilentlyContinue
        }
    } catch {
        return @()
    }
    if ($null -eq $raw) { return @() }
    return @($raw | Where-Object { $null -ne $_ })
}

function Get-LoopSegmentsRcloneMountedDriveLetters {
    $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $procs = Get-LoopSegmentsWin32Processes -Name 'rclone.exe'
    foreach ($proc in $procs) {
        $cmd = [string]$proc.CommandLine
        if (-not (Test-LoopSegmentsRcloneCommandLineIsOurMount -CommandLine $cmd)) {
            continue
        }
        # rclone mount <remote:path> <X:> [flags]
        if ($cmd -match '(?i)\bmount\s+\S+\s+["'']?([A-Za-z]):(?:\\)?["'']?(?:\s|$)') {
            $ch = [string]$Matches[1]
            if ($ch.Length -ge 1) {
                [void]$set.Add($ch.ToUpperInvariant())
            }
        }
    }
    return ,$set
}

function Stop-LoopSegmentsPhoneRcloneMount {
    <#
    .SYNOPSIS
      Kill phone rclone mount + mount console in-process.

    .DESCRIPTION
      Used before companion finish spawns any new work that must not hang on a dead
      WinFsp letter (InitializeDefaultDrives). Does not Remove-PSDrive / Test-Path the
      mount letter — those can block forever on a wedged drive.
    #>
    param(
        [string] $DriveLetter = '',
        [switch] $Quiet
    )

    $letters = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (-not [string]::IsNullOrWhiteSpace($DriveLetter)) {
        $ch = ([string]$DriveLetter).Trim().ToUpperInvariant().Substring(0, 1)
        [void]$letters.Add($ch)
    }
    try {
        $preferred = [string](Get-LoopSegmentsMountDriveLetter)
        if (-not [string]::IsNullOrWhiteSpace($preferred)) {
            [void]$letters.Add($preferred.Trim().ToUpperInvariant().Substring(0, 1))
        }
    } catch {}
    try {
        foreach ($mounted in @(Get-LoopSegmentsRcloneMountedDriveLetters)) {
            if (-not [string]::IsNullOrWhiteSpace($mounted)) {
                [void]$letters.Add(([string]$mounted).Trim().ToUpperInvariant().Substring(0, 1))
            }
        }
    } catch {}
    if ($letters.Count -eq 0) { [void]$letters.Add('L') }

    $stoppedRclone = 0
    $stoppedPs = 0
    $selfPid = $PID

    # Close Explorer tabs on the mount before it disappears (else "Location is not available").
    foreach ($letter in @($letters)) {
        try { [void](Close-LoopSegmentsExplorerWindowsOnDrive -DriveRoot "${letter}:\") } catch {}
    }

    Get-LoopSegmentsWin32Processes -Name 'rclone.exe' | ForEach-Object {
        $cmd = [string]$_.CommandLine
        if (-not (Test-LoopSegmentsRcloneCommandLineIsOurMount -CommandLine $cmd)) { return }
        if (-not $Quiet) {
            Write-Host "[rclone] Kill mount rclone PID $($_.ProcessId) before Wi-Fi bounce / Home"
        }
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
        $stoppedRclone++
    }

    Get-LoopSegmentsWin32Processes | Where-Object {
        $_.ProcessId -ne $selfPid -and
        $_.Name -match '(?i)^(powershell|pwsh)(\.exe)?$' -and
        [string]$_.CommandLine -match 'Mount-LoopSegmentsRclone\.ps1'
    } | ForEach-Object {
        if (-not $Quiet) {
            Write-Host "[rclone] Kill mount console PID $($_.ProcessId)"
        }
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
        $stoppedPs++
    }

    # Do not Remove-PSDrive / Test-Path — dead WinFsp letters hang those forever.
    foreach ($letter in @($letters)) {
        $driveRoot = "${letter}:"
        try {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = "$env:SystemRoot\System32\cmd.exe"
            $psi.Arguments = "/c net use ${driveRoot} /delete /y"
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            if ($null -ne $p -and -not $p.WaitForExit(3000)) {
                try { $p.Kill() } catch {}
            }
        } catch {}
        if (Get-Command Update-ExplorerForMappedDrive -ErrorAction SilentlyContinue) {
            try { Update-ExplorerForMappedDrive -DriveRoot "${driveRoot}\" -Removed } catch {}
        }
    }

    if (($stoppedRclone -gt 0 -or $stoppedPs -gt 0) -and -not $Quiet) {
        $list = (@($letters) | Sort-Object) -join ','
        Write-Host "[rclone] Stopped phone mount (${stoppedRclone} rclone, ${stoppedPs} console) so new pwsh will not hang on dead ${list}:"
        Start-Sleep -Milliseconds 600
    }

    $dlna = $null
    try {
        $dlna = Stop-LoopSegmentsPhoneRcloneDlna -Quiet:$Quiet
    } catch {
        $dlna = [pscustomobject]@{ Rclone = 0; PowerShell = 0 }
    }

    return [pscustomobject]@{
        Rclone       = $stoppedRclone
        PowerShell   = $stoppedPs
        DriveLetters = @($letters)
        DlnaRclone   = $(if ($null -ne $dlna) { [int]$dlna.Rclone } else { 0 })
        DlnaPowerShell = $(if ($null -ne $dlna) { [int]$dlna.PowerShell } else { 0 })
    }
}

function Test-LoopSegmentsRcloneMountOnDrive {
    param([Parameter(Mandatory = $true)][string] $DriveLetter)
    $letter = ([string]$DriveLetter).Trim().ToUpperInvariant()
    if ($letter.Length -lt 1) { return $false }
    $letter = $letter.Substring(0, 1)
    $ours = Get-LoopSegmentsRcloneMountedDriveLetters
    if ($null -eq $ours) { return $false }
    return $ours.Contains($letter)
}

function Get-LoopSegmentsFreeMountDriveLetters {
    $occupied = Get-LoopSegmentsOccupiedDriveLetters
    $free = [System.Collections.Generic.List[string]]::new()
    foreach ($code in 68..90) {
        $ch = [string][char]$code
        $taken = ($null -ne $occupied -and $occupied.Contains($ch))
        if (-not $taken -and -not (Test-Path -LiteralPath "${ch}:\")) {
            $free.Add($ch)
        }
    }
    return @($free)
}

function Set-LoopSegmentsMountDriveLetter {
    param([Parameter(Mandatory = $true)][string] $DriveLetter)
    $raw = ([string]$DriveLetter).Trim().ToUpperInvariant()
    if ($raw.Length -lt 1) { return }
    $letter = $raw.Substring(0, 1)
    $settings = Get-LoopSegmentsWindowsSettings
    $prev = ([string]$settings.mountDriveLetter).Trim().ToUpperInvariant()
    if ($prev.Length -ge 1 -and $prev.Substring(0, 1) -eq $letter) {
        return
    }
    $settings.mountDriveLetter = $letter
    Save-LoopSegmentsWindowsSettings -Settings $settings -Quiet
}

function Resolve-LoopSegmentsMountDriveLetter {
    <#
      Prefer json / -DriveLetter. Reuse only an existing loopsegments rclone mount (not Koofr/other remotes).
      If the preferred letter is taken by something else, pick a random free D–Z and optionally save it to json.
    #>
    param(
        [string] $Override = '',
        [switch] $PersistIfChanged
    )
    $preferred = [string](Get-LoopSegmentsMountDriveLetter -Override $Override)
    if ([string]::IsNullOrWhiteSpace($preferred)) { $preferred = 'L' }
    $preferred = $preferred.Trim().ToUpperInvariant().Substring(0, 1)

    $ours = Get-LoopSegmentsRcloneMountedDriveLetters
    if ($null -ne $ours -and $ours.Contains($preferred)) {
        return $preferred
    }
    $existingOurs = @($ours)
    if ($existingOurs.Count -gt 0) {
        $picked = [string]$existingOurs[0]
        if ([string]::IsNullOrWhiteSpace($picked)) {
            $picked = $preferred
        } else {
            $picked = $picked.Trim().ToUpperInvariant().Substring(0, 1)
        }
        Write-Host "Phone rclone already mounted on ${picked}: (loopsegments remote). Reusing it instead of ${preferred}:."
        if ($PersistIfChanged) {
            try {
                Set-LoopSegmentsMountDriveLetter -DriveLetter $picked
                Write-Host "Saved mountDriveLetter=${picked} to loop-segments-windows.json (Unstick/companion will use it)."
            } catch {
                Write-Warning "Could not save mountDriveLetter=${picked}: $($_.Exception.Message)"
            }
        }
        return $picked
    }
    $occupied = Get-LoopSegmentsOccupiedDriveLetters
    if ($null -ne $occupied -and -not $occupied.Contains($preferred) -and -not (Test-Path -LiteralPath "${preferred}:\")) {
        return $preferred
    }

    $free = @(Get-LoopSegmentsFreeMountDriveLetters)
    if ($free.Count -eq 0) {
        throw "No free drive letters (D-Z) for the phone rclone mount (preferred ${preferred}: is in use)."
    }
    $picked = [string]($free | Get-Random)
    Write-Warning "Drive ${preferred}: is already in use. Mounting the phone on ${picked}: instead."
    if ($PersistIfChanged) {
        try {
            Set-LoopSegmentsMountDriveLetter -DriveLetter $picked
            Write-Host "Saved mountDriveLetter=${picked} to loop-segments-windows.json (Unstick/companion will use it)."
        } catch {
            Write-Warning "Could not save mountDriveLetter=${picked}: $($_.Exception.Message)"
        }
    }
    return $picked
}

function Get-LoopSegmentsRcloneRemoteName {
    param([string] $Override = '')
    if (-not [string]::IsNullOrWhiteSpace($Override)) { return $Override.Trim() }
    $name = [string](Get-LoopSegmentsWindowsSettings).rcloneRemoteName
    if ([string]::IsNullOrWhiteSpace($name)) { return 'loopsegments' }
    return $name.Trim()
}

function Get-LoopSegmentsLanPort {
    param([int] $Override = 0)
    if ($Override -gt 0) { return $Override }
    $port = (Get-LoopSegmentsWindowsSettings).lanPort
    if ($null -eq $port -or [int]$port -le 0) { return 8765 }
    return [int]$port
}

function Get-LoopSegmentsMinLanThroughputMbps {
    param([double] $Override = 0)
    if ($Override -gt 0) { return [double]$Override }
    $settings = Get-LoopSegmentsWindowsSettings
    $raw = $null
    # StrictMode-safe: missing key must not throw when older json/defaults omit the field.
    if ($null -ne $settings) {
        if ($settings -is [System.Collections.IDictionary]) {
            if ($settings.Contains('minLanThroughputMbps')) {
                $raw = $settings['minLanThroughputMbps']
            }
        } elseif ($null -ne $settings.PSObject.Properties['minLanThroughputMbps']) {
            $raw = $settings.PSObject.Properties['minLanThroughputMbps'].Value
        }
    }
    if ($null -eq $raw) { return 40 }
    try {
        $n = [double]$raw
    } catch {
        return 40
    }
    if ($n -le 0) { return 40 }
    return $n
}

function Get-LoopSegmentsPhoneLanBaseUrl {
    param(
        [string] $PhoneHostOverride = '',
        [int] $PortOverride = 0
    )
    $hostIp = Get-LoopSegmentsLANHost -Override $PhoneHostOverride
    $portNum = Get-LoopSegmentsLanPort -Override $PortOverride
    return "http://${hostIp}:${portNum}"
}

function ConvertTo-LoopSegmentsPhoneHostEntry {
    param(
        [Parameter(Mandatory = $true)]
        $Raw,
        [int] $DefaultPort = 8765
    )

    if ($Raw -is [string]) {
        $hostText = $Raw.Trim()
        if ([string]::IsNullOrWhiteSpace($hostText)) { return $null }
        return @{
            Host  = $hostText
            Label = $hostText
            Port  = $DefaultPort
        }
    }

    $hostText = [string]$Raw.host
    if ([string]::IsNullOrWhiteSpace($hostText)) {
        $hostText = [string]$Raw.phoneLanHost
    }
    if ([string]::IsNullOrWhiteSpace($hostText)) {
        $hostText = [string]$Raw.ip
    }
    $hostText = $hostText.Trim()
    if ([string]::IsNullOrWhiteSpace($hostText)) { return $null }

    $label = [string]$Raw.label
    if ([string]::IsNullOrWhiteSpace($label)) {
        $label = [string]$Raw.name
    }
    if ([string]::IsNullOrWhiteSpace($label)) {
        $label = $hostText
    }

    $port = $DefaultPort
    if ($null -ne $Raw.port -and [int]$Raw.port -gt 0) {
        $port = [int]$Raw.port
    } elseif ($null -ne $Raw.lanPort -and [int]$Raw.lanPort -gt 0) {
        $port = [int]$Raw.lanPort
    }

    return @{
        Host     = $hostText
        Label    = $label.Trim()
        Port     = $port
        Password = [string]$Raw.webdavPassword
    }
}

function Get-LoopSegmentsPhoneHostEntries {
    param(
        [string[]] $HostOverride = @(),
        [int] $PortOverride = 0
    )

    $defaultPort = Get-LoopSegmentsLanPort -Override $PortOverride
    $entries = New-Object System.Collections.Generic.List[hashtable]

    foreach ($rawHost in @($HostOverride)) {
        if ([string]::IsNullOrWhiteSpace($rawHost)) { continue }
        foreach ($part in ($rawHost -split '[,\s;]+')) {
            $part = $part.Trim()
            if ([string]::IsNullOrWhiteSpace($part)) { continue }
            $entry = ConvertTo-LoopSegmentsPhoneHostEntry -Raw $part -DefaultPort $defaultPort
            if ($null -ne $entry) { [void]$entries.Add($entry) }
        }
    }

    if ($entries.Count -eq 0) {
        $settings = Get-LoopSegmentsWindowsSettings
        foreach ($raw in @($settings.phoneLanHosts)) {
            $entry = ConvertTo-LoopSegmentsPhoneHostEntry -Raw $raw -DefaultPort $defaultPort
            if ($null -ne $entry) { [void]$entries.Add($entry) }
        }
        if ($entries.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace([string]$settings.phoneLanHost)) {
            $entry = ConvertTo-LoopSegmentsPhoneHostEntry -Raw $settings.phoneLanHost -DefaultPort $defaultPort
            if ($null -ne $entry) { [void]$entries.Add($entry) }
        }
    }

    if ($entries.Count -eq 0) {
        throw @"
No Loop Segments phone hosts configured.

  Add phoneLanHosts to loop-segments-windows.json, or set phoneLanHost, or pass -PhoneHost.
  Example:
    "phoneLanHosts": [
      { "host": "192.168.1.42", "label": "iPhone A" },
      { "host": "192.168.1.43", "label": "iPhone B" }
    ]
"@
    }

    $seen = @{}
    $unique = New-Object System.Collections.Generic.List[hashtable]
    foreach ($entry in $entries) {
        $key = "{0}:{1}" -f $entry.Host, $entry.Port
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        [void]$unique.Add($entry)
    }
    return @($unique)
}

function Get-LoopSegmentsPhoneLanBaseUrlForEntry {
    param(
        [hashtable] $Entry
    )
    return "http://$($Entry.Host):$($Entry.Port)"
}

function Invoke-LoopSegmentsPhoneLANJson {
    param(
        [hashtable] $Entry,
        [Parameter(Mandatory = $true)]
        [string] $RelativePath,
        [int] $TimeoutSec = 15
    )

    $base = Get-LoopSegmentsPhoneLanBaseUrlForEntry -Entry $Entry
    $path = $RelativePath.Trim().TrimStart('/')
    $uri = "$base/$path"
    try {
        $auth = Get-LoopSegmentsPhoneWebDavAuthHeader -PasswordOverride ([string]$Entry.Password)
        $response = Invoke-WebRequest -Uri $uri -Headers $auth -TimeoutSec $TimeoutSec -UseBasicParsing
        if ($response.StatusCode -lt 200 -or $response.StatusCode -ge 300) {
            throw "HTTP $($response.StatusCode)"
        }
        return ($response.Content | ConvertFrom-Json)
    } catch {
        throw $_.Exception.Message
    }
}

function ConvertTo-LoopSegmentsAbsoluteLANHref {
    param(
        [string] $BaseUrl,
        [string] $Html
    )

    if ([string]::IsNullOrWhiteSpace($Html)) { return '' }
    $base = $BaseUrl.TrimEnd('/')
    return [regex]::Replace(
        $Html,
        '(?i)(?<prefix>href\s*=\s*["''])(?!https?://|#|mailto:)(?<path>[^"'']+)',
        {
            param($match)
            $path = $match.Groups['path'].Value
            if ($path.StartsWith('/')) {
                return '{0}{1}{2}' -f $match.Groups['prefix'].Value, $base, $path
            }
            return '{0}{1}/{2}' -f $match.Groups['prefix'].Value, $base, $path
        }
    )
}

function ConvertTo-LoopSegmentsHtmlEncoded {
    param([string] $Text)
    if ($null -eq $Text) { return '' }
    return ($Text -replace '&', '&amp;' -replace '<', '&lt;' -replace '>', '&gt;' -replace '"', '&quot;')
}

# ---- Checks for HTTP servers this PC runs on the LAN ----

# Loopback, or a private / link-local IPv4 address (10/8, 172.16/12, 192.168/16, 169.254/16).
function Test-LoopSegmentsPrivateLanAddress {
    param([System.Net.IPAddress] $Address)
    if ($null -eq $Address) { return $false }
    if ($Address.IsIPv4MappedToIPv6) { $Address = $Address.MapToIPv4() }
    if ([System.Net.IPAddress]::IsLoopback($Address)) { return $true }
    if ($Address.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { return $false }
    $b = $Address.GetAddressBytes()
    return ($b[0] -eq 10) -or ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) -or ($b[0] -eq 192 -and $b[1] -eq 168) -or ($b[0] -eq 169 -and $b[1] -eq 254)
}

# Host header is an IP literal or localhost (with an optional port). DNS names are refused, which
# blocks DNS rebinding from a web page.
function Test-LoopSegmentsIpLiteralHostHeader {
    param([string] $HostHeader)
    if ([string]::IsNullOrWhiteSpace($HostHeader)) { return $false }
    return ($HostHeader.Trim() -match '^(\d{1,3}(\.\d{1,3}){3}|localhost|\[[0-9a-fA-F:]+\])(:\d+)?$')
}

# Compares in time that does not depend on where the inputs differ. Works on Windows PowerShell 5.1,
# which lacks CryptographicOperations.FixedTimeEquals.
function Test-LoopSegmentsBytesEqualFixedTime {
    param([byte[]] $A, [byte[]] $B)
    if ($null -eq $A -or $null -eq $B) { return $false }
    $diff = $A.Length -bxor $B.Length
    for ($i = 0; $i -lt $A.Length; $i++) {
        $diff = $diff -bor ($A[$i] -bxor $B[$i % [Math]::Max(1, $B.Length)])
    }
    return ($diff -eq 0)
}

# True when the Authorization header is HTTP Basic with the phone LAN login: webdavUser plus
# webdavPassword or any phoneLanHosts[].webdavPassword. False when no password is configured.
function Test-LoopSegmentsPhoneLanBasicAuth {
    param([string] $AuthorizationHeader)
    if ([string]::IsNullOrWhiteSpace($AuthorizationHeader)) { return $false }
    if ($AuthorizationHeader.Trim() -notmatch '^(?i)Basic\s+(\S+)$') { return $false }
    try {
        $given = [Text.Encoding]::UTF8.GetBytes([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Matches[1])))
    } catch {
        return $false
    }
    $settings = Get-LoopSegmentsWindowsSettings
    $user = if (-not [string]::IsNullOrWhiteSpace([string]$settings.webdavUser)) { [string]$settings.webdavUser } else { 'admin' }
    $passwords = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrEmpty([string]$settings.webdavPassword)) { [void]$passwords.Add([string]$settings.webdavPassword) }
    foreach ($raw in @($settings.phoneLanHosts)) {
        if ($null -eq $raw) { continue }
        $entry = ConvertTo-LoopSegmentsPhoneHostEntry -Raw $raw
        if ($entry -and -not [string]::IsNullOrEmpty([string]$entry.Password)) { [void]$passwords.Add([string]$entry.Password) }
    }
    $ok = $false
    foreach ($p in $passwords) {
        $want = [Text.Encoding]::UTF8.GetBytes(('{0}:{1}' -f $user, $p))
        if (Test-LoopSegmentsBytesEqualFixedTime -A $want -B $given) { $ok = $true }
    }
    return $ok
}

function Get-LoopSegmentsUnifiedLANListing {
    param(
        [string[]] $PhoneHost = @(),
        [int] $Port = 0,
        [int] $TimeoutSec = 15
    )

    $entries = Get-LoopSegmentsPhoneHostEntries -HostOverride $PhoneHost -PortOverride $Port
    $generatedAt = (Get-Date).ToUniversalTime().ToString('o')
    $devices = New-Object System.Collections.Generic.List[hashtable]
    $mergedFiles = New-Object System.Collections.Generic.List[hashtable]

    foreach ($entry in $entries) {
        $baseUrl = Get-LoopSegmentsPhoneLanBaseUrlForEntry -Entry $entry
        $device = [ordered]@{
            label    = $entry.Label
            host     = $entry.Host
            port     = $entry.Port
            baseUrl  = $baseUrl
            reachable = $false
            error    = $null
            exportSource = $null
            files    = @()
            playbackListHTML = ''
            exportLogsListHTML = ''
        }

        try {
            $status = Invoke-LoopSegmentsPhoneLANJson -Entry $entry -RelativePath 'status.json' -TimeoutSec $TimeoutSec
            $device.reachable = $true
            if ($null -ne $status.exportSource) {
                $device.exportSource = $status.exportSource
            }
        } catch {
            $device.error = "status.json: $($_.Exception.Message)"
            [void]$devices.Add($device)
            continue
        }

        try {
            $lists = Invoke-LoopSegmentsPhoneLANJson -Entry $entry -RelativePath 'status_lists.json' -TimeoutSec $TimeoutSec
            $device.playbackListHTML = ConvertTo-LoopSegmentsAbsoluteLANHref -BaseUrl $baseUrl -Html ([string]$lists.playbackListHTML)
            $device.exportLogsListHTML = ConvertTo-LoopSegmentsAbsoluteLANHref -BaseUrl $baseUrl -Html ([string]$lists.exportLogsListHTML)

            $fileRows = @()
            if ($null -ne $lists.files) {
                $fileRows = @($lists.files)
            }
            $normalizedFiles = New-Object System.Collections.Generic.List[hashtable]
            foreach ($file in $fileRows) {
                $name = [string]$file.name
                if ([string]::IsNullOrWhiteSpace($name)) { continue }
                $url = if ($name.StartsWith('/')) { "$baseUrl$name" } else { "$baseUrl/$name" }
                $row = [ordered]@{
                    device   = $entry.Label
                    host     = $entry.Host
                    port     = $entry.Port
                    name     = $name
                    url      = $url
                }
                if ($null -ne $file.bytes) { $row.bytes = [int64]$file.bytes }
                if ($null -ne $file.modified) { $row.modified = [string]$file.modified }
                [void]$normalizedFiles.Add($row)
                [void]$mergedFiles.Add($row)
            }
            $device.files = @($normalizedFiles)
        } catch {
            $device.error = "status_lists.json: $($_.Exception.Message)"
        }

        [void]$devices.Add($device)
    }

    return [ordered]@{
        generatedAt = $generatedAt
        deviceCount = $devices.Count
        reachableCount = @($devices | Where-Object { $_.reachable }).Count
        devices = @($devices)
        files = @($mergedFiles)
    }
}

function ConvertTo-LoopSegmentsUnifiedLANHtml {
    param(
        [hashtable] $Listing
    )

    $deviceSections = New-Object System.Collections.Generic.List[string]
    foreach ($device in @($Listing.devices)) {
        $statusLine = if ($device.reachable) {
            'online'
        } else {
            'offline'
        }
        $exportLine = ''
        if ($null -ne $device.exportSource -and $null -ne $device.exportSource.displayName) {
            $exportLine = "<p><strong>Export:</strong> $(ConvertTo-LoopSegmentsHtmlEncoded -Text ([string]$device.exportSource.displayName))</p>"
        }
        $errorLine = ''
        if (-not [string]::IsNullOrWhiteSpace([string]$device.error)) {
            $errorLine = "<p><em>$(ConvertTo-LoopSegmentsHtmlEncoded -Text ([string]$device.error))</em></p>"
        }
        $playback = [string]$device.playbackListHTML
        if ([string]::IsNullOrWhiteSpace($playback)) {
            $playback = '<li><em>No media listed.</em></li>'
        }
        $logs = [string]$device.exportLogsListHTML
        $logsBlock = ''
        if (-not [string]::IsNullOrWhiteSpace($logs)) {
            $logsBlock = @"
<h4>Export logs</h4>
<ul>$logs</ul>
"@
        }
        $section = @"
<section>
  <h2>$(ConvertTo-LoopSegmentsHtmlEncoded -Text ([string]$device.label)) <small>($(ConvertTo-LoopSegmentsHtmlEncoded -Text ([string]$device.host)):$($device.port) - $statusLine)</small></h2>
  <p><a href="$($device.baseUrl)/">Open phone monitor</a> - <a href="$($device.baseUrl)/browse">Browse / export</a></p>
  $exportLine
  $errorLine
  <h3>Media on phone</h3>
  <ul>$playback</ul>
  $logsBlock
</section>
"@
        [void]$deviceSections.Add($section)
    }

    $summary = "Unified listing - $($Listing.reachableCount)/$($Listing.deviceCount) phone(s) reachable - generated $($Listing.generatedAt)"
    return @"
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Loop Segments - unified LAN media</title>
  <style>
    body { font-family: system-ui, sans-serif; margin: 1rem 1.25rem; line-height: 1.4; }
    h1 { font-size: 1.25rem; margin-bottom: 0.25rem; }
    h2 { font-size: 1.05rem; margin-top: 1.5rem; }
    h2 small { font-weight: normal; color: #555; }
    ul { padding-left: 1.25rem; }
    section { border-top: 1px solid #ddd; padding-top: 0.5rem; }
    .meta { color: #555; font-size: 0.9rem; }
  </style>
</head>
<body>
  <h1>Loop Segments - unified LAN media</h1>
  <p class="meta">$summary - <a href="listing.json">listing.json</a></p>
  $($deviceSections -join "`n")
</body>
</html>
"@
}

function Get-LoopSegmentsPhoneWebDavAuthHeader {
    param(
        [string] $PasswordOverride = ''
    )
    $creds = Get-LoopSegmentsWebDAVCredentials -PasswordOverride $PasswordOverride
    $pair = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("$($creds.User):$($creds.Password)"))
    return @{ Authorization = "Basic $pair" }
}

function Invoke-LoopSegmentsPhoneWebDavMkcol {
    param(
        [string] $Uri,
        [hashtable] $Headers
    )
    try {
        Invoke-WebRequest -Method MKCOL -Uri $Uri -Headers $Headers -UseBasicParsing | Out-Null
    } catch {
        $resp = $_.Exception.Response
        if ($null -eq $resp) { throw }
        $code = [int]$resp.StatusCode
        if ($code -eq 405 -or $code -eq 409) { return }
        throw
    }
}

function Invoke-LoopSegmentsPhoneWebDavPutFile {
    param(
        [string] $Uri,
        [string] $LocalPath,
        [hashtable] $Headers,
        [int] $MaxBytes = 2MB
    )
    $info = Get-Item -LiteralPath $LocalPath
    if ($info.Length -gt $MaxBytes) {
        throw "File exceeds phone LAN PUT limit ($MaxBytes bytes): $LocalPath ($($info.Length) bytes)"
    }
    $bytes = [System.IO.File]::ReadAllBytes($LocalPath)
    $contentType = switch ($info.Extension.ToLowerInvariant()) {
        '.json' { 'application/json; charset=utf-8' }
        '.ps1' { 'text/plain; charset=utf-8' }
        '.sh' { 'text/x-shellscript; charset=utf-8' }
        '.bat' { 'text/plain; charset=utf-8' }
        '.cmd' { 'text/plain; charset=utf-8' }
        default { 'application/octet-stream' }
    }
    Invoke-WebRequest -Method PUT -Uri $Uri -Headers $Headers -Body $bytes -ContentType $contentType -UseBasicParsing | Out-Null
}

function Invoke-LoopSegmentsPhoneDirectHttp {
    # Phone :8765 only: bypasses the Clash/system proxy (PS 5.1-safe; no -NoProxy) with the WebDAV login.
    # Returns @{ StatusCode; Body }. Throws only when the phone cannot be reached at all.
    param(
        [Parameter(Mandatory = $true)][string] $Uri,
        [string] $Method = 'GET',
        [string] $Body = '',
        [string] $ContentType = 'application/json; charset=utf-8',
        [int] $TimeoutSec = 5
    )
    $req = [System.Net.HttpWebRequest]::Create($Uri)
    $req.Method = $Method
    $req.Timeout = [Math]::Max(1, $TimeoutSec) * 1000
    $req.ReadWriteTimeout = $req.Timeout
    $req.Proxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy()
    $auth = Get-LoopSegmentsPhoneWebDavAuthHeader
    foreach ($key in $auth.Keys) { $req.Headers[$key] = [string]$auth[$key] }
    $resp = $null
    try {
        # [string] params coerce $null to '': send a body only when there is one.
        if (-not [string]::IsNullOrEmpty($Body)) {
            $payload = [Text.Encoding]::UTF8.GetBytes($Body)
            $req.ContentType = $ContentType
            $req.ContentLength = $payload.Length
            $stream = $req.GetRequestStream()
            try { $stream.Write($payload, 0, $payload.Length) } finally { $stream.Close() }
        }
        try {
            $resp = $req.GetResponse()
        } catch [System.Net.WebException] {
            if ($null -eq $_.Exception.Response) { throw }
            $resp = $_.Exception.Response
        }
        $reader = New-Object System.IO.StreamReader($resp.GetResponseStream())
        $text = $reader.ReadToEnd()
        $reader.Close()
        return @{ StatusCode = [int]$resp.StatusCode; Body = $text }
    } finally {
        if ($null -ne $resp) { try { $resp.Close() } catch {} }
    }
}

function Suspend-LoopSegmentsPhoneExport {
    <#
      Companion quit / session cleanup: if the phone has an export running with more than
      MinRemainingBytes (default 4 GB) of its source still to download (status.json
      lanLive.remainingBytes, app build 477+), PUT a `pause_export` trigger (same as the LAN page /
      app Pause: the clip goes to Paused with a resume point and the Queued FIFO holds). A smaller
      remainder, or a phone that does not report it, keeps running. Waits for the phone's ack.
      Soft: never throws.
      Returns 'paused', 'not-running', 'below-threshold', 'remaining-unknown', 'unreachable',
      'rejected' or 'no-ack'.
    #>
    param(
        [string] $HostName = '',
        [int] $Port = 0,
        [long] $MinRemainingBytes = 4GB,
        [int] $AckTimeoutSec = 12,
        [string] $LogPrefix = '[export-pause]'
    )
    try {
        if ([string]::IsNullOrWhiteSpace($HostName)) { $HostName = Get-LoopSegmentsLANHost }
        if ($Port -le 0) { $Port = Get-LoopSegmentsLanPort }
    } catch {
        Write-Warning "$LogPrefix No phone LAN host - skip export pause"
        return 'unreachable'
    }
    $base = "http://${HostName}:${Port}"

    $status = $null
    try {
        $resp = Invoke-LoopSegmentsPhoneDirectHttp -Uri "$base/status.json" -TimeoutSec 5
        if ($resp.StatusCode -ge 200 -and $resp.StatusCode -lt 300 -and -not [string]::IsNullOrWhiteSpace($resp.Body)) {
            $status = $resp.Body | ConvertFrom-Json
        }
    } catch {}
    if ($null -eq $status) {
        Write-Host "$LogPrefix Phone LAN ($base) not reachable - cannot pause a running export"
        return 'unreachable'
    }
    $phase = ''
    $name = ''
    $exportProp = $status.PSObject.Properties['exportSource']
    if ($null -ne $exportProp -and $null -ne $exportProp.Value) {
        $p = $exportProp.Value.PSObject.Properties['phase']
        if ($null -ne $p) { $phase = [string]$p.Value }
        $n = $exportProp.Value.PSObject.Properties['displayName']
        if ($null -ne $n) { $name = [string]$n.Value }
    }
    if ($phase -ne 'running') {
        Write-Host "$LogPrefix No export running on the phone - nothing to pause"
        return 'not-running'
    }

    $label = if ([string]::IsNullOrWhiteSpace($name)) { 'export' } else { $name }
    $remaining = $null
    $liveProp = $status.PSObject.Properties['lanLive']
    if ($null -ne $liveProp -and $null -ne $liveProp.Value) {
        $r = $liveProp.Value.PSObject.Properties['remainingBytes']
        if ($null -ne $r -and $null -ne $r.Value) {
            try { $remaining = [long]$r.Value } catch { $remaining = $null }
        }
    }
    $limitGb = '{0:N1} GB' -f ($MinRemainingBytes / 1GB)
    if ($null -eq $remaining) {
        Write-Host "$LogPrefix $label is running, but the phone does not report bytes left (needs app build 477+; not for a pCloud transcoded file) - leaving it running"
        return 'remaining-unknown'
    }
    $leftGb = '{0:N2} GB' -f ($remaining / 1GB)
    if ($remaining -le $MinRemainingBytes) {
        Write-Host "$LogPrefix $label has $leftGb left to download (not over $limitGb) - leaving it running"
        return 'below-threshold'
    }
    Write-Host "$LogPrefix $label has $leftGb left to download (over $limitGb)"
    $triggerId = "companion-quit-pause-$([guid]::NewGuid().ToString('N'))"
    $trigger = @{ version = 1; command = 'pause_export'; id = $triggerId } | ConvertTo-Json -Compress
    Write-Host "$LogPrefix Pausing running export ($label)..."
    try {
        $put = Invoke-LoopSegmentsPhoneDirectHttp -Uri "$base/pcld_ios_media/scripts/export_trigger.json" `
            -Method PUT -Body $trigger -TimeoutSec 10
        if ($put.StatusCode -lt 200 -or $put.StatusCode -ge 300) {
            Write-Warning "$LogPrefix Pause trigger PUT failed: HTTP $($put.StatusCode)"
            return 'unreachable'
        }
    } catch {
        Write-Warning "$LogPrefix Pause trigger PUT failed: $($_.Exception.Message)"
        return 'unreachable'
    }

    $deadline = (Get-Date).AddSeconds([Math]::Max(1, $AckTimeoutSec))
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 700
        try {
            $ackResp = Invoke-LoopSegmentsPhoneDirectHttp -Uri "$base/pcld_ios_media/scripts/export_trigger.ack.json" -TimeoutSec 4
            if ($ackResp.StatusCode -lt 200 -or $ackResp.StatusCode -ge 300) { continue }
            $ack = $ackResp.Body | ConvertFrom-Json
        } catch { continue }
        if ($null -eq $ack) { continue }
        $idProp = $ack.PSObject.Properties['triggerId']
        if ($null -eq $idProp -or [string]$idProp.Value -ne $triggerId) { continue }
        $ackStatus = [string]$ack.status
        $ackMsg = [string]$ack.message
        if ($ackStatus -eq 'accepted') {
            Write-Host "$LogPrefix Paused $label (resume it from Paused on the phone or the LAN page)" -ForegroundColor Green
            return 'paused'
        }
        if ($ackStatus -eq 'rejected' -or $ackStatus -eq 'error') {
            Write-Host "$LogPrefix Phone did not pause: $ackMsg"
            return 'rejected'
        }
    }
    Write-Warning "$LogPrefix No ack within ${AckTimeoutSec}s - the phone picks the pause up when Loop Segments next polls (foreground / exporting / Keep Alive)"
    return 'no-ack'
}

function Test-LoopSegmentsWinFspInstalled {
    $settings = Get-LoopSegmentsWindowsSettings
    if ($settings.skipWinFspCheck) { return $true }
    $custom = Resolve-LoopSegmentsPath $settings.winfspDllPath
    if (-not [string]::IsNullOrWhiteSpace($custom)) {
        return (Test-Path -LiteralPath $custom)
    }
    $candidates = @(
        "${env:ProgramFiles}\WinFsp\bin\winfsp-x64.dll",
        "${env:ProgramFiles(x86)}\WinFsp\bin\winfsp-x64.dll",
        "${env:ProgramFiles}\WinFsp\bin\winfsp.dll",
        "${env:ProgramFiles(x86)}\WinFsp\bin\winfsp.dll"
    )
    foreach ($path in $candidates) {
        if (Test-Path -LiteralPath $path) { return $true }
    }
    foreach ($root in @("${env:ProgramFiles}\WinFsp", "${env:ProgramFiles(x86)}\WinFsp")) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        if (Get-ChildItem -LiteralPath $root -Recurse -Filter 'winfsp*.dll' -ErrorAction SilentlyContinue | Select-Object -First 1) {
            return $true
        }
    }
    return $false
}

function Show-LoopSegmentsWindowsDiagnostics {
    $settings = Get-LoopSegmentsWindowsSettings
    $configPath = Get-LoopSegmentsWindowsConfigPath
    Write-Host 'Loop Segments Windows (this PC)'
    Write-Host "  Config file:     $(if (Test-Path $configPath) { $configPath } else { '(missing - copy .example.json)' })"
    Write-Host "  Phone LAN:       $($settings.phoneLanHost) : $(Get-LoopSegmentsLanPort)"
    Write-Host ("  LAN host source: {0} (super-config phoneLanHostSource — usb=current Wi-Fi via pcapd; config=saved phoneLanHost)" -f $settings.phoneLanHostSource)
    try {
        $hosts = Get-LoopSegmentsPhoneHostEntries
        if ($hosts.Count -gt 1) {
            Write-Host '  Phone LAN hosts:'
            foreach ($h in $hosts) {
                Write-Host "                   $($h.Label) -> $($h.Host):$($h.Port)"
            }
        }
    } catch {
        # single-host diagnostics still useful when phoneLanHost is empty
    }
    Write-Host "  Mount drive:     $(Get-LoopSegmentsMountDriveLetter):"
    Write-Host "  Min LAN Mbps:    $(Get-LoopSegmentsMinLanThroughputMbps) (other-router Wi-Fi reboot + re-check if probe below this)"
    Write-Host "  rclone remote:   $(Get-LoopSegmentsRcloneRemoteName)"
    $creds = Get-LoopSegmentsWebDAVCredentials
    Write-Host "  WebDAV auth:     $($creds.User) / (password from loop-segments-windows.json)"
    try {
        $inv = Get-RcloneInvocation
        Write-Host "  rclone.exe:      $($inv.Exe)"
        Write-Host "  rclone.conf:     $($inv.ConfigPath)"
    } catch {
        Write-Host "  rclone:          $($_.Exception.Message)"
    }
    $winfsp = Test-LoopSegmentsWinFspInstalled
    Write-Host "  WinFsp:          $(if ($winfsp) { 'OK' } elseif ($settings.skipWinFspCheck) { 'check skipped' } else { 'not found (set winfspDllPath or skipWinFspCheck)' })"
    if (-not [string]::IsNullOrWhiteSpace($settings.dlnaFolder)) {
        Write-Host "  DLNA folder:     $($settings.dlnaFolder)"
    }
    try {
        Write-Host ("  rclone DLNA:     {0} ({1})" -f (Get-LoopSegmentsRcloneDlnaName), (Get-LoopSegmentsRcloneDlnaAddr))
    } catch {}
    if (-not [string]::IsNullOrWhiteSpace($settings.virtualDesktopStreamerExe)) {
        Write-Host "  VD Streamer:     $($settings.virtualDesktopStreamerExe)"
    }
    if (-not [string]::IsNullOrWhiteSpace($settings.notes)) {
        Write-Host "  Notes:           $($settings.notes)"
    }
}

function Get-LoopSegmentsPCLanIPv4 {
    param([string] $PreferSameSubnetAs = '')

    $addrs = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {
            $_.IPAddress -notmatch '^127\.' -and $_.IPAddress -notmatch '^169\.254\.' -and $_.PrefixOrigin -ne 'WellKnown'
        })
    if ($PreferSameSubnetAs -match '^(\d+\.\d+\.\d+)\.\d+$') {
        $prefix = $Matches[1]
        $same = @($addrs | Where-Object { $_.IPAddress -like "$prefix.*" })
        if ($same.Count -gt 0) {
            return $same[0].IPAddress
        }
    }
    if ($addrs.Count -eq 0) {
        throw 'No LAN IPv4 on this PC.'
    }
    return $addrs[0].IPAddress
}

function Get-NetshPortProxyV4Rules {
    <#
      Parses output of netsh interface portproxy show v4tov4
    #>
    $rules = New-Object System.Collections.Generic.List[hashtable]
    $lines = netsh interface portproxy show v4tov4 2>&1 | ForEach-Object { $_.ToString() }
    foreach ($line in $lines) {
        $parts = @($line.Trim() -split '\s+' | Where-Object { $_ })
        if ($parts.Count -ne 4) { continue }
        $lp = 0
        $cp = 0
        if (-not [int]::TryParse($parts[1], [ref]$lp)) { continue }
        if (-not [int]::TryParse($parts[3], [ref]$cp)) { continue }
        $rules.Add(@{
                ListenAddress  = $parts[0]
                ListenPort     = $lp
                ConnectAddress = $parts[2]
                ConnectPort    = $cp
            }) | Out-Null
    }
    return $rules
}

function Remove-LoopSegmentsPortProxyOne {
    param(
        [string] $ListenAddress,
        [int] $ListenPort
    )
    # PowerShell expands * when passing args to native exes - use cmd /c single string.
    $cmdLine = 'netsh interface portproxy delete v4tov4 listenaddress={0} listenport={1}' -f $ListenAddress, $ListenPort
    $null = cmd.exe /c $cmdLine 2>&1
    return $LASTEXITCODE
}

function Clear-LoopSegmentsPort80Proxy {
    param(
        [string] $PhoneHost = '',
        [int] $PhonePort = 0,
        [string] $DriveLetter = ''
    )

    $hostIp = if ([string]::IsNullOrWhiteSpace($PhoneHost)) {
        Get-LoopSegmentsLANHost
    } else {
        $PhoneHost.Trim()
    }
    if ($PhonePort -le 0) {
        $PhonePort = Get-LoopSegmentsLanPort
    }

    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
    if (-not $isAdmin) {
        Write-Warning 'Deleting portproxy requires Administrator PowerShell (right-click, Run as administrator).'
    }

    $removed = 0
    foreach ($r in @(Get-NetshPortProxyV4Rules)) {
        if ($r.ConnectAddress -ne $hostIp -or [int]$r.ConnectPort -ne $PhonePort) { continue }
        $code = Remove-LoopSegmentsPortProxyOne -ListenAddress $r.ListenAddress -ListenPort $r.ListenPort
        if ($code -eq 0) {
            $removed++
            Write-Host "  Deleted v4 $($r.ListenAddress):$($r.ListenPort) -> $($r.ConnectAddress):$($r.ConnectPort)"
        }
        else {
            Write-Warning "  netsh delete failed (exit $code) for listen $($r.ListenAddress):$($r.ListenPort)"
        }
    }

    $fallbackListen = New-Object System.Collections.Generic.List[string]
    foreach ($a in @('0.0.0.0', '*', '127.0.0.1')) {
        if (-not ($fallbackListen -contains $a)) { [void]$fallbackListen.Add($a) }
    }
    try {
        foreach ($adapterIp in @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -ExpandProperty IPAddress -Unique)) {
            if ($adapterIp -notmatch '^169\.254\.' -and $fallbackListen -notcontains $adapterIp) {
                [void]$fallbackListen.Add($adapterIp)
            }
        }
        $sameSubnet = Get-LoopSegmentsPCLanIPv4 -PreferSameSubnetAs $hostIp
        if ($fallbackListen -notcontains $sameSubnet) { [void]$fallbackListen.Add($sameSubnet) }
    } catch {}

    foreach ($addr in $fallbackListen) {
        foreach ($listenPort in @(80, 8080)) {
            $code = Remove-LoopSegmentsPortProxyOne -ListenAddress $addr -ListenPort $listenPort
            if ($code -eq 0) {
                $removed++
                Write-Host "  Deleted fallback listen $addr`:$listenPort"
            }
        }
    }

    Write-Host "Portproxy cleanup finished ($removed successful netsh delete(s)) for target ${hostIp}:$PhonePort."

    if (-not [string]::IsNullOrWhiteSpace($DriveLetter)) {
        $drive = "${DriveLetter}:"
        $prev = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        cmd.exe /c ("net use {0} /delete /y" -f $drive) 2>&1 | Out-Null
        $ErrorActionPreference = $prev
        Write-Host "net use $drive /delete attempted (WebDAV)."
    }

    Write-Host ''
    Write-Host 'Mapped drives:'
    cmd.exe /c net use 2>&1

    Write-Host ''
    Write-Host 'Remaining portproxy (v4tov4):'
    netsh interface portproxy show v4tov4
}

function Initialize-LoopSegmentsWindowsConfig {
    param([switch] $Force)
    $path = Get-LoopSegmentsWindowsConfigPath
    if ((Test-Path -LiteralPath $path) -and -not $Force) { return }
    $example = Get-LoopSegmentsWindowsExamplePath
    if (Test-Path -LiteralPath $example) {
        Copy-Item -LiteralPath $example -Destination $path -Force
        Write-Host "Created $path from example."
    } else {
        Save-LoopSegmentsWindowsSettings -Settings (Get-LoopSegmentsWindowsSettings)
    }
}

function Initialize-LoopSegmentsShellNotify {
    if ([System.Management.Automation.PSTypeName]'LoopSegmentsShellNotify'.Type) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LoopSegmentsShellNotify {
    public const uint SHCNE_DRIVEREMOVED = 0x00000080;
    public const uint SHCNE_DRIVEADD = 0x00000100;
    public const uint SHCNE_UPDATEDIR = 0x00001000;
    public const uint SHCNF_PATHW = 0x0005;
    public const uint SHCNF_FLUSHNOWAIT = 0x2000;
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    public static extern void SHChangeNotify(uint wEventId, uint uFlags, string dwItem1, IntPtr dwItem2);
}
'@
}

function Initialize-LoopSegmentsDriveBroadcast {
    if ([System.Management.Automation.PSTypeName]'LoopSegmentsDriveBroadcast'.Type) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LoopSegmentsDriveBroadcast {
    [StructLayout(LayoutKind.Sequential)]
    struct DEV_BROADCAST_VOLUME {
        public uint dbcv_size;
        public uint dbcv_devicetype;
        public uint dbcv_reserved;
        public uint dbcv_unitmask;
        public ushort dbcv_flags;
    }
    [DllImport("user32.dll", SetLastError = true)]
    static extern int BroadcastSystemMessageW(uint flags, ref uint recipients, uint msg, IntPtr wParam, ref DEV_BROADCAST_VOLUME lParam);
    const uint WM_DEVICECHANGE = 0x0219;
    const uint DBT_DEVICEARRIVAL = 0x8000;
    const uint DBT_DEVICEREMOVECOMPLETE = 0x8004;
    const uint DBT_DEVTYP_VOLUME = 2;
    const uint BSM_APPLICATIONS = 0x8;
    // IGNORECURRENTTASK | NOHANG | FORCEIFHUNG: a wedged window cannot stall us.
    const uint FLAGS = 0x2 | 0x8 | 0x20;
    public static void Send(char letter, bool removed) {
        int idx = char.ToUpperInvariant(letter) - 'A';
        if (idx < 0 || idx > 25) return;
        var v = new DEV_BROADCAST_VOLUME();
        v.dbcv_size = (uint)Marshal.SizeOf(typeof(DEV_BROADCAST_VOLUME));
        v.dbcv_devicetype = DBT_DEVTYP_VOLUME;
        v.dbcv_unitmask = 1u << idx;
        uint recipients = BSM_APPLICATIONS;
        BroadcastSystemMessageW(FLAGS, ref recipients, WM_DEVICECHANGE,
            (IntPtr)(removed ? DBT_DEVICEREMOVECOMPLETE : DBT_DEVICEARRIVAL), ref v);
    }
}
'@
}

function Wait-LoopSegmentsDriveReady {
    # Test-Path L:\ can pass before rclone/WinFsp answers volume queries; Explorer
    # asks for the label right away and drops the drive if it is not ready yet.
    param(
        [Parameter(Mandatory = $true)][string] $DriveRoot,
        [int] $TimeoutSec = 8
    )
    $letter = $DriveRoot.Trim().Substring(0, 1)
    $deadline = [datetime]::UtcNow.AddSeconds([Math]::Max(1, $TimeoutSec))
    do {
        try {
            $di = [System.IO.DriveInfo]::new($letter)
            if ($di.IsReady -and -not [string]::IsNullOrEmpty($di.VolumeLabel)) { return $true }
        } catch {}
        Start-Sleep -Milliseconds 300
    } while ([datetime]::UtcNow -lt $deadline)
    return $false
}

function Close-LoopSegmentsExplorerWindowsOnDrive {
    <#
    .SYNOPSIS
      Silently close Explorer windows/tabs showing a folder on DriveRoot (e.g. L:\).

    .DESCRIPTION
      When the phone mount goes away, an Explorer tab still on L:\... shows a
      "Location is not available" dialog on its next refresh. Closing the tab first
      avoids that. Matches on LocationURL only (file:///L:/...) so a dead WinFsp
      drive is never touched. Returns how many were closed.
    #>
    param([Parameter(Mandatory = $true)][string] $DriveRoot)
    $letter = $DriveRoot.Trim()
    if ($letter.Length -lt 1) { return 0 }
    $letter = $letter.Substring(0, 1)
    $urlRx = '(?i)^file:///{0}:(/|$)' -f [regex]::Escape($letter)
    $closed = 0
    try {
        $app = New-Object -ComObject Shell.Application
        foreach ($win in @($app.Windows())) {
            try {
                if ([string]$win.FullName -notmatch '(?i)\\explorer\.exe$') { continue }
                if ([string]$win.LocationURL -match $urlRx) {
                    $win.Quit()
                    $closed++
                }
            } catch {}
        }
    } catch {}
    return $closed
}

function Update-ExplorerForMappedDrive {
    param(
        [Parameter(Mandatory = $true)][string] $DriveRoot,
        [switch] $Removed
    )
    $root = $DriveRoot.Trim()
    if ($root -notmatch '\\$') { $root = "$root\" }
    if ($Removed) {
        # Before any refresh: a refresh of a tab still on the dead drive is what pops the error.
        [void](Close-LoopSegmentsExplorerWindowsOnDrive -DriveRoot $root)
    } elseif (-not (Wait-LoopSegmentsDriveReady -DriveRoot $root)) {
        Write-Verbose ('[explorer] {0} not answering volume queries yet; notifying anyway' -f $root)
    }
    try {
        # Open Explorer tabs (nav pane / This PC) update on WM_DEVICECHANGE, not on SHChangeNotify.
        Initialize-LoopSegmentsDriveBroadcast
        [LoopSegmentsDriveBroadcast]::Send($root[0], [bool]$Removed)
    } catch {
        Write-Verbose ('[explorer] WM_DEVICECHANGE broadcast failed: {0}' -f $_.Exception.Message)
    }
    try {
        Initialize-LoopSegmentsShellNotify
        $flags = [LoopSegmentsShellNotify]::SHCNF_PATHW -bor [LoopSegmentsShellNotify]::SHCNF_FLUSHNOWAIT
        $evt = if ($Removed) {
            [LoopSegmentsShellNotify]::SHCNE_DRIVEREMOVED
        } else {
            [LoopSegmentsShellNotify]::SHCNE_DRIVEADD
        }
        [LoopSegmentsShellNotify]::SHChangeNotify($evt, $flags, $root, [IntPtr]::Zero)
        [LoopSegmentsShellNotify]::SHChangeNotify([LoopSegmentsShellNotify]::SHCNE_UPDATEDIR, $flags, $root, [IntPtr]::Zero)
    } catch {
        Write-Verbose ('[explorer] SHChangeNotify failed: {0}' -f $_.Exception.Message)
    }
    try {
        $app = New-Object -ComObject Shell.Application
        try {
            $thisPc = $app.NameSpace(0x11)
            if ($null -ne $thisPc) {
                foreach ($item in @($thisPc.Items())) {
                    try { $item.InvokeVerb('refresh') } catch {}
                }
            }
        } catch {}
        $driveToken = [regex]::Escape($root.TrimEnd('\').Replace('\', '/'))
        foreach ($win in @($app.Windows())) {
            try {
                $exe = [string]$win.FullName
                if ($exe -notmatch '(?i)\\explorer\.exe$') { continue }
                $url = [string]$win.LocationURL
                $title = [string]$win.LocationName
                $isThisPc = ($url -match '20D04FE0-3AEA-1069-A2D8-08002B30309D') -or
                    ($title -match '^(This PC|Computer)$')
                $isDrive = (-not $Removed) -and (($url -match $driveToken) -or
                    ($title -match ('^{0}' -f [regex]::Escape($root.TrimEnd('\')))))
                if ($isThisPc -or $isDrive) {
                    $win.Refresh()
                }
            } catch {}
        }
    } catch {}
}

function Restart-WindowsExplorerShell {
    Write-Host 'Restarting Windows Explorer...'
    Get-Process -Name explorer -ErrorAction SilentlyContinue |
        ForEach-Object {
            Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
        }
    Start-Sleep -Milliseconds 900
    Start-Process -FilePath "$env:WINDIR\explorer.exe" | Out-Null
}
