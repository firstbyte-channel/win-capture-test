#Requires -Version 5.1
<#
  First Byte - Wi-Fi password capture kit
  ---------------------------------------------------------------------------
  Records the desktop while Command Prompt reveals the password of the network
  this laptop is joined to, then saves an mp4 on the Desktop.

  Run it from PowerShell:
      powershell -ExecutionPolicy Bypass -File firstbyte_capture.ps1

  What it does:
    1. asks for administrator rights (one UAC prompt)
    2. finds ffmpeg, or downloads a portable copy into %LOCALAPPDATA%\FirstByte
    3. checks which Wi-Fi network you are on and refuses to film your real one
    4. opens Command Prompt, types the netsh commands with human timing
    5. records the whole screen at native resolution, 30 fps, into one mp4
#>
[CmdletBinding()]
param(
    [string]$OutDir = (Join-Path $env:USERPROFILE 'Desktop'),
    [string]$ExpectedSsidPattern = 'FB-*',
    [string]$SimulatedSsid = '',
    [int]$Duration = 18,
    [switch]$SkipSafetyCheck
)

$ErrorActionPreference = 'Stop'

function Say($text, $color = 'Gray', [switch]$NoNewline) {
    if ($NoNewline) { Write-Host $text -ForegroundColor $color -NoNewline }
    else { Write-Host $text -ForegroundColor $color }
}
function Head($text) { Write-Host ''; Write-Host "== $text" -ForegroundColor Cyan }

# ---------------------------------------------------------------- elevation
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Say 'Windows will ask for administrator rights. Click Yes.' 'Yellow'
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'),
                 '-Duration', $Duration, '-OutDir', ('"' + $OutDir + '"'))
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList
    return
}

# ---------------------------------------------------------------- ffmpeg
function Resolve-Ffmpeg {
    $onPath = Get-Command ffmpeg.exe -ErrorAction SilentlyContinue
    if ($onPath) { Say ("ffmpeg found: " + $onPath.Source) 'Green'; return $onPath.Source }

    $root = Join-Path $env:LOCALAPPDATA 'FirstByte\ffmpeg'
    $local = Get-ChildItem -Path $root -Recurse -Filter ffmpeg.exe -ErrorAction SilentlyContinue |
             Select-Object -First 1
    if ($local) { Say ("ffmpeg already downloaded: " + $local.FullName) 'Green'; return $local.FullName }

    New-Item -ItemType Directory -Force -Path $root | Out-Null
    $zip = Join-Path $env:TEMP 'firstbyte-ffmpeg.zip'
    if (Test-Path $zip) { Remove-Item $zip -Force }

    $urls = @(
        'https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl.zip',
        'https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip'
    )
    $got = $false
    foreach ($url in $urls) {
        try {
            Say ("Downloading ffmpeg (about 100 MB) from " + $url) 'Yellow'
            $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
            if ($curl) {
                & $curl.Source -L --fail --silent --show-error -o $zip $url
                if ($LASTEXITCODE -ne 0) { throw "curl exit code $LASTEXITCODE" }
            } else {
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
            }
            if ((Test-Path $zip) -and ((Get-Item $zip).Length -gt 10MB)) { $got = $true; break }
        } catch {
            Say ("Download failed: " + $_.Exception.Message) 'Red'
        }
    }
    if (-not $got) { throw 'Could not download ffmpeg. Connect to the internet and run the script again.' }

    Say 'Unpacking ffmpeg...' 'Yellow'
    Expand-Archive -Path $zip -DestinationPath $root -Force
    Remove-Item $zip -Force -ErrorAction SilentlyContinue
    $exe = Get-ChildItem -Path $root -Recurse -Filter ffmpeg.exe | Select-Object -First 1
    if (-not $exe) { throw 'ffmpeg.exe was not found after unpacking.' }
    Say ("ffmpeg ready: " + $exe.FullName) 'Green'
    return $exe.FullName
}

# ---------------------------------------------------------------- which network
function Get-CurrentSsid {
    if ($SimulatedSsid) { Say ('Using a simulated network name for testing: ' + $SimulatedSsid) 'Magenta'; return $SimulatedSsid }
    $raw = & netsh wlan show interfaces 2>$null
    $line = $raw | Where-Object { $_ -match '^\s+SSID\s+:\s*(.+)$' } | Select-Object -First 1
    if (-not $line) { return '' }
    return ($line -replace '^\s+SSID\s+:\s*', '').Trim()
}

# ---------------------------------------------------------------- safety gate
function Assert-SafeNetwork($ssid) {
    $banner = @'

  ###########################################################################
  #                                                                         #
  #   THE WIFI PASSWORD WILL BE VISIBLE ON SCREEN FOR THE WHOLE RECORDING   #
  #                                                                         #
  ###########################################################################
'@
    if ($SkipSafetyCheck) { Say 'Safety check skipped by switch.' 'Magenta'; return }

    if (-not $ssid) {
        Write-Host $banner -ForegroundColor Black -BackgroundColor Red
        Say 'No Wi-Fi network is connected, so the script cannot confirm you are on a throwaway network.' 'Red'
        Say 'Join the test network first. To film anyway, type YES and press Enter: ' 'Yellow' -NoNewline
        $answer = Read-Host
        if ($answer -ne 'YES') { throw 'Stopped: join the test network and run the script again.' }
        return
    }

    if ($ssid -like $ExpectedSsidPattern) {
        Say ("Network looks like a test network: " + $ssid) 'Green'
        return
    }

    Write-Host $banner -ForegroundColor Black -BackgroundColor Red
    Say ("You are connected to: " + $ssid) 'Red'
    Say ("That is not a test network (expected a name like " + $ExpectedSsidPattern + ").") 'Red'
    Say 'If this is your home or work network, its real password goes into the video. Stop now.' 'Red'
    Say 'Type YES and press Enter only if you are sure this network is a throwaway one: ' 'Yellow' -NoNewline
    $answer = Read-Host
    if ($answer -ne 'YES') { throw 'Stopped by the safety check. Nothing was recorded.' }
}

