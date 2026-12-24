# Open on Quest: when the Quest gets no answer from the phone although the phone is on the same Wi-Fi
# (seen on the EDNA router), have the phone switch its Wi-Fi off and on, then let the page open again.
# Dot-sourced by Watch-LoopSegmentsQuestLanTab.ps1 (-ResetPhoneWifi); needs quest_tools' Invoke-Adb and
# Write-QuestLog. How it works and the iPhone setup: README.md, "Automatic phone Wi-Fi reset".
#
# The PC cannot switch an iPhone's Wi-Fi. It switches its own Bluetooth off and on (Restart-PcBluetooth.ps1);
# the iPhone's automation for that disconnect runs the shortcut 'Reset WiFi', which first asks this PC
# (http://wifiresetter-pc.local:18769/wifi-reset, PcMdnsName.ps1; this PC's own .local name works too) and
# goes on only when the answer is 'yes'. The PC listens there only during a reset, says 'yes' once, and only
# to the phone's address. So any other Bluetooth disconnect (out of range, PC asleep) resets nothing.

$script:PhoneWifiResetPort = 18769
$script:PhoneWifiResetDefaultName = 'wifiresetter-pc.local'
$script:PhoneBluetoothName = ''   # phoneBluetoothName: only this phone; '' = any whose name has 'iPhone'
. (Join-Path $PSScriptRoot 'PcMdnsName.ps1')

# The .local name to answer to: questPhoneWifiResetterPcName, else the default (also when it is not a valid one).
function Get-PhoneWifiResetName {
    param($Config)
    $name = ''
    if ($Config -and $Config.Contains('questPhoneWifiResetterPcName')) { $name = ([string]$Config['questPhoneWifiResetterPcName']).Trim().TrimEnd('.').ToLowerInvariant() }
    if (-not $name) { return $script:PhoneWifiResetDefaultName }
    if ($name -match '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.local$') { return $name }
    Write-QuestLog "Phone Wi-Fi reset: questPhoneWifiResetterPcName '$name' is not a <name>.local name - using $($script:PhoneWifiResetDefaultName)."
    return $script:PhoneWifiResetDefaultName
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

# phoneBluetoothName from -Config. Straight and curly apostrophes count as the same.
function Set-PhoneBluetoothName {
    param($Config)
    $script:PhoneBluetoothName = if ($Config -and $Config.Contains('phoneBluetoothName')) { ([string]$Config['phoneBluetoothName']).Trim() } else { '' }
}

function Test-PhoneBluetoothName {
    param([string] $Name)
    if (-not $script:PhoneBluetoothName) { return $Name -match 'iPhone' }
    return ($Name.Trim() -replace "[\u2018\u2019]", "'") -eq ($script:PhoneBluetoothName -replace "[\u2018\u2019]", "'")
}

# For the companion's start: is the iPhone paired and connected? Paired but not connected: restart this PC's
# Bluetooth once and wait for it. Pairing itself has to be confirmed on the phone. Ok and one line of text.
function Confirm-PhoneBluetooth {
    param($Config, [int] $ReconnectSec = 20)
    Set-PhoneBluetoothName -Config $Config
    $phones = @(Get-PcBluetoothIphone)
    if ($phones.Count) { return [pscustomobject]@{ Ok = $true; Message = "$($phones[0]) is connected." } }
    $paired = @(Get-PcBluetoothIphone -Paired)
    if (-not $paired.Count) {
        $what = 'no iPhone is paired with this PC'
        if ($script:PhoneBluetoothName) {
            $what = "'$($script:PhoneBluetoothName)' (phoneBluetoothName) is not paired with this PC"
            $script:PhoneBluetoothName = ''
            $others = @(Get-PcBluetoothIphone -Paired)
            if ($others.Count) { return [pscustomobject]@{ Ok = $false; Message = "$what, but '$($others -join "', '")' is. Renamed? Then change phoneBluetoothName." } }
        }
        return [pscustomobject]@{ Ok = $false; Message = "$what. Pair it: Phone Link > iPhone, and confirm on the phone." }
    }
    $bt = Start-PcBluetoothRestart
    if ($bt.WaitForExit(40000) -and $bt.ExitCode -ne 0) {
        return [pscustomobject]@{ Ok = $false; Message = "$($paired[0]) is paired but not connected: $($bt.StandardOutput.ReadToEnd().Trim())." }
    }
    $until = [DateTime]::UtcNow.AddSeconds($ReconnectSec)
    while ([DateTime]::UtcNow -lt $until) {
        $phones = @(Get-PcBluetoothIphone)
        if ($phones.Count) { return [pscustomobject]@{ Ok = $true; Message = "$($phones[0]) is connected, after restarting this PC's Bluetooth." } }
        Start-Sleep -Seconds 1
    }
    return [pscustomobject]@{ Ok = $false; Message = "$($paired[0]) is paired but did not connect. On the phone: Settings > Bluetooth > tap this PC." }
}

# Names of the iPhones connected to this PC by Bluetooth now (-Paired: also those not connected).
function Get-PcBluetoothIphone {
    param([switch] $Paired)
    $key = '{83DA6326-97A6-4088-9453-A1923F573B29} 15'   # DEVPKEY_Device_IsConnected
    $names = foreach ($d in @(Get-PnpDevice -Class Bluetooth -PresentOnly -ErrorAction SilentlyContinue)) {
        if ($d.InstanceId -notmatch '^BTH(ENUM|LE)\\DEV_' -or -not (Test-PhoneBluetoothName $d.FriendlyName)) { continue }
        if ($Paired) { [string]$d.FriendlyName; continue }
        $p = Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName $key -ErrorAction SilentlyContinue
        if ($p -and $p.Data -eq $true) { [string]$d.FriendlyName }
    }
    return @($names | Select-Object -Unique)
}

# Start the Bluetooth off / on in its own process, so it finishes (Bluetooth back on) even if this one ends.
function Start-PcBluetoothRestart {
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    foreach ($a in @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'Restart-PcBluetooth.ps1'))) { [void]$psi.ArgumentList.Add($a) }
    # PowerShell 7's module path breaks Windows PowerShell's own modules.
    [void]$psi.Environment.Remove('PSModulePath')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    return [System.Diagnostics.Process]::Start($psi)
}

