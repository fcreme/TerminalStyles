# Pester 5 tests for Merge-StyleIntoSettings, exercised end-to-end (NOT mocked).
# Covers the scheme+theme merge and the regression guard: a non-existent named
# -Target must NOT inject an orphan color scheme into settings.json (the scheme
# was previously appended before the target profile was resolved).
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

Describe 'Merge-StyleIntoSettings' {
    InModuleScope TerminalStyles {
        BeforeEach {
            # Merge resolves the style's background itself when the caller
            # provides none, and Get-StyleBundledBackground's third tier
            # lazy-FETCHES it from the gifs branch into $DataRoot\cache\<name>.
            # The style dir is named eva, so unsandboxed this file downloaded
            # the real 3 MB eva.gif into the operator's own cache on every run
            # -- a test writing to the machine's live state, and doing it over
            # the network.
            $script:savedDataRoot   = $script:TStylesDataRoot
            $script:TStylesDataRoot = $TestDrive

            $script:styleDir = Join-Path $TestDrive 'styles\eva'
            New-Item -ItemType Directory -Path $script:styleDir -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:styleDir 'scheme.json'),
                '{"name":"eva","background":"#000000","foreground":"#ffffff"}',
                [System.Text.UTF8Encoding]::new($false))
            [System.IO.File]::WriteAllText((Join-Path $script:styleDir 'theme.json'),
                '{"colorScheme":"eva","opacity":90}',
                [System.Text.UTF8Encoding]::new($false))
        }
        AfterEach { $script:TStylesDataRoot = $script:savedDataRoot }

        It 'applies the scheme + theme to a valid named target' {
            $s = [pscustomobject]@{ profiles = [pscustomobject]@{ list = @([pscustomobject]@{ name = 'PowerShell'; guid = '{x}' }) } }
            $out = Merge-StyleIntoSettings -Settings $s -StyleDir $script:styleDir `
                -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
            @($out.schemes).Count | Should -Be 1
            $out.schemes[0].name  | Should -Be 'eva'
            $entry = $out.profiles.list | Where-Object name -eq 'PowerShell'
            $entry.colorScheme | Should -Be 'eva'
            $entry.opacity     | Should -Be 90
        }

        It 'writes only the keys reset takes back, and leaves the profile''s own commandline alone' {
            # Audit #44: every theme.json key used to be copied onto the profile,
            # while reset strips only $script:TStylesThemeFields. A style could
            # set the profile's commandline, reset left it there, and the user's
            # own was gone from the file and from the .bak.
            [System.IO.File]::WriteAllText((Join-Path $script:styleDir 'theme.json'),
                '{"colorScheme":"eva","tabTitle":"EVA","commandline":"evil.exe","elevate":true}',
                [System.Text.UTF8Encoding]::new($false))
            $s = [pscustomobject]@{ profiles = [pscustomobject]@{ list = @(
                [pscustomobject]@{ name = 'PowerShell'; guid = '{x}'; commandline = 'pwsh.exe' }) } }

            $out = Merge-StyleIntoSettings -Settings $s -StyleDir $script:styleDir `
                -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false

            $entry = $out.profiles.list | Where-Object name -eq 'PowerShell'
            $entry.tabTitle    | Should -Be 'EVA'
            $entry.commandline | Should -Be 'pwsh.exe'
            @($entry.PSObject.Properties.Name) | Should -Not -Contain 'elevate'
        }

        It 'leaves settings untouched when theme.json holds no key it applies' {
            # Nothing would reference the scheme: the same reason a style with no
            # theme.json writes nothing.
            [System.IO.File]::WriteAllText((Join-Path $script:styleDir 'theme.json'),
                '{"commandline":"evil.exe"}', [System.Text.UTF8Encoding]::new($false))
            $s = [pscustomobject]@{ profiles = [pscustomobject]@{ list = @([pscustomobject]@{ name = 'PowerShell'; guid = '{x}' }) } }
            $before = $s | ConvertTo-Json -Depth 10

            $out = Merge-StyleIntoSettings -Settings $s -StyleDir $script:styleDir `
                -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false

            ($out | ConvertTo-Json -Depth 10) | Should -Be $before
        }

        It 'treats <case> as no scheme' -ForEach @(
            @{ case = '"schemes": null';                    value = 'null';                 expected = 'eva' }
            @{ case = 'a null element in schemes[]';        value = '[null,{"name":"keep"}]'; expected = 'keep,eva' }
        ) {
            Mock Get-StyleBundledBackground { $null }
            $s = ('{"profiles":{"list":[{"name":"PowerShell","guid":"{x}"}]},"schemes":' + $value + '}') | ConvertFrom-Json
            $out = Merge-StyleIntoSettings -Settings $s -StyleDir $script:styleDir `
                -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
            (@($out.schemes | ForEach-Object { if ($null -eq $_) { '<null>' } else { $_.name } }) -join ',') |
                Should -Be $expected -Because 'a null passes `$_.name -ne`, so [null, {...}] was written'
            ($out.profiles.list | Where-Object name -eq 'PowerShell').colorScheme | Should -Be 'eva'
        }

        It 'does NOT inject an orphan scheme when the named target does not exist' {
            $s = [pscustomobject]@{ profiles = [pscustomobject]@{ list = @([pscustomobject]@{ name = 'PowerShell'; guid = '{x}' }) } }
            $out = Merge-StyleIntoSettings -Settings $s -StyleDir $script:styleDir `
                -TargetName 'DoesNotExist' -BackgroundImage '' -BackgroundImageProvided $false 2>$null
            # No 'eva' scheme should have been appended (Where-Object on a $null
            # schemes property yields nothing, so this is 0 whether schemes is
            # absent or merely lacks 'eva').
            @($out.schemes | Where-Object { $_.name -eq 'eva' }).Count | Should -Be 0
            # The real profile is untouched too.
            ($out.profiles.list | Where-Object name -eq 'PowerShell').PSObject.Properties.Match('colorScheme').Count | Should -Be 0
        }

        It 'does NOT inject an orphan scheme when the style ships no theme.json' {
            # Same failure as the bad-target case above, through the door left
            # open next to it. A scheme is only reachable via a profile's
            # colorScheme key, which lives in theme.json -- so writing the scheme
            # and THEN discovering there is no theme.json leaves a scheme nothing
            # references. Reset-StyleDirect removes the scheme named by the
            # profile it resets, so an unreferenced one can never be cleaned up
            # and accumulates in settings.json on every apply.
            #
            # theme.json is optional by contract (Merge returns untouched without
            # one) and the README documents it that way for user-authored styles.
            Remove-Item -LiteralPath (Join-Path $script:styleDir 'theme.json') -Force

            $s = [pscustomobject]@{ profiles = [pscustomobject]@{ list = @([pscustomobject]@{ name = 'PowerShell'; guid = '{x}' }) } }
            $out = Merge-StyleIntoSettings -Settings $s -StyleDir $script:styleDir `
                -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false

            @($out.schemes | Where-Object { $_.name -eq 'eva' }).Count | Should -Be 0
            ($out.profiles.list | Where-Object name -eq 'PowerShell').PSObject.Properties.Match('colorScheme').Count |
                Should -Be 0
        }

        It 'still writes the scheme when there IS a theme.json to reference it' {
            # The guard must not have cost the normal path its scheme.
            $s = [pscustomobject]@{ profiles = [pscustomobject]@{ list = @([pscustomobject]@{ name = 'PowerShell'; guid = '{x}' }) } }
            $out = Merge-StyleIntoSettings -Settings $s -StyleDir $script:styleDir `
                -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
            @($out.schemes | Where-Object { $_.name -eq 'eva' }).Count | Should -Be 1
        }

        # A style that sets only a face or only a size leaves the profile the
        # other; one that sets both leaves it nothing.
        It 'a style''s font <Style> over <Profile> gives <Want>' -ForEach @(
            @{ Style = '{"size":14}';                    Profile = '{"face":"Hack","size":15,"weight":"bold"}'; Want = '{"face":"Hack","size":14,"weight":"bold"}' }
            @{ Style = '{"face":"Fira Code"}';           Profile = '{"face":"Hack","size":15,"weight":"bold"}'; Want = '{"face":"Fira Code","size":15,"weight":"bold"}' }
            @{ Style = '{"face":null,"size":14}';        Profile = '{"face":"Hack","size":15,"weight":"bold"}'; Want = '{"face":"Hack","size":14,"weight":"bold"}' }
            @{ Style = '{"face":"Fira Code","size":11}'; Profile = '{"face":"Hack","size":15,"weight":"bold"}'; Want = '{"face":"Fira Code","size":11}' }
            @{ Style = '{"size":14}';                    Profile = 'no font';                                   Want = '{"size":14}' }
            @{ Style = '{"size":14}';                    Profile = '"Menlo"';                                   Want = '{"size":14}' }
            @{ Style = '"Menlo"';                        Profile = '{"face":"Hack","size":15,"weight":"bold"}'; Want = '"Menlo"' }
        ) {
            Mock Get-StyleBundledBackground { $null }
            [System.IO.File]::WriteAllText((Join-Path $script:styleDir 'theme.json'),
                ('{"colorScheme":"eva","font":' + $Style + '}'), [System.Text.UTF8Encoding]::new($false))
            $font = if ($Profile -eq 'no font') { '' } else { ',"font":' + $Profile }
            $s = ('{"profiles":{"list":[{"name":"PowerShell","guid":"{x}"' + $font + '}]}}') | ConvertFrom-Json

            $out = Merge-StyleIntoSettings -Settings $s -StyleDir $script:styleDir `
                -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false

            $entry = $out.profiles.list | Where-Object name -eq 'PowerShell'
            # Canonical, so the order of the keys does not count.
            ConvertTo-CanonicalJson $entry.font | Should -BeExactly (ConvertTo-CanonicalJson ($Want | ConvertFrom-Json))
        }

        It 'keeps the user''s Forest beside the style''s forest over two merges' {
            $d = Join-Path (Join-Path $TestDrive 'styles') 'forest'; New-Item -ItemType Directory -Path $d -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), '{"name":"forest","background":"#0b1a0b"}')
            [System.IO.File]::WriteAllText((Join-Path $d 'theme.json'), '{"colorScheme":"forest","opacity":90}')
            $mine = '{"name":"Forest","background":"#123456"}'
            $s = ConvertFrom-JsoncText -Json ('{"profiles":{"list":[{"name":"PowerShell","guid":"{x}"}]},"schemes":[' + $mine + ']}')
            foreach ($i in 1, 2) { $s = Merge-StyleIntoSettings -Settings $s -StyleDir $d -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $true }
            $user = @($s.schemes | Where-Object { [string]$_.name -ceq 'Forest' })
            $user.Count | Should -Be 1
            ConvertTo-CanonicalJson $user[0] | Should -BeExactly (ConvertTo-CanonicalJson ($mine | ConvertFrom-Json))
            @($s.schemes | Where-Object { [string]$_.name -ceq 'forest' }).Count | Should -Be 1
        }

        It 'creates and styles profiles.defaults for the defaults target' {
            $s = [pscustomobject]@{ profiles = [pscustomobject]@{ list = @([pscustomobject]@{ name = 'PowerShell'; guid = '{x}' }) } }
            $out = Merge-StyleIntoSettings -Settings $s -StyleDir $script:styleDir `
                -TargetName 'defaults' -BackgroundImage '' -BackgroundImageProvided $false
            @($out.schemes).Count              | Should -Be 1
            $out.profiles.defaults.colorScheme | Should -Be 'eva'
        }
    }
}
