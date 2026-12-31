# Pester 5 tests: Read-StyleJson reads the scene a style wears.
#
# Read-StyleJson is the one reader of a style's scheme.json and theme.json
# (tests/Style-Json-One-Reader.Tests.ps1), so teaching IT about scenes is what
# makes the Windows Terminal merge, the WezTerm and VS Code writers, the OSC
# packet and the swatches follow a scene without any of them knowing scenes
# exist. What it returns for a style with an active scene:
#
#   scheme.json  the scene's own file, under the STYLE's scheme name -- one
#                name per style, so Windows Terminal holds one scheme for it
#                however many scenes it has worn.
#   theme.json   the style's, with the fields the scene's file names laid over
#                it; never colorScheme, for the same reason.
#
# The fixture is a user style under a $TestDrive data root; the operator's own
# record and styles are never read.

#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $script:repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null

    function script:Set-FixtureFile([string]$Path, [string]$Text) {
        $dir = Split-Path -Parent $Path
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [System.IO.File]::WriteAllText($Path, $Text, [System.Text.UTF8Encoding]::new($false))
    }
}

Describe 'Read-StyleJson and scenes' {

    BeforeEach {
        $script:root = Join-Path $TestDrive ('data-' + [guid]::NewGuid().ToString('n'))
        $script:fx = Join-Path (Join-Path $script:root 'styles') 'fx'
        Set-FixtureFile (Join-Path $script:fx 'scheme.json') '{ "name": "fx", "background": "#111111", "foreground": "#eeeeee" }'
        Set-FixtureFile (Join-Path $script:fx 'theme.json')  '{ "colorScheme": "fx", "backgroundImageOpacity": 0.4, "tabColor": "#aaaaaa" }'
        Set-FixtureFile (Join-Path $script:fx 'scenes/rain/scheme.json')  '{ "name": "other", "background": "#222222", "foreground": "#dddddd" }'
        Set-FixtureFile (Join-Path $script:fx 'scenes/rain/theme.json')   '{ "colorScheme": "other", "tabColor": "#bbbbbb", "cursorColor": "#cccccc" }'
        Set-FixtureFile (Join-Path $script:fx 'scenes/night/scheme.json') '{ "background": "#333333", "foreground": "#cccccc" }'

        $script:plain = Join-Path (Join-Path $script:root 'styles') 'plain'
        Set-FixtureFile (Join-Path $script:plain 'scheme.json') '{ "name": "plain", "background": "#444444" }'
        Set-FixtureFile (Join-Path $script:plain 'theme.json')  '{ "colorScheme": "plain", "tabColor": "#555555" }'

        InModuleScope TerminalStyles -Parameters @{ Root = $script:root } {
            $script:TStylesDataRoot = $Root
            Clear-PendingStyleScene -StyleName 'fx'
            Clear-PendingStyleScene -StyleName 'plain'
        }
    }

    Context 'no scene recorded' {
        It 'reads the style''s own scheme' {
            $s = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Read-StyleJson -StyleDir $D -FileName 'scheme.json' }
            $s.background | Should -BeExactly '#111111'
            $s.name       | Should -BeExactly 'fx'
        }
        It 'reads the style''s own theme' {
            $t = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Read-StyleJson -StyleDir $D -FileName 'theme.json' }
            $t.tabColor | Should -BeExactly '#aaaaaa'
        }
    }

    Context 'the day scene recorded' {
        It 'reads the style''s own scheme, which is the day scene' {
            $s = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'day' -Time 'day'
                Read-StyleJson -StyleDir $D -FileName 'scheme.json'
            }
            $s.background | Should -BeExactly '#111111'
        }
    }

    Context 'a scene with both files (rain)' {
        BeforeEach {
            InModuleScope TerminalStyles { Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night' }
        }

        It 'reads the scene''s colours' {
            $s = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Read-StyleJson -StyleDir $D -FileName 'scheme.json' }
            $s.background | Should -BeExactly '#222222'
            $s.foreground | Should -BeExactly '#dddddd'
        }

        It 'keeps the style''s scheme name, not the one in the scene''s file' {
            $s = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Read-StyleJson -StyleDir $D -FileName 'scheme.json' }
            $s.name | Should -BeExactly 'fx'
        }

        It 'lays the scene''s theme fields over the style''s' {
            $t = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Read-StyleJson -StyleDir $D -FileName 'theme.json' }
            $t.tabColor               | Should -BeExactly '#bbbbbb' -Because 'the scene names it'
            $t.PSObject.Properties['cursorColor'] | Should -BeNullOrEmpty -Because 'a field the style''s own theme.json does not have is ignored: the next scene could not take it off the profile again'
            $t.backgroundImageOpacity | Should -Be 0.4              -Because 'a field the scene does not name is the style''s'
        }

        It 'ignores a scene''s theme.json when the style has none of its own' {
            Remove-Item -LiteralPath (Join-Path $script:fx 'theme.json') -Force
            InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Read-StyleJson -StyleDir $D -FileName 'theme.json' } |
                Should -BeNullOrEmpty
        }

        It 'keeps the style''s colorScheme, not the one in the scene''s theme' {
            $t = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Read-StyleJson -StyleDir $D -FileName 'theme.json' }
            $t.colorScheme | Should -BeExactly 'fx'
        }

        It 'follows a pending choice over the record' {
            $s = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } {
                Set-PendingStyleScene -StyleName 'fx' -Scene 'night' -Time 'night'
                try { Read-StyleJson -StyleDir $D -FileName 'scheme.json' }
                finally { Clear-PendingStyleScene -StyleName 'fx' }
            }
            $s.background | Should -BeExactly '#333333'
        }
    }

    Context 'a scene with a scheme only (night)' {
        BeforeEach {
            InModuleScope TerminalStyles { Set-StyleSceneRecord -StyleName 'fx' -Scene 'night' -Time 'night' }
        }

        It 'gives the scheme the style''s name when the scene''s file names none' {
            $s = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Read-StyleJson -StyleDir $D -FileName 'scheme.json' }
            $s.background | Should -BeExactly '#333333'
            $s.name       | Should -BeExactly 'fx'
        }

        It 'reads the style''s theme unchanged' {
            $t = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Read-StyleJson -StyleDir $D -FileName 'theme.json' }
            $t.tabColor               | Should -BeExactly '#aaaaaa'
            $t.backgroundImageOpacity | Should -Be 0.4
            $t.colorScheme            | Should -BeExactly 'fx'
        }
    }

    Context 'a scene whose file cannot be read' {
        BeforeEach {
            InModuleScope TerminalStyles { Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night' }
        }

        It 'throws naming the style and the scene''s file when scheme.json holds <Label>' -ForEach @(
            @{ Label = 'a parse error'; Text = '{ "background": ' }
            @{ Label = 'an array';      Text = '[]' }
            @{ Label = 'nothing';       Text = '' }
        ) {
            Set-FixtureFile (Join-Path $script:fx 'scenes/rain/scheme.json') $Text
            $err = $null
            try { InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Read-StyleJson -StyleDir $D -FileName 'scheme.json' } }
            catch { $err = "$($_.Exception.Message)" }
            $err | Should -Not -BeNullOrEmpty
            $err | Should -Match ([regex]::Escape("fx's scenes/rain/scheme.json"))
            $err | Should -Match 'tstyles delete fx'
        }

        It 'throws naming the scene''s theme.json when that is the broken one' {
            Set-FixtureFile (Join-Path $script:fx 'scenes/rain/theme.json') '[ 1 ]'
            $err = $null
            try { InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Read-StyleJson -StyleDir $D -FileName 'theme.json' } }
            catch { $err = "$($_.Exception.Message)" }
            $err | Should -Match ([regex]::Escape("fx's scenes/rain/theme.json"))
        }

        It 'Get-StyleUnreadableFile reports the scene''s file, with the same message' {
            Set-FixtureFile (Join-Path $script:fx 'scenes/rain/scheme.json') '['
            $r = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Get-StyleUnreadableFile -StyleDir $D }
            $r | Should -Not -BeNullOrEmpty
            $r.File    | Should -BeExactly 'scenes/rain/scheme.json' -Because 'the list and the picker print File, and the broken file is the scene''s'
            $r.Message | Should -Match ([regex]::Escape("fx's scenes/rain/scheme.json"))
        }

        It 'Get-StyleUnreadableFile still reports the style''s own file by its bare name' {
            Set-FixtureFile (Join-Path $script:fx 'theme.json') '['
            $r = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Get-StyleUnreadableFile -StyleDir $D }
            $r.File | Should -BeExactly 'theme.json'
        }

        It 'does not report a broken scene the style is not wearing' {
            Set-FixtureFile (Join-Path $script:fx 'scenes/night/scheme.json') '['
            InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Get-StyleUnreadableFile -StyleDir $D } |
                Should -BeNullOrEmpty
        }
    }

    Context '-NoScene: the style''s own files, whatever scene it wears' {
        BeforeEach {
            InModuleScope TerminalStyles { Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night' }
        }

        It 'reads the style''s own scheme' {
            $s = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Read-StyleJson -StyleDir $D -FileName 'scheme.json' -NoScene }
            $s.background | Should -BeExactly '#111111'
        }

        It 'reads the style''s own theme' {
            $t = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Read-StyleJson -StyleDir $D -FileName 'theme.json' -NoScene }
            $t.tabColor | Should -BeExactly '#aaaaaa'
            $t.PSObject.Properties['cursorColor'] | Should -BeNullOrEmpty
        }

        It 'works with lib/stylefiles.ps1 loaded on its own, as the site builder loads it' {
            # scripts/build-theme-pages.py and tests/Theme-Pages.Tests.ps1 dot-source
            # three files of the library and nothing else: no lib/scenes.ps1, no data
            # root. The published pages show a style's own colours, so they pass
            # -NoScene, and that path must not reach for anything in scenes.ps1 --
            # including for a style that HAS a scenes folder. A fresh runspace,
            # so this module's functions are not there to hide a missing one.
            $ps = [powershell]::Create()
            try {
                [void]$ps.AddScript({
                    param($Root, $StyleDir)
                    $ErrorActionPreference = 'Stop'
                    . (Join-Path $Root 'lib/share.ps1')
                    . (Join-Path $Root 'lib/wtsettings.ps1')
                    . (Join-Path $Root 'lib/stylefiles.ps1')
                    (Read-StyleJson -StyleDir $StyleDir -FileName 'scheme.json' -NoScene).background
                }).AddArgument($script:repoRoot).AddArgument($script:fx)
                $out = @($ps.Invoke())
                $ps.HadErrors | Should -BeFalse -Because ($ps.Streams.Error | Out-String)
                $out[0] | Should -BeExactly '#111111'
            } finally { $ps.Dispose() }
        }
    }

    Context 'a style with no scenes folder' {
        It 'reads exactly what it did before, whatever the record says' {
            $r = InModuleScope TerminalStyles -Parameters @{ D = $script:plain } {
                Set-StyleSceneRecord -StyleName 'plain' -Scene 'rain' -Time 'night'
                @{ S = (Read-StyleJson -StyleDir $D -FileName 'scheme.json'); T = (Read-StyleJson -StyleDir $D -FileName 'theme.json') }
            }
            $r.S.background  | Should -BeExactly '#444444'
            $r.S.name        | Should -BeExactly 'plain'
            $r.T.tabColor    | Should -BeExactly '#555555'
            $r.T.colorScheme | Should -BeExactly 'plain'
        }

        It 'never reads the scene record' {
            InModuleScope TerminalStyles -Parameters @{ D = $script:plain } {
                Mock Get-StyleSceneRecord { throw 'the record must not be read' }
                [void](Read-StyleJson -StyleDir $D -FileName 'scheme.json')
                [void](Read-StyleJson -StyleDir $D -FileName 'theme.json')
                Should -Invoke Get-StyleSceneRecord -Times 0 -Exactly
            }
        }
    }

    Context 'every bundled style' {
        It 'has no scenes folder yet, so nothing shipped changes' {
            $styles = Join-Path $script:repoRoot 'styles'
            @(Get-ChildItem -LiteralPath $styles -Directory |
                Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'scenes') }).Count | Should -Be 0
        }
    }
}
