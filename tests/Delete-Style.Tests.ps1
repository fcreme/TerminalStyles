# Pester 5 tests: `tstyles delete`, and the ownership question underneath it.
#
# THE PREMISE THAT WAS WRONG. The obvious way to tell a user's style from a
# bundled one is its path -- "is FullName under the data root". On a BOOTSTRAP
# install that is false for every style: install.ps1 sets its install dir to
# Get-TStylesDataRoot, so $ModuleRoot IS $DataRoot and styles/ holds the sixteen
# bundled styles beside the user's own. Measured on a real machine: a
# path-prefix predicate reports all seventeen as the user's. A badge built on it
# mislabels the bundled set; a delete guard built on it offers to delete them.
#
# So ownership is answered per layout, and where there is no evidence the answer
# is 'unknown' and the command refuses. Never claim ownership the tool cannot
# prove.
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

Describe 'Get-StyleOrigin' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData   = $script:TStylesDataRoot
            $script:savedModule = $script:TStylesModuleRoot
            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
        }

        function script:New-Style([string]$Root, [string]$Name, [switch]$Tuned) {
            $d = Join-Path (Join-Path $Root 'styles') $Name
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), '{"name":"' + $Name + '"}')
            if ($Tuned) { [System.IO.File]::WriteAllText((Join-Path $d 'tune.json'), '{"base":"eva"}') }
            $d
        }

        Context 'bootstrap layout -- one root for bundled and user styles' {
            BeforeEach {
                $script:TStylesDataRoot = $script:root
                $script:TStylesModuleRoot = $script:root
                script:New-Style $script:root 'eva'      | Out-Null
                script:New-Style $script:root 'forest' -Tuned | Out-Null
                script:New-Style $script:root 'mine'   -Tuned | Out-Null
                script:New-Style $script:root 'handmade'      | Out-Null
            }

            It 'reads the install manifest, not the path' {
                [System.IO.File]::WriteAllText((Join-Path $script:root '.installed-files'),
                    "styles/eva`nstyles/forest`ntstyles.ps1`n")
                $claim = Get-InstalledStyleClaim
                $one   = Test-StylesRootsAreOne
                $one | Should -BeTrue -Because 'this layout is what makes the path useless'

                $o = { param($n) Get-StyleOrigin -Name $n -StyleDir (Join-Path (Join-Path $script:root 'styles') $n) -Claim $claim -RootsAreOne $one }
                & $o 'eva'      | Should -Be 'bundled'
                & $o 'mine'     | Should -Be 'yours'
                & $o 'handmade' | Should -Be 'yours' -Because 'the manifest does not claim it'
                & $o 'forest'   | Should -Be 'yours' -Because 'tune.json makes a shipped style the user''s, as uninstall already decides'
            }

            It 'says unknown rather than guessing when there is no manifest' {
                # The dangerous direction: "no manifest => nothing is claimed =>
                # everything is yours" would badge and offer to delete all
                # sixteen bundled styles.
                $claim = Get-InstalledStyleClaim
                $claim | Should -BeNullOrEmpty
                $one = Test-StylesRootsAreOne

                $o = { param($n) Get-StyleOrigin -Name $n -StyleDir (Join-Path (Join-Path $script:root 'styles') $n) -Claim $claim -RootsAreOne $one }
                & $o 'eva'  | Should -Be 'unknown'
                & $o 'mine' | Should -Be 'yours' -Because 'tune.json is proof regardless of the manifest'
            }

            It 'treats a manifest with no style lines as no manifest' {
                [System.IO.File]::WriteAllText((Join-Path $script:root '.installed-files'), "tstyles.ps1`nlib`n")
                Get-InstalledStyleClaim | Should -BeNullOrEmpty `
                    -Because 'an EMPTY claim would mean the installer placed no styles, so every one would read as yours'
            }
        }

        Context 'split layout -- separate module and data roots' {
            BeforeEach {
                $script:mod  = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
                $script:user = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
                $script:TStylesModuleRoot = $script:mod
                $script:TStylesDataRoot   = $script:user
                script:New-Style $script:mod  'eva'    | Out-Null
                script:New-Style $script:mod  'forest' | Out-Null
                script:New-Style $script:user 'eva' -Tuned | Out-Null
                script:New-Style $script:user 'mine' -Tuned | Out-Null
            }

            It 'calls a user style that shadows a bundled one a shadow' {
                Test-StylesRootsAreOne | Should -BeFalse
                Get-StyleOrigin -Name 'eva' -StyleDir (Get-StyleDir -StyleName 'eva') |
                    Should -Be 'shadow' -Because 'deleting it reveals the bundled original rather than removing the name'
                Get-StyleOrigin -Name 'forest' -StyleDir (Get-StyleDir -StyleName 'forest') | Should -Be 'bundled'
                Get-StyleOrigin -Name 'mine' -StyleDir (Get-StyleDir -StyleName 'mine')     | Should -Be 'yours'
            }
        }
    }
}

Describe 'Get-StyleDeletePlan decides before anything is touched' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData   = $script:TStylesDataRoot
            $script:savedModule = $script:TStylesModuleRoot
            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot = $script:root
            $script:TStylesModuleRoot = $script:root
            script:New-Style $script:root 'eva'  | Out-Null
            script:New-Style $script:root 'mine' -Tuned | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:root '.installed-files'), "styles/eva`n")
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
        }

        It 'refuses an empty name without throwing a binding error' {
            # Get-StyleDir's parameter is a Mandatory [string]: an empty name
            # throws a raw .NET binding error rather than returning $null, so
            # the emptiness has to be caught before the resolve.
            # Assigned OUTSIDE the Should -Not -Throw scriptblock: a
            # scriptblock runs in a child scope, so assigning there leaves the
            # outer variable $null and the assertions below inspect nothing.
            { Get-StyleDeletePlan -Name '' } | Should -Not -Throw
            $plan = Get-StyleDeletePlan -Name ''
            $plan.Ok     | Should -BeFalse
            $plan.Reason | Should -Be 'noname'
        }

        It 'refuses a bundled style' {
            $plan = Get-StyleDeletePlan -Name 'eva'
            $plan.Ok     | Should -BeFalse
            $plan.Reason | Should -Be 'bundled'
        }

        It 'refuses a name that resolves nowhere' {
            (Get-StyleDeletePlan -Name 'nope').Reason | Should -Be 'notfound'
        }

        It 'refuses a path pretending to be a name' {
            # Get-StyleDir already rejects these -- `tstyles tune ../styles/eva`
            # once deleted a real style -- so this pins that delete routes
            # through it rather than composing its own path.
            foreach ($bad in '../styles/eva', '..', '.', 'a/b') {
                (Get-StyleDeletePlan -Name $bad).Ok | Should -BeFalse -Because "'$bad' is not a style name"
            }
        }

        It 'plans a real deletion without writing anything' {
            $before = @(Get-ChildItem -LiteralPath (Join-Path $script:root 'styles') -Directory).Count
            $plan = Get-StyleDeletePlan -Name 'mine'
            $plan.Ok        | Should -BeTrue
            $plan.Origin    | Should -Be 'yours'
            $plan.TrashPath | Should -Match '\.deleted'
            @(Get-ChildItem -LiteralPath (Join-Path $script:root 'styles') -Directory).Count |
                Should -Be $before -Because 'planning must not mutate anything'
            Test-Path -LiteralPath (Get-StyleTrashRoot) | Should -BeFalse
        }

        It 'names the styles that lose their adjustments' {
            $child = script:New-Style $script:root 'child' -Tuned
            [System.IO.File]::WriteAllText((Join-Path $child 'tune.json'),
                '{"base":"mine","brightness":-20,"saturation":5}')

            $plan = Get-StyleDeletePlan -Name 'mine'
            @($plan.Children).Count | Should -Be 1
            $plan.Children[0].Name       | Should -Be 'child'
            $plan.Children[0].Brightness | Should -Be -20
            $plan.Children[0].Saturation | Should -Be 5
        }

        It 'is not stopped by a tuned style it cannot read' {
            $child = script:New-Style $script:root 'child' -Tuned
            [System.IO.File]::WriteAllText((Join-Path $child 'tune.json'),
                '{"base":"mine","brightness":"nope"}')

            $plan = Get-StyleDeletePlan -Name 'mine'
            $plan.Ok | Should -BeTrue
            @($plan.Children).Count | Should -Be 0
        }

        It 'names a dot-prefixed child too -- the tuner will create one' {
            # The children come off Get-AvailableStyles, which hid a
            # dot-prefixed directory on Unix (Get-ChildItem without -Force).
            # Test-StyleNameValid accepts a leading dot, so `tstyles tune mine`
            # -> "save as" -> `.wip` makes exactly this style -- and the RED
            # disclosure line, "'<name>' loses the brightness X and saturation Y
            # it was tuned by / nothing else records those values", then left it
            # out of a list the user is entitled to read as complete.
            foreach ($n in 'keeper', '.wip') {
                $c = script:New-Style $script:root $n -Tuned
                [System.IO.File]::WriteAllText((Join-Path $c 'tune.json'),
                    '{"base":"mine","brightness":30,"saturation":25}')
            }

            $plan = Get-StyleDeletePlan -Name 'mine'
            $names = @($plan.Children | ForEach-Object { $_.Name })
            $names | Should -Contain 'keeper'
            $names | Should -Contain '.wip' `
                -Because 'confirming the delete destroys the only record of its deltas'
        }
    }
}

Describe 'delete takes a style under the name it is listed by' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData    = $script:TStylesDataRoot
            $script:savedModule  = $script:TStylesModuleRoot
            $script:savedCurrent = $script:TStylesCurrent
            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot   = $script:root
            $script:TStylesModuleRoot = $script:root
            $script:TStylesCurrent    = Join-Path $script:root 'current-style.ps1'
            # Only eva and Mine: kept beside 'mine', 'Mine' would land in the
            # folder 'mine' where the file system ignores case.
            script:New-Style $script:root 'eva'  | Out-Null
            script:New-Style $script:root 'Mine' -Tuned | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:root '.installed-files'), "styles/eva`n")
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
            $script:TStylesCurrent    = $script:savedCurrent
        }

        It 'plans MINE as the style Mine' {
            $plan = Get-StyleDeletePlan -Name 'MINE'
            $plan.Ok | Should -BeTrue
            $plan.Name | Should -BeExactly 'Mine'
            [System.IO.Path]::GetFileName($plan.Dir) | Should -BeExactly 'Mine'
            [System.IO.Path]::GetFileName($plan.TrashPath) | Should -BeLikeExactly 'Mine-*'
            $plan.Consequence | Should -BeExactly "moves 'Mine' aside; nothing else provides that name"
            $lines = @(Show-StyleDeletePlan -Plan $plan 6>&1 | ForEach-Object { "$_" })
            @($lines | Where-Object { $_ -ceq "This will delete your style 'Mine':" }).Count | Should -Be 1
        }
        It 'refuses EVA under the name eva' {
            Mock Confirm-Action { $false }
            $lines = @(Invoke-TerminalStyleDelete -Name 'EVA' 6>&1 | ForEach-Object { "$_" })
            @($lines | Where-Object { $_ -ceq "'eva' is a bundled style -- it came with TerminalStyles, so there is nothing of yours to delete." }).Count |
                Should -Be 1
            Should -Invoke Confirm-Action -Times 0 -Exactly
        }
    }
}

Describe 'deleting moves the style aside rather than erasing it' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData   = $script:TStylesDataRoot
            $script:savedModule = $script:TStylesModuleRoot
            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot = $script:root
            $script:TStylesModuleRoot = $script:root
            $script:TStylesCurrent = Join-Path $script:root 'current-style.ps1'
            script:New-Style $script:root 'eva' | Out-Null
            script:New-Style $script:root 'mine' -Tuned | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:root '.installed-files'), "styles/eva`n")
            Mock Write-Host {}
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
        }

        It 'keeps every file, so the delete can be undone by hand' {
            # A move, not Remove-Item -Recurse. That is reversible, it cannot
            # leave a half-removed directory (dropping scheme.json first makes a
            # style invisible to BOTH Get-AvailableStyles and Get-StyleDir while
            # its other files remain), and it moves a symlinked style dir as a
            # link instead of descending into the target.
            Invoke-TerminalStyleDelete -Name 'mine' -Yes

            Get-StyleDir -StyleName 'mine' | Should -BeNullOrEmpty
            $kept = @(Get-ChildItem -LiteralPath (Get-StyleTrashRoot) -Directory)
            $kept.Count | Should -Be 1
            Test-Path -LiteralPath (Join-Path $kept[0].FullName 'scheme.json') | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $kept[0].FullName 'tune.json')   | Should -BeTrue
        }

        It 'refuses without consent when there is no console' {
            # Confirm-Action refuses rather than assuming when nobody can
            # answer, and delete must go through it like every other
            # destructive command.
            Mock Test-InteractiveConsole { $false }
            Invoke-TerminalStyleDelete -Name 'mine'
            Get-StyleDir -StyleName 'mine' | Should -Not -BeNullOrEmpty `
                -Because 'an unanswered prompt is not consent to delete'
        }

        It 'leaves a bundled style alone even with -Yes' {
            Invoke-TerminalStyleDelete -Name 'eva' -Yes
            Get-StyleDir -StyleName 'eva' | Should -Not -BeNullOrEmpty
            Test-Path -LiteralPath (Get-StyleTrashRoot) | Should -BeFalse
        }
    }
}

Describe 'delete is wired into the command surface' {
    It 'is a dispatched subcommand, so a style may no longer be called that' {
        InModuleScope TerminalStyles {
            $script:TStylesSubcommands | Should -Contain 'delete'
            # The completer and the name check read one list, so adding a
            # subcommand necessarily removes it as a style name -- the same
            # hazard `reset` introduced, and the reason they share a list.
            Test-StyleNameValid -Name 'delete' | Should -BeFalse
        }
    }

    It 'so are trash and restore, the two halves that read it back' {
        # The trash was write-only: `tstyles delete` printed the folder it had
        # just written and no command in the tool could name it afterwards.
        # Measured on 0.8.27: the dispatcher's own table held neither word, and
        # both `tstyles trash` and `tstyles restore` answered "Unknown command
        # or style" followed by the whole help screen.
        InModuleScope TerminalStyles {
            $script:TStylesSubcommands | Should -Contain 'trash'
            $script:TStylesSubcommands | Should -Contain 'restore'
            # The consequence of being on that list, stated rather than
            # discovered: a style can no longer be called either, because the
            # dispatch arm would win over it.
            Test-StyleNameValid -Name 'trash'   | Should -BeFalse
            Test-StyleNameValid -Name 'restore' | Should -BeFalse
        }
    }

    It 'routes trash and restore before it tries to match a style' {
        $src = (Get-Command Invoke-TerminalStyle).ScriptBlock.ToString()
        foreach ($sub in 'trash', 'restore') {
            $src | Should -Match "\`$Arg -eq '$sub'"
            $src.IndexOf("`$Arg -eq '$sub'") | Should -BeLessThan $src.IndexOf('$styleMatch = Get-ListedStyleName')
        }
    }

    It 'Invoke-TerminalStyle routes delete before it tries to match a style' {
        $src = (Get-Command Invoke-TerminalStyle).ScriptBlock.ToString()
        $src | Should -Match "\`$Arg -eq 'delete'"
        $src.IndexOf("`$Arg -eq 'delete'") | Should -BeLessThan $src.IndexOf('$styleMatch = Get-ListedStyleName')
    }
}

Describe 'the SPLIT-root layout is not proof of ownership either' {
    # The file header records the premise that was wrong on a bootstrap install:
    # the path cannot tell a user's style from a bundled one, because both roots
    # are the same directory. The split-root branch was written on the mirror
    # image of that premise -- that when the roots DO differ, the path can be
    # trusted absolutely -- and that is wrong in the case README documents at
    # line 81: a bootstrap and a PSGallery install coexisting.
    #
    # There, the loaded module is the versioned PSGallery directory while the
    # bootstrap's whole tree -- styles/ and its .installed-files manifest --
    # still sits in the data root. Every SHIPPED style then resolves out of the
    # data root and looked exactly like a style the user had made: `tstyles
    # list` badged all sixteen 'yours (shadows bundled)', and `tstyles delete
    # eva` offered to move eva to the trash calling it 'your style'. That is the
    # claim-ownership-on-a-guess failure this function's own docstring forbids.
    #
    # `tstyles uninstall` on the PSGallery side leaves exactly this state, so it
    # is reachable without ever deliberately installing twice.
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData   = $script:TStylesDataRoot
            $script:savedModule = $script:TStylesModuleRoot

            $script:caseRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:dataRoot = Join-Path $script:caseRoot 'data'
            $script:modRoot  = Join-Path $script:caseRoot 'mod'
            foreach ($d in @((Join-Path $script:dataRoot 'styles/eva'),
                             (Join-Path $script:modRoot  'styles/eva'))) {
                New-Item -ItemType Directory -Path $d -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), '{}')
            }
            $script:TStylesDataRoot   = $script:dataRoot
            $script:TStylesModuleRoot = $script:modRoot
            $script:evaDir = Join-Path $script:dataRoot 'styles/eva'
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
        }

        It 'the roots really are separate in this fixture' {
            Test-StylesRootsAreOne | Should -BeFalse -Because 'otherwise the test exercises the other branch'
        }

        It 'a shipped style the installer admits placing is bundled, not the user''s' {
            [System.IO.File]::WriteAllText((Join-Path $script:dataRoot '.installed-files'), "styles/eva`n")
            Get-StyleOrigin -Name 'eva' -StyleDir $script:evaDir |
                Should -Be 'bundled' -Because 'the manifest in that same directory says the installer wrote it'
        }

        It 'a TUNED copy stays the user''s even when the manifest claims the name' {
            # An Overwrite save writes tune.json under a bundled name. 'shadow'
            # already means "yours, shadowing bundled", and that must survive.
            [System.IO.File]::WriteAllText((Join-Path $script:dataRoot '.installed-files'), "styles/eva`n")
            [System.IO.File]::WriteAllText((Join-Path $script:evaDir 'tune.json'), '{"base":"eva"}')
            Get-StyleOrigin -Name 'eva' -StyleDir $script:evaDir |
                Should -Be 'shadow' -Because 'the user overwrote it; the manifest does not get to take it back'
        }

        It 'with no manifest the path still decides, so a plain PSGallery install is unchanged' {
            # Get-InstalledStyleClaim returns $null -- not an empty list -- when
            # it cannot say, which is what keeps the ordinary case on the old
            # path. An empty list here would reclassify nothing but would also
            # mean "the installer placed nothing", which is a different claim.
            Get-InstalledStyleClaim | Should -BeNullOrEmpty
            Get-StyleOrigin -Name 'eva' -StyleDir $script:evaDir |
                Should -Be 'shadow' -Because 'without a manifest the data root holds only what the user made'
        }

        It 'a style the manifest does not name is still the user''s' {
            [System.IO.File]::WriteAllText((Join-Path $script:dataRoot '.installed-files'), "styles/eva`n")
            $mine = Join-Path $script:dataRoot 'styles/mine'
            New-Item -ItemType Directory -Path $mine -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $mine 'scheme.json'), '{}')
            Get-StyleOrigin -Name 'mine' -StyleDir $mine | Should -Be 'yours'
        }
    }
}

