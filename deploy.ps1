#Requires -Version 5.1
<#
.SYNOPSIS
  Build (or fetch) LoopSegments.ipa via GitHub Actions and copy it to iCloud Drive Downloads.

.DESCRIPTION
  Neighbors (bike_train_transit, quick_open_apps, …) use deploy.ps1 for Pythonista zips.
  This repo ships a native IPA: trigger ios-build, download the artifact, copy to iCloud.

  Deploy workflow:
    1. Run:  .\deploy.ps1   (build/fetch + iCloud paste via copy-to-icloud.ps1)
    2. Wait for iCloud sync on the iPhone (no cloud badge on the IPA)
    3. Force-quit Loop Segments (App Switcher → swipe away); installs over it often hang while it runs
    4. SideStore or AltStore → My Apps → + → LoopSegments.ipa (or Files → Share)
    iPhone on USB with build 428+: steps 2-4 shrink to one tap on SideStore's Install dialog
    (see -SkipUsbInstall).

  No arm64 Mac at GitHub within 30 seconds: an Intel Mac builds it as well; the first to succeed is
  used and the other cancelled.

  Re-paste only (stamped IPA name, no build): .\copy-to-icloud.ps1

.PARAMETER UseLatest
  Skip triggering a new workflow; download the newest successful workflow_dispatch IPA.

.PARAMETER RunId
  Download a specific Actions run ID (skips trigger).

.PARAMETER SkipICloud
  Only refresh ios\build artifacts\ipa\LoopSegments.ipa (no iCloud copy).

.PARAMETER EnsureAltStorePrep
  Opt-in: start AltServer / Clash multicast prep (env_setup) after copy. Default skips
  (SideStore). Phone-subnet check stays on USB plug-in, not this script.

.PARAMETER SkipAltStorePrep
  Deprecated alias for the default (skip AltServer prep).

.PARAMETER SkipPhonePrep
  After triggering the build, with the iPhone on USB, the script normally connects LocalDevVPN if it
  is not (launches it over USB; its "Auto-connect on launch" setting must be on), then goes back to
  the Home Screen (windows\usb\Prepare-PhoneForSideStoreViaUsb.ps1 -NoQuit). Loop Segments stays
  open: the USB install relaunches it fresh for the handover. Only for the USB install: with
  -SkipUsbInstall (manual iCloud install, at your pace) the phone is left alone. No router is touched.
  This skips that. -SkipPhoneWwwCheck is the old name.

.PARAMETER SkipUsbInstall
  After the download, with the iPhone on USB, the script normally moves the phone (phone LAN AP
  bounce) and this PC off the phone LAN (SideStore signs over Wi-Fi www, which that LAN lacks),
  serves the IPA there and launches Loop
  Segments (build 428+) with a sidestore://install link, so SideStore shows Install and you tap once
  (windows\usb\Install-LoopSegmentsIpaViaUsb.ps1). Once the phone reports the new build, LocalDevVPN
  is switched back off if this deploy switched it on, and
  windows\lan\Invoke-LoopSegmentsCompanionWifiReorientAfterIpa.ps1 moves the phone and PC back onto
  the phone LAN. This skips that; install from iCloud Downloads.

.PARAMETER NoPhoneRestart
  The USB install normally retries a failed try once and, if that fails too, restarts the phone over
  USB (you unlock it; LocalDevVPN reconnects) for one last try - a restart is the best fix for
  SideStore errors other than an offline LocalDevVPN. Never while an export runs. This turns the
  restart off (the failed install then just says to restart the phone yourself).

.PARAMETER ForceUsbInstall
  Reinstall over USB even when the phone already has the IPA's build (the install confirms it by the
  app's new install path). reinstall-latest.ps1 always passes this. An IPA older than the phone's
  build is never installed, with or without it.

.PARAMETER NoWaitEnter
  Do not wait for Enter (child callers). Direct run waits, including on errors.

.EXAMPLE
  pwsh -ExecutionPolicy Bypass -File .\deploy.ps1

.EXAMPLE
  .\deploy.ps1 -UseLatest

.EXAMPLE
  .\deploy.ps1 -EnsureAltStorePrep
