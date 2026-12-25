param(
    [switch]$RecreateVenv,
    [switch]$ForceDeps,
    [switch]$NoLaunch,
    [switch]$SkipUsbLaunch,
    # By default USB launch uses -SkipMount (DDI already mounted). Set this to remount.
    [switch]$UsbLaunchMount,
    # Do not open rclone WebDAV mount (default: attempt after USB launch when LAN is up).
    [switch]$SkipRcloneMount,
    # Start rclone serve dlna for phone WebDAV (Quest Skybox Network). Off by default: DLNA has no
    # password and lists the phone's folders to anyone on the LAN.
    [switch]$EnableRcloneDlna,
    # Kept for old shortcuts; DLNA is already off unless -EnableRcloneDlna.
    [switch]$SkipRcloneDlna,
    # Do not check/reboot the LAN gateway when it is off the phone LAN page subnet.
    [switch]$SkipGatewayReboot,
    # Do not time a media copy off L: after a successful rclone mount (default: up to 64 MB).
    [switch]$SkipLanThroughput,
    # Do not POST /wan_throughput.json after phone LAN is up (default: ~30 s random pCloud Range → Mbps).
    [switch]$SkipWanThroughput,
    # Do not reboot other routers / re-check when LAN throughput is below minLanThroughputMbps.
    [switch]$SkipLowThroughputGatewayReboot,
    [switch]$SkipProfileSync,
    # Do not wait for Chromium exit (upload runs at the start of the next launch instead).
    [switch]$DetachChromium,
    # Keep the full local AppData profile after upload (default: wipe local after sync to P:).
    [switch]$KeepLocalProfile,
    # Never simulate Home on companion finish (default already skips when backgrounded or locked).
    [switch]$SkipGoHome,
    # Do not POST wifi_www_probe.json before Home (default: probe Wi-Fi->www; bounce phone AP on fail).
    [switch]$SkipWifiWwwProbeOnQuit,
    # Leave a running phone export going at quit (default: pause it first - clip goes to Paused, queue holds).
    [switch]$KeepExportRunningOnQuit,
    # Do not bring up the network the saved phoneLanHost points at, at start-up
    # (lan\Select-LoopSegmentsPhoneNetwork.ps1: 10.0.100.x -> join 5pmY Wi-Fi, 172.20.10.1 -> join the
    # iPhone hotspot's Wi-Fi).
    [switch]$SkipNetworkSelect,
    # Do not force Chromium UI dark mode (default: --force-dark-mode only; no WebContentsForceDark -
    # page auto-darkening can hide media seekbars / controls on pCloud and similar players).
    [switch]$NoDarkMode,
    # Skip local Enter on fatal errors (Run-PCloudWebCompanion prompts once instead).
    [switch]$NoWaitEnterOnFatal,
    # Ignored (kept for old shortcuts): the companion no longer uses the SKYBOX PC client.
    [switch]$SkipSkybox,
    # Do not check/start Virtual Desktop Streamer (default: start if idle, hide to tray).
    [switch]$SkipVirtualDesktop,
    # Do not try to drop Clash/mihomo TUN 224.0.0.0/4 when Clash is running (Bonjour).
    [switch]$SkipClashMdnsRoute,
    # Opt-in: print/start AltServer for AltStore ~7-day refresh. Default skips (SideStore path).
    [switch]$EnsureAltServer,
    # Do not open http://phoneLanHost:lanPort/ as a 2nd Chromium tab on launch (default: open, leave focus on pCloud).
    [switch]$SkipOpenLanTabOnStart,
    # Do not turn the laptop's RGB webcam off for the session (default: off at start so Windows Hello
    # face unlock uses the IR webcam alone and works in low light; back on 30 min after quit if we
    # turned it off).
    # Needs P:\all_scripts\windows_tools\Set-RgbWebcam.ps1 -Register once (elevated tasks, no UAC per run).
    [switch]$KeepRgbWebcam,
    # Let the laptop sleep as usual (default: no sleep on lid close or when idle, on battery or plugged
    # in, while the companion runs; windows_tools, no setup needed).
    [switch]$AllowPcSleep,
    # Do not Start-Transcript companion console to logs\companion-console-*.log.
    [switch]$NoTranscript,
    [string]$StartUrl = "https://my.pcloud.com"
)

$script:CompanionBrowserStarted = $false

$ErrorActionPreference = "Stop"

$PwshHelper = Join-Path (Split-Path -Parent $PSScriptRoot) "lib\Get-LoopSegmentsPwsh.ps1"
if (-not (Test-Path -LiteralPath $PwshHelper)) {
    throw "Missing $PwshHelper"
}
. $PwshHelper
Ensure-LoopSegmentsPwshHost -ScriptPath $PSCommandPath -BoundParameters $PSBoundParameters

function Wait-EnterOnFatal {
    param([int] $ExitCode = 1)
    if ($NoWaitEnterOnFatal) { return }
    Write-Host ""
    Write-Host "Press Enter to close..." -ForegroundColor Yellow
    try {
        [void][Console]::ReadLine()
    } catch {
        Read-Host | Out-Null
    }
}

# When this script is the console entry (not via Run-PCloudWebCompanion), pause on fatal errors.
# Parent companion passes -NoWaitEnterOnFatal so only one Enter prompt appears.
trap {
    Write-Host ""
    Write-Host ("[run] {0}" -f $_.Exception.Message) -ForegroundColor Red
    if (Get-Command Stop-CompanionConsoleTranscript -ErrorAction SilentlyContinue) {
        try { Stop-CompanionConsoleTranscript } catch {}
    }
    Wait-EnterOnFatal -ExitCode 1
    if ($NoWaitEnterOnFatal) {
        throw $_
    }
    exit 1
}

$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptDir) { throw "Cannot resolve script directory; run with: pwsh -File `"$($MyInvocation.MyCommand.Path)`"" }

$CompanionLoggingHelper = Join-Path $ScriptDir "_companion_logging.ps1"
if (-not (Test-Path -LiteralPath $CompanionLoggingHelper)) {
    throw "Missing companion logging helper: $CompanionLoggingHelper"
}
. $CompanionLoggingHelper
$script:CompanionTranscriptActive = $false
[void](Start-CompanionConsoleTranscript -CompanionRoot $ScriptDir -Skip:$NoTranscript)

$ProfileSyncHelper = Join-Path $ScriptDir "_chromium_profile_sync.ps1"
if (-not (Test-Path -LiteralPath $ProfileSyncHelper)) {
    throw "Missing profile sync helper: $ProfileSyncHelper"
}
. $ProfileSyncHelper

$ExtensionDir = $ScriptDir
$ManifestPath = Join-Path $ExtensionDir "manifest.json"
$WindowsDir = Split-Path -Parent $ScriptDir
$LibDir = Join-Path $WindowsDir "lib"
$UsbDir = Join-Path $WindowsDir "usb"
$PythonHelper = Join-Path $LibDir "Get-LoopSegmentsPython.ps1"
if (-not (Test-Path -LiteralPath $PythonHelper)) {
    throw "Missing shared Python helper: $PythonHelper"
}
. $PythonHelper

$AltServerHelper = Join-Path $LibDir "Get-LoopSegmentsAltServer.ps1"
# Always load wrappers (usbmux helpers + skip-by-default notices). env_setup core is lazy.
if (-not (Test-Path -LiteralPath $AltServerHelper)) {
    throw "Missing shared AltServer helper: $AltServerHelper"
}
. $AltServerHelper

$VdHelper = Join-Path $LibDir "Get-LoopSegmentsVirtualDesktop.ps1"
if (-not (Test-Path -LiteralPath $VdHelper)) {
    throw "Missing shared Virtual Desktop helper: $VdHelper"
}
. $VdHelper
$ClashHelper = Join-Path $LibDir "Get-LoopSegmentsClash.ps1"
if (Test-Path -LiteralPath $ClashHelper) {
    . $ClashHelper
}

$WindowsLib = Join-Path $LibDir 'LoopSegments-Windows.ps1'
if (Test-Path -LiteralPath $WindowsLib) {
    . $WindowsLib
}
# Ask which phoneLanHost to use (5 s, then the saved one), before anything slow or anything that reads it.
$PhoneHostPromptHelper = Join-Path $ScriptDir '_phone_host_prompt.ps1'
if ((Test-Path -LiteralPath $PhoneHostPromptHelper) -and (Get-Command Initialize-LoopSegmentsWindowsConfig -ErrorAction SilentlyContinue)) {
    . $PhoneHostPromptHelper
    Initialize-LoopSegmentsWindowsConfig
    Invoke-CompanionPhoneHostPrompt -ConfigPath (Get-LoopSegmentsWindowsConfigPath)
}
# Quest Browser hooks: insecure-origin flag check at startup, history clear on finish.
$QuestHooks = Join-Path $WindowsDir 'quest\QuestCompanionHooks.ps1'
if (Test-Path -LiteralPath $QuestHooks) {
    . $QuestHooks
}

# Machine-local only (never on pCloud P:). Repo .venv is legacy and ignored.
$CompanionLocalRoot = Join-Path $env:LOCALAPPDATA "pcloud_web_companion"
$VenvDir = Join-Path $CompanionLocalRoot "venv"
$PythonExe = Join-Path $VenvDir "Scripts\python.exe"
$Requirements = Join-Path $ScriptDir "requirements.txt"
$DepsStamp = Join-Path $VenvDir ".deps_requirements_sha256.txt"
$LegacyRepoVenv = Join-Path $ScriptDir ".venv"

# Chromium must use a local disk profile (not P:). Canonical copy on P: is one zip
# (cache excluded). Legacy unpacked chromium-profile\ is download-only if the zip is missing.
$UserDataDir = Join-Path $CompanionLocalRoot "chromium-profile"
$RepoProfileDir = Join-Path $ScriptDir "chromium-profile"
$RepoProfileZip = Join-Path $ScriptDir "chromium-profile.zip"

if (-not (Test-Path $ManifestPath)) {
    throw "Extension manifest not found: $ManifestPath"
}

# Browsers stay machine-local under LOCALAPPDATA. Ignore ambient PLAYWRIGHT_BROWSERS_PATH
# (IDEs/sandboxes often set it); use LOOP_SEGMENTS_PLAYWRIGHT_BROWSERS for a custom cache.
# Do not prefer a repo/.playwright-browsers folder on P: (pCloud sync + wrong machine).
$LegacyRepoBrowsers = Join-Path $ScriptDir ".playwright-browsers"
if (-not [string]::IsNullOrWhiteSpace($env:LOOP_SEGMENTS_PLAYWRIGHT_BROWSERS)) {
    $PlaywrightCache = $env:LOOP_SEGMENTS_PLAYWRIGHT_BROWSERS
    Write-Host "[playwright] Using LOOP_SEGMENTS_PLAYWRIGHT_BROWSERS: $PlaywrightCache"
} else {
    $PlaywrightCache = Join-Path $env:LOCALAPPDATA "ms-playwright"
    Write-Host "[playwright] Using machine-local browser cache: $PlaywrightCache"
}
$env:PLAYWRIGHT_BROWSERS_PATH = $PlaywrightCache
if (Test-Path -LiteralPath $LegacyRepoBrowsers) {
    Write-Warning "[playwright] Ignoring legacy $LegacyRepoBrowsers (use LOCALAPPDATA; delete that folder to stop syncing browsers via pCloud)."
}

function Test-CompanionVenvHealthy {
    param([string] $Dir, [string] $Exe)
    if (-not (Test-Path -LiteralPath $Exe)) { return $false }
    $pyvenvCfg = Join-Path $Dir "pyvenv.cfg"
    if (-not (Test-Path -LiteralPath $pyvenvCfg)) { return $false }
    $homeLine = Get-Content -LiteralPath $pyvenvCfg | Where-Object { $_ -match '^\s*home\s*=' } | Select-Object -First 1
    if ($homeLine -notmatch '^\s*home\s*=\s*(.+)$') { return $false }
    $venvHome = $Matches[1].Trim()
    $homePython = Join-Path $venvHome "python.exe"
    if (-not (Test-Path -LiteralPath $homePython)) { return $false }
    # Another Windows user/machine left a synced or copied venv.
    $userProfile = $env:USERPROFILE
    if ($userProfile -and ($venvHome -match '(?i)^[A-Za-z]:\\Users\\') -and ($venvHome -notlike "$userProfile*")) {
        return $false
    }
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $probe = & $Exe -c "print('ok')" 2>&1
        $code = 0
        if ($null -ne $LASTEXITCODE) { $code = [int]$LASTEXITCODE }
    } finally {
        $ErrorActionPreference = $prev
    }
    $text = (@($probe) | ForEach-Object { [string]$_ }) -join "`n"
    return (($code -eq 0) -and ($text -match "(?m)^ok\s*$"))
}

if (Test-Path -LiteralPath $LegacyRepoVenv) {
    Write-Host "[venv] Removing legacy repo .venv (not portable across PCs / pCloud sync): $LegacyRepoVenv"
    try {
        # Clear hidden/system attrs that can block deletes on cloud drives.
        Get-ChildItem -LiteralPath $LegacyRepoVenv -Recurse -Force -ErrorAction SilentlyContinue |
            ForEach-Object { $_.Attributes = 'Normal' }
        (Get-Item -LiteralPath $LegacyRepoVenv -Force).Attributes = 'Normal'
        Remove-Item -Recurse -Force -LiteralPath $LegacyRepoVenv -ErrorAction Stop
    } catch {
        Write-Warning "[venv] Could not fully remove $LegacyRepoVenv ($($_.Exception.Message)). Delete it manually; companion uses $VenvDir instead."
    }
}
$legacyVenvMarker = Join-Path $ScriptDir ".venv-DO-NOT-USE.txt"
if (-not (Test-Path -LiteralPath $legacyVenvMarker)) {
    @(
        "Do not create .venv in this folder."
        "The companion virtualenv is machine-local:"
        "  %LOCALAPPDATA%\pcloud_web_companion\venv"
        "Run ..\setup\Setup-LoopSegmentsWindows.ps1 on each PC."
    ) -join [Environment]::NewLine | Set-Content -LiteralPath $legacyVenvMarker -Encoding utf8
}

if (-not $RecreateVenv -and -not (Test-CompanionVenvHealthy -Dir $VenvDir -Exe $PythonExe)) {
    if (Test-Path -LiteralPath $VenvDir) {
        Write-Host "[venv] Existing venv is stale or from another PC/user; recreating $VenvDir"
        $RecreateVenv = $true
    }
}

if ($RecreateVenv -and (Test-Path $VenvDir)) {
    Write-Host "[venv] Removing existing $VenvDir"
    Remove-Item -Recurse -Force $VenvDir
}

if (-not (Test-Path $PythonExe)) {
    $pyRt = Get-LoopSegmentsPythonRuntime -ForVenv
    if (-not $pyRt) {
        throw @"
No suitable Python for companion venv (need 3.9-3.13; prefer 3.12).

$(Get-LoopSegmentsPythonInstallHint)
"@
    }
    New-Item -ItemType Directory -Force -Path $CompanionLocalRoot | Out-Null
    Write-Host "[venv] Creating virtualenv at $VenvDir with $($pyRt.Display)"
    $create = Invoke-LoopSegmentsPythonRuntime -Runtime $pyRt -ArgumentList @("-m", "venv", $VenvDir)
    if ($create.ExitCode -ne 0) {
        $create.Lines | ForEach-Object { Write-Host $_ }
        throw "venv create failed (exit $($create.ExitCode)) via $($pyRt.Display)"
    }
}

if (-not (Test-Path $Requirements)) {
    throw "Missing requirements file: $Requirements"
}

$CurrentReqHash = (Get-FileHash -Path $Requirements -Algorithm SHA256).Hash
$PreviousReqHash = ""
if (Test-Path $DepsStamp) {
    $PreviousReqHash = (Get-Content -Path $DepsStamp -Raw).Trim()
}

$NeedsDeps = $ForceDeps -or $RecreateVenv -or (-not (Test-Path $DepsStamp)) -or ($CurrentReqHash -ne $PreviousReqHash)

if ($NeedsDeps) {
    Write-Host "[venv] Installing dependencies from requirements.txt"
    & $PythonExe -m pip install --upgrade pip
    if ($LASTEXITCODE -ne 0) { throw "pip upgrade failed (exit $LASTEXITCODE)" }
    & $PythonExe -m pip install -r $Requirements
    if ($LASTEXITCODE -ne 0) { throw "pip install failed (exit $LASTEXITCODE)" }
    Set-Content -Path $DepsStamp -Value $CurrentReqHash -Encoding ascii
} else {
    Write-Host "[venv] Dependencies unchanged; skipping pip install"
}

function Get-PlaywrightChromiumExe {
    $path = & $PythonExe -c @"
from playwright.sync_api import sync_playwright
with sync_playwright() as p:
    print(p.chromium.executable_path)
"@
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($path)) {
        return $null
    }
    return $path.Trim()
}

