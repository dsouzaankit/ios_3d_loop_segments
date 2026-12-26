#Requires -Version 5.1
<#
.SYNOPSIS
  Loop Segments wrapper around env_setup\altserver_refresh\VpnMulticast (Bonjour).

.DESCRIPTION
  Dot-source from pcloud_web_companion\_run_chromium.ps1.
  Core lives in env_setup\altserver_refresh\VpnMulticast (env_setup next to the repo; found by SiblingRepoPath.ps1).
#>

. (Join-Path $PSScriptRoot 'SiblingRepoPath.ps1')

function Get-LoopSegmentsClashDir {
    $root = Find-LoopSegmentsEnvSetup -Marker 'altserver_refresh\VpnMulticast\Get-VpnMulticast.ps1'
    if ($root) { return (Join-Path $root 'altserver_refresh\VpnMulticast') }
    return $null
}

$script:LoopSegmentsClashCore = $null
$dir = Get-LoopSegmentsClashDir
if ($dir) {
    $core = Join-Path $dir 'Get-VpnMulticast.ps1'
    if (Test-Path -LiteralPath $core) {
        $script:LoopSegmentsClashCore = $core
        . $core
    }
}

function Write-LoopSegmentsClashMdnsNotice {
    param([switch] $FixRoute)
    if (-not (Get-Command Test-ClashRunning -ErrorAction SilentlyContinue)) {
        return $false
    }
    if (-not (Test-ClashRunning)) { return $false }
    return (Write-VpnMdnsNotice -FixRoute:$FixRoute)
}