# The trash sweep's clock. `tstyles delete` prints "Kept for 7 days at ..." and
# `tstyles delete` with no name repeats it, but the sweep asked
# $old.LastWriteTime how old a trashed style was. Move-Item renames within the
# data root and a rename does not touch a directory's LastWriteTime, so that
# value is when the style was last EDITED. A style tuned once and left alone for
# a month landed in the trash already a month past the cutoff and the next
# delete swept it -- the promised week spent before the user could act on it,
# and shortest for exactly the styles they were least likely to have a copy of.
Describe 'the trash sweep measures time since deletion, not since the style was edited' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData   = $script:TStylesDataRoot
            $script:savedModule = $script:TStylesModuleRoot
            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot   = $script:root
            $script:TStylesModuleRoot = $script:root
            script:New-Style $script:root 'eva'  | Out-Null
            script:New-Style $script:root 'mine' -Tuned | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:root '.installed-files'), "styles/eva`n")
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
        }

        Context 'Get-StyleTrashTimestamp' {
            It 'falls back for a stamp more than a day in the future' {
                # Releases 0.8.20-0.8.23 stamped in the current culture; th-TH writes 2569.
                $now = [datetime]::new(2026, 12, 10, 12, 0, 0)
                $fb  = [datetime]::new(2026, 11, 1)
                Get-StyleTrashTimestamp -Name 'mine-25691210-120000' -Fallback $fb -Now $now | Should -Be $fb
                Get-StyleTrashTimestamp -Name 'mine-20261212-120000' -Fallback $fb -Now $now | Should -Be $fb
            }

            It 'still reads a stamp less than a day ahead' {
                # Stamps are local time; a move east puts a fresh one hours ahead.
                $now = [datetime]::new(2026, 12, 10, 12, 0, 0)
                Get-StyleTrashTimestamp -Name 'mine-20261211-000000' -Fallback ([datetime]::new(2020, 1, 1)) -Now $now |
                    Should -Be ([datetime]::new(2026, 12, 11, 0, 0, 0))
            }

            It 'reads the deletion time out of the trash folder name' {
                Get-StyleTrashTimestamp -Name 'mine-20260401-131415' -Fallback (Get-Date).AddDays(-30) |
                    Should -Be ([datetime]::new(2026, 4, 1, 13, 14, 15))
            }

            It 'reads the stamp this tool appended, not digits inside the style name' {
                # A user may name a style 'solarized-2024'. The pattern is
                # anchored at the end, so the trailing stamp is the one read.
                Get-StyleTrashTimestamp -Name 'solarized-2024-20260401-131415' -Fallback (Get-Date) |
                    Should -Be ([datetime]::new(2026, 4, 1, 13, 14, 15))
            }

            It 'falls back for a name carrying no stamp' {
                # Trash written before this existed, or a folder some other hand
                # put there. Falling back is the previous behaviour; returning
                # something far-future would make it unsweepable forever.
                $fb = [datetime]::new(2020, 1, 2, 3, 4, 5)
                Get-StyleTrashTimestamp -Name 'no-stamp-here' -Fallback $fb | Should -Be $fb
            }

            It 'falls back when the stamp is the right shape but not a real date' {
                $fb = [datetime]::new(2020, 1, 2, 3, 4, 5)
                Get-StyleTrashTimestamp -Name 'x-20261345-996655' -Fallback $fb | Should -Be $fb
            }
        }

        Context 'the sweep itself' {
            It 'keeps a style deleted seconds ago that had not been edited in a month' {
                # The regression. Ages the style the way an untouched tuned
                # style really is, then deletes it and runs the sweep by
                # deleting a second one.
                $aged = Get-StyleDir -StyleName 'mine'
                (Get-Item -LiteralPath $aged).LastWriteTime = (Get-Date).AddDays(-30)

                $plan = Get-StyleDeletePlan -Name 'mine'
                $plan.Ok | Should -BeTrue
                Move-StyleDirectoryToTrash -Plan $plan
                Test-Path -LiteralPath $plan.TrashPath | Should -BeTrue

                script:New-Style $script:root 'second' -Tuned | Out-Null
                Move-StyleDirectoryToTrash -Plan (Get-StyleDeletePlan -Name 'second')

                Test-Path -LiteralPath $plan.TrashPath |
                    Should -BeTrue -Because 'it was deleted seconds ago, whatever its LastWriteTime says'
            }

            It 'sweeps trash whose stamp really is past the window' {
                # The other direction: this folder was created just now, so its
                # LastWriteTime is fresh and the old clock would have kept it.
                # The stamp is what makes it old.
                $trashRoot = Get-StyleTrashRoot
                $ancient = Join-Path $trashRoot 'ancient-20200101-000000'
                New-Item -ItemType Directory -Path $ancient -Force | Out-Null

                Move-StyleDirectoryToTrash -Plan (Get-StyleDeletePlan -Name 'mine')

                Test-Path -LiteralPath $ancient |
                    Should -BeFalse -Because 'its name says it was deleted in 2020'
            }

            It 'keeps trash inside the window' {
                $trashRoot = Get-StyleTrashRoot
                $stamp  = (Get-Date).AddDays(-2).ToString('yyyyMMdd-HHmmss', [cultureinfo]::InvariantCulture)
                $recent = Join-Path $trashRoot "recent-$stamp"
                New-Item -ItemType Directory -Path $recent -Force | Out-Null

                Move-StyleDirectoryToTrash -Plan (Get-StyleDeletePlan -Name 'mine')

                Test-Path -LiteralPath $recent | Should -BeTrue -Because '2 days is inside the 7-day window'
            }
        }
    }
}

# What the delete prompt discloses about the sweep.
#
# Show-StyleDeletePlan itemises everything that is about to happen and ended on
# "Nothing is erased: move the folder back to undo." Confirming it runs the
# sweep, which is a recursive Remove-Item over every trashed style past the
# window -- so pressing y on that promise permanently destroyed a style the user
# had deleted earlier and could still have recovered. Measured before the fix:
# 'precious-20200101-000000' present before, gone after, with the prompt saying
# nothing would be erased.
#
# Bounded trash is the point of the feature. Not saying so, on the one screen
# that exists to say so, was the defect.
Describe 'the delete prompt discloses what confirming it will erase' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData   = $script:TStylesDataRoot
            $script:savedModule = $script:TStylesModuleRoot
            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot   = $script:root
            $script:TStylesModuleRoot = $script:root
            script:New-Style $script:root 'eva'  | Out-Null
            script:New-Style $script:root 'mine' -Tuned | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:root '.installed-files'), "styles/eva`n")
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
        }

        function script:New-Trash([string]$Name) {
            $d = Join-Path (Get-StyleTrashRoot) $Name
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), '{}')
            $d
        }

        Context 'Get-StyleTrashSweepTarget' {
            It 'names a trashed style past the window' {
                script:New-Trash 'precious-20200101-000000' | Out-Null
                @(Get-StyleTrashSweepTarget).Name | Should -Be @('precious-20200101-000000')
            }

            It 'does not name one inside the window' {
                script:New-Trash ("recent-" + (Get-Date).AddDays(-2).ToString('yyyyMMdd-HHmmss', [cultureinfo]::InvariantCulture)) | Out-Null
                @(Get-StyleTrashSweepTarget).Count | Should -Be 0
            }

            It 'returns empty when nothing has ever been deleted' {
                Test-Path -LiteralPath (Get-StyleTrashRoot) | Should -BeFalse
                @(Get-StyleTrashSweepTarget).Count | Should -Be 0
            }

            It 'reads without erasing -- it runs before consent' {
                $d = script:New-Trash 'precious-20200101-000000'
                Get-StyleTrashSweepTarget | Out-Null
                [System.IO.Directory]::Exists($d) | Should -BeTrue
            }
        }

        Context 'the listing' {
            It 'names the trashed style that confirming will erase' {
                script:New-Trash 'precious-20200101-000000' | Out-Null
                $out = Show-StyleDeletePlan -Plan (Get-StyleDeletePlan -Name 'mine') 6>&1 | Out-String

                $out | Should -Match 'ERASE precious-20200101-000000' `
                    -Because 'it does not come back, so it belongs on the list'
            }

            It 'scopes the undo promise to the style being deleted' {
                script:New-Trash 'precious-20200101-000000' | Out-Null
                $out = Show-StyleDeletePlan -Plan (Get-StyleDeletePlan -Name 'mine') 6>&1 | Out-String

                $out | Should -Match "Nothing of 'mine' is erased"
                $out | Should -Not -Match '  - Nothing is erased' `
                    -Because 'unqualified, it contradicts the ERASE line directly above it'
            }

            It 'says nothing about erasing when the trash holds nothing expired' {
                script:New-Trash ("recent-" + (Get-Date).AddDays(-1).ToString('yyyyMMdd-HHmmss', [cultureinfo]::InvariantCulture)) | Out-Null
                $out = Show-StyleDeletePlan -Plan (Get-StyleDeletePlan -Name 'mine') 6>&1 | Out-String
                # '- ERASE ', not 'ERASE': -Match is case-INSENSITIVE, so the
                # bare word also matched "is erased" in the undo line below and
                # failed on output that was correct.
                $out | Should -Not -Match '- ERASE '
            }

            It 'planning still writes nothing, including the trash' {
                $d = script:New-Trash 'precious-20200101-000000'
                Get-StyleDeletePlan -Name 'mine' | Out-Null
                [System.IO.Directory]::Exists($d) | Should -BeTrue
            }
        }

        Context 'a delete that did not happen erases nothing' {
            # The sweep is the one irreversible thing `tstyles delete` does, and
            # it ran FIRST -- before the containment re-proof and before the
            # move. So every ordinary way the move can fail (the folder open in
            # an editor on Windows, a permissions failure, the style removed by
            # hand or by a second terminal between the plan and the keystroke)
            # destroyed the expired trash anyway, printed one red line about the
            # style that was NOT deleted, and said nothing about what it had
            # erased. A failed command reads as a command that did nothing.
            It 'keeps the trash the prompt named when the move fails' {
                $doomed = script:New-Trash 'precious-20200101-000000'
                $plan   = Get-StyleDeletePlan -Name 'mine'
                @($plan.SweepTargets.Name) | Should -Be @('precious-20200101-000000') `
                    -Because 'otherwise the sweep has nothing to erase and this measures nothing'

                # The style removed between the plan and the 'y' -- a second
                # terminal, or a hand `rm`. Move-Item -ErrorAction Stop throws.
                Remove-Item -LiteralPath $plan.Dir -Recurse -Force

                { Move-StyleDirectoryToTrash -Plan $plan } | Should -Throw

                [System.IO.Directory]::Exists($doomed) | Should -BeTrue `
                    -Because 'the delete did not happen, so nothing it was bundled with may happen either'
            }

            It 'tells the user the trash is intact when the delete fails' {
                # The other half: the ERASE lines were on the consent screen, so
                # after a failure the user is entitled to know they did not run.
                $doomed = script:New-Trash 'precious-20200101-000000'
                Mock Move-Item { throw 'Access to the path is denied.' }

                $out = Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-String

                $out | Should -Match "Could not delete 'mine'"
                $out | Should -Match 'Nothing was erased'
                [System.IO.Directory]::Exists($doomed) | Should -BeTrue
                Get-StyleDir -StyleName 'mine' | Should -Not -BeNullOrEmpty
            }
        }

        Context 'the listing and the sweep cannot drift apart' {
            It 'erases exactly what the prompt named, and nothing else' {
                $doomed  = script:New-Trash 'precious-20200101-000000'
                $spared  = script:New-Trash ("recent-" + (Get-Date).AddDays(-2).ToString('yyyyMMdd-HHmmss', [cultureinfo]::InvariantCulture))

                $plan  = Get-StyleDeletePlan -Name 'mine'
                $named = @($plan.SweepTargets.Name)
                $named | Should -Be @('precious-20200101-000000')

                Move-StyleDirectoryToTrash -Plan $plan

                [System.IO.Directory]::Exists($doomed) | Should -BeFalse -Because 'the prompt named it'
                [System.IO.Directory]::Exists($spared) | Should -BeTrue  -Because 'the prompt did not'
            }
            It 'erases nothing that appeared after the prompt was drawn' {
                # Confirm-Action blocks for as long as the user takes to read
                # the listing. Recomputing the sweep after it re-reads the
                # clock, so a folder at six days and twenty-three hours when
                # the prompt was drawn crosses the window while they decide and
                # is erased having never been named -- this defect one step
                # later. Measured against the first fix: prompt named [], and
                # 'precious' was present before the move and gone after it.
                #
                # A folder that simply was not in the plan is the same thing and
                # needs no clock to construct.
                $plan = Get-StyleDeletePlan -Name 'mine'
                @($plan.SweepTargets).Count | Should -Be 0 -Because 'the trash was empty when the prompt was drawn'

                $late = script:New-Trash 'precious-20200101-000000'

                Move-StyleDirectoryToTrash -Plan $plan

                [System.IO.Directory]::Exists($late) | Should -BeTrue `
                    -Because 'the consent the user gave named it nowhere'
            }
        }
    }
}

# The stamp the delete writes and the stamp the sweep reads must be the same
# calendar.
#
# Get-StyleDeletePlan wrote the trash folder name with `Get-Date -Format`, which
# formats through CurrentCulture and therefore through that culture's DEFAULT
# CALENDAR, while Get-StyleTrashTimestamp reads it back pinned to
# InvariantCulture -- proleptic Gregorian. Only the reader had been pinned.
#
# Under ar-SA (UmAlQura) today stamps as 14480326 and under fa-IR (Persian) as
# 14050617; both parse cleanly as Gregorian years around 580 in the past, so the
# folder was expired the instant it was created. Measured end to end: `tstyles
# delete mine` printed "Kept for 7 days at .../.deleted/mine-14480326-033215",
# and the very next `tstyles delete other` listed it in RED as "deleted over 7
# days ago" and destroyed it. th-TH (ThaiBuddhist) fails the other way, stamping
# 2569 and making the trash unsweepable until 2576.
#
# The name still matched the reader's `-(\d{8})-(\d{6})$` pattern, so the
# "no stamp -- fall back to LastWriteTime" escape hatch never engaged.
#
# The calendar is FORCED rather than taken from the culture's platform default:
# whether ar-SA resolves to UmAlQura depends on ICU vs NLS, and a test that is
# only decisive on some hosts is the kind this suite has been bitten by. This
# way the assertion means the same thing on all four CI legs.
Describe 'the trash stamp is written in the calendar the sweep reads' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData   = $script:TStylesDataRoot
            $script:savedModule = $script:TStylesModuleRoot
            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot   = $script:root
            $script:TStylesModuleRoot = $script:root
            script:New-Style $script:root 'mine' -Tuned | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:root '.installed-files'), "styles/eva`n")

            $script:savedCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
            $ci = [cultureinfo]([cultureinfo]::GetCultureInfo('ar-SA').Clone())
            $ci.DateTimeFormat.Calendar = [System.Globalization.UmAlQuraCalendar]::new()
            [System.Threading.Thread]::CurrentThread.CurrentCulture = $ci
        }
        AfterEach {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = $script:savedCulture
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
        }

        It 'the forced calendar really is non-Gregorian' {
            # Guards the guard: if this ever stops being true the two assertions
            # below would pass while measuring nothing.
            (Get-Date -Format 'yyyy') | Should -Not -Be (Get-Date).Year.ToString() `
                -Because 'the whole point is a culture whose year differs from the Gregorian one'
        }

        It 'reads a stamp it just wrote back as roughly now' {
            $plan = Get-StyleDeletePlan -Name 'mine'
            $name = Split-Path $plan.TrashPath -Leaf

            $read = Get-StyleTrashTimestamp -Name $name -Fallback ([datetime]'1900-01-01')
            [math]::Abs(((Get-Date) - $read).TotalMinutes) | Should -BeLessThan 5 `
                -Because 'the folder was named seconds ago, in whatever calendar'
        }

        It 'does not list a style deleted seconds ago as past the seven-day window' {
            $plan = Get-StyleDeletePlan -Name 'mine'
            Move-StyleDirectoryToTrash -Plan $plan

            @(Get-StyleTrashSweepTarget).Name | Should -Not -Contain (Split-Path $plan.TrashPath -Leaf) `
                -Because '"Kept for 7 days" was printed about it one statement ago'
        }
    }
}

# The consent screen itemises "RESET the terminal to its unstyled default,
# because '<name>' is active", and then did not reset.
#
# Invoke-TerminalStyleDelete moves the style into .deleted/ and only afterwards
# calls Reset-StyleDirect, whose ownership marker is "does Get-AvailableStyles
# know the profile's colorScheme". .deleted is a SIBLING of styles/, so the one
# style that marker is guaranteed to be true of is the one the move just hid:
# the reset refused, the profile kept colorScheme, opacity, useAcrylic, font and
# any background, and the output contradicted itself four lines apart --
# "Deleted mine." in green, then "Its colorScheme is 'mine', which is not a
# style this tool wrote."
#
# Windows Terminal only: every other terminal returns into Reset-StyleNonWT
# before the marker is consulted, so the OSC reset always fired there.
Describe 'deleting the active style performs the reset the prompt itemised' {
    InModuleScope TerminalStyles {
        # The set-up every "delete the active style, then reset" Describe shares.
        # -ThemeScheme writes a theme.json with that colorScheme into `mine`;
        # -ProfileScheme is what profile PS carries (none when empty);
        # -Defaults is the profiles.defaults block (none when $null);
        # -Schemes is the schemes array of settings.json.
        function script:Initialize-ActiveStyleFixture {
            param([string]$ThemeScheme, [string]$ProfileScheme = 'mine', $Defaults = $null, [string[]]$Schemes = @('mine'))
            $script:savedData    = $script:TStylesDataRoot
            $script:savedModule  = $script:TStylesModuleRoot
            $script:savedCurrent = $script:TStylesCurrent

            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot   = $script:root
            $script:TStylesModuleRoot = $script:root
            $script:TStylesCurrent    = Join-Path $script:root 'current-style.ps1'

            script:New-Style $script:root 'eva' | Out-Null
            $script:mineDir = script:New-Style $script:root 'mine' -Tuned
            if ($ThemeScheme) {
                [System.IO.File]::WriteAllText((Join-Path $script:mineDir 'theme.json'), '{"colorScheme":"' + $ThemeScheme + '"}')
            }
            # With no record, WasActive compares current-style.ps1 with each
            # style's profile.ps1, so the style needs one and it has to match.
            [System.IO.File]::WriteAllText((Join-Path $script:mineDir 'profile.ps1'), '# mine prompt')
            [System.IO.File]::WriteAllText($script:TStylesCurrent, '# mine prompt')
            [System.IO.File]::WriteAllText((Join-Path $script:root '.installed-files'), "styles/eva`n")

            $script:fakeSettings = Join-Path $script:root 'settings.json'
            $ps = [ordered]@{ name = 'PS'; guid = '{x}'; opacity = 80; useAcrylic = $true }
            if ($ProfileScheme) { $ps.colorScheme = $ProfileScheme }
            $profilesBlock = [ordered]@{}
            if ($null -ne $Defaults) { $profilesBlock.defaults = $Defaults }
            $profilesBlock.list = @([pscustomobject]$ps)
            $obj = [pscustomobject]@{
                schemes  = @($Schemes | ForEach-Object { [pscustomobject]@{ name = $_ } })
                profiles = [pscustomobject]$profilesBlock
            }
            [System.IO.File]::WriteAllText($script:fakeSettings,
                ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
        }
        # A record as an older release writes it: no schemeByFolder.
        function script:Set-OlderRecord([string]$Name, [string]$Terminal = 'WindowsTerminal') {
            [System.IO.File]::WriteAllText((Get-CurrentStyleRecordPath),
                ('{"name":"' + $Name + '","terminal":"' + $Terminal + '","appliedAt":"2026-01-01T00:00:00.0000000+00:00"}'),
                [System.Text.UTF8Encoding]::new($false))
        }
        function script:Restore-ActiveStyleFixture {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
            $script:TStylesCurrent    = $script:savedCurrent
        }

        BeforeEach {
            script:Initialize-ActiveStyleFixture

            Mock Get-TerminalKind             { 'WindowsTerminal' }
            Mock Find-WTSettingsPath          { $script:fakeSettings }
            Mock Get-CurrentWTProfileName     { 'PS' }
            Mock Show-UpdateNoticeIfAvailable {}
        }
        AfterEach { script:Restore-ActiveStyleFixture }

        It 'strips the profile the style it just deleted was applied to' {
            $plan = Get-StyleDeletePlan -Name 'mine'
            $plan.WasActive | Should -BeTrue -Because 'otherwise the RESET bullet is never printed and this measures nothing'
            $plan.RevealDir | Should -BeNullOrEmpty -Because 'the name GOES; the shadow branch re-applies instead'

            Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null

            $after = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
            $p = $after.profiles.list | Where-Object name -eq 'PS'
            $p.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            $p.PSObject.Properties.Match('opacity').Count     | Should -Be 0
            $p.PSObject.Properties.Match('useAcrylic').Count  | Should -Be 0
            @($after.schemes | Where-Object name -eq 'mine').Count | Should -Be 0 `
                -Because 'the scheme is an orphan once the style is gone'
            Test-Path -LiteralPath $script:TStylesCurrent | Should -BeFalse `
                -Because 'the deleted style would otherwise keep loading its prompt in every new shell'
        }

        It 'does not call the style it just deleted one this tool never wrote' {
            $out = Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-String -Width 500

            $out | Should -Match 'Deleted mine\.'
            $out.Contains('names no style tstyles lists') | Should -BeFalse
            $out | Should -Not -Match 'nothing was changed'
        }

        It 'takes the deleted style''s prompt though another PowerShell profile wears a style' {
            $obj = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
            $other = [pscustomobject]@{ name = 'Other'; guid = '{o}'; commandline = 'pwsh.exe'; colorScheme = 'eva' }
            $obj.profiles.list = @($obj.profiles.list) + $other
            [System.IO.File]::WriteAllText($script:fakeSettings,
                ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
            (Get-StyleDeletePlan -Name 'mine').WasActive | Should -BeTrue -Because 'otherwise no reset runs and this measures nothing'

            $out = Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-String -Width 500

            Test-Path -LiteralPath $script:TStylesCurrent | Should -BeFalse
            $after = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
            ($after.profiles.list | Where-Object name -eq 'Other').colorScheme | Should -Be 'eva'
            $out | Should -Not -Match 'prompt stays'
        }
    }
}