Write-Host "[chromium] Resolving executable path expected by Playwright"
$ChromiumExe = Get-PlaywrightChromiumExe
# Any leftover chromium-* folder is not enough - version must match this Playwright package.
$NeedsChromium = $ForceDeps -or [string]::IsNullOrWhiteSpace($ChromiumExe) -or -not (Test-Path $ChromiumExe)
if ($NeedsChromium) {
    Write-Host "[playwright] Installing Chromium for this Playwright version (cache: $PlaywrightCache)"
    if (-not [string]::IsNullOrWhiteSpace($ChromiumExe)) {
        Write-Host "[playwright] Missing executable: $ChromiumExe"
    }
    & $PythonExe -m playwright install chromium
    if ($LASTEXITCODE -ne 0) {
        throw "playwright install chromium failed (exit $LASTEXITCODE). Re-run with -ForceDeps if needed."
    }
    $ChromiumExe = Get-PlaywrightChromiumExe
}

if ([string]::IsNullOrWhiteSpace($ChromiumExe) -or -not (Test-Path $ChromiumExe)) {
    throw "Chromium executable not found after install: $ChromiumExe"
}
Write-Host "[chromium] $ChromiumExe"

function Sync-LanConfigFromLoopSegments {
    $lanConfigPath = Join-Path $ExtensionDir "lan_config.json"
    # Integrated layout: windows/pcloud_web_companion -> parent is windows/
    # Legacy sibling layout: .../pcloud_web_companion next to ios_3d_loop_segments/
    $windowsDirCandidates = @(
        (Split-Path -Parent $ScriptDir)
        (Join-Path (Split-Path -Parent $ScriptDir) "ios_3d_loop_segments\windows")
        (Join-Path (Split-Path -Parent (Split-Path -Parent $ScriptDir)) "ios_3d_loop_segments\windows")
    )

    $sourcePath = $null
    $examplePath = $null
    foreach ($windowsDir in $windowsDirCandidates) {
        $settingsPath = Join-Path $windowsDir "loop-segments-windows.json"
        $examplePath = Join-Path $windowsDir "loop-segments-windows.example.json"
        if (Test-Path -LiteralPath $settingsPath) {
            $sourcePath = $settingsPath
            break
        }
        if (-not $sourcePath -and (Test-Path -LiteralPath $examplePath)) {
            $sourcePath = $examplePath
            Write-Host "[lan] loop-segments-windows.json missing; using example at $examplePath"
            break
        }
    }

    if (-not $sourcePath) {
        Write-Warning "[lan] No Loop Segments windows settings found; leaving $lanConfigPath unchanged"
        return
    }

    # phoneLanHostSource / preferUsbPhoneLanHost (super-config, set before startup):
    # usb → companion lan_config uses USB pcapd IP (does not rewrite loop-segments-windows.json phoneLanHost).
    # config → force saved phoneLanHost.
    $preferUsb = $false
    $configHost = ''
    try {
        if (Get-Command Test-LoopSegmentsPreferUsbPhoneLanHost -ErrorAction SilentlyContinue) {
            $preferUsb = [bool](Test-LoopSegmentsPreferUsbPhoneLanHost)
            $configHost = ([string](Get-LoopSegmentsWindowsSettings).phoneLanHost).Trim()
        } elseif (Get-Command Get-LoopSegmentsWindowsSettings -ErrorAction SilentlyContinue) {
            $ls = Get-LoopSegmentsWindowsSettings
            $preferUsb = [bool]$ls.preferUsbPhoneLanHost
            $configHost = ([string]$ls.phoneLanHost).Trim()
        }
    } catch {}
    if ([string]::IsNullOrWhiteSpace($configHost)) {
        try {
            $peek = Get-Content -LiteralPath $sourcePath -Raw | ConvertFrom-Json
            # StrictMode-safe: older json may omit these fields.
            $peekSource = $peek.PSObject.Properties['phoneLanHostSource']
            $peekPrefer = $peek.PSObject.Properties['preferUsbPhoneLanHost']
            if ($null -ne $peekSource -or $null -ne $peekPrefer) {
                $resolved = 'config'
                if (Get-Command Resolve-LoopSegmentsPhoneLanHostSourceValue -ErrorAction SilentlyContinue) {
                    $resolved = Resolve-LoopSegmentsPhoneLanHostSourceValue `
                        -Source $(if ($null -ne $peekSource) { $peekSource.Value } else { $null }) `
                        -PreferUsb $(if ($null -ne $peekPrefer) { $peekPrefer.Value } else { $null })
                } elseif ($null -ne $peekPrefer) {
                    $resolved = if ([bool]$peekPrefer.Value) { 'usb' } else { 'config' }
                } elseif ($null -ne $peekSource) {
                    $raw = ([string]$peekSource.Value).Trim().ToLowerInvariant()
                    $resolved = if ($raw -eq 'usb') { 'usb' } else { 'config' }
                }
                $preferUsb = ($resolved -eq 'usb')
            }
            $configHost = ([string]$peek.phoneLanHost).Trim()
        } catch {}
    }

    $hostName = $configHost
    $sourceLabel = if ($preferUsb) { 'usb' } else { 'config' }
    if ($preferUsb -and (Get-Command Get-LoopSegmentsIphoneLanIpv4ViaUsb -ErrorAction SilentlyContinue)) {
        Write-Host "[lan] phoneLanHostSource=usb — companion target from USB pcapd (config phoneLanHost unchanged)"
        try {
            $usb = Get-LoopSegmentsIphoneLanIpv4ViaUsb
            if ($usb.Ok -and -not [string]::IsNullOrWhiteSpace($usb.Ip)) {
                $hostName = $usb.Ip.Trim()
                Write-Host "[lan] USB phone IP $hostName (config remains $(if ($configHost) { $configHost } else { '(empty)' }))"
            } elseif ([string]::IsNullOrWhiteSpace($hostName)) {
                Write-Warning "[lan] No phone IP over USB and phoneLanHost is empty"
            } else {
                Write-Warning "[lan] USB pcapd failed — falling back to config $hostName"
            }
        } catch {
            Write-Warning "[lan] USB pcapd failed: $($_.Exception.Message) — using config $(if ($hostName) { $hostName } else { '(empty)' })"
        }
    } elseif (-not [string]::IsNullOrWhiteSpace($hostName)) {
        Write-Host "[lan] phoneLanHostSource=config — using configured $hostName"
    }
    if ([string]::IsNullOrWhiteSpace($hostName)) {
        # Empty phoneLanHost = the phone is on whatever network this PC is on now. The json stays empty.
        $hostName = Find-PhoneOnPcNetwork
        if (-not $hostName) {
            Write-Warning "[lan] Phone not found on this PC's network (app closed, or phone on another Wi-Fi). Starting anyway: looked for again after the USB launch; until then downloads wait in the pCloud inbox."
        }
    }

    $settings = Get-Content -LiteralPath $sourcePath -Raw | ConvertFrom-Json
    # StrictMode-safe re-read of super-config from the same file used for WebDAV fields.
    $preferProp = $settings.PSObject.Properties['preferUsbPhoneLanHost']
    $sourceProp = $settings.PSObject.Properties['phoneLanHostSource']
    if ($null -ne $sourceProp -or $null -ne $preferProp) {
        if (Get-Command Resolve-LoopSegmentsPhoneLanHostSourceValue -ErrorAction SilentlyContinue) {
            $sourceLabel = Resolve-LoopSegmentsPhoneLanHostSourceValue `
                -Source $(if ($null -ne $sourceProp) { $sourceProp.Value } else { $null }) `
                -PreferUsb $(if ($null -ne $preferProp) { $preferProp.Value } else { $null })
        } elseif ($null -ne $preferProp) {
            $sourceLabel = if ([bool]$preferProp.Value) { 'usb' } else { 'config' }
        }
        $preferUsb = ($sourceLabel -eq 'usb')
    }

    $port = 8765
    if ($null -ne $settings.lanPort -and [int]$settings.lanPort -gt 0) {
        $port = [int]$settings.lanPort
    }

    $user = "admin"
    if (-not [string]::IsNullOrWhiteSpace([string]$settings.webdavUser)) {
        $user = [string]$settings.webdavUser
    }

    # No built-in fallback: the password comes only from this PC's private json.
    $password = ""
    if (-not [string]::IsNullOrWhiteSpace([string]$settings.webdavPassword)) {
        $password = [string]$settings.webdavPassword
    }

    # pCloud folder the extension crawls for its startup WAN speed test on the iPhone hotspot.
    $wanSeedFolder = '/p_cld_media'
    $seedProp = $settings.PSObject.Properties['wanSeedFolder']
    if ($null -ne $seedProp -and -not [string]::IsNullOrWhiteSpace([string]$seedProp.Value)) {
        $wanSeedFolder = ([string]$seedProp.Value).Trim()
    }

    $lanConfig = [ordered]@{
        phoneLanHost          = $hostName.Trim()
        lanPort               = $port
        webdavUser            = $user
        webdavPassword        = $password
        phoneLanHostSource    = $(if ($preferUsb) { 'usb' } else { 'config' })
        preferUsbPhoneLanHost = [bool]$preferUsb
        configPhoneLanHost    = $configHost
        wanSeedFolder         = $wanSeedFolder
    }

    $json = $lanConfig | ConvertTo-Json -Depth 3
    # UTF-8 without BOM - BOM breaks extension JSON.parse on some Chromium builds
    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($lanConfigPath, $json + "`n", $utf8NoBom)
    Write-Host "[lan] Synced $lanConfigPath -> $(if ($lanConfig.phoneLanHost) { "http://$($lanConfig.phoneLanHost):$($lanConfig.lanPort)/" } else { 'no phone address yet' })"
}

function Find-PhoneOnPcNetwork {
    param([int] $WaitSec = 0, [switch] $SkipUsb)
    if (-not (Get-Command Find-LoopSegmentsPhoneOnPcNetwork -ErrorAction SilentlyContinue)) { return '' }
    $nets = @(Get-LoopSegmentsPcLanIpv4Addresses | ForEach-Object { $_ -replace '\.\d+$', '.x' } | Select-Object -Unique)
    Write-Host "[lan] phoneLanHost is empty - looking for the phone on this PC's network ($(if ($nets) { $nets -join ', ' } else { 'none' }))..."
    $ip = [string](Find-LoopSegmentsPhoneOnPcNetwork -WaitSec $WaitSec -SkipUsb:$SkipUsb)
    if ($ip) { Write-Host "[lan] Phone found at $ip (loop-segments-windows.json stays empty)" }
    return $ip
}

function Update-EmptyLanConfigHost {
    # lan_config.json without a phone address (empty phoneLanHost, phone not found at start): look again and
    # write what is found to the repo copy and the extension's local copy, which it re-reads on each use.
    # Returns $true when lan_config.json has an address.
    param([int] $WaitSec = 0, [switch] $SkipUsb)
    if (Get-LanConfigPhoneHost) { return $true }
    $src = Join-Path $ExtensionDir "lan_config.json"
    if (-not (Test-Path -LiteralPath $src)) { return $false }
    $ip = Find-PhoneOnPcNetwork -WaitSec $WaitSec -SkipUsb:$SkipUsb
    if (-not $ip) { return $false }
    $cfg = Get-Content -LiteralPath $src -Raw | ConvertFrom-Json
    $cfg.phoneLanHost = $ip
    $json = ($cfg | ConvertTo-Json -Depth 3) + "`n"
    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    $localExt = Join-Path $env:LOCALAPPDATA "pcloud_web_companion\extension"
    [System.IO.File]::WriteAllText($src, $json, $utf8NoBom)
    if (Test-Path -LiteralPath $localExt) {
        [System.IO.File]::WriteAllText((Join-Path $localExt "lan_config.json"), $json, $utf8NoBom)
    }
    return $true
}

function Sync-ExtensionToLocalDisk {
    # Chromium refuses unpacked extensions from network/cloud drives (P:).
    $localExt = Join-Path $env:LOCALAPPDATA "pcloud_web_companion\extension"
    New-Item -ItemType Directory -Force -Path $localExt | Out-Null

    $files = @(
        "manifest.json"
        "background.js"
        "pcloud_fileid_hook_main.js"
        "pcloud_folder_tracker.js"
        "lan_quest_button.js"
        "offscreen.html"
        "offscreen.js"
        "logs.html"
        "logs.js"
        "icon.png"
        "lan_config.json"
    )

    foreach ($name in $files) {
        $src = Join-Path $ExtensionDir $name
        if (-not (Test-Path -LiteralPath $src)) {
            if ($name -eq "pcloud_folder_tracker.js") {
                Write-Warning "[ext] Optional missing: $src"
                continue
            }
            throw "Missing extension file: $src"
        }
        Copy-Item -LiteralPath $src -Destination (Join-Path $localExt $name) -Force
    }

    Write-Host "[ext] Local unpack: $localExt"
    return $localExt
}

function Start-HiddenPowerShell {
    param(
        [Parameter(Mandatory = $true)] [string[]] $ArgumentList,
        # Survive parent console X (exit watchdog). Rest-log sink does not need this.
        [switch] $BreakAwayFromConsoleJob
    )

    $argString = ($ArgumentList | ForEach-Object {
            $a = [string]$_
            if ($a -match '[\s"]') {
                '"' + ($a -replace '\\', '\\' -replace '"', '\"') + '"'
            } else {
                $a
            }
        }) -join ' '

    $psExe = Get-LoopSegmentsPwshExe
    # -WindowStyle Hidden alone still flashes a console; CreateNoWindow avoids that.
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $psExe
    $psi.Arguments = "-NoProfile -NoLogo -NonInteractive $argString"
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden

    if (-not $BreakAwayFromConsoleJob) {
        return [System.Diagnostics.Process]::Start($psi)
    }

    # Detach from the console job so closing the companion window does not kill this child.
    # PowerShell $null marshals as "" for string P/Invoke - that makes CreateProcess return
    # ERROR_INVALID_NAME. Use IntPtr.Zero for lpApplicationName and a writable StringBuilder.
    if (-not ("CompanionDetachedProc" -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class CompanionDetachedProc {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct STARTUPINFO {
        public int cb;
        public IntPtr lpReserved;
        public IntPtr lpDesktop;
        public IntPtr lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2;
        public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)]
    public struct PROCESS_INFORMATION {
        public IntPtr hProcess, hThread;
        public int dwProcessId, dwThreadId;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool CreateProcess(
        IntPtr lpApplicationName,
        StringBuilder lpCommandLine,
        IntPtr lpProcessAttributes,
        IntPtr lpThreadAttributes,
        bool bInheritHandles,
        uint dwCreationFlags,
        IntPtr lpEnvironment,
        string lpCurrentDirectory,
        ref STARTUPINFO lpStartupInfo,
        out PROCESS_INFORMATION lpProcessInformation);
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool CloseHandle(IntPtr hObject);
    public const uint CREATE_NO_WINDOW = 0x08000000;
    public const uint CREATE_NEW_PROCESS_GROUP = 0x00000200;
    public const uint CREATE_BREAKAWAY_FROM_JOB = 0x01000000;

    public static int Start(string exePath, string arguments, bool breakAway) {
        string cmd = "\"" + exePath + "\" " + arguments;
        var sb = new StringBuilder(cmd);
        var si = new STARTUPINFO();
        si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
        PROCESS_INFORMATION pi;
        uint flags = CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP;
        if (breakAway) flags |= CREATE_BREAKAWAY_FROM_JOB;
        if (!CreateProcess(IntPtr.Zero, sb, IntPtr.Zero, IntPtr.Zero, false, flags,
                IntPtr.Zero, null, ref si, out pi)) {
            return 0;
        }
        int pid = pi.dwProcessId;
        if (pi.hThread != IntPtr.Zero) CloseHandle(pi.hThread);
        if (pi.hProcess != IntPtr.Zero) CloseHandle(pi.hProcess);
        return pid;
    }
}
"@
    }

    $pidStarted = [CompanionDetachedProc]::Start($psExe, $psi.Arguments, $true)
    if ($pidStarted -le 0) {
        $pidStarted = [CompanionDetachedProc]::Start($psExe, $psi.Arguments, $false)
    }
    if ($pidStarted -le 0) {
        $err = [ComponentModel.Win32Exception]::new([Runtime.InteropServices.Marshal]::GetLastWin32Error())
        throw "CreateProcess failed (Win32 $($err.Message))"
    }
    return [pscustomobject]@{ Id = $pidStarted }
}

function Start-RestLogSink {
    param(
        # Mid-session revive: keep rest.log; do not wipe prior OPEN_EXPLORER lines.
        [switch] $KeepExistingLog
    )
    $sinkScript = Join-Path $ScriptDir "_rest_log_sink.ps1"
    # Keep on P: / repo companion folder (not LOCALAPPDATA) so logs sync with the project tree.
    $logFile = Join-Path $ScriptDir "rest.log"
    if (-not (Test-Path -LiteralPath $sinkScript)) {
        Write-Warning "[rest-log] Missing $sinkScript"
        return
    }

    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $logFile) | Out-Null
    if (-not $KeepExistingLog) {
        # Archive previous rest.log under logs\, then truncate (retention applied there).
        Initialize-CompanionRestLogArchive -RestLogPath $logFile -CompanionRoot $ScriptDir
    }
    Write-Host "[rest-log] Starting sink -> $logFile"
    # The hybrid media_files.txt is kept across sessions; clear it by hand with Ctrl+Shift+L
    # or the popup's Clear button.
    # Break away from the console job - otherwise the sink can vanish mid-session while
    # the companion console stays up, and every Open pCloud Drive folder click fails hard.
    [void](Start-HiddenPowerShell -BreakAwayFromConsoleJob -ArgumentList @(
            "-ExecutionPolicy", "Bypass",
            "-File", $sinkScript,
            "-LogFile", $logFile,
            "-Port", "18765",
            "-CompanionPid", "$PID"
        ))

    # Child powershell cold-start + sink's own "kill previous" sleep. Clash TUN can break
    # WinHTTP to 127.0.0.1 - probe with raw TCP HTTP, not HttpWebRequest.
    $deadline = [datetime]::UtcNow.AddSeconds(20)
    $ok = $false
    while ([datetime]::UtcNow -lt $deadline) {
        if (Test-TcpPortOpen -HostName '127.0.0.1' -Port 18765 -TimeoutMs 400) {
            try {
                $health = Invoke-LoopbackHttpGet -Path '/health' -Port 18765 -TimeoutMs 1500
                if ($health.StatusCode -eq 200) {
                    Write-Host "[rest-log] Sink OK ($($health.StatusCode))"
                    $ok = $true
                    break
                }
            } catch {
                # Port open but HTTP not ready yet
            }
        }
        Start-Sleep -Milliseconds 300
    }
    if (-not $ok) {
        if (Test-TcpPortOpen -HostName '127.0.0.1' -Port 18765 -TimeoutMs 500) {
            Write-Host "[rest-log] Sink port 18765 is listening (HTTP health still flaky - continuing)" -ForegroundColor DarkYellow
        } else {
            Write-Warning "[rest-log] Sink not reachable after 20s (extension logs / phone-lan relay may miss this run)"
        }
    }
}

