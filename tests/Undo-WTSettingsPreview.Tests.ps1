# Pester 5 tests for Undo-WTSettingsPreview: taking a preview back out of a
# settings.json that changed after it was written, keeping every other change.
#
# Esc used to write the snapshot back whole, so anything Windows Terminal's
# Settings UI, Settings Sync or another command wrote while the picker or the
# tuner was open was thrown away. Pure: text in, text out.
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

Describe 'Undo-WTSettingsPreview' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedRoot = $script:TStylesDataRoot
            $sand = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot = $sand
            $enc = [System.Text.UTF8Encoding]::new($false)
            $script:probe = Join-Path (Join-Path $sand 'styles') 'probe'
            [void][System.IO.Directory]::CreateDirectory($script:probe)
            [System.IO.File]::WriteAllText((Join-Path $script:probe 'scheme.json'), '{"name":"probe","background":"#101010","foreground":"#f0f0f0"}', $enc)
            [System.IO.File]::WriteAllText((Join-Path $script:probe 'theme.json'), '{"colorScheme":"probe","opacity":85,"font":{"face":"Menlo","size":12}}', $enc)
            Mock Get-StyleBundledBackground { $null }
            $script:O = '{"profiles":{"list":[{"guid":"{a}","name":"PowerShell","colorScheme":"Campbell","font":{"face":"Consolas","size":11}}]},"schemes":[{"name":"Campbell","background":"#0C0C0C"}]}'
            $script:P = Get-StylePreviewJson -OriginalJson $script:O -StyleDir $script:probe -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
            $script:ps = { param($json) @(($json | ConvertFrom-Json).profiles.list | Where-Object { $_.name -eq 'PowerShell' })[0] }
            $script:withCurrent = {
                param([scriptblock]$Edit)
                $o = $script:P | ConvertFrom-Json
                & $Edit $o
                $o | ConvertTo-Json -Depth 100
            }
        }
        AfterEach { $script:TStylesDataRoot = $script:savedRoot }

        It 'leaves a value changed after the preview, and names it' {
            $c = & $script:withCurrent {
                param($o)
                @($o.profiles.list)[0].opacity = 55
                $o | Add-Member -NotePropertyName copyOnSelect -NotePropertyValue $true
            }
            $u = Undo-WTSettingsPreview -OriginalJson $script:O -PreviewJson $script:P -CurrentJson $c -TargetName 'PowerShell'
            (@($u.Kept) -join ',') | Should -BeExactly 'opacity'
            $e = & $script:ps $u.Text
            $e.opacity | Should -Be 55
            $e.colorScheme | Should -Be 'Campbell'
            $e.font.face | Should -Be 'Consolas'
            $u.Undone | Should -Contain 'colorScheme'
            $u.Undone | Should -Contain 'font'
            ($u.Text | ConvertFrom-Json).copyOnSelect | Should -BeTrue
        }

        It 'recognises the preview after Windows Terminal re-serialises the file' {
            $c = & $script:withCurrent {
                param($o)
                $e = @($o.profiles.list)[0]
                $names = @($e.PSObject.Properties | ForEach-Object { $_.Name }); [array]::Reverse($names)
                $rev = [ordered]@{}; foreach ($n in $names) { $rev[$n] = $e.$n }
                $o.profiles.list = @([pscustomobject]$rev)
                $o | Add-Member -NotePropertyName copyOnSelect -NotePropertyValue $true
            }
            # 5.1 writes `"size":  12` with two spaces; pwsh 7 one.
            $c = [regex]::Replace($c, '"size":\s+12', '"size": 12.0')
            $c | Should -Match '12\.0' -Because 'control: the re-serialised number must be in the text'
            ((& $script:ps $c).font | ConvertTo-Json -Compress) |
                Should -Not -BeExactly ((& $script:ps $script:P).font | ConvertTo-Json -Compress) -Because 'control: plain JSON differs'

            $u = Undo-WTSettingsPreview -OriginalJson $script:O -PreviewJson $script:P -CurrentJson $c -TargetName 'PowerShell'
            @($u.Kept).Count | Should -Be 0
            $u.Undone | Should -Contain 'font'
            $u.Undone | Should -Contain 'colorScheme'
            ConvertTo-CanonicalJson (& $script:ps $u.Text) | Should -BeExactly (ConvertTo-CanonicalJson (& $script:ps $script:O))
        }

        It "puts back the base scheme the tuner's scratch preview wrote over" {
            $O2 = '{"profiles":{"list":[{"guid":"{a}","name":"PowerShell","colorScheme":"eva"}]},"schemes":[{"name":"eva","background":"#000000"}]}'
            $scratch = Join-Path $script:TStylesDataRoot 'scratch/eva'
            [void][System.IO.Directory]::CreateDirectory($scratch)
            [System.IO.File]::WriteAllText((Join-Path $scratch 'scheme.json'), '{"name":"eva","background":"#222222"}')
            [System.IO.File]::WriteAllText((Join-Path $scratch 'theme.json'), '{"colorScheme":"eva","opacity":70}')
            $P2 = Get-StylePreviewJson -OriginalJson $O2 -StyleDir $scratch -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
            $o = $P2 | ConvertFrom-Json; $o | Add-Member -NotePropertyName copyOnSelect -NotePropertyValue $true
            $u = Undo-WTSettingsPreview -OriginalJson $O2 -PreviewJson $P2 -CurrentJson ($o | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'
            $t = $u.Text | ConvertFrom-Json
            ConvertTo-CanonicalJson @($t.schemes | Where-Object { $_.name -eq 'eva' })[0] |
                Should -BeExactly (ConvertTo-CanonicalJson @(($O2 | ConvertFrom-Json).schemes)[0])
            @((& $script:ps $u.Text).PSObject.Properties.Match('opacity')).Count | Should -Be 0
            $t.copyOnSelect | Should -BeTrue
            $u.Undone | Should -Contain 'schemes/eva'
        }

        It "puts back the base scheme the tuner's scratch preview wrote over, while another profile wears it" {
            $O2 = '{"profiles":{"list":[{"guid":"{a}","name":"PowerShell","colorScheme":"eva"},{"guid":"{b}","name":"Ubuntu","colorScheme":"eva"}]},"schemes":[{"name":"eva","background":"#000000"}]}'
            $scratch = Join-Path $script:TStylesDataRoot 'scratch/eva'
            [void][System.IO.Directory]::CreateDirectory($scratch)
            [System.IO.File]::WriteAllText((Join-Path $scratch 'scheme.json'), '{"name":"eva","background":"#222222"}')
            [System.IO.File]::WriteAllText((Join-Path $scratch 'theme.json'), '{"colorScheme":"eva","opacity":70}')
            $P2 = Get-StylePreviewJson -OriginalJson $O2 -StyleDir $scratch -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
            $o = $P2 | ConvertFrom-Json; $o | Add-Member -NotePropertyName copyOnSelect -NotePropertyValue $true
            $u = Undo-WTSettingsPreview -OriginalJson $O2 -PreviewJson $P2 -CurrentJson ($o | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'
            $eva = @(($u.Text | ConvertFrom-Json).schemes | Where-Object { [string]$_.name -ceq 'eva' })
            $eva.Count | Should -Be 1
            ConvertTo-CanonicalJson $eva[0] | Should -BeExactly (ConvertTo-CanonicalJson @(($O2 | ConvertFrom-Json).schemes)[0])
            ($u.Undone -ccontains 'schemes/eva') | Should -BeTrue
            (@($u.Worn | ForEach-Object { [string]$_.Scheme }) -join ',') | Should -BeExactly ''
        }

        It 'keeps a scheme the preview added that another profile wears now, and names the wearer' {
            $O2 = '{"profiles":{"list":[{"guid":"{a}","name":"PowerShell","colorScheme":"Campbell","font":{"face":"Consolas","size":11}},{"guid":"{b}","name":"Ubuntu","colorScheme":"Campbell"}]},"schemes":[{"name":"Campbell","background":"#0C0C0C"}]}'
            $P2 = Get-StylePreviewJson -OriginalJson $O2 -StyleDir $script:probe -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
            $named = { param($doc, [string]$Name) @($doc.profiles.list | Where-Object { "$($_.name)" -ceq $Name })[0] }
            $probeIn = { param($doc) @($doc.schemes | Where-Object { $null -ne $_ -and "$($_.name)" -ceq 'probe' }) }
            $c = ConvertFrom-JsoncText -Json $P2
            (& $named $c 'Ubuntu').colorScheme = 'probe'
            (& $named $c 'PowerShell').colorScheme | Should -BeExactly 'probe' -Because 'control: the preview is on the target'

            $u = Undo-WTSettingsPreview -OriginalJson $O2 -PreviewJson $P2 -CurrentJson ($c | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'

            $t = ConvertFrom-JsoncText -Json $u.Text
            $left = @(& $probeIn $t)
            $left.Count | Should -Be 1
            $fromP = @(& $probeIn (ConvertFrom-JsoncText -Json $P2))[0]
            ConvertTo-CanonicalJson $left[0] | Should -BeExactly (ConvertTo-CanonicalJson $fromP)
            (& $named $t 'PowerShell').colorScheme | Should -BeExactly 'Campbell'
            (& $named $t 'Ubuntu').colorScheme | Should -BeExactly 'probe'
            ($u.Undone -ccontains 'colorScheme') | Should -BeTrue
            ($u.Undone -ccontains 'schemes/probe') | Should -BeFalse
            ($u.Kept -ccontains 'schemes/probe') | Should -BeFalse
            (@($u.Worn | ForEach-Object { [string]$_.Scheme }) -join ',') | Should -BeExactly 'probe'
            (@($u.Worn | ForEach-Object { @($_.By) -join '+' }) -join ',') | Should -BeExactly 'Ubuntu'

            # Control, C0: P plus copyOnSelect. Nothing else wears probe, so it goes.
            $c0 = ConvertFrom-JsoncText -Json $P2
            $c0 | Add-Member -NotePropertyName copyOnSelect -NotePropertyValue $true
            $u0 = Undo-WTSettingsPreview -OriginalJson $O2 -PreviewJson $P2 -CurrentJson ($c0 | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'
            @(& $probeIn (ConvertFrom-JsoncText -Json $u0.Text)).Count | Should -Be 0
            ($u0.Undone -ccontains 'schemes/probe') | Should -BeTrue
            (@($u0.Worn | ForEach-Object { [string]$_.Scheme }) -join ',') | Should -BeExactly ''
            # Two calls: the BeforeEach's $script:P (:33), which Pester counts in the It's scope (its Mock plugin
            # sets up the test's mock table at EachTestSetupStart, before BeforeEach runs), and P2.
            Should -Invoke Get-StyleBundledBackground -Scope It -Times 2 -Exactly
        }

        It 'takes the style''s zed out and leaves the user''s Zed' {
            $zed = Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'zed'; [void][System.IO.Directory]::CreateDirectory($zed)
            [System.IO.File]::WriteAllText((Join-Path $zed 'scheme.json'), '{"name":"zed","background":"#202020"}')
            [System.IO.File]::WriteAllText((Join-Path $zed 'theme.json'), '{"colorScheme":"zed","opacity":75}')
            $O2 = '{"profiles":{"list":[{"guid":"{a}","name":"PowerShell","colorScheme":"Campbell"}]},"schemes":[{"name":"Campbell","background":"#0C0C0C"},{"name":"Zed","background":"#123456"}]}'
            $P2 = Get-StylePreviewJson -OriginalJson $O2 -StyleDir $zed -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
            $c = $P2 | ConvertFrom-Json; $c | Add-Member -NotePropertyName copyOnSelect -NotePropertyValue $true
            $u = Undo-WTSettingsPreview -OriginalJson $O2 -PreviewJson $P2 -CurrentJson ($c | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'
            $t = ConvertFrom-JsoncText -Json $u.Text
            $user = @($t.schemes | Where-Object { [string]$_.name -ceq 'Zed' })
            $user.Count | Should -Be 1
            ConvertTo-CanonicalJson $user[0] | Should -BeExactly (ConvertTo-CanonicalJson @(($O2 | ConvertFrom-Json).schemes)[1])
            @($t.schemes | Where-Object { [string]$_.name -ceq 'zed' }).Count | Should -Be 0
            (@($u.Undone) -ccontains 'schemes/zed') | Should -BeTrue
            (@($u.Undone) -ccontains 'schemes/Zed') | Should -BeFalse
        }

        It 'a value already back at the original is neither undone nor kept' {
            $o = $script:O | ConvertFrom-Json; $o | Add-Member -NotePropertyName copyOnSelect -NotePropertyValue $true
            $u = Undo-WTSettingsPreview -OriginalJson $script:O -PreviewJson $script:P -CurrentJson ($o | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'
            @($u.Undone).Count | Should -Be 0
            @($u.Kept).Count | Should -Be 0
            ($u.Text | ConvertFrom-Json).copyOnSelect | Should -BeTrue
        }

        It 'puts a profile renamed since the preview back by its guid, and drops the scheme nothing wears now' {
            $c = ConvertFrom-JsoncText -Json $script:P
            @($c.profiles.list)[0].name = 'PS7'
            @($c.profiles.list)[0].colorScheme | Should -BeExactly 'probe' -Because 'control: the preview is on PS7'
            $u = Undo-WTSettingsPreview -OriginalJson $script:O -PreviewJson $script:P -CurrentJson ($c | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'
            $t = ConvertFrom-JsoncText -Json $u.Text
            (@($t.profiles.list | ForEach-Object { [string]$_.name }) -join ',') | Should -BeExactly 'PS7'
            $e = @($t.profiles.list)[0]
            $e.colorScheme | Should -BeExactly 'Campbell'
            @($e.PSObject.Properties.Match('opacity')).Count | Should -Be 0
            $e.font.face | Should -BeExactly 'Consolas'
            ($u.Undone -ccontains 'colorScheme') | Should -BeTrue
            (@($t.schemes | ForEach-Object { [string]$_.name }) -join ',') | Should -BeExactly 'Campbell'
            @($u.Worn).Count | Should -Be 0
            # Found again, so nothing is said to be lost.
            $u.ContainsKey('Lost') | Should -BeTrue
            ($null -eq $u.Lost) | Should -BeTrue
            Should -Invoke Get-StyleBundledBackground -Scope It -Times 1 -Exactly   # the BeforeEach's $script:P
        }

        It 'finds a profile with no guid by its name, and only by its name' {
            $O3 = $script:O.Replace('"guid":"{a}",', '')
            $P3 = Get-StylePreviewJson -OriginalJson $O3 -StyleDir $script:probe -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
            $c = ConvertFrom-JsoncText -Json $P3
            $c | Add-Member -NotePropertyName copyOnSelect -NotePropertyValue $true
            $u = Undo-WTSettingsPreview -OriginalJson $O3 -PreviewJson $P3 -CurrentJson ($c | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'
            @((ConvertFrom-JsoncText -Json $u.Text).profiles.list)[0].colorScheme | Should -BeExactly 'Campbell'
            ($u.Undone -ccontains 'colorScheme') | Should -BeTrue
            # Renamed, it cannot be told from a new profile: it is left as it is, and the scheme it wears stays (Task 3).
            $c2 = ConvertFrom-JsoncText -Json $P3
            @($c2.profiles.list)[0].name = 'PS7'
            $u2 = Undo-WTSettingsPreview -OriginalJson $O3 -PreviewJson $P3 -CurrentJson ($c2 | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'
            @((ConvertFrom-JsoncText -Json $u2.Text).profiles.list)[0].colorScheme | Should -BeExactly 'probe'
            (@($u2.Worn | ForEach-Object { @($_.By) -join '+' }) -join ',') | Should -BeExactly 'PS7'
            Should -Invoke Get-StyleBundledBackground -Scope It -Times 2 -Exactly
        }

        It 'changes nothing when two profiles carry the guid now, and names them in file order' {
            # The user's own 'probe', which the preview writes over, and a tstyles
            # image on profiles.defaults, which it clears: both would go back.
            $img = Join-Path (Join-Path $script:TStylesDataRoot 'cache') 'probe.gif'
            Test-ManagedBackgroundPath -Path $img | Should -BeTrue -Because "premise: the image is tstyles'"
            $O2 = '{"profiles":{"defaults":{"backgroundImage":' + (ConvertTo-Json -InputObject $img) + '},' +
                  '"list":[{"guid":"{a}","name":"PowerShell","colorScheme":"Campbell"}]},' +
                  '"schemes":[{"name":"Campbell","background":"#0C0C0C"},{"name":"probe","background":"#999999"}]}'
            $P2 = Get-StylePreviewJson -OriginalJson $O2 -StyleDir $script:probe -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
            $c = ConvertFrom-JsoncText -Json $P2
            @($c.profiles.defaults.PSObject.Properties.Match('backgroundImage')).Count | Should -Be 0 -Because 'premise: the preview cleared the image'
            @($c.schemes | Where-Object { [string]$_.name -ceq 'probe' })[0].background | Should -BeExactly '#101010' -Because 'premise: the preview wrote over the user''s probe'
            # Meanwhile, by hand: a copy of the profile, guid and all, after it.
            $c.profiles.list = @(@($c.profiles.list)[0], [pscustomobject]@{ guid = '{a}'; name = 'Copy'; colorScheme = 'Campbell' })
            $cj = $c | ConvertTo-Json -Depth 100

            $u = Undo-WTSettingsPreview -OriginalJson $O2 -PreviewJson $P2 -CurrentJson $cj -TargetName 'PowerShell'

            @($u.Undone).Count | Should -Be 0
            @($u.Kept).Count | Should -Be 0
            @($u.Worn).Count | Should -Be 0
            ConvertTo-CanonicalJson (ConvertFrom-JsoncText -Json $u.Text) | Should -BeExactly (ConvertTo-CanonicalJson (ConvertFrom-JsoncText -Json $cj))
            $u.Lost.Name | Should -BeExactly 'PowerShell'
            (@($u.Lost.Shared | ForEach-Object { [string]$_ }) -join ',') | Should -BeExactly 'PowerShell,Copy'
            Should -Invoke Get-StyleBundledBackground -Scope It -Times 2 -Exactly   # the BeforeEach's $script:P, and P2
        }

        It 'puts back the rest of the preview when its profile is gone, and names the profile' {
            $O2 = '{"profiles":{"list":[{"guid":"{a}","name":"PowerShell","colorScheme":"Campbell"}]},' +
                  '"schemes":[{"name":"Campbell","background":"#0C0C0C"},{"name":"probe","background":"#999999"}]}'
            $P2 = Get-StylePreviewJson -OriginalJson $O2 -StyleDir $script:probe -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
            $c = ConvertFrom-JsoncText -Json $P2
            $c.profiles.list = @()

            $u = Undo-WTSettingsPreview -OriginalJson $O2 -PreviewJson $P2 -CurrentJson ($c | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'

            ($u.Undone -ccontains 'schemes/probe') | Should -BeTrue
            $mine = @((ConvertFrom-JsoncText -Json $u.Text).schemes | Where-Object { [string]$_.name -ceq 'probe' })
            $mine.Count | Should -Be 1
            $mine[0].background | Should -BeExactly '#999999'
            $u.Lost.Name | Should -BeExactly 'PowerShell'
            ($null -eq $u.Lost.Shared) | Should -BeFalse -Because 'Shared is an array, never $null'
            @($u.Lost.Shared).Count | Should -Be 0
            Should -Invoke Get-StyleBundledBackground -Scope It -Times 2 -Exactly   # the BeforeEach's $script:P, and P2
        }

        It 'has no Lost for a defaults target, even where the file has no defaults block now' {
            $P2 = Get-StylePreviewJson -OriginalJson $script:O -StyleDir $script:probe -TargetName 'defaults' -BackgroundImage '' -BackgroundImageProvided $false
            $p = ConvertFrom-JsoncText -Json $P2
            $p.profiles.defaults.colorScheme | Should -BeExactly 'probe' -Because 'premise: the preview is on profiles.defaults'
            # Meanwhile, the file is rewritten in the legacy flat form, which has no defaults block.
            $c = [pscustomobject]@{ profiles = @($p.profiles.list); schemes = @($p.schemes) }
            (Find-WTProfileAgain -Original (ConvertFrom-JsoncText -Json $script:O) -Current $c -TargetName 'defaults').Ok |
                Should -BeFalse -Because 'premise: the lookup finds no defaults block'

            $u = Undo-WTSettingsPreview -OriginalJson $script:O -PreviewJson $P2 -CurrentJson ($c | ConvertTo-Json -Depth 100) -TargetName 'defaults'

            ($u.Undone -ccontains 'schemes/probe') | Should -BeTrue -Because 'control: the undo ran'
            $u.ContainsKey('Lost') | Should -BeTrue
            ($null -eq $u.Lost) | Should -BeTrue
            Should -Invoke Get-StyleBundledBackground -Scope It -Times 2 -Exactly   # the BeforeEach's $script:P, and P2
        }

        Context "the picker's Enter after its profile changed (Complete-PickerSettingsCommit)" {
            $ps   = '{"guid":"{a}","name":"PowerShell","colorScheme":"Campbell"}'   # row data, read at discovery
            $pwsh = '{"guid":"{b}","name":"pwsh","colorScheme":"Campbell"}'
            BeforeEach {
                $script:savedWtId = $env:WT_PROFILE_ID
                $env:WT_PROFILE_ID = '{z}'   # names no profile, so the file order breaks a tie
                $script:f = Join-Path $script:TStylesDataRoot 'settings.json'
                $script:probe2 = Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'probe2'
                [void][System.IO.Directory]::CreateDirectory($script:probe2)
                [System.IO.File]::WriteAllText((Join-Path $script:probe2 'scheme.json'), '{"name":"probe2","background":"#202020"}')
                [System.IO.File]::WriteAllText((Join-Path $script:probe2 'theme.json'), '{"colorScheme":"probe2","opacity":70}')
                $script:handed = [System.Collections.Generic.List[string]]::new()
                # The session opens on the file, previews probe on PowerShell, then another program edits the file.
                $script:openAndEdit = {
                    param([string]$List, [scriptblock]$Edit)
                    [System.IO.File]::WriteAllText($script:f, "{`n  // mine`n" + '"profiles":{"list":[' + $List + ']},"schemes":[{"name":"Campbell","background":"#0C0C0C"}]}')
                    $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:f -By picker -TargetName 'PowerShell'
                    $pv = Get-StylePreviewJson -OriginalJson $s.OriginalText -StyleDir $script:probe -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
                    Write-FilePreview -Session $s -Text $pv | Should -BeExactly 'written'
                    $d = ConvertFrom-JsoncText -Json $pv
                    & $Edit $d
                    [System.IO.File]::WriteAllText($script:f, ($d | ConvertTo-Json -Depth 100))
                    $s
                }
                $script:enter = {
                    param($s)
                    Complete-PickerSettingsCommit -Session $s -BeforeChange { param($From, $Report) $script:handed.Add([string]$From) } `
                        -StyleDir $script:probe2 -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
                }
            }
            AfterEach { $env:WT_PROFILE_ID = $script:savedWtId }

            It 'styles the profile under the name it has now: <Case>' -ForEach @(
                @{ Case = 'renamed'; List = $ps; Edit = { param($d) @($d.profiles.list)[0].name = 'PS7' }; Names = 'PS7'; Schemes = 'probe2' }
                @{ Case = 'renamed to the name of a profile after it, ignoring case'; List = "$ps,$pwsh"
                   Edit = { param($d) @($d.profiles.list)[0].name = 'PWSH' }; Names = 'PWSH,pwsh'; Schemes = 'probe2,Campbell' }
            ) {
                $s = & $script:openAndEdit $List $Edit
                $r = & $script:enter $s
                $r.Status | Should -BeExactly 'merged'
                $t = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:f))
                (@($t.profiles.list | ForEach-Object { [string]$_.name }) -join ',') | Should -BeExactly $Names
                (@($t.profiles.list | ForEach-Object { [string]$_.colorScheme }) -join ',') | Should -BeExactly $Schemes
                ((@($t.schemes | ForEach-Object { [string]$_.name }) | Sort-Object) -join ',') | Should -BeExactly 'Campbell,probe2'
                ($script:handed -join ',') | Should -BeExactly (Get-FilePreviewRecordPath -Kind WindowsTerminal -Path $script:f).Original
                Should -Invoke Get-StyleBundledBackground -Scope It -Times 3 -Exactly   # $script:P, the preview, Enter's merge
            }

            It 'writes nothing, and says why, when <Case>' -ForEach @(
                @{ Case = 'it was renamed to the name of a profile before it, ignoring case'; List = "$pwsh,$ps"
                   Edit = { param($d) @($d.profiles.list)[1].name = 'PWSH' }
                   Reason = "the profile 'PowerShell' is named 'PWSH' now, and a style applied by that name would land on another profile" }
                @{ Case = 'it was removed and a new profile took its name'; List = $ps
                   Edit = { param($d) $d.profiles.list = @([pscustomobject]@{ guid = '{c}'; name = 'PowerShell'; colorScheme = 'Campbell' }) }
                   Reason = "the profile 'PowerShell' was removed, renamed or unnamed, or its guid was changed or given to another profile, while the picker was open" }
                @{ Case = 'another profile was given its guid'; List = $ps
                   Edit = { param($d) $d.profiles.list = @(@($d.profiles.list)[0], [pscustomobject]@{ guid = '{a}'; name = 'Copy'; colorScheme = 'Campbell' }) }
                   Reason = "the profile 'PowerShell' was removed, renamed or unnamed, or its guid was changed or given to another profile, while the picker was open" }
                @{ Case = 'a profile of the same name moved ahead of it'; List = $ps + ',' + $ps.Replace('{a}', '{b}')
                   Edit = { param($d) $d.profiles.list = @(@($d.profiles.list)[1], @($d.profiles.list)[0]) }
                   Reason = "a style applied by the name 'PowerShell' would land on another profile now" }
                # Found by its guid, it answers to no name: a style applied by name would land on no profile.
                @{ Case = 'its name was deleted'; List = $ps
                   Edit = { param($d) [void]@($d.profiles.list)[0].PSObject.Properties.Remove('name') }
                   Reason = "the profile 'PowerShell' was removed, renamed or unnamed, or its guid was changed or given to another profile, while the picker was open" }
            ) {
                $s = & $script:openAndEdit $List $Edit
                $edited = [System.IO.File]::ReadAllText($script:f)
                $r = & $script:enter $s
                $r.Status | Should -BeExactly 'failed'
                $r.Reason | Should -BeExactly $Reason
                [System.IO.File]::ReadAllText($script:f) | Should -BeExactly $edited
                $script:handed.Count | Should -Be 0
                # The picker's failed branch (tstyles.ps1) prints this first, then the put-back's lines, then
                # "Nothing was applied."
                Mock Write-Host {}
                $r.Style = 'probe2'
                Show-FilePreviewResult -Result $r
                Should -Invoke Write-Host -Scope It -Times 1 -Exactly -ParameterFilter {
                    [string]$Object -ceq ("  Could not write 'probe2' into " + $script:f + ': ' + $Reason) -and $ForegroundColor -eq 'Yellow' }
                Should -Invoke Write-Host -Scope It -Times 1 -Exactly
                # That branch's put-back uses the same lookup to find the profile the preview was written to.
                # Where another profile now carries its guid, that lookup finds neither, and nothing tells
                # which of the two the preview was written to: the put-back changes nothing and says 'left'.
                $back = Restore-FilePreview -Session $s -End
                if ($Case -ceq 'another profile was given its guid') {
                    $back.Status | Should -BeExactly 'left'
                    [System.IO.File]::ReadAllText($script:f) | Should -BeExactly $edited
                } else {
                    $back.Status | Should -BeExactly 'merged'
                    $t = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:f))
                    ((@($t.profiles.list | ForEach-Object { [string]$_.colorScheme }) | Sort-Object -Unique) -join ',') | Should -BeExactly 'Campbell'
                }
                Should -Invoke Get-StyleBundledBackground -Scope It -Times 2 -Exactly   # Enter's block threw before any merge
            }
        }
    }
}

Describe 'Find-WTProfileAgain' {
    InModuleScope TerminalStyles {
        BeforeEach { $script:savedWtId = $env:WT_PROFILE_ID }
        AfterEach  { $env:WT_PROFILE_ID = $script:savedWtId }

        # Shared names the profiles that carry the guid now, when more than one does; '' is the empty array.
        It '<Case>' -ForEach @(
            @{ Case = 'follows a rename by guid'; Session = ''; Was = '{"guid":"{a}","name":"PowerShell"}'; Now = '{"guid":"{a}","name":"PS7"}'; Found = '{"guid":"{a}","name":"PS7"}'; Shared = '' }
            @{ Case = 'compares guids ignoring case'; Session = ''; Was = '{"guid":"{a}","name":"PowerShell"}'; Now = '{"guid":"{A}","name":"PS7"}'; Found = '{"guid":"{A}","name":"PS7"}'; Shared = '' }
            @{ Case = 'never takes a profile that only shares the name'; Session = ''; Was = '{"guid":"{a}","name":"PowerShell"}'; Now = '{"guid":"{c}","name":"PowerShell"}'; Found = 'null'; Shared = '' }
            @{ Case = 'refuses a guid two profiles carry now'; Session = ''; Was = '{"guid":"{a}","name":"PowerShell"}'; Now = '{"guid":"{a}","name":"PowerShell"},{"guid":"{a}","name":"PS7"}'; Found = 'null'; Shared = 'PowerShell,PS7' }
            @{ Case = 'labels a carrier with no name as Get-WTProfileLabel does'; Session = ''; Was = '{"guid":"{a}","name":"PowerShell"}'; Now = '{"guid":"{a}","name":"PowerShell"},{"guid":"{a}"}'; Found = 'null'; Shared = 'PowerShell,(unnamed profile)' }
            @{ Case = 'finds a profile with no guid by its name, ignoring case as today'; Session = ''; Was = '{"name":"PowerShell"}'; Now = '{"name":"POWERSHELL","x":1}'; Found = '{"name":"POWERSHELL","x":1}'; Shared = '' }
            @{ Case = 'loses a profile with no guid once it is renamed'; Session = ''; Was = '{"name":"PowerShell"}'; Now = '{"name":"PS7"}'; Found = 'null'; Shared = '' }
            @{ Case = 'follows the profile the session tie-break chose in -Original'; Session = '{b}'
               Was = '{"guid":"{a}","name":"PowerShell"},{"guid":"{b}","name":"PowerShell"}'; Now = '{"guid":"{a}","name":"PowerShell"},{"guid":"{b}","name":"Mine"}'; Found = '{"guid":"{b}","name":"Mine"}'; Shared = '' }
            @{ Case = 'goes by name for a guid -Original already gave to two profiles'; Session = ''
               Was = '{"guid":"{a}","name":"PowerShell"},{"guid":"{a}","name":"Copy"}'; Now = '{"guid":"{a}","name":"PowerShell","x":1},{"guid":"{a}","name":"Copy"}'; Found = '{"guid":"{a}","name":"PowerShell","x":1}'; Shared = '' }
        ) {
            $env:WT_PROFILE_ID = $Session
            $doc = { param([string]$List) ConvertFrom-JsoncText -Json ('{"profiles":{"list":[' + $List + ']}}') }
            $r = Find-WTProfileAgain -Original (& $doc $Was) -Current (& $doc $Now) -TargetName 'PowerShell'
            ConvertTo-CanonicalJson $r.Entry | Should -BeExactly $Found
            $r.Ok | Should -Be ($Found -cne 'null')
            $r.IsDefaults | Should -BeFalse
            ($null -eq $r.Shared) | Should -BeFalse -Because 'Shared is an array, never $null'
            ($r.Shared -is [string[]]) | Should -BeTrue
            (@($r.Shared | ForEach-Object { [string]$_ }) -join ',') | Should -BeExactly $Shared
        }

        It 'follows a rename in the legacy flat profiles array' {
            $r = Find-WTProfileAgain -Original (ConvertFrom-JsoncText -Json '{"profiles":[{"guid":"{a}","name":"PowerShell"}]}') `
                -Current (ConvertFrom-JsoncText -Json '{"profiles":[{"guid":"{a}","name":"PS7"}]}') -TargetName 'PowerShell'
            ConvertTo-CanonicalJson $r.Entry | Should -BeExactly '{"guid":"{a}","name":"PS7"}'
        }

        It 'answers defaults with the defaults block of -Current' {
            $r = Find-WTProfileAgain -Original (ConvertFrom-JsoncText -Json '{"profiles":{"defaults":{"x":1},"list":[]}}') `
                -Current (ConvertFrom-JsoncText -Json '{"profiles":{"defaults":{"x":2},"list":[]}}') -TargetName 'defaults'
            ($r.Ok -and $r.IsDefaults) | Should -BeTrue
            ConvertTo-CanonicalJson $r.Entry | Should -BeExactly '{"x":2}'
            ($null -eq $r.Shared) | Should -BeFalse -Because 'Shared is an array, never $null'
            @($r.Shared).Count | Should -Be 0
        }
    }
}