# ---------------------------------------------------------------- main
Head 'First Byte capture kit'
$ffmpeg = Resolve-Ffmpeg

$ssid = Get-CurrentSsid
Assert-SafeNetwork $ssid

if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Force -Path $OutDir | Out-Null }
$stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
$outFile = Join-Path $OutDir ("FirstByte_wifi_" + $stamp + ".mp4")

Head 'Opening Command Prompt'
$titleTag = 'First Byte Capture ' + (Get-Random -Minimum 1000 -Maximum 9999)
$cmdProc = Start-Process -FilePath 'cmd.exe' -WindowStyle Normal -PassThru -ArgumentList @('/k', ('title ' + $titleTag))

Add-Type -Namespace FirstByte -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
'@

$shell = New-Object -ComObject WScript.Shell
$hostProc = $null
for ($i = 0; $i -lt 40 -and -not $hostProc; $i++) {
    Start-Sleep -Milliseconds 250
    if ($cmdProc.HasExited) { break }
    $hostProc = Get-Process -ErrorAction SilentlyContinue |
                Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle -like ('*' + $titleTag + '*') } |
                Select-Object -First 1
}
if (-not $hostProc) {
    Say 'The Command Prompt window did not open. Run the script again.' 'Red'
    throw 'Command Prompt window not found.'
}
Say ('Command Prompt window: ' + $hostProc.ProcessName + ' - ' + $hostProc.MainWindowTitle) 'Gray'

$focused = $false
for ($i = 0; $i -lt 6 -and -not $focused; $i++) {
    [void][FirstByte.Win]::ShowWindow($hostProc.MainWindowHandle, 3)
    [void][FirstByte.Win]::SetForegroundWindow($hostProc.MainWindowHandle)
    Start-Sleep -Milliseconds 300
    $focused = [bool]$shell.AppActivate($hostProc.Id)
    if (-not $focused) { $focused = [bool]$shell.AppActivate($hostProc.MainWindowTitle) }
    if (-not $focused) { Start-Sleep -Milliseconds 400 }
}
Start-Sleep -Milliseconds 700
if (-not $focused) {
    Say 'Could not bring the Command Prompt window to the front. Close other windows and run again.' 'Red'
    throw 'Command Prompt did not take focus.'
}
Say 'Command Prompt is in front, starting the recording.' 'Green'

function Type-Slow($text) {
    foreach ($ch in $text.ToCharArray()) {
        $piece = [string]$ch
        if ('+^%~(){}[]'.Contains($piece)) { $piece = '{' + $piece + '}' }
        $shell.SendKeys($piece)
        Start-Sleep -Milliseconds (Get-Random -Minimum 45 -Maximum 125)
    }
}

Head ("Recording " + $Duration + " seconds at 30 fps")
Say 'Do not touch the mouse or keyboard until it says finished.' 'Yellow'
$ffArgs = @(
    '-y', '-hide_banner', '-loglevel', 'warning',
    '-f', 'gdigrab', '-framerate', '30', '-i', 'desktop',
    '-t', $Duration,
    '-vf', 'crop=trunc(iw/2)*2:trunc(ih/2)*2',
    '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '18',
    '-pix_fmt', 'yuv420p', '-movflags', '+faststart',
    ('"' + $outFile + '"')
)
$rec = Start-Process -FilePath $ffmpeg -ArgumentList $ffArgs -PassThru -WindowStyle Hidden
Start-Sleep -Milliseconds 1600

[void]$shell.AppActivate($cmdProc.Id)
Start-Sleep -Milliseconds 400

Type-Slow 'netsh wlan show profile'
$shell.SendKeys('{ENTER}')
Start-Sleep -Milliseconds 2200

Type-Slow ('netsh wlan show profile name="' + $ssid + '" key=clear')
$shell.SendKeys('{ENTER}')

Wait-Process -Id $rec.Id -Timeout ($Duration + 30) -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 500

Head 'Result'
if (-not (Test-Path $outFile)) { throw 'The recording file was not created. Nothing to hand over.' }
$sizeMB = [math]::Round((Get-Item $outFile).Length / 1MB, 2)
Say ("Saved: " + $outFile + "  (" + $sizeMB + " MB)") 'Green'

$ffprobe = Join-Path (Split-Path $ffmpeg) 'ffprobe.exe'
if (Test-Path $ffprobe) {
    $dims = ((& $ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 $outFile 2>$null) -join '')
    $dims = ($dims -replace ',', 'x').Trim()
    Say ("Recorded frame size: " + $dims) 'Green'
    $screen = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
              Where-Object { $_.CurrentHorizontalResolution } | Select-Object -First 1
    if ($screen) {
        $real = "" + $screen.CurrentHorizontalResolution + "x" + $screen.CurrentVerticalResolution
        if (($dims -replace '\s', '') -ne ($real -replace '\s', '')) {
            Say ("Heads up: the screen is " + $real + " but the video is " + $dims + ".") 'Yellow'
            Say 'If the video is cut off, set Windows display scaling to 100% and run again.' 'Yellow'
        }
    }
}

Say ''
Say 'Open the file and check the password is readable before you close the Command Prompt window.' 'Cyan'
Say 'You can close the Command Prompt window now.' 'Cyan'