function Test-RestLogSinkHealthy {
    if (-not (Test-TcpPortOpen -HostName '127.0.0.1' -Port 18765 -TimeoutMs 400)) {
        return $false
    }
    # The sink handles one request at a time: a relay to a phone that does not answer takes ~12 s and an inbox
    # write a few seconds. Port open but slow = busy, so ask again with a long wait before calling it down.
    foreach ($timeoutMs in 1500, 20000) {
        try {
            $health = Invoke-LoopbackHttpGet -Path '/health' -Port 18765 -TimeoutMs $timeoutMs
            if ($health.StatusCode -eq 200) { return $true }
        } catch {}
    }
    return $false
}

function Ensure-RestLogSink {
    if (Test-RestLogSinkHealthy) { return }
    Write-Warning "[rest-log] Sink on :18765 is down - restarting (Open pCloud Drive folder / phone-lan need it)"
    Start-RestLogSink -KeepExistingLog
}

function Test-TcpPortOpen {
    param(
        [string]$HostName,
        [int]$Port,
        [int]$TimeoutMs = 2000
    )
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $iar = $client.BeginConnect($HostName, $Port, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            return $false
        }
        $client.EndConnect($iar)
        return $client.Connected
    } catch {
        return $false
    } finally {
        if ($null -ne $client) {
            try { $client.Close() } catch {}
        }
    }
}

# Raw loopback HTTP - avoids WinHTTP/Clash resetting HttpWebRequest to 127.0.0.1.
function Invoke-LoopbackHttpGet {
    param(
        [string]$Path = '/health',
        [int]$Port = 18765,
        [int]$TimeoutMs = 2000
    )
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $iar = $client.BeginConnect('127.0.0.1', $Port, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            throw "connect timeout ${TimeoutMs}ms"
        }
        $client.EndConnect($iar)
        $stream = $client.GetStream()
        $stream.ReadTimeout = $TimeoutMs
        $stream.WriteTimeout = $TimeoutMs
        $req = "GET $Path HTTP/1.1`r`nHost: 127.0.0.1:$Port`r`nConnection: close`r`n`r`n"
        $bytes = [Text.Encoding]::ASCII.GetBytes($req)
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush()
        $reader = New-Object System.IO.StreamReader($stream, [Text.Encoding]::ASCII)
        $response = $reader.ReadToEnd()
        if ($response -notmatch 'HTTP/1\.[01]\s+(\d+)') {
            throw "no HTTP status in response"
        }
        return @{
            StatusCode = [int]$Matches[1]
            Body       = $response
        }
    } finally {
        if ($null -ne $client) {
            try { $client.Close() } catch {}
        }
    }
}

# Clash / system HTTP proxies often send RFC1918 phone LAN through a remote node.
# Probe and Chromium must go DIRECT to loopback + private ranges.
function Get-CompanionProxyBypassList {
    param([string]$PhoneHost = '')
    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($p in @(
            '<-loopback>'
            '127.0.0.1'
            'localhost'
            '*.local'
            '10.0.0.0/8'
            '172.16.0.0/12'
            '192.168.0.0/16'
            '169.254.0.0/16'
        )) {
        [void]$parts.Add($p)
    }
    $phone = ([string]$PhoneHost).Trim()
    if ($phone -and -not $parts.Contains($phone)) {
        [void]$parts.Add($phone)
    }
    return ($parts -join ';')
}

function Get-SystemHttpProxyServer {
    foreach ($name in @('HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY', 'https_proxy', 'http_proxy', 'all_proxy')) {
        $v = [Environment]::GetEnvironmentVariable($name)
        if (-not [string]::IsNullOrWhiteSpace($v)) {
            return $v.Trim().TrimEnd('/')
        }
    }
    try {
        $key = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
        if ($key.ProxyEnable -eq 1 -and -not [string]::IsNullOrWhiteSpace([string]$key.ProxyServer)) {
            $s = [string]$key.ProxyServer
            if ($s -match '(?i)(?:https?|all)=([^;]+)') {
                return $Matches[1].Trim()
            }
            return $s.Trim()
        }
    } catch {}
    # Common Clash / Clash Verge / Clash Meta mixed ports when system proxy is not yet written.
    foreach ($port in @(7890, 7897, 7891, 10809, 1080)) {
        if (Test-TcpPortOpen -HostName '127.0.0.1' -Port $port -TimeoutMs 150) {
            return "127.0.0.1:$port"
        }
    }
    return $null
}

function ConvertTo-ChromeProxyServerArg {
    param([string]$ProxyServer)
    if ([string]::IsNullOrWhiteSpace($ProxyServer)) { return $null }
    $p = $ProxyServer.Trim()
    if ($p -match '^(?i)socks5h?://') {
        return $p
    }
    if ($p -match '^(?i)https?://') {
        return $p
    }
    return "http://$p"
}

function Invoke-DirectHttpGet {
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [int]$TimeoutSec = 3,
        [switch]$IncludeBody
    )
    $req = [System.Net.HttpWebRequest]::Create($Uri)
    $req.Method = 'GET'
    $req.Timeout = [Math]::Max(1, $TimeoutSec) * 1000
    $req.ReadWriteTimeout = $req.Timeout
    $req.AllowAutoRedirect = $true
    # Empty proxy = do not use WinINET/Clash system proxy (PS 5.1 has no -NoProxy).
    $req.Proxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy()
    # Phone URLs only: status.json and the LAN pages need the WebDAV login.
    if (Get-Command Get-LoopSegmentsPhoneWebDavAuthHeader -ErrorAction SilentlyContinue) {
        $auth = Get-LoopSegmentsPhoneWebDavAuthHeader
        foreach ($key in $auth.Keys) { $req.Headers[$key] = [string]$auth[$key] }
    }
    $resp = $null
    try {
        $resp = $req.GetResponse()
        $body = $null
        if ($IncludeBody) {
            $reader = New-Object System.IO.StreamReader($resp.GetResponseStream())
            $body = $reader.ReadToEnd()
            $reader.Close()
        }
        return @{
            StatusCode = [int]$resp.StatusCode
            Body       = $body
        }
    } catch [System.Net.WebException] {
        # 401 = server up but login refused (wrong webdavPassword); reachable, no body.
        if ($null -ne $_.Exception.Response) { return @{ StatusCode = [int]$_.Exception.Response.StatusCode; Body = $null } }
        throw
    } finally {
        if ($null -ne $resp) {
            try { $resp.Close() } catch {}
            try { $resp.Dispose() } catch {}
        }
    }
}

function Invoke-DirectHttpPostJson {
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [hashtable]$Headers = @{},
        [string]$Body = '{}',
        [int]$TimeoutSec = 20
    )
    $req = [System.Net.HttpWebRequest]::Create($Uri)
    $req.Method = 'POST'
    $req.Timeout = [Math]::Max(1, $TimeoutSec) * 1000
    $req.ReadWriteTimeout = $req.Timeout
    $req.AllowAutoRedirect = $true
    $req.ContentType = 'application/json'
    $req.Proxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy()
    foreach ($key in $Headers.Keys) {
        if ($key -ieq 'Authorization') {
            $req.Headers['Authorization'] = [string]$Headers[$key]
        } else {
            $req.Headers[$key] = [string]$Headers[$key]
        }
    }
    $payload = [Text.Encoding]::UTF8.GetBytes($Body)
    $req.ContentLength = $payload.Length
    $stream = $null
    $resp = $null
    try {
        $stream = $req.GetRequestStream()
        $stream.Write($payload, 0, $payload.Length)
        $stream.Close()
        $stream = $null
        $resp = $req.GetResponse()
        $reader = New-Object System.IO.StreamReader($resp.GetResponseStream())
        $text = $reader.ReadToEnd()
        $reader.Close()
        return @{
            StatusCode = [int]$resp.StatusCode
            Body       = $text
        }
    } catch [System.Net.WebException] {
        $exResp = $_.Exception.Response
        if ($null -eq $exResp) { throw }
        $reader = New-Object System.IO.StreamReader($exResp.GetResponseStream())
        $text = $reader.ReadToEnd()
        $reader.Close()
        return @{
            StatusCode = [int]$exResp.StatusCode
            Body       = $text
        }
    } finally {
        if ($null -ne $stream) {
            try { $stream.Close() } catch {}
        }
        if ($null -ne $resp) {
            try { $resp.Close() } catch {}
            try { $resp.Dispose() } catch {}
        }
    }
}

function Get-LanConfigPhoneHost {
    $lanConfigPath = Join-Path $ExtensionDir "lan_config.json"
    if (-not (Test-Path -LiteralPath $lanConfigPath)) { return '' }
    try {
        $lan = Get-Content -LiteralPath $lanConfigPath -Raw | ConvertFrom-Json
        return ([string]$lan.phoneLanHost).Trim()
    } catch {
        return ''
    }
}

function Test-PhoneLanPageReachable {
    param([switch]$Quiet)

    $lanConfigPath = Join-Path $ExtensionDir "lan_config.json"
    if (-not (Test-Path -LiteralPath $lanConfigPath)) {
        return $false
    }

    try {
        $lan = Get-Content -LiteralPath $lanConfigPath -Raw | ConvertFrom-Json
    } catch {
        if (-not $Quiet) {
            Write-Warning "[lan] Could not read $lanConfigPath : $_"
        }
        return $false
    }

    $hostName = [string]$lan.phoneLanHost
    if ([string]::IsNullOrWhiteSpace($hostName)) {
        return $false
    }

    $port = 8765
    if ($null -ne $lan.lanPort -and [int]$lan.lanPort -gt 0) {
        $port = [int]$lan.lanPort
    }

    if (-not $Quiet) {
        Write-Host "[lan] TCP probe ${hostName}:${port} ..."
    }
    if (-not (Test-TcpPortOpen -HostName $hostName -Port $port -TimeoutMs 2000)) {
        if (-not $Quiet) {
            Write-Host "[lan] Port closed/unreachable"
        }
        return $false
    }

    # Prefer /browse (companion target); fall back to /status.json. Bypass Clash/system proxy.
    $paths = @("/browse", "/status.json")
    foreach ($path in $paths) {
        $uri = "http://${hostName}:${port}${path}"
        try {
            if (-not $Quiet) {
                Write-Host "[lan] HTTP probe $uri (direct, no proxy) ..."
            }
            $resp = Invoke-DirectHttpGet -Uri $uri -TimeoutSec 3
            if ($resp.StatusCode -ge 200 -and $resp.StatusCode -lt 500) {
                if (-not $Quiet) {
                    Write-Host "[lan] Reachable ($($resp.StatusCode)): $uri"
                }
                return $true
            }
        } catch {
            if (-not $Quiet) {
                Write-Host "[lan] Not reachable: $uri ($($_.Exception.Message))"
            }
        }
    }
    return $false
}

function Test-PhonePCloudSignedIn {
    # LAN page up is not enough — need phone CredentialStore (pCloud WebDAV) for companion exports.
    param([switch]$Quiet)

    $lanConfigPath = Join-Path $ExtensionDir "lan_config.json"
    if (-not (Test-Path -LiteralPath $lanConfigPath)) { return $false }
    try {
        $lan = Get-Content -LiteralPath $lanConfigPath -Raw | ConvertFrom-Json
    } catch {
        return $false
    }
    $hostName = [string]$lan.phoneLanHost
    if ([string]::IsNullOrWhiteSpace($hostName)) { return $false }
    $port = 8765
    if ($null -ne $lan.lanPort -and [int]$lan.lanPort -gt 0) {
        $port = [int]$lan.lanPort
    }
    $uri = "http://${hostName}:${port}/pcloud_list.json?path=/"
    try {
        if (-not $Quiet) {
            Write-Host "[usb] Checking phone pCloud sign-in via $uri ..."
        }
        $resp = Invoke-DirectHttpGet -Uri $uri -TimeoutSec 8 -IncludeBody
        if ($null -eq $resp -or $resp.StatusCode -lt 200 -or $resp.StatusCode -ge 500) {
            return $false
        }
        if ([string]::IsNullOrWhiteSpace([string]$resp.Body)) { return $false }
        $json = $null
        try { $json = ([string]$resp.Body) | ConvertFrom-Json } catch { return $false }
        if ($null -eq $json) { return $false }
        $signedIn = $false
        if ($null -ne $json.signedIn) { $signedIn = [bool]$json.signedIn }
        if (-not $Quiet) {
            if ($signedIn) {
                Write-Host '[usb] Phone is signed in to pCloud (LAN).'
            } else {
                Write-Host '[usb] Phone is not signed in to pCloud (LAN).'
            }
        }
        return $signedIn
    } catch {
        if (-not $Quiet) {
            Write-Host ("[usb] pCloud sign-in check failed: {0}" -f $_.Exception.Message)
        }
        return $false
    }
}

function Wait-PhoneLanPageReachable {
    param(
        [int]$TimeoutSec = 45,
        [int]$IntervalMs = 1500,
        [string]$Label = 'lan'
    )

    if (Test-PhoneLanPageReachable) {
        return $true
    }

    Write-Host "[$Label] Waiting up to ${TimeoutSec}s for phone LAN (app may still be starting)..."
    $deadline = [datetime]::UtcNow.AddSeconds([Math]::Max(1, $TimeoutSec))
    $nextStatus = [datetime]::UtcNow.AddSeconds(5)
    while ([datetime]::UtcNow -lt $deadline) {
        Start-Sleep -Milliseconds $IntervalMs
        if (Test-PhoneLanPageReachable -Quiet) {
            Write-Host "[$Label] Phone LAN is up"
            # One verbose probe for the log
            [void](Test-PhoneLanPageReachable)
            return $true
        }
        if ([datetime]::UtcNow -ge $nextStatus) {
            # A probe can take a few seconds, so the deadline may already have passed here.
            $left = [int][Math]::Ceiling(($deadline - [datetime]::UtcNow).TotalSeconds)
            if ($left -gt 0) { Write-Host "[$Label] Still waiting for :8765 ($left s left)..." }
            $nextStatus = [datetime]::UtcNow.AddSeconds(5)
        }
    }
    return $false
}

function Invoke-EnsureVirtualDesktop {
    if ($SkipVirtualDesktop) {
        Write-Host "[vd] Skipping Virtual Desktop Streamer check (-SkipVirtualDesktop)"
        return
    }
    [void](Write-LoopSegmentsVirtualDesktopNotice -EnsureStarted)
}

function Invoke-EnsureClashMdnsRoute {
    if ($SkipClashMdnsRoute) {
        Write-Host "[clash] Skipping Clash TUN multicast check (-SkipClashMdnsRoute)"
        return
    }
    if (-not (Get-Command Write-LoopSegmentsClashMdnsNotice -ErrorAction SilentlyContinue)) {
        Write-Warning "[clash] Helper not loaded (no env_setup\\altserver_refresh\\VpnMulticast\\Get-VpnMulticast.ps1). Bonjour may stay empty under TUN."
        return
    }
    if (-not (Get-Command Test-ClashRunning -ErrorAction SilentlyContinue) -or -not (Test-ClashRunning)) {
        Write-Host "[clash] Clash/mihomo not running - skip TUN multicast fix"
        return
    }
    [void](Write-LoopSegmentsClashMdnsNotice -FixRoute)
}