#>
param(
    [switch] $UseLatest,
    [string] $RunId = '',
    [switch] $SkipICloud,
    [switch] $EnsureAltStorePrep,
    [switch] $SkipAltStorePrep,
    [Alias('SkipPhoneWwwCheck')]
    [switch] $SkipPhonePrep,
    [switch] $SkipUsbInstall,
    [switch] $NoPhoneRestart,
    [switch] $ForceUsbInstall,
    [switch] $NoWaitEnter
)

# Opened under Windows PowerShell 5.1: re-launch with pwsh.
. (Join-Path $PSScriptRoot 'windows\lib\Get-LoopSegmentsPwsh.ps1')
Ensure-LoopSegmentsPwshHost -ScriptPath $PSCommandPath -BoundParameters $PSBoundParameters -Optional

$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
# pCloud / no-ownership volume: `gh` shells out to git and fails without this.
# Session env only — do not write git config.
if ([string]::IsNullOrWhiteSpace($env:GIT_CONFIG_COUNT)) {
    $env:GIT_CONFIG_COUNT = '1'
    $env:GIT_CONFIG_KEY_0 = 'safe.directory'
    $env:GIT_CONFIG_VALUE_0 = ($ProjectRoot -replace '\\', '/')
}
$IpaDir = Join-Path $ProjectRoot 'ios\build artifacts\ipa'
$IpaName = 'LoopSegments.ipa'
$LocalIpa = Join-Path $IpaDir $IpaName

function Wait-EnterToClose {
    if ($NoWaitEnter) { return }
    Write-Host ""
    Write-Host 'Press Enter to close...' -ForegroundColor Yellow
    try {
        [void][Console]::ReadLine()
    } catch {
        Read-Host | Out-Null
    }
}

function Exit-WithEnter {
    param([int] $ExitCode = 0)
    Wait-EnterToClose
    exit $ExitCode
}

trap {
    Write-Host ""
    Write-Host $_.Exception.Message -ForegroundColor Red
    if ($NoWaitEnter) { throw $_ }
    Wait-EnterToClose
    exit 1
}

function Write-Step([string] $Message) {
    Write-Host "==> $Message"
}

# /xr engine (xr-components.js, aframe.min.js, aframe-LICENSE.txt) in ios\LoopSegments\Resources is a
# generated copy of quest_tools\xr (quest_tools\xr\Sync-QuestXrEngine.ps1). The cloud build uses the
# pushed repo, so stop before triggering it when that copy is stale or not committed. No quest_tools
# checkout on this PC: warn and go on.
function Assert-XrEngineInSync {
    . (Join-Path $ProjectRoot 'windows\quest\QuestToolsPath.ps1')
    if (-not $script:QuestToolsRepo) {
        Write-Warning 'quest_tools not found (QUEST_TOOLS_REPO) - /xr engine copy not checked.'
        return
    }
    $sync = Join-Path $script:QuestToolsRepo 'xr\Sync-QuestXrEngine.ps1'
    if (-not (Test-Path -LiteralPath $sync)) {
        Write-Warning "quest_tools has no xr\Sync-QuestXrEngine.ps1 ($($script:QuestToolsRepo)) - /xr engine copy not checked."
        return
    }
    $res = Join-Path $ProjectRoot 'ios\LoopSegments\Resources'
    & $sync -Target $res -Check -Quiet
    if ($LASTEXITCODE -ne 0) {
        throw "/xr engine copy is stale: run $sync, commit and push ios\LoopSegments\Resources, then deploy again."
    }
    $dirty = @(& git -C $ProjectRoot status --porcelain -- 'ios/LoopSegments/Resources/xr-components.js' 'ios/LoopSegments/Resources/aframe.min.js' 'ios/LoopSegments/Resources/aframe-LICENSE.txt')
    if ($dirty.Count) {
        throw "/xr engine copy has uncommitted changes (the cloud build would not get them): commit and push ios\LoopSegments\Resources first."
    }
}