# Windows Terminal resolves every profile against profiles.defaults, so after
# `tstyles eva -Target defaults` the profile shows a style its own entry never
# mentions. The reset the consent screen promises has to go where the style is.
Describe 'deleting the active style that lives on profiles.defaults resets profiles.defaults' {
    InModuleScope TerminalStyles {
        BeforeEach {
            script:Initialize-ActiveStyleFixture -ProfileScheme '' -Defaults ([pscustomobject]@{ colorScheme = 'mine'; opacity = 80 })

            Mock Get-TerminalKind             { 'WindowsTerminal' }
            Mock Find-WTSettingsPath          { $script:fakeSettings }
            Mock Get-CurrentWTProfileName     { 'PS' }
            Mock Show-UpdateNoticeIfAvailable {}
        }
        AfterEach { script:Restore-ActiveStyleFixture }

        It 'plans the reset for profiles.defaults' {
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.WasActive   | Should -BeTrue -Because 'otherwise no reset is planned and this measures nothing'
            $plan.ResetTarget | Should -Be 'defaults'
        }
        It 'says so on the consent screen' {
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.WasActive | Should -BeTrue
            (Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500) | Should -Match 'RESET profiles\.defaults'
        }
        It 'strips profiles.defaults when the delete runs' {
            Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null
            $after = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
            $after.profiles.PSObject.Properties.Match('defaults').Count | Should -Be 1 -Because 'the block is stripped, not removed, and a missing one passes the checks below'
            $after.profiles.defaults.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            $after.profiles.defaults.PSObject.Properties.Match('opacity').Count     | Should -Be 0
            $after.PSObject.Properties.Match('schemes').Count | Should -Be 1
            @($after.schemes | Where-Object name -eq 'mine').Count | Should -Be 0
        }
        It 'does not name profiles.defaults off Windows Terminal' {
            Mock Get-TerminalKind { 'AppleTerminal' }
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'defaults'
            $plan.WasActive | Should -BeTrue -Because 'otherwise the WasActive branch is never read'
            $plan.PSObject.Properties.Match('StyleHolder').Count | Should -Be 1
            $plan.StyleHolder | Should -BeNullOrEmpty -Because 'there is no Windows Terminal profile to hold it'
            (Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500) | Should -Not -Match 'profiles\.defaults'
        }
        It 'does not say RESET profiles.defaults when the style sits on one profile' {
            $obj = [pscustomobject]@{
                schemes  = @([pscustomobject]@{ name = 'mine' })
                profiles = [pscustomobject]@{ list = @([pscustomobject]@{ name = 'PS'; guid = '{x}'; colorScheme = 'mine' }) }
            }
            [System.IO.File]::WriteAllText($script:fakeSettings,
                ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'defaults'
            $plan.WasActive | Should -BeTrue -Because 'otherwise the WasActive branch is never read'
            $plan.StyleHolder | Should -Be 'neither'
            $shown = Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500
            $shown | Should -Not -MatchExactly 'RESET'
            $shown | Should -Match "No profile is reset: profiles\.defaults does not wear 'mine'"
        }
    }
}

# The RESET line is the consent the delete asks for, so it says what the reset
# it runs will keep of a background and what it clears with the profile. The
# plan reads both from the helper the reset itself asks
# (Get-WTResetBackgroundAction), on the parse it already made.
Describe 'the delete listing says what the reset keeps of a background, and what it clears' {
    InModuleScope TerminalStyles {
        BeforeEach {
            script:Initialize-ActiveStyleFixture

            Mock Get-TerminalKind             { 'WindowsTerminal' }
            Mock Find-WTSettingsPath          { $script:fakeSettings }
            Mock Get-CurrentWTProfileName     { 'PS' }
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Confirm-Action               { $false }

            # Shaped for the engine running the test, as at
            # Reset-StyleDirect.Tests.ps1:417-419.
            $script:theirs = if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
                                 'C:\Users\me\Pictures\wallpaper.png'
                             } else { '/Users/me/Pictures/wallpaper.png' }
            # The fixture's root is both the module root and the data root.
            $script:ours = Join-Path $script:root 'styles/eva/background.gif'

            # -Image '' is given too: an own empty backgroundImage.
            function script:Set-PSBackground([string]$Image, [string]$DefaultsImage) {
                $s = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)))
                if ($PSBoundParameters.ContainsKey('Image')) {
                    $ps = @($s.profiles.list | Where-Object { [string]$_.name -ceq 'PS' })[0]
                    $ps | Add-Member -NotePropertyName backgroundImage -NotePropertyValue $Image -Force
                    $ps | Add-Member -NotePropertyName backgroundImageOpacity -NotePropertyValue 0.3 -Force
                    $ps | Add-Member -NotePropertyName backgroundImageStretchMode -NotePropertyValue 'fill' -Force
                }
                if ($DefaultsImage) {
                    $s.profiles | Add-Member -NotePropertyName defaults -Force -NotePropertyValue (
                        [pscustomobject]@{ backgroundImage = $DefaultsImage; backgroundImageOpacity = 0.35 })
                }
                [System.IO.File]::WriteAllText($script:fakeSettings, ($s | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
            }
        }
        AfterEach { script:Restore-ActiveStyleFixture }

        It 'plans to keep an image tstyles did not install, and its RESET line says it stays' {
            script:Set-PSBackground -Image $script:theirs -DefaultsImage $script:ours
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.WasActive | Should -BeTrue -Because 'otherwise no RESET line is printed and this measures nothing'
            $plan.StyleHolder | Should -BeExactly 'entry'
            $plan.ResetKeepsBackground | Should -BeExactly $script:theirs
            $plan.ResetClearsDefaultsImage | Should -BeFalse
            $lines = @(Show-StyleDeletePlan -Plan $plan 6>&1 | ForEach-Object { "$_" })
            @($lines | Where-Object { $_ -ceq "  - RESET the terminal to take the style off it, because 'mine' is active; its background image stays: tstyles did not install it" }).Count | Should -Be 1
            @($lines | Where-Object { $_ -ceq "  - RESET the terminal to its unstyled default, because 'mine' is active" }).Count | Should -Be 0
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly -Because 'the plan parses settings.json once, in Get-StyleDeleteHolder'
        }
        It 'plans to clear the image tstyles put on profiles.defaults off a profile left with none, and says so' {
            script:Set-PSBackground -DefaultsImage $script:ours
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.StyleHolder | Should -BeExactly 'entry'
            $plan.ResetClearsDefaultsImage | Should -BeTrue
            $plan.ResetKeepsBackground | Should -BeNullOrEmpty
            @(Show-StyleDeletePlan -Plan $plan 6>&1 | ForEach-Object { "$_" } | Where-Object { $_ -ceq "  - RESET the terminal to its unstyled default, because 'mine' is active; the background image tstyles put on profiles.defaults is cleared too, and every profile inheriting it loses it" }).Count | Should -Be 1
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
        }
        It 'then keeps that image when the delete runs, as its listing said' {
            script:Set-PSBackground -Image $script:theirs
            Mock Confirm-Action { $true }
            Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' 6>&1 | Out-Null
            $ps = @((ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)))).profiles.list)[0]
            $ps.backgroundImage | Should -BeExactly $script:theirs
            $ps.backgroundImageOpacity | Should -Be 0.3
            $ps.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            $ps.PSObject.Properties.Match('opacity').Count | Should -Be 0
            Should -Invoke Confirm-Action -Times 1 -Exactly
            Should -Invoke Find-WTSettingsPath -Times 2 -Exactly
        }
        It 'plans to keep an image the user set on profiles.defaults, and its RESET profiles.defaults line says it stays' {
            $obj = [pscustomobject]@{
                schemes  = @([pscustomobject]@{ name = 'mine' })
                profiles = [pscustomobject]@{
                    defaults = [pscustomobject]@{ colorScheme = 'mine'; backgroundImage = $script:theirs; backgroundImageOpacity = 0.3 }
                    list     = @([pscustomobject]@{ name = 'PS'; guid = '{x}' })
                }
            }
            [System.IO.File]::WriteAllText($script:fakeSettings, ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.WasActive | Should -BeTrue -Because 'otherwise no RESET line is printed and this measures nothing'
            $plan.StyleHolder | Should -BeExactly 'defaults'
            $plan.ResetKeepsBackground | Should -BeExactly $script:theirs
            $plan.ResetClearsDefaultsImage | Should -BeFalse
            $lines = @(Show-StyleDeletePlan -Plan $plan 6>&1 | ForEach-Object { "$_" })
            @($lines | Where-Object { $_ -ceq "  - RESET profiles.defaults to take the style off it, because 'mine' is active there -- every profile inheriting it loses the style; its background image stays: tstyles did not install it" }).Count | Should -Be 1
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            Should -Invoke Confirm-Action -Times 0 -Exactly -Because 'a delete plan only lists; it never asks'
        }
        It 'plans to keep an empty backgroundImage of the profile''s own, and its RESET line says it stays' {
            script:Set-PSBackground -Image '' -DefaultsImage $script:ours
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.WasActive | Should -BeTrue -Because 'otherwise no RESET line is printed and this measures nothing'
            $plan.StyleHolder | Should -BeExactly 'entry'
            $plan.ResetKeepsEmptyBackground | Should -Be $true
            $plan.ResetKeepsBackground | Should -Be $null
            $plan.ResetClearsDefaultsImage | Should -Be $false
            $lines = @(Show-StyleDeletePlan -Plan $plan 6>&1 | ForEach-Object { "$_" })
            @($lines | Where-Object { $_ -ceq "  - RESET the terminal to take the style off it, because 'mine' is active; its empty backgroundImage stays: it is not an image tstyles installed" }).Count | Should -Be 1
            @($lines | Where-Object { $_.StartsWith('  - RESET', [StringComparison]::Ordinal) }).Count | Should -Be 1
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            Should -Invoke Confirm-Action -Times 0 -Exactly -Because 'a delete plan only lists; it never asks'
        }
        It 'plans to keep an empty backgroundImage on profiles.defaults, and its RESET profiles.defaults line says it stays' {
            $obj = [pscustomobject]@{
                schemes  = @([pscustomobject]@{ name = 'mine' })
                profiles = [pscustomobject]@{
                    defaults = [pscustomobject]@{ colorScheme = 'mine'; backgroundImage = ''; backgroundImageOpacity = 0.3 }
                    list     = @([pscustomobject]@{ name = 'PS'; guid = '{x}' })
                }
            }
            [System.IO.File]::WriteAllText($script:fakeSettings, ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.WasActive | Should -BeTrue -Because 'otherwise no RESET line is printed and this measures nothing'
            $plan.StyleHolder | Should -BeExactly 'defaults'
            $plan.ResetKeepsEmptyBackground | Should -Be $true
            $plan.ResetKeepsBackground | Should -Be $null
            $plan.ResetClearsDefaultsImage | Should -Be $false
            $lines = @(Show-StyleDeletePlan -Plan $plan 6>&1 | ForEach-Object { "$_" })
            @($lines | Where-Object { $_ -ceq "  - RESET profiles.defaults to take the style off it, because 'mine' is active there -- every profile inheriting it loses the style; its empty backgroundImage stays: it is not an image tstyles installed" }).Count | Should -Be 1
            @($lines | Where-Object { $_.StartsWith('  - RESET', [StringComparison]::Ordinal) }).Count | Should -Be 1
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            Should -Invoke Confirm-Action -Times 0 -Exactly -Because 'a delete plan only lists; it never asks'
        }
    }
}

Describe 'delete asks which profile holds the style by the exact scheme name' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData = $script:TStylesDataRoot; $script:savedModule = $script:TStylesModuleRoot; $script:savedCurrent = $script:TStylesCurrent
            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n')); New-Item -ItemType Directory -Path $script:root -Force | Out-Null
            $script:TStylesDataRoot = $script:root; $script:TStylesModuleRoot = $script:root
            $script:TStylesCurrent = Join-Path $script:root 'current-style.ps1'
            $script:fakeSettings = Join-Path $script:root 'settings.json'
            [System.IO.File]::WriteAllText($script:fakeSettings, '{"profiles":{"list":[{"name":"PowerShell","guid":"{p}","colorScheme":"Mine"}]},"schemes":[{"name":"Mine"}]}')
            Mock Find-WTSettingsPath { $script:fakeSettings }
        }
        AfterEach { script:Restore-ActiveStyleFixture }
        It '-StyleName <StyleName> over a profile on Mine is <Want><Note>' -ForEach @(
            @{ StyleName = 'mine'; Folder = '';     Want = 'neither'; Note = '' }
            @{ StyleName = 'Mine'; Folder = '';     Want = 'entry';   Note = ' (control)' }
            @{ StyleName = 'mine'; Folder = 'Mine'; Want = 'neither'; Note = ' though a folder Mine makes the scheme ours (:410)' }
        ) {
            if ($Folder) { script:New-Style $script:root $Folder | Out-Null }
            (Get-StyleDeleteHolder -StyleName $StyleName -ThemeScheme 'mine' -Target 'PowerShell').Holder | Should -BeExactly $Want
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
        }
    }
}

# The plan asks the REAL finder, which reports through Write-Error: a mock that
# returns $null silently cannot show that the plan stays quiet.
Describe 'planning a delete says nothing when settings.json cannot be found' {
    InModuleScope TerminalStyles {
        BeforeEach {
            script:Initialize-ActiveStyleFixture -ProfileScheme '' -Defaults ([pscustomobject]@{ colorScheme = 'mine'; opacity = 80 })
            Mock Get-TerminalKind             { 'WindowsTerminal' }
            Mock Get-CurrentWTProfileName     { 'PS' }
            Mock Show-UpdateNoticeIfAvailable {}
        }
        AfterEach { script:Restore-ActiveStyleFixture }

        It 'plans the profile itself' {
            $savedOverride = $env:TSTYLES_WT_SETTINGS
            $savedPref     = $ErrorActionPreference
            try {
                $env:TSTYLES_WT_SETTINGS = Join-Path $TestDrive 'no-such-settings.json'
                # The runner sets Stop, under which the function's catch would hide a message.
                $ErrorActionPreference = 'Continue'
                $all = @(Get-StyleDeletePlan -Name 'mine' -Target 'PS' *>&1)
            } finally {
                $ErrorActionPreference = $savedPref
                if ($null -eq $savedOverride) { Remove-Item Env:\TSTYLES_WT_SETTINGS -ErrorAction SilentlyContinue }
                else { $env:TSTYLES_WT_SETTINGS = $savedOverride }
            }
            $all.Count | Should -Be 1 -Because 'only the plan comes back; a finder message would be a second object'
            $all[0].WasActive   | Should -BeTrue
            $all[0].StyleHolder | Should -Be 'unknown'
            $all[0].ResetTarget | Should -Be 'PS'
        }
    }
}

