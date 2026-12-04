# Windows Wi-Fi helpers (netsh): which saved network the PC is on, and switching it onto the network
# that serves a given subnet, or onto the iPhone's Personal Hotspot. Dot-source from the gateway check
# (companion start-up), the phone network select and the USB IPA
# install. Self-contained: no other lib file needed.
#
# A Wi-Fi switch is the fast, side-effect-free way to put this PC on (or off) the phone LAN: about
# 5 s, versus a router Wi-Fi restart (1-2 min) that also knocks every other device off that AP.
#
# netsh only connects to a network that is in Windows' scan cache: otherwise it answers "not
# available to connect" at once and nothing is even attempted (no WLAN event). While connected,
# Windows rescans rarely, so a 5 GHz AP can be missing from the cache although it is in range.
# Hence the explicit scan (wlanapi WlanScan) before switching, and the rescan-and-retry on refusal.

function Invoke-LoopSegmentsNetsh {
    # netsh with its output read as UTF-8: profile names such as "dsouzaankit's iPhone" (U+2019)
    # otherwise come back as mojibake under an OEM console code page, and a connect with that name fails.
    $prev = $null
    try { $prev = [Console]::OutputEncoding; [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { $prev = $null }
    try { return @(& netsh @args 2>&1 | ForEach-Object { [string]$_ }) }
    finally { if ($prev) { try { [Console]::OutputEncoding = $prev } catch {} } }
}

function Request-LoopSegmentsWifiScan {
    # Ask every Wi-Fi interface for a fresh scan (wlanapi WlanScan; netsh has no scan command).
    # Returns $true when a scan was requested. Results land in the cache over the next ~2-4 s.
    if (-not ('LoopSegments.WifiScanner' -as [type])) {
        try {
            Add-Type -Namespace LoopSegments -Name WifiScanner -ErrorAction Stop -MemberDefinition @'
[DllImport("wlanapi.dll")] static extern int WlanOpenHandle(uint v, IntPtr r, out uint neg, out IntPtr h);
[DllImport("wlanapi.dll")] static extern int WlanCloseHandle(IntPtr h, IntPtr r);
[DllImport("wlanapi.dll")] static extern int WlanEnumInterfaces(IntPtr h, IntPtr r, out IntPtr list);
[DllImport("wlanapi.dll")] static extern int WlanScan(IntPtr h, ref Guid g, IntPtr ssid, IntPtr ie, IntPtr r);
[DllImport("wlanapi.dll")] static extern void WlanFreeMemory(IntPtr p);
public static int ScanAll() {
    uint neg; IntPtr h; if (WlanOpenHandle(2, IntPtr.Zero, out neg, out h) != 0) return 0;
    int n = 0;
    try {
        IntPtr list; if (WlanEnumInterfaces(h, IntPtr.Zero, out list) != 0) return 0;
        try {
            int count = System.Runtime.InteropServices.Marshal.ReadInt32(list);
            // WLAN_INTERFACE_INFO: GUID (16) + WCHAR[256] (512) + state (4) = 532 bytes, after an 8-byte header.
            for (int i = 0; i < count; i++) {
                byte[] gb = new byte[16];
                System.Runtime.InteropServices.Marshal.Copy(new IntPtr(list.ToInt64() + 8 + i * 532), gb, 0, 16);
                Guid g = new Guid(gb);
                if (WlanScan(h, ref g, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero) == 0) n++;
            }
        } finally { WlanFreeMemory(list); }
    } finally { WlanCloseHandle(h, IntPtr.Zero); }
    return n;
}
'@
        } catch { return $false }
    }
    try { return ([LoopSegments.WifiScanner]::ScanAll() -gt 0) } catch { return $false }
}

function Get-LoopSegmentsWifiState {
    # Connected profile, saved profiles (netsh lists them in Windows' priority order), SSIDs in range.
    $iface = (Invoke-LoopSegmentsNetsh wlan show interfaces) -join "`n"
    $current = if ($iface -match '(?m)^\s+Profile\s+:\s*(.+?)\s*$') { $Matches[1] } else { $null }
    $profiles = @((Invoke-LoopSegmentsNetsh wlan show profiles) | ForEach-Object { if ($_ -match 'All User Profile\s+:\s*(.+?)\s*$') { $Matches[1] } })
    $visible = @((Invoke-LoopSegmentsNetsh wlan show networks) | ForEach-Object { if ($_ -match '^SSID \d+\s+:\s*(.+?)\s*$') { $Matches[1] } })
    return [pscustomobject]@{ Current = $current; Profiles = $profiles; Visible = $visible }
}

function Get-LoopSegmentsPcIpv4OnSubnet {
    # This PC's IPv4 on HostIp's /PrefixLength (default /24), skipping VPN / virtual adapters; else $null.
    param(
        [Parameter(Mandatory = $true)][string] $HostIp,
        [int] $PrefixLength = 24
    )
    $skipAlias = '(?i)loopback|clash|meta|mihomo|wintun|wireguard|nord|mullvad|vpn|tap-windows|tun\b|vethernet|hyper-v|docker|wsl|virtualbox|vmware|localdevvpn|stosvpn|zerotier|hamachi|radmin'
    try { $target = [System.Net.IPAddress]::Parse($HostIp.Trim()).GetAddressBytes() } catch { return $null }
    if ($target.Length -ne 4) { return $null }
    # 64-bit math: PowerShell reads 0xFFFFFFFF as Int32 -1.
    $all = [uint64][uint32]::MaxValue
    $mask = if ($PrefixLength -le 0) { [uint64]0 } else { ($all -shl (32 - [Math]::Min(32, $PrefixLength))) -band $all }
    $toU32 = { param($b) ([uint64]$b[0] -shl 24) -bor ([uint64]$b[1] -shl 16) -bor ([uint64]$b[2] -shl 8) -bor [uint64]$b[3] }
    $t = & $toU32 $target
    $addrs = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {
        $_.IPAddress -and $_.IPAddress -notmatch '^(127\.|169\.254\.|198\.18\.)' -and
        -not ($_.InterfaceAlias -and $_.InterfaceAlias -match $skipAlias)
    }
    foreach ($a in @($addrs)) {
        $b = [System.Net.IPAddress]::Parse([string]$a.IPAddress).GetAddressBytes()
        if (((& $toU32 $b) -band $mask) -eq ($t -band $mask)) { return [string]$a.IPAddress }
    }
    return $null
}

function Connect-LoopSegmentsPcToSubnet {
    # Put this PC on the Wi-Fi that serves HostIp's subnet via a saved profile (netsh wlan connect).
    # Already there: returns the current profile without switching. Otherwise scans, then tries saved
    # profiles in range first (PerProfileSec each, enough for DHCP), then the rest (a scan can briefly
    # miss a restarting AP; OutOfRangeSec each). A connect that netsh refuses (not in the scan cache)
    # is retried after a rescan instead of waiting out the window. Returns the profile that worked,
    # or $null (no saved profile reaches that subnet).
    param(
        [Parameter(Mandatory = $true)][string] $HostIp,
        [int] $PrefixLength = 24,
        [int] $PerProfileSec = 25,
        [int] $OutOfRangeSec = 8,
        [string] $LogPrefix = '[wifi]'
    )
    if (Get-LoopSegmentsPcIpv4OnSubnet -HostIp $HostIp -PrefixLength $PrefixLength) { return (Get-LoopSegmentsWifiState).Current }
    if (Request-LoopSegmentsWifiScan) { Start-Sleep -Seconds 4 }
    $wifi = Get-LoopSegmentsWifiState
    $others = @($wifi.Profiles | Where-Object { $_ -ne $wifi.Current })
    $inRange = @($others | Where-Object { $wifi.Visible -contains $_ })
    $order = $inRange + @($others | Where-Object { $wifi.Visible -notcontains $_ })
    foreach ($p in $order) {
        $windowSec = if ($inRange -contains $p) { $PerProfileSec } else { $OutOfRangeSec }
        Write-Host "$LogPrefix Switching this PC's Wi-Fi to $p (want an IP on the $HostIp /$PrefixLength subnet)..."
        $until = (Get-Date).AddSeconds($windowSec)
        $accepted = $false
        $lastRefusal = $null
        while ((Get-Date) -lt $until) {
            if (-not $accepted) {
                $out = (Invoke-LoopSegmentsNetsh wlan connect "name=$p") -join ' '
                if ($out -match '(?i)completed successfully') {
                    $accepted = $true
                    # From here on the profile gets the full window: association + DHCP take a while.
                    $until = [datetime]::Now.AddSeconds([Math]::Max($PerProfileSec, ($until - [datetime]::Now).TotalSeconds))
                } else {
                    # Not in the scan cache (or no such profile): rescan, then try again.
                    $lastRefusal = $out.Trim()
                    [void](Request-LoopSegmentsWifiScan)
                    Start-Sleep -Seconds 3
                    continue
                }
            }
            Start-Sleep -Seconds 2
            $ip = Get-LoopSegmentsPcIpv4OnSubnet -HostIp $HostIp -PrefixLength $PrefixLength
            if ($ip) { Write-Host "$LogPrefix PC is on $p ($ip)." -ForegroundColor Green; return $p }
        }
        if (-not $accepted -and $lastRefusal) { Write-Host "$LogPrefix   netsh: $lastRefusal" -ForegroundColor DarkGray }
        elseif ($accepted) { Write-Host "$LogPrefix   $p connected but gave no IP on that subnet in $PerProfileSec s." -ForegroundColor DarkGray }
    }
    # Nothing reached it: go back to where the PC was.
    if ($wifi.Current) { [void](Invoke-LoopSegmentsNetsh wlan connect "name=$($wifi.Current)") }
    return $null
}

# ---- iPhone Personal Hotspot over Wi-Fi --------------------------------------------------------
# The PC joins the iPhone's hotspot Wi-Fi instead of the USB tether ("Apple Mobile Device Ethernet"):
# after the iPhone re-enumerates (a re-Trust prompt, a replug) that USB link often stays
# "Disconnected" even with Hotspot on, while the hotspot over Wi-Fi works. The iPhone is 172.20.10.1
# on both. The hotspot's SSID is the iPhone's name, so the saved Windows profile
# has that name too ("Name's iPhone"); iOS writes it with a curly apostrophe (U+2019), which is why names are compared
# through ConvertTo-LoopSegmentsWifiNameKey. Never type U+2019 into a string literal here:
# PowerShell takes it as a single-quote delimiter.

function ConvertTo-LoopSegmentsWifiNameKey {
    # Compare form of an iPhone / Wi-Fi name: curly quotes (U+2018, U+2019) as ', trimmed, case-folded,
    # and without a trailing " (2)" that Windows adds to a second profile of the same name.
    param([string] $Name)
    $s = ([string]$Name) -replace '[‘’]', "'"
    $s = $s -replace '\s*\(\d+\)\s*$', ''
    return $s.Trim().ToLowerInvariant()
}

function Get-LoopSegmentsUsbIphoneNames {
    # DeviceName of each USB iPhone per usbmuxd (pymobiledevice3 usbmux list). Empty when no phone,
    # or the phone is locked / not trusted (usbmux list then answers []), or Python is missing.
    # Uses Get-LoopSegmentsPythonRuntime when it is loaded (lib\Get-LoopSegmentsPython.ps1),
    # else py -3.12. A wedged Apple Mobile Device Service hangs usbmux list: stopped after -TimeoutSec.
    param([int] $TimeoutSec = 20)
    $exe = 'py'; $prefix = @('-3.12')
    if (Get-Command Get-LoopSegmentsPythonRuntime -ErrorAction SilentlyContinue) {
        try {
            $rt = Get-LoopSegmentsPythonRuntime -RequirePymobiledevice3
            if ($rt) { $exe = [string]$rt.Exe; $prefix = @($rt.Prefix) }
        } catch {}
    }
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $exe
    foreach ($a in @($prefix) + @('-m', 'pymobiledevice3', 'usbmux', 'list')) { if ($a) { $psi.ArgumentList.Add([string]$a) } }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.Environment['PYTHONIOENCODING'] = 'utf-8'
    $p = $null
    try { $p = [System.Diagnostics.Process]::Start($psi) } catch { return @() }
    try {
        # Read both pipes at once: a full stderr pipe would otherwise stall the process.
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $errTask = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit([Math]::Max(1, $TimeoutSec) * 1000)) {
            try { $p.Kill($true) } catch {}
            return @()
        }
        [void]$errTask.Wait(2000)
        $devices = @()
        try { $devices = @($outTask.Result | ConvertFrom-Json) } catch { $devices = @() }
        return @($devices | Where-Object { $_ -and [string]$_.ConnectionType -eq 'USB' -and $_.PSObject.Properties['DeviceName'] -and $_.DeviceName } |
                ForEach-Object { [string]$_.DeviceName } | Select-Object -Unique)
    } finally { $p.Dispose() }
}

function Get-LoopSegmentsIphoneWifiProfiles {
    # Saved Wi-Fi profiles that are the iPhone's hotspot: first those named like a USB iPhone
    # (-DeviceNames, from usbmux), else those whose name contains -NameMatch (setting
    # pcWifiIphoneHotspot, default 'iPhone'). Empty -NameMatch = no fallback.
    param(
        [string[]] $Profiles = @(),
        [string[]] $DeviceNames = @(),
        [string] $NameMatch = 'iPhone'
    )
    $names = @($DeviceNames | Where-Object { $_ } | ForEach-Object { ConvertTo-LoopSegmentsWifiNameKey $_ })
    $byName = @($Profiles | Where-Object { $_ -and $names -contains (ConvertTo-LoopSegmentsWifiNameKey $_) })
    if ($byName.Count -gt 0) { return $byName }
    $m = ([string]$NameMatch).Trim()
    if (-not $m) { return @() }
    $key = ConvertTo-LoopSegmentsWifiNameKey $m
    return @($Profiles | Where-Object { $_ -and (ConvertTo-LoopSegmentsWifiNameKey $_).Contains($key) })
}

function Get-LoopSegmentsWifiIpv4 {
    # IPv4 of this PC's Wi-Fi interface(s) (netsh's interface names; not 169.254.x), else @().
    $iface = Invoke-LoopSegmentsNetsh wlan show interfaces
    $aliases = @($iface | ForEach-Object { if ($_ -match '^\s+Name\s+:\s*(.+?)\s*$') { $Matches[1] } })
    $ips = @()
    foreach ($a in $aliases) {
        $ips += @(Get-NetIPAddress -InterfaceAlias $a -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { $_.IPAddress -and $_.IPAddress -notlike '169.254.*' } | ForEach-Object { [string]$_.IPAddress })
    }
    return @($ips)
}

function Test-LoopSegmentsIphoneHotspotIp {
    # True for an address on the iPhone hotspot network, 172.20.10.0/28 (the iPhone is .1).
    param([string] $Ip)
    return ([string]$Ip -match '^172\.20\.10\.(\d{1,3})$' -and [int]$Matches[1] -le 15)
}

function Get-LoopSegmentsPcIphoneHotspotState {
    # Whether this PC is on the iPhone hotspot: over Wi-Fi (Wifi*), or over the USB tether (Usb*).
    # { WifiIp; WifiProfile; UsbUp; UsbIp; Any }.
    $wifiIp = @(Get-LoopSegmentsWifiIpv4 | Where-Object { Test-LoopSegmentsIphoneHotspotIp $_ }) | Select-Object -First 1
    $wifiProfile = if ($wifiIp) { (Get-LoopSegmentsWifiState).Current } else { $null }
    $usbIp = $null
    $usbUp = $false
    $ad = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -like 'Apple Mobile Device Ethernet*' -and $_.Status -eq 'Up' } | Select-Object -First 1
    if ($ad) {
        $usbUp = $true
        $usbIp = @(Get-NetIPAddress -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { Test-LoopSegmentsIphoneHotspotIp ([string]$_.IPAddress) } | ForEach-Object { [string]$_.IPAddress }) | Select-Object -First 1
    }
    [pscustomobject]@{
        WifiIp      = $(if ($wifiIp) { [string]$wifiIp } else { '' })
        WifiProfile = $(if ($wifiProfile) { [string]$wifiProfile } else { '' })
        UsbUp       = $usbUp
        UsbIp       = $(if ($usbIp) { [string]$usbIp } else { '' })
        Any         = [bool]($wifiIp -or $usbUp)
    }
}

