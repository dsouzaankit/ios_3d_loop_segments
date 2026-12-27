param(
    [string]$LogFile = $(Join-Path $PSScriptRoot "rest.log"),
    [int]$Port = 18765,
    [int]$CompanionPid = 0
)

$ErrorActionPreference = "Stop"
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $LogFile) | Out-Null

function Write-LogLine([string]$Line) {
    try {
        Add-Content -LiteralPath $LogFile -Value $Line -Encoding utf8 -ErrorAction Stop
    } catch {
        # pCloud Drive can briefly lock rest.log; never take down the sink for that.
    }
}

if (-not ('CompanionNativeFocus' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class CompanionNativeFocus {
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
    [DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(int dwProcessId);
    [DllImport("user32.dll")] public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
    [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
    public static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
    public static readonly IntPtr HWND_NOTOPMOST = new IntPtr(-2);
    public const uint SWP_NOSIZE = 0x0001;
    public const uint SWP_NOMOVE = 0x0002;
    public const uint SWP_SHOWWINDOW = 0x0040;
    public const int SW_RESTORE = 9;
    public const int SW_SHOW = 5;
    public const int ASFW_ANY = -1;
    public const byte VK_MENU = 0x12;
    public const uint KEYEVENTF_KEYUP = 2;
}
"@
}

function Get-CompanionConsoleHandle {
    param([int]$ProcessId)
    if ($ProcessId -le 0) { return [IntPtr]::Zero }
    try {
        $proc = Get-Process -Id $ProcessId -ErrorAction Stop
        if ($proc.MainWindowHandle -ne [IntPtr]::Zero) {
            return $proc.MainWindowHandle
        }
        $parentId = $null
        try {
            $parentId = (Get-CimInstance Win32_Process -Filter "ProcessId=$ProcessId" -ErrorAction SilentlyContinue).ParentProcessId
        } catch {}
        if ($parentId) {
            $parent = Get-Process -Id $parentId -ErrorAction SilentlyContinue
            if ($parent -and $parent.MainWindowHandle -ne [IntPtr]::Zero) {
                return $parent.MainWindowHandle
            }
        }
    } catch {}
    return [IntPtr]::Zero
}

function Show-HwndForeground {
    param([IntPtr]$Hwnd)
    if ($Hwnd -eq [IntPtr]::Zero) { return $false }
    try {
        [void][CompanionNativeFocus]::AllowSetForegroundWindow([CompanionNativeFocus]::ASFW_ANY)
        if ([CompanionNativeFocus]::IsIconic($Hwnd)) {
            [void][CompanionNativeFocus]::ShowWindow($Hwnd, [CompanionNativeFocus]::SW_RESTORE)
        } else {
            [void][CompanionNativeFocus]::ShowWindow($Hwnd, [CompanionNativeFocus]::SW_SHOW)
        }
        # Chromium popup still owns foreground — SetForegroundWindow alone is blocked.
        # TOPMOST flip forces the Explorer window above Chromium without needing input focus rights.
        $flags = [CompanionNativeFocus]::SWP_NOMOVE -bor [CompanionNativeFocus]::SWP_NOSIZE -bor [CompanionNativeFocus]::SWP_SHOWWINDOW
        [void][CompanionNativeFocus]::SetWindowPos(
            $Hwnd,
            [CompanionNativeFocus]::HWND_TOPMOST,
            0, 0, 0, 0,
            $flags
        )
        [void][CompanionNativeFocus]::BringWindowToTop($Hwnd)
        [CompanionNativeFocus]::keybd_event([CompanionNativeFocus]::VK_MENU, 0, 0, [UIntPtr]::Zero)
        [CompanionNativeFocus]::keybd_event([CompanionNativeFocus]::VK_MENU, 0, [CompanionNativeFocus]::KEYEVENTF_KEYUP, [UIntPtr]::Zero)
        $fg = [CompanionNativeFocus]::GetForegroundWindow()
        $fgPid = [uint32]0
        $fgTid = [CompanionNativeFocus]::GetWindowThreadProcessId($fg, [ref]$fgPid)
        $thisTid = [CompanionNativeFocus]::GetCurrentThreadId()
        if ($fgTid -ne 0 -and $fgTid -ne $thisTid) {
            [void][CompanionNativeFocus]::AttachThreadInput($thisTid, $fgTid, $true)
            [void][CompanionNativeFocus]::SetForegroundWindow($Hwnd)
            [void][CompanionNativeFocus]::AttachThreadInput($thisTid, $fgTid, $false)
        } else {
            [void][CompanionNativeFocus]::SetForegroundWindow($Hwnd)
        }
        [void][CompanionNativeFocus]::SetWindowPos(
            $Hwnd,
            [CompanionNativeFocus]::HWND_NOTOPMOST,
            0, 0, 0, 0,
            $flags
        )
        return $true
    } catch {
        return $false
    }
}

function Show-CompanionConsole {
    $hwnd = Get-CompanionConsoleHandle -ProcessId $CompanionPid
    if ($hwnd -eq [IntPtr]::Zero) {
        return $false
    }
    $ok = Show-HwndForeground -Hwnd $hwnd
    try {
        [void](New-Object -ComObject WScript.Shell).AppActivate($CompanionPid)
    } catch {}
    return $ok
}

# Stop previous sinks (same script) so the port is free.
Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe' OR Name = 'pwsh.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and $_.CommandLine -like '*_rest_log_sink.ps1*' -and $_.ProcessId -ne $PID } |
    ForEach-Object {
        try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch {}
    }
Start-Sleep -Milliseconds 300

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
try {
    $listener.Start()
} catch {
    Write-LogLine "$(Get-Date -Format o) SINK_START_FAILED $_"
    exit 1
}

Write-LogLine "$(Get-Date -Format o) SINK_LISTENING http://127.0.0.1:$Port/ -> $LogFile"

function Read-HttpRequest {
    param([System.Net.Sockets.TcpClient]$Client)

    $stream = $Client.GetStream()
    $stream.ReadTimeout = 30000
    $buffer = New-Object byte[] 65536
    $ms = New-Object System.IO.MemoryStream
    while ($true) {
        $read = $stream.Read($buffer, 0, $buffer.Length)
        if ($read -le 0) { break }
        $ms.Write($buffer, 0, $read)
        $text = [Text.Encoding]::UTF8.GetString($ms.ToArray())
        $headerEnd = $text.IndexOf("`r`n`r`n")
        if ($headerEnd -lt 0) { continue }
        $headerText = $text.Substring(0, $headerEnd)
        $bodyStart = $headerEnd + 4
        $contentLength = 0
        foreach ($line in ($headerText -split "`r`n")) {
            if ($line -match '^(?i)Content-Length:\s*(\d+)\s*$') {
                $contentLength = [int]$Matches[1]
            }
        }
        $bodyBytesSoFar = $ms.Length - $bodyStart
        while ($bodyBytesSoFar -lt $contentLength) {
            $read = $stream.Read($buffer, 0, $buffer.Length)
            if ($read -le 0) { break }
            $ms.Write($buffer, 0, $read)
            $bodyBytesSoFar = $ms.Length - $bodyStart
        }
        $all = $ms.ToArray()
        $body = ""
        if ($contentLength -gt 0 -and $all.Length -ge ($bodyStart + $contentLength)) {
            $body = [Text.Encoding]::UTF8.GetString($all, $bodyStart, $contentLength)
        } elseif ($all.Length -gt $bodyStart) {
            $body = [Text.Encoding]::UTF8.GetString($all, $bodyStart, $all.Length - $bodyStart)
        }
        $requestLine = ($headerText -split "`r`n")[0]
        return [pscustomobject]@{
            RequestLine = $requestLine
            HeaderText  = $headerText
            Body        = $body
            Stream      = $stream
        }
    }
    return $null
}

function Write-HttpResponse {
    param(
        [System.IO.Stream]$Stream,
        [int]$StatusCode,
        [string]$Body
    )
    $reason = switch ($StatusCode) {
        200 { "OK" }
        400 { "Bad Request" }
        404 { "Not Found" }
        502 { "Bad Gateway" }
        503 { "Service Unavailable" }
        default { "Error" }
    }
    $payload = [Text.Encoding]::UTF8.GetBytes($Body)
    $header = "HTTP/1.1 $StatusCode $reason`r`nContent-Type: application/json`r`nContent-Length: $($payload.Length)`r`nConnection: close`r`n`r`n"
    $headerBytes = [Text.Encoding]::ASCII.GetBytes($header)
    $Stream.Write($headerBytes, 0, $headerBytes.Length)
    $Stream.Write($payload, 0, $payload.Length)
    $Stream.Flush()
}

function Test-IsPrivateLanHttpUrl {
    param([string]$Url)
    try {
        $u = [Uri]$Url
    } catch {
        return $false
    }
    if ($u.Scheme -ne 'http') { return $false }
    $h = $u.Host
    if ([string]::IsNullOrWhiteSpace($h)) { return $false }
    if ($h -eq '127.0.0.1' -or $h -eq 'localhost' -or $h -eq '::1') { return $false }
    if ($h -match '^10\.\d{1,3}\.\d{1,3}\.\d{1,3}$') { return $true }
    if ($h -match '^192\.168\.\d{1,3}\.\d{1,3}$') { return $true }
    if ($h -match '^172\.(1[6-9]|2[0-9]|3[0-1])\.\d{1,3}\.\d{1,3}$') { return $true }
    return $false
}

function Get-PCloudDriveRoot {
    $candidates = [System.Collections.Generic.List[string]]::new()

    try {
        $sync = [string](Get-ItemProperty -Path 'HKCU:\SOFTWARE\pCloud' -Name 'SyncDrive' -ErrorAction Stop).SyncDrive
        if (-not [string]::IsNullOrWhiteSpace($sync)) {
            $candidates.Add($sync.Trim())
        }
    } catch {}

    try {
        Get-CimInstance Win32_LogicalDisk -ErrorAction SilentlyContinue |
            Where-Object { $_.VolumeName -match '(?i)pcloud' -and $_.DeviceID -match '^[A-Za-z]:$' } |
            ForEach-Object { [void]$candidates.Add("$($_.DeviceID)\") }
    } catch {}

    foreach ($raw in $candidates) {
        $root = $raw
        if ($root -match '^([A-Za-z]):\\?$') {
            $root = "$($Matches[1].ToUpperInvariant()):\"
        } elseif ($root -match '^([A-Za-z]):\\') {
            $root = "$($Matches[1].ToUpperInvariant()):\"
        } else {
            continue
        }
        if (Test-Path -LiteralPath $root) {
            return ([System.IO.Path]::GetFullPath($root).TrimEnd('\') + '\')
        }
    }

    throw "pCloud Drive is not mounted (HKCU:\SOFTWARE\pCloud SyncDrive / volume label 'pCloud Drive')"
}

function ConvertTo-PCloudExplorerTarget {
    param(
        [string]$FolderPath,
        [string]$Relative,
        [string]$FileName,
        [string]$DriveRoot
    )
    $parts = @()
    $rel = $Relative
    if ([string]::IsNullOrWhiteSpace($rel)) {
        $rel = [string]$FolderPath
    }
    $rel = $rel -replace '/', '\'
    foreach ($seg in ($rel -split '\\')) {
        $s = $seg.Trim()
        if ([string]::IsNullOrWhiteSpace($s) -or $s -eq '.') { continue }
        if ($s -eq '..') { throw "path must not contain .." }
        if ($s -match '[:*?"<>|]') { throw "invalid path segment" }
        if ($parts.Count -eq 0 -and $s -match '^(?i)all files$') { continue }
        $parts += $s
    }
    $rootFull = [System.IO.Path]::GetFullPath($DriveRoot)
    if (-not $rootFull.EndsWith('\')) { $rootFull += '\' }
    $folderFull = $rootFull
    if ($parts.Count -gt 0) {
        $folderFull = [System.IO.Path]::GetFullPath((Join-Path $rootFull ($parts -join '\')))
    }
    if (-not $folderFull.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "path is outside the pCloud drive"
    }
    $fileFull = $null
    $leaf = [string]$FileName
    if (-not [string]::IsNullOrWhiteSpace($leaf) -and $leaf -notmatch '[\\/:*?"<>|]') {
        $fileFull = [System.IO.Path]::GetFullPath((Join-Path $folderFull $leaf))
        if (-not $fileFull.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
            $fileFull = $null
        }
    }
    $open = $folderFull
    $select = $false
    if ($fileFull -and (Test-Path -LiteralPath $fileFull)) {
        $open = $fileFull
        $select = $true
    } else {
        $probe = $folderFull
        while ($probe.Length -ge $rootFull.Length) {
            if (Test-Path -LiteralPath $probe) { break }
            $parent = Split-Path -Parent $probe
            if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $probe) { break }
            $probe = $parent
        }
        if (-not (Test-Path -LiteralPath $probe)) {
            throw "folder is not on pCloud Drive ($DriveRoot) (not synced?): $folderFull"
        }
        $open = $probe
    }
    return @{
        path   = $open
        select = $select
        mapped = $folderFull
    }
}

# Select (and focus) one item in an open Explorer window without opening another
# (/select always spawns a new window). SVSI_SELECT|DESELECTOTHERS|ENSUREVISIBLE|FOCUSED = 29.
function Select-ExplorerWindowItem {
    param($Window, [string]$ItemPath)
    try {
        $item = $Window.Document.Folder.ParseName([System.IO.Path]::GetFileName($ItemPath))
        if ($null -eq $item) { return $false }
        $Window.Document.SelectItem($item, 29)
        return $true
    } catch {
        return $false
    }
}

function Get-ExplorerWindowForPath {
    param([string]$FolderPath)
    $want = [System.IO.Path]::GetFullPath($FolderPath).TrimEnd('\').ToLowerInvariant()
    try {
        $shell = New-Object -ComObject Shell.Application
        foreach ($win in @($shell.Windows())) {
            try {
                $loc = $null
                try { $loc = [string]$win.Document.Folder.Self.Path } catch {}
                if ([string]::IsNullOrWhiteSpace($loc)) {
                    try {
                        $url = [string]$win.LocationURL
                        if ($url -match '^file:///') {
                            $loc = [Uri]::UnescapeDataString($url.Substring(8) -replace '/', '\')
                        }
                    } catch {}
                }
                if ([string]::IsNullOrWhiteSpace($loc)) { continue }
                $have = [System.IO.Path]::GetFullPath($loc).TrimEnd('\').ToLowerInvariant()
                if ($have -eq $want) {
                    return $win
                }
            } catch {}
        }
    } catch {}
    return $null
}

function Start-ExplorerAt {
    # -QuietIfOpen: a window already showing the folder only gets the selection, not focus
    # (repeat Ctrl+L writes must not pull Explorer over the browser every time).
    param([string]$Path, [bool]$Select, [switch]$QuietIfOpen)
    $explorer = Join-Path $env:WINDIR 'explorer.exe'
    $folderForWindow = $Path
    $selectPath = $null
    if ($Select -and (Test-Path -LiteralPath $Path -PathType Leaf)) {
        $folderForWindow = Split-Path -Parent $Path
        $selectPath = $Path
    }

    # Folder already open → select the item in that window and foreground it
    # (/select always spawns another Explorer window).
    $existingWin = Get-ExplorerWindowForPath -FolderPath $folderForWindow
    if ($null -ne $existingWin) {
        if ($selectPath) { [void](Select-ExplorerWindowItem -Window $existingWin -ItemPath $selectPath) }
        if ($QuietIfOpen) { return 'selected' }
        $existing = [IntPtr]::Zero
        try { $existing = [IntPtr]$existingWin.HWND } catch {}
        if ($existing -ne [IntPtr]::Zero) { [void](Show-HwndForeground -Hwnd $existing) }
        return
    }

    try {
        if ($selectPath) {
            Start-Process -FilePath $explorer -ArgumentList @("/select,`"$selectPath`"")
        } else {
            # ShellExecute on the folder path (not explorer.exe args) — more reliable
            # than explorer.exe <path> / Shell.Open when Chromium still owns focus.
            Start-Process -FilePath $folderForWindow
        }
    } catch {
        if ($selectPath) {
            Start-Process -FilePath $explorer -ArgumentList @("/select,`"$selectPath`"")
        } else {
            try {
                (New-Object -ComObject Shell.Application).Open($folderForWindow)
            } catch {
                Start-Process -FilePath $explorer -ArgumentList @("/root,`"$folderForWindow`"")
            }
        }
    }

    $hwnd = [IntPtr]::Zero
    $newWin = $null
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 125
        $newWin = Get-ExplorerWindowForPath -FolderPath $folderForWindow
        if ($null -ne $newWin) {
            try { $hwnd = [IntPtr]$newWin.HWND } catch {}
            if ($hwnd -ne [IntPtr]::Zero) { break }
        }
    }
    if ($selectPath -and $null -ne $newWin) {
        # /select can land on another item while the new window is still loading; set it
        # explicitly once the view is up (retry briefly: Document is null until it is).
        for ($j = 0; $j -lt 8; $j++) {
            if (Select-ExplorerWindowItem -Window $newWin -ItemPath $selectPath) { break }
            Start-Sleep -Milliseconds 150
        }
    }
    if ($hwnd -ne [IntPtr]::Zero) {
        [void](Show-HwndForeground -Hwnd $hwnd)
        # Chromium may reclaim focus when the popup paints the result — nudge again.
        Start-Sleep -Milliseconds 200
        [void](Show-HwndForeground -Hwnd $hwnd)
    } else {
        try {
            $leaf = Split-Path -Leaf $folderForWindow
            if ($leaf) {
                [void](New-Object -ComObject WScript.Shell).AppActivate($leaf)
            }
        } catch {}
    }
}

# Clash TUN often black-holes Chromium SW fetch to RFC1918. This relay uses WinHTTP
# with an empty proxy so phone LAN stays DIRECT even when TUN is on.
function Invoke-PhoneLanRelay {
    param([string]$JsonBody)

    $obj = $JsonBody | ConvertFrom-Json
    $targetUrl = [string]$obj.url
    if (-not (Test-IsPrivateLanHttpUrl $targetUrl)) {
        return @{ ok = $false; status = 400; body = 'url must be http:// to a private LAN IP' }
    }
    $method = [string]$obj.method
    if ([string]::IsNullOrWhiteSpace($method)) { $method = 'GET' }
    $timeoutMs = 10000
    if ($null -ne $obj.timeoutMs -and [int]$obj.timeoutMs -gt 0) {
        $timeoutMs = [Math]::Min(60000, [int]$obj.timeoutMs)
    }

    $req = [System.Net.HttpWebRequest]::Create($targetUrl)
    $req.Method = $method.ToUpperInvariant()
    $req.Timeout = $timeoutMs
    $req.ReadWriteTimeout = $timeoutMs
    $req.Proxy = [System.Net.GlobalProxySelection]::GetEmptyWebProxy()
    $req.KeepAlive = $false

    if ($null -ne $obj.headers) {
        foreach ($p in $obj.headers.PSObject.Properties) {
            $name = [string]$p.Name
            $val = [string]$p.Value
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            if ($name -match '(?i)^Content-Type$') {
                $req.ContentType = $val
            } elseif ($name -match '(?i)^Accept$') {
                $req.Accept = $val
            } elseif ($name -match '(?i)^User-Agent$') {
                $req.UserAgent = $val
            } else {
                try { [void]$req.Headers.Add($name, $val) } catch {}
            }
        }
    }

    $bodyText = $null
    if ($null -ne $obj.body) {
        if ($obj.body -is [string]) {
            $bodyText = [string]$obj.body
        } else {
            $bodyText = ($obj.body | ConvertTo-Json -Compress -Depth 20)
        }
    }
    if ($req.Method -ne 'GET' -and $req.Method -ne 'HEAD' -and $null -ne $bodyText) {
        $bytes = [Text.Encoding]::UTF8.GetBytes($bodyText)
        $req.ContentLength = $bytes.Length
        if ([string]::IsNullOrWhiteSpace($req.ContentType)) {
            $req.ContentType = 'application/json; charset=utf-8'
        }
        $reqStream = $req.GetRequestStream()
        try {
            $reqStream.Write($bytes, 0, $bytes.Length)
        } finally {
            $reqStream.Close()
        }
    }

    $resp = $null
    try {
        $resp = $req.GetResponse()
        $status = [int]$resp.StatusCode
        $reader = New-Object System.IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
        try {
            $respBody = $reader.ReadToEnd()
        } finally {
            $reader.Close()
        }
        return @{ ok = $true; status = $status; body = $respBody; via = 'direct-relay' }
    } catch [System.Net.WebException] {
        $ex = $_.Exception
        if ($null -ne $ex.Response) {
            $errResp = $ex.Response
            $status = [int]$errResp.StatusCode
            $reader = New-Object System.IO.StreamReader($errResp.GetResponseStream(), [Text.Encoding]::UTF8)
            try {
                $respBody = $reader.ReadToEnd()
            } finally {
                $reader.Close()
            }
            return @{ ok = $true; status = $status; body = $respBody; via = 'direct-relay' }
        }
        return @{ ok = $false; status = 502; body = "relay fetch failed: $($ex.Message)"; via = 'direct-relay' }
    } finally {
        if ($null -ne $resp) {
            try { $resp.Close() } catch {}
            try { $resp.Dispose() } catch {}
        }
    }
}

function Get-WebCompanionMediaListFilePath {
    $envPath = [string]$env:WEB_COMPANION_MEDIA_LIST
    if (-not [string]::IsNullOrWhiteSpace($envPath)) {
        return [System.IO.Path]::GetFullPath($envPath.Trim())
    }
    $configPath = Join-Path $PSScriptRoot 'lan_config.json'
    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        try {
            $cfg = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $fromCfg = [string]$cfg.webCompanionMediaListFile
            if (-not [string]::IsNullOrWhiteSpace($fromCfg)) {
                return [System.IO.Path]::GetFullPath($fromCfg.Trim())
            }
        } catch {}
    }
    # Throws "pCloud Drive is not mounted" when there is none.
    $driveRoot = Get-PCloudDriveRoot
    return [System.IO.Path]::GetFullPath((Join-Path $driveRoot 'p_cld_media\web_compann_plst\media_files.txt'))
}

function Get-WebCompanionMediaListMax {
    # Append-only until the list would pass this many paths; then the next write overwrites.
    # Env WEB_COMPANION_MEDIA_LIST_MAX, else loop-segments-windows.json webCompanionMediaListMax, else 20.
    $default = 20
    $raw = [string]$env:WEB_COMPANION_MEDIA_LIST_MAX
    if ([string]::IsNullOrWhiteSpace($raw) -and -not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        try {
            $settingsPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'loop-segments-windows.json'
            if (Test-Path -LiteralPath $settingsPath -PathType Leaf) {
                $cfg = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($null -ne $cfg.webCompanionMediaListMax) { $raw = [string]$cfg.webCompanionMediaListMax }
            }
        } catch {}
    }
    $n = 0
    if ([int]::TryParse(([string]$raw).Trim(), [ref]$n) -and $n -ge 1) { return $n }
    return $default
}

function Test-BatchVideoLeafName {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    return $Name -match '\.(?i)(mp4|wmv|ts|mkv)$'
}

function Resolve-PCloudDriveMappedFolderFull {
    param(
        [string]$DriveRoot,
        [string[]]$RelativeParts
    )
    $rootFull = [System.IO.Path]::GetFullPath($DriveRoot)
    if (-not $rootFull.EndsWith('\')) { $rootFull += '\' }
    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($seg in @($RelativeParts)) {
        $s = ([string]$seg).Trim()
        if ([string]::IsNullOrWhiteSpace($s) -or $s -eq '.') { continue }
        if ($s -eq '..') { throw "path must not contain .." }
        if ($s -match '[:*?"<>|]') { throw "invalid path segment: $s" }
        if ($parts.Count -eq 0 -and $s -match '^(?i)all files$') { continue }
        [void]$parts.Add($s)
    }
    $folderFull = $rootFull
    if ($parts.Count -gt 0) {
        $folderFull = [System.IO.Path]::GetFullPath((Join-Path $rootFull ($parts -join '\')))
    }
    if (-not $folderFull.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "path is outside the pCloud drive"
    }
    return $folderFull
}

function Convert-PCloudLogicalPathToDriveFilePath {
    param(
        [string]$LogicalPath,
        [string]$DriveRoot
    )
    if ([string]::IsNullOrWhiteSpace($LogicalPath)) { return $null }
    $parts = @(
        (($LogicalPath -replace '\\', '/') -split '/') |
            ForEach-Object { $_.Trim() } |
            Where-Object { $_ }
    )
    if ($parts.Count -lt 1) { return $null }
    $fileName = $parts[$parts.Count - 1]
    $folderParts = @()
    if ($parts.Count -gt 1) {
        $folderParts = $parts[0..($parts.Count - 2)]
    }
    $folderFull = Resolve-PCloudDriveMappedFolderFull -DriveRoot $DriveRoot -RelativeParts $folderParts
    return [System.IO.Path]::GetFullPath((Join-Path $folderFull $fileName))
}

function Resolve-PCloudDriveFullFilePath {
    param(
        [string]$FolderPath,
        [string]$FileName,
        [string]$DriveRoot,
        [string]$PcloudPath = ''
    )
    if (-not [string]::IsNullOrWhiteSpace($PcloudPath)) {
        return Convert-PCloudLogicalPathToDriveFilePath -LogicalPath $PcloudPath -DriveRoot $DriveRoot
    }
    if ([string]::IsNullOrWhiteSpace($FileName)) { return $null }
    $folderParts = @(
        (($FolderPath -replace '\\', '/') -split '/') |
            ForEach-Object { $_.Trim() } |
            Where-Object { $_ }
    )
    $folderFull = Resolve-PCloudDriveMappedFolderFull -DriveRoot $DriveRoot -RelativeParts $folderParts
    return [System.IO.Path]::GetFullPath((Join-Path $folderFull $FileName))
}

function Write-WebCompanionHybridMediaList {
    param($JsonBody)
    $obj = if ([string]::IsNullOrWhiteSpace($JsonBody)) { [pscustomobject]@{} } else { $JsonBody | ConvertFrom-Json }
    $driveRoot = Get-PCloudDriveRoot
    $outFile = Get-WebCompanionMediaListFilePath
    $paths = [System.Collections.Generic.List[string]]::new()
    $skippedNonVideo = 0
    $missingOnDisk = 0
    $errors = [System.Collections.Generic.List[string]]::new()

    # @($null).Count is 1 in PowerShell — only use paths when the JSON key exists and has values.
    $rawPaths = @()
    if ($null -ne $obj.paths) {
        $rawPaths = @($obj.paths) | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) }
    }
    if ($rawPaths.Count -gt 0) {
        foreach ($p in $rawPaths) {
            $full = [string]$p
            if ([string]::IsNullOrWhiteSpace($full)) { continue }
            try { $full = [System.IO.Path]::GetFullPath($full.Trim()) } catch { continue }
            $leaf = [System.IO.Path]::GetFileName($full)
            if (-not (Test-BatchVideoLeafName $leaf)) {
                $skippedNonVideo++
                continue
            }
            if ($paths -notcontains $full) { [void]$paths.Add($full) }
        }
    } else {
        foreach ($item in @($obj.items)) {
            $displayName = [string]$item.displayName
            $folderPath = [string]$item.folderPath
            $pcloudPath = [string]$item.pcloudPath
            if ([string]::IsNullOrWhiteSpace($pcloudPath) -and [string]::IsNullOrWhiteSpace($displayName)) { continue }
            if (-not [string]::IsNullOrWhiteSpace($pcloudPath)) {
                $leaf = [System.IO.Path]::GetFileName(($pcloudPath -replace '/', '\'))
                if (-not (Test-BatchVideoLeafName $leaf)) {
                    $skippedNonVideo++
                    continue
                }
            } elseif (-not (Test-BatchVideoLeafName $displayName)) {
                $skippedNonVideo++
                continue
            }
            try {
                $full = Resolve-PCloudDriveFullFilePath -FolderPath $folderPath -FileName $displayName -DriveRoot $driveRoot -PcloudPath $pcloudPath
            } catch {
                [void]$errors.Add("${displayName}${pcloudPath} : $_")
                continue
            }
            if ([string]::IsNullOrWhiteSpace($full)) {
                [void]$errors.Add("${displayName}${pcloudPath} : could not map to Drive path")
                continue
            }
            if ($paths -notcontains $full) { [void]$paths.Add($full) }
        }
    }

    if ($paths.Count -lt 1) {
        $detail = if ($errors.Count -gt 0) { " — " + ($errors -join "; ") } else { "" }
        throw "no batch video paths to write (.mp4/.mkv/.wmv/.ts)$detail"
    }

    foreach ($full in $paths) {
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
            $missingOnDisk++
        }
    }

    $dir = Split-Path -Parent $outFile
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    # Append-only: keep the paths already listed and add only new ones (case-insensitive,
    # Windows paths). When existing + new would pass the max, overwrite with this selection.
    $maxPaths = Get-WebCompanionMediaListMax
    # Only real video paths survive the read (junk lines are counted and dropped).
    $read = Read-MediaListPaths -Path $outFile
    $existing = $read.paths
    $ignoredLines = $read.ignored
    $seen = [System.Collections.Generic.HashSet[string]]::new([string[]]@($existing), [System.StringComparer]::OrdinalIgnoreCase)
    $newPaths = [System.Collections.Generic.List[string]]::new()
    foreach ($full in $paths) {
        $t = $full.Trim()
        if ($seen.Add($t)) { [void]$newPaths.Add($t) }
    }
    $mode = 'append'
    if ($existing.Count -gt 0 -and ($existing.Count + $newPaths.Count) -gt $maxPaths) {
        $mode = 'overwrite'
        $final = @($paths | ForEach-Object { $_.Trim() })
        $appended = $final.Count
    } else {
        $final = @($existing) + @($newPaths)
        $appended = $newPaths.Count
    }
    $alreadyListed = $paths.Count - $newPaths.Count
    $text = ($final -join "`r`n") + "`r`n"
    $w = Write-MediaListFileSafe -Path $outFile -Text $text
    Write-LogLine "$(Get-Date -Format o) WRITE_HYBRID_MEDIA_LIST $outFile mode=$mode selected=$($paths.Count) added=$appended alreadyListed=$alreadyListed total=$($final.Count) max=$maxPaths missing=$missingOnDisk skipped=$skippedNonVideo ignoredLines=$ignoredLines verified=$($w.ok) attempts=$($w.attempts)"
    if (-not $w.ok) {
        throw "media_files.txt did not read back as written (pCloud Drive: expected $([System.Text.Encoding]::UTF8.GetByteCount($text)) bytes, got $($w.actualBytes)) - check the file"
    }

    $explorerOpened = $false
    $explorerPath = $dir
    # Select the batch launcher (next step after writing the list); list file if it is missing.
    $selectInHub = Join-Path $dir 'run_batch_vr_hybrid.ps1'
    if (-not (Test-Path -LiteralPath $selectInHub -PathType Leaf)) { $selectInHub = $outFile }
    try {
        $how = Start-ExplorerAt -Path $selectInHub -Select $true -QuietIfOpen
        $explorerOpened = $true
        $note = $(if ($how -eq 'selected') { ' (already open: selected, not brought to front)' } else { '' })
        Write-LogLine "$(Get-Date -Format o) OPEN_EXPLORER_HYBRID_HUB $selectInHub$note"
    } catch {
        try {
            Start-ExplorerAt -Path $dir -Select $false
            $explorerOpened = $true
            Write-LogLine "$(Get-Date -Format o) OPEN_EXPLORER_HYBRID_HUB $dir (folder fallback)"
        } catch {
            Write-LogLine "$(Get-Date -Format o) OPEN_EXPLORER_HYBRID_HUB_ERROR $_"
        }
    }

    return @{
        ok              = $true
        written         = $appended
        mode            = $mode
        total           = $final.Count
        maxPaths        = $maxPaths
        alreadyListed   = $(if ($mode -eq 'append') { $alreadyListed } else { 0 })
        missingOnDisk   = $missingOnDisk
        skippedNonVideo = $skippedNonVideo
        mediaListFile   = $outFile
        explorerOpened  = $explorerOpened
        explorerPath    = $explorerPath
        paths           = @($paths)
        errors          = @($errors)
    }
}

function Test-MediaListPathLine {
    # A real list entry: rooted Windows path ending in a batch video extension. Anything
    # else (e.g. another file's bytes pCloud Drive left in the file) is dropped on read.
    param([string]$Line)
    $t = ([string]$Line).Trim()
    if ($t -notmatch '^[A-Za-z]:\\' -and $t -notmatch '^\\\\') { return $false }
    return (Test-BatchVideoLeafName ([System.IO.Path]::GetFileName($t)))
}

function Read-MediaListPaths {
    # Existing list entries, de-duplicated (case-insensitive). Returns @{ paths; ignored }.
    param([string]$Path)
    $paths = [System.Collections.Generic.List[string]]::new()
    $ignored = 0
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        foreach ($line in [System.IO.File]::ReadAllLines($Path)) {
            $t = ([string]$line).Trim()
            if ([string]::IsNullOrWhiteSpace($t)) { continue }
            if (-not (Test-MediaListPathLine $t)) { $ignored++; continue }
            if ($seen.Add($t)) { [void]$paths.Add($t) }
        }
    }
    return @{ paths = $paths; ignored = $ignored }
}

function Write-MediaListFileSafe {
    # pCloud Drive (P:) has left another file's bytes after a shorter in-place rewrite
    # (WriteAllText kept the old length, tail = _rest_log_sink.ps1 at the same offsets).
    # So: write a temp file beside it, rename it over the list (a new file, no in-place
    # truncate), then read back. pCloud can briefly serve the old file, so re-read a few
    # times before rewriting. Returns @{ ok; attempts; actualBytes }.
    param([string]$Path, [string]$Text)
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $expected = $utf8.GetBytes($Text)
    $tmp = "$Path.tmp"
    $actual = -1
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        [System.IO.File]::WriteAllBytes($tmp, $expected)
        [System.IO.File]::Move($tmp, $Path, $true)
        for ($check = 0; $check -lt 6; $check++) {
            Start-Sleep -Milliseconds $(if ($check -eq 0) { 150 } else { 500 })
            try {
                $got = [System.IO.File]::ReadAllBytes($Path)
                $actual = $got.Length
                if ($got.Length -eq $expected.Length -and
                    [System.Linq.Enumerable]::SequenceEqual([byte[]]$got, [byte[]]$expected)) {
                    return @{ ok = $true; attempts = $attempt; actualBytes = $actual }
                }
            } catch {}
        }
        Write-LogLine "$(Get-Date -Format o) MEDIA_LIST_VERIFY_RETRY $Path attempt=$attempt expected=$($expected.Length) actual=$actual"
    }
    return @{ ok = $false; attempts = 3; actualBytes = $actual }
}

# --- pCloud inbox: export requests the phone picks up over WebDAV (PCloudInbox.swift) ---
# Files are never changed after creation; the phone and the extension delete them once received.
function Get-PhoneInboxFolder {
    # <repo>\phone_inbox, plus its path inside pCloud. The repo must be on pCloud Drive.
    $repo = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
    $drive = Get-PCloudDriveRoot
    if (-not $repo.StartsWith($drive, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "This project is not on pCloud Drive ($drive), so the phone cannot see its phone_inbox folder"
    }
    $dir = Join-Path $repo 'phone_inbox'
    return @{
        dir        = $dir
        pcloudPath = '/' + $dir.Substring($drive.Length).Replace('\', '/').Trim('/') + '/'
    }
}

function Write-PhoneInboxRequest {
    param([string]$JsonBody)
    $obj = $JsonBody | ConvertFrom-Json
    $id = [string]$obj.id
    if ($id -notmatch '^[A-Za-z0-9-]{8,64}$') { throw 'id is missing or not valid' }
    if (@($obj.items).Count -lt 1) { throw 'items[] is empty' }
    $inbox = Get-PhoneInboxFolder
    New-Item -ItemType Directory -Force -Path $inbox.dir | Out-Null
    $name = "$((Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss'))-$id.json"
    # The body as received: a ConvertFrom/ConvertTo round trip could change values.
    $w = Write-MediaListFileSafe -Path (Join-Path $inbox.dir $name) -Text $JsonBody
    if (-not $w.ok) { throw "$name did not read back correctly (pCloud Drive)" }
    Write-LogLine "$(Get-Date -Format o) PHONE_INBOX_WRITE $name items=$(@($obj.items).Count)"
    return @{ ok = $true; file = $name; folderPath = $inbox.pcloudPath }
}

function Clear-WebCompanionHybridMediaList {
    # Empty media_files.txt (session start, or the popup's Clear button). No file = nothing to clear.
    param([string]$Reason = 'request')
    $outFile = Get-WebCompanionMediaListFilePath
    $cleared = 0
    $ignored = 0
    $verified = $true
    $existed = Test-Path -LiteralPath $outFile -PathType Leaf
    if ($existed) {
        $read = Read-MediaListPaths -Path $outFile
        $cleared = $read.paths.Count
        $ignored = $read.ignored
        $w = Write-MediaListFileSafe -Path $outFile -Text ''
        $verified = [bool]$w.ok
    }
    Write-LogLine "$(Get-Date -Format o) CLEAR_HYBRID_MEDIA_LIST $outFile cleared=$cleared ignoredLines=$ignored verified=$verified ($Reason)"
    return @{
        ok            = $verified
        cleared       = $cleared
        ignoredLines  = $ignored
        existed       = $existed
        mediaListFile = $outFile
        error         = $(if ($verified) { $null } else { 'media_files.txt did not read back empty (pCloud Drive) - check the file' })
    }
}

# --- Open the phone LAN page in Quest Browser (button on the PC LAN page) ---
# Runs ..\quest\Watch-LoopSegmentsQuestLanTab.ps1 -Once in a hidden child so adb waits
# (connect / mDNS, up to ~30 s) never block this single-threaded sink.
$script:QuestOpenProc = $null
$script:QuestOpenUrl = ''
$script:QuestOpenStartedAt = $null
$script:QuestOpenLogPath = Join-Path $env:TEMP 'loopsegments-quest-lantab.log'
$script:QuestOpenStatusPath = Join-Path $env:TEMP 'loopsegments-quest-open-status.txt'
# Click while the headset is asleep / off adb: keep trying this long, open when it wakes.
$script:QuestOpenWaitMinutes = 7

function Test-CompanionHeader {
    # Extension service worker sends this; a web page cannot without a CORS preflight,
    # which this sink never approves.
    param([string]$HeaderText)
    return ($HeaderText -match '(?im)^X-LoopSegments-Companion:\s*1\s*$')
}

function Get-QuestOpenLastLogLine {
    try {
        $tail = @(Get-Content -LiteralPath $script:QuestOpenLogPath -Tail 1 -ErrorAction Stop)
        if ($tail.Count -gt 0) { return ([string]$tail[-1] -replace '^\S+ \S+ ', '') }
    } catch {}
    return ''
}

function Get-QuestOpenStatus {
    if ($null -eq $script:QuestOpenProc) {
        return [ordered]@{ ok = $true; state = 'idle' }
    }
    if (-not $script:QuestOpenProc.HasExited) {
        $phase = ''
        try { $phase = ([string](Get-Content -LiteralPath $script:QuestOpenStatusPath -Raw -ErrorAction Stop)).Trim() } catch {}
        if ($phase -eq 'hotspot') {
            # USB tether: the Personal Hotspot screen step (shortcut, Quest wait up to 90 s) runs
            # first; reported as queued so the button stops waiting.
            return [ordered]@{
                ok = $true; state = 'queued'; url = $script:QuestOpenUrl
                message = "Opening the iPhone's Personal Hotspot screen first (keep the phone unlocked; switch the Quest's Wi-Fi on), then the page opens on Quest."
            }
        }
        if ($phase -eq 'nowifi') {
            $until = $script:QuestOpenStartedAt.AddMinutes($script:QuestOpenWaitMinutes).ToString('HH:mm')
            return [ordered]@{
                ok = $true; state = 'queued'; url = $script:QuestOpenUrl
                message = "Queued: the Quest is not on Wi-Fi; the page opens once it is (until $until). If it stays off, switch it on in the headset."
            }
        }
        if ($phase -eq 'phonewifi') {
            # Takes 30-60 s; reported as queued so the button stops waiting.
            return [ordered]@{
                ok = $true; state = 'queued'; url = $script:QuestOpenUrl
                message = "The Quest cannot reach the phone: resetting the phone's Wi-Fi (about a minute), then the page opens on Quest."
            }
        }
        if ($phase -eq 'queued') {
            $until = $script:QuestOpenStartedAt.AddMinutes($script:QuestOpenWaitMinutes).ToString('HH:mm')
            return [ordered]@{
                ok = $true; state = 'queued'; url = $script:QuestOpenUrl
                message = "Queued: opens on Quest when the headset wakes (until $until)."
            }
        }
        return [ordered]@{ ok = $true; state = 'running'; url = $script:QuestOpenUrl }
    }
    $code = $script:QuestOpenProc.ExitCode
    $detail = Get-QuestOpenLastLogLine
    $message = switch ($code) {
        0 {
            if ($detail -match 'normal tab') { 'Opened on Quest (normal tab).' }
            else { 'Opened on Quest.' }
        }
        1 { "Quest did not wake (or was not on adb or Wi-Fi) within $($script:QuestOpenWaitMinutes) min - nothing opened." }
        2 { 'adb not found on this PC (winget install Google.PlatformTools).' }
        default { "Quest open failed (exit $code) - see %TEMP%\loopsegments-quest-lantab.log." }
    }
    return [ordered]@{
        ok       = ($code -eq 0)
        state    = 'done'
        exitCode = $code
        url      = $script:QuestOpenUrl
        message  = $message
        detail   = $detail
    }
}

function Start-QuestOpen {
    param([string]$JsonBody)
    if ($null -ne $script:QuestOpenProc -and -not $script:QuestOpenProc.HasExited) {
        return (Get-QuestOpenStatus)
    }
    $obj = if ([string]::IsNullOrWhiteSpace($JsonBody)) { [pscustomobject]@{} } else { $JsonBody | ConvertFrom-Json }
    $url = [string]$obj.url
    if (-not (Test-IsPrivateLanHttpUrl -Url $url)) {
        throw "url must be a private-LAN http:// URL (got '$url')"
    }
    $watcher = Join-Path (Split-Path -Parent $PSScriptRoot) 'quest\Watch-LoopSegmentsQuestLanTab.ps1'
    if (-not (Test-Path -LiteralPath $watcher)) {
        throw "Missing $watcher"
    }
    Remove-Item -LiteralPath $script:QuestOpenStatusPath -Force -ErrorAction SilentlyContinue
    $pwshExe = (Get-Process -Id $PID).Path
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $pwshExe
    foreach ($a in @('-NoProfile', '-NoLogo', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
            '-File', $watcher, '-Url', $url, '-Once',
            '-WaitMinutes', "$($script:QuestOpenWaitMinutes)", '-StatusFile', $script:QuestOpenStatusPath,
            '-ParentPid', "$PID", '-HotspotScreenFirst', '-ResetPhoneWifi')) { [void]$psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $script:QuestOpenProc = [System.Diagnostics.Process]::Start($psi)
    $script:QuestOpenUrl = $url
    $script:QuestOpenStartedAt = Get-Date
    Write-LogLine "$(Get-Date -Format o) QUEST_OPEN_START $url (pid $($script:QuestOpenProc.Id))"
    return (Get-QuestOpenStatus)
}

while ($true) {
    $client = $null
    try {
        $client = $listener.AcceptTcpClient()
        $req = Read-HttpRequest -Client $client
        if ($null -eq $req) {
            continue
        }
        $line = $req.RequestLine
        if ($line -match '^POST\s+/log\b') {
            $body = $req.Body
            if ([string]::IsNullOrWhiteSpace($body)) { $body = "{}" }
            Write-LogLine $body
            Write-HttpResponse -Stream $req.Stream -StatusCode 200 -Body '{"ok":true}'
        } elseif ($line -match '^POST\s+/phone-lan\b') {
            try {
                $result = Invoke-PhoneLanRelay -JsonBody $req.Body
                $statusOut = 200
                if (-not $result.ok -and [int]$result.status -eq 400) { $statusOut = 400 }
                elseif (-not $result.ok -and [int]$result.status -eq 502) { $statusOut = 502 }
                $payload = ($result | ConvertTo-Json -Compress -Depth 5)
                Write-HttpResponse -Stream $req.Stream -StatusCode $statusOut -Body $payload
            } catch {
                Write-LogLine "$(Get-Date -Format o) PHONE_LAN_RELAY_ERROR $_"
                Write-HttpResponse -Stream $req.Stream -StatusCode 502 -Body '{"ok":false,"status":502,"body":"relay exception"}'
            }
        } elseif ($line -match '^(GET|POST)\s+/quest-open-lan-tab\b') {
            if (-not (Test-CompanionHeader -HeaderText $req.HeaderText)) {
                Write-HttpResponse -Stream $req.Stream -StatusCode 400 -Body '{"ok":false,"error":"missing X-LoopSegments-Companion header"}'
            } else {
                try {
                    $result = if ($line -match '^POST') { Start-QuestOpen -JsonBody $req.Body } else { Get-QuestOpenStatus }
                    if ($result.state -eq 'done') {
                        Write-LogLine "$(Get-Date -Format o) QUEST_OPEN_DONE exit=$($result.exitCode) $($result.detail)"
                    }
                    Write-HttpResponse -Stream $req.Stream -StatusCode 200 -Body ($result | ConvertTo-Json -Compress)
                } catch {
                    $msg = "$_"
                    Write-LogLine "$(Get-Date -Format o) QUEST_OPEN_ERROR $msg"
                    Write-HttpResponse -Stream $req.Stream -StatusCode 400 -Body (@{ ok = $false; state = 'error'; message = $msg } | ConvertTo-Json -Compress)
                }
            }
        } elseif ($line -match '^GET\s+/health\b') {
            Write-HttpResponse -Stream $req.Stream -StatusCode 200 -Body '{"ok":true,"phoneLanRelay":true}'
        } elseif ($line -match '^(GET|POST)\s+/focus-console\b') {
            $okFocus = Show-CompanionConsole
            $payload = (@{ ok = [bool]$okFocus; pid = $CompanionPid } | ConvertTo-Json -Compress)
            Write-HttpResponse -Stream $req.Stream -StatusCode 200 -Body $payload
        } elseif ($line -match '^POST\s+/open-explorer\b') {
            try {
                $obj = if ([string]::IsNullOrWhiteSpace($req.Body)) { [pscustomobject]@{} } else { $req.Body | ConvertFrom-Json }
                $driveRoot = Get-PCloudDriveRoot
                $target = ConvertTo-PCloudExplorerTarget -FolderPath ([string]$obj.folderPath) -Relative ([string]$obj.relative) -FileName ([string]$obj.fileName) -DriveRoot $driveRoot
                Start-ExplorerAt -Path $target.path -Select ([bool]$target.select)
                Write-LogLine "$(Get-Date -Format o) OPEN_EXPLORER $($target.path)"
                $payload = (@{
                    ok     = $true
                    path   = $target.path
                    mapped = $target.mapped
                    select = [bool]$target.select
                } | ConvertTo-Json -Compress)
                Write-HttpResponse -Stream $req.Stream -StatusCode 200 -Body $payload
            } catch {
                $msg = "$_"
                Write-LogLine "$(Get-Date -Format o) OPEN_EXPLORER_ERROR $msg"
                $status = 400
                if ($msg -match 'not mounted|is not available') { $status = 503 }
                $payload = (@{ ok = $false; error = $msg } | ConvertTo-Json -Compress)
                Write-HttpResponse -Stream $req.Stream -StatusCode $status -Body $payload
            }
        } elseif ($line -match '^POST\s+/write-hybrid-media-list\b') {
            try {
                $result = Write-WebCompanionHybridMediaList -JsonBody $req.Body
                $payload = ($result | ConvertTo-Json -Compress -Depth 6)
                Write-HttpResponse -Stream $req.Stream -StatusCode 200 -Body $payload
            } catch {
                $msg = "$_"
                Write-LogLine "$(Get-Date -Format o) WRITE_HYBRID_MEDIA_LIST_ERROR $msg"
                $status = 400
                if ($msg -match 'not mounted|is not available') { $status = 503 }
                $payload = (@{ ok = $false; error = $msg } | ConvertTo-Json -Compress)
                Write-HttpResponse -Stream $req.Stream -StatusCode $status -Body $payload
            }
        } elseif ($line -match '^GET\s+/phone-inbox-folder\b') {
            try {
                $payload = (@{ ok = $true; folderPath = (Get-PhoneInboxFolder).pcloudPath } | ConvertTo-Json -Compress)
            } catch {
                $payload = (@{ ok = $false; error = "$_" } | ConvertTo-Json -Compress)
            }
            Write-HttpResponse -Stream $req.Stream -StatusCode 200 -Body $payload
        } elseif ($line -match '^POST\s+/write-phone-inbox\b') {
            # Starts exports on the phone: extension only.
            if (-not (Test-CompanionHeader -HeaderText $req.HeaderText)) {
                Write-HttpResponse -Stream $req.Stream -StatusCode 400 -Body '{"ok":false,"error":"missing X-LoopSegments-Companion header"}'
            } else {
                try {
                    $result = Write-PhoneInboxRequest -JsonBody $req.Body
                    Write-HttpResponse -Stream $req.Stream -StatusCode 200 -Body ($result | ConvertTo-Json -Compress)
                } catch {
                    $msg = "$_"
                    Write-LogLine "$(Get-Date -Format o) PHONE_INBOX_ERROR $msg"
                    Write-HttpResponse -Stream $req.Stream -StatusCode 400 -Body (@{ ok = $false; error = $msg } | ConvertTo-Json -Compress)
                }
            }
        } elseif ($line -match '^POST\s+/clear-hybrid-media-list\b') {
            # Destructive: extension only (a web page cannot send this header without a preflight).
            if (-not (Test-CompanionHeader -HeaderText $req.HeaderText)) {
                Write-HttpResponse -Stream $req.Stream -StatusCode 400 -Body '{"ok":false,"error":"missing X-LoopSegments-Companion header"}'
            } else {
                try {
                    $result = Clear-WebCompanionHybridMediaList -Reason 'popup button'
                    Write-HttpResponse -Stream $req.Stream -StatusCode 200 -Body ($result | ConvertTo-Json -Compress)
                } catch {
                    $msg = "$_"
                    Write-LogLine "$(Get-Date -Format o) CLEAR_HYBRID_MEDIA_LIST_ERROR $msg"
                    Write-HttpResponse -Stream $req.Stream -StatusCode 500 -Body (@{ ok = $false; error = $msg } | ConvertTo-Json -Compress)
                }
            }
        } else {
            Write-HttpResponse -Stream $req.Stream -StatusCode 404 -Body '{"ok":false}'
        }
    } catch {
        $msg = "$_"
        # Client abort / Clash reset on health poll — not fatal for the sink loop.
        if ($msg -match 'forcibly closed|aborted by the software|Cannot access a disposed object') {
            # quiet
        } else {
            try { Write-LogLine "$(Get-Date -Format o) SINK_ERROR $_" } catch {}
        }
    } finally {
        if ($null -ne $client) { $client.Close() }
    }
}