# What the reset leaves on profiles.defaults is judged by what outlives this
# command, not by what the delete carried across.
Describe 'a delete that leaves a style on profiles.defaults points only at a command that will work' {
    InModuleScope TerminalStyles {
        BeforeEach {
            Mock Get-TerminalKind             { 'WindowsTerminal' }
            Mock Find-WTSettingsPath          { $script:fakeSettings }
            Mock Get-CurrentWTProfileName     { 'PS' }
            Mock Show-UpdateNoticeIfAvailable {}
        }
        AfterEach { script:Restore-ActiveStyleFixture }

        It 'says to edit settings.json when only the delete vouched for the name' {
            script:Initialize-ActiveStyleFixture -ThemeScheme 'Mine Scheme' -ProfileScheme 'Mine Scheme' `
                -Defaults ([pscustomobject]@{ colorScheme = 'Mine Scheme' }) -Schemes @('Mine Scheme')
            script:Set-OlderRecord 'mine'
            (Get-StyleDeletePlan -Name 'mine' -Target 'PS').WasActive | Should -BeTrue -Because 'otherwise no reset runs'
            $out = Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-String -Width 500
            $after = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
            $p = $after.profiles.list | Where-Object name -eq 'PS'
            $p | Should -Not -BeNullOrEmpty
            $p.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            $after.profiles.defaults.colorScheme | Should -Be 'Mine Scheme'
            $out.Contains('No style tstyles lists has that name, spelled exactly, case included, so remove colorScheme, and anything else the style set, from profiles.defaults in settings.json by hand.') | Should -BeTrue -Because $out
            $out | Should -Not -Match 'tstyles reset -Target defaults'
        }
        It 'gives the command when the record outlives the delete and vouches for the name' {
            script:Initialize-ActiveStyleFixture -ProfileScheme 'mine' -Defaults ([pscustomobject]@{ colorScheme = 'mine' })
            script:Set-OlderRecord 'mine'
            (Get-StyleDeletePlan -Name 'mine' -Target 'PS').WasActive | Should -BeTrue -Because 'otherwise no reset runs'
            $out = Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-String -Width 500
            $out | Should -Match 'tstyles reset -Target defaults'

            Reset-StyleDirect -Target 'defaults' 6>&1 | Out-Null
            $after = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
            $after.profiles.PSObject.Properties.Match('defaults').Count | Should -Be 1
            $after.profiles.defaults.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
        }
    }
}

# A copy of eva with only its colours changed writes eva's colorScheme and
# records 'mine'; this release's record is what says the apply was ours, so the
# plan's gated SchemeName is empty. Where the style SITS is still answered by
# the theme.json the deleted style sets; whether it is OURS is not widened by it.
Describe 'a copied style on profiles.defaults is found by the colorScheme its theme.json sets' {
    InModuleScope TerminalStyles {
        BeforeEach {
            Mock Get-TerminalKind             { 'WindowsTerminal' }
            Mock Find-WTSettingsPath          { $script:fakeSettings }
            Mock Get-CurrentWTProfileName     { 'PS' }
            Mock Show-UpdateNoticeIfAvailable {}
        }
        AfterEach { script:Restore-ActiveStyleFixture }

        It 'resets profiles.defaults, says so, and strips it' {
            script:Initialize-ActiveStyleFixture -ThemeScheme 'eva' -ProfileScheme '' `
                -Defaults ([pscustomobject]@{ colorScheme = 'eva'; opacity = 80 }) -Schemes @('eva')
            Set-CurrentStyleRecord -StyleName 'mine' -Kind 'WindowsTerminal'
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.WasActive   | Should -BeTrue -Because 'otherwise no reset is planned and this measures nothing'
            $plan.SchemeName  | Should -BeNullOrEmpty -Because 'this release''s record gates the theme.json proof off'
            $plan.StyleHolder | Should -Be 'defaults'
            $plan.ResetTarget | Should -Be 'defaults'
            (Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500) | Should -Match 'RESET profiles\.defaults'

            $out = Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-String -Width 500
            $after = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
            $after.profiles.PSObject.Properties.Match('defaults').Count | Should -Be 1
            $after.profiles.defaults.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            $after.profiles.defaults.PSObject.Properties.Match('opacity').Count     | Should -Be 0
            $out | Should -Not -Match 'takes its style from profiles\.defaults'
        }
        It 'leaves a hand-set colorScheme on profiles.defaults alone though theme.json names it' {
            script:Initialize-ActiveStyleFixture -ThemeScheme 'Campbell' -ProfileScheme '' `
                -Defaults ([pscustomobject]@{ colorScheme = 'Campbell'; opacity = 80 }) -Schemes @('Campbell')
            Set-CurrentStyleRecord -StyleName 'mine' -Kind 'WindowsTerminal'
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.WasActive | Should -BeTrue -Because 'otherwise no reset is planned and this measures nothing'
            $plan.StyleHolder | Should -Be 'neither'
            $plan.ResetTarget | Should -Be 'PS'

            Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null
            $after = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
            $after.profiles.defaults.colorScheme | Should -Be 'Campbell'
            $after.profiles.defaults.opacity     | Should -Be 80
        }
    }
}

# Deleting your own eva that shadows the bundled one re-applies the bundled one;
# with eva on profiles.defaults, that re-apply goes there.
Describe 'deleting a shadowing style that lives on profiles.defaults re-applies it to profiles.defaults' {
    InModuleScope TerminalStyles {
        BeforeEach {
            script:Initialize-ActiveStyleFixture -ProfileScheme '' `
                -Defaults ([pscustomobject]@{ colorScheme = 'eva'; opacity = 80 }) -Schemes @('eva')
            # Split roots: a bundled eva in the module root, the user's own in the data root.
            $script:TStylesModuleRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            script:New-Style $script:TStylesModuleRoot 'eva' | Out-Null
            $evaDir = Join-Path (Join-Path $script:root 'styles') 'eva'
            [System.IO.File]::WriteAllText((Join-Path $evaDir 'tune.json'), '{"base":"eva"}')
            [System.IO.File]::WriteAllText((Join-Path $evaDir 'profile.ps1'), '# eva prompt')
            [System.IO.File]::WriteAllText($script:TStylesCurrent, '# eva prompt')
            [System.IO.File]::WriteAllText((Join-Path $script:mineDir 'profile.ps1'), '# mine prompt')

            Mock Get-TerminalKind             { 'WindowsTerminal' }
            Mock Find-WTSettingsPath          { $script:fakeSettings }
            Mock Get-CurrentWTProfileName     { 'PS' }
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Apply-StyleDirect            {}
            Mock Reset-StyleDirect            {}
        }
        AfterEach { script:Restore-ActiveStyleFixture }

        It 'names the re-apply to profiles.defaults and sends Apply-StyleDirect there' {
            $plan = Get-StyleDeletePlan -Name 'eva' -Target 'PS'
            $plan.Ok        | Should -BeTrue -Because 'otherwise nothing below is reached'
            $plan.RevealDir | Should -Not -BeNullOrEmpty -Because 'the name stays: this is the shadow branch'
            $plan.WasActive | Should -BeTrue
            $plan.ResetTarget | Should -Be 'defaults'
            (Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500) | Should -Match "RE-APPLY the bundled 'eva' to profiles\.defaults"

            Invoke-TerminalStyleDelete -Name 'eva' -Target 'PS' -Yes 6>&1 | Out-Null
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $StyleName -eq 'eva' -and $Target -eq 'defaults' }
            Should -Invoke Reset-StyleDirect -Times 0 -Exactly
        }
        It 're-applies to the target, and leaves the prompt to the apply, when no profile wears it' {
            [System.IO.File]::WriteAllText($script:fakeSettings,
                '{"profiles":{"list":[{"name":"PS","guid":"{x}"}]}}', [System.Text.UTF8Encoding]::new($false))
            $plan = Get-StyleDeletePlan -Name 'eva' -Target 'PS'
            $plan.WasActive   | Should -BeTrue
            $plan.StyleHolder | Should -Be 'neither'
            $out = Invoke-TerminalStyleDelete -Name 'eva' -Target 'PS' -Yes 6>&1 | Out-String -Width 500
            $out | Should -Match "RE-APPLY the bundled 'eva' now"
            $out | Should -Not -Match 'No profile is reset'
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $StyleName -eq 'eva' -and $Target -eq 'PS' }
            Test-Path -LiteralPath $script:TStylesCurrent | Should -BeTrue
        }
        It '<Name>' -ForEach @(
            @{ Name = 'says the bundled re-apply may clear the image tstyles put on profiles.defaults'; Own = $false; Clause = $true }
            @{ Name = 'says nothing of profiles.defaults over an image of the user''s own';             Own = $true;  Clause = $false }
        ) {
            # Not $clause: names ignore case, so that is the row's Clause.
            $clauseText = '; if it writes no image of its own, the background image tstyles put on profiles.defaults is cleared too, and every profile inheriting it loses it'
            $theirs = if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
                          'C:\Users\me\Pictures\wallpaper.png'
                      } else { '/Users/me/Pictures/wallpaper.png' }
            $ps = [ordered]@{ name = 'PS'; guid = '{x}'; colorScheme = 'eva' }
            if ($Own) { $ps.backgroundImage = $theirs }
            $defaults = [pscustomobject]@{ backgroundImage = (Join-Path $script:TStylesModuleRoot 'styles/eva/background.gif') }
            [System.IO.File]::WriteAllText($script:fakeSettings, ([pscustomobject]@{ schemes = @([pscustomobject]@{ name = 'eva' })
                profiles = [pscustomobject]@{ defaults = $defaults; list = @([pscustomobject]$ps) } } | ConvertTo-Json -Depth 10),
                [System.Text.UTF8Encoding]::new($false))
            $plan = Get-StyleDeletePlan -Name 'eva' -Target 'PS'
            $plan.StyleHolder | Should -BeExactly 'entry' -Because 'the RE-APPLY line at 735, not the one to profiles.defaults'
            $plan.ReapplyMayClearDefaultsImage | Should -Be $Clause
            $line = "  - RE-APPLY the bundled 'eva' now, because yours is the active style" + @('', $clauseText)[[int]$Clause]
            @(Show-StyleDeletePlan -Plan $plan 6>&1 | ForEach-Object { "$_" } | Where-Object { $_ -ceq $line }).Count | Should -Be 1
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly -Because 'the plan parses settings.json once, in Get-StyleDeleteHolder'
        }
        # The guard table: the listing's ReapplyMayClearDefaultsImage and the
        # merge's clear of the image on profiles.defaults are one rule,
        # Get-WTApplyBackgroundAction's ClearDefaults. For each background the
        # profile can show, and an image on profiles.defaults that is tstyles',
        # the user's or none, the rule and the plan predict what
        # Merge-StyleIntoSettings then does there, applying the bundled eva as
        # the re-apply does: no -BackgroundImage, and no image of its own.
        It 'predicts the merge''s clear of profiles.defaults: own <Own>, defaults <Defaults>' -ForEach @(
            @{ Own = 'tstyles''';    Defaults = 'tstyles''';    Clear = $true }
            @{ Own = 'tstyles''';    Defaults = 'the user''s'; Clear = $false }
            @{ Own = 'tstyles''';    Defaults = 'none';        Clear = $false }
            @{ Own = 'the user''s'; Defaults = 'tstyles''';    Clear = $false }
            @{ Own = 'the user''s'; Defaults = 'the user''s'; Clear = $false }
            @{ Own = 'the user''s'; Defaults = 'none';        Clear = $false }
            @{ Own = 'empty';       Defaults = 'tstyles''';    Clear = $false }
            @{ Own = 'empty';       Defaults = 'the user''s'; Clear = $false }
            @{ Own = 'empty';       Defaults = 'none';        Clear = $false }
            @{ Own = 'none';        Defaults = 'tstyles''';    Clear = $true }
            @{ Own = 'none';        Defaults = 'the user''s'; Clear = $false }
            @{ Own = 'none';        Defaults = 'none';        Clear = $false }
        ) {
            $theirs = if ([System.IO.Path]::DirectorySeparatorChar -eq '\') { 'C:\Users\me\Pictures\wallpaper.png' } else { '/Users/me/Pictures/wallpaper.png' }
            $image = @{ "tstyles'" = (Join-Path $script:TStylesModuleRoot 'styles/forest/background.gif')
                        "the user's" = $theirs; 'empty' = '' }
            $ps = [ordered]@{ name = 'PS'; guid = '{x}'; colorScheme = 'eva' }
            if ($Own -cne 'none') { $ps.backgroundImage = $image[$Own] }
            # Not $defaults: names ignore case, so that is the row's Defaults.
            $block = [ordered]@{ opacity = 90 }
            if ($Defaults -ceq "tstyles'") { $block.backgroundImage = (Join-Path $script:TStylesModuleRoot 'styles/eva/background.gif') }
            if ($Defaults -ceq "the user's") { $block.backgroundImage = $theirs }
            [System.IO.File]::WriteAllText($script:fakeSettings, ([pscustomobject]@{ schemes = @([pscustomobject]@{ name = 'eva' })
                profiles = [pscustomobject]@{ defaults = [pscustomobject]$block; list = @([pscustomobject]$ps) } } | ConvertTo-Json -Depth 10),
                [System.Text.UTF8Encoding]::new($false))

            $plan = Get-StyleDeletePlan -Name 'eva' -Target 'PS'
            $plan.RevealDir | Should -Not -BeNullOrEmpty -Because 'the premise: the bundled eva is re-applied'
            $plan.StyleHolder | Should -BeExactly 'entry' -Because 'the premise: the re-apply goes to PS, not to profiles.defaults'
            $plan.ReapplyMayClearDefaultsImage | Should -Be $Clear

            # The re-apply's merge, on the same file: the bundled eva takes no image.
            $bundledEva = Join-Path (Join-Path $script:TStylesModuleRoot 'styles') 'eva'
            [System.IO.File]::WriteAllText((Join-Path $bundledEva 'theme.json'), '{"colorScheme":"eva"}')
            Mock Get-StyleBundledBackground { $null }
            $s = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:fakeSettings))
            $shown = Get-WTShownBackground -Settings $s -ResolvedTarget (Resolve-WTProfileTarget -Settings $s -TargetName 'PS')
            (Get-WTApplyBackgroundAction -Shown $shown -WritesImage $false -RemovalAsked $false).ClearDefaults | Should -Be $Clear
            $before = ConvertTo-CanonicalJson $s.profiles.defaults
            $report = @{}
            Merge-StyleIntoSettings -Settings $s -StyleDir $bundledEva -TargetName 'PS' -BackgroundImageProvided $false -Report $report | Out-Null
            Should -Invoke Get-StyleBundledBackground -Times 1 -Exactly -Because 'the premise: the merge looked for an image to offer, and found none'
            @($s.profiles.list | Where-Object { $_.name -ceq 'PS' })[0].colorScheme | Should -BeExactly 'eva' -Because 'the premise: the merge applied the style'
            ((ConvertTo-CanonicalJson $s.profiles.defaults) -cne $before) | Should -Be $Clear
            [bool]$report['DefaultsBackgroundCleared'] | Should -Be $Clear
        }
    }
}

