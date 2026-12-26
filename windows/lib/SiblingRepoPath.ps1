# Finds folders this repo uses but does not contain (env_setup, quest_tools, windows_tools,
# 5g_router_reboot, ...) on any PC, whatever the drive letter or checkout folder. Dot-source it.
#
# Order: the folder's own environment variable, <ALL_SCRIPTS_ROOT>\<name> (also under "iOS apps"), a
# <name> folder next to any parent folder of this repo, then the same two places under all_scripts on
# this PC's pCloud drive (for a checkout or git worktree elsewhere; the letter comes from the registry).

function Get-LoopSegmentsSiblingCandidates {
    param(
        [Parameter(Mandatory = $true)][string] $Name,
        [string] $EnvVar = '',
        [string] $From = $PSScriptRoot
    )
    # Path.Combine, not Join-Path: Join-Path fails on a drive this PC does not have.
    if ($EnvVar) {
        $v = [Environment]::GetEnvironmentVariable($EnvVar)
        if ($v) { $v }
    }
    $roots = @($env:ALL_SCRIPTS_ROOT)
    try {
        $sync = [string](Get-ItemProperty -Path 'HKCU:\SOFTWARE\pCloud' -Name 'SyncDrive' -ErrorAction Stop).SyncDrive
        if ($sync.Trim() -match '^([A-Za-z]):') { $roots += "$($Matches[1].ToUpperInvariant()):\all_scripts" }
    } catch {}
    if ($roots[0]) {
        [System.IO.Path]::Combine($roots[0], $Name)
        [System.IO.Path]::Combine($roots[0], 'iOS apps', $Name)
    }
    $d = $From
    while ($d) {
        [System.IO.Path]::Combine($d, $Name)
        $d = [System.IO.Path]::GetDirectoryName($d)
    }
    if ($roots.Count -gt 1) {
        [System.IO.Path]::Combine($roots[1], $Name)
        [System.IO.Path]::Combine($roots[1], 'iOS apps', $Name)
    }
}

# Full path of the first match, or $null. -Marker: a file the folder must contain.
function Find-LoopSegmentsSibling {
    param(
        [Parameter(Mandatory = $true)][string] $Name,
        [string] $EnvVar = '',
        [string] $Marker = ''
    )
    foreach ($c in @(Get-LoopSegmentsSiblingCandidates -Name $Name -EnvVar $EnvVar)) {
        $ok = if ($Marker) { Test-Path -LiteralPath ([System.IO.Path]::Combine($c, $Marker)) -PathType Leaf }
        else { Test-Path -LiteralPath $c -PathType Container }
        if ($ok) { return [System.IO.Path]::GetFullPath($c) }
    }
    return $null
}

# env_setup (https://github.com/dsouzaankit/ios_env_setup), or $null.
function Find-LoopSegmentsEnvSetup {
    param([string] $Marker = '')
    return (Find-LoopSegmentsSibling -Name 'env_setup' -EnvVar 'ENV_SETUP_REPO' -Marker $Marker)
}

# The router reboot scripts folder. Not found: the bare name, so messages can say what is missing
# (callers test the path).
function Resolve-LoopSegmentsRouterRebootRoot {
    param([string] $Path = '')
    if (-not [string]::IsNullOrWhiteSpace($Path)) { return $Path }
    $found = Find-LoopSegmentsSibling -Name '5g_router_reboot' -EnvVar 'ROUTER_REBOOT_REPO'
    if ($found) { return $found }
    return '5g_router_reboot (not found; set ROUTER_REBOOT_REPO)'
}
