# Pester 5 tests: a knob the style does not set stays unset in the tuner. Opacity,
# font face and font size used to start at 100, the first font on the machine and
# 12, and every save wrote all three, so tuning brightness gave a style a font and
# an opacity nobody chose.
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

Describe 'a knob nobody set stays unset' {
    InModuleScope TerminalStyles {
        BeforeAll {
            $script:enc = [System.Text.UTF8Encoding]::new($false)

            # A style folder holding the JSON it is given; scheme.json is always
            # {"name":"<name>"}, so adjustments always hold.
            function script:New-KnobStyle([string]$Name, [string]$Theme, [string]$Tune) {
                $dir = Join-Path (Join-Path $script:TStylesDataRoot 'styles') $Name
                [void][System.IO.Directory]::CreateDirectory($dir)
                [System.IO.File]::WriteAllText((Join-Path $dir 'scheme.json'), ('{"name":"' + $Name + '"}'), $script:enc)
                if ($Theme) { [System.IO.File]::WriteAllText((Join-Path $dir 'theme.json'), $Theme, $script:enc) }
                if ($Tune)  { [System.IO.File]::WriteAllText((Join-Path $dir 'tune.json'),  $Tune,  $script:enc) }
                return $dir
            }
        }
        BeforeEach {
            $script:savedData   = $script:TStylesDataRoot
            $script:savedModule = $script:TStylesModuleRoot
            $script:TStylesDataRoot   = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesModuleRoot = $script:TStylesDataRoot
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
        }

        It 'reads <Json>' -ForEach @(
            @{ Json = '{"opacity":85,"font":{"face":"Hack","size":14}}';          Opacity = 85;    Face = 'Hack'; Size = 14 }
            @{ Json = '{"opacity":0}';                                            Opacity = 0;     Face = $null;  Size = $null }
            @{ Json = '{"colorScheme":"mine"}';                                   Opacity = $null; Face = $null;  Size = $null }
            @{ Json = '{"opacity":null,"font":{"face":null,"size":null}}';        Opacity = $null; Face = $null;  Size = $null }
            @{ Json = '{"opacity":"","font":{"face":"","size":""}}';              Opacity = $null; Face = $null;  Size = $null }
            @{ Json = '{"opacity":"thick","font":{"face":"Hack","size":"big"}}';  Opacity = $null; Face = 'Hack'; Size = $null }
            @{ Json = '{"opacity":false,"font":{"size":true}}';                   Opacity = $null; Face = $null;  Size = $null }
            @{ Json = '{"opacity":" ","font":{"size":" "}}';                      Opacity = $null; Face = $null;  Size = $null }
            @{ Json = '{"font":"Menlo"}';                                         Opacity = $null; Face = $null;  Size = $null }
            @{ Json = 'not json';                                                 Opacity = $null; Face = $null;  Size = $null }
        ) {
            $dir = script:New-KnobStyle 'mine' $Json $null
            $got = Get-StyleThemeKnobs -StyleDir $dir
            $got | Should -Not -BeNullOrEmpty
            $got.Opacity  | Should -Be $Opacity
            $got.FontFace | Should -Be $Face
            $got.FontSize | Should -Be $Size
            ($null -eq $got.Opacity)  | Should -Be ($null -eq $Opacity)
            ($null -eq $got.FontFace) | Should -Be ($null -eq $Face)
            ($null -eq $got.FontSize) | Should -Be ($null -eq $Size)
        }

        It 'reads nothing from a style with no theme.json' {
            $dir = script:New-KnobStyle 'mine' $null $null
            $got = Get-StyleThemeKnobs -StyleDir $dir
            ($null -eq $got.Opacity -and $null -eq $got.FontFace -and $null -eq $got.FontSize) | Should -BeTrue
        }

        It 'a tuned style takes its opacity from <From>' -ForEach @(
            @{ From = 'tune.json';  Tune = '{"base":"eva","opacity":60}'; Own = '{"opacity":70}'; Want = 60 }
            @{ From = 'its own theme.json'; Tune = '{"base":"eva"}';       Own = '{"opacity":70}'; Want = 70 }
            @{ From = 'its base''s theme.json'; Tune = '{"base":"eva"}';   Own = '{}';             Want = 80 }
            @{ From = 'nowhere';    Tune = '{"base":"eva"}';               Own = '{}';             Want = $null }
        ) {
            $baseTheme = if ($From -eq 'nowhere') { '{}' } else { '{"opacity":80}' }
            [void](script:New-KnobStyle 'eva' $baseTheme $null)
            $dir = script:New-KnobStyle 'eva-night' $Own $Tune
            $seed = Resolve-TuneSeed -StyleName 'eva-night' -StyleDir $dir
            $seed.BaseName | Should -Be 'eva'
            if ($null -eq $Want) { $seed.Opacity | Should -BeNullOrEmpty } else { $seed.Opacity | Should -Be $Want }
            ($null -eq $seed.Opacity) | Should -Be ($null -eq $Want)
        }

        It 'a tune.json value that is not a number leaves the style usable' {
            [void](script:New-KnobStyle 'eva' '{"opacity":80,"font":{"face":"Hack","size":14}}' $null)
            $dir = script:New-KnobStyle 'eva-night' '{}' '{"base":"eva","opacity":"thick","fontSize":"","fontFace":""}'
            $seed = Resolve-TuneSeed -StyleName 'eva-night' -StyleDir $dir
            $seed.TuneUnusable | Should -BeFalse
            $seed.Opacity  | Should -Be 80
            $seed.FontFace | Should -BeExactly 'Hack'
            $seed.FontSize | Should -Be 14
        }

        It 'a save writes only what is set: <Case>' -ForEach @(
            @{ Case = 'nothing';                     Theme = '{"colorScheme":"mine"}';                      Set = @{};                    WantKeys = 'colorScheme';         Font = $null }
            @{ Case = 'the opacity';                 Theme = '{"colorScheme":"mine"}';                      Set = @{ Opacity = 0 };       WantKeys = 'colorScheme,opacity'; Font = $null }
            @{ Case = 'the font face';               Theme = '{"colorScheme":"mine"}';                      Set = @{ FontFace = 'Hack' }; WantKeys = 'colorScheme,font';    Font = '{"face":"Hack"}' }
            @{ Case = 'the font size';               Theme = '{"colorScheme":"mine"}';                      Set = @{ FontSize = 14 };     WantKeys = 'colorScheme,font';    Font = '{"size":14}' }
            @{ Case = 'nothing, over an odd font';   Theme = '{"colorScheme":"mine","font":"Menlo"}';       Set = @{};                    WantKeys = 'colorScheme,font';    Font = '"Menlo"' }
            @{ Case = 'the face, over an odd font';  Theme = '{"colorScheme":"mine","font":"Menlo"}';       Set = @{ FontFace = 'Hack' }; WantKeys = 'colorScheme,font';    Font = '{"face":"Hack"}' }
            @{ Case = 'nothing, over a bad opacity'; Theme = '{"colorScheme":"mine","opacity":"thick"}';    Set = @{};                    WantKeys = 'colorScheme';         Font = $null }
            @{ Case = 'the size, over a null face';  Theme = '{"colorScheme":"mine","font":{"face":null}}'; Set = @{ FontSize = 14 };     WantKeys = 'colorScheme,font';    Font = '{"size":14}' }
            @{ Case = 'the face, over a bad size';   Theme = '{"colorScheme":"mine","font":{"size":"xl"}}'; Set = @{ FontFace = 'Hack' }; WantKeys = 'colorScheme,font';    Font = '{"face":"Hack"}' }
        ) {
            $dir = script:New-KnobStyle 'mine' $Theme $null
            $made = New-TunedThemeObject -BaseStyleDir $dir -ColorScheme 'mine' @Set
            $round = $made | ConvertTo-Json -Depth 16 | ConvertFrom-Json
            $keys = (@($round.PSObject.Properties | ForEach-Object { $_.Name } | Sort-Object)) -join ','
            $keys | Should -BeExactly $WantKeys
            if ($null -eq $Font) {
                $round.PSObject.Properties.Match('font').Count | Should -Be 0
            } else {
                ($round.font | ConvertTo-Json -Compress) | Should -BeExactly $Font
            }
        }

        It 'a style that sets none still sets none after a save' {
            $dir = script:New-KnobStyle 'mine' '{"colorScheme":"mine"}' $null
            $seed = Resolve-TuneSeed -StyleName 'mine' -StyleDir $dir
            [void](Save-TunedStyle -AdjustedScheme ([pscustomobject]@{ name = 'mine' }) -SaveName 'mine' `
                -BaseStyleDir $seed.BaseDir -BaseName $seed.BaseName -OpenedStyleDir $dir `
                -Brightness 0 -Saturation 0 -Opacity $seed.Opacity -FontFace $seed.FontFace -FontSize $seed.FontSize)

            $tune = [System.IO.File]::ReadAllText((Join-Path $dir 'tune.json'), $script:enc) | ConvertFrom-Json
            foreach ($k in 'opacity', 'fontFace', 'fontSize') {
                $tune.PSObject.Properties.Match($k).Count | Should -Be 0 -Because "tune.json leaves out $k"
            }
            $again = Resolve-TuneSeed -StyleName 'mine' -StyleDir $dir
            ($null -eq $again.Opacity -and $null -eq $again.FontFace -and $null -eq $again.FontSize) | Should -BeTrue

            Mock Get-StyleBundledBackground { $null }
            $settings = ConvertFrom-JsoncText '{"profiles":{"list":[{"name":"PowerShell","opacity":60,"font":{"face":"Hack","size":15}}]},"schemes":[]}'
            $merged = Merge-StyleIntoSettings -Settings $settings -StyleDir $dir -TargetName 'PowerShell' `
                -BackgroundImage '' -BackgroundImageProvided $false
            $p = @($merged.profiles.list | Where-Object { $_.name -eq 'PowerShell' })[0]
            $p.opacity | Should -Be 60
            $p.font.face | Should -BeExactly 'Hack'
            $p.font.size | Should -Be 15
            $p.colorScheme | Should -BeExactly 'mine'
        }

        It '<Value> moved by <Step> is <Want>' -ForEach @(
            @{ Value = 50;    Step = -5; Want = 45 }
            @{ Value = 0;     Step = -5; Want = 0 }
            @{ Value = 98;    Step = 5;  Want = 100 }
            @{ Value = $null; Step = 5;  Want = 100 }
            @{ Value = $null; Step = -5; Want = 100 }
            @{ Value = 0;     Step = 5;  Want = 5 }
        ) {
            $got = Step-TuneNumber -Value $Value -Step $Step -Min 0 -Max 100 -Start 100
            $got | Should -BeOfType [int]
            $got | Should -Be $Want
        }

        It 'the font knob goes from <Face> to <Want>' -ForEach @(
            @{ Face = '';     Step = 1;  Want = 'Menlo' }
            @{ Face = '';     Step = -1; Want = 'Hack' }
            @{ Face = 'Hack'; Step = 1;  Want = '' }
        ) {
            Step-TuneFontFace -Face $Face -Stops @('', 'Menlo', 'Hack') -Step $Step | Should -BeExactly $Want
        }

        It 'on a machine with one font, the knob moves between not set and its name' {
            Mock Get-InstalledFontFamily { 'Cascadia Code' }
            $stops = Get-TuneFontStop -Face ''
            $one = Step-TuneFontFace -Face '' -Stops $stops -Step 1
            $one | Should -BeExactly 'Cascadia Code'
            Step-TuneFontFace -Face $one -Stops $stops -Step 1 | Should -BeExactly ''
            Step-TuneFontFace -Face $one -Stops (Get-TuneFontStop -Face $one) -Step 1 | Should -BeExactly 'Cascadia Code'
        }

        It 'the font stops start with not set only when the style sets no font' {
            Mock Get-InstalledFontFamily { 'Cascadia Code', 'Hack' }
            $none = Get-TuneFontStop -Face ''
            $none[0] | Should -BeExactly ''
            $none.Count | Should -BeGreaterThan 1
            $set = Get-TuneFontStop -Face 'Hack'
            $set[0] | Should -BeExactly 'Hack'
            $set | Should -Not -Contain ''
        }

        It 'shows each knob: <Case>' -ForEach @(
            @{ Case = 'not set'; Knobs = @{ Opacity = $null; FontFace = ''; FontSize = $null }
               Want = 'Opacity|(not set)|', 'Font face|< (not set) >|', 'Font size|(not set)|' }
            @{ Case = 'set';     Knobs = @{ Opacity = 0; FontFace = 'Hack'; FontSize = 14 }
               Want = 'Opacity|[o---------]|0%', 'Font face|< Hack >|', 'Font size|[--o-------]|14' }
        ) {
            $shown = @(Get-TuneKnobRow -Brightness -35 -Saturation 10 @Knobs | ForEach-Object { "$($_.Label)|$($_.Display)|$($_.Value)" })
            $shown | Should -Be (@('Brightness|[---o------]|-35', 'Saturation|[-----o----]|+10') + $Want)
        }

        It 'the tuner sets <_> only from the style and the keys' -ForEach 'opacity', 'fontFace', 'fontSize' {
            $ast = (Get-Command Invoke-TerminalStyleTune).ScriptBlock.Ast
            $name = $_
            $found = @($ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
                $n.Left.VariablePath.UserPath -eq $name
            }, $true))
            $found.Count | Should -Be 3
            foreach ($a in $found) { $a.Right.Extent.Text | Should -Match '^(\$seed\.|Step-Tune)' }
        }

        It 'the tuner draws its rows from Get-TuneKnobRow' {
            $ast = (Get-Command Invoke-TerminalStyleTune).ScriptBlock.Ast
            $calls = @($ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and
                $n.GetCommandName() -eq 'Get-TuneKnobRow'
            }, $true))
            $calls.Count | Should -Be 1
            $outer = $calls[0].Parent
            while ($outer -and -not ($outer -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                    $outer.Left.Extent.Text -eq '$drawMenu')) { $outer = $outer.Parent }
            $outer | Should -Not -BeNullOrEmpty -Because 'the call sits inside $drawMenu'
        }

        It 'the tuner saves what is on screen' {
            $ast = (Get-Command Invoke-TerminalStyleTune).ScriptBlock.Ast
            $calls = @($ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and
                $n.GetCommandName() -eq 'Save-TunedStyle'
            }, $true))
            $calls.Count | Should -Be 1

            # What each parameter is given, as it is written.
            $given = @{}
            $parts = @($calls[0].CommandElements)
            for ($i = 1; $i -lt $parts.Count - 1; $i++) {
                if ($parts[$i] -is [System.Management.Automation.Language.CommandParameterAst]) {
                    $given[$parts[$i].ParameterName] = $parts[$i + 1].Extent.Text
                }
            }
            foreach ($pair in @(
                @('BaseStyleDir', '$baseDir'), @('BaseName', '$baseName'), @('LineageBase', '$lineageBase'),
                @('Brightness', '$brightness'), @('Saturation', '$saturation'), @('Opacity', '$opacity'),
                @('FontFace', '$fontFace'), @('FontSize', '$fontSize'))) {
                $given[$pair[0]] | Should -Be $pair[1] -Because "that is what -$($pair[0]) means"
            }
        }
    }
}