# Answer the requests waiting on -Listener. 'yes' only for GET /wifi-reset from -PhoneHost, and only while
# -Allow. Returns $true when a 'yes' went out.
function Invoke-PhoneWifiResetReplies {
    param([System.Net.Sockets.TcpListener] $Listener, [string] $PhoneHost, [bool] $Allow)
    $said = $false
    while ($Listener.Pending()) {
        $client = $Listener.AcceptTcpClient()
        try {
            $client.ReceiveTimeout = 1500
            $client.SendTimeout = 1500
            $from = $client.Client.RemoteEndPoint.Address.ToString()
            $stream = $client.GetStream()
            $buf = [byte[]]::new(2048)
            $n = $stream.Read($buf, 0, $buf.Length)
            $line = ([Text.Encoding]::ASCII.GetString($buf, 0, $n) -split "`r?`n")[0]
            $yes = ($Allow -and -not $said -and $from -eq $PhoneHost -and $line -match '^GET /wifi-reset(\?\S*)? HTTP/')
            $body = if ($yes) { 'yes' } else { 'no' }
            $bytes = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Type: text/plain`r`nContent-Length: $($body.Length)`r`nCache-Control: no-store`r`nConnection: close`r`n`r`n$body")
            $stream.Write($bytes, 0, $bytes.Length)
            $stream.Flush()
            if ($yes) { $said = $true }
            elseif ($line -match '/wifi-reset') { Write-QuestLog "Phone Wi-Fi reset: $from asked, answered no." }
        } catch {} finally { $client.Dispose() }
    }
    return $said
}

# The connected iPhone's name. Paired but not connected: restart this PC's Bluetooth once, which makes
# iPhones in range reconnect, and wait for that. '' when there is none (logged).
function Get-PhoneForWifiReset {
    param([int] $ReconnectSec = 30)
    $byHand = "Turn the phone's Wi-Fi off and on by hand, then click Open on Quest again."
    $phones = @(Get-PcBluetoothIphone)
    if ($phones.Count) { return $phones[0] }
    if (@(Get-PcBluetoothIphone -Paired).Count -eq 0) {
        Write-QuestLog "Phone Wi-Fi reset: no iPhone is paired with this PC by Bluetooth. $byHand"
        return ''
    }
    Write-QuestLog "Phone Wi-Fi reset: the iPhone is paired but not connected by Bluetooth - restarting this PC's Bluetooth so it reconnects."
    $bt = Start-PcBluetoothRestart
    if ($bt.WaitForExit(40000) -and $bt.ExitCode -ne 0) {
        Write-QuestLog "Phone Wi-Fi reset: $($bt.StandardOutput.ReadToEnd().Trim()). $byHand"
        return ''
    }
    $until = [DateTime]::UtcNow.AddSeconds($ReconnectSec)
    while ([DateTime]::UtcNow -lt $until) {
        $phones = @(Get-PcBluetoothIphone)
        if ($phones.Count) {
            Start-Sleep -Seconds 3   # let the phone register the connection before it is dropped again
            return $phones[0]
        }
        Start-Sleep -Seconds 1
    }
    Write-QuestLog "Phone Wi-Fi reset: the iPhone did not connect to this PC by Bluetooth. $byHand"
    return ''
}

