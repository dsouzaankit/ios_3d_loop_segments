<#
.SYNOPSIS
  Switch this PC's Bluetooth off for a few seconds and on again. No administrator rights needed.

.DESCRIPTION
  An iPhone connected to this PC by Bluetooth sees a disconnect, which runs its automation "Bluetooth:
  this PC is disconnected" (shortcut 'Reset WiFi'), also while it is locked. Other Bluetooth devices on
  this PC drop out for those seconds too. Used by PhoneWifiReset.ps1; README.md, "Automatic phone Wi-Fi
  reset".

  Needs Windows PowerShell 5.1 (powershell.exe): PowerShell 7 cannot load the Windows radio API.
  Bluetooth is always switched back on, also after an error. A Bluetooth that was already off is left off.
  Exit codes: 0 done, 1 not done (off, not allowed or no Bluetooth), 3 could not be switched on again.
#>
[CmdletBinding()]
param([ValidateRange(2, 30)][int] $OffSeconds = 6)

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -gt 5) { Write-Output 'Run this with powershell.exe (Windows PowerShell 5.1).'; exit 1 }

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Devices.Radios.Radio, Windows.System.Devices, ContentType = WindowsRuntime]
$asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
$access = [Windows.Devices.Radios.RadioAccessStatus]

function Wait-WinRt {
    param($Operation, [type] $Type)
    $task = $asTask.MakeGenericMethod($Type).Invoke($null, @($Operation))
    if (-not $task.Wait(8000)) { throw 'Windows did not answer within 8 s' }
    return $task.Result
}

try {
    $null = Wait-WinRt ([Windows.Devices.Radios.Radio]::RequestAccessAsync()) $access
    $radios = Wait-WinRt ([Windows.Devices.Radios.Radio]::GetRadiosAsync()) ([System.Collections.Generic.IReadOnlyList[Windows.Devices.Radios.Radio]])
    $radio = $radios | Where-Object { [string]$_.Kind -eq 'Bluetooth' } | Select-Object -First 1
    if (-not $radio) { Write-Output 'no Bluetooth on this PC'; exit 1 }
    if ([string]$radio.State -ne 'On') { Write-Output "Bluetooth is $($radio.State)"; exit 1 }
} catch { Write-Output "Bluetooth not available: $($_.Exception.Message)"; exit 1 }

$off = ''
try {
    $off = [string](Wait-WinRt ($radio.SetStateAsync('Off')) $access)
    if ($off -eq 'Allowed') { Start-Sleep -Seconds $OffSeconds }
} catch { $off = $_.Exception.Message }
finally {
    $on = ''
    foreach ($try in 1..3) {
        try { $on = [string](Wait-WinRt ($radio.SetStateAsync('On')) $access) } catch { $on = $_.Exception.Message }
        if ($on -eq 'Allowed') { break }
        Start-Sleep -Seconds 1
    }
}
if ($on -ne 'Allowed') { Write-Output "Bluetooth could not be switched on again ($on): switch it on in Windows Settings"; exit 3 }
if ($off -ne 'Allowed') { Write-Output "Windows did not switch Bluetooth off ($off)"; exit 1 }
Write-Output 'Bluetooth off and on'
exit 0
