# Pester 5 tests: a scene has its own background.
#
# Where a scene's picture is looked for, in order:
#
#   <style>/scenes/<scene>/background.<ext>          a file in the style folder
#   <data root>/cache/<style>/scenes/<scene>/        the download cache
#   .../gifs/<style>-<scene>.<ext>                   the gifs branch, flat-named
#
# and when the scene has none, the style's own background (the `day` scene's)
# exactly as for a style without scenes. The cache sits INSIDE the style's
# cache folder, so whatever is done with cache/<style> -- delete, uninstall --
# covers its scenes with no code of its own.
#
# Nothing here reaches the network: every lookup is -NoFetch, or runs against a
# mocked Invoke-WebRequest. The data root is under $TestDrive.

#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $script:repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null

    function script:Set-FixtureFile([string]$Path, [string]$Text = 'x') {
        $dir = Split-Path -Parent $Path
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [System.IO.File]::WriteAllText($Path, $Text, [System.Text.UTF8Encoding]::new($false))
    }
}

Describe 'a scene''s background' {

    BeforeEach {
        $script:root  = Join-Path $TestDrive ('data-' + [guid]::NewGuid().ToString('n'))
        $script:fx    = Join-Path (Join-Path $script:root 'styles') 'fx'
        $script:cache = Join-Path (Join-Path $script:root 'cache') 'fx'
        Set-FixtureFile (Join-Path $script:fx 'scheme.json') '{ "name": "fx", "background": "#111111" }'
        Set-FixtureFile (Join-Path $script:fx 'scenes/rain/scheme.json')  '{ "background": "#222222" }'
        Set-FixtureFile (Join-Path $script:fx 'scenes/night/scheme.json') '{ "background": "#333333" }'

        $script:plain = Join-Path (Join-Path $script:root 'styles') 'plain'
        Set-FixtureFile (Join-Path $script:plain 'scheme.json') '{ "name": "plain" }'

        # A style tuned from fx: its own colours, fx's background.
        $script:tuned = Join-Path (Join-Path $script:root 'styles') 'mine'
        Set-FixtureFile (Join-Path $script:tuned 'scheme.json') '{ "name": "mine", "background": "#999999" }'
        Set-FixtureFile (Join-Path $script:tuned 'tune.json')   '{"base":"fx"}'

        InModuleScope TerminalStyles -Parameters @{ Root = $script:root } {
            $script:TStylesDataRoot = $Root
            foreach ($n in 'fx', 'plain', 'mine') { Clear-PendingStyleScene -StyleName $n }
        }
    }

    Context 'Get-StyleBundledBackground with a scene worn (rain)' {
        BeforeEach {
            InModuleScope TerminalStyles { Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night' }
        }

        It 'returns the scene''s cached file' {
            $want = Join-Path $script:cache 'scenes/rain/background.gif'
            Set-FixtureFile $want
            Set-FixtureFile (Join-Path $script:cache 'background.gif')
            $got = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Get-StyleBundledBackground -StyleDir $D -NoFetch }
            [System.IO.Path]::GetFullPath($got) | Should -Be ([System.IO.Path]::GetFullPath($want))
        }

        It 'prefers a file in the style''s own scene folder to the cache' {
            $want = Join-Path $script:fx 'scenes/rain/background.png'
            Set-FixtureFile $want
            Set-FixtureFile (Join-Path $script:cache 'scenes/rain/background.gif')
            $got = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Get-StyleBundledBackground -StyleDir $D -NoFetch }
            [System.IO.Path]::GetFullPath($got) | Should -Be ([System.IO.Path]::GetFullPath($want))
        }

        It 'prefers the scene''s file to a background in the style folder' {
            $want = Join-Path $script:cache 'scenes/rain/background.gif'
            Set-FixtureFile $want
            Set-FixtureFile (Join-Path $script:fx 'background.gif')
            $got = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Get-StyleBundledBackground -StyleDir $D -NoFetch }
            [System.IO.Path]::GetFullPath($got) | Should -Be ([System.IO.Path]::GetFullPath($want))
        }

        It 'falls back to the style''s own background when the scene has none' {
            $want = Join-Path $script:cache 'background.gif'
            Set-FixtureFile $want
            $got = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Get-StyleBundledBackground -StyleDir $D -NoFetch }
            [System.IO.Path]::GetFullPath($got) | Should -Be ([System.IO.Path]::GetFullPath($want))
        }

        It 'does not use another scene''s file' {
            Set-FixtureFile (Join-Path $script:cache 'scenes/night/background.gif')
            InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Get-StyleBundledBackground -StyleDir $D -NoFetch } |
                Should -BeNullOrEmpty
        }

        It 'makes no web request under -NoFetch' {
            InModuleScope TerminalStyles -Parameters @{ D = $script:fx } {
                Mock Invoke-WebRequest { throw 'no network in tests' }
                [void](Get-StyleBundledBackground -StyleDir $D -NoFetch)
                Should -Invoke Invoke-WebRequest -Times 0 -Exactly
            }
        }

        It 'does not reach for the network for a scene nobody is applying, even without -NoFetch' {
            # The Windows Terminal picker previews through the same merge an
            # apply uses, with no -NoFetch, on its input thread, trusting
            # Test-StyleResolved -- which knows only the style's own picture.
            # A scene's picture is therefore downloaded by the apply that
            # chose the scene and by nothing else: here the style's own
            # picture is on disk, the scene's is not, and no apply is under
            # way.
            $want = Join-Path $script:fx 'background.gif'
            Set-FixtureFile $want
            $got = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } {
                Mock Invoke-WebRequest { throw 'no network in tests' }
                $p = Get-StyleBundledBackground -StyleDir $D
                Should -Invoke Invoke-WebRequest -Times 0 -Exactly
                $p
            }
            [System.IO.Path]::GetFullPath($got) | Should -Be ([System.IO.Path]::GetFullPath($want))
        }

        It 'downloads fx-rain from the gifs branch into the scene''s cache folder' {
            $r = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } {
                $script:sceneTestUris = [System.Collections.Generic.List[string]]::new()
                Mock Invoke-WebRequest {
                    $script:sceneTestUris.Add([string]$Uri)
                    if ($OutFile) { [System.IO.File]::WriteAllText($OutFile, 'gif-bytes') }
                }
                # The apply that chose the scene is the one that downloads it.
                Set-PendingStyleScene -StyleName 'fx' -Scene 'rain' -Time 'night'
                try { $path = Get-StyleBundledBackground -StyleDir $D }
                finally { Clear-PendingStyleScene -StyleName 'fx' }
                @{ Path = $path; Uris = @($script:sceneTestUris) }
            }
            $r.Uris[0] | Should -BeExactly 'https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/fx-rain.gif'
            [System.IO.Path]::GetFullPath($r.Path) | Should -Be ([System.IO.Path]::GetFullPath((Join-Path $script:cache 'scenes/rain/background.gif')))
            Test-Path -LiteralPath $r.Path | Should -BeTrue
        }

        It 'asks for the style''s own picture when the gifs branch has none for the scene' {
            $r = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } {
                $script:sceneTestUris = [System.Collections.Generic.List[string]]::new()
                Mock Test-HttpNotFound { $true }
                Mock Invoke-WebRequest {
                    $script:sceneTestUris.Add([string]$Uri)
                    if ("$Uri" -like '*/fx.gif') {
                        if ($OutFile) { [System.IO.File]::WriteAllText($OutFile, 'gif-bytes') }
                        return
                    }
                    throw '404'
                }
                # The apply that chose the scene is the one that downloads it.
                Set-PendingStyleScene -StyleName 'fx' -Scene 'rain' -Time 'night'
                try { $path = Get-StyleBundledBackground -StyleDir $D }
                finally { Clear-PendingStyleScene -StyleName 'fx' }
                @{ Path = $path; Uris = @($script:sceneTestUris) }
            }
            [System.IO.Path]::GetFullPath($r.Path) | Should -Be ([System.IO.Path]::GetFullPath((Join-Path $script:cache 'background.gif')))
            @($r.Uris | Where-Object { $_ -like '*/fx-rain.*' }).Count | Should -BeGreaterThan 0
        }
    }

    Context 'Get-StyleBundledBackground with no scene worn' {
        It 'returns the style''s own cached file, ignoring scene files' {
            $want = Join-Path $script:cache 'background.gif'
            Set-FixtureFile $want
            Set-FixtureFile (Join-Path $script:cache 'scenes/rain/background.gif')
            $got = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Get-StyleBundledBackground -StyleDir $D -NoFetch }
            [System.IO.Path]::GetFullPath($got) | Should -Be ([System.IO.Path]::GetFullPath($want))
        }

        It 'does the same for the day scene' {
            $want = Join-Path $script:cache 'background.gif'
            Set-FixtureFile $want
            Set-FixtureFile (Join-Path $script:cache 'scenes/rain/background.gif')
            $got = InModuleScope TerminalStyles -Parameters @{ D = $script:fx } {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'day' -Time 'day'
                Get-StyleBundledBackground -StyleDir $D -NoFetch
            }
            [System.IO.Path]::GetFullPath($got) | Should -Be ([System.IO.Path]::GetFullPath($want))
        }
    }

    Context 'a style tuned from a style with scenes' {
        It 'shows the base''s own background, whatever scene the base wears' {
            $want = Join-Path $script:cache 'background.gif'
            Set-FixtureFile $want
            Set-FixtureFile (Join-Path $script:cache 'scenes/rain/background.gif')
            $got = InModuleScope TerminalStyles -Parameters @{ D = $script:tuned } {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                Get-StyleBundledBackground -StyleDir $D -NoFetch
            }
            [System.IO.Path]::GetFullPath($got) | Should -Be ([System.IO.Path]::GetFullPath($want))
        }

        It 'reads its own colours, not the base''s scene' {
            $s = InModuleScope TerminalStyles -Parameters @{ D = $script:tuned } {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                Read-StyleJson -StyleDir $D -FileName 'scheme.json'
            }
            $s.background | Should -BeExactly '#999999'
        }
    }

    Context 'Get-WezTermBackgroundCandidates' {
        It 'lists the scene''s cache paths ahead of the style''s own' {
            $c = @(InModuleScope TerminalStyles -Parameters @{ D = $script:fx } {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                Get-WezTermBackgroundCandidates -StyleDir $D
            })
            $sceneFirst = [System.IO.Path]::GetFullPath((Join-Path $script:cache 'scenes/rain/background.gif'))
            $ownFirst   = [System.IO.Path]::GetFullPath((Join-Path $script:cache 'background.gif'))
            $full = @($c | ForEach-Object { [System.IO.Path]::GetFullPath($_) })
            $full[0] | Should -Be $sceneFirst
            $full    | Should -Contain $ownFirst
            $full.IndexOf($sceneFirst) | Should -BeLessThan $full.IndexOf($ownFirst)
        }

        It 'is the scene''s own file when the style folder holds one' {
            $want = Join-Path $script:fx 'scenes/rain/background.png'
            Set-FixtureFile $want
            $c = @(InModuleScope TerminalStyles -Parameters @{ D = $script:fx } {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                Get-WezTermBackgroundCandidates -StyleDir $D
            })
            $c.Count | Should -Be 1
            [System.IO.Path]::GetFullPath($c[0]) | Should -Be ([System.IO.Path]::GetFullPath($want))
        }

        It 'is unchanged for a style with no scene worn' {
            $c = @(InModuleScope TerminalStyles -Parameters @{ D = $script:fx } { Get-WezTermBackgroundCandidates -StyleDir $D })
            @($c | Where-Object { $_ -match 'scenes' }).Count | Should -Be 0
            [System.IO.Path]::GetFullPath($c[0]) | Should -Be ([System.IO.Path]::GetFullPath((Join-Path $script:cache 'background.gif')))
        }

        It 'for a tuned style lists only the base''s own cache' {
            $c = @(InModuleScope TerminalStyles -Parameters @{ D = $script:tuned } {
                Set-StyleSceneRecord -StyleName 'fx' -Scene 'rain' -Time 'night'
                Get-WezTermBackgroundCandidates -StyleDir $D
            })
            @($c | Where-Object { $_ -match 'scenes' }).Count | Should -Be 0
        }
    }
}
