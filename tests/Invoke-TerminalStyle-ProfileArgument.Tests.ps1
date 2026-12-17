# Pester 5 tests: the second word names the Windows Terminal profile, for a
# style, `random` and `reset` alike, and outside Windows Terminal a profile
# name or -BackgroundImage is said to be ignored.
#
# `tstyles eva Ubuntu` and `tstyles random Ubuntu` put "Ubuntu" in $SubArg, and
# their arms forwarded only -Target: the tab you were in got the style, "Style
# applied" was printed and the rolling settings.json.bak was spent (#57).
# `tstyles reset Ubuntu` had read $SubArg since 0.8.15, with -Target winning
# silently when both were given. One rule now answers all three
# (Resolve-ProfileArgument), and two different names are refused. Outside
# Windows Terminal there are no profiles, so the name was ignored without a
# word, and so was -BackgroundImage (#38); Get-WTOnlyArgumentNote says so.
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

Describe 'Resolve-ProfileArgument' {
    InModuleScope TerminalStyles {
        It '<Case>' -ForEach @(
            @{ Case = 'nothing given names nothing'
               Target = ''; Positional = ''; WantTarget = ''; WantError = $null }
            @{ Case = 'the second word alone names the profile'
               Target = ''; Positional = 'Ubuntu'; WantTarget = 'Ubuntu'; WantError = $null }
            @{ Case = '-Target alone names the profile'
               Target = 'Ubuntu'; Positional = ''; WantTarget = 'Ubuntu'; WantError = $null }
            @{ Case = 'one profile in two cases is one profile, spelled as -Target spells it'
               Target = 'Ubuntu'; Positional = 'ubuntu'; WantTarget = 'Ubuntu'; WantError = $null }
            @{ Case = 'two different names are refused'
               Target = 'Debian'; Positional = 'Ubuntu'; WantTarget = $null
               WantError = "'Ubuntu' and -Target 'Debian' name two different profiles. Give just one." }
        ) {
            $r = Resolve-ProfileArgument -Target $Target -Positional $Positional
            # -ceq both ways: '' and $null are different answers here, and so
            # are 'Ubuntu' and 'ubuntu'.
            ($r.Target -ceq $WantTarget) | Should -BeTrue -Because "Target was [$($r.Target)]"
            ($r.Error -ceq $WantError)   | Should -BeTrue -Because "Error was [$($r.Error)]"
        }
    }
}

Describe 'Get-WTOnlyArgumentNote' {
    InModuleScope TerminalStyles {
        BeforeAll {
            $script:ignoredNameLine  = "Ignored 'Ubuntu': it names a Windows Terminal profile, and this isn't Windows Terminal."
            $script:ignoredImageLine = "Ignored -BackgroundImage: it sets a Windows Terminal profile's background, and this isn't Windows Terminal."
            $script:wslNameLine      = "Ignored 'Ubuntu': it names a Windows Terminal profile, in a settings.json on the Windows side that this shell can't reach. Run it from a PowerShell tab of this Windows Terminal."
            $script:wslImageLine     = "Ignored -BackgroundImage: it sets a Windows Terminal profile's background, in a settings.json on the Windows side that this shell can't reach. Run it from a PowerShell tab of this Windows Terminal."
        }

        It 'says nothing on Windows Terminal, where both do what they say' {
            @(Get-WTOnlyArgumentNote -Kind 'WindowsTerminal' -Target 'Ubuntu' -BackgroundImageProvided $true).Count |
                Should -Be 0
        }

        It 'names an ignored profile' {
            $lines = @(Get-WTOnlyArgumentNote -Kind 'WezTerm' -Target 'Ubuntu' -BackgroundImageProvided $false)
            $lines.Count | Should -Be 1
            $lines[0] | Should -BeExactly $script:ignoredNameLine
        }

        It 'names an ignored background image' {
            $lines = @(Get-WTOnlyArgumentNote -Kind 'WezTerm' -Target '' -BackgroundImageProvided $true)
            $lines.Count | Should -Be 1
            $lines[0] | Should -BeExactly $script:ignoredImageLine
        }

        It 'names both, the profile first' {
            $lines = @(Get-WTOnlyArgumentNote -Kind 'WezTerm' -Target 'Ubuntu' -BackgroundImageProvided $true)
            $lines.Count | Should -Be 2
            $lines[0] | Should -BeExactly $script:ignoredNameLine
            $lines[1] | Should -BeExactly $script:ignoredImageLine
        }

        It 'says nothing when neither was given' {
            @(Get-WTOnlyArgumentNote -Kind 'WezTerm' -Target '' -BackgroundImageProvided $false).Count | Should -Be 0
        }

        It 'in a WSL tab of Windows Terminal, says where the settings.json is instead' {
            # Windows Terminal forwards WT_SESSION into WSL through WSLENV, and
            # pwsh there is a Linux install that Get-TerminalKind calls Unknown.
            # The tab IS Windows Terminal, so "this isn't Windows Terminal"
            # would tell its user something false.
            $lines = @(Get-WTOnlyArgumentNote -Kind 'Unknown' -Target 'Ubuntu' -BackgroundImageProvided $true `
                           -EnvTable @{ WT_SESSION = 'b1946ac9-4c3e-4d6b-a07f-3b4ba2a0f6ab' } -Platform 'Linux')
            $lines.Count | Should -Be 2
            $lines[0] | Should -BeExactly $script:wslNameLine
            $lines[1] | Should -BeExactly $script:wslImageLine
        }

        It 'on Windows, still says it to a host started from a Windows Terminal tab' {
            # There Unknown beside WT_SESSION means a TERM_PROGRAM was set, by a
            # host such as mintty that the tab started: not Windows Terminal.
            $lines = @(Get-WTOnlyArgumentNote -Kind 'Unknown' -Target 'Ubuntu' -BackgroundImageProvided $false `
                           -EnvTable @{ WT_SESSION = 'b1946ac9'; TERM_PROGRAM = 'mintty' } -Platform 'Windows')
            $lines.Count | Should -Be 1
            $lines[0] | Should -BeExactly $script:ignoredNameLine
        }

        It 'off Windows, still says it where no Windows Terminal session is in the environment' {
            $lines = @(Get-WTOnlyArgumentNote -Kind 'Unknown' -Target 'Ubuntu' -BackgroundImageProvided $false `
                           -EnvTable @{} -Platform 'Linux')
            $lines.Count | Should -Be 1
            $lines[0] | Should -BeExactly $script:ignoredNameLine
        }

        It 'still says it in a host it can name, wherever WT_SESSION came from' {
            $lines = @(Get-WTOnlyArgumentNote -Kind 'WezTerm' -Target 'Ubuntu' -BackgroundImageProvided $false `
                           -EnvTable @{ WT_SESSION = 'b1946ac9'; WEZTERM_PANE = '0' } -Platform 'Linux')
            $lines.Count | Should -Be 1
            $lines[0] | Should -BeExactly $script:ignoredNameLine
        }
    }
}