function Connect-LoopSegmentsPcWifiToIphone {
    # Put this PC's Wi-Fi on the iPhone's Personal Hotspot once its SSID is in range. In range is the
    # proof that Hotspot really is on (a carrier may block it), so this never joins a dead network.
    # Scans (WlanScan) every few seconds for up to -InRangeWaitSec (0 = one scan) for one of the
    # hotspot profiles (Get-LoopSegmentsIphoneWifiProfiles), then netsh wlan connect and up to
    # -WaitSec for a 172.20.10.x IPv4 on the Wi-Fi. A failed join goes back to the Wi-Fi the PC was on.
    # Returns { Profile; Ip; Already; InRange; Profiles; Message }: Ip '' = not on the hotspot.
    param(
        [string[]] $DeviceNames = @(),
        [string] $NameMatch = 'iPhone',
        [int] $InRangeWaitSec = 0,
        [int] $WaitSec = 20,
        [scriptblock] $Log = $null
    )
    $say = { param($m, $c) if ($Log) { & $Log $m $c } }
    $res = [pscustomobject]@{ Profile = ''; Ip = ''; Already = $false; InRange = $false; Profiles = @(); Message = '' }
    $w = Get-LoopSegmentsWifiState
    $mine = @(Get-LoopSegmentsIphoneWifiProfiles -Profiles $w.Profiles -DeviceNames $DeviceNames -NameMatch $NameMatch)
    $res.Profiles = $mine
    if ($mine.Count -eq 0) {
        $res.Message = "no saved Wi-Fi profile for the iPhone hotspot (iPhone name: $(if (@($DeviceNames).Count) { $DeviceNames -join ', ' } else { 'unknown: usbmux list empty' }); name match '$NameMatch'). Join the iPhone's hotspot once in Windows Wi-Fi so the profile is saved."
        return $res
    }
    $ip = @(Get-LoopSegmentsWifiIpv4 | Where-Object { Test-LoopSegmentsIphoneHotspotIp $_ }) | Select-Object -First 1
    if ($w.Current -and $mine -contains $w.Current -and $ip) {
        $res.Profile = [string]$w.Current; $res.Ip = [string]$ip; $res.Already = $true; $res.InRange = $true
        return $res
    }
    $until = (Get-Date).AddSeconds([Math]::Max(0, $InRangeWaitSec))
    $inRange = @()
    $shown = $false
    while ($true) {
        if (Request-LoopSegmentsWifiScan) { Start-Sleep -Seconds 3 }
        $vis = @((Get-LoopSegmentsWifiState).Visible | ForEach-Object { ConvertTo-LoopSegmentsWifiNameKey $_ })
        $inRange = @($mine | Where-Object { $vis -contains (ConvertTo-LoopSegmentsWifiNameKey $_) })
        if ($inRange.Count -gt 0 -or (Get-Date) -ge $until) { break }
        if (-not $shown) { & $say "Waiting up to ${InRangeWaitSec}s for the iPhone hotspot ('$($mine -join "', '")') to be in range..." 'DarkGray'; $shown = $true }
        Start-Sleep -Seconds 2
    }
    if ($inRange.Count -eq 0) {
        $res.Message = "iPhone hotspot '$($mine -join "', '")' not in range (Personal Hotspot off, or the iPhone stopped advertising it)."
        return $res
    }
    $res.InRange = $true
    $before = $w.Current
    foreach ($p in $inRange) {
        & $say "Connecting Wi-Fi to iPhone hotspot '$p' (up to ${WaitSec}s for a 172.20.10.x address)..." 'Gray'
        $out = (Invoke-LoopSegmentsNetsh wlan connect "name=$p") -join ' '
        if ($out -notmatch '(?i)completed successfully') {
            # Just dropped out of the scan cache: one rescan and retry.
            [void](Request-LoopSegmentsWifiScan); Start-Sleep -Seconds 3
            $out = (Invoke-LoopSegmentsNetsh wlan connect "name=$p") -join ' '
            if ($out -notmatch '(?i)completed successfully') { & $say "  netsh: $($out.Trim())" 'DarkGray'; continue }
        }
        $deadline = (Get-Date).AddSeconds([Math]::Max(5, $WaitSec))
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Seconds 2
            $ip = @(Get-LoopSegmentsWifiIpv4 | Where-Object { Test-LoopSegmentsIphoneHotspotIp $_ }) | Select-Object -First 1
            if ($ip) { $res.Profile = [string]$p; $res.Ip = [string]$ip; return $res }
        }
        & $say "  '$p' connected but gave no 172.20.10.x address in ${WaitSec}s." 'DarkGray'
    }
    if ($before -and $mine -notcontains $before) {
        & $say "Going back to Wi-Fi '$before'." 'DarkGray'
        [void](Invoke-LoopSegmentsNetsh wlan connect "name=$before")
    }
    $res.Message = "joining the iPhone hotspot Wi-Fi '$($inRange -join "', '")' gave no 172.20.10.x address."
    return $res
}
