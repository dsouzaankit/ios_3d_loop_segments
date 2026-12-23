# Dot-sourced by _run_chromium.ps1: start-up prompt for phoneLanHost (needs lib\LoopSegments-Windows.ps1).

function Get-CompanionPhoneHostChoices {
    # The three phoneLanHost choices. A saved address on one of the two known networks takes that row, any
    # other saved address gets a row of its own, so the saved value is always one of the rows.
    param([string] $Current = '')
    $Current = $Current.Trim()
    $hotspot = '172.20.10.1'
    $lan = '10.0.100.10'
    $other = $false
    if ($Current -match '^172\.20\.10\.\d+$') { $hotspot = $Current }
    elseif ($Current -match '^10\.0\.100\.\d+$') { $lan = $Current }
    elseif ($Current) { $other = $true }
    [pscustomobject]@{ Value = $hotspot; Label = 'iPhone hotspot' }
    [pscustomobject]@{ Value = $lan; Label = 'phone LAN Wi-Fi (5pmY)' }
    [pscustomobject]@{ Value = ''; Label = "look for the phone on this PC's current network" }
    if ($other) { [pscustomobject]@{ Value = $Current; Label = 'other saved address' } }
}

function Format-CompanionPhoneHost {
    param([string] $Value)
    if ($Value) { $Value } else { '(empty)' }
}

function Save-CompanionPhoneHost {
    # Changes only the phoneLanHost value: the rest of the file (other keys, layout) stays as it is.
    param(
        [Parameter(Mandatory = $true)][string] $Path,
        [AllowEmptyString()][string] $Value
    )
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $text = [System.IO.File]::ReadAllText($Path)
    $field = '"phoneLanHost": "' + $Value + '"'
    $rx = [regex]'"phoneLanHost"\s*:\s*(?:"[^"]*"|null)'
    if ($rx.IsMatch($text)) {
        $new = $rx.Replace($text, $field, 1)
    } else {
        $new = ([regex]'\{').Replace($text, "{`n  $field,", 1)
    }
    if (([string]($new | ConvertFrom-Json).phoneLanHost) -ne $Value) {
        throw "could not set phoneLanHost in $Path"
    }
    # Temp file + rename, so a stopped write never leaves half a config.
    $tmp = "$Path.tmp"
    try {
        [System.IO.File]::WriteAllText($tmp, $new, [System.Text.UTF8Encoding]::new($hasBom))
        [System.IO.File]::Move($tmp, $Path, $true)
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
    # pCloud (P:) can show the old file for a moment after a save; later start-up steps read it again.
    for ($i = 0; $i -lt 20; $i++) {
        if ([System.IO.File]::ReadAllText($Path) -ceq $new) { return }
        Start-Sleep -Milliseconds 250
    }
    throw "$Path still shows the old contents after the save"
}

function Read-CompanionPhoneHostChoice {
    # Radio list. Returns the row confirmed with Enter, or -1 after $TimeoutSec without a key.
    # Every key press restarts the countdown.
    param(
        [Parameter(Mandatory = $true)][object[]] $Choices,
        [int] $Checked = 0,
        [int] $TimeoutSec = 5
    )
    $saved = $Checked
    $count = $Choices.Count
    # Keys typed before the list was on screen must not answer it.
    while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) }

    $deadline = [datetime]::UtcNow.AddSeconds($TimeoutSec)
    $drawn = ''
    $first = $true
    while ($true) {
        $left = [int][Math]::Ceiling(($deadline - [datetime]::UtcNow).TotalSeconds)
        if ($left -le 0) { return -1 }
        $state = "$Checked/$left"
        if ($state -ne $drawn) {
            $width = [Math]::Max(20, [Console]::WindowWidth - 1)
            $lines = @(
                for ($i = 0; $i -lt $count; $i++) {
                    $mark = if ($i -eq $Checked) { '(*)' } else { '( )' }
                    $tag = if ($i -eq $saved) { '  [saved]' } else { '' }
                    '  {0} {1}. {2,-13} {3}{4}' -f $mark, ($i + 1), (Format-CompanionPhoneHost $Choices[$i].Value), $Choices[$i].Label, $tag
                }
                "  Up/Down or 1-$count, then Enter. Keeping the saved one in $left s "
            )
            if (-not $first) { [Console]::SetCursorPosition(0, [Math]::Max(0, [Console]::CursorTop - $lines.Count)) }
            # [Console] and not Write-Host: redraws stay out of the transcript.
            foreach ($line in $lines) {
                if ($line.Length -gt $width) { $line = $line.Substring(0, $width) }
                [Console]::WriteLine($line.PadRight($width))
            }
            $first = $false
            $drawn = $state
        }
        if (-not [Console]::KeyAvailable) {
            Start-Sleep -Milliseconds 50
            continue
        }
        $key = [Console]::ReadKey($true)
        $deadline = [datetime]::UtcNow.AddSeconds($TimeoutSec)
        if ($key.Key -eq [ConsoleKey]::Enter) { return $Checked }
        if ($key.Key -eq [ConsoleKey]::UpArrow) { $Checked = ($Checked + $count - 1) % $count }
        elseif ($key.Key -eq [ConsoleKey]::DownArrow) { $Checked = ($Checked + 1) % $count }
        else {
            $n = [int]$key.KeyChar - [int][char]'0'
            if ($n -ge 1 -and $n -le $count) { $Checked = $n - 1 }
        }
    }
}

function Invoke-CompanionPhoneHostPrompt {
    # Soft: never stops start-up. No console to type in (redirected) = the saved value, no wait.
    param(
        [Parameter(Mandatory = $true)][string] $ConfigPath,
        [int] $TimeoutSec = 5
    )
    try {
        if (-not (Test-Path -LiteralPath $ConfigPath)) { return }
        $prop = (Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json).PSObject.Properties['phoneLanHost']
        $current = if ($null -ne $prop) { ([string]$prop.Value).Trim() } else { '' }
        if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) {
            Write-Host "[host] No interactive console - keeping phoneLanHost $(Format-CompanionPhoneHost $current)"
            return
        }
        $choices = @(Get-CompanionPhoneHostChoices -Current $current)
        $checked = [Array]::IndexOf([string[]]@($choices.Value), $current)

        Write-Host ""
        Write-Host "[host] Where is the phone (phoneLanHost)?" -ForegroundColor Cyan
        $pick = Read-CompanionPhoneHostChoice -Choices $choices -Checked $checked -TimeoutSec $TimeoutSec
        if ($pick -lt 0) {
            Write-Host "[host] No answer in ${TimeoutSec}s - keeping phoneLanHost $(Format-CompanionPhoneHost $current)"
            return
        }
        $value = [string]$choices[$pick].Value
        if ($value -eq $current) {
            Write-Host "[host] phoneLanHost stays $(Format-CompanionPhoneHost $current)" -ForegroundColor Green
            return
        }
        Save-CompanionPhoneHost -Path $ConfigPath -Value $value
        Write-Host "[host] phoneLanHost $(Format-CompanionPhoneHost $current) -> $(Format-CompanionPhoneHost $value) (saved in $ConfigPath)" -ForegroundColor Green
    } catch {
        Write-Warning "[host] phoneLanHost prompt failed: $($_.Exception.Message) - continuing with what is in $ConfigPath"
    }
}