function Invoke-PhoneNetworkSelect {
    # Before lan_config.json is written: bring up the network the saved phoneLanHost points at
    # (10.0.100.x -> join the 5pmY Wi-Fi; 172.20.10.1 -> join the iPhone hotspot's Wi-Fi; else nothing).
    # Never changes phoneLanHost; soft: never stops start-up.
    if ($SkipNetworkSelect) {
        Write-Host "[net] Skipping phone network select (-SkipNetworkSelect)"
        return
    }
    $selectPs1 = Join-Path $WindowsDir "lan\Select-LoopSegmentsPhoneNetwork.ps1"
    if (-not (Test-Path -LiteralPath $selectPs1)) {
        Write-Warning "[net] Missing $selectPs1"
        return
    }
    $psArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $selectPs1, '-NoWaitEnter')
    Write-Host "[net] > pwsh $($psArgs -join ' ')"
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & (Get-LoopSegmentsPwshExe) @psArgs
        $code = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 0 }
        $choice = switch ($code) {
            0 { 'phone LAN Wi-Fi' }
            3 { 'iPhone hotspot Wi-Fi' }
            4 { 'phoneLanHost as it is' }
            default { "switch failed (exit $code) - phoneLanHost as it is" }
        }
        Write-Host "[net] Phone network: $choice"
    } catch {
        Write-Warning "[net] $($_.Exception.Message)"
    } finally {
        $ErrorActionPreference = $prev
        $global:LASTEXITCODE = 0
    }
}

function Invoke-GatewayWifiRebootIfNeeded {
    # Align PC gateway with the *active* phone LAN host (lan_config after Sync),
    # not the saved config phoneLanHost alone — otherwise USB-on-192.x + config 10.x
    # wrongly reboots the PC onto 10.x while the phone stays on 192.x.
    $rebootPs1 = Join-Path $WindowsDir "lan\Invoke-LoopSegmentsGatewayWifiRebootIfNeeded.ps1"
    if (-not (Test-Path -LiteralPath $rebootPs1)) {
        Write-Warning "[gateway] Missing $rebootPs1 - skip gateway Wi-Fi reboot check"
        return
    }

    $activeHost = Get-LanConfigPhoneHost
    if (-not $activeHost) {
        Write-Host "[gateway] No phone address (phoneLanHost empty) - staying on this PC's current network"
        return
    }
    $psArgs = [System.Collections.Generic.List[string]]::new()
    [void]$psArgs.Add("-NoProfile")
    [void]$psArgs.Add("-ExecutionPolicy")
    [void]$psArgs.Add("Bypass")
    [void]$psArgs.Add("-File")
    [void]$psArgs.Add($rebootPs1)
    # Always -NoWaitEnter: companion owns the console Enter prompt (SkipGatewayReboot
    # used to omit it and left "Press Enter to close..." mid-startup).
    [void]$psArgs.Add("-NoWaitEnter")
    if (-not [string]::IsNullOrWhiteSpace($activeHost)) {
        [void]$psArgs.Add("-PhoneLanHost")
        [void]$psArgs.Add($activeHost)
    }
    if ($SkipGatewayReboot) {
        [void]$psArgs.Add("-SkipGatewayReboot")
    }

    if (-not [string]::IsNullOrWhiteSpace($activeHost)) {
        Write-Host "[gateway] Checking default gateway vs active phone LAN host $activeHost ..."
    } else {
        Write-Host "[gateway] Checking default gateway vs phone LAN page subnet..."
    }
    Write-Host "[gateway] > pwsh $($psArgs -join ' ')"
    & (Get-LoopSegmentsPwshExe) @psArgs
    $code = $LASTEXITCODE
    if ($null -eq $code) { $code = 0 }
    if ($code -ne 0) {
        throw "[gateway] Wrong-subnet recovery failed after reboot rounds (exit $code). Fix Wi-Fi to the app LAN page subnet, then re-run (or use -SkipGatewayReboot)."
    }
}

function Invoke-BackgroundLoopSegmentsViaUsb {
    # Soft: USB Home when Loop Segments is still foreground (same as finish-time Home).
    param(
        [string]$Label = 'home',
        [switch]$FailNeedsEnter
    )
    if ($SkipGoHome) {
        Write-Host "[$Label] Skipping iPhone Home press (-SkipGoHome)"
        return
    }
    $homePs1 = Join-Path $UsbDir "Go-IphoneHomeViaUsb.ps1"
    if (-not (Test-Path -LiteralPath $homePs1)) {
        Write-Warning "[$Label] Missing $homePs1"
        return
    }
    Write-Host "[$Label] USB Home if Loop Segments is still foreground (skip when backgrounded or locked)..."
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $code = 1
    try {
        & $homePs1 -NoWaitEnter
        $code = 0
    } catch {
        $msg = [string]$_.Exception.Message
        if ($msg -match 'HOME_USB_EXIT:(\d+)') {
            $code = [int]$Matches[1]
        } else {
            Write-Warning "[$Label] $($_.Exception.Message)"
            $code = 1
        }
    } finally {
        $ErrorActionPreference = $prev
        $global:LASTEXITCODE = 0
    }
    if ($code -eq 0) {
        Write-Host "[$Label] Done"
    } elseif ($code -eq 2) {
        Write-Host "[$Label] Skipped (no USB device)"
    } else {
        Write-Warning "[$Label] Home press did not succeed (exit $code) - phone may still show Loop Segments"
        if ($FailNeedsEnter) {
            $script:HomeFailedNeedEnter = $true
        }
    }
}

function Get-PhoneOffPhoneLanViaUsb {
    # The phone's Wi-Fi IPv4 over USB (its own address on its TCP connections over en0, ~6 s). Returns
    # @{ PhoneIp; LanHost } when it is on a Wi-Fi off the lan_config phoneLanHost /24, else $null
    # (on the phone LAN, no Wi-Fi traffic seen - which also means the phone LAN - or unknown).
    try {
        $lanConfigPath = Join-Path $ExtensionDir "lan_config.json"
        if (-not (Test-Path -LiteralPath $lanConfigPath)) { return $null }
        $lanHost = [string](Get-Content -LiteralPath $lanConfigPath -Raw | ConvertFrom-Json).phoneLanHost
        if ([string]::IsNullOrWhiteSpace($lanHost)) { return $null }
        $rt = Get-LoopSegmentsPythonRuntime -RequirePymobiledevice3
        if ($null -eq $rt) { return $null }
        $r = Invoke-LoopSegmentsPythonRuntime -Runtime $rt -ArgumentList @((Join-Path $UsbDir 'LoopSegments-UsbInfo.py'), 'wifi-ip')
        if ((($r.Lines -join "`n") -match '(?m)^WIFI_IP\t(\d+\.\d+\.\d+\.\d+)')) {
            $ip = $Matches[1]
            if (-not (Test-LoopSegmentsSameIpv4Slash24 -IpA $ip -IpB $lanHost)) {
                return [pscustomobject]@{ PhoneIp = $ip; LanHost = $lanHost }
            }
        }
    } catch {}
    return $null
}