# An older release wrote a scheme name unlike the style's folder, which leaves a
# profile whose colorScheme is no folder name. Delete reads the style's own
# theme.json BEFORE the move and carries it to the reset, or the reset cannot
# tell that profile from one set up by hand. Only that release's record says the
# style put it there.
Describe 'deleting a style whose colorScheme is not its folder name still resets the profile' {
    InModuleScope TerminalStyles {
        BeforeEach {
            script:Initialize-ActiveStyleFixture -ThemeScheme 'Mine Scheme' -ProfileScheme 'Mine Scheme' -Schemes @('Mine Scheme')

            Mock Get-TerminalKind             { 'WindowsTerminal' }
            Mock Find-WTSettingsPath          { $script:fakeSettings }
            Mock Get-CurrentWTProfileName     { 'PS' }
            Mock Show-UpdateNoticeIfAvailable {}
        }
        AfterEach { script:Restore-ActiveStyleFixture }

        It 'captures the colorScheme before the move and strips the profile with it' {
            script:Set-OlderRecord 'mine'
            $plan = Get-StyleDeletePlan -Name 'mine'
            $plan.WasActive  | Should -BeTrue -Because 'otherwise no reset runs and this measures nothing'
            $plan.SchemeName | Should -Be 'Mine Scheme'
            Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null
            $after = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
            $p = $after.profiles.list | Where-Object name -eq 'PS'
            $p | Should -Not -BeNullOrEmpty
            $p.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            @($after.schemes | Where-Object name -eq 'Mine Scheme').Count | Should -Be 0
        }
        It 'leaves the profile alone when this release recorded the apply' {
            Set-CurrentStyleRecord -StyleName 'mine' -Kind 'WindowsTerminal'
            $plan = Get-StyleDeletePlan -Name 'mine'
            $plan.WasActive  | Should -BeTrue -Because 'otherwise no reset runs and this measures nothing'
            $plan.SchemeName | Should -BeNullOrEmpty
            Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null
            $after = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
            $p = $after.profiles.list | Where-Object name -eq 'PS'
            $p | Should -Not -BeNullOrEmpty
            $p.colorScheme | Should -Be 'Mine Scheme'
            $p.opacity     | Should -Be 80
        }
        It 'leaves the profile alone when <Case>' -ForEach @(
            @{ Case = 'there is no record';                                      Record = '';     Terminal = '';                Defined = $true }
            @{ Case = 'the older release''s record is from another terminal';     Record = 'mine'; Terminal = 'VSCode';          Defined = $true }
            @{ Case = 'the older release''s record names another style';          Record = 'eva';  Terminal = 'WindowsTerminal'; Defined = $true }
            @{ Case = 'settings.json defines no scheme of that name';            Record = 'mine'; Terminal = 'WindowsTerminal'; Defined = $false }
        ) {
            if ($Record) { script:Set-OlderRecord $Record $Terminal }
            if (-not $Defined) {
                $text = [System.IO.File]::ReadAllText($script:fakeSettings) | ConvertFrom-Json
                $text.schemes = @([pscustomobject]@{ name = 'Other' })
                [System.IO.File]::WriteAllText($script:fakeSettings, ($text | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
            }
            $before = [System.IO.File]::ReadAllText($script:fakeSettings)
            $before | Should -Match 'Mine Scheme' -Because 'the profile has to carry the scheme the style names'
            $plan = Get-StyleDeletePlan -Name 'mine'
            $plan.WasActive | Should -BeTrue -Because 'otherwise no reset is asked for'
            if ($Defined) { $plan.SchemeName | Should -BeNullOrEmpty -Because 'this record is no proof, wherever the style sits' }
            $out = Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-String -Width 500
            $out | Should -Match 'Deleted mine\.'
            $out | Should -Match 'No profile is reset' -Because 'the consent screen may not promise what the delete will not do'
            $out | Should -Not -MatchExactly 'RESET'
            [System.IO.File]::ReadAllText($script:fakeSettings) | Should -BeExactly $before
        }
        It 'clears the record of the style it deleted' {
            script:Set-OlderRecord 'mine'
            (Get-StyleDeletePlan -Name 'mine').WasActive | Should -BeTrue -Because 'otherwise no reset runs and this measures nothing'
            Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null
            Get-CurrentStyleRecord | Should -BeNullOrEmpty
        }
    }
}

# Real commands, one after another, on a settings.json that is really written:
# each one's records are what the next one believes. Profiles PowerShell (the
# session's), Windows PowerShell and Ubuntu; styles eva, lain and mine, where
# only mine is the user's to delete.
Describe 'a run of real commands' {
    InModuleScope TerminalStyles {
        # -ColorScheme is what the style's theme.json sets.
        function script:Set-RunStyle([string]$Name, [string]$ColorScheme = $Name, [string]$Prompt = "# $Name prompt") {
            $d = script:New-Style $script:root $Name
            [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), '{"name":"' + $ColorScheme + '"}')
            [System.IO.File]::WriteAllText((Join-Path $d 'theme.json'), '{"colorScheme":"' + $ColorScheme + '","opacity":70}')
            [System.IO.File]::WriteAllText((Join-Path $d 'profile.ps1'), $Prompt)
        }
        # -PowerShellScheme is a colorScheme set by hand on the PowerShell profile.
        function script:Set-RunSettings([string]$PowerShellScheme, [string[]]$Schemes = @()) {
            $ps = [ordered]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'; padding = '4' }
            if ($PowerShellScheme) { $ps.colorScheme = $PowerShellScheme; $ps.opacity = 80 }
            $obj = [pscustomobject]@{
                schemes  = @($Schemes | ForEach-Object { [pscustomobject]@{ name = $_ } })
                profiles = [pscustomobject]@{ list = @(
                    [pscustomobject]$ps
                    [pscustomobject]@{ name = 'Windows PowerShell'; guid = '{w}'; commandline = 'powershell.exe' }
                    [pscustomobject]@{ name = 'Ubuntu'; guid = '{u}'; source = 'Windows.Terminal.Wsl' }
                ) }
            }
            [System.IO.File]::WriteAllText($script:fakeSettings,
                ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
        }
        function script:Read-RunSettings { [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) }
        # The colorScheme a list profile, or 'defaults', carries now; '' for none.
        # Throws when there is no such profile, so it cannot read as unstyled.
        function script:Get-RunScheme([string]$Name) {
            $profiles = (script:Read-RunSettings | ConvertFrom-Json).profiles
            $entry = if ($Name -eq 'defaults') { $profiles.defaults } else { $profiles.list | Where-Object name -eq $Name }
            if ($null -eq $entry) { throw "no profile '$Name' in settings.json" }
            [string]$entry.colorScheme
        }
        function script:Invoke-RunApply([string]$Style, [string]$Target = 'PowerShell', [switch]$KeepPrompt) {
            Apply-StyleDirect -StyleName $Style -Target $Target -KeepPrompt:$KeepPrompt 6>&1 | Out-Null
        }
        function script:Invoke-RunReset([string]$Target) { Reset-StyleDirect -Target $Target 6>&1 | Out-String -Width 500 }
        # The consent screen and everything after it, as one text.
        function script:Invoke-RunDelete([string]$Target) {
            Invoke-TerminalStyleDelete -Name 'mine' -Target $Target -Yes 6>&1 | Out-String -Width 500
        }

        BeforeEach {
            script:Initialize-ActiveStyleFixture
            [System.IO.File]::Delete($script:TStylesCurrent)
            foreach ($n in 'eva', 'lain', 'mine') { script:Set-RunStyle $n }
            script:Set-RunSettings

            Mock Get-TerminalKind             { 'WindowsTerminal' }
            Mock Find-WTSettingsPath          { $script:fakeSettings }
            Mock Get-CurrentWTProfileName     { 'PowerShell' }
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Get-StyleBundledBackground   { $null }
        }
        AfterEach { script:Restore-ActiveStyleFixture }

        It 'leaves a hand-set profile alone when a reset took the record and kept the prompt' {
            script:Set-RunStyle 'mine' 'One Half Dark'
            # Defined in settings.json, so only the missing record can save it.
            script:Set-RunSettings -PowerShellScheme 'One Half Dark' -Schemes @('One Half Dark')
            script:Invoke-RunApply 'lain' 'Windows PowerShell'
            script:Invoke-RunApply 'mine'
            script:Invoke-RunApply 'eva' 'Ubuntu'
            script:Invoke-RunReset 'Ubuntu' | Should -Match "Reset 'Ubuntu'"
            Get-CurrentStyleRecord | Should -BeNullOrEmpty -Because 'this is the delete with nothing recorded'
            Get-CurrentStyleName   | Should -Be 'mine'     -Because 'the prompt alone still names it'
            script:Get-RunScheme 'PowerShell' | Should -Be 'One Half Dark'
            $before = script:Read-RunSettings
            script:Invoke-RunDelete | Should -Match 'Deleted mine\.'
            script:Read-RunSettings | Should -BeExactly $before
        }

        # A delete's reset follows the style, and its consent screen says where.
        It 'resets no profile when the session''s was reset and only Ubuntu still wears the style' {
            script:Invoke-RunApply 'mine'
            script:Invoke-RunApply 'mine' 'Ubuntu'
            script:Invoke-RunReset 'PowerShell' | Should -Match "Reset 'PowerShell'"
            Get-CurrentStyleName | Should -Be 'mine' -Because 'otherwise the delete has nothing to undo'
            [System.IO.File]::Exists($script:TStylesCurrent) | Should -BeFalse -Because 'the reset took the prompt'
            $before = script:Read-RunSettings

            $out = script:Invoke-RunDelete
            $out | Should -Match "  - No profile is reset: neither 'PowerShell' nor profiles\.defaults wears 'mine'"
            $out | Should -Not -MatchExactly 'RESET|REMOVE'
            $out | Should -Not -Match 'carries no TerminalStyles style|restore your default prompt'
            script:Read-RunSettings | Should -BeExactly $before
            # The record is left, so the profile that wears the deleted style can be reset.
            script:Invoke-RunReset 'Ubuntu' | Should -Match "Reset 'Ubuntu' to its unstyled default"
            script:Get-RunScheme 'Ubuntu' | Should -BeNullOrEmpty
        }
        It 'removes the prompt and resets no profile when another PowerShell profile wears the style' {
            script:Invoke-RunApply 'mine' 'Windows PowerShell'
            $before = script:Read-RunSettings

            $out = script:Invoke-RunDelete
            $out | Should -Match "  - REMOVE its prompt from new PowerShell tabs\. No profile is reset: neither 'PowerShell' nor profiles\.defaults wears 'mine'"
            $out | Should -Not -MatchExactly 'RESET'
            $out | Should -Not -Match 'carries no TerminalStyles style|prompt stays'
            [regex]::Matches($out, 'restore your default prompt').Count | Should -Be 1
            [System.IO.File]::Exists($script:TStylesCurrent) | Should -BeFalse
            script:Read-RunSettings | Should -BeExactly $before
        }
        It 'says so when the prompt it promised to remove cannot be removed' {
            script:Invoke-RunApply 'mine' 'Windows PowerShell'
            Mock Remove-Item {}
            Mock Remove-Item { throw 'access denied' } -ParameterFilter { $LiteralPath -eq $script:TStylesCurrent }
            $out = script:Invoke-RunDelete
            $out | Should -Match 'current-style\.ps1 could not be removed: access denied'
            $out | Should -Not -Match 'Open a new tab to restore'
        }
        It 'has nothing to undo, with eva on <EvaOn>, once a reset here took the style and its prompt' -ForEach @(
            @{ EvaOn = 'Windows PowerShell' }, @{ EvaOn = 'defaults' }
        ) {
            script:Invoke-RunApply 'eva' $EvaOn
            script:Invoke-RunApply 'mine'
            script:Invoke-RunReset 'PowerShell' | Out-Null
            script:Get-RunScheme 'PowerShell' | Should -BeNullOrEmpty
            [System.IO.File]::Exists($script:TStylesCurrent) | Should -BeFalse
            (Get-StyleDeletePlan -Name 'mine').WasActive | Should -BeFalse

            $out = script:Invoke-RunDelete
            $out | Should -Match 'Deleted mine\.'
            $out | Should -Not -MatchExactly 'RESET|REMOVE|No profile is reset'
            script:Get-RunScheme $EvaOn | Should -Be 'eva'
        }
        It 'leaves the eva on profiles.defaults when the delete targets <Aimed>' -ForEach @(
            @{ Aimed = 'this tab''s profile'; Target = '';         Says = "neither 'PowerShell' nor profiles\.defaults wears 'mine'" }
            @{ Aimed = 'defaults';           Target = 'defaults'; Says = "profiles\.defaults does not wear 'mine'" }
        ) {
            script:Invoke-RunApply 'eva' 'defaults'
            script:Invoke-RunApply 'mine' 'Windows PowerShell'
            (Get-StyleDeletePlan -Name 'mine' -Target $Target).WasActive | Should -BeTrue -Because 'otherwise nothing looks for the style'
            script:Get-RunScheme 'defaults' | Should -Be 'eva'
            $before = script:Read-RunSettings

            $out = script:Invoke-RunDelete $Target
            $out | Should -Match "No profile is reset: $Says"
            $out | Should -Not -MatchExactly 'RESET'
            script:Get-RunScheme 'defaults' | Should -Be 'eva'
            script:Read-RunSettings | Should -BeExactly $before
        }
        It 'resets profiles.defaults, not the eva on PowerShell, when the style is on defaults' {
            script:Invoke-RunApply 'eva'
            script:Invoke-RunApply 'mine' 'defaults'

            $out = script:Invoke-RunDelete
            $out | Should -Match '  - RESET profiles\.defaults'
            $out | Should -Match "Reset 'defaults' to its unstyled default"
            script:Get-RunScheme 'PowerShell' | Should -Be 'eva'
            script:Get-RunScheme 'defaults'   | Should -BeNullOrEmpty
            [System.IO.File]::Exists($script:TStylesCurrent) | Should -BeFalse
            [regex]::Matches($out, 'restore your default prompt').Count | Should -Be 1
            $out | Should -Not -Match 'prompt stays'
            Get-CurrentStyleRecord | Should -BeNullOrEmpty
        }
        It 'resets profiles.defaults, not a hand-set PowerShell, when the style is on defaults' {
            script:Set-RunSettings -PowerShellScheme 'Campbell'
            script:Invoke-RunApply 'mine' 'defaults'

            $out = script:Invoke-RunDelete
            $out | Should -Match '  - RESET profiles\.defaults'
            $out | Should -Match "Reset 'defaults' to its unstyled default"
            $out | Should -Not -Match 'carries no TerminalStyles style'
            script:Get-RunScheme 'defaults'   | Should -BeNullOrEmpty
            script:Get-RunScheme 'PowerShell' | Should -Be 'Campbell'
            (script:Read-RunSettings | ConvertFrom-Json).profiles.list[0].opacity | Should -Be 80
            [System.IO.File]::Exists($script:TStylesCurrent) | Should -BeFalse
        }
        It 'resets no profile when given <Given>' -ForEach @(
            @{ Given = 'defaults and there is no defaults block'; Target = 'defaults'; Says = "profiles\.defaults does not wear 'mine'" }
            @{ Given = 'a profile that is not there';              Target = 'Nope';     Says = "neither 'Nope' nor profiles\.defaults wears 'mine'" }
        ) {
            script:Invoke-RunApply 'mine'
            $before = script:Read-RunSettings

            $out = script:Invoke-RunDelete $Target
            $out | Should -Match "  - REMOVE its prompt from new PowerShell tabs\. No profile is reset: $Says"
            $out | Should -Not -Match 'not found'
            [System.IO.File]::Exists($script:TStylesCurrent) | Should -BeFalse
            script:Read-RunSettings | Should -BeExactly $before
        }
        It 'finds the style on defaults when the target is <Target>' -ForEach @(
            @{ Target = 'defaults' }, @{ Target = 'Nope' }
        ) {
            script:Invoke-RunApply 'mine' 'defaults'
            (Get-StyleDeletePlan -Name 'mine' -Target $Target).StyleHolder | Should -Be 'defaults'
        }
        It 'resets the profile and takes the prompt, said once, when the profile wears the style' {
            script:Invoke-RunApply 'mine'
            $out = script:Invoke-RunDelete
            $out | Should -Match '  - RESET the terminal to its unstyled default'
            $out | Should -Match "Reset 'PowerShell' to its unstyled default"
            script:Get-RunScheme 'PowerShell' | Should -BeNullOrEmpty
            [System.IO.File]::Exists($script:TStylesCurrent) | Should -BeFalse
            [regex]::Matches($out, 'restore your default prompt').Count | Should -Be 1
        }
        It 'takes the prompt when settings.json cannot be found' {
            script:Invoke-RunApply 'mine'
            Mock Find-WTSettingsPath {}
            $out = script:Invoke-RunDelete
            $out | Should -Match '  - RESET the terminal to its unstyled default'
            [System.IO.File]::Exists($script:TStylesCurrent) | Should -BeFalse
            [regex]::Matches($out, 'restore your default prompt').Count | Should -Be 1
        }
        It 'takes the prompt when the reset fails on a settings.json that does not parse' {
            script:Invoke-RunApply 'mine'
            [System.IO.File]::WriteAllText($script:fakeSettings, '{ broken')
            (Get-StyleDeletePlan -Name 'mine').StyleHolder | Should -Be 'unknown'
            { script:Invoke-RunDelete } | Should -Throw '*could not parse*'
            [System.IO.File]::Exists($script:TStylesCurrent) | Should -BeFalse
        }
        It 'does not know where the style sits when no target can be worked out' {
            script:Invoke-RunApply 'mine'
            Mock Get-CurrentWTProfileName {}
            (Get-StyleDeletePlan -Name 'mine').StyleHolder | Should -Be 'unknown'
        }
        It 'shows the target without its control characters' {
            script:Invoke-RunApply 'mine'
            $esc = [string][char]27
            $shown = Show-StyleDeletePlan -Plan (Get-StyleDeletePlan -Name 'mine' -Target "No${esc}[31mpe") 6>&1 | Out-String -Width 500
            $shown | Should -Match "No profile is reset: neither 'No\\x1b\[31mpe'"
            $shown.Contains($esc) | Should -BeFalse
        }

        # The prompt goes with the style a reset strips.
        It 'takes the prompt of the style it strips though another profile wears eva' {
            script:Invoke-RunApply 'eva' 'Windows PowerShell' -KeepPrompt
            script:Invoke-RunApply 'mine'
            [System.IO.File]::ReadAllText($script:TStylesCurrent) | Should -Be '# mine prompt'

            $out = script:Invoke-RunReset 'PowerShell'
            $out | Should -Match 'Open a new tab to restore your default prompt'
            $out | Should -Not -Match 'prompt stays'
            [System.IO.File]::Exists($script:TStylesCurrent) | Should -BeFalse
            Get-CurrentStyleName | Should -BeNullOrEmpty
            script:Get-RunScheme 'Windows PowerShell' | Should -Be 'eva'
        }
        It 'takes the prompt of the style it strips when the record is about another profile''s' {
            script:Invoke-RunApply 'eva' 'Windows PowerShell' -KeepPrompt
            script:Invoke-RunApply 'mine'
            script:Invoke-RunApply 'lain' 'Ubuntu'
            (Get-CurrentStyleRecord).name | Should -Be 'lain' -Because 'only the folder of the stripped style can name the prompt'
            [System.IO.File]::ReadAllText($script:TStylesCurrent) | Should -Be '# mine prompt'

            script:Invoke-RunReset 'PowerShell' | Should -Match 'Open a new tab to restore your default prompt'
            [System.IO.File]::Exists($script:TStylesCurrent) | Should -BeFalse
            script:Get-RunScheme 'Windows PowerShell' | Should -Be 'eva'
        }
        It 'takes the prompt of the recorded style when that style''s theme.json names the scheme it strips' {
            # A copy of eva with its own prompt: the apply writes eva, and records mine.
            script:Set-RunStyle 'mine' 'eva'
            script:Invoke-RunApply 'lain' 'Windows PowerShell' -KeepPrompt
            script:Invoke-RunApply 'mine'
            script:Get-RunScheme 'PowerShell' | Should -Be 'eva'

            script:Invoke-RunReset 'PowerShell' | Should -Match 'Open a new tab to restore your default prompt'
            [System.IO.File]::Exists($script:TStylesCurrent) | Should -BeFalse
        }
        It 'keeps the prompt while <Other> wears the same style' -ForEach @(
            @{ Other = 'Windows PowerShell'; Holder = 'Windows PowerShell' }
            @{ Other = 'defaults';           Holder = 'profiles.defaults' }
        ) {
            script:Invoke-RunApply 'mine' $Other
            script:Invoke-RunApply 'mine'
            $out = script:Invoke-RunReset 'PowerShell'
            script:Get-RunScheme 'PowerShell' | Should -BeNullOrEmpty
            $out | Should -Match "The PowerShell prompt stays: '$([regex]::Escape($Holder))'"
            [System.IO.File]::ReadAllText($script:TStylesCurrent) | Should -Be '# mine prompt'
        }
        It 'keeps the prompt while another profile wears the recorded style by its theme.json''s scheme' {
            script:Set-RunStyle 'mine' 'eva'
            script:Invoke-RunApply 'mine' 'Windows PowerShell'
            script:Invoke-RunApply 'mine'
            script:Invoke-RunReset 'PowerShell' | Should -Match "The PowerShell prompt stays: 'Windows PowerShell'"
            [System.IO.File]::ReadAllText($script:TStylesCurrent) | Should -Be '# mine prompt'
        }
        It 'keeps the prompt of the style another profile wears when it strips a different one' {
            script:Invoke-RunApply 'mine'
            script:Invoke-RunApply 'lain' 'Windows PowerShell'
            script:Invoke-RunReset 'PowerShell' | Should -Match "The PowerShell prompt stays: 'Windows PowerShell'"
            [System.IO.File]::ReadAllText($script:TStylesCurrent) | Should -Be '# lain prompt'
        }
        It 'keeps PowerShell''s prompt when Ubuntu''s style, a copy with the same prompt, is reset' {
            script:Set-RunStyle 'mine' -Prompt '# eva prompt'
            script:Invoke-RunApply 'eva'
            script:Invoke-RunApply 'mine' 'Ubuntu'
            script:Invoke-RunReset 'Ubuntu' | Should -Match "The PowerShell prompt stays: 'PowerShell'"
            [System.IO.File]::ReadAllText($script:TStylesCurrent) | Should -Be '# eva prompt'
        }
        It 'keeps the recorded style''s prompt when it strips a scheme that style does not name' {
            script:Set-RunStyle 'mine' 'eva'
            script:Invoke-RunApply 'lain' 'Ubuntu'
            script:Invoke-RunApply 'mine'
            script:Invoke-RunReset 'Ubuntu' | Should -Match "The PowerShell prompt stays: 'PowerShell'"
            [System.IO.File]::ReadAllText($script:TStylesCurrent) | Should -Be '# mine prompt'
        }

        # The record goes once nothing wears the style it names.
        It 'clears the record of a style that was recorded but never written' {
            script:Set-RunStyle 'mine' 'One Half Dark'
            script:Invoke-RunApply 'eva'
            script:Invoke-RunApply 'mine'
            script:Get-RunScheme 'PowerShell' | Should -Be 'eva' -Because 'this release writes nothing for a style that names no installed one'
            Get-CurrentStyleName | Should -Be 'mine'

            script:Invoke-RunReset 'PowerShell' | Should -Match "Reset 'PowerShell'"
            Get-CurrentStyleRecord | Should -BeNullOrEmpty
            Get-CurrentStyleName   | Should -BeNullOrEmpty
        }
        It 'keeps the record while another profile wears the recorded style''s <By>' -ForEach @(
            @{ By = 'name'; MineScheme = 'mine' }, @{ By = 'theme.json colorScheme'; MineScheme = 'One Half Dark' }
        ) {
            script:Set-RunStyle 'mine' $MineScheme
            if ($MineScheme -ne 'mine') { script:Set-RunSettings -PowerShellScheme $MineScheme }
            script:Invoke-RunApply 'eva' 'Ubuntu'
            script:Invoke-RunApply 'mine'
            script:Get-RunScheme 'PowerShell' | Should -Be $MineScheme

            script:Invoke-RunReset 'Ubuntu' | Should -Match "Reset 'Ubuntu'"
            (Get-CurrentStyleRecord).name | Should -Be 'mine'
        }
        It 'keeps a record from another terminal, which settings.json cannot answer for' {
            script:Invoke-RunApply 'eva'
            script:Set-OlderRecord 'mine' 'VSCode'
            script:Invoke-RunReset 'PowerShell' | Should -Match "Reset 'PowerShell'"
            (Get-CurrentStyleRecord).name | Should -Be 'mine'
        }
        It 'clears a record from another terminal that names the style it strips' {
            script:Invoke-RunApply 'eva'
            script:Set-OlderRecord 'eva' 'VSCode'
            script:Invoke-RunReset 'PowerShell' | Should -Match "Reset 'PowerShell'"
            Get-CurrentStyleRecord | Should -BeNullOrEmpty
        }
    }
}

# The same promise in WezTerm, where the reset never touched the generated
# module: the style moved to .deleted, and every WezTerm window went on painting
# it, because the module still selected `TerminalStyles mine`. The delete
# reaches the fix through Reset-StyleDirect, as `tstyles reset` does.
#
# Self-contained, rather than built on script:New-Style: the module path is
# outside the data root, so the fixture names it here, and mocks it into the
# sandbox.
Describe 'deleting the active style in WezTerm takes it out of the generated module' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData    = $script:TStylesDataRoot
            $script:savedModule  = $script:TStylesModuleRoot
            $script:savedCurrent = $script:TStylesCurrent

            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot   = $script:root
            $script:TStylesModuleRoot = $script:root
            $script:TStylesCurrent    = Join-Path $script:root 'current-style.ps1'

            $enc = [System.Text.UTF8Encoding]::new($false)
            foreach ($n in 'eva', 'mine') {
                $d = Join-Path (Join-Path $script:root 'styles') $n
                New-Item -ItemType Directory -Path $d -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), ('{"name":"' + $n + '"}'), $enc)
            }
            $mineDir = Join-Path (Join-Path $script:root 'styles') 'mine'
            [System.IO.File]::WriteAllText((Join-Path $mineDir 'tune.json'), '{"base":"eva"}', $enc)
            # With no record, WasActive compares current-style.ps1 with each
            # style's profile.ps1, so the style needs one and it has to match.
            [System.IO.File]::WriteAllText((Join-Path $mineDir 'profile.ps1'), '# mine prompt', $enc)
            [System.IO.File]::WriteAllText($script:TStylesCurrent, '# mine prompt', $enc)
            [System.IO.File]::WriteAllText((Join-Path $script:root '.installed-files'), "styles/eva`n", $enc)

            Mock Get-TerminalKind             { 'WezTerm' }
            # The single-style world this Describe is about. Unmocked, a
            # developer whose real wezterm.lua carries the require line would
            # run these through the per-tab path instead.
            Mock Test-WezTermPerTab           { $false }
            Mock Get-WezTermModulePath        { Join-Path $script:root 'terminalstyles.lua' }
            Mock Write-HostOscPacket          { $true }
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Test-InteractiveConsole      { $false }

            Write-WezTermStyleModule -StyleName 'mine' `
                -Scheme ([pscustomobject]@{ background = '#101010'; foreground = '#f0f0f0' }) |
                Should -Be 'written'
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
            $script:TStylesCurrent    = $script:savedCurrent
        }

        It 'takes the deleted style out of the module the RESET bullet promised to' {
            $plan = Get-StyleDeletePlan -Name 'mine'
            $plan.WasActive | Should -BeTrue -Because 'otherwise no reset runs and this measures nothing'
            $plan.RevealDir | Should -BeNullOrEmpty -Because 'the name GOES; the shadow branch re-applies instead'
            $wez = Join-Path $script:root 'terminalstyles.lua'
            [System.IO.File]::ReadAllText($wez) | Should -Match 'TerminalStyles mine' `
                -Because 'the fixture has to be a module styled by the style being deleted'

            $out = Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-String -Width 500

            $out | Should -Match 'Deleted mine'
            $out | Should -Match 'to its unstyled default'
            [regex]::Matches($out, 'restore your default prompt').Count | Should -Be 1 -Because 'the reset took the prompt; the delete does not say it again'
            $after = [System.IO.File]::ReadAllText($wez, [System.Text.UTF8Encoding]::new($false))
            $after | Should -Not -Match 'TerminalStyles mine' `
                -Because 'WezTerm would go on painting a style that no longer exists'
            $after | Should -BeExactly (Get-WezTermUnstyledLua)
        }
    }
}

# What the consent screen promises a TUNED CHILD of the style being deleted.
#
# The shadow branch printed, in Gray -- the colour this file reserves for what
# is KEPT -- "'<child>' was tuned from this style and re-seeds from the bundled
# one: same brightness/saturation, different colours". That is true only for a
# tune.json with no baseFingerprint, which is the legacy shape: Save-TunedStyle
# has written one into every tune.json since 0.8.18. With a fingerprint the
# revealed bundled style hashes differently, Resolve-TuneSeed takes its
# base-moved branch, and the knobs come back 0/0 -- while the DarkGray footnote
# that exists "for the wording" fires only in the case where the sentence above
# it is already true.
Describe 'the prompt describes what will actually happen to a tuned child' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData    = $script:TStylesDataRoot
            $script:savedModule  = $script:TStylesModuleRoot
            $script:savedCurrent = $script:TStylesCurrent

            $script:caseRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:dataRoot = Join-Path $script:caseRoot 'data'
            $script:modRoot  = Join-Path $script:caseRoot 'mod'
            $script:TStylesDataRoot   = $script:dataRoot
            $script:TStylesModuleRoot = $script:modRoot
            $script:TStylesCurrent    = Join-Path $script:caseRoot 'current-style.ps1'

            # Darkened by 35, the greys here are all black, and black holds
            # against black: the shadow's background is not grey.
            $script:bundledEva = script:New-Style $script:modRoot  'eva'
            $script:shadowEva  = script:New-Style $script:dataRoot 'eva' -Tuned
            [System.IO.File]::WriteAllText((Join-Path $script:shadowEva 'scheme.json'), '{"name":"eva","background":"#a08080"}')
            $script:childDir = script:New-Style $script:dataRoot 'eva-night'
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
            $script:TStylesCurrent    = $script:savedCurrent
        }

        It 'the promise matches what the next tune really does: <Case>' -ForEach @(
            @{ Case = 'the bundled one has other colours';     Bundled = '#608060'; Own = '';        Says = 'loses';   At = -35, 10 }
            @{ Case = 'the bundled one has the same colours';  Bundled = '#a08080'; Own = '';        Says = 'keeps';   At = -35, 10 }
            @{ Case = 'its colours are its own';               Bundled = '#608060'; Own = '#333333'; Says = 'nothing'; At = -35, 10 }
            @{ Case = 'its sliders are at 0';                  Bundled = '#608060'; Own = '';        Says = 'nothing'; At = 0, 0 }
        ) {
            [System.IO.File]::WriteAllText((Join-Path $script:bundledEva 'scheme.json'),
                ('{ "background":"' + $Bundled + '", "name":"eva" }'))
            $scheme = Get-AdjustedScheme -Scheme (Read-StyleJson -StyleDir $script:shadowEva -FileName 'scheme.json') -Brightness $At[0] -Saturation $At[1]
            if ($Own) { $scheme.background = $Own }
            [System.IO.File]::WriteAllText((Join-Path $script:childDir 'scheme.json'), ($scheme | ConvertTo-Json))
            [System.IO.File]::WriteAllText((Join-Path $script:childDir 'tune.json'),
                ('{"base":"eva","brightness":' + $At[0] + ',"saturation":' + $At[1] + '}'))

            $plan = Get-StyleDeletePlan -Name 'eva'
            $plan.RevealDir | Should -Not -BeNullOrEmpty
            $out = Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500
            # The delete itself, then the question the prompt was answering.
            Move-StyleDirectoryToTrash -Plan $plan
            $seed = Resolve-TuneSeed -StyleName 'eva-night' -StyleDir $script:childDir
            $sliders = "$($seed.Brightness)/$($seed.Saturation)"

            switch ($Says) {
                'loses' {
                    $out | Should -Match "'eva-night' loses the brightness -35 and saturation \+10"
                    $sliders | Should -Be '0/0'
                }
                'keeps' {
                    $out | Should -Match "'eva-night' was tuned from this style and keeps its brightness and saturation"
                    $sliders | Should -Be '-35/10'
                }
                'nothing' {
                    $out | Should -Not -Match 'eva-night'
                    $sliders | Should -Be '0/0'
                }
            }
        }
    }
}

# A tuned style with no image of its own shows its base's, found by name, so
# deleting the base moves that image to the trash. The prompt named tuned
# styles only for brightness and saturation, and not at all when both were 0.
Describe 'the prompt names tuned styles that show this style''s background' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData    = $script:TStylesDataRoot
            $script:savedModule  = $script:TStylesModuleRoot
            $script:savedCurrent = $script:TStylesCurrent

            $script:caseRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:dataRoot = Join-Path $script:caseRoot 'data'
            $script:modRoot  = Join-Path $script:caseRoot 'mod'
            $script:TStylesDataRoot   = $script:dataRoot
            $script:TStylesModuleRoot = $script:modRoot
            $script:TStylesCurrent    = Join-Path $script:caseRoot 'current-style.ps1'

            Mock Invoke-WebRequest { throw 'no network in tests' }

            $png = [byte[]](1, 2, 3, 4)
            $script:bundledEva = script:New-Style $script:modRoot 'eva'
            $script:userEva    = script:New-Style $script:dataRoot 'eva' -Tuned
            [System.IO.File]::WriteAllBytes((Join-Path $script:userEva 'background.png'), $png)
            $script:evaNight   = script:New-Style $script:dataRoot 'eva-night'
            [System.IO.File]::WriteAllText((Join-Path $script:evaNight 'tune.json'), '{"base":"eva"}')

            $mine = script:New-Style $script:dataRoot 'mine' -Tuned
            [System.IO.File]::WriteAllBytes((Join-Path $mine 'background.png'), $png)
            $dark = script:New-Style $script:dataRoot 'mine-dark'
            [System.IO.File]::WriteAllText((Join-Path $dark 'tune.json'), '{"base":"mine","brightness":-20,"saturation":0}')
            $font = script:New-Style $script:dataRoot 'mine-font'
            [System.IO.File]::WriteAllText((Join-Path $font 'tune.json'), '{"base":"mine"}')
            $own = script:New-Style $script:dataRoot 'mine-own'
            [System.IO.File]::WriteAllText((Join-Path $own 'tune.json'), '{"base":"mine"}')
            [System.IO.File]::WriteAllBytes((Join-Path $own 'background.png'), $png)
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
            $script:TStylesCurrent    = $script:savedCurrent
        }

        It 'names every style showing an image from this folder, font-only tunes included' {
            $rows = @(Get-StyleBackgroundChild -StyleDir (Get-StyleDir -StyleName 'mine'))
            @($rows | ForEach-Object Name) | Should -Be @('mine-dark', 'mine-font')
            @($rows | ForEach-Object Change) | Should -Be @('loses', 'loses')
        }

        It 'finds the children of a folder whose name is spelled in another case, as far as the host filesystem sees one folder' {
            $real = Get-StyleDir -StyleName 'mine'
            $miscased = Join-Path (Join-Path $script:dataRoot 'styles') 'MINE'
            $expected = @(Get-StyleBackgroundChild -StyleDir $real | ForEach-Object Name)
            $expected.Count | Should -BeGreaterThan 0 -Because 'otherwise the comparison below measures nothing'
            $got = @(Get-StyleBackgroundChild -StyleDir $miscased | ForEach-Object Name)
            if (Test-SameStyleDirectory -A $miscased -B $real) {
                $got | Should -Be $expected
            } else {
                $got.Count | Should -Be 0
            }
        }

        It 'says loses, and the resolver agrees once the folder is gone' {
            $plan = Get-StyleDeletePlan -Name 'mine'
            @($plan.BackgroundChildren | ForEach-Object Name) | Should -Contain 'mine-font'
            $out = Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500
            $out | Should -Match "- 'mine-font' loses the background it shows from 'mine'"
            $out | Should -Not -Match "'mine-own'"
            Move-StyleDirectoryToTrash -Plan $plan
            Get-StyleBundledBackground -StyleDir (Get-StyleDir -StyleName 'mine-font') -NoFetch | Should -BeNullOrEmpty
        }

        It 'says switches when the bundled style has an image, and the resolver agrees' {
            [System.IO.File]::WriteAllBytes((Join-Path $script:bundledEva 'background.png'), [byte[]](9, 9, 9))
            $plan = Get-StyleDeletePlan -Name 'eva'
            $plan.RevealDir | Should -Not -BeNullOrEmpty
            $out = Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500
            $out | Should -Match "- 'eva-night' shows the bundled 'eva' background instead of the one from your 'eva'"
            Move-StyleDirectoryToTrash -Plan $plan
            Get-StyleBundledBackground -StyleDir (Get-StyleDir -StyleName 'eva-night') -NoFetch |
                Should -BeLike (Join-Path $script:modRoot '*')
        }

        It 'says switches for a bundled style not downloaded yet' {
            # bundled eva has no image, no cache, no marker: Test-StyleResolved is false
            (@(Get-StyleBackgroundChild -StyleDir (Get-StyleDir -StyleName 'eva') -RevealDir (Join-Path (Join-Path $script:modRoot 'styles') 'eva'))[0]).Change |
                Should -Be 'switches'
        }

        It 'says loses when the bundled style is known to have no image' {
            $cache = Get-StyleCacheDir -StyleName 'eva'
            New-Item -ItemType Directory -Path $cache -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $cache '.no-background'),
                ('{"schemaVersion":1,"kind":"absent","at":"' + [datetime]::UtcNow.ToString('o') + '"}'))
            (@(Get-StyleBackgroundChild -StyleDir (Get-StyleDir -StyleName 'eva') -RevealDir (Join-Path (Join-Path $script:modRoot 'styles') 'eva'))[0]).Change |
                Should -Be 'loses'
        }

        It 'plans without fetching or writing anything' {
            Get-StyleDeletePlan -Name 'eva' | Out-Null
            Should -Invoke Invoke-WebRequest -Times 0 -Exactly
            Test-Path -LiteralPath (Get-StyleCacheDir -StyleName 'eva') | Should -BeFalse
        }

        It 'tstyles help delete names the background too' {
            $detail = (Get-TerminalStyleHelpData | Where-Object Name -eq 'delete').Detail -join ' '
            $detail | Should -Match 'or the background it\s+shows from this one'
        }
    }
}

# The delete moves a style's folder to the trash, and a tuned style with no image
# of its own shows that folder's. If that tuned style is the one in use, the
# terminal still names an image that is now in the trash until it is applied
# again, so the delete does that once the move has landed.
Describe 'deleting a style re-applies the tuned style in use that showed its background' {
    InModuleScope TerminalStyles {
        # The fixture, with `mine` carrying an image and `mine-dark` tuned from it
        # and in use. Run again by a test that needs settings.json to differ; the
        # real paths are kept by BeforeEach, once, so AfterEach puts back those.
        function script:Initialize-DarkFixture {
            param([string]$ProfileScheme = 'mine-dark', $Defaults = $null)
            script:Initialize-ActiveStyleFixture -ProfileScheme $ProfileScheme -Schemes @('mine-dark') -Defaults $Defaults
            [System.IO.File]::WriteAllBytes((Join-Path $script:mineDir 'background.png'), [byte[]](1, 2, 3, 4))
            $dark = script:New-Style $script:root 'mine-dark'
            [System.IO.File]::WriteAllText((Join-Path $dark 'tune.json'), '{"base":"mine"}')
            [System.IO.File]::WriteAllText((Join-Path $dark 'profile.ps1'), '# dark prompt')
            [System.IO.File]::WriteAllText($script:TStylesCurrent, '# dark prompt')
            $script:darkDir = $dark
        }

        BeforeEach {
            $script:realData    = $script:TStylesDataRoot
            $script:realModule  = $script:TStylesModuleRoot
            $script:realCurrent = $script:TStylesCurrent
            script:Initialize-DarkFixture

            Mock Get-TerminalKind             { 'WindowsTerminal' }
            Mock Test-WezTermPerTab           { $false }
            Mock Find-WTSettingsPath          { $script:fakeSettings }
            Mock Get-CurrentWTProfileName     { 'PS' }
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Reset-StyleDirect            {}
            Mock Write-WezTermTabModule       { 'written' }
            Mock Apply-StyleDirect            { $script:mineStillThere = Test-Path -LiteralPath $script:mineDir }
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:realData
            $script:TStylesModuleRoot = $script:realModule
            $script:TStylesCurrent    = $script:realCurrent
        }

        It 'applies the style in use again, after the move, to the profile that wears it' {
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.ReapplyChild  | Should -Be 'mine-dark'
            $plan.ReapplyTarget | Should -Be 'PS'
            $out = Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-String -Width 500
            $out | Should -Match "RE-APPLY 'mine-dark' now, because it is the style in use and its background changes"
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter {
                $StyleName -eq 'mine-dark' -and $Target -eq 'PS' -and -not $KeepPrompt }
            $script:mineStillThere | Should -BeFalse -Because 'the re-apply comes after the move lands'
        }

        It 'says the re-apply of the style in use may clear the image tstyles put on profiles.defaults when <Name>' -ForEach @(
            @{ Name = 'the profile shows that image';                  Own = $null;    Clause = $true }
            @{ Name = 'the profile shows its own image, from mine';    Own = 'mine';   Clause = $true }
            @{ Name = 'the profile shows an image of the user''s own'; Own = 'theirs'; Clause = $false }
        ) {
            # Not $clause: names ignore case, so that is the row's Clause.
            $clauseText = '; if it writes no image of its own, the background image tstyles put on profiles.defaults is cleared too, and every profile inheriting it loses it'
            $theirs = if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
                          'C:\Users\me\Pictures\wallpaper.png'
                      } else { '/Users/me/Pictures/wallpaper.png' }
            $enc = [System.Text.UTF8Encoding]::new($false)
            $s = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:fakeSettings, $enc))
            $s.profiles | Add-Member -NotePropertyName defaults -NotePropertyValue ([pscustomobject]@{ backgroundImage = (Join-Path $script:root 'styles/eva/background.gif') })
            $imageOf = @{ mine = (Join-Path $script:mineDir 'background.png'); theirs = $theirs }
            if ($Own) { @($s.profiles.list)[0] | Add-Member -NotePropertyName backgroundImage -NotePropertyValue $imageOf[$Own] }
            [System.IO.File]::WriteAllText($script:fakeSettings, ($s | ConvertTo-Json -Depth 32), $enc)
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.ReapplyChild | Should -BeExactly 'mine-dark' -Because 'otherwise no RE-APPLY line is printed and this measures nothing'
            $plan.ReapplyMayClearDefaultsImage | Should -Be $Clause
            $line = "  - RE-APPLY 'mine-dark' now, because it is the style in use and its background changes" + @('', $clauseText)[[int]$Clause]
            @(Show-StyleDeletePlan -Plan $plan 6>&1 | ForEach-Object { "$_" } | Where-Object { $_ -ceq $line }).Count | Should -Be 1
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
        }

        It 'resolves the recorded name of the style in use before it re-applies it' {
            # Where the file system ignores case, Get-CurrentStyleName answers a
            # record a pre-fix apply.ps1 wrote as MINE-DARK with that name. Mocked,
            # so every leg asks the same question.
            Mock Get-CurrentStyleName { 'MINE-DARK' }
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.ReapplyChild | Should -BeExactly 'mine-dark'
            $lines = @(Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | ForEach-Object { "$_" })
            @($lines | Where-Object { $_ -ceq "  - RE-APPLY 'mine-dark' now, because it is the style in use and its background changes" }).Count |
                Should -Be 1
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $StyleName -ceq 'mine-dark' -and $Target -ceq 'PS' }
            Should -Invoke Get-CurrentStyleName -Times 2 -Exactly
        }

        It 'applies it to profiles.defaults when that is where it sits' {
            script:Initialize-DarkFixture -ProfileScheme '' -Defaults ([pscustomobject]@{ colorScheme = 'mine-dark' })
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.ReapplyChild  | Should -Be 'mine-dark' -Because 'otherwise the target below measures nothing'
            $plan.ReapplyTarget | Should -Be 'defaults'
            Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $Target -eq 'defaults' }
        }

        It 'applies nothing, and says nothing, when no profile wears it' {
            script:Initialize-DarkFixture -ProfileScheme ''
            (Get-StyleDeletePlan -Name 'mine' -Target 'PS').BackgroundChildren | ForEach-Object Name |
                Should -Contain 'mine-dark' -Because 'otherwise this is not the case it names'
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.ReapplyChild | Should -BeNullOrEmpty
            $out = Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-String -Width 500
            $out | Should -Not -Match 'RE-APPLY'
            $out | Should -Match "'mine-dark' loses the background"
            Should -Invoke Apply-StyleDirect -Times 0 -Exactly
        }

        It 'applies again without a prompt when none was loaded' {
            [System.IO.File]::Delete($script:TStylesCurrent)
            script:Set-OlderRecord 'mine-dark'
            (Get-StyleDeletePlan -Name 'mine' -Target 'PS').ReapplyKeepPrompt | Should -BeTrue
            Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $KeepPrompt }
        }

        It 'applies nothing when the move fails' {
            (Get-StyleDeletePlan -Name 'mine' -Target 'PS').ReapplyChild | Should -Be 'mine-dark' `
                -Because 'otherwise the failed move below measures nothing'
            Mock Move-StyleDirectoryToTrash { throw 'locked' }
            Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null
            Should -Invoke Move-StyleDirectoryToTrash -Times 1 -Exactly
            Should -Invoke Apply-StyleDirect -Times 0 -Exactly
        }

        It 'applies nothing when the style in use shows no image from this folder' {
            [System.IO.File]::WriteAllBytes((Join-Path $script:darkDir 'background.png'), [byte[]](5, 6, 7))
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.ReapplyChild | Should -BeNullOrEmpty
            Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null
            Should -Invoke Apply-StyleDirect -Times 0 -Exactly
        }

        It 'applies nothing on a terminal whose settings do not name the image' {
            Mock Get-TerminalKind { 'Kitty' }
            (Get-StyleDeletePlan -Name 'mine').ReapplyChild | Should -BeNullOrEmpty
        }

        It 'applies it again in WezTerm outside per-tab mode' {
            Mock Get-TerminalKind { 'WezTerm' }
            Mock Test-WezTermPerTab { $false }
            Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-Null
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $StyleName -eq 'mine-dark' }
            Should -Invoke Write-WezTermTabModule -Times 0 -Exactly
        }

        It 'rewrites the tab module with the new-tab default unchanged' {
            Mock Get-TerminalKind { 'WezTerm' }
            Mock Test-WezTermPerTab { $true }
            Mock Get-WezTermTabRecord { 'mine-dark' }
            script:Set-OlderRecord 'eva' 'WezTerm'
            $out = Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-String -Width 500
            $out | Should -Match "UPDATE WezTerm's tab module now, because 'mine-dark' is this tab's style and its background changes"
            Should -Invoke Write-WezTermTabModule -Times 1 -Exactly -ParameterFilter { $DefaultStyle -eq 'eva' }
            Should -Invoke Apply-StyleDirect -Times 0 -Exactly
        }

        It 'says so when the tab module cannot be written' {
            Mock Get-TerminalKind { 'WezTerm' }
            Mock Test-WezTermPerTab { $true }
            Mock Get-WezTermTabRecord { 'mine-dark' }
            Mock Write-WezTermTabModule { 'failed' }
            Mock Get-WezTermModulePath { Join-Path $TestDrive 'terminalstyles.lua' }
            script:Set-OlderRecord 'eva' 'WezTerm'
            $out = Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-String -Width 500
            $out | Should -Match "Could not update WezTerm's module: "
            $out | Should -Match "Tabs wearing 'mine-dark' still point at its old background, now in the trash, until it is writable\."
            Should -Invoke Write-WezTermTabModule -Times 1 -Exactly
        }

        It 'writes the tab module once when the style being deleted is also the new-tab default' {
            Mock Get-TerminalKind { 'WezTerm' }
            Mock Test-WezTermPerTab { $true }
            Mock Get-WezTermTabRecord { 'mine-dark' }
            # The real one regenerates the module in per-tab mode: count that write.
            Mock Clear-NewTabDefault { Write-WezTermTabModule -DefaultStyle $null }
            Mock Get-WezTermModulePath { Join-Path $TestDrive 'terminalstyles.lua' }
            script:Set-OlderRecord 'mine' 'WezTerm'
            $plan = Get-StyleDeletePlan -Name 'mine'
            $plan.WasDefault  | Should -BeTrue -Because 'otherwise this is not the case it names'
            $plan.ReapplyChild | Should -Be 'mine-dark' -Because 'otherwise this is not the case it names'
            Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-Null
            Should -Invoke Write-WezTermTabModule -Times 1 -Exactly
        }

        It 'says the module could not be written once, and what that means for the child, when both reasons apply' {
            Mock Get-TerminalKind { 'WezTerm' }
            Mock Test-WezTermPerTab { $true }
            Mock Get-WezTermTabRecord { 'mine-dark' }
            Mock Clear-NewTabDefault { 'failed' }
            Mock Write-WezTermTabModule { 'failed' }
            Mock Get-WezTermModulePath { Join-Path $TestDrive 'terminalstyles.lua' }
            script:Set-OlderRecord 'mine' 'WezTerm'
            (Get-StyleDeletePlan -Name 'mine').WasDefault | Should -BeTrue -Because 'otherwise this is not the case it names'
            $out = Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-String -Width 500
            ([regex]::Matches($out, "Could not update WezTerm's module")).Count | Should -Be 1
            ([regex]::Matches($out, "Tabs wearing 'mine-dark' still point at its old background")).Count | Should -Be 1
        }

        It 'finds the profile that wears the child by the colorScheme its own theme.json sets' {
            script:Initialize-DarkFixture -ProfileScheme 'Dark Scheme'
            [System.IO.File]::WriteAllText((Join-Path $script:darkDir 'theme.json'), '{"colorScheme":"Dark Scheme"}')
            $text = [System.IO.File]::ReadAllText($script:fakeSettings) | ConvertFrom-Json
            $text.schemes = @([pscustomobject]@{ name = 'Dark Scheme' })
            [System.IO.File]::WriteAllText($script:fakeSettings, ($text | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
            script:Set-OlderRecord 'mine-dark'
            $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
            $plan.ReapplyChild | Should -Be 'mine-dark' -Because 'only the scheme its theme.json sets finds the profile'
            Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null
            Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $StyleName -eq 'mine-dark' -and $Target -eq 'PS' }
        }

        It 'tstyles help delete says the style in use is applied again' {
            $detail = (Get-TerminalStyleHelpData | Where-Object Name -eq 'delete').Detail -join ' '
            $detail | Should -Match 'On Windows Terminal and WezTerm, when the style in use was tuned\s+from this one and its background changes, it is applied again\.'
        }
    }
}


