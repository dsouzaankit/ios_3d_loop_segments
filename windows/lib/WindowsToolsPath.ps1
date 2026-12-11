# Finds the windows_tools folder (general Windows PC tweaks shared across projects, e.g.
# Set-RgbWebcam.ps1). Dot-source it; sets $script:WindowsToolsRepo ($null when not found).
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

# Set-RgbWebcam.ps1 for one holder: -Hold turns the RGB webcam off under HolderPid, else releases that
# hold (back on 30 min later, only if no other holder is left and a hold turned it off). Returns the
# script's result (Ok, Message) or $null; throws only when the script is missing.
function Invoke-WindowsToolsRgbWebcam {
    param(
        [switch] $Hold,
        [Parameter(Mandatory = $true)][int] $HolderPid,
        [string] $HolderName = ''
    )
    $path = Get-WindowsToolsScript -Name 'Set-RgbWebcam.ps1'
    if (-not $path) { throw 'windows_tools\Set-RgbWebcam.ps1 not found (set WINDOWS_TOOLS_REPO)' }
    $a = @{ NoPrompt = $true; PassThru = $true; Quiet = $true; HolderPid = $HolderPid }
    if ($Hold) {
        $a.Hold = $true
        if ($HolderName) { $a.HolderName = $HolderName }
    } else {
        $a.Release = $true
    }
    @(& $path @a 3>$null 6>$null | Where-Object { $_ -and $_.PSObject.Properties['Ok'] }) | Select-Object -Last 1
}
