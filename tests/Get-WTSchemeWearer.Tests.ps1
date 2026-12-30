# Pester 5 tests for the one rule tstyles has for colour scheme names:
# Test-WTSchemeNameEqual, Get-WTSchemesWithout and Get-WTSchemeWearer.
#
# Windows Terminal keys its schemes by exact name, so 'Forest' and 'forest'
# are two schemes. tstyles compared them with -eq, -ne, -contains and a @{}
# table, all of which ignore case, and took the user's scheme for a style's.
# Pure: objects in, answers out.
#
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

Describe 'Test-WTSchemeNameEqual' {
    InModuleScope TerminalStyles {
        It 'answers <Want> for <Case>' -ForEach @(
            @{ Case = 'the same name'; A = 'forest'; B = 'forest'; Want = $true }
            @{ Case = 'names that differ only in case'; A = 'Forest'; B = 'forest'; Want = $false }
            @{ Case = 'two empty names'; A = ''; B = ''; Want = $false }
            @{ Case = 'a null name'; A = $null; B = 'forest'; Want = $false }
        ) { Test-WTSchemeNameEqual -A $A -B $B | Should -Be $Want }
        It 'tells ab from ab with a soft hyphen, and precomposed from decomposed' {
            $shy = 'a' + [char]0x00AD + 'b'
            ($shy -ceq 'ab') | Should -BeTrue -Because 'premise: the culture-aware comparison ignores it'
            Test-WTSchemeNameEqual -A 'ab' -B $shy | Should -BeFalse
            Test-WTSchemeNameEqual -A ([string][char]0x00E9) -B ('e' + [char]0x0301) | Should -BeFalse
        }
    }
}

Describe 'Get-WTSchemesWithout' {
    InModuleScope TerminalStyles {
        It 'drops only the exact name, drops nulls unless -KeepNull, keeps a nameless scheme' {
            $user = [pscustomobject]@{ name = 'Forest' }; $style = [pscustomobject]@{ name = 'forest' }
            (@(Get-WTSchemesWithout -Schemes @($user, $style) -Name 'forest' | ForEach-Object { $_.name }) -join '|') | Should -BeExactly 'Forest'
            @(Get-WTSchemesWithout -Schemes @($null, $user) -Name 'forest').Count | Should -Be 1
            $kept = @(Get-WTSchemesWithout -Schemes @($null, $user) -Name 'forest' -KeepNull)
            $kept.Count | Should -Be 2; ($null -eq $kept[0]) | Should -BeTrue
            @(Get-WTSchemesWithout -Schemes $null -Name 'forest').Count | Should -Be 0
            @(Get-WTSchemesWithout -Schemes @([pscustomobject]@{ background = '#000000' }) -Name '').Count | Should -Be 1
        }
    }
}