function Invoke-LoopSegmentsUsbLaunch {
    # AltServer is opt-in (-EnsureAltServer) for AltStore users. SideStore needs LocalDevVPN only.
    [void](Write-LoopSegmentsAltServerNotice -AlwaysStatus -EnsureStarted -EnsureAltServer:$EnsureAltServer)

    $lanUp = Test-PhoneLanPageReachable
    if ($lanUp) {
        Write-Host "[lan] Status: UP (phone LAN responding)"
    } else {
        Write-Host "[lan] Status: DOWN (phone LAN not responding)"
    }

    if ($SkipUsbLaunch) {
        Write-Host "[usb] Skipping Loop Segments USB launch (-SkipUsbLaunch)"
        return
    }

    # Keep Alive / lock-screen export: leave the app alone when LAN is already serving
    # and the phone has pCloud credentials (companion can queue exports without foregrounding).
    if ($lanUp -and (Test-PhonePCloudSignedIn)) {
        Write-Host "[usb] Skipping USB foreground — LAN page up and phone signed in to pCloud."
        return
    }

    $launchPs1 = Join-Path $UsbDir "Launch-LoopSegmentsViaUsb.ps1"
    if (-not (Test-Path -LiteralPath $launchPs1)) {
        throw "[usb] Missing $launchPs1 - expected windows/usb/Launch-LoopSegmentsViaUsb.ps1"
    }

    $psArgs = [System.Collections.Generic.List[string]]::new()
    [void]$psArgs.Add("-NoProfile")
    [void]$psArgs.Add("-ExecutionPolicy")
    [void]$psArgs.Add("Bypass")
    [void]$psArgs.Add("-File")
    [void]$psArgs.Add($launchPs1)
    # Default SkipMount: DDI is usually already mounted after the first run.
    if (-not $UsbLaunchMount) {
        [void]$psArgs.Add("-SkipMount")
    }
    if ($EnsureAltServer) {
        [void]$psArgs.Add("-EnsureAltServer")
    }

    if ($lanUp) {
        Write-Host "[usb] Foregrounding Loop Segments on phone briefly (LAN up but not signed in to pCloud, or sign-in check failed)..."
    } else {
        Write-Host "[usb] LAN not reachable - launching Loop Segments on phone briefly to enable LAN..."
    }
    Write-Host "[usb] > pwsh $($psArgs -join ' ')"
    & (Get-LoopSegmentsPwshExe) @psArgs
    $code = $LASTEXITCODE
    if ($null -eq $code) { $code = 0 }

    if ($code -eq 3) {
        if ($script:CompanionBrowserStarted) {
            Write-Warning "[usb] Phone is LOCKED (exit 3). Unlock the iPhone so USB launch / Home-on-quit can work. Chromium stays open; downloads wait in the pCloud inbox."
            return
        }
        throw @"
[usb] Phone is LOCKED (exit 3). Unlock the iPhone, leave it on the Home Screen, then re-run.
Chromium was not started.
"@
    }
    if ($code -eq 2) {
        if ($lanUp -or $script:CompanionBrowserStarted) {
            Write-Warning @"
[usb] No iPhone on USB (exit 2)$(if ($lanUp) { ' - phone LAN is reachable' } else { ' - Chromium is already open; downloads wait in the pCloud inbox' }).
Plug in USB later for Home-on-quit / foreground.
"@
            return
        }
        throw @"
[usb] No iPhone on USB (exit 2). Plug in, Trust This Computer, unlock.
Phone LAN is also down, so the companion cannot talk to Loop Segments yet.
Refresh via SideStore (LocalDevVPN) or AltStore (-EnsureAltServer / https://altstore.io).
Chromium was not started. Use -SkipUsbLaunch to start Chromium without USB launch.
"@
    }
    if ($code -ne 0) {
        if ($lanUp -or $script:CompanionBrowserStarted) {
            Write-Warning @"
[usb] Launch-LoopSegmentsViaUsb.ps1 failed (exit $code)$(if ($lanUp) { ' - continuing because phone LAN is reachable' } else { ' - Chromium stays open; downloads wait in the pCloud inbox' }).
Fix USB / Developer Mode / cert trust when you need foreground or Home-on-quit.
"@
            return
        }
        throw @"
[usb] Launch-LoopSegmentsViaUsb.ps1 failed (exit $code). Fix USB / Developer Mode / cert trust, then re-run.
Chromium was not started. Use -SkipUsbLaunch to start Chromium without USB launch.
"@
    }
    Write-Host "[usb] Loop Segments launch OK"

    # Brief foreground only: wait for :8765, then Home so Keep Alive can hold LAN in background.
    # A phone on another Wi-Fi can never answer on the phone LAN: skip the wait (LAN recover, next,
    # moves the phone back) instead of spending 60 s on it.
    $off = Get-PhoneOffPhoneLanViaUsb
    if (-not (Update-EmptyLanConfigHost -WaitSec 30)) {
        Write-Warning "[usb] Phone not found on this PC's network - put both on the same Wi-Fi, or set phoneLanHost"
    } elseif ($off) {
        Write-Host "[usb] Phone is on $($off.PhoneIp), not the phone LAN ($($off.LanHost) /24) - skipping the :8765 wait; LAN recover moves it back next."
    } elseif (Wait-PhoneLanPageReachable -TimeoutSec 60 -Label 'usb') {
        Write-Host "[usb] LAN page reachable after foreground"
    } else {
        Write-Warning "[usb] LAN page still not reachable after foreground — backgrounding anyway"
    }
    Invoke-BackgroundLoopSegmentsViaUsb -Label 'usb'
}

function Get-CompanionMountDriveLetter {
    $settingsPath = Join-Path $WindowsDir "loop-segments-windows.json"
    $letter = 'L'
    if (Test-Path -LiteralPath $settingsPath) {
        try {
            $settings = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json
            if (-not [string]::IsNullOrWhiteSpace([string]$settings.mountDriveLetter)) {
                $letter = [string]$settings.mountDriveLetter
            }
        } catch {}
    }
    $letter = ([string]$letter).Trim().ToUpperInvariant()
    if ($letter.Length -lt 1) { return 'L' }
    return $letter.Substring(0, 1)
}

function Test-RcloneMountProcessForDrive {
    param([Parameter(Mandatory = $true)][string]$DriveLetter)
    if (Get-Command Test-LoopSegmentsRcloneMountOnDrive -ErrorAction SilentlyContinue) {
        return [bool](Test-LoopSegmentsRcloneMountOnDrive -DriveLetter $DriveLetter)
    }
    $escape = [regex]::Escape("${DriveLetter}:")
    $procs = @(Get-CimInstance Win32_Process -Filter "Name='rclone.exe'" -ErrorAction SilentlyContinue |
        Where-Object {
            $cmd = [string]$_.CommandLine
            $cmd -match '(?i)\bmount\b' -and $cmd -match $escape -and $cmd -match '(?i)loopsegments:'
        })
    return ($procs.Count -gt 0)
}

function Stop-CompanionPhoneRcloneMountForFinish {
    # After phone LAN AP bounce (or when :8765 dies), L: is a dead WinFsp/rclone drive.
    # Spawning a new pwsh for Home then hangs on InitializeDefaultDrives for that letter.
    # Kill mount in-process before bounce/Home — do not start another pwsh to -Unstick.
    # Never Remove-PSDrive / Test-Path the letter (those hang on wedged WinFsp).
    if (Get-Command Stop-LoopSegmentsPhoneRcloneMount -ErrorAction SilentlyContinue) {
        [void](Stop-LoopSegmentsPhoneRcloneMount)
        return
    }
    $letter = Get-CompanionMountDriveLetter
    $stoppedRclone = 0
    $stoppedPs = 0

    Get-CimInstance Win32_Process -Filter "Name='rclone.exe'" -ErrorAction SilentlyContinue |
        Where-Object {
            $cmd = [string]$_.CommandLine
            if ($cmd -notmatch '(?i)\bmount\b') { return $false }
            return ($cmd -match '(?i)loopsegments:' -or $cmd -match '(?i)LoopSegments')
        } |
        ForEach-Object {
            Write-Host "[rclone] Kill mount rclone PID $($_.ProcessId) before Wi-Fi bounce / Home"
            Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
            $stoppedRclone++
        }

    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Where-Object {
            $_.ProcessId -ne $PID -and
            $_.Name -match '(?i)^(powershell|pwsh)(\.exe)?$' -and
            [string]$_.CommandLine -match 'Mount-LoopSegmentsRclone\.ps1'
        } |
        ForEach-Object {
            Write-Host "[rclone] Kill mount console PID $($_.ProcessId)"
            Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
            $stoppedPs++
        }

    if ($stoppedRclone -gt 0 -or $stoppedPs -gt 0) {
        Write-Host "[rclone] Stopped phone mount (${stoppedRclone} rclone, ${stoppedPs} console) so Home will not hang on dead ${letter}:"
        Start-Sleep -Milliseconds 600
    }
}

function Invoke-PhoneLanRecoverIfNeeded {
    # Probe expected phone LAN page; if down, reboot off-subnet routers and wait (standalone script).
    if (-not (Update-EmptyLanConfigHost -SkipUsb)) {
        Write-Host "[lan-recover] No phone address (phoneLanHost empty, phone not found on this PC's network) - nothing to recover"
        return $false
    }
    if ($SkipGatewayReboot) {
        Write-Host "[lan-recover] Skipping off-subnet phone LAN recovery (-SkipGatewayReboot)"
        return (Wait-PhoneLanPageReachable -TimeoutSec 45 -Label 'rclone')
    }
    $recoverPs1 = Join-Path $WindowsDir "lan\Invoke-LoopSegmentsPhoneLanRecoverIfNeeded.ps1"
    if (-not (Test-Path -LiteralPath $recoverPs1)) {
        Write-Warning "[lan-recover] Missing $recoverPs1 - falling back to LAN wait only"
        return (Wait-PhoneLanPageReachable -TimeoutSec 45 -Label 'rclone')
    }

    Write-Host "[lan-recover] Ensuring phone LAN page is on the expected subnet..."
    Write-Host "[lan-recover] Running recover in-process (same window)..."
    $activeHost = Get-LanConfigPhoneHost
    $recoverArgs = @{ NoWaitEnter = $true }
    if (-not [string]::IsNullOrWhiteSpace($activeHost)) {
        $recoverArgs['PhoneLanHost'] = $activeHost
        Write-Host "[lan-recover] Active phone LAN host from lan_config: $activeHost"
    }
    $savedWait = ${function:Wait-PhoneLanPageReachable}
    $savedTest = ${function:Test-PhoneLanPageReachable}
    $savedTcp = ${function:Test-TcpPortOpen}
    $prevEap = $ErrorActionPreference
    $code = 0
    try {
        & $recoverPs1 @recoverArgs
        $code = 0
    } catch {
        $msg = [string]$_.Exception.Message
        if ($msg -match 'LAN_RECOVER_EXIT:(\d+)') {
            $code = [int]$Matches[1]
        } else {
            Write-Warning "[lan-recover] $msg - falling back to LAN wait only"
            return (Wait-PhoneLanPageReachable -TimeoutSec 45 -Label 'rclone')
        }
    } finally {
        $ErrorActionPreference = $prevEap
        if ($savedWait) { ${function:Wait-PhoneLanPageReachable} = $savedWait }
        if ($savedTest) { ${function:Test-PhoneLanPageReachable} = $savedTest }
        if ($savedTcp) { ${function:Test-TcpPortOpen} = $savedTcp }
    }
    if ($code -ne 0) {
        Write-Warning "[lan-recover] Phone LAN recover failed (exit $code)"
        return $false
    }
    return $true
}

function Invoke-NotifyCompanionMountDriveInExplorer {
    param([Parameter(Mandatory = $true)][string] $DriveLetter)
    if (-not (Get-Command Update-ExplorerForMappedDrive -ErrorAction SilentlyContinue)) { return }
    $letter = ([string]$DriveLetter).Trim().ToUpperInvariant()
    if ($letter.Length -lt 1) { return }
    $letter = $letter.Substring(0, 1)
    $root = "${letter}:\"
    if (-not (Test-Path -LiteralPath $root -ErrorAction SilentlyContinue)) { return }
    Update-ExplorerForMappedDrive -DriveRoot $root
    Write-Host "[rclone] Refreshed Explorer for $root"
}

function Test-RcloneDlnaProcessRunning {
    if (Get-Command Test-LoopSegmentsRcloneCommandLineIsOurDlna -ErrorAction SilentlyContinue) {
        $procs = @(Get-LoopSegmentsWin32Processes -Name 'rclone.exe' |
            Where-Object { Test-LoopSegmentsRcloneCommandLineIsOurDlna -CommandLine ([string]$_.CommandLine) })
        return ($procs.Count -gt 0)
    }
    $procs = @(Get-CimInstance Win32_Process -Filter "Name='rclone.exe'" -ErrorAction SilentlyContinue |
        Where-Object {
            $cmd = [string]$_.CommandLine
            $cmd -match '(?i)\bserve\b' -and $cmd -match '(?i)\bdlna\b' -and
                ($cmd -match '(?i)loopsegments:' -or $cmd -match '(?i)Loop Segments')
        })
    return ($procs.Count -gt 0)
}

function Invoke-AttemptRcloneDlnaServe {
    try {
        return (Invoke-AttemptRcloneDlnaServeCore)
    } catch {
        Write-Warning "[rclone-dlna] $($_.Exception.Message)"
        return $false
    }
}

function Invoke-AttemptRcloneDlnaServeCore {
    if ($SkipRcloneDlna -or -not $EnableRcloneDlna) {
        Write-Host '[rclone-dlna] Phone DLNA serve off (default; -EnableRcloneDlna to start it for Skybox Network)'
        return $false
    }

    $servePs1 = Join-Path $WindowsDir 'rclone\Serve-LoopSegmentsRcloneDlna.ps1'
    if (-not (Test-Path -LiteralPath $servePs1)) {
        Write-Warning "[rclone-dlna] Missing $servePs1 - skip DLNA serve"
        return $false
    }

    if (Test-RcloneDlnaProcessRunning) {
        Write-Host '[rclone-dlna] rclone serve dlna already running for loopsegments - ok'
        return $true
    }

    if (-not (Invoke-PhoneLanRecoverIfNeeded)) {
        Write-Warning '[rclone-dlna] Phone LAN not reachable - skip DLNA serve'
        return $false
    }

    try {
        Write-Host "[rclone-dlna] Starting serve via $servePs1 -Quick -Hidden (no extra console)..."
        $serveFile = ([System.IO.Path]::GetFullPath($servePs1) -replace '\\', '/')
        $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Quick -Hidden -NoWaitEnter' -f $serveFile
        $proc = Start-LoopSegmentsConsoleNoActivate -FilePath (Get-LoopSegmentsPwshExe) -ArgumentList $argLine `
            -WorkingDirectory (Split-Path -Parent $servePs1) -Hidden
        if ($proc -is [System.Array]) {
            $proc = @($proc | Where-Object { $_ -is [System.Diagnostics.Process] } | Select-Object -Last 1)[0]
        }
        if ($null -eq $proc) {
            Write-Warning '[rclone-dlna] Start-Process returned no process - continuing without DLNA'
            return $false
        }
        Write-Host "[rclone-dlna] DLNA host started (hidden PID $($proc.Id))"
    } catch {
        Write-Warning "[rclone-dlna] Could not start DLNA host: $($_.Exception.Message)"
        return $false
    }

    $deadline = [datetime]::UtcNow.AddSeconds(45)
    while ([datetime]::UtcNow -lt $deadline) {
        if (Test-RcloneDlnaProcessRunning) {
            $addr = ':7879'
            $name = 'Loop Segments'
            try { $addr = Get-LoopSegmentsRcloneDlnaAddr } catch {}
            try { $name = Get-LoopSegmentsRcloneDlnaName } catch {}
            Write-Host ("[rclone-dlna] Serving phone WebDAV as DLNA '{0}' on {1} (Quest Network channel)." -f $name, $addr)
            return $true
        }
        if ($proc -is [System.Diagnostics.Process] -and $proc.HasExited) {
            Write-Warning ("[rclone-dlna] DLNA console exited early (code {0}) - check that console." -f $proc.ExitCode)
            return $false
        }
        Start-Sleep -Milliseconds 400
    }

    if (Test-RcloneDlnaProcessRunning) {
        return $true
    }
    Write-Warning '[rclone-dlna] DLNA console started but rclone serve not seen yet - check that console.'
    return $false
}

function Invoke-AttemptRcloneMount {
    # Soft attempt: open Mount-LoopSegmentsRclone.ps1 in a separate console so Chromium is not blocked.
    # Failures only warn - companion continues (same spirit as USB missing when LAN is up).
    # Returns $true when the mount drive root looks ready.
    try {
        return (Invoke-AttemptRcloneMountCore)
    } catch {
        Write-Warning "[rclone] $($_.Exception.Message)"
        return $false
    }
}

function Invoke-AttemptRcloneMountCore {
    # Soft attempt: open Mount-LoopSegmentsRclone.ps1 in a separate console so Chromium is not blocked.
    # Failures only warn - companion continues (same spirit as USB missing when LAN is up).
    # Returns $true when the mount drive root looks ready.
    if ($SkipRcloneMount) {
        Write-Host "[rclone] Skipping phone mount (-SkipRcloneMount)"
        $letter = Get-CompanionMountDriveLetter
        return (Test-Path -LiteralPath "${letter}:\")
    }

    $mountPs1 = Join-Path $WindowsDir "rclone\Mount-LoopSegmentsRclone.ps1"
    if (-not (Test-Path -LiteralPath $mountPs1)) {
        Write-Warning "[rclone] Missing $mountPs1 - skip mount attempt"
        return $false
    }

    # USB launch may have just foregrounded the app; recover waits, then reboots off-subnet APs if still down.
    if (-not (Invoke-PhoneLanRecoverIfNeeded)) {
        Write-Warning "[rclone] Phone LAN not reachable - skip mount attempt (open Loop Segments / Keep Alive, check phoneLanHost / Wi-Fi)"
        return $false
    }

    $letter = if (Get-Command Resolve-LoopSegmentsMountDriveLetter -ErrorAction SilentlyContinue) {
        Resolve-LoopSegmentsMountDriveLetter -PersistIfChanged
    } else {
        Get-CompanionMountDriveLetter
    }
    $letter = ([string]$letter).Trim().ToUpperInvariant()
    if ($letter.Length -lt 1) { $letter = 'L' } else { $letter = $letter.Substring(0, 1) }
    $driveRoot = "${letter}:\"

    if (Test-RcloneMountProcessForDrive -DriveLetter $letter) {
        Write-Host "[rclone] ${letter}: already mounted (loopsegments rclone) - ok"
        $ready = [bool](Test-Path -LiteralPath $driveRoot -ErrorAction SilentlyContinue)
        if ($ready) {
            Invoke-NotifyCompanionMountDriveInExplorer -DriveLetter $letter
        }
        return $ready
    }

    if ((Test-Path -LiteralPath $driveRoot) -and -not (Test-RcloneMountProcessForDrive -DriveLetter $letter)) {
        Write-Warning "[rclone] ${driveRoot} still in use after picking a free letter - skip mount"
        return $false
    }

    try {
        Write-Host "[rclone] Attempting mount ${letter}: via $mountPs1 -Quick -DriveLetter $letter (minimized console, no focus steal; Ctrl+C there to unmount)..."
        # Start-Process ArgumentList treats \a \n in P:\all_scripts\... as escapes (same as
        # Chromium --load-extension). Forward slashes + one quoted -File string keep
        # "iOS apps" intact without eating \a. Array -File without quotes used to exit -196608.
        $mountFile = ([System.IO.Path]::GetFullPath($mountPs1) -replace '\\', '/')
        $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Quick -NoWaitEnter -DriveLetter {1}' -f $mountFile, $letter
        $proc = Start-LoopSegmentsConsoleNoActivate -FilePath (Get-LoopSegmentsPwshExe) -ArgumentList $argLine `
            -WorkingDirectory (Split-Path -Parent $mountPs1)
        if ($proc -is [System.Array]) {
            $proc = @($proc | Where-Object { $_ -is [System.Diagnostics.Process] } | Select-Object -Last 1)[0]
        }
        if ($null -eq $proc) {
            Write-Warning "[rclone] Start-Process returned no process - continuing without ${letter}:"
            return $false
        }
        Write-Host "[rclone] Mount window started minimized (PID $($proc.Id))"
    } catch {
        Write-Warning "[rclone] Could not start mount window: $($_.Exception.Message) - continuing without ${letter}:"
        return $false
    }

    $deadline = [datetime]::UtcNow.AddSeconds(60)
    while ([datetime]::UtcNow -lt $deadline) {
        if (Test-Path -LiteralPath $driveRoot) {
            Write-Host "[rclone] ${driveRoot} is up"
            Invoke-NotifyCompanionMountDriveInExplorer -DriveLetter $letter
            return $true
        }
        if ($proc -is [System.Diagnostics.Process] -and $proc.HasExited) {
            Write-Warning "[rclone] Mount window exited early (code $($proc.ExitCode)) - check that console. Continuing with Chromium."
            $rcloneLog = Get-LoopSegmentsRcloneMountLogPath
            if (-not $rcloneLog) {
                $rcloneLog = Join-Path $env:TEMP 'loopsegments-rclone-mount.log'
            }
            $archiveLog = $null
            try { $archiveLog = Get-LoopSegmentsRcloneMountLogArchivePath } catch {}
            $tailFrom = $null
            if ((Test-Path -LiteralPath $rcloneLog) -and ((Get-Item -LiteralPath $rcloneLog).Length -gt 0)) {
                $tailFrom = $rcloneLog
            } elseif ($archiveLog -and (Test-Path -LiteralPath $archiveLog)) {
                $tailFrom = $archiveLog
            }
            if ($tailFrom) {
                Write-Host '[rclone] Last mount log lines:' -ForegroundColor DarkYellow
                Get-Content -LiteralPath $tailFrom -Tail 25 -ErrorAction SilentlyContinue | ForEach-Object {
                    Write-Host ("  {0}" -f $_) -ForegroundColor DarkYellow
                }
            }
            try { Clear-LoopSegmentsRcloneMountLog } catch {}
            return $false
        }
        if (Test-RcloneMountProcessForDrive -DriveLetter $letter) {
            # Process started; WinFsp may still be attaching the letter.
            Start-Sleep -Milliseconds 500
            continue
        }
        Start-Sleep -Milliseconds 400
    }

    if ((Test-Path -LiteralPath $driveRoot -ErrorAction SilentlyContinue) -or (Test-RcloneMountProcessForDrive -DriveLetter $letter)) {
        Write-Host "[rclone] ${driveRoot} mount in progress / up"
        $ready = [bool](Test-Path -LiteralPath $driveRoot)
        if ($ready) {
            Invoke-NotifyCompanionMountDriveInExplorer -DriveLetter $letter
        }
        return $ready
    }

    Write-Warning "[rclone] Mount window started but ${driveRoot} not ready yet - check that console (WinFsp/rclone). Continuing with Chromium."
    return $false
}

function Invoke-WanSpeedProbeIfPhoneLan {
    # Soft: POST /wan_throughput.json (phone random pCloud Range ~30 s → Mbps). LAN page polls the result.
    if ($SkipWanThroughput) {
        Write-Host "[wan-bw] Skipping WAN throughput probe (-SkipWanThroughput)"
        return
    }

    $lanConfigPath = Join-Path $ExtensionDir "lan_config.json"
    if (-not (Test-Path -LiteralPath $lanConfigPath)) {
        Write-Warning "[wan-bw] Missing lan_config.json - skip WAN probe"
        return
    }
    try {
        $lan = Get-Content -LiteralPath $lanConfigPath -Raw | ConvertFrom-Json
    } catch {
        Write-Warning "[wan-bw] Could not read lan_config.json: $_"
        return
    }
    $hostName = [string]$lan.phoneLanHost
    if ([string]::IsNullOrWhiteSpace($hostName)) {
        Write-Warning "[wan-bw] phoneLanHost empty - skip WAN probe"
        return
    }
    if ($hostName.Trim() -match '^172\.20\.10\.\d{1,3}$') {
        # iPhone hotspot: the extension runs the test by pCloud direct link (no WebDAV), once LAN is up.
        Write-Host "[wan-bw] iPhone hotspot - the companion extension runs the WAN test by pCloud direct link"
        return
    }
    $port = 8765
    if ($null -ne $lan.lanPort -and [int]$lan.lanPort -gt 0) {
        $port = [int]$lan.lanPort
    }
    if (-not (Test-PhoneLanPageReachable -Quiet)) {
        Write-Warning "[wan-bw] Phone LAN not reachable - skip WAN probe"
        return
    }
    if (-not (Get-Command Get-LoopSegmentsPhoneWebDavAuthHeader -ErrorAction SilentlyContinue)) {
        Write-Warning "[wan-bw] Auth helper missing - skip WAN probe"
        return
    }

    $uri = "http://${hostName}:${port}/wan_throughput.json"
    $resultFile = Join-Path $env:TEMP 'loopsegments-wan-throughput.json'
    Write-Host "[wan-bw] POST $uri (random pCloud video ≥375 MB, ~30 s Range download on phone)..."
    try {
        $auth = Get-LoopSegmentsPhoneWebDavAuthHeader
        $resp = Invoke-DirectHttpPostJson -Uri $uri -Headers $auth -Body '{}' -TimeoutSec 120
        $json = $null
        if (-not [string]::IsNullOrWhiteSpace([string]$resp.Body)) {
            try { $json = ([string]$resp.Body) | ConvertFrom-Json } catch {}
        }
        if ($null -ne $json -and $json.running) {
            # A test started elsewhere (LAN page) is under way: take its result instead of failing.
            Write-Host "[wan-bw] A WAN speed test is already running on the phone - waiting for its result (up to 100 s)..."
            $waitUntil = (Get-Date).AddSeconds(100)
            while ($json.running -and (Get-Date) -lt $waitUntil) {
                Start-Sleep -Seconds 3
                try {
                    $poll = Invoke-DirectHttpGet -Uri $uri -TimeoutSec 10 -IncludeBody
                    if (-not [string]::IsNullOrWhiteSpace([string]$poll.Body)) {
                        $json = ([string]$poll.Body) | ConvertFrom-Json
                        $resp = $poll
                    }
                } catch {}
            }
        }
        if ($null -ne $json) {
            try {
                ([string]$resp.Body) | Set-Content -LiteralPath $resultFile -Encoding utf8
            } catch {}
        }
        if ($null -ne $json -and $json.ok -eq $true -and $null -ne $json.measuredMbps) {
            $mb = if ($null -ne $json.transferredBytes) {
                '{0:N1} MB' -f ([double]$json.transferredBytes / 1MB)
            } else { '' }
            $name = if ($json.displayName) { " ($($json.displayName))" } else { '' }
            Write-Host ("[wan-bw] WAN {0:N1} Mbps{1}{2}" -f [double]$json.measuredMbps, $(if ($mb) { " in $mb" } else { '' }), $name) -ForegroundColor Green
            return
        }
        $detail = if ($null -ne $json -and $json.error) {
            [string]$json.error
        } elseif ($null -ne $json -and $json.running) {
            'still running (timeout?)'
        } else {
            "HTTP $($resp.StatusCode)"
        }
        Write-Warning "[wan-bw] FAIL: $detail"
    } catch {
        Write-Warning "[wan-bw] Probe request failed: $($_.Exception.Message)"
    }
}

function Invoke-MeasureLanThroughputIfMounted {
    # Soft: prefer HTTP+mount when L: is up; otherwise HTTP-only. Failures only warn.
    if ($SkipLanThroughput) {
        Write-Host "[lan-bw] Skipping LAN throughput probe (-SkipLanThroughput)"
        return
    }
    if (-not (Get-LanConfigPhoneHost)) {
        Write-Host "[lan-bw] Phone not found on this PC's network - skipping the LAN speed test"
        return
    }

    $measurePs1 = Join-Path $WindowsDir "lan\Measure-LoopSegmentsLanThroughput.ps1"
    if (-not (Test-Path -LiteralPath $measurePs1)) {
        Write-Warning "[lan-bw] Missing $measurePs1 - skip throughput probe"
        return
    }

    $letter = Get-CompanionMountDriveLetter
    $driveRoot = "${letter}:\"
    $mountReady = [bool](Test-Path -LiteralPath $driveRoot -ErrorAction SilentlyContinue) -or
        ($null -ne (Get-PSDrive -Name $letter -PSProvider FileSystem -ErrorAction SilentlyContinue))

    $psArgs = [System.Collections.Generic.List[string]]::new()
    [void]$psArgs.Add("-NoProfile")
    [void]$psArgs.Add("-ExecutionPolicy")
    [void]$psArgs.Add("Bypass")
    [void]$psArgs.Add("-File")
    [void]$psArgs.Add($measurePs1)
    [void]$psArgs.Add("-DriveLetter")
    [void]$psArgs.Add([string]$letter)
    [void]$psArgs.Add("-WaitMountSec")
    if ($mountReady) {
        [void]$psArgs.Add("15")
        Write-Host "[lan-bw] Measuring PC <-> phone LAN throughput via HTTP + rclone mount (up to 64 MB)..."
    } else {
        [void]$psArgs.Add("0")
        [void]$psArgs.Add("-HttpOnly")
        Write-Warning "[lan-bw] Mount $driveRoot not ready - running HTTP-only throughput probe."
    }
    if ($SkipLowThroughputGatewayReboot -or $SkipGatewayReboot) {
        [void]$psArgs.Add("-SkipLowThroughputGatewayReboot")
    }
    [void]$psArgs.Add("-NoWaitEnter")
    # Shown on the Quest control page (quest\LoopSegmentsControlTiles.ps1), which can also re-run it.
    [void]$psArgs.Add("-ResultFile")
    [void]$psArgs.Add((Join-Path $env:TEMP 'loopsegments-lan-throughput.json'))

    Write-Host "[lan-bw] > pwsh $($psArgs -join ' ')"
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & (Get-LoopSegmentsPwshExe) @psArgs
        $code = 0
        if ($null -ne $LASTEXITCODE) { $code = [int]$LASTEXITCODE }
    } finally {
        $ErrorActionPreference = $prev
    }
    if ($code -ne 0) {
        Write-Warning "[lan-bw] Measure-LoopSegmentsLanThroughput.ps1 failed (exit $code) - continuing with Chromium."
    }
}

