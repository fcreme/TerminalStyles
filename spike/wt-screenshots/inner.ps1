# THROWAWAY SPIKE. Runs INSIDE the Windows Terminal tab outer.ps1 opens, so
# tstyles finds that Windows Terminal the way it does on a user's machine:
# through the process tree, then .portable beside the exe. Applies every
# bundled style, records what it wrote to the profile, and screenshots each.

$ErrorActionPreference = 'Continue'
$out = 'C:\spike\out'
Start-Transcript -LiteralPath (Join-Path $out 'inner-transcript.txt') | Out-Null
. (Join-Path $PSScriptRoot 'common.ps1')
$summary = Join-Path $out 'summary.txt'

try {
    Write-Host ('WT_SESSION={0} WT_PROFILE_ID={1} TERM_PROGRAM={2}' -f $env:WT_SESSION, $env:WT_PROFILE_ID, $env:TERM_PROGRAM)
    $repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking -ErrorAction Stop
    $mod = Get-Module TerminalStyles
    Write-Host ('TerminalStyles {0} at {1}' -f $mod.Version, $mod.ModuleBase)

    $hostExe = & $mod { Find-WTHostExePath }
    Write-Host "Windows Terminal host found by tstyles: $hostExe"
    $settings = $null
    if ($hostExe) {
        $settings = Join-Path (Join-Path (Split-Path -Parent $hostExe) 'settings') 'settings.json'
        $deadline = (Get-Date).AddSeconds(30)
        while (-not (Test-Path -LiteralPath $settings) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }
    }
    Write-Host ('Terminal kind: {0}; settings.json tstyles will edit: {1}' -f (& $mod { Get-TerminalKind }), (& $mod { Find-WTSettingsPath }))

    $first = @('eva', 'neon-rain', 'kitty')
    $all = Get-ChildItem -LiteralPath (Join-Path $mod.ModuleBase 'styles') -Directory | ForEach-Object Name
    $styles = @($first) + @($all | Where-Object { $first -notcontains $_ })

    $i = 1
    foreach ($s in $styles) {
        $i++
        $tag = '{0:D2}-{1}' -f $i, $s
        Clear-Host
        tstyles $s *>&1 | Tee-Object -LiteralPath (Join-Path $out "$tag-apply.txt") | Out-Host

        $line = "${s}: settings.json not found"
        if ($settings -and (Test-Path -LiteralPath $settings)) {
            try {
                $json = Get-Content -LiteralPath $settings -Raw | ConvertFrom-Json
                $p = @($json.profiles.list | Where-Object { $_.guid -eq $env:WT_PROFILE_ID })[0]
                $line = '{0}: stretch={1} align={2} opacity={3} image={4}' -f $s, $p.backgroundImageStretchMode, $p.backgroundImageAlignment, $p.backgroundImageOpacity, $p.backgroundImage
            } catch {
                $line = "${s}: could not read settings.json: $($_.Exception.Message)"
            }
        }
        Add-Content -LiteralPath $summary -Value $line
        Write-Host ''
        Write-Host $line
        Get-ChildItem -LiteralPath $env:WINDIR -File | Select-Object -First 8 |
            Format-Table Mode, LastWriteTime, Length, Name -AutoSize | Out-Host

        Start-Sleep -Seconds 7
        Save-Shot (Join-Path $out "$tag.png")
    }
} catch {
    Write-Host ("inner.ps1 failed: {0}" -f ($_ | Out-String))
} finally {
    Set-Content -LiteralPath (Join-Path $out 'done.txt') -Value 'done'
    Stop-Transcript | Out-Null
}