Describe 'a style, random and reset take the profile second, on Windows Terminal' {
    InModuleScope TerminalStyles {
        BeforeAll {
            $script:twoNamesRefusal = "'Ubuntu' and -Target 'Debian' name two different profiles. Give just one."
        }
        BeforeEach {
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Invoke-StagedCopiesRefresh {}
            Mock Get-TerminalKind { 'WindowsTerminal' }
            Mock Apply-StyleDirect {}
            Mock Invoke-RandomStyle {}
            Mock Reset-StyleDirect {}
            Mock Write-Host {}
        }

        It 'styles the profile named second: tstyles eva Ubuntu' {
            Invoke-TerminalStyle -Arg 'eva' -SubArg 'Ubuntu'
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter {
                $StyleName -eq 'eva' -and $Target -ceq 'Ubuntu' }
        }

        It 'rolls the dice for the profile named second: tstyles random Ubuntu' {
            Invoke-TerminalStyle -Arg 'random' -SubArg 'Ubuntu'
            Should -Invoke Invoke-RandomStyle -Times 1 -Exactly -ParameterFilter { $Target -ceq 'Ubuntu' }
        }

        It 'still resets the profile named second: tstyles reset Ubuntu' {
            Invoke-TerminalStyle -Arg 'reset' -SubArg 'Ubuntu'
            Should -Invoke Reset-StyleDirect -Times 1 -Exactly -ParameterFilter { $Target -ceq 'Ubuntu' }
        }

        It 'refuses two different names for <Arg>, and does nothing' -ForEach @(
            @{ Arg = 'eva';    Command = 'Apply-StyleDirect' }
            @{ Arg = 'random'; Command = 'Invoke-RandomStyle' }
            @{ Arg = 'reset';  Command = 'Reset-StyleDirect' }
        ) {
            $err = $null
            Invoke-TerminalStyle -Arg $Arg -SubArg 'Ubuntu' -Target 'Debian' -ErrorVariable err -ErrorAction SilentlyContinue
            Should -Invoke $Command -Times 0 -Exactly
            @($err).Count | Should -BeGreaterThan 0 -Because 'the refusal is an error, not silence'
            $err[0].Exception.Message | Should -BeExactly $script:twoNamesRefusal
        }

        It 'takes one profile in two cases as one, spelled as -Target spells it' {
            Invoke-TerminalStyle -Arg 'eva' -SubArg 'ubuntu' -Target 'Ubuntu'
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $Target -ceq 'Ubuntu' }
        }

        It 'counts an empty -Target as none, so the second word names the profile' {
            Invoke-TerminalStyle -Arg 'eva' -SubArg 'Ubuntu' -Target ''
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $Target -ceq 'Ubuntu' }
        }

        It 'reads a second word that is also a style name as a profile name: tstyles eva lain' {
            # Windows Terminal then reports no profile called lain. Styling the
            # current tab instead is the defect this replaces.
            Invoke-TerminalStyle -Arg 'eva' -SubArg 'lain'
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter {
                $StyleName -eq 'eva' -and $Target -ceq 'lain' }
        }

        It 'says nothing is ignored, because nothing is' {
            Invoke-TerminalStyle -Arg 'eva' -Target 'Ubuntu' -BackgroundImage ''
            Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { "$Object" -like 'Ignored*' }
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly
        }
    }
}

