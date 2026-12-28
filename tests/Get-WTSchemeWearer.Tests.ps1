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
    }
}
