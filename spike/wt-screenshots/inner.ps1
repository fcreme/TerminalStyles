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

    # Diagnostic: kitty's corner GIF did not appear in the first run. Kitty is
    # the only style with the retro effect, acrylic and stretch 'none' together,
    # so turn each off in turn in settings.json and screenshot every variant.
    if ($settings -and (Test-Path -LiteralPath $settings)) {
        Clear-Host
        tstyles kitty *>&1 | Out-Host
        $diag = Join-Path $out 'kitty-diagnostic.txt'
        $bg = @((Get-Content -LiteralPath $settings -Raw | ConvertFrom-Json).profiles.list | Where-Object { $_.guid -eq $env:WT_PROFILE_ID })[0].backgroundImage
        $bgInfo = if ($bg -and (Test-Path -LiteralPath $bg)) { '{0} bytes' -f (Get-Item -LiteralPath $bg).Length } else { 'MISSING' }
        Add-Content -LiteralPath $diag -Value "backgroundImage=$bg ($bgInfo)"
        $variants = [ordered]@{
            'a-as-applied'        = @{}
            'b-retro-off'         = @{ 'experimental.retroTerminalEffect' = $false }
            'c-acrylic-off'       = @{ 'useAcrylic' = $false; 'opacity' = 100 }
            'd-retro-acrylic-off' = @{ 'experimental.retroTerminalEffect' = $false; 'useAcrylic' = $false; 'opacity' = 100 }
            'e-stretch-fill'      = @{ 'backgroundImageStretchMode' = 'uniformToFill'; 'backgroundImageAlignment' = 'center' }
        }
        $original = Get-Content -LiteralPath $settings -Raw
        foreach ($name in $variants.Keys) {
            $json = $original | ConvertFrom-Json
            $p = @($json.profiles.list | Where-Object { $_.guid -eq $env:WT_PROFILE_ID })[0]
            foreach ($k in $variants[$name].Keys) {
                $p | Add-Member -NotePropertyName $k -NotePropertyValue $variants[$name][$k] -Force
            }
            Set-Content -LiteralPath $settings -Value ($json | ConvertTo-Json -Depth 30) -Encoding utf8
            Clear-Host
            $line = 'kitty {0}: retro={1} acrylic={2} opacity={3} stretch={4} align={5}' -f $name, $p.'experimental.retroTerminalEffect', $p.useAcrylic, $p.opacity, $p.backgroundImageStretchMode, $p.backgroundImageAlignment
            Write-Host $line
            Add-Content -LiteralPath $diag -Value $line
            Start-Sleep -Seconds 9
            Save-Shot (Join-Path $out "90-kitty-$name.png")
        }
    }
} catch {
    Write-Host ("inner.ps1 failed: {0}" -f ($_ | Out-String))
} finally {
    Set-Content -LiteralPath (Join-Path $out 'done.txt') -Value 'done'
    Stop-Transcript | Out-Null
}