# The trash, read back.
#
# `tstyles delete` moves a style to .deleted/<name>-<timestamp> and says so, and
# that scrollback line was the last time the tool ever mentioned it. Nothing
# listed what was in there, nothing said how much of the window was left, and
# nothing put one back -- while the next delete of ANY style erased everything
# past seven days. Measured on 0.8.27 in a sandboxed data root: an entry aged to
# thirty days sat on disk through `tstyles list` and `tstyles current` without a
# word, `tstyles trash` and `tstyles restore` both answered "Unknown command or
# style", and the folder went only when an unrelated `tstyles delete` swept it.
#
# Recovery was documented (`tstyles help delete` said to move the folder back)
# and the store was bounded (every delete sweeps), so what was missing is
# narrower than "no undo": the state was invisible, and the one route back was a
# Move-Item the user had to compose from a path in scrollback.
Describe 'the trash can be read back, and a style put back' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData   = $script:TStylesDataRoot
            $script:savedModule = $script:TStylesModuleRoot
            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot   = $script:root
            $script:TStylesModuleRoot = $script:root
            Mock Invoke-StagedCopiesRefresh { 'skipped' }  # the module root is no checkout here; the real refresh would read the real rc files
            script:New-Style $script:root 'eva'  | Out-Null
            script:New-Style $script:root 'mine' -Tuned | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:root '.installed-files'), "styles/eva`n")
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
        }

        # Ages are written into the folder NAME, which is where the deletion
        # time lives -- a rename does not touch LastWriteTime, which is why
        # Get-StyleTrashTimestamp reads the name.
        function script:New-TrashAged([string]$Name, [int]$DaysAgo, [switch]$NoScheme) {
            $stamp = (Get-Date).AddDays(-$DaysAgo).ToString('yyyyMMdd-HHmmss', [cultureinfo]::InvariantCulture)
            $d = Join-Path (Get-StyleTrashRoot) "$Name-$stamp"
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            if (-not $NoScheme) {
                [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), '{"name":"' + $Name + '"}')
            }
            return $d
        }

        Context 'Get-StyleTrashEntry' {
            It 'dates a folder stamped in the Thai calendar by its LastWriteTime' {
                $thai = Join-Path (Get-StyleTrashRoot) 'gone-25691101-120000'
                New-Item -ItemType Directory -Path $thai -Force | Out-Null
                [System.IO.Directory]::SetLastWriteTime($thai, (Get-Date).AddDays(-30))

                $row = @(Get-StyleTrashEntry) | Where-Object Name -eq 'gone-25691101-120000'
                $row.Expired  | Should -BeTrue
                $row.DaysLeft | Should -BeLessThan 0
                @(Get-StyleTrashSweepTarget | ForEach-Object Name) | Should -Contain 'gone-25691101-120000'
            }

            It 'puts a newer deletion of the name first, ahead of a Thai-dated one' {
                $thai = Join-Path (Get-StyleTrashRoot) 'gone-25691101-120000'
                New-Item -ItemType Directory -Path $thai -Force | Out-Null
                [System.IO.Directory]::SetLastWriteTime($thai, (Get-Date).AddDays(-5))
                $newer = script:New-TrashAged -Name 'gone' -DaysAgo 1

                (@(Get-StyleTrashEntry | Where-Object StyleName -eq 'gone')[0]).Path | Should -Be $newer `
                    -Because 'tstyles restore takes the first match, newest first'
            }

            It 'says what is in there, when it went, and how long it has left' {
                script:New-TrashAged -Name 'fresh'  -DaysAgo 2  | Out-Null
                script:New-TrashAged -Name 'stale'  -DaysAgo 30 | Out-Null

                $rows = @(Get-StyleTrashEntry)
                @($rows | ForEach-Object StyleName) | Should -Be @('fresh', 'stale') `
                    -Because 'newest deletion first, which is the order restore resolves in'

                $fresh = $rows | Where-Object StyleName -eq 'fresh'
                $stale = $rows | Where-Object StyleName -eq 'stale'

                $fresh.Expired  | Should -BeFalse
                $fresh.DaysLeft | Should -Be 5 -Because '7 days minus the 2 it has served'
                $stale.Expired  | Should -BeTrue
                $stale.DaysLeft | Should -BeLessThan 0 `
                    -Because 'the sign is what tells an entry with time left from one living on borrowed time'
            }

            It 'strips the stamp, and keeps digits the style name owns' {
                script:New-TrashAged -Name 'solarized-2024' -DaysAgo 1 | Out-Null
                $row = @(Get-StyleTrashEntry)[0]
                $row.StyleName | Should -Be 'solarized-2024'
                $row.Name      | Should -Match '^solarized-2024-\d{8}-\d{6}$'
            }

            It 'says whether the name is free to restore into' {
                # 'mine' is a live style in this fixture; 'gone' is not.
                script:New-TrashAged -Name 'mine' -DaysAgo 1 | Out-Null
                script:New-TrashAged -Name 'gone' -DaysAgo 1 | Out-Null
                $rows = @(Get-StyleTrashEntry)
                ($rows | Where-Object StyleName -eq 'mine').NameFree | Should -BeFalse
                ($rows | Where-Object StyleName -eq 'gone').NameFree | Should -BeTrue
            }

            It 'reads without erasing, and returns empty when nothing was ever deleted' {
                @(Get-StyleTrashEntry).Count | Should -Be 0
                $d = script:New-TrashAged -Name 'precious' -DaysAgo 99
                Get-StyleTrashEntry | Out-Null
                [System.IO.Directory]::Exists($d) | Should -BeTrue
            }

            It 'decides the window in ONE place: the sweep is a filter over it' {
                # Two answers to "is this past the window" is the shape most of
                # this file's defects take. The listing the user reads and the
                # erasure the next delete performs must not each own a copy.
                script:New-TrashAged -Name 'fresh' -DaysAgo 2  | Out-Null
                script:New-TrashAged -Name 'stale' -DaysAgo 30 | Out-Null

                $expired = @(Get-StyleTrashEntry | Where-Object Expired | ForEach-Object Name)
                $swept   = @(Get-StyleTrashSweepTarget | ForEach-Object Name)
                $swept | Should -Be $expired
                $swept.Count | Should -Be 1 -Because 'otherwise this compares two empty lists'
            }
        }

        Context 'tstyles trash' {
            It 'names an expired entry as what the next delete erases' {
                script:New-TrashAged -Name 'precious' -DaysAgo 30 | Out-Null
                $out = Invoke-TerminalStyle -Arg 'trash' 6>&1 | Out-String

                $out | Should -Match 'precious'
                $out | Should -Match 'EXPIRED'
                $out | Should -Match 'tstyles restore <name>' `
                    -Because 'a listing you cannot act on is the state this command exists to end'
            }

            It 'erases nothing itself' {
                $d = script:New-TrashAged -Name 'precious' -DaysAgo 30
                Invoke-TerminalStyle -Arg 'trash' 6>&1 | Out-Null
                [System.IO.Directory]::Exists($d) | Should -BeTrue `
                    -Because 'the erasure keeps the one consent screen it has, which is the delete plan'
            }

            It 'says so when there is nothing in there' {
                $out = Invoke-TerminalStyle -Arg 'trash' 6>&1 | Out-String
                $out | Should -Match 'trash is empty'
            }
        }

        Context 'tstyles restore' {
            It 'puts the folder back under the plain name, stamp and all removed' {
                $trashed = script:New-TrashAged -Name 'gone' -DaysAgo 2
                $status = Invoke-TerminalStyleRestore -Name 'gone' 6>$null
                $status | Should -Be 'restored'

                Get-StyleDir -StyleName 'gone' | Should -Not -BeNullOrEmpty
                (Get-StyleDir -StyleName 'gone') | Should -Be (Join-Path (Join-Path $script:root 'styles') 'gone')
                [System.IO.Directory]::Exists($trashed) | Should -BeFalse

                # The one thing that would silently produce a style nothing can
                # look up: the stamped name landing under styles/.
                @(Get-ChildItem -LiteralPath (Join-Path $script:root 'styles') -Directory |
                    ForEach-Object Name | Where-Object { $_ -match '-\d{8}-\d{6}$' }) |
                    Should -BeNullOrEmpty
            }

            It 'refuses an occupied name, moves nothing, and returns a status rather than a boolean' {
                # 'mine' is live. The folder standing there is a style the user
                # has since made; nothing consented to spending it.
                $marker = Join-Path (Get-StyleDir -StyleName 'mine') 'marker.txt'
                [System.IO.File]::WriteAllText($marker, 'the live one')
                $trashed = script:New-TrashAged -Name 'mine' -DaysAgo 2

                $status = Invoke-TerminalStyleRestore -Name 'mine' 6>$null

                $status | Should -Be 'taken'
                $status | Should -BeOfType [string] `
                    -Because '"it refused" and "it failed" must not become the same answer'
                [System.IO.File]::ReadAllText($marker) | Should -Be 'the live one'
                [System.IO.Directory]::Exists($trashed) | Should -BeTrue `
                    -Because 'a refusal that moved the folder anyway would be the worst of both'
            }

            It 'answers none for a name that is not in the trash' {
                $status = Invoke-TerminalStyleRestore -Name 'nothing-here' 6>$null
                $status | Should -Be 'none'
            }

            It 'lists the trash when given no name' {
                script:New-TrashAged -Name 'gone' -DaysAgo 1 | Out-Null
                $out = Invoke-TerminalStyleRestore -Name '' 6>&1 | Out-String
                $out | Should -Match 'gone'
                $out | Should -Match 'Deleted styles'
            }

            It 'takes the newest copy when a name was deleted twice' {
                $old = script:New-TrashAged -Name 'twice' -DaysAgo 5
                $new = script:New-TrashAged -Name 'twice' -DaysAgo 1
                [System.IO.File]::WriteAllText((Join-Path $new 'which.txt'), 'newest')

                Invoke-TerminalStyleRestore -Name 'twice' 6>&1 | Out-Null

                $dest = Join-Path (Join-Path $script:root 'styles') 'twice'
                [System.IO.File]::ReadAllText((Join-Path $dest 'which.txt')) | Should -Be 'newest'
                [System.IO.Directory]::Exists($old) | Should -BeTrue `
                    -Because 'the older copy is still in the trash, with its own window'
            }

            It 'says out loud when what it restored is not a style the tool can show' {
                # A folder with no scheme.json restores to something Get-StyleDir
                # cannot resolve. "Restored" and nothing else would be a claim
                # `tstyles list` immediately contradicts.
                script:New-TrashAged -Name 'husk' -DaysAgo 1 -NoScheme | Out-Null
                $out = Invoke-TerminalStyleRestore -Name 'husk' 6>&1 | Out-String
                $out | Should -Match 'Restored husk'
                $out | Should -Match 'no scheme\.json'
            }
        }

        Context 'the delete says how to undo itself' {
            It 'names the restore command on the success line and on the plan' {
                # The route back was documented in `tstyles help delete` and
                # printed nowhere the user was actually standing.
                $out = Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-String
                $out | Should -Match 'tstyles restore mine' `
                    -Because 'the undo belongs on the screen that performs the thing being undone'
            }

            It 'still tells the truth about what the delete erases' {
                # The line that changed here is the one scoped to THIS style;
                # the ERASE lines above it are a different claim and must survive.
                script:New-TrashAged -Name 'precious' -DaysAgo 30 | Out-Null
                $out = Show-StyleDeletePlan -Plan (Get-StyleDeletePlan -Name 'mine') 6>&1 | Out-String
                $out | Should -Match '- ERASE precious-'
                $out | Should -Match "Nothing of 'mine' is erased"
            }

            It 'says the copy being deleted now is kept when an older copy of the name is erased' {
                script:New-TrashAged -Name 'mine' -DaysAgo 30 | Out-Null
                $plan = Get-StyleDeletePlan -Name 'mine'
                $plan.ErasesOwnCopy | Should -BeTrue
                $out = Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500
                $out | Should -Match '- ERASE mine-\d{8}-\d{6}, deleted over'
                $out | Should -Match "The 'mine' you are deleting now is not erased: tstyles restore mine puts it back\."
                $out | Should -Not -Match "Nothing of 'mine' is erased"
            }

            It 'keeps the usual closing line when only other names are erased' {
                script:New-TrashAged -Name 'precious' -DaysAgo 30 | Out-Null
                script:New-TrashAged -Name 'mine' -DaysAgo 2 | Out-Null   # inside the window: not erased
                $plan = Get-StyleDeletePlan -Name 'mine'
                $plan.ErasesOwnCopy | Should -BeFalse
                (Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500) |
                    Should -Match "Nothing of 'mine' is erased: tstyles restore mine puts it back\."
            }
        }
    }
}

Describe 'the containment proof in front of the move and the recursive delete' {
    # THE GAP THIS FILLS. Test-PathIsStyleDirChild is what stands between a
    # composed path and a Move-Item plus a Remove-Item -Recurse -Force, and
    # nothing exercised it: replacing its whole body with `return $true` and
    # running the suite left 1805 of 1805 real tests green. Nothing asserted on
    # Get-StyleDeletePlan's 'outside' Reason either, nor on
    # Move-StyleDirectoryToTrash's 'Refusing to move' throw.
    #
    # It was also the only one of the three guards in this codebase that THREW
    # instead of answering: `-Path ''` and `-Path $null` came back
    # "Cannot bind argument to parameter 'Path' because it is an empty string"
    # from the parameter binder, before a line of the guard ran. Its two
    # siblings, Test-StyleNameIsSingleSegment and Test-StyleNameValid, both
    # carry [AllowEmptyString()][AllowNull()] and both document "never throws".
    #
    # Driven directly rather than through `Get-StyleDeletePlan -Name`: the
    # 'outside' arm is unreachable that way today (Get-StyleOrigin answers
    # 'bundled' first for anything outside the user root, and Get-StyleDir
    # cannot compose a grandchild), so a test aimed at it would be measuring
    # nothing.
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData = $script:TStylesDataRoot
            $script:root      = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesDataRoot = $script:root
            $script:userStyles = Join-Path $script:root 'styles'
            New-Item -ItemType Directory -Path (Join-Path $script:userStyles 'eva') -Force | Out-Null
        }
        AfterEach { $script:TStylesDataRoot = $script:savedData }

        It 'answers an empty or a null path rather than throwing at the binder' {
            # The before-state of both rows is an exception, not $false -- and a
            # guard that throws on the input it exists to reject is not a guard.
            Test-PathIsStyleDirChild -Path ''    | Should -BeFalse
            Test-PathIsStyleDirChild -Path $null | Should -BeFalse
            Test-PathIsStyleDirChild -Path '   ' | Should -BeFalse
        }

        It 'admits a direct child of the styles root and nothing else' {
            $sep   = [System.IO.Path]::DirectorySeparatorChar
            $child = Join-Path $script:userStyles 'eva'

            Test-PathIsStyleDirChild -Path $child          | Should -BeTrue
            Test-PathIsStyleDirChild -Path ($child + $sep) | Should -BeTrue `
                -Because 'a trailing separator does not make it a different directory'

            # The root is not a child of itself: answering $true here would put
            # the whole styles directory in front of the move.
            Test-PathIsStyleDirChild -Path $script:userStyles            | Should -BeFalse
            Test-PathIsStyleDirChild -Path ($script:userStyles + $sep)   | Should -BeFalse

            # Deeper than one segment: the trash sweep and the move both name a
            # style directory, never something inside one.
            Test-PathIsStyleDirChild -Path (Join-Path $child 'nested')   | Should -BeFalse

            # Composed paths that LOOK contained. `tstyles tune ../styles/eva`
            # deleted a real style exactly this way.
            Test-PathIsStyleDirChild -Path (Join-Path $script:userStyles '..' | Join-Path -ChildPath 'eva') |
                Should -BeFalse -Because '<root>/../eva is outside the styles root'
            Test-PathIsStyleDirChild -Path (Join-Path $child '..') |
                Should -BeFalse -Because '<root>/eva/.. is the root itself'
            # ...and one that looks like it escapes and does not: normalised
            # first, then compared, so this really is the direct child.
            Test-PathIsStyleDirChild -Path (Join-Path (Join-Path $script:userStyles '..') 'styles' | Join-Path -ChildPath 'eva') |
                Should -BeTrue

            # A character-prefix SIBLING of the root. StartsWith with no
            # separator boundary admits it -- the same defect the prompt halves
            # had against $HOME, where a sibling rendered as "~Xtra".
            Test-PathIsStyleDirChild -Path (Join-Path ($script:userStyles + 'X') 'eva') |
                Should -BeFalse -Because '<root>X is not <root>'

            # Not a path at all: resolved against the process directory, which
            # is never the sandboxed styles root.
            Test-PathIsStyleDirChild -Path 'eva' | Should -BeFalse
        }

        It 'refuses to move a directory that is not a style directory, and sweeps nothing when it does' {
            # The assertion that would have gone red in the stub run above.
            # Move-StyleDirectoryToTrash re-proves containment at the moment of
            # the move, and the reversible step runs FIRST on purpose: a refused
            # move must not erase expired trash on its way out.
            $outside = Join-Path $script:root 'not-a-style'
            New-Item -ItemType Directory -Path $outside -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $outside 'keep.txt'), 'the user''s own file')

            $expired = Join-Path (Get-StyleTrashRoot) 'old-20200101-000000'
            New-Item -ItemType Directory -Path $expired -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $expired 'scheme.json'), '{"name":"old"}')

            $plan = [pscustomobject]@{
                Name         = 'not-a-style'
                Dir          = $outside
                TrashPath    = (Join-Path (Get-StyleTrashRoot) 'not-a-style-20260101-000000')
                SweepTargets = @(Get-Item -LiteralPath $expired -Force)
            }

            { Move-StyleDirectoryToTrash -Plan $plan } |
                Should -Throw -ExpectedMessage '*Refusing to move*'

            Test-Path -LiteralPath $outside | Should -BeTrue `
                -Because 'a directory outside the styles root must be left where it is'
            Test-Path -LiteralPath (Join-Path $outside 'keep.txt') | Should -BeTrue
            Test-Path -LiteralPath $expired | Should -BeTrue `
                -Because 'a move that did not happen erases nothing'
        }

        It 'lets a real style directory through' {
            # The other half: the guard must not refuse the case it exists to
            # permit, or the whole command is dead and this file would not
            # notice.
            $mine = Join-Path $script:userStyles 'mine'
            New-Item -ItemType Directory -Path $mine -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $mine 'scheme.json'), '{"name":"mine"}')

            $plan = [pscustomobject]@{
                Name         = 'mine'
                Dir          = $mine
                TrashPath    = (Join-Path (Get-StyleTrashRoot) 'mine-20260101-000000')
                SweepTargets = @()
            }
            Move-StyleDirectoryToTrash -Plan $plan
            Test-Path -LiteralPath $mine | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $plan.TrashPath 'scheme.json') | Should -BeTrue
        }
    }
}

