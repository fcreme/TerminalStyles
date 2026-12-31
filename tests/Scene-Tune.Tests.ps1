# Pester 5 tests: the tuner and a style that has scenes.
#
# One rule: the tuner works on a style's OWN files -- its `day` scene -- and a
# style it saves has no scenes.
#
#   * It reads the base with -NoScene, so what it previews, what it saves and
#     what a re-tune compares against do not depend on the hour the base was
#     last applied. Without that, an Overwrite at night wrote the brightened
#     NIGHT palette over the day files, and a child tuned at night reopened by
#     day with its sliders at 0 and a "no longer match" warning.
#   * A save that REPLACES another style removes that style's scenes folder.
#     Left behind, the old scenes went on answering for the new style: the
#     prompt said "will be REPLACED" and the old night colours came back.
#   * A save over the style being tuned keeps its scenes, and says so.
#
# Data root under $TestDrive; nothing here applies a style or touches a
# terminal.

#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeDiscovery {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}

BeforeAll {
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $script:repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}

Describe 'the tuner reads a style''s own files' {
    It 'every Read-StyleJson in lib/tune.ps1 passes -NoScene' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile(
            (Join-Path $script:repoRoot 'lib/tune.ps1'), [ref]$null, [ref]$null)
        $reads = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Read-StyleJson' }, $true))
        $reads.Count | Should -BeGreaterThan 0
        foreach ($r in $reads) {
            $r.Extent.Text | Should -Match '-NoScene\b' -Because "line $($r.Extent.StartLineNumber) reads a style the tuner is working on"
        }
    }
}

Describe 'tuning a style that has scenes' {
    InModuleScope TerminalStyles {

        BeforeEach {
            $script:TStylesDataRoot = Join-Path $TestDrive ('data-' + [guid]::NewGuid().ToString('n'))
            $utf8 = [System.Text.UTF8Encoding]::new($false)
            $styles = Join-Path $script:TStylesDataRoot 'styles'

            # fx: day #101010, rain #202020; wearing rain.
            $script:fx = Join-Path $styles 'fx'
            New-Item -ItemType Directory -Force -Path (Join-Path (Join-Path $script:fx 'scenes') 'rain') | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:fx 'scheme.json'),
                '{"name":"fx","background":"#101010","foreground":"#f0f0f0"}', $utf8)
            [System.IO.File]::WriteAllText((Join-Path $script:fx 'theme.json'),
                '{"colorScheme":"fx","tabColor":"#aaaaaa"}', $utf8)
            [System.IO.File]::WriteAllText((Join-Path (Join-Path (Join-Path $script:fx 'scenes') 'rain') 'scheme.json'),
                '{"background":"#202020","foreground":"#e0e0e0"}', $utf8)
            [System.IO.File]::WriteAllText((Join-Path (Join-Path (Join-Path $script:fx 'scenes') 'rain') 'theme.json'),
                '{"tabColor":"#bbbbbb"}', $utf8)

            # plain: an ordinary style to tune from.
            $script:plain = Join-Path $styles 'plain'
            New-Item -ItemType Directory -Force -Path $script:plain | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:plain 'scheme.json'),
                '{"name":"plain","background":"#aa0000","foreground":"#f0f0f0"}', $utf8)

            # mine: tuned from fx at 0/0, so its colours are fx's own.
            $script:mine = Join-Path $styles 'mine'
            New-Item -ItemType Directory -Force -Path $script:mine | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:mine 'scheme.json'),
                '{"name":"mine","background":"#101010","foreground":"#f0f0f0"}', $utf8)
            [System.IO.File]::WriteAllText((Join-Path $script:mine 'tune.json'), '{"base":"fx"}', $utf8)

            foreach ($n in 'fx', 'plain', 'mine') { Clear-PendingStyleScene -StyleName $n }
            Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
        }

        It 'a re-tune compares against the base''s own colours, whatever scene the base wears' {
            Test-TuneAdjustmentsHold -StyleDir $script:mine -BaseDir $script:fx -Brightness 0 -Saturation 0 | Should -BeTrue
        }

        It 'builds the tuned theme from the base''s own theme.json' {
            $t = New-TunedThemeObject -BaseStyleDir $script:fx -ColorScheme 'mine'
            $t.tabColor | Should -BeExactly '#aaaaaa'
        }

        It 'Get-TunedBaseBackground is the base''s own picture, not its scene''s' {
            $cache = Join-Path (Join-Path $script:TStylesDataRoot 'cache') 'fx'
            New-Item -ItemType Directory -Force -Path (Join-Path (Join-Path $cache 'scenes') 'rain') | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $cache 'background.gif'), 'x')
            [System.IO.File]::WriteAllText((Join-Path (Join-Path (Join-Path $cache 'scenes') 'rain') 'background.gif'), 'x')
            $got = Get-TunedBaseBackground -StyleDir $script:mine -NoFetch
            [System.IO.Path]::GetFullPath($got) | Should -Be ([System.IO.Path]::GetFullPath((Join-Path $cache 'background.gif')))
        }

        Context 'a save that replaces a style with scenes' {
            It 'plans to remove its scenes folder, and the question says so' {
                $plan = Get-TuneSavePlan -SaveName 'fx' -BaseStyleDir $script:plain -OpenedStyleDir $script:plain
                $plan.Replacing | Should -BeTrue
                $plan.Removes   | Should -Contain 'scenes'
                Get-TuneReplaceWarning -Plan $plan | Should -Match 'scenes'
            }

            It 'removes the scenes, so the saved colours are the ones read afterwards' {
                $saved = [pscustomobject]@{ name = 'plain'; background = '#aa0000'; foreground = '#f0f0f0' }
                Save-TunedStyle -AdjustedScheme $saved -SaveName 'fx' -BaseStyleDir $script:plain -BaseName 'plain' `
                    -OpenedStyleDir $script:plain -Brightness 0 -Saturation 0 | Out-Null
                Test-Path -LiteralPath (Join-Path $script:fx 'scenes') | Should -BeFalse
                (Read-StyleJson -StyleDir $script:fx -FileName 'scheme.json').background | Should -BeExactly '#aa0000' `
                    -Because 'a night record must not bring the replaced style''s night colours back'
            }
        }

        Context 'a save over the style being tuned' {
            It 'keeps its scenes, and the question says only its own colours change' {
                $plan = Get-TuneSavePlan -SaveName 'fx' -BaseStyleDir $script:fx -OpenedStyleDir $script:fx
                $plan.Replacing | Should -BeFalse
                $plan.Removes   | Should -Not -Contain 'scenes'
                $q = Get-TuneReplaceWarning -Plan $plan
                $q | Should -Match 'scenes'
                $q | Should -Match 'day'
            }

            It 'says nothing about scenes for a style that has none' {
                $plan = Get-TuneSavePlan -SaveName 'plain' -BaseStyleDir $script:plain -OpenedStyleDir $script:plain
                Get-TuneReplaceWarning -Plan $plan | Should -Not -Match 'scene'
            }
        }
    }
}