Invoke-PhoneNetworkSelect
Sync-LanConfigFromLoopSegments
$ExtensionLoadDir = Sync-ExtensionToLocalDisk
Start-RestLogSink
Invoke-GatewayWifiRebootIfNeeded

if ($NoLaunch) {
    Invoke-EnsureVirtualDesktop
    Invoke-EnsureClashMdnsRoute
    Invoke-LoopSegmentsUsbLaunch
    [void](Invoke-AttemptRcloneMount)
    [void](Invoke-AttemptRcloneDlnaServe)
    Invoke-WanSpeedProbeIfPhoneLan
    Invoke-MeasureLanThroughputIfMounted
    Write-Host "[run] Setup complete (-NoLaunch). Extension: $ExtensionDir"
    try { Stop-CompanionConsoleTranscript } catch {}
    exit 0
}

function Stop-ProfileChromium {
    param([string]$ProfileDir)

    Write-Host "[cleanup] Closing Chromium instances for this profile"
    $procs = @(Get-CimInstance Win32_Process -Filter "Name = 'chrome.exe'" -ErrorAction SilentlyContinue |
        Where-Object { Test-IsCompanionProfileChromium -CommandLine $_.CommandLine -ProfileDir $ProfileDir })

    foreach ($proc in $procs) {
        Write-Host "[cleanup] Stopping PID $($proc.ProcessId)"
        Stop-Process -Id $proc.ProcessId -Force -ErrorAction SilentlyContinue
    }

    if ($procs.Count -gt 0) {
        Start-Sleep -Seconds 1
    }
}

function Test-IsCompanionProfileChromium {
    param(
        [string] $CommandLine,
        [string] $ProfileDir
    )
    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return $false }
    # Chromium is started with forward-slash --user-data-dir=...; normalize before match.
    $cmd = $CommandLine.Replace('/', '\')
    if (-not [string]::IsNullOrWhiteSpace($ProfileDir)) {
        $prof = $ProfileDir.Replace('/', '\')
        if ($cmd.IndexOf($prof, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
            return $true
        }
    }
    return ($cmd -match '(?i)pcloud_web_companion[\\/]+chromium-profile')
}

function Get-CompanionProfileChromiumProcessIds {
    param([string] $ProfileDir)
    return @(
        Get-CimInstance Win32_Process -Filter "Name = 'chrome.exe'" -ErrorAction SilentlyContinue |
            Where-Object { Test-IsCompanionProfileChromium -CommandLine $_.CommandLine -ProfileDir $ProfileDir } |
            ForEach-Object { [int]$_.ProcessId }
    )
}

function Remove-ProfilePath {
    param([string]$Path)
    if (Test-Path -LiteralPath $Path) {
        Remove-Item -LiteralPath $Path -Force -Recurse -ErrorAction SilentlyContinue
    }
}

# Chromium unpacked extension id: SHA256(UTF-16LE of absolute path with
# uppercase drive letter), first 16 bytes as nibbles mapped a-p.
function ConvertTo-ChromiumUnpackedExtensionId {
    param([Parameter(Mandatory = $true)][string]$ExtensionDir)
    $path = [System.IO.Path]::GetFullPath($ExtensionDir)
    if ($path.Length -ge 2 -and $path[1] -eq ':') {
        $path = [char]::ToUpperInvariant($path[0]) + $path.Substring(1)
    }
    $path = $path.TrimEnd('\')
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $digest = $sha.ComputeHash([System.Text.Encoding]::Unicode.GetBytes($path))
    } finally {
        $sha.Dispose()
    }
    $chars = [char[]]::new(32)
    for ($i = 0; $i -lt 16; $i++) {
        $chars[2 * $i] = [char]([int][char]'a' + ($digest[$i] -shr 4))
        $chars[(2 * $i) + 1] = [char]([int][char]'a' + ($digest[$i] -band 0xF))
    }
    return [string]::new($chars)
}

# Pin the unpacked companion to the toolbar and bind Ctrl+E / Ctrl+L / Ctrl+Shift+L. Python json keeps
# Chrome's large integers intact (PowerShell ConvertTo-Json does not).
function Set-CompanionToolbarPinAndShortcut {
    param(
        [Parameter(Mandatory = $true)][string]$ProfileRoot,
        [Parameter(Mandatory = $true)][string]$ExtensionDir
    )
    if (-not (Test-Path -LiteralPath $PythonExe)) {
        Write-Warning "[ext] Python missing - skip toolbar pin / Ctrl+E / Ctrl+L / Ctrl+Shift+L prefs"
        return
    }
    $extId = ConvertTo-ChromiumUnpackedExtensionId -ExtensionDir $ExtensionDir
    $prefs = Join-Path $ProfileRoot 'Default\Preferences'
    $pyFile = Join-Path $env:TEMP 'loop-segments-chrome-prefs.py'
    $py = @'
import json, os, sys

prefs_path, ext_id = sys.argv[1], sys.argv[2]
bindings = sys.argv[3:]
commands = [
    ("open-pcloud-on-p", "windows:Ctrl+E"),
    ("write-hybrid-media-list", "windows:Ctrl+L"),
    ("clear-hybrid-media-list", "windows:Ctrl+Shift+L"),
]
if bindings:
    commands = [(bindings[i], bindings[i + 1]) for i in range(0, len(bindings), 2)]

if os.path.isfile(prefs_path):
    try:
        with open(prefs_path, "r", encoding="utf-8") as f:
            data = json.load(f)
    except Exception as exc:
        sys.stderr.write("preferences json: %s\n" % exc)
        sys.exit(1)
else:
    os.makedirs(os.path.dirname(prefs_path), exist_ok=True)
    data = {}

ext = data.get("extensions")
if not isinstance(ext, dict):
    ext = {}
    data["extensions"] = ext

pinned = ext.get("pinned_extensions")
if not isinstance(pinned, list):
    pinned = []
pinned = [x for x in pinned if isinstance(x, str) and x != ext_id]
pinned.insert(0, ext_id)
ext["pinned_extensions"] = pinned

cmds = ext.get("commands")
if not isinstance(cmds, dict):
    cmds = {}
    ext["commands"] = ext_cmds = cmds
else:
    ext_cmds = cmds

command_names = {name for name, _ in commands}
for key in list(ext_cmds):
    item = ext_cmds.get(key)
    if not isinstance(item, dict):
        continue
    if item.get("extension") == ext_id and item.get("command_name") in command_names:
        del ext_cmds[key]

for command_name, accel in commands:
    ext_cmds[accel] = {
        "command_name": command_name,
        "extension": ext_id,
        "global": False,
    }

tmp = prefs_path + ".tmp"
with open(tmp, "w", encoding="utf-8", newline="\n") as f:
    json.dump(data, f, ensure_ascii=False, separators=(",", ":"))
os.replace(tmp, prefs_path)
print(ext_id)
'@
    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($pyFile, $py, $utf8NoBom)
    try {
        $null = & $PythonExe $pyFile $prefs $extId
        if ($LASTEXITCODE -ne 0) {
            Write-Warning "[ext] Failed to write toolbar pin / Ctrl+E / Ctrl+L / Ctrl+Shift+L into Preferences"
            return
        }
        Write-Host "[ext] Pinned $extId to toolbar; shortcuts Ctrl+E (Explorer), Ctrl+L (hybrid media_files.txt), Ctrl+Shift+L (clear it)"
    } catch {
        Write-Warning "[ext] Toolbar pin / shortcut prefs: $($_.Exception.Message)"
    }
}

function Sync-ChromiumProfile {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet("Download", "Upload")]
        [string] $Direction
    )
    Sync-LoopSegmentsChromiumProfile -Direction $Direction `
        -LocalProfileDir $UserDataDir `
        -RepoProfileDir $RepoProfileDir `
        -RepoProfileZip $RepoProfileZip `
        -Skip:$SkipProfileSync
}

function Test-LocalProfileHasContent {
    param([string] $ProfileDir)
    if (-not (Test-Path -LiteralPath $ProfileDir)) { return $false }
    if (Test-Path -LiteralPath (Join-Path $ProfileDir "Default")) { return $true }
    $any = @(Get-ChildItem -LiteralPath $ProfileDir -Force -ErrorAction SilentlyContinue)
    return ($any.Count -gt 0)
}

function Clear-LocalProfileMinimal {
    param([string] $ProfileDir)

    if ($KeepLocalProfile) {
        Write-Host "[profile] Keeping local profile (-KeepLocalProfile)"
        return
    }
    if (-not (Test-Path -LiteralPath $ProfileDir)) {
        New-Item -ItemType Directory -Force -Path $ProfileDir | Out-Null
        return
    }

    Write-Host "[profile] Clearing local profile (canonical copy is on P: / repo)"
    Get-ChildItem -LiteralPath $ProfileDir -Force -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }
    New-Item -ItemType Directory -Force -Path $ProfileDir | Out-Null
    Write-Host "[profile] Local profile is empty: $ProfileDir"
}

$script:CompanionShutdownRequested = $false
$script:CompanionFinished = $false
$script:HomeFailedNeedEnter = $false
$script:CancelKeyPressHandler = $null
$script:ConsoleCtrlHandler = $null
$GracefulExitMarker = Join-Path $CompanionLocalRoot "companion-graceful-exit.marker"

# Native console close (X) does not raise CancelKeyPress. Track Chromium PIDs and kill
# them from SetConsoleCtrlHandler; watchdog (detached) syncs the profile afterward.
try {
    Add-Type -TypeDefinition @"
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;

public static class CompanionConsoleGuard {
    public static int[] ChromePids = new int[0];
    public static volatile bool CloseRequested = false;
    static HandlerRoutine _handler;

    public delegate bool HandlerRoutine(uint dwCtrlType);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool SetConsoleCtrlHandler(HandlerRoutine Handler, bool Add);

    public static void Register() {
        if (_handler != null) return;
        _handler = Handler;
        SetConsoleCtrlHandler(_handler, true);
    }

    public static void Unregister() {
        if (_handler == null) return;
        SetConsoleCtrlHandler(_handler, false);
        _handler = null;
    }

    public static void SetChromePids(int[] pids) {
        ChromePids = pids ?? new int[0];
    }

    public static void KillTrackedChrome() {
        var pids = ChromePids;
        if (pids == null) return;
        foreach (var id in pids) {
            try {
                using (var p = Process.GetProcessById(id)) {
                    p.Kill();
                }
            } catch { }
        }
    }

    static bool Handler(uint ctrlType) {
        // 0 CTRL_C, 1 CTRL_BREAK, 2 CTRL_CLOSE, 5 LOGOFF, 6 SHUTDOWN
        if (ctrlType == 0 || ctrlType == 1 || ctrlType == 2 || ctrlType == 5 || ctrlType == 6) {
            CloseRequested = true;
            KillTrackedChrome();
            // Return true for Close so we get a short window; process still ends after.
            return true;
        }
        return false;
    }
}
"@ -ErrorAction Stop
} catch {
    Write-Warning "[run] Console close guard unavailable: $($_.Exception.Message)"
}

function Stop-CompanionRestLogSink {
    Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe' OR Name = 'pwsh.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.CommandLine -like '*_rest_log_sink.ps1*' } |
        ForEach-Object {
            try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch {}
        }
}

function Invoke-BouncePhoneLanAp {
    # A pending Quest history delete needs the headset on this Wi-Fi: let its helper bounce later.
    if (Get-Command Request-QuestDeferredWifiBounce -ErrorAction SilentlyContinue) {
        if (Request-QuestDeferredWifiBounce -PhoneLanHost (Get-LanConfigPhoneHost)) { return }
    }
    $rebootPs1 = Join-Path $WindowsDir "lan\Invoke-LoopSegmentsGatewayWifiRebootIfNeeded.ps1"
    if (-not (Test-Path -LiteralPath $rebootPs1)) {
        Write-Warning "[wifi-www] Missing $rebootPs1 - cannot bounce phone LAN AP"
        return
    }

    $activeHost = Get-LanConfigPhoneHost
    $bounceArgs = @{
        BouncePhoneLanAp     = $true
        NoWaitEnter          = $true
        InProcessThrowExit   = $true
    }
    if (-not [string]::IsNullOrWhiteSpace($activeHost)) {
        $bounceArgs['PhoneLanHost'] = $activeHost
    }

    Write-Host "[wifi-www] Bouncing phone LAN AP (Wi-Fi->www probe failed)..."
    Write-Host "[wifi-www] Running AP bounce in-process (avoids InitializeDefaultDrives hang on dead mount)..."
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Stop"
    $global:LoopSegmentsGatewayExitCode = $null
    $code = 0
    try {
        & $rebootPs1 @bounceArgs
        if ($null -ne $global:LoopSegmentsGatewayExitCode) {
            $code = [int]$global:LoopSegmentsGatewayExitCode
        } else {
            $code = 0
        }
    } catch {
        if ($null -ne $global:LoopSegmentsGatewayExitCode) {
            $code = [int]$global:LoopSegmentsGatewayExitCode
        } else {
            $msg = [string]$_.Exception.Message
            if ($msg -notmatch 'GATEWAY_EXIT:(\d+)') {
                $msg = [string]$_
            }
            if ($msg -match 'GATEWAY_EXIT:(\d+)') {
                $code = [int]$Matches[1]
            } else {
                Write-Warning "[wifi-www] AP bounce error: $msg"
                $code = 1
            }
        }
    } finally {
        $ErrorActionPreference = $prev
        $global:LASTEXITCODE = 0
        $global:LoopSegmentsGatewayExitCode = $null
    }
    if ($code -eq 0) {
        Write-Host "[wifi-www] Phone LAN AP bounce finished" -ForegroundColor Green
    } else {
        Write-Warning "[wifi-www] Phone LAN AP bounce exited $code (continuing with Home)"
    }
}