function Invoke-ProjectAltStoreDeployPrep {
    if (-not $EnsureAltStorePrep -or $SkipAltStorePrep) {
        Write-Host '[altserver] Deploy prep skipped (default). Pass -EnsureAltStorePrep for AltStore tray.' -ForegroundColor DarkYellow
        return
    }
    $join = @(
        (Join-Path (Split-Path -Parent $ProjectRoot) 'env_setup\altserver_refresh\lib\Join-AltStoreDeployPrep.ps1')
        (Join-Path (Split-Path -Parent $ProjectRoot) 'env_setup\altserver_refresh\Join-AltStoreDeployPrep.ps1')
        'P:\all_scripts\iOS apps\env_setup\altserver_refresh\lib\Join-AltStoreDeployPrep.ps1'
        'P:\all_scripts\iOS apps\env_setup\altserver_refresh\Join-AltStoreDeployPrep.ps1'
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
    if (-not $join) {
        Write-Host 'WARN: env_setup AltServer helpers not found — skip tray prep.'
        return
    }
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        . $join
        Invoke-AltStoreDeployPrep -SkipPhoneSubnet
    } catch {
        Write-Warning ("AltStore deploy prep failed (IPA copy already done): {0}" -f $_.Exception.Message)
    } finally {
        $ErrorActionPreference = $prev
    }
}

function Invoke-PhonePrep {
    # While the cloud build runs, for the USB install only: iPhone on USB -> connect LocalDevVPN.
    # Loop Segments is left open (the install relaunches it fresh at the handover). A manual
    # iCloud install (-SkipUsbInstall) happens later at your pace, so the phone is left alone.
    # Never fails the deploy.
    if ($SkipPhonePrep -or $SkipUsbInstall) { return }
    $ps1 = Join-Path $ProjectRoot 'windows\usb\Prepare-PhoneForSideStoreViaUsb.ps1'
    $pwsh = Get-Command pwsh -ErrorAction SilentlyContinue
    if (-not (Test-Path -LiteralPath $ps1) -or -not $pwsh) {
        Write-Host '[phone-prep] Skipped (needs pwsh 7 and windows\usb\Prepare-PhoneForSideStoreViaUsb.ps1).' -ForegroundColor DarkYellow
        return
    }
    Write-Step 'Preparing the USB iPhone (LocalDevVPN only if the PC-signed install is not ready; Loop Segments stays open until the install)'
    try {
        & $pwsh.Source -NoProfile -ExecutionPolicy Bypass -File $ps1 -NoQuit
    } catch {
        Write-Warning ("Phone prep failed: {0}" -f $_.Exception.Message)
    }
    $script:PhonePrepped = $true
    $global:LASTEXITCODE = 0
}

function Invoke-UsbInstall {
    # iPhone on USB: serve the IPA on the LAN and have SideStore install it (one tap), then put
    # LocalDevVPN back off if this deploy switched it on. Never fails the deploy.
    if ($SkipUsbInstall) { return }
    $ps1 = Join-Path $ProjectRoot 'windows\usb\Install-LoopSegmentsIpaViaUsb.ps1'
    $pwsh = Get-Command pwsh -ErrorAction SilentlyContinue
    if (-not (Test-Path -LiteralPath $ps1) -or -not $pwsh) {
        Write-Host '[usb-install] Skipped (needs pwsh 7 and windows\usb\Install-LoopSegmentsIpaViaUsb.ps1).' -ForegroundColor DarkYellow
        return
    }
    # -UseLatest / -RunId skip the trigger, so the phone prep has not run yet.
    if (-not $script:PhonePrepped) { Invoke-PhonePrep }
    Write-Step 'Installing over USB (PC-signed if set up, else via SideStore: tap Install on the phone)'
    try {
        $installArgs = @('-IpaPath', $LocalIpa)
        if (-not $NoPhoneRestart) { $installArgs += '-RestartPhoneOnError' }
        # Reinstall even when the phone already has this build.
        if ($ForceUsbInstall) { $installArgs += '-Force' }
        & $pwsh.Source -NoProfile -ExecutionPolicy Bypass -File $ps1 @installArgs
    } catch {
        Write-Warning ("USB install failed: {0}" -f $_.Exception.Message)
    }
    $global:LASTEXITCODE = 0
}

function Assert-Gh {
    $gh = Get-Command gh -ErrorAction SilentlyContinue
    if (-not $gh) {
        throw 'GitHub CLI (gh) not found on PATH. Install https://cli.github.com/ then run: gh auth login'
    }
    & gh auth status 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw 'gh is not authenticated. Run: gh auth login'
    }
}

# GitHub's Intel Macs (Xcode 26 at most) build too when no arm64 Mac is free.
$IntelRunner = 'macos-26-intel'
$IntelFallbackSeconds = 30

