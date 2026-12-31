# THROWAWAY SPIKE: does Windows Terminal draw each style the way the repo's
# previews say it should? Opens portable Windows Terminal on a GitHub Windows
# runner, runs inner.ps1 in its tab (which applies every style from this
# checkout's TerminalStyles and screenshots each), then collects the
# screenshots, logs and Windows Terminal's settings folder into C:\spike\out.
# Never run this on a user's machine.

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$root = 'C:\spike'
$out  = Join-Path $root 'out'
New-Item -ItemType Directory -Force -Path $out | Out-Null
$logFile = Join-Path $out 'outer-log.txt'
function Log([string]$Message) {
    $line = '{0:HH:mm:ss} {1}' -f (Get-Date), $Message
    Write-Host $line
    Add-Content -LiteralPath $logFile -Value $line
}

Log ('OS {0}; pwsh {1}; session {2}' -f [Environment]::OSVersion.Version, $PSVersionTable.PSVersion, (Get-Process -Id $PID).SessionId)
Log ('Screen {0}x{1}; modes: {2}' -f [SpikeDisplay]::Width(), [SpikeDisplay]::Height(), [SpikeDisplay]::Modes())
foreach ($m in @(@(1920, 1080), @(1600, 900), @(1366, 768), @(1280, 720))) {
    $rc = [SpikeDisplay]::Set($m[0], $m[1])
    Log ('Set {0}x{1} -> {2}' -f $m[0], $m[1], $rc)
    if ($rc -eq 0) { break }
}
Log ('Screen now {0}x{1}' -f [SpikeDisplay]::Width(), [SpikeDisplay]::Height())
Save-Shot (Join-Path $out '00-desktop.png')

# The module under test is this checkout, not a Gallery release: inner.ps1
# imports TerminalStyles.psd1 from the repository root.
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Log ('Testing the checkout at {0}, commit {1}' -f $repoRoot, (git -C $repoRoot rev-parse --short HEAD))

$wtVer = '1.25.3131.0'
$zip = Join-Path $root "wt-$wtVer.zip"
Log "Downloading Windows Terminal $wtVer (portable zip)"
Invoke-WebRequest -Uri "https://github.com/microsoft/terminal/releases/download/v$wtVer/Microsoft.WindowsTerminal_${wtVer}_x64.zip" -OutFile $zip
Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $root 'wt') -Force
$exe = Get-ChildItem -LiteralPath (Join-Path $root 'wt') -Recurse -Filter 'WindowsTerminal.exe' | Select-Object -First 1
if (-not $exe) { throw 'WindowsTerminal.exe is not in the zip' }
$wtDir = $exe.DirectoryName
New-Item -ItemType File -Force -Path (Join-Path $wtDir '.portable') | Out-Null
Log "Windows Terminal at $wtDir (portable)"
Log ('Fonts beside it: {0}' -f ((Get-ChildItem -LiteralPath $wtDir -Recurse -Include '*.ttf', '*.otf' | ForEach-Object Name) -join ', '))

$inner = Join-Path $PSScriptRoot 'inner.ps1'
$wtArgs = '--maximized pwsh.exe -NoProfile -NoExit -ExecutionPolicy Bypass -File "{0}"' -f $inner
Log "Starting: wt.exe $wtArgs"
Start-Process -FilePath (Join-Path $wtDir 'wt.exe') -ArgumentList $wtArgs -WorkingDirectory $root

$deadline = (Get-Date).AddSeconds(60)
while (-not (Get-Process -Name WindowsTerminal -ErrorAction SilentlyContinue) -and (Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 1
}
Start-Sleep -Seconds 10
Save-Shot (Join-Path $out '01-started.png')
if (-not (Get-Process -Name WindowsTerminal -ErrorAction SilentlyContinue)) {
    Log 'WindowsTerminal.exe is not running'
    throw 'Windows Terminal did not start; see 01-started.png'
}
Log 'WindowsTerminal.exe is running'

$done = Join-Path $out 'done.txt'
$deadline = (Get-Date).AddMinutes(12)
while (-not (Test-Path -LiteralPath $done) -and (Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 5
    if (-not (Get-Process -Name WindowsTerminal -ErrorAction SilentlyContinue)) {
        Log 'WindowsTerminal.exe exited before inner.ps1 finished'
        break
    }
}
Save-Shot (Join-Path $out '99-end.png')
$settingsDir = Join-Path $wtDir 'settings'
if (Test-Path -LiteralPath $settingsDir) {
    Copy-Item -LiteralPath $settingsDir -Destination (Join-Path $out 'wt-settings') -Recurse -Force
}
Get-Process -Name WindowsTerminal, OpenConsole -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
if (-not (Test-Path -LiteralPath $done)) {
    throw 'inner.ps1 did not finish; see inner-transcript.txt and the screenshots'
}
Log 'Done'