function Get-PhoneExportBusyReason {
    param(
        [Parameter(Mandatory = $true)][string]$HostName,
        [int]$Port = 8765
    )
    $uri = "http://${HostName}:${Port}/status.json"
    try {
        $resp = Invoke-DirectHttpGet -Uri $uri -TimeoutSec 5 -IncludeBody
        if ($resp.StatusCode -lt 200 -or $resp.StatusCode -ge 300) { return $null }
        if ([string]::IsNullOrWhiteSpace([string]$resp.Body)) { return $null }
        $status = ([string]$resp.Body) | ConvertFrom-Json
    } catch {
        return $null
    }
    if ($null -eq $status) { return $null }

    # StrictMode-safe: status.json fields vary by app build / phase.
    $reasons = [System.Collections.Generic.List[string]]::new()
    $exportSource = $null
    $exportProp = $status.PSObject.Properties['exportSource']
    if ($null -ne $exportProp) { $exportSource = $exportProp.Value }

    $phase = ''
    if ($null -ne $exportSource) {
        $phaseProp = $exportSource.PSObject.Properties['phase']
        if ($null -ne $phaseProp) { $phase = [string]$phaseProp.Value }
    }
    if ($phase -eq 'running') {
        $name = ''
        if ($null -ne $exportSource) {
            $nameProp = $exportSource.PSObject.Properties['displayName']
            if ($null -ne $nameProp) { $name = [string]$nameProp.Value }
        }
        if (-not [string]::IsNullOrWhiteSpace($name)) {
            [void]$reasons.Add("export running ($name)")
        } else {
            [void]$reasons.Add('export running')
        }
    } else {
        $lanLiveProp = $status.PSObject.Properties['lanLive']
        if ($null -ne $lanLiveProp -and $null -ne $lanLiveProp.Value) {
            $lanLive = $lanLiveProp.Value
            if ($lanLive -eq $true -or "$lanLive" -eq 'True' -or "$lanLive" -eq '1') {
                [void]$reasons.Add('export active (lanLive)')
            }
        }
    }

    $pendingCount = 0
    $pendingProp = $status.PSObject.Properties['pendingExportQueue']
    if ($null -ne $pendingProp -and $null -ne $pendingProp.Value) {
        $countProp = $pendingProp.Value.PSObject.Properties['count']
        if ($null -ne $countProp -and $null -ne $countProp.Value) {
            try { $pendingCount = [int]$countProp.Value } catch { $pendingCount = 0 }
        }
    }
    if ($pendingCount -gt 0) {
        [void]$reasons.Add("pending queue ($pendingCount)")
    }

    if ($reasons.Count -eq 0) { return $null }
    return ($reasons -join '; ')
}

function Invoke-PhoneWifiWwwProbeBeforeHome {
    if ($SkipWifiWwwProbeOnQuit) {
        Write-Host "[wifi-www] Skipping Wi-Fi -> www probe (-SkipWifiWwwProbeOnQuit)"
        return
    }

    $lanConfigPath = Join-Path $ExtensionDir "lan_config.json"
    if (-not (Test-Path -LiteralPath $lanConfigPath)) {
        Write-Warning "[wifi-www] Missing lan_config.json - skip Wi-Fi -> www probe"
        return
    }

    try {
        $lan = Get-Content -LiteralPath $lanConfigPath -Raw | ConvertFrom-Json
    } catch {
        Write-Warning "[wifi-www] Could not read lan_config.json: $_"
        return
    }

    $hostName = [string]$lan.phoneLanHost
    if ([string]::IsNullOrWhiteSpace($hostName)) {
        Write-Warning "[wifi-www] phoneLanHost empty - skip Wi-Fi -> www probe"
        return
    }

    $port = 8765
    if ($null -ne $lan.lanPort -and [int]$lan.lanPort -gt 0) {
        $port = [int]$lan.lanPort
    }

    if (-not (Test-PhoneLanPageReachable -Quiet)) {
        Write-Warning "[wifi-www] Phone LAN not reachable - skip Wi-Fi -> www probe (probe needs :$port before Home)"
        return
    }

    if (-not (Get-Command Get-LoopSegmentsPhoneWebDavAuthHeader -ErrorAction SilentlyContinue)) {
        Write-Warning "[wifi-www] Auth helper missing - skip Wi-Fi -> www probe"
        return
    }

    $uri = "http://${hostName}:${port}/wifi_www_probe.json"
    Write-Host "[wifi-www] POST $uri (on-device Wi-Fi-only www check; cellular blocked)..."
    try {
        $auth = Get-LoopSegmentsPhoneWebDavAuthHeader
        $resp = Invoke-DirectHttpPostJson -Uri $uri -Headers $auth -Body '{}' -TimeoutSec 20
        $json = $null
        if (-not [string]::IsNullOrWhiteSpace([string]$resp.Body)) {
            try { $json = ([string]$resp.Body) | ConvertFrom-Json } catch {}
        }
        $ok = $false
        if ($null -ne $json -and $null -ne $json.ok) {
            $ok = [bool]$json.ok
        }
        if ($ok) {
            $ms = if ($null -ne $json.durationMs) { " ($($json.durationMs) ms)" } else { '' }
            $code = if ($null -ne $json.statusCode) { " HTTP $($json.statusCode)" } else { '' }
            Write-Host "[wifi-www] OK$ms$code" -ForegroundColor Green
            return
        }
        $detail = if ($null -ne $json -and $json.error) {
            [string]$json.error
        } elseif ($null -ne $json -and $null -ne $json.statusCode) {
            "HTTP $($json.statusCode)"
        } else {
            "HTTP $($resp.StatusCode)"
        }
        $busy = Get-PhoneExportBusyReason -HostName $hostName -Port $port
        if ($busy) {
            Write-Warning "[wifi-www] FAIL: $detail - skip AP bounce (export in progress: $busy)"
            return
        }
        Write-Warning "[wifi-www] FAIL: $detail - bouncing phone LAN AP before Home"
        Invoke-BouncePhoneLanAp
    } catch {
        $busy = Get-PhoneExportBusyReason -HostName $hostName -Port $port
        if ($busy) {
            Write-Warning "[wifi-www] Probe request failed: $($_.Exception.Message) - skip AP bounce (export in progress: $busy)"
            return
        }
        Write-Warning "[wifi-www] Probe request failed: $($_.Exception.Message) - bouncing phone LAN AP before Home"
        Invoke-BouncePhoneLanAp
    }
}

function Invoke-KeepAliveResetOnFinish {
    # Soft: POST /keep_alive.json so the phone gets a fresh 60 min Keep Alive window before Home / AP bounce.
    $lanConfigPath = Join-Path $ExtensionDir "lan_config.json"
    if (-not (Test-Path -LiteralPath $lanConfigPath)) {
        Write-Warning "[keep-alive] Missing lan_config.json - skip reset"
        return
    }
    try {
        $lan = Get-Content -LiteralPath $lanConfigPath -Raw | ConvertFrom-Json
    } catch {
        Write-Warning "[keep-alive] Could not read lan_config.json: $_"
        return
    }
    $hostName = [string]$lan.phoneLanHost
    if ([string]::IsNullOrWhiteSpace($hostName)) {
        Write-Warning "[keep-alive] phoneLanHost empty - skip reset"
        return
    }
    $port = 8765
    if ($null -ne $lan.lanPort -and [int]$lan.lanPort -gt 0) {
        $port = [int]$lan.lanPort
    }
    if (-not (Test-PhoneLanPageReachable -Quiet)) {
        Write-Warning "[keep-alive] Phone LAN not reachable - skip reset"
        return
    }
    if (-not (Get-Command Get-LoopSegmentsPhoneWebDavAuthHeader -ErrorAction SilentlyContinue)) {
        Write-Warning "[keep-alive] Auth helper missing - skip reset"
        return
    }

    $uri = "http://${hostName}:${port}/keep_alive.json"
    Write-Host "[keep-alive] POST $uri (reset session to 60 min before Home)..."
    try {
        $auth = Get-LoopSegmentsPhoneWebDavAuthHeader
        $resp = Invoke-DirectHttpPostJson -Uri $uri -Headers $auth -Body '{"action":"reset","reason":"companion_quit"}' -TimeoutSec 15
        $json = $null
        if (-not [string]::IsNullOrWhiteSpace([string]$resp.Body)) {
            try { $json = ([string]$resp.Body) | ConvertFrom-Json } catch {}
        }
        if ($null -ne $json -and $json.ok -eq $true) {
            if ($json.reset -eq $true) {
                $left = if ($null -ne $json.sessionRemainingSeconds) {
                    ' (~{0:N0}s remaining)' -f [double]$json.sessionRemainingSeconds
                } else { '' }
                Write-Host ("[keep-alive] Reset to 60 min session{0}" -f $left) -ForegroundColor Green
            } elseif ($json.exportSession -eq $true) {
                Write-Host '[keep-alive] Export running — Keep Alive left alone until export ends'
            } else {
                Write-Host '[keep-alive] OK (no timer reset needed)'
            }
            return
        }
        if ([int]$resp.StatusCode -eq 404 -or [int]$resp.StatusCode -eq 405) {
            Write-Warning '[keep-alive] Phone build missing /keep_alive.json (need app build 440+) - skip'
            return
        }
        $detail = if ($null -ne $json -and $json.error) { [string]$json.error } else { "HTTP $($resp.StatusCode)" }
        Write-Warning "[keep-alive] Reset failed: $detail"
    } catch {
        Write-Warning "[keep-alive] Reset request failed: $($_.Exception.Message)"
    }
}

function Invoke-PauseRunningExportOnFinish {
    # First finish step: pause a running phone export (same as tapping Pause) while :8765 is still up.
    if ($KeepExportRunningOnQuit) {
        Write-Host "[export-pause] Leaving any running export going (-KeepExportRunningOnQuit)"
        return
    }
    if (-not (Get-Command Suspend-LoopSegmentsPhoneExport -ErrorAction SilentlyContinue)) {
        Write-Warning "[export-pause] Helper missing (windows\lib\LoopSegments-Windows.ps1) - skip"
        return
    }
    # Host from lan_config.json (may be the USB-read address); the port defaults to the settings' lanPort.
    try { [void](Suspend-LoopSegmentsPhoneExport -HostName (Get-LanConfigPhoneHost)) } catch {
        Write-Warning "[export-pause] $($_.Exception.Message)"
    }
}

# RGB webcam off (Windows Hello IR face unlock in low light) and no sleep on lid close / idle for the
# session: holds in the shared windows_tools repo (this companion's PID), which a 3d_playlist_local /
# global_rand_3d_playlist workflow may hold too. Released at finish; after a crash or console X by the
# watchdog. -Hold at start, else release. Never throws.
. (Join-Path (Split-Path -Parent $PSScriptRoot) "lib\WindowsToolsPath.ps1")