function Get-LatestIpaRunId {
    $json = & gh run list --workflow=ios-build.yml --event=workflow_dispatch --status=success --limit 20 --json databaseId,displayTitle,createdAt,headBranch
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($json)) {
        throw 'Could not list ios-build runs (need a successful workflow_dispatch run, or omit -UseLatest to trigger one).'
    }
    $runs = $json | ConvertFrom-Json
    if (-not $runs -or $runs.Count -eq 0) {
        throw 'No successful ios-build workflow_dispatch runs found. Run without -UseLatest to trigger a build.'
    }
    return [string]$runs[0].databaseId
}

function Start-IpaRun([string] $Runner = '') {
    $ErrorActionPreference = 'Continue' # PowerShell 5.1 would stop on any gh stderr text
    # Trigger the IPA build and return its run id. $Runner: a choice of ios-build.yml's "runner" input.
    $runArgs = @('workflow', 'run', 'ios-build.yml')
    if ($Runner) { $runArgs += @('-f', "runner=$Runner") }
    $triggerOut = & gh @runArgs 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) {
        throw "gh workflow run ios-build.yml failed: $triggerOut"
    }
    Write-Host $triggerOut
    if ($triggerOut -match 'actions/runs/(\d+)') { return $Matches[1] }
    Start-Sleep -Seconds 4
    $json = & gh run list --workflow=ios-build.yml --event=workflow_dispatch --limit 1 --json databaseId,status,headSha
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($json)) {
        throw 'Could not resolve the new ios-build run id'
    }
    return [string](($json | ConvertFrom-Json)[0].databaseId)
}

function Get-IpaRunState([string] $Id) {
    $ErrorActionPreference = 'Continue' # PowerShell 5.1 would stop on any gh stderr text
    # The conclusion when the run is done ('dropped': it failed without any step, so it never had a
    # Mac), else the build-ipa job's status; '' when GitHub could not be asked.
    $json = & gh run view $Id --json status,conclusion,jobs 2>$null
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($json)) { return '' }
    $run = $json | ConvertFrom-Json
    $job = @($run.jobs | Where-Object { $_.name -eq 'build-ipa' }) | Select-Object -First 1
    if ($run.status -ne 'completed') {
        if ($job -and $job.status) { return [string]$job.status }
        return 'queued'
    }
    $steps = @(if ($job) { $job.steps | Where-Object { $_ } })
    if ($run.conclusion -eq 'failure' -and $steps.Count -eq 0) { return 'dropped' }
    return [string]$run.conclusion
}

function Start-IntelFallback([string] $Id, [datetime] $StartedAt) {
    # GitHub is often short of arm64 Macs: a job then waits, and is dropped after 15 minutes.
    # Still queued after $IntelFallbackSeconds: build on an Intel Mac too. Returns that run's id,
    # or '' when the arm64 build has a Mac (or the Intel one could not be started).
    $ErrorActionPreference = 'Continue' # PowerShell 5.1 would stop on any gh stderr text
    Write-Step "Waiting for a Mac for run $Id (Intel Mac too after $IntelFallbackSeconds s)"
    $deadline = $StartedAt.AddSeconds($IntelFallbackSeconds)
    while ($true) {
        $state = Get-IpaRunState $Id
        if ($state -and $state -ne 'queued') { break }
        $left = ($deadline - (Get-Date)).TotalSeconds
        if ($left -le 0) { break }
        Start-Sleep -Milliseconds ([int](1000 * [math]::Min(10, $left)))
    }
    # Only a build known to be queued gets a second one.
    if ($state -eq 'queued') {
        Write-Step "No arm64 Mac yet; building on $IntelRunner as well"
        try { return Start-IpaRun $IntelRunner }
        catch { Write-Warning ("Intel build not started, still waiting for arm64: {0}" -f $_.Exception.Message) }
    }
    return ''
}

