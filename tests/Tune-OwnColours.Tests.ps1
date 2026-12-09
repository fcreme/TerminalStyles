# Pester 5 tests: `tstyles tune` opens on the colours a style has now, and reuses
# the brightness and saturation it saved only when base + those numbers still give
# exactly those colours. Otherwise a save would put the base's colours over them.
# Run: Invoke-Pester -Path tests
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeDiscovery {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}
BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}

Describe 'a tuned style keeps its colours' {
    InModuleScope TerminalStyles {
        BeforeAll {
            . (Join-Path $PSScriptRoot 'Assert-SameBytes.ps1')
            $script:enc = [System.Text.UTF8Encoding]::new($false)

            function script:Set-Colours([string]$Dir, [string]$Background) {
                [void][System.IO.Directory]::CreateDirectory($Dir)
                [System.IO.File]::WriteAllText((Join-Path $Dir 'scheme.json'),
                    ('{"name":"' + (Split-Path -Leaf $Dir) + '","background":"' + $Background + '","foreground":"#ffe8e8"}'), $script:enc)
            }
            function script:Set-Tune([string]$Json) {
                [System.IO.File]::WriteAllText((Join-Path $script:night 'tune.json'), $Json, $script:enc)
            }
            # What a style paints, with the sliders where they are.
            function script:Get-Look([string]$Dir, [int]$Brightness = 0, [int]$Saturation = 0) {
                Get-SchemeOscPacket -Scheme (Get-AdjustedScheme -Brightness $Brightness -Saturation $Saturation `
                    -Scheme (Read-StyleJson -StyleDir $Dir -FileName 'scheme.json'))
            }
            # `tstyles tune <Name>`, the brightness knob moved by -Press, and a save.
            function script:Invoke-Tune([string]$Name, [int]$Press = 0, [string]$SaveAs = $Name) {
                $dir  = Get-StyleDir -StyleName $Name
                $seed = Resolve-TuneSeed -StyleName $Name -StyleDir $dir
                $b    = $seed.Brightness + $Press
                $from = Read-StyleJson -StyleDir $seed.BaseDir -FileName 'scheme.json'
                $lineage = if ($seed.LineageBase) { $seed.LineageBase } else { $seed.BaseName }
                [void](Save-TunedStyle -SaveName $SaveAs -OpenedStyleDir $dir `
                    -AdjustedScheme (Get-AdjustedScheme -Scheme $from -Brightness $b -Saturation $seed.Saturation) `
                    -BaseStyleDir $seed.BaseDir -BaseName $seed.BaseName -LineageBase $lineage `
                    -Brightness $b -Saturation $seed.Saturation -Opacity 100 -FontFace 'Menlo' -FontSize 12)
            }
        }
        BeforeEach {
            $script:savedData   = $script:TStylesDataRoot
            $script:savedModule = $script:TStylesModuleRoot
            $script:TStylesDataRoot   = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesModuleRoot = $script:TStylesDataRoot
            $script:eva   = Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'eva'
            $script:night = Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'eva-night'
            script:Set-Colours $script:eva '#602040'
            script:Invoke-Tune 'eva' -35 'eva-night'
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
        }

        It 'opens on them, and a save keeps them: <Case>' -ForEach @(
            @{ Case = 'nothing changed';                             Slider = -35; Says = $null }
            @{ Case = 'eva rewritten with the same colours';         Slider = -35; Says = $null }
            @{ Case = 'saved before fingerprints existed';           Slider = -35; Says = $null }
            @{ Case = 'eva changed';                                 Slider = 0;   Says = "no longer match 'eva'" }
            @{ Case = 'its own scheme.json edited';                  Slider = 0;   Says = "no longer match 'eva'" }
            @{ Case = 'eva''s scheme.json broken';                   Slider = 0;   Says = "no longer match 'eva'" }
            @{ Case = 'eva gone';                                    Slider = 0;   Says = "'eva' is gone" }
            @{ Case = 'saved while eva was gone, and eva back';      Slider = 0;   Says = $null }
            @{ Case = 'saved by an older version after eva changed'; Slider = 0;   Says = $null }
            @{ Case = 'the same, with the brightness moved';         Slider = 0;   Says = "no longer match 'eva'" }
            @{ Case = 'the same, with the saturation moved';         Slider = 0;   Says = "no longer match 'eva'" }
            @{ Case = 'a hand-made tune.json that only names eva';   Slider = 0;   Says = $null }
        ) {
            switch ($Case) {
                'eva rewritten with the same colours' {
                    [System.IO.File]::WriteAllText((Join-Path $script:eva 'scheme.json'),
                        '{ "foreground": "#FFE8E8", "name": "eva", "background": "#602040" }', $script:enc)
                }
                'saved before fingerprints existed' { script:Set-Tune '{"base":"eva","brightness":-35,"saturation":0}' }
                'eva changed'                       { script:Invoke-Tune 'eva' -20 }
                'its own scheme.json edited'        { script:Set-Colours $script:night '#204060' }
                'eva''s scheme.json broken' {
                    [System.IO.File]::WriteAllText((Join-Path $script:eva 'scheme.json'), '{ not json', $script:enc)
                }
                'eva gone'                          { Remove-Item -LiteralPath $script:eva -Recurse -Force }
                'saved while eva was gone, and eva back' {
                    $parked = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
                    Move-Item -LiteralPath $script:eva -Destination $parked
                    script:Invoke-Tune 'eva-night' -10
                    Move-Item -LiteralPath $parked -Destination $script:eva
                }
                # The base's fingerprint, beside numbers measured from the style.
                { $_ -match '^(saved by an older version|the same, with)' } {
                    script:Invoke-Tune 'eva' -20
                    $b = if ($Case -match 'brightness') { -10 } else { 0 }
                    $s = if ($Case -match 'saturation') { 10 } else { 0 }
                    script:Set-Tune ('{"base":"eva","baseFingerprint":"' + (Get-StyleSchemeFingerprint -StyleDir $script:eva) +
                        '","brightness":' + $b + ',"saturation":' + $s + '}')
                }
                'a hand-made tune.json that only names eva' {
                    script:Set-Colours $script:night '#204060'
                    script:Set-Tune '{"base":"eva"}'
                }
            }
            $own  = script:Get-Look $script:night
            $seed = Resolve-TuneSeed -StyleName 'eva-night' -StyleDir $script:night

            Assert-SameBytes -Expected $own -Because 'the tuner opens on the colours the style has' `
                -Actual (script:Get-Look $seed.BaseDir $seed.Brightness $seed.Saturation)
            $seed.Brightness | Should -Be $Slider
            $said = @(Get-TuneSeedNotice -Seed $seed | ForEach-Object { $_.Text }) -join ' '
            if ($Says) { $said | Should -Match $Says } else { $said | Should -BeNullOrEmpty }

            foreach ($n in 1, 2) {
                script:Invoke-Tune 'eva-night'
                Assert-SameBytes -Actual (script:Get-Look $script:night) -Expected $own -Because "save $n changed no knob"
            }
            $after = Resolve-TuneSeed -StyleName 'eva-night' -StyleDir $script:night
            @(Get-TuneSeedNotice -Seed $after).Count | Should -Be 0 -Because 'the save settled it'
            ([System.IO.File]::ReadAllText((Join-Path $script:night 'tune.json')) | ConvertFrom-Json).base |
                Should -Be 'eva' -Because 'its background comes through the base'
        }

        It 'keeps a change made on its own colours, and starts from 0 next time' {
            script:Invoke-Tune 'eva' -20
            $want = script:Get-Look $script:night -10
            script:Invoke-Tune 'eva-night' -10
            Assert-SameBytes -Actual (script:Get-Look $script:night) -Expected $want

            $seed = Resolve-TuneSeed -StyleName 'eva-night' -StyleDir $script:night
            Assert-SameBytes -Expected $want -Actual (script:Get-Look $seed.BaseDir $seed.Brightness $seed.Saturation)
            @(Get-TuneSeedNotice -Seed $seed).Count | Should -Be 0 -Because 'nothing was dropped: the save made the colours its own'
        }

        It 'a copy of a style on its own colours is on its own colours too' {
            script:Invoke-Tune 'eva' -20
            $want = script:Get-Look $script:night -10
            script:Invoke-Tune 'eva-night' -10 'eva-late'

            $seed = Resolve-TuneSeed -StyleName 'eva-late' -StyleDir (Get-StyleDir -StyleName 'eva-late')
            $seed.Brightness | Should -Be 0
            Assert-SameBytes -Expected $want -Actual (script:Get-Look $seed.BaseDir $seed.Brightness $seed.Saturation)
            @(Get-TuneSeedNotice -Seed $seed).Count | Should -Be 0 -Because 'the save marked the colours as its own'
        }

        It 'previews the background of <From>: <Case>' -ForEach @(
            @{ Case = 'on its base''s colours';                     From = 'eva' }
            @{ Case = 'on its own colours';                         From = 'eva' }
            @{ Case = 'on its own colours, with an image of its own'; From = 'eva-night' }
        ) {
            if ($Case -match 'own colours') { script:Invoke-Tune 'eva' -20 }
            if ($Case -match 'image') { [System.IO.File]::WriteAllText((Join-Path $script:night 'background.png'), 'png') }
            Get-TunePreviewBase -Seed (Resolve-TuneSeed -StyleName 'eva-night' -StyleDir $script:night) | Should -Be $From
        }
    }
}