function Invoke-CompanionPcHolds {
    param([switch] $Hold)
    # Windows can join the iPhone hotspot by itself while the companion reaches the phone over a router.
    # Then no hotspot hold: each change of it drops this PC's Bluetooth for a moment. Release always runs.
    $skipHotspot = ''
    if ($Hold) {
        $phoneHost = Get-LanConfigPhoneHost
        if (-not $phoneHost) { $skipHotspot = 'no phone address' }
        elseif ($phoneHost -notlike '172.20.*') { $skipHotspot = "phone is at $phoneHost, not on its hotspot" }
    }
    Invoke-WindowsToolsSessionHolds -Hold:$Hold -HolderPid $PID -SkipHotspot $skipHotspot `
        -SkipRgbWebcam $(if ($KeepRgbWebcam) { '-KeepRgbWebcam' }) -SkipPcAwake $(if ($AllowPcSleep) { '-AllowPcSleep' })
}

# The Wi-Fi reset after a failed Open on Quest and the hotspot hold both reach the phone by Bluetooth: say so
# at the start when it is not paired with this PC. Never throws.
function Test-CompanionPhoneBluetooth {
    try {
        $cfg = Get-LoopSegmentsWindowsSettings
        if ($cfg.questPhoneWifiReset -eq $false -and [string](Get-LanConfigPhoneHost) -notlike '172.20.*') { return }
        # The hotspot hold (windows_tools) looks for the same phone.
        if ($cfg.phoneBluetoothName -and -not $env:WINDOWS_TOOLS_PHONE_NAME) { $env:WINDOWS_TOOLS_PHONE_NAME = [string]$cfg.phoneBluetoothName }
        . (Join-Path (Split-Path -Parent $PSScriptRoot) 'quest\PhoneWifiReset.ps1')
        if (-not (Get-Command Confirm-PhoneBluetooth -ErrorAction SilentlyContinue)) {
            Write-Host '[run] iPhone Bluetooth: not checked, windows_tools not found (no automatic phone Wi-Fi reset or hotspot hold).' -ForegroundColor Yellow
            return
        }
        $r = Confirm-PhoneBluetooth -PhoneName (Get-PhoneBluetoothNameSetting -Config $cfg) -PairedOnly
        if ($r.Ok) { Write-Host "[run] iPhone Bluetooth: $($r.Message)" -ForegroundColor Green }
        else {
            Write-Warning "[run] iPhone Bluetooth: $($r.Message)"
            Write-Host "[run] Without it: no automatic phone Wi-Fi reset, and the hotspot hold waits for iCloud." -ForegroundColor Yellow
        }
    } catch { Write-Warning "[run] iPhone Bluetooth check: $($_.Exception.Message)" }
}

# First finish step: end this companion's hotspot hold, so it is on the phone (by Bluetooth, else iCloud)
# before the cable comes out (the unplug automation then turns Hotspot off).
# The other holds are released at the end. Never throws.
function Release-CompanionHotspotHold {
    try {
        $holdPs1 = Get-WindowsToolsScript -Name 'Set-HotspotHold.ps1'
        if (-not $holdPs1) { return }
        $r = & $holdPs1 -Release -HolderPid $PID -PassThru -Quiet | Select-Object -Last 1
        if ($r) { Write-Host "[run] iPhone hotspot: $($r.Message)" }
    } catch { Write-Warning "[run] iPhone hotspot hold: $($_.Exception.Message)" }
}

function Invoke-GoIphoneHome {
    # Finish-time Home; shared implementation also used after brief startup USB foreground.
    Invoke-BackgroundLoopSegmentsViaUsb -Label 'home' -FailNeedsEnter
}

function Invoke-CompanionGracefulFinish {
    param([string] $Reason = "session end")

    if ($script:CompanionFinished) { return }
    $script:CompanionFinished = $true

    Write-Host ""
    Write-Host "[run] Finishing companion ($Reason): pause running phone export, Quest cleanup in the background (LAN tabs, history, SKYBOX WebDAV server, proximity sensor), close Chromium, stop rclone mount+DLNA, sync profile, clear local, Keep Alive reset, Wi-Fi->www probe, Home on phone..." -ForegroundColor Cyan

    Release-CompanionHotspotHold
    try {
        # Pause a running export before anything can drop the phone LAN (router reboot, AP bounce, Home).
        Invoke-PauseRunningExportOnFinish
        # Quest cleanup (LAN tabs, history, proximity sensor) runs in the background while Chromium
        # closes and the profile syncs; it needs the Wi-Fi, so it is waited for before the probe below.
        if (Get-Command Start-QuestCleanupOnExit -ErrorAction SilentlyContinue) {
            try { Start-QuestCleanupOnExit -LanUrl (Get-QuestCompanionLanUrl -ExtensionDir $ExtensionDir) } catch {}
        }
        Stop-ProfileChromium -ProfileDir $UserDataDir
        Start-Sleep -Milliseconds 500
        if (Test-LocalProfileHasContent -ProfileDir $UserDataDir) {
            Sync-ChromiumProfile -Direction Upload
            Write-Host "[run] Profile synced to $RepoProfileZip"
        } else {
            Write-Host "[run] Local profile empty - skip upload"
        }
        Clear-LocalProfileMinimal -ProfileDir $UserDataDir
        Stop-CompanionRestLogSink
        # Drop L: before AP bounce / Home — dead WinFsp letter hangs new pwsh (InitializeDefaultDrives).
        # Bounce + Home run in-process for the same reason.
        try { Stop-CompanionPhoneRcloneMountForFinish } catch {
            Write-Warning "[rclone] Pre-finish mount stop: $($_.Exception.Message)"
        }
        # The Wi-Fi probe can restart the router (drops the Quest's adb): finish the Quest cleanup first.
        if (Get-Command Wait-QuestCleanupOnExit -ErrorAction SilentlyContinue) { try { Wait-QuestCleanupOnExit } catch {} }
        # Fresh 60 min Keep Alive before Home / AP bounce (needs :8765 still up).
        Invoke-KeepAliveResetOnFinish
        # Probe while Loop Segments is still foreground (Home/background can kill :8765 if Keep Alive is off).
        Invoke-PhoneWifiWwwProbeBeforeHome
        if (-not $SkipGoHome) { Update-PhoneHotspotHold }
        Invoke-GoIphoneHome
        Write-Host "[run] Companion finish complete." -ForegroundColor Green
        if ($script:HomeFailedNeedEnter) {
            # Home is not a fatal companion stop (still exit 0), and the launcher
            # passes -NoWaitEnterOnFatal - so Wait-EnterOnFatal would skip.
            Write-Host ""
            Write-Host "Press Enter to close..." -ForegroundColor Yellow
            try {
                [void][Console]::ReadLine()
            } catch {
                Read-Host | Out-Null
            }
        }
    } catch {
        Write-Warning "[run] Finish had errors: $($_.Exception.Message)"
    } finally {
        # If finish failed before the probe, still let the Quest cleanup finish (no-op if already waited).
        if (Get-Command Wait-QuestCleanupOnExit -ErrorAction SilentlyContinue) { try { Wait-QuestCleanupOnExit } catch {} }
        # Here (not in the try) so a failed finish still releases the RGB webcam and PC awake holds.
        Invoke-CompanionPcHolds
        try { Stop-CompanionConsoleTranscript } catch {}
        # Marker only after finish attempt so a killed-mid-sync console X still lets the watchdog upload.
        try {
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $GracefulExitMarker) | Out-Null
            Set-Content -LiteralPath $GracefulExitMarker -Value (Get-Date -Format o) -Encoding ascii
        } catch {}
    }
}

function Register-CompanionCancelHandler {
    # Windows PowerShell 5.1 [Console] often has no CancelKeyPress; native SetConsoleCtrlHandler covers Ctrl+C / X.
    try {
        $consoleType = [Console]
        $hasCancel = $consoleType.GetEvent('CancelKeyPress')
        if ($null -ne $hasCancel) {
            $script:CancelKeyPressHandler = [ConsoleCancelEventHandler] {
                param($sender, $eventArgs)
                $eventArgs.Cancel = $true
                $script:CompanionShutdownRequested = $true
                Write-Host ""
                Write-Host "[run] Ctrl+C received - will close Chromium, stop rclone mount+DLNA, and sync profile..." -ForegroundColor Yellow
                try { [CompanionConsoleGuard]::KillTrackedChrome() } catch {}
            }
            [Console]::CancelKeyPress += $script:CancelKeyPressHandler
        }
    } catch {
        # Ignore - CompanionConsoleGuard handles console signals.
    }
    try {
        [CompanionConsoleGuard]::Register()
    } catch {
        Write-Warning "[run] Could not register console close handler: $($_.Exception.Message)"
    }
}

function Unregister-CompanionCancelHandler {
    if ($null -ne $script:CancelKeyPressHandler) {
        try { [Console]::CancelKeyPress -= $script:CancelKeyPressHandler } catch {}
        $script:CancelKeyPressHandler = $null
    }
    try { [CompanionConsoleGuard]::Unregister() } catch {}
}

function Start-CompanionExitWatchdog {
    $watchdog = Join-Path $ScriptDir "_profile_exit_watchdog.ps1"
    if (-not (Test-Path -LiteralPath $watchdog)) {
        Write-Warning "[run] Missing $watchdog - console X may skip profile sync"
        return
    }
    Remove-Item -LiteralPath $GracefulExitMarker -Force -ErrorAction SilentlyContinue

    $watchArgs = [System.Collections.Generic.List[string]]::new()
    foreach ($a in @(
            "-ExecutionPolicy", "Bypass",
            "-File", $watchdog,
            "-ParentPid", "$PID",
            "-ProfileDir", $UserDataDir,
            "-RepoProfileDir", $RepoProfileDir,
            "-GracefulMarkerPath", $GracefulExitMarker
        )) { [void]$watchArgs.Add($a) }
    if ($SkipProfileSync) { [void]$watchArgs.Add("-SkipProfileSync") }
    if ($KeepLocalProfile) { [void]$watchArgs.Add("-KeepLocalProfile") }
    if ($SkipGoHome) { [void]$watchArgs.Add("-SkipGoHome") }
    if ($KeepExportRunningOnQuit) { [void]$watchArgs.Add("-KeepExportRunningOnQuit") }

    try {
        $started = Start-HiddenPowerShell -BreakAwayFromConsoleJob -ArgumentList $watchArgs.ToArray()
        Write-Host "[run] Exit watchdog armed (PID $($started.Id); survives console X, no blue flash)"
    } catch {
        Write-Warning "[run] Detached watchdog failed ($($_.Exception.Message)); falling back to hidden Start-Process"
        [void](Start-HiddenPowerShell -ArgumentList $watchArgs.ToArray())
        Write-Host "[run] Exit watchdog armed (hidden Start-Process fallback)"
    }
}

function Wait-ProfileChromiumExit {
    param([string]$ProfileDir)

    Write-Host "[run] Waiting for Chromium to exit (will upload profile to repo, then clear local)..."
    Write-Host "      Close the browser, or quit this window with Ctrl+C / X (graceful finish)."
    $nextSinkCheck = [datetime]::UtcNow
    while ($true) {
        $pids = @(Get-CompanionProfileChromiumProcessIds -ProfileDir $ProfileDir)
        try { [CompanionConsoleGuard]::SetChromePids([int[]]$pids) } catch {}

        if ($script:CompanionShutdownRequested) {
            Write-Host "[run] Shutdown requested - stopping Chromium..."
            Stop-ProfileChromium -ProfileDir $ProfileDir
            return
        }
        try {
            if ([CompanionConsoleGuard]::CloseRequested) {
                Write-Host "[run] Console close - stopping Chromium..."
                $script:CompanionShutdownRequested = $true
                Stop-ProfileChromium -ProfileDir $ProfileDir
                return
            }
        } catch {}

        if ($pids.Count -eq 0) {
            Write-Host "[run] Chromium exited"
            return
        }
        if ([datetime]::UtcNow -ge $nextSinkCheck) {
            try { Ensure-RestLogSink } catch {}
            $nextSinkCheck = [datetime]::UtcNow.AddSeconds(8)
        }
        Start-Sleep -Seconds 1
    }
}

function Clear-ProfileTabsAndDownloadHistory {
    param([string]$ProfileRoot)

    Write-Host "[cleanup] Clearing tabs/session and download history (cookies retained)"

    $profileDirs = [System.Collections.Generic.List[string]]::new()
    $defaultProfile = Join-Path $ProfileRoot "Default"
    if (Test-Path -LiteralPath $defaultProfile) {
        $profileDirs.Add($defaultProfile)
    }
    Get-ChildItem -LiteralPath $ProfileRoot -Directory -Filter "Profile *" -ErrorAction SilentlyContinue |
        ForEach-Object { $profileDirs.Add($_.FullName) }

    $relativePaths = @(
        # Open tabs / session restore
        "Current Session"
        "Current Tabs"
        "Last Session"
        "Last Tabs"
        "Sessions"
        # Download history (leave Cookies / Network\Cookies alone)
        "History"
        "History-journal"
        "Archived History"
        "Archived History-journal"
        "DownloadMetadata"
        "Download Service"
    )

    foreach ($profileDir in $profileDirs) {
        foreach ($rel in $relativePaths) {
            Remove-ProfilePath (Join-Path $profileDir $rel)
        }
    }

    foreach ($name in @(
            "SingletonLock"
            "SingletonCookie"
            "SingletonSocket"
            "lockfile"
            "DevToolsActivePort"
        )) {
        Remove-ProfilePath (Join-Path $ProfileRoot $name)
    }
}

New-Item -ItemType Directory -Force -Path $UserDataDir | Out-Null
Stop-ProfileChromium -ProfileDir $UserDataDir
# If a prior -DetachChromium left a full local profile, upload it first.
# Never upload an empty local over P: (would wipe the canonical copy).
if (Test-LocalProfileHasContent -ProfileDir $UserDataDir) {
    Sync-ChromiumProfile -Direction Upload
} else {
    Write-Host "[profile] Local empty - skip upload before download"
}
Sync-ChromiumProfile -Direction Download
Clear-ProfileTabsAndDownloadHistory -ProfileRoot $UserDataDir

# Drop cached extension service workers so background.js updates always apply.
foreach ($rel in @(
        "Default\Service Worker"
        "Default\Extension State"
        "Default\Extension Scripts"
        "Default\Extension Rules"
    )) {
    Remove-ProfilePath (Join-Path $UserDataDir $rel)
}

Set-CompanionToolbarPinAndShortcut -ProfileRoot $UserDataDir -ExtensionDir $ExtensionLoadDir

# Start-Process ArgumentList treats backslash escapes (\a, \n, ...). Path
# P:\all_scripts\... became "--load-extension=P" and the extension never loaded.
function ConvertTo-ChromeSwitchPath([string]$Path) {
    return ([System.IO.Path]::GetFullPath($Path) -replace '\\', '/')
}

$ChromeUserData = ConvertTo-ChromeSwitchPath $UserDataDir
$ChromeExtension = ConvertTo-ChromeSwitchPath $ExtensionLoadDir

# Load the unpacked MV3 extension. DisableLoadExtensionCommandLineSwitch keeps
# --load-extension working on newer Chromium builds.
# Clash/system proxy: re-apply detected proxy WITH a LAN/loopback bypass so phone
# :8765 and 127.0.0.1 REST sink stay DIRECT (extension fetch has no per-request bypass).
$phoneLanHost = Get-LanConfigPhoneHost
$proxyBypass = Get-CompanionProxyBypassList -PhoneHost $phoneLanHost
$proxyServer = ConvertTo-ChromeProxyServerArg -ProxyServer (Get-SystemHttpProxyServer)

$chromeArgList = [System.Collections.Generic.List[string]]::new()
[void]$chromeArgList.Add("--user-data-dir=`"$ChromeUserData`"")
[void]$chromeArgList.Add("--disable-extensions-except=`"$ChromeExtension`"")
[void]$chromeArgList.Add("--load-extension=`"$ChromeExtension`"")
# LaunchOnStartup: no "Begin browsing instantly: Chromium can now launch when Windows starts" infobar
# (--disable-infobars does not cover it). One --disable-features only: Chromium uses the last one.
[void]$chromeArgList.Add("--disable-features=DisableLoadExtensionCommandLineSwitch,BlockInsecurePrivateNetworkRequests,LaunchOnStartup")
if (-not $NoDarkMode) {
    # UI chrome only. Do not enable WebContentsForceDark - it auto-inverts page CSS and
    # commonly makes video seekbars / control bars invisible during playback.
    [void]$chromeArgList.Add("--force-dark-mode")
    Write-Host "[run] Dark mode: Chromium UI only (omit with -NoDarkMode; pages keep site theme)"
}
# Playwright's Chromium is a Chrome for Testing build: without this every window shows the
# "Chrome for Testing ... is only for automated testing" bar (--test-type does not hide it).
[void]$chromeArgList.Add("--disable-infobars")
[void]$chromeArgList.Add("--disable-restore-session-state")
[void]$chromeArgList.Add("--no-first-run")
[void]$chromeArgList.Add("--no-default-browser-check")
[void]$chromeArgList.Add("--proxy-bypass-list=`"$proxyBypass`"")
if ($proxyServer) {
    [void]$chromeArgList.Add("--proxy-server=`"$proxyServer`"")
    Write-Host "[run] Proxy $proxyServer (LAN/loopback bypassed for Clash)"
} else {
    Write-Host "[run] No HTTP proxy detected; Chromium uses direct connections + bypass list"
}
Write-Host "[run] Proxy bypass: $proxyBypass"
# First URL stays focused; second is a background tab (Chromium activates the first).
[void]$chromeArgList.Add("`"$StartUrl`"")
$lanStartUrl = $null
if (-not $SkipOpenLanTabOnStart) {
    $lanHostForTab = Get-LanConfigPhoneHost
    if (-not [string]::IsNullOrWhiteSpace($lanHostForTab)) {
        $lanPortForTab = 8765
        $lanCfgPath = Join-Path $ExtensionDir "lan_config.json"
        if (Test-Path -LiteralPath $lanCfgPath) {
            try {
                $lanCfgObj = Get-Content -LiteralPath $lanCfgPath -Raw | ConvertFrom-Json
                if ($null -ne $lanCfgObj.lanPort -and [int]$lanCfgObj.lanPort -gt 0) {
                    $lanPortForTab = [int]$lanCfgObj.lanPort
                }
            } catch {}
        }
        $lanStartUrl = "http://${lanHostForTab}:${lanPortForTab}/"
        [void]$chromeArgList.Add("`"$lanStartUrl`"")
    }
}
$ChromeArgString = $chromeArgList -join " "

Write-Host "[run] Launching Chromium with extension loaded from:"
Write-Host "      $ChromeExtension"
Write-Host "[run] Profile (local): $ChromeUserData"
Write-Host "[run] Profile (repo zip): $RepoProfileZip"
Write-Host "[run] URL (focus): $StartUrl"
if ($lanStartUrl) {
    Write-Host "[run] LAN tab (background, 2nd): $lanStartUrl"
} elseif ($SkipOpenLanTabOnStart) {
    Write-Host "[run] Skipping LAN tab on start (-SkipOpenLanTabOnStart)"
} else {
    Write-Host "[run] No phoneLanHost in lan_config.json - LAN tab not opened at launch"
}
Write-Host "[run] REST disk log: $(Join-Path $ScriptDir 'rest.log')"
if ($script:CompanionTranscriptPath) {
    Write-Host "[run] Console transcript: $($script:CompanionTranscriptPath)"
}
Write-Host "[run] In-browser logs: click the extension icon"
Write-Host "[run] Args: $ChromeArgString"

$startInfo = [System.Diagnostics.ProcessStartInfo]::new()
$startInfo.FileName = $ChromiumExe
$startInfo.Arguments = $ChromeArgString
$startInfo.UseShellExecute = $true
[void][System.Diagnostics.Process]::Start($startInfo)

Start-Sleep -Milliseconds 800
$verify = Get-CimInstance Win32_Process -Filter "Name = 'chrome.exe'" -ErrorAction SilentlyContinue |
    Where-Object {
        $_.CommandLine -and
        $_.CommandLine.IndexOf("chromium-profile", [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -and
        $_.CommandLine -like '*--load-extension=*' -and
        $_.CommandLine -notlike '*--type=*'
    } |
    Select-Object -First 1

if ($null -eq $verify) {
    Write-Warning "[run] Could not verify Chromium browser process"
} elseif ($verify.CommandLine -match '--load-extension=(?:"([^"]+)"|(\S+))') {
    $loaded = if ($Matches[1]) { $Matches[1] } else { $Matches[2] }
    Write-Host "[run] Verified --load-extension=$loaded"
    if ($loaded -notlike '*pcloud_web_companion*') {
        Write-Warning "[run] Extension path looks wrong; plugin will not run"
    }
} else {
    Write-Warning "[run] Browser started but --load-extension missing from command line"
}

Write-Host "[run] Chromium started (fresh tabs + download history; cookies kept)."
Write-Host "[run] pCloud downloads -> clipboard + Loop Segments export (pCloud inbox)"
Write-Host "[run] Remaining setup (Virtual Desktop / USB / phone LAN recover / rclone) continues in this window."
Write-Host "[run] If the app LAN page is down, exports wait in the pCloud inbox until you next open the phone app (desktop notification)."

$script:CompanionBrowserStarted = $true
if (-not $DetachChromium) {
    Register-CompanionCancelHandler
    Start-CompanionExitWatchdog
    if (Get-Command Start-QuestKeepAwakeInBackground -ErrorAction SilentlyContinue) {
        Start-QuestKeepAwakeInBackground -CompanionPid $PID -ExtensionDir $ExtensionDir
    }
    if (Get-Command Start-QuestXrLockInBackground -ErrorAction SilentlyContinue) {
        Start-QuestXrLockInBackground -CompanionPid $PID
    }
    if (Get-Command Start-QuestControlPageInBackground -ErrorAction SilentlyContinue) {
        Start-QuestControlPageInBackground -ExtensionDir $ExtensionDir -CompanionPid $PID
    }
}

# Before the holds: the hotspot hold goes to the phone by Bluetooth.
if (-not $script:CompanionShutdownRequested) { Test-CompanionPhoneBluetooth }
if (-not $script:CompanionShutdownRequested) { Invoke-CompanionPcHolds -Hold }
if (-not $script:CompanionShutdownRequested) {
    try {
        Invoke-EnsureVirtualDesktop
    } catch {
        Write-Warning "[vd] $($_.Exception.Message)"
    }
}
if (-not $script:CompanionShutdownRequested) {
    try {
        Invoke-EnsureClashMdnsRoute
    } catch {
        Write-Warning "[clash] $($_.Exception.Message)"
    }
}
if (-not $script:CompanionShutdownRequested) {
    try {
        Invoke-LoopSegmentsUsbLaunch
    } catch {
        Write-Warning "[usb] $($_.Exception.Message)"
    }
}
if (-not $script:CompanionShutdownRequested) {
    try {
        [void](Invoke-AttemptRcloneMount)
    } catch {
        Write-Warning "[rclone] $($_.Exception.Message)"
    }
}
if (-not $script:CompanionShutdownRequested) {
    try {
        [void](Invoke-AttemptRcloneDlnaServe)
    } catch {
        Write-Warning "[rclone-dlna] $($_.Exception.Message)"
    }
}
if (-not $script:CompanionShutdownRequested) {
    try {
        Invoke-WanSpeedProbeIfPhoneLan
    } catch {
        Write-Warning "[wan-bw] $($_.Exception.Message)"
    }
}
if (-not $script:CompanionShutdownRequested) {
    try {
        Invoke-MeasureLanThroughputIfMounted
    } catch {
        Write-Warning "[lan-bw] $($_.Exception.Message)"
    }
}

if ($DetachChromium) {
    Write-Host "[run] Detached (-DetachChromium). Full local profile kept until next run uploads, then clears."
    try { Stop-CompanionConsoleTranscript } catch {}
    exit 0
} else {
    try {
        Wait-ProfileChromiumExit -ProfileDir $UserDataDir
    } catch {
        Write-Warning "[run] Wait interrupted: $_"
        $script:CompanionShutdownRequested = $true
    } finally {
        Unregister-CompanionCancelHandler
        $reason = if ($script:CompanionShutdownRequested) { "Ctrl+C / shutdown" } else { "Chromium closed" }
        Invoke-CompanionGracefulFinish -Reason $reason
    }
    exit 0
}