Describe 'Get-WTSchemeWearer' {
    InModuleScope TerminalStyles {
        # -Form ColorScheme is a wearer by its own colorScheme, as a name: what an
        # apply writes and reset strips. -Form Other is one that wears it another
        # way, a {light, dark} pair or unfocusedAppearance, which reset leaves alone.
        It 'Ubuntu wears forest when <Form>: "<Want>"; by its colorScheme as a name: "<ByName>"; another way: "<ByOther>"' -ForEach @(
            @{ Form = 'colorScheme is forest';           Entry = '"colorScheme":"forest"';                                  Want = 'Ubuntu'; ByName = 'Ubuntu'; ByOther = '' }
            @{ Form = 'colorScheme is Forest';           Entry = '"colorScheme":"Forest"';                                  Want = '';       ByName = '';       ByOther = '' }
            @{ Form = 'its light scheme is forest';      Entry = '"colorScheme":{"light":"forest","dark":"Campbell"}';      Want = 'Ubuntu'; ByName = '';       ByOther = 'Ubuntu' }
            @{ Form = 'its dark scheme is forest';       Entry = '"colorScheme":{"light":"Campbell","dark":"forest"}';      Want = 'Ubuntu'; ByName = '';       ByOther = 'Ubuntu' }
            @{ Form = 'unfocused, it is forest';         Entry = '"unfocusedAppearance":{"colorScheme":"forest"}';          Want = 'Ubuntu'; ByName = '';       ByOther = 'Ubuntu' }
            @{ Form = 'unfocused, its dark is forest';   Entry = '"unfocusedAppearance":{"colorScheme":{"dark":"forest"}}'; Want = 'Ubuntu'; ByName = '';       ByOther = 'Ubuntu' }
            @{ Form = 'unfocusedAppearance is null';     Entry = '"unfocusedAppearance":null';                              Want = '';       ByName = '';       ByOther = '' }
            @{ Form = 'unfocusedAppearance is a string'; Entry = '"unfocusedAppearance":"forest"';                          Want = '';       ByName = '';       ByOther = '' }
            @{ Form = 'colorScheme is null';             Entry = '"colorScheme":null';                                      Want = '';       ByName = '';       ByOther = '' }
        ) {
            $s = ConvertFrom-JsoncText -Json ('{"profiles":{"list":[{"name":"Ubuntu",' + $Entry + '}]}}')
            (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest') -join '|') | Should -BeExactly $Want
            (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest' -Form Any) -join '|') | Should -BeExactly $Want
            (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest' -Form ColorScheme) -join '|') | Should -BeExactly $ByName
            (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest' -Form Other) -join '|') | Should -BeExactly $ByOther
        }
        It 'walks profiles.defaults and every profile when <Shape>' -ForEach @(
            @{ Shape = 'profiles holds defaults and list'; Want = 'profiles.defaults|PowerShell|(unnamed profile)'
               Json = '{"profiles":{"defaults":{"colorScheme":"forest"},"list":[{"name":"PowerShell","colorScheme":"forest"},{"colorScheme":"forest"},{"name":"Ubuntu","colorScheme":"Campbell"}]}}' }
            @{ Shape = 'defaults is null';          Want = 'PowerShell'; Json = '{"profiles":{"defaults":null,"list":[{"name":"PowerShell","colorScheme":"forest"}]}}' }
            @{ Shape = 'defaults is not an object'; Want = 'PowerShell'; Json = '{"profiles":{"defaults":"forest","list":[{"name":"PowerShell","colorScheme":"forest"}]}}' }
            @{ Shape = 'profiles is the flat list'; Want = 'PowerShell'; Json = '{"profiles":[{"name":"PowerShell","colorScheme":"forest"}]}' }
            @{ Shape = 'there is no profiles key';  Want = '';           Json = '{"schemes":[{"name":"forest"}]}' }
            @{ Shape = 'profiles is null';          Want = '';           Json = '{"profiles":null}' }
        ) {
            $s = ConvertFrom-JsoncText -Json $Json
            (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest') -join '|') | Should -BeExactly $Want
            # Every wearer here is on forest by its colorScheme as a name.
            (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest' -Form ColorScheme) -join '|') | Should -BeExactly $Want
            (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest' -Form Other) -join '|') | Should -BeExactly ''
        }
        It 'answers nothing for null settings or an empty -Scheme, and names a wearer once' {
            $s = ConvertFrom-JsoncText -Json ('{"profiles":{"list":[{"name":"PowerShell","colorScheme":"forest","unfocusedAppearance":{"colorScheme":"forest"}},' +
                                              '{"name":"Blank","colorScheme":""},{"name":"Ubuntu","colorScheme":"Campbell"}]}}')
            (@(Get-WTSchemeWearer -Settings $null -Scheme 'forest') -join '|') | Should -BeExactly ''
            (@(Get-WTSchemeWearer -Settings $s -Scheme @()) -join '|') | Should -BeExactly ''
            (@(Get-WTSchemeWearer -Settings $s -Scheme '') -join '|') | Should -BeExactly ''
            (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest', 'Campbell') -join '|') | Should -BeExactly 'PowerShell|Ubuntu'
            # On forest both ways, PowerShell is in both answers, once in each.
            (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest' -Form ColorScheme) -join '|') | Should -BeExactly 'PowerShell'
            (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest' -Form Other) -join '|') | Should -BeExactly 'PowerShell'
        }
        # Reset's refusal leaves its own target out by reference: a label can
        # be another wearer's too, a namesake's or the defaults block's.
        It 'leaves out only the entry -Except names, by reference, and keeps its namesake' {
            $s = ConvertFrom-JsoncText -Json ('{"profiles":{"defaults":{"colorScheme":"forest"},"list":[{"name":"PowerShell","guid":"{a}","colorScheme":"forest"},' +
                                              '{"name":"PowerShell","guid":"{b}","colorScheme":"forest"},{"colorScheme":"forest"}]}}')
            $first = @($s.profiles.list)[0]; $second = @($s.profiles.list)[1]
            (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest' -Except $second) -join '|') | Should -BeExactly 'profiles.defaults|PowerShell|(unnamed profile)'
            (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest' -Except $s.profiles.defaults) -join '|') | Should -BeExactly 'PowerShell|PowerShell|(unnamed profile)'
            (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest' -Except $null) -join '|') | Should -BeExactly 'profiles.defaults|PowerShell|PowerShell|(unnamed profile)'
            $r = @(Get-WTSchemeWearer -Settings $s -Scheme 'forest' -Except $second -AsRecord)
            $r.Count | Should -Be 3
            [object]::ReferenceEquals($r[1].Entry, $first) | Should -BeTrue -Because 'the namesake that stays is the first PowerShell'
        }
        # A profile can be named '(unnamed profile)' or 'profiles.defaults', so
        # which wearer is the defaults block, and which has no name, is said
        # from the entry, not from its label.
        It 'says from the entry, with -AsRecord, which wearer is profiles.defaults and which has no name' {
            $s = ConvertFrom-JsoncText -Json ('{"profiles":{"defaults":{"colorScheme":"forest"},"list":[{"name":"profiles.defaults","colorScheme":"forest"},' +
                                              '{"name":"(unnamed profile)","colorScheme":"forest"},{"colorScheme":"forest"},{"name":"","colorScheme":"forest"}]}}')
            $r = @(Get-WTSchemeWearer -Settings $s -Scheme 'forest' -AsRecord)
            (@($r | ForEach-Object { '{0}/{1}/{2}' -f $_.Label, $_.IsDefaults, $_.Unnamed }) -join '|') |
                Should -BeExactly 'profiles.defaults/True/False|profiles.defaults/False/False|(unnamed profile)/False/False|(unnamed profile)/False/True|(unnamed profile)/False/True'
            [object]::ReferenceEquals($r[0].Entry, $s.profiles.defaults) | Should -BeTrue
            [object]::ReferenceEquals($r[3].Entry, @($s.profiles.list)[2]) | Should -BeTrue
        }
    }
}

Describe 'Get-WTProfileLabel' {
    InModuleScope TerminalStyles {
        # The one label rule, for Get-WTSchemeWearer, Find-WTProfileAgain's
        # Shared and the profile reset names as keeping the prompt.
        It 'labels <Case> "<Want>"' -ForEach @(
            @{ Case = 'the defaults block';                  Json = '{"colorScheme":"forest"}';         IsDefaults = $true;  Want = 'profiles.defaults' }
            @{ Case = 'a named profile';                     Json = '{"name":"Ubuntu"}';                IsDefaults = $false; Want = 'Ubuntu' }
            @{ Case = 'a profile with no name';              Json = '{"guid":"{n}"}';                   IsDefaults = $false; Want = '(unnamed profile)' }
            @{ Case = 'a profile whose name is empty';       Json = '{"name":""}';                      IsDefaults = $false; Want = '(unnamed profile)' }
            @{ Case = 'a profile whose name is null';        Json = '{"name":null}';                    IsDefaults = $false; Want = '(unnamed profile)' }
            @{ Case = 'a profile named (unnamed profile)';   Json = '{"name":"(unnamed profile)"}';     IsDefaults = $false; Want = '(unnamed profile)' }
            @{ Case = 'a profile named profiles.defaults';   Json = '{"name":"profiles.defaults"}';     IsDefaults = $false; Want = 'profiles.defaults' }
        ) {
            Get-WTProfileLabel -Entry (ConvertFrom-JsoncText -Json $Json) -IsDefaults:$IsDefaults | Should -BeExactly $Want
        }
        It 'labels the profile reset names as keeping the prompt by the same rule' {
            $s = ConvertFrom-JsoncText -Json '{"profiles":{"list":[{"guid":"{n}","commandline":"pwsh.exe","colorScheme":"probe"}]}}'
            Get-WTStyledPromptProfile -Settings $s -KnownName 'probe' | Should -BeExactly '(unnamed profile)'
            $s = ConvertFrom-JsoncText -Json '{"profiles":{"defaults":{"colorScheme":"probe"},"list":[{"name":"PowerShell","commandline":"pwsh.exe","colorScheme":"probe"}]}}'
            Get-WTStyledPromptProfile -Settings $s -KnownName 'probe' | Should -BeExactly 'profiles.defaults'
            $s = ConvertFrom-JsoncText -Json '{"profiles":{"list":[{"name":"PowerShell","commandline":"pwsh.exe","colorScheme":"probe"}]}}'
            Get-WTStyledPromptProfile -Settings $s -KnownName 'probe' | Should -BeExactly 'PowerShell'
        }
    }
}