# Have the phone reset its Wi-Fi and wait until the Quest gets the page from it. Returns $true then.
function Invoke-PhoneWifiReset {
    param([string] $DeviceSerial, [string] $PhoneHost, [int] $Port, [int] $AskTimeoutSec = 45, [int] $BackTimeoutSec = 60, [string] $Name = $script:PhoneWifiResetDefaultName)
    $phone = Get-PhoneForWifiReset
    if (-not $phone) { return $false }
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Any, $script:PhoneWifiResetPort)
    try { $listener.Start() } catch {
        Write-QuestLog "Phone Wi-Fi reset: port $($script:PhoneWifiResetPort) is in use on this PC - not started."
        return $false
    }
    $mdns = Open-PcMdnsName -Name $Name -PeerHost $PhoneHost
    try {
        Write-QuestLog "Phone Wi-Fi reset: switching this PC's Bluetooth off and on, so '$phone' runs its Reset WiFi shortcut."
        $bt = Start-PcBluetoothRestart
        $start = [DateTime]::UtcNow
        $asked = $null
        $btChecked = $false
        while ($true) {
            $now = [DateTime]::UtcNow
            Invoke-PcMdnsReplies -Responder $mdns
            if (Invoke-PhoneWifiResetReplies -Listener $listener -PhoneHost $PhoneHost -Allow ($null -eq $asked)) {
                $asked = [DateTime]::UtcNow
                Write-QuestLog ("Phone Wi-Fi reset: the phone asked after {0:0} s - its Wi-Fi goes off and on now." -f ($asked - $start).TotalSeconds)
            }
            if (-not $btChecked -and $bt.HasExited) {
                $btChecked = $true
                if ($bt.ExitCode -ne 0) {
                    Write-QuestLog "Phone Wi-Fi reset: $($bt.StandardOutput.ReadToEnd().Trim())."
                    if ($null -eq $asked) { return $false }
                }
            }
            if ($null -eq $asked) {
                if (($now - $start).TotalSeconds -ge $AskTimeoutSec) {
                    Write-QuestLog "Phone Wi-Fi reset: the phone did not ask within $AskTimeoutSec s. Check its Bluetooth automation, and that Reset WiFi asks http://$($Name):$($script:PhoneWifiResetPort)/wifi-reset$(if ($mdns -and $mdns.Answered) { ' (it did look that name up)' }). By hand: turn the phone's Wi-Fi off and on."
                    return $false
                }
            } elseif (($now - $asked).TotalSeconds -ge 8) {
                # Before that the Wi-Fi may not be off yet.
                $reach = Get-QuestPhoneReach -DeviceSerial $DeviceSerial -PhoneHost $PhoneHost -Port $Port
                if ($reach -eq 'up') {
                    Write-QuestLog ("Phone Wi-Fi reset: the Quest reaches the phone again ({0:0} s in all)." -f ([DateTime]::UtcNow - $start).TotalSeconds)
                    return $true
                }
                if (($now - $asked).TotalSeconds -ge $BackTimeoutSec) {
                    Write-QuestLog $(if ($reach -in @('refused', 'silent')) {
                            'Phone Wi-Fi reset: the Quest reaches the phone again, but Loop Segments does not answer. Open it on the phone, then click Open on Quest again.'
                        } else {
                            "Phone Wi-Fi reset: the Quest still cannot reach $PhoneHost. The phone may have joined another network or got another address; the iPhone hotspot is the safer choice."
                        })
                    return $false
                }
            }
            Start-Sleep -Milliseconds 200
        }
    } finally { $listener.Stop(); Close-PcMdnsName -Responder $mdns }
}

# After a failed open of -PageUrl: find out why, reset the phone's Wi-Fi if that is the fault. Returns $true
# when the page is worth opening once more. The last log line says why not (the button shows it).
function Invoke-QuestPhoneRecovery {
    param([string] $DeviceSerial, [string] $PageUrl, [scriptblock] $OnReset = $null, $Config = $null)
    $u = [Uri]$PageUrl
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
    Set-PhoneBluetoothName -Config $Config
    return (Invoke-PhoneWifiReset -DeviceSerial $DeviceSerial -PhoneHost $u.Host -Port $u.Port -Name (Get-PhoneWifiResetName -Config $Config))
}
