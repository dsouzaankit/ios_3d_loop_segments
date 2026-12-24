# A fixed .local name for whichever PC is resetting the phone's Wi-Fi, so the iPhone shortcut does not
# need this PC's own name. Dot-sourced by PhoneWifiReset.ps1; the caller supplies Write-QuestLog.
#
#   $n = Open-PcMdnsName -Name 'wifiresetter-pc.local' -PeerHost <phone address>
#   while (...) { Invoke-PcMdnsReplies -Responder $n }
#   Close-PcMdnsName -Responder $n
#
# Answers mDNS address queries for that one name, only from -PeerHost, and only while it is open. Windows
# answers for the PC's own name on the same port (5353, shared). Each answer goes out twice: straight to
# the phone (all that reaches it during the EDNA fault, where broadcasts to it are lost) and to the mDNS
# group (what a phone that did not ask for a direct answer accepts).

# This PC's IPv4 address on the same subnet as -PeerHost, or ''.
function Get-PcAddressFor {
    param([string] $PeerHost)
    $toInt = { param($a) $b = ([System.Net.IPAddress]$a).GetAddressBytes(); [Array]::Reverse($b); [BitConverter]::ToUInt32($b, 0) }
    $peer = & $toInt $PeerHost
    foreach ($a in @(Get-NetIPAddress -AddressFamily IPv4 -AddressState Preferred -ErrorAction SilentlyContinue | Sort-Object PrefixLength -Descending)) {
        if ($a.PrefixLength -lt 8 -or $a.PrefixLength -gt 30) { continue }
        $mask = [uint32](([uint64][uint32]::MaxValue -shl (32 - $a.PrefixLength)) -band [uint64][uint32]::MaxValue)
        if (((& $toInt $a.IPAddress) -band $mask) -eq ($peer -band $mask)) { return [string]$a.IPAddress }
    }
    return ''
}

function ConvertTo-DnsName {
    param([string] $Name)
    $out = [System.Collections.Generic.List[byte]]::new()
    foreach ($l in $Name.Split('.')) {
        $b = [Text.Encoding]::ASCII.GetBytes($l)
        $out.Add([byte]$b.Length)
        $out.AddRange($b)
    }
    $out.Add([byte]0)
    return , $out.ToArray()
}

# $true when -Packet is a query for the address of -Name.
function Test-DnsQueryFor {
    param([byte[]] $Packet, [int] $Length, [string] $Name)
    if ($Length -lt 17 -or ($Packet[2] -band 0x80)) { return $false }
    $count = $Packet[4] * 256 + $Packet[5]
    $i = 12
    for ($q = 0; $q -lt $count; $q++) {
        $labels = @()
        while ($true) {
            if ($i -ge $Length) { return $false }
            $n = [int]$Packet[$i]
            if ($n -eq 0) { $i++; break }
            if ($n -ge 0xC0) {
                # Compressed: the rest of the name is at an earlier offset (one jump is enough here).
                if ($i + 1 -ge $Length) { return $false }
                $j = ($n -band 0x3F) * 256 + $Packet[$i + 1]
                while ($j -lt $Length -and $Packet[$j] -gt 0 -and $Packet[$j] -lt 0xC0 -and $j + $Packet[$j] -lt $Length) {
                    $labels += [Text.Encoding]::ASCII.GetString($Packet, $j + 1, $Packet[$j])
                    $j += 1 + $Packet[$j]
                }
                $i += 2
                break
            }
            if ($i + $n -ge $Length) { return $false }
            $labels += [Text.Encoding]::ASCII.GetString($Packet, $i + 1, $n)
            $i += 1 + $n
        }
        if ($i + 4 -gt $Length) { return $false }
        $type = $Packet[$i] * 256 + $Packet[$i + 1]
        $i += 4
        if (($labels -join '.') -eq $Name -and $type -in 1, 28, 255) { return $true }
    }
    return $false
}

