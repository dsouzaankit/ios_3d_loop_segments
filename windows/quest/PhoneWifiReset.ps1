# Open on Quest: when the Quest gets no answer from the phone although the phone is on the same Wi-Fi
# (seen on the EDNA router), have the phone switch its Wi-Fi off and on, then let the page open again.
# Dot-sourced by Watch-LoopSegmentsQuestLanTab.ps1 (-ResetPhoneWifi); needs quest_tools' Invoke-Adb and
# Write-QuestLog. The companion loads it at start too, for Confirm-PhoneBluetooth only.
# The Quest side only: the reset itself is windows_tools' lib\PhoneWifiReset.ps1 (Invoke-PhoneWifiReset,
# Confirm-PhoneBluetooth). iPhone setup: README.md, "Automatic phone Wi-Fi reset".

. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\WindowsToolsPath.ps1')
$phoneWifiResetLib = Get-WindowsToolsScript -Name 'lib\PhoneWifiReset.ps1'
if ($phoneWifiResetLib) { . $phoneWifiResetLib }

# The .local name to answer to: questPhoneWifiResetterPcName, else togglehost-pc.local (also when it is not a valid one).
function Get-PhoneWifiResetName {
    param($Config)
    $default = 'togglehost-pc.local'
    $name = ''
    if ($Config -and $Config.Contains('questPhoneWifiResetterPcName')) { $name = ([string]$Config['questPhoneWifiResetterPcName']).Trim().TrimEnd('.').ToLowerInvariant() }
    if (-not $name) { return $default }
    if ($name -match '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.local$') { return $name }
    Write-QuestLog "Phone Wi-Fi reset: questPhoneWifiResetterPcName '$name' is not a <name>.local name - using $default."
    return $default
}

# phoneBluetoothName, else $env:WINDOWS_TOOLS_PHONE_NAME; '' = any iPhone.
function Get-PhoneBluetoothNameSetting {
    param($Config)
    $name = if ($Config -and $Config.Contains('phoneBluetoothName')) { ([string]$Config['phoneBluetoothName']).Trim() } else { '' }
    if ($name) { return $name }
    return [string]$env:WINDOWS_TOOLS_PHONE_NAME
}

# What the Quest gets from <PhoneHost>:<Port>:
#   up           the page answers
#   refused      phone reached, nothing listens there (Loop Segments not running)
#   silent       connected, but no reply
#   unreachable  no answer from the phone at all: the network fault
#   unknown      no result (headset off adb)
function Get-QuestPhoneReach {
    param([string] $DeviceSerial, [string] $PhoneHost, [int] $Port)
    if ($PhoneHost -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { return 'unknown' }
    $cmd = "(printf 'GET / HTTP/1.0\r\n\r\n'; sleep 1) | toybox nc -w 3 $PhoneHost $Port 2>&1 | head -c 200; echo; echo lsdone"
    $r = Invoke-Adb -Arguments @('-s', $DeviceSerial, 'shell', $cmd) -TimeoutSec 8
    $out = [string]$r.Out
    if ($out -match 'HTTP/1') { return 'up' }
    if ($out -match '(?i)refused') { return 'refused' }
    if ($out -match '(?i)no route|unreachable|time(d )?\s?out') { return 'unreachable' }
    if ($out -match 'lsdone') { return 'silent' }
    return 'unknown'
}

# After a failed open of -PageUrl: find out why, reset the phone's Wi-Fi if that is the fault. Returns $true
# when the page is worth opening once more. The last log line says why not (the button shows it).
function Invoke-QuestPhoneRecovery {
    param([string] $DeviceSerial, [string] $PageUrl, [scriptblock] $OnReset = $null, $Config = $null)
    $u = [Uri]$PageUrl
    # The Quest's own Wi-Fi dropped: not the phone's fault.
    if ((Get-QuestWifiState -DeviceSerial $DeviceSerial) -in @('off', 'disconnected')) {
        $w = Wait-QuestHeadsetAwake -NeedWifi -WaitMinutes 1
        if (-not $w.Serial) { return $false }
        $DeviceSerial = $w.Serial
    }
    $reach = Get-QuestPhoneReach -DeviceSerial $DeviceSerial -PhoneHost $u.Host -Port $u.Port
    switch ($reach) {
        'up' { Write-QuestLog 'The Quest gets an answer from the phone now - opening the page once more.'; return $true }
        'refused' { Write-QuestLog 'The Quest reaches the phone, but Loop Segments is not running there. Open it on the phone, then click Open on Quest again.'; return $false }
        'silent' { Write-QuestLog 'The Quest reaches the phone, but Loop Segments does not answer. Open it on the phone, then click Open on Quest again.'; return $false }
        'unknown' { Write-QuestLog 'Could not test the connection from the Quest to the phone (headset off adb?).'; return $false }
    }
    if ($u.Host -match '^172\.20\.10\.') {
        Write-QuestLog 'The Quest cannot reach the phone on its hotspot. Check that the Quest is on the hotspot (no Wi-Fi reset there: it could drop the hotspot).'
        return $false
    }
    Write-QuestLog "The Quest gets no answer from the phone ($($u.Host)) on this Wi-Fi."
    if ($OnReset) { & $OnReset }
    if (-not (Get-Command Invoke-PhoneWifiReset -ErrorAction SilentlyContinue)) {
        Write-QuestLog "Phone Wi-Fi reset: windows_tools\lib\PhoneWifiReset.ps1 not found (set WINDOWS_TOOLS_REPO). Turn the phone's Wi-Fi off and on by hand, then click Open on Quest again."
        return $false
    }
    $last = @{ Reach = ''; Tests = 0 }
    $ok = Invoke-PhoneWifiReset -PhoneHost $u.Host -Name (Get-PhoneWifiResetName -Config $Config) -PhoneName (Get-PhoneBluetoothNameSetting -Config $Config) `
        -Log { param($Message) Write-QuestLog "Phone Wi-Fi reset: $Message" } `
        -TestBack { $last.Tests++; $last.Reach = Get-QuestPhoneReach -DeviceSerial $DeviceSerial -PhoneHost $u.Host -Port $u.Port; $last.Reach -eq 'up' }
    # One test only: it ran before the reset (another script had the Bluetooth connection first), which then
    # failed for the reason already logged. After a reset the test repeats for a minute.
    if (-not $ok -and $last.Tests -gt 1) {
        Write-QuestLog $(if ($last.Reach -in @('refused', 'silent')) {
                'Phone Wi-Fi reset: the Quest reaches the phone again, but Loop Segments does not answer. Open it on the phone, then click Open on Quest again.'
            } else {
                "Phone Wi-Fi reset: the Quest still cannot reach $($u.Host). The phone may have joined another network or got another address; the iPhone hotspot is the safer choice."
            })
    }
    return $ok
}
