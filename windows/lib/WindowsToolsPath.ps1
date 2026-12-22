# Finds the windows_tools folder (general Windows PC tweaks shared across projects, e.g.
# Invoke-SessionHolds.ps1). Dot-source it; sets $script:WindowsToolsRepo ($null when not found).
#
# Order: $env:WINDOWS_TOOLS_REPO, <ALL_SCRIPTS_ROOT>\windows_tools, a windows_tools folder next to any
# parent folder of this repo (P:\all_scripts\iOS apps\ios_3d_loop_segments -> P:\all_scripts\windows_tools),
# then P:\all_scripts\windows_tools.

function Find-WindowsToolsRepo {
    param([string] $From)
    $candidates = [System.Collections.Generic.List[string]]::new()
    if ($env:WINDOWS_TOOLS_REPO) { $candidates.Add($env:WINDOWS_TOOLS_REPO) }
    if ($env:ALL_SCRIPTS_ROOT) { $candidates.Add((Join-Path $env:ALL_SCRIPTS_ROOT 'windows_tools')) }
    $d = $From
    while ($d) {
        $candidates.Add((Join-Path $d 'windows_tools'))
        $d = Split-Path -Parent $d
    }
    $candidates.Add('P:\all_scripts\windows_tools')
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Container)) { return [System.IO.Path]::GetFullPath($c) }
    }
    return $null
}

$script:WindowsToolsRepo = Find-WindowsToolsRepo -From $PSScriptRoot

# Full path of a script in windows_tools, or $null.
function Get-WindowsToolsScript {
    param([Parameter(Mandatory = $true)][string] $Name)
    if (-not $script:WindowsToolsRepo) { return $null }
    $p = Join-Path $script:WindowsToolsRepo $Name
    if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
    return $null
}

# At the end of a finish, when hotspot_hold.txt changed: open Files on the phone for a few seconds, so iOS
# fetches it from iCloud before the cable comes out, then go back to the app in front. Other changes do this
# by themselves (windows_tools\Set-HotspotHold.ps1 -RefreshPhone; shared with the playlist workflows).
# Never throws.
function Update-PhoneHotspotHold {
    param([string] $Prefix = '[run] ')
    try {
        $path = Get-WindowsToolsScript -Name 'Set-HotspotHold.ps1'
        if (-not $path) { return }
        $r = & $path -RefreshPhone -PassThru -Quiet | Select-Object -Last 1
        if ($r) { Write-Host "${Prefix}iPhone hotspot: $($r.Message)" }
    } catch { Write-Warning "${Prefix}iPhone hotspot refresh: $($_.Exception.Message)" }
}

# RGB webcam off, no PC sleep and the iPhone hotspot left on for one holder process:
# windows_tools\Invoke-SessionHolds.ps1 (shared with the playlist workflows). -Hold takes the holds, else
# they are released; -Skip... = the reason to leave that one alone. Prints one line for each; never throws.
function Invoke-WindowsToolsSessionHolds {
    param(
        [switch] $Hold,
        [Parameter(Mandatory = $true)][int] $HolderPid,
        [string] $SkipRgbWebcam = '',
        [string] $SkipPcAwake = '',
        [string] $SkipHotspot = '',
        [string] $Prefix = '[run] '
    )
    try {
        $path = Get-WindowsToolsScript -Name 'Invoke-SessionHolds.ps1'
        if (-not $path) { throw 'windows_tools\Invoke-SessionHolds.ps1 not found (set WINDOWS_TOOLS_REPO)' }
        $a = @{ HolderPid = $HolderPid; SkipRgbWebcam = $SkipRgbWebcam; SkipPcAwake = $SkipPcAwake; SkipHotspot = $SkipHotspot; Prefix = $Prefix }
        if ($Hold) { $a.Hold = $true; $a.HolderName = 'Loop Segments companion' } else { $a.Release = $true }
        & $path @a
    } catch {
        Write-Warning "${Prefix}RGB webcam / PC sleep left as they are: $($_.Exception.Message)"
    }
}