function Wait-ForFirstIpaRun([string] $Id, [string] $IntelId) {
    # Returns the id of the run that succeeds first, and only then cancels the other. A run that GitHub
    # drops because no Mac was free for 15 minutes goes back in the queue. No $IntelId: the Intel build
    # is started here if arm64 is queued. Same rules as .github/scripts/run-ios-tests.sh: change both.
    $ErrorActionPreference = 'Continue' # PowerShell 5.1 would stop on any gh stderr text
    $failedStates = 'failure', 'cancelled', 'timed_out', 'startup_failure', 'action_required', 'stale'
    $runs = [ordered]@{ arm64 = $Id }
    if ($IntelId) { $runs['Intel'] = $IntelId }
    $state = @{}
    $shown = @{}
    $intelTries = 0
    $requeueErrors = 0
    Write-Step 'Waiting for the IPA build'
    $giveUp = (Get-Date).AddMinutes(60)
    while ((Get-Date) -lt $giveUp) {
        foreach ($mac in @($runs.Keys)) {
            $state[$mac] = Get-IpaRunState $runs[$mac]
            if ($state[$mac] -and $shown[$mac] -ne $state[$mac]) {
                Write-Host ("  {0}  {1} build (run {2}): {3}" -f (Get-Date -Format 'HH:mm:ss'), $mac, $runs[$mac], $state[$mac])
                $shown[$mac] = $state[$mac]
            }
        }
        foreach ($mac in @($runs.Keys)) {
            if ($state[$mac] -ne 'success') { continue }
            foreach ($other in @($runs.Keys | Where-Object { $_ -ne $mac })) {
                Write-Step "Using the $mac build; cancelling the $other one if it is not done"
                & gh run cancel $runs[$other] 2>&1 | Out-Host
            }
            $global:LASTEXITCODE = 0
            return $runs[$mac]
        }
        foreach ($mac in @($runs.Keys)) {
            if ($state[$mac] -ne 'dropped') { continue }
            # Not when the other one really failed: the code is at fault then, not the queue.
            if (@($runs.Keys | Where-Object { $_ -ne $mac -and $state[$_] -in $failedStates }).Count) { continue }
            Write-Step "No $mac Mac for 15 minutes, GitHub dropped the run: back in the queue"
            & gh run rerun $runs[$mac] 2>&1 | Out-Host
            if ($LASTEXITCODE -eq 0) { $state[$mac] = 'queued' }
            elseif ($requeueErrors -lt 5) { $requeueErrors++; $state[$mac] = '' }
        }
        if (-not @($runs.Keys | Where-Object { $state[$_] -ne 'dropped' -and $state[$_] -notin $failedStates }).Count) {
            throw ("The ios-build IPA build failed. See: {0}" -f (@($runs.Values | ForEach-Object { "gh run view $_ --web" }) -join ' and '))
        }
        if (-not $runs['Intel'] -and $state['arm64'] -eq 'queued' -and $intelTries -lt 3) {
            $intelTries++
            Write-Step "No arm64 Mac yet; building on $IntelRunner as well"
            try { $runs['Intel'] = Start-IpaRun $IntelRunner }
            catch { Write-Warning ("Intel build not started, still waiting for arm64: {0}" -f $_.Exception.Message) }
        }
        Start-Sleep -Seconds 10
    }
    throw ("No ios-build run finished within 60 minutes. See: {0}" -f (@($runs.Values | ForEach-Object { "gh run view $_ --web" }) -join ' and '))
}

function Wait-ForIpaRun([string] $Id) {
    Write-Step "Waiting for ios-build run $Id"
    & gh run watch $Id --exit-status
    if ($LASTEXITCODE -ne 0) {
        throw "ios-build run $Id failed. See: gh run view $Id --web"
    }
}