# In WezTerm per-tab mode "the active style" is two things: what THIS tab wears
# (what delete's reset / re-apply is keyed on, as `tstyles reset` and apply act
# on this tab plus new tabs) and what NEW tabs open in (the global record and
# the module's default). Deleting the style new tabs open in, from a tab that
# wears another one, used to reconcile nothing: the record and the module
# default went on naming a style that no longer existed.
Describe 'delete in a WezTerm tab reconciles the new-tab default' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData    = $script:TStylesDataRoot
            $script:savedModule  = $script:TStylesModuleRoot
            $script:savedCurrent = $script:TStylesCurrent

            $script:caseRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:dataRoot = Join-Path $script:caseRoot 'data'
            $script:modRoot  = Join-Path $script:caseRoot 'mod'
            $enc = [System.Text.UTF8Encoding]::new($false)
            foreach ($d in 'eva', 'tabby', 'mine') {
                $p = Join-Path $script:dataRoot "styles/$d"
                New-Item -ItemType Directory -Path $p -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $p 'scheme.json'), '{}', $enc)
            }
            New-Item -ItemType Directory -Path (Join-Path $script:modRoot 'styles/eva') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:modRoot 'styles/eva/scheme.json'), '{}', $enc)
            foreach ($d in 'tabby', 'mine') {
                [System.IO.File]::WriteAllText((Join-Path $script:dataRoot "styles/$d/tune.json"), '{"base":"eva"}', $enc)
            }
            [System.IO.File]::WriteAllText((Join-Path $script:dataRoot '.installed-files'), "styles/eva`n", $enc)
            $script:TStylesDataRoot   = $script:dataRoot
            $script:TStylesModuleRoot = $script:modRoot
            $script:TStylesCurrent    = Join-Path $script:dataRoot 'current-style.ps1'

            $script:modCalls = [System.Collections.Generic.List[string]]::new()
            $script:tagCalls = [System.Collections.Generic.List[string]]::new()
            $script:tabRec   = 'tabby'
            Mock Get-TerminalKind             { 'WezTerm' }
            Mock Test-WezTermPerTab           { $true }
            Mock Get-WezTermTabRecord         { $script:tabRec }
            Mock Get-WezTermModulePath        { Join-Path $script:dataRoot 'terminalstyles.lua' }
            Mock Write-HostOscPacket          { $true }
            Mock Show-UpdateNoticeIfAvailable {}
            Mock Test-InteractiveConsole      { $false }
            Mock Write-WezTermTabModule       { $script:modCalls.Add("default=$DefaultStyle"); 'written' }
            Mock Invoke-WezTermTabTag         { $script:tagCalls.Add("tag=$Value reset=$($WithReset.IsPresent)"); 'painted' }
            Mock Set-WezTermTabRecord         { 'ok' }
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
            $script:TStylesCurrent    = $script:savedCurrent
        }

        It 'a: deleting the style this tab wears resets the tab and the new-tab default' {
            $script:tabRec = 'mine'
            Set-CurrentStyleRecord -StyleName 'tabby' -Kind 'WezTerm'
            $out = Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-String -Width 500
            $out | Should -Match 'RESET this WezTerm tab to your own look, and new tabs open unstyled'
            $script:tagCalls | Should -Contain 'tag=/unstyled reset=True'
            $script:modCalls | Should -Contain 'default='
            Get-CurrentStyleRecord | Should -BeNullOrEmpty
        }

        It 'b: deleting the new-tab default from another tab clears only the default' {
            Set-CurrentStyleRecord -StyleName 'mine' -Kind 'WezTerm'
            [System.IO.File]::WriteAllText($script:TStylesCurrent, '# some prompt')
            $out = Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-String -Width 500
            $out | Should -Match "New WezTerm tabs will open unstyled, because 'mine' is the style they open in; this tab keeps its own style"
            $out | Should -Not -Match 'RESET this WezTerm tab'
            Get-CurrentStyleRecord | Should -BeNullOrEmpty
            Test-Path -LiteralPath $script:TStylesCurrent | Should -BeFalse
            @($script:modCalls) | Should -Be @('default=')
            @($script:tagCalls).Count | Should -Be 0 -Because 'this tab keeps its style'
            Should -Invoke Write-HostOscPacket -Times 0 -Exactly
        }

        It 'b-reveal: deleting a shadowing default only refreshes the module default' {
            New-Item -ItemType Directory -Path (Join-Path $script:modRoot 'styles/mine') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:modRoot 'styles/mine/scheme.json'), '{}')
            Set-CurrentStyleRecord -StyleName 'mine' -Kind 'WezTerm'
            [System.IO.File]::WriteAllText($script:TStylesCurrent, '# some prompt')
            $plan = Get-StyleDeletePlan -Name 'mine'
            $plan.RevealDir | Should -Not -BeNullOrEmpty -Because 'otherwise this is the not-revealed case'
            $out = Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-String -Width 500
            $out | Should -Match "New WezTerm tabs will open in the bundled 'mine' instead of yours"
            @($script:modCalls) | Should -Be @('default=mine')
            (Get-CurrentStyleRecord).name | Should -Be 'mine'
            Test-Path -LiteralPath $script:TStylesCurrent | Should -BeTrue
            @($script:tagCalls).Count | Should -Be 0
            Should -Invoke Write-HostOscPacket -Times 0 -Exactly
        }

        It 'c: neither this tab nor the default wears it: nothing is reconciled' {
            Set-CurrentStyleRecord -StyleName 'tabby' -Kind 'WezTerm'
            $out = Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-String -Width 500
            $out | Should -Not -Match 'New WezTerm tabs'
            $out | Should -Not -Match 'RESET'
            @($script:modCalls).Count | Should -Be 0
            @($script:tagCalls).Count | Should -Be 0
            (Get-CurrentStyleRecord).name | Should -Be 'tabby'
        }

        It 'd: Reset-StyleNonWT hands the new-tab default to Clear-NewTabDefault' {
            Mock Clear-NewTabDefault { 'cleared' }
            Reset-StyleNonWT 6>&1 | Out-Null
            Should -Invoke Clear-NewTabDefault -Times 1 -Exactly
        }

        It 'e: off per-tab, deleting the global style resets exactly as before' {
            Mock Test-WezTermPerTab { $false }
            Mock Get-TerminalKind   { 'WezTerm' }
            Set-CurrentStyleRecord -StyleName 'mine' -Kind 'WezTerm'
            $out = Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-String -Width 500
            $out | Should -Match "RESET the terminal to its unstyled default, because 'mine' is active"
            $out | Should -Not -Match 'WezTerm tab'
            Should -Invoke Write-WezTermTabModule -Times 0 -Exactly
            Should -Invoke Invoke-WezTermTabTag -Times 0 -Exactly
            Get-CurrentStyleRecord | Should -BeNullOrEmpty
        }
    }
}