# The answer: an A record, plus an NSEC record saying there is no other (so nobody waits for IPv6).
# -Legacy: for a plain DNS client (not from port 5353), which wants its id and question back.
function New-MdnsAnswer {
    param([string] $Name, [string] $Address, [byte[]] $Query, [switch] $Legacy)
    $dn = ConvertTo-DnsName $Name
    $p = [System.Collections.Generic.List[byte]]::new()
    $class = if ($Legacy) { [byte]0 } else { [byte]0x80 }   # 0x80: replaces what the phone has cached
    if ($Legacy) { $p.AddRange([byte[]]@($Query[0], $Query[1], 0x84, 0, 0, 1, 0, 1, 0, 0, 0, 0)); $p.AddRange($dn); $p.AddRange([byte[]]@(0, 1, 0, 1)) }
    else { $p.AddRange([byte[]]@(0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 1)) }
    $p.AddRange($dn)
    $p.AddRange([byte[]]@(0, 1, $class, 1, 0, 0, 0, 10, 0, 4))   # A, 10 s
    $p.AddRange(([System.Net.IPAddress]$Address).GetAddressBytes())
    if (-not $Legacy) {
        $p.AddRange($dn)
        $p.AddRange([byte[]]@(0, 47, $class, 1, 0, 0, 0, 10, 0, ($dn.Length + 3)))
        $p.AddRange($dn)
        $p.AddRange([byte[]]@(0, 1, 0x40))
    }
    return , $p.ToArray()
}

# Start answering. $null (logged) when that is not possible; the PC's own .local name works regardless.
function Open-PcMdnsName {
    param([string] $Name, [string] $PeerHost)
    $sockets = @()
    try {
        $local = Get-PcAddressFor -PeerHost $PeerHost
        if (-not $local) { throw "this PC has no address on the network of $PeerHost" }
        $group = [System.Net.IPAddress]'224.0.0.251'
        foreach ($bindTo in [System.Net.IPAddress]::Any, [System.Net.IPAddress]$local) {
            $s = [System.Net.Sockets.Socket]::new('InterNetwork', 'Dgram', 'Udp')
            $sockets += $s
            $s.ExclusiveAddressUse = $false
            $s.SetSocketOption('Socket', 'ReuseAddress', $true)
            $s.Bind([System.Net.IPEndPoint]::new($bindTo, 5353))
            $s.SetSocketOption('IP', 'AddMembership', [System.Net.Sockets.MulticastOption]::new($group, [System.Net.IPAddress]$local))
        }
        # Send from the socket bound to the Wi-Fi address: a VPN's route cannot take the answer then.
        $sockets[1].SetSocketOption('IP', 'MulticastInterface', ([System.Net.IPAddress]$local).GetAddressBytes())
        $sockets[1].SetSocketOption('IP', 'MulticastTimeToLive', 255)
        $sockets[1].SetSocketOption('IP', 'IpTimeToLive', 255)
        return [pscustomobject]@{ Name = $Name; Peer = $PeerHost; Address = $local; Sockets = $sockets; Group = [System.Net.IPEndPoint]::new($group, 5353); Answered = 0 }
    } catch {
        foreach ($s in $sockets) { $s.Dispose() }
        Write-QuestLog "Phone Wi-Fi reset: cannot answer to $Name ($($_.Exception.Message))."
        return $null
    }
}

# Answer the queries waiting now. Never throws.
function Invoke-PcMdnsReplies {
    param($Responder)
    if (-not $Responder) { return }
    $buf = [byte[]]::new(9000)
    foreach ($s in $Responder.Sockets) {
        try {
            for ($k = 0; $k -lt 200 -and $s.Available -gt 0; $k++) {
                $from = [System.Net.EndPoint][System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, 0)
                $n = $s.ReceiveFrom($buf, [ref]$from)
                if ($from.Address.ToString() -ne $Responder.Peer) { continue }
                if (-not (Test-DnsQueryFor -Packet $buf -Length $n -Name $Responder.Name)) { continue }
                $legacy = ($from.Port -ne 5353)
                $a = New-MdnsAnswer -Name $Responder.Name -Address $Responder.Address -Query $buf -Legacy:$legacy
                [void]$Responder.Sockets[1].SendTo($a, $from)
                if (-not $legacy) { [void]$Responder.Sockets[1].SendTo($a, $Responder.Group) }
                $Responder.Answered++
            }
        } catch {}
    }
}

function Close-PcMdnsName {
    param($Responder)
    if ($Responder) { foreach ($s in $Responder.Sockets) { $s.Dispose() } }
}