function Download-IpaArtifact([string] $Id) {
    New-Item -ItemType Directory -Force -Path $IpaDir | Out-Null
    Push-Location $IpaDir
    try {
        Get-ChildItem -Force | Where-Object {
            $_.Name -eq $IpaName -or $_.Name -eq 'LoopSegments-ipa' -or $_.Name -like 'LoopSegments*.ipa'
        } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

        Write-Step "Downloading LoopSegments-ipa from run $Id"
        & gh run download $Id -n LoopSegments-ipa
        if ($LASTEXITCODE -ne 0) {
            throw "gh run download failed for run $Id (artifact LoopSegments-ipa)."
        }

        $found = $null
        if (Test-Path -LiteralPath (Join-Path $IpaDir 'LoopSegments-ipa\LoopSegments.ipa')) {
            $found = Join-Path $IpaDir 'LoopSegments-ipa\LoopSegments.ipa'
        } elseif (Test-Path -LiteralPath (Join-Path $IpaDir $IpaName)) {
            $found = Join-Path $IpaDir $IpaName
        } else {
            $found = Get-ChildItem -Path $IpaDir -Recurse -Filter '*.ipa' -ErrorAction SilentlyContinue |
                Select-Object -First 1 -ExpandProperty FullName
        }
        if (-not $found) {
            throw "No .ipa found after downloading run $Id"
        }
        $foundFull = [System.IO.Path]::GetFullPath($found)
        $localFull = [System.IO.Path]::GetFullPath($LocalIpa)
        if ($foundFull -ine $localFull) {
            Copy-Item -LiteralPath $found -Destination $LocalIpa -Force
        }
        if (Test-Path -LiteralPath (Join-Path $IpaDir 'LoopSegments-ipa')) {
            Remove-Item -LiteralPath (Join-Path $IpaDir 'LoopSegments-ipa') -Recurse -Force -ErrorAction SilentlyContinue
        }
    } finally {
        Pop-Location
    }
}

Assert-Gh

Write-Host ''
Write-Host 'Deploy workflow:'
Write-Host '  [PC]  1. This script (GitHub Actions IPA -> local + iCloud Downloads)'
Write-Host '  [PC]     AltServer tray skipped by default. Pass -EnsureAltStorePrep for AltStore.'
Write-Host '  [YOU] 2. Wait for iCloud sync on iPhone (no cloud badge)'
Write-Host '  [YOU] 3. Force-quit Loop Segments (App Switcher -> swipe away); updates often hang while it runs'
Write-Host '  [YOU] 4. SideStore or AltStore -> My Apps -> + -> LoopSegments.ipa'
Write-Host ''

$resolvedRunId = $RunId.Trim()
if (-not $resolvedRunId) {
    if ($UseLatest) {
        $resolvedRunId = Get-LatestIpaRunId
        Write-Step "Using latest successful workflow_dispatch run: $resolvedRunId"
    } else {
        Assert-XrEngineInSync
        Write-Step 'Triggering ios-build (workflow_dispatch)'
        Push-Location $ProjectRoot
        try {
            $triggeredAt = Get-Date
            $resolvedRunId = Start-IpaRun
            # Before the phone prep, which would delay the Intel build.
            $intelRunId = Start-IntelFallback $resolvedRunId $triggeredAt
        } finally {
            Pop-Location
        }
        Invoke-PhonePrep
        $resolvedRunId = Wait-ForFirstIpaRun $resolvedRunId $intelRunId
    }
} else {
    Write-Step "Using run id $resolvedRunId"
    if (-not $UseLatest) {
        # Specific id: still wait if it might be in progress
        $view = & gh run view $resolvedRunId --json status,conclusion 2>$null | ConvertFrom-Json
        if ($view -and $view.status -ne 'completed') {
            Wait-ForIpaRun $resolvedRunId
        } elseif ($view -and $view.conclusion -ne 'success') {
            throw "Run $resolvedRunId conclusion=$($view.conclusion) (need success)"
        }
    }
}

Download-IpaArtifact $resolvedRunId

$local = Get-Item -LiteralPath $LocalIpa
$mb = [math]::Round($local.Length / 1MB, 2)
Write-Host ''
Write-Host "Local IPA: $($local.FullName) ($mb MB)"
Write-Host "Actions:   https://github.com/dsouzaankit/ios_3d_loop_segments/actions/runs/$resolvedRunId"

if ($SkipICloud) {
    Write-Host 'Skipped iCloud copy (-SkipICloud).'
    Write-Host 'Re-paste later: .\copy-to-icloud.ps1'
    Invoke-UsbInstall
    Invoke-ProjectAltStoreDeployPrep
    Exit-WithEnter 0
}

Write-Step 'Pasting IPA to iCloud (copy-to-icloud)'
& (Join-Path $ProjectRoot 'copy-to-icloud.ps1') -SourceIpa $LocalIpa -SkipAltStorePrep -NoWaitEnter
if ($null -ne $LASTEXITCODE -and [int]$LASTEXITCODE -ne 0) {
    throw ("copy-to-icloud.ps1 failed (exit {0})" -f $LASTEXITCODE)
}
Invoke-UsbInstall
Invoke-ProjectAltStoreDeployPrep
Exit-WithEnter 0