Describe 'outside Windows Terminal, a profile name and -BackgroundImage are named as ignored' {
    InModuleScope TerminalStyles {
        BeforeAll {
            $script:ignoredNameLine  = "Ignored 'Ubuntu': it names a Windows Terminal profile, and this isn't Windows Terminal."
            $script:ignoredImageLine = "Ignored -BackgroundImage: it sets a Windows Terminal profile's background, and this isn't Windows Terminal."
            $script:wslNameLine      = "Ignored 'Ubuntu': it names a Windows Terminal profile, in a settings.json on the Windows side that this shell can't reach. Run it from a PowerShell tab of this Windows Terminal."
            $script:wslImageLine     = "Ignored -BackgroundImage: it sets a Windows Terminal profile's background, in a settings.json on the Windows side that this shell can't reach. Run it from a PowerShell tab of this Windows Terminal."
        }
        BeforeEach {
            # random runs for real in one case below, and reads the style record
            # and the user's styles: both from a data root in $TestDrive.
            $script:savedDataRoot = $script:TStylesDataRoot
            $script:TStylesDataRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            [void][System.IO.Directory]::CreateDirectory($script:TStylesDataRoot)
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Invoke-StagedCopiesRefresh {}
            Mock Get-TerminalKind { 'WezTerm' }
            Mock Apply-StyleDirect {}
            Mock Reset-StyleDirect {}
            Mock Write-Host {}
        }
        AfterEach { $script:TStylesDataRoot = $script:savedDataRoot }

        It 'names the profile as ignored, and still applies: tstyles eva Ubuntu' {
            Invoke-TerminalStyle -Arg 'eva' -SubArg 'Ubuntu'
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter {
                "$Object" -ceq $script:ignoredNameLine -and $ForegroundColor -eq 'Yellow' }
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $StyleName -eq 'eva' }
        }

        It "names -BackgroundImage '' as ignored" {
            Invoke-TerminalStyle -Arg 'eva' -BackgroundImage ''
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter {
                "$Object" -ceq $script:ignoredImageLine -and $ForegroundColor -eq 'Yellow' }
            Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { "$Object" -ceq $script:ignoredNameLine }
        }

        It 'names the profile as ignored, and still resets: tstyles reset Ubuntu' {
            Invoke-TerminalStyle -Arg 'reset' -SubArg 'Ubuntu'
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter {
                "$Object" -ceq $script:ignoredNameLine -and $ForegroundColor -eq 'Yellow' }
            Should -Invoke Reset-StyleDirect -Times 1 -Exactly
        }

        It 'says it once for random, which hands the profile on to the apply' {
            # Invoke-RandomStyle runs for real here; only the apply it ends in is
            # mocked. The note belongs to the dispatcher, so neither of them
            # repeats it.
            Invoke-TerminalStyle -Arg 'random' -Target 'Ubuntu'
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -Because 'random must have reached the apply for once to mean once'
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { "$Object" -ceq $script:ignoredNameLine }
        }

        It 'says nothing is ignored when nothing was given' {
            Invoke-TerminalStyle -Arg 'eva'
            Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { "$Object" -like 'Ignored*' }
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly
        }

        It 'in a WSL tab of Windows Terminal, asks Get-TerminalKind and says where the profile is' {
            # The kind the apply acted on is Unknown there. Whether that is a WSL
            # tab of Windows Terminal is Get-TerminalKind's to answer, with
            # -IncludeWSLTab: it is the one reader of WT_SESSION (its own tests
            # pin the answer).
            Mock Get-TerminalKind { if ($IncludeWSLTab) { 'WindowsTerminalWSL' } else { 'Unknown' } }
            Invoke-TerminalStyle -Arg 'eva' -SubArg 'Ubuntu'
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter {
                "$Object" -ceq $script:wslNameLine -and $ForegroundColor -eq 'Yellow' }
            Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { "$Object" -ceq $script:ignoredNameLine }
        }
    }
}
