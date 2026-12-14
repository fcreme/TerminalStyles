#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
# Pester 5 tests for install.ps1 hardening. The installer is dot-sourced
# with $TStylesInstallNoRun = $true so its functions load WITHOUT running
# the download/install flow -- mirrors apply.ps1's $TStylesApplyNoRun seam.

Describe 'install.ps1 test seam' {
    BeforeAll {
        $script:installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
        $TStylesInstallNoRun = $true
        . $script:installPath   # if the guard fails, this would attempt a network download
    }

    It 'loads functions without running the installer' {
        Get-Command Get-ShellInfo            -CommandType Function -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
        Get-Command Register-LoaderInProfile -CommandType Function -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
        Get-Command Resolve-ExecutionPolicy  -CommandType Function -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }
}

Describe 'Assert-ValidArchive' {
    BeforeAll {
        $script:installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
        $TStylesInstallNoRun = $true
        . $script:installPath
        Add-Type -AssemblyName System.IO.Compression.FileSystem

        function script:New-ZipFrom {
            param([string[]]$Entries, [string]$ZipPath)
            $src = Join-Path $TestDrive ('src-' + [guid]::NewGuid().Guid.Substring(0,8))
            foreach ($e in $Entries) {
                $full = Join-Path $src $e
                New-Item -ItemType Directory -Force -Path (Split-Path $full -Parent) | Out-Null
                Set-Content -LiteralPath $full -Value 'x' -NoNewline
            }
            [System.IO.Compression.ZipFile]::CreateFromDirectory($src, $ZipPath)
        }
    }

    It 'passes for a valid archive containing the manifest' {
        $zip = Join-Path $TestDrive 'good.zip'
        New-ZipFrom -Entries @('TerminalStyles-main/TerminalStyles.psd1') -ZipPath $zip
        { Assert-ValidArchive -Path $zip } | Should -Not -Throw
    }

    It 'throws for a zero-byte file' {
        $empty = Join-Path $TestDrive 'empty.zip'
        New-Item -ItemType File -Path $empty | Out-Null
        { Assert-ValidArchive -Path $empty } | Should -Throw -ExpectedMessage '*empty*'
    }

    It 'throws for a non-ZIP file' {
        $bogus = Join-Path $TestDrive 'bogus.zip'
        Set-Content -LiteralPath $bogus -Value '<html>404: Not Found</html>'
        { Assert-ValidArchive -Path $bogus } | Should -Throw -ExpectedMessage '*not a valid ZIP*'
    }

    It 'throws for a ZIP without the module manifest' {
        $zip = Join-Path $TestDrive 'nomanifest.zip'
        New-ZipFrom -Entries @('TerminalStyles-main/README.md') -ZipPath $zip
        { Assert-ValidArchive -Path $zip } | Should -Throw -ExpectedMessage '*does not look like TerminalStyles*'
    }
}

Describe 'Assert-InstallLanded' {
    BeforeAll {
        $script:installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
        $TStylesInstallNoRun = $true
        . $script:installPath
    }

    It 'passes when the manifest is present' {
        $dir = Join-Path $TestDrive 'landed'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        Set-Content -LiteralPath (Join-Path $dir 'TerminalStyles.psd1') -Value '@{}'
        { Assert-InstallLanded -InstallDir $dir } | Should -Not -Throw
    }

    It 'throws when the manifest is missing (nested/broken install)' {
        $dir = Join-Path $TestDrive 'broken'
        New-Item -ItemType Directory -Force -Path (Join-Path $dir 'TerminalStyles-main') | Out-Null
        { Assert-InstallLanded -InstallDir $dir } | Should -Throw -ExpectedMessage '*did not complete*'
    }
}

Describe 'Write-TextFileAtomic' {
    BeforeAll {
        $script:installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
        $TStylesInstallNoRun = $true
        . $script:installPath
        $script:enc = [System.Text.UTF8Encoding]::new($false)
    }

    It 'writes the exact content to a new file' {
        $p = Join-Path $TestDrive 'new.txt'
        Write-TextFileAtomic -Path $p -Content "hello`r`nworld"
        [System.IO.File]::ReadAllText($p, $script:enc) | Should -Be "hello`r`nworld"
    }

    It 'writes UTF-8 with no BOM' {
        $p = Join-Path $TestDrive 'nobom.txt'
        Write-TextFileAtomic -Path $p -Content 'abc'
        $bytes = [System.IO.File]::ReadAllBytes($p)
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse
    }

    It 'overwrites an existing file' {
        $p = Join-Path $TestDrive 'over.txt'
        Set-Content -LiteralPath $p -Value 'old'
        Write-TextFileAtomic -Path $p -Content 'new'
        [System.IO.File]::ReadAllText($p, $script:enc) | Should -Be 'new'
    }

    It 'leaves no temp file behind' {
        $dir = Join-Path $TestDrive 'tmpcheck'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $p = Join-Path $dir 'f.txt'
        Write-TextFileAtomic -Path $p -Content 'data'
        @(Get-ChildItem -LiteralPath $dir -Filter '*.tmp-*' -Force).Count | Should -Be 0
    }

    Context 'the destination cannot be written at all' {
        # Existing coverage stopped at the success path. The failure path is
        # where the temp file was left behind: the catch printed "atomic write
        # unavailable on this volume", called WriteAllText, and THEN removed the
        # temp -- as a trailing statement, not in a finally. When the direct
        # write also fails (a read-only $PROFILE, a cloud-synced placeholder,
        # the exact state lib/update.ps1:412 names out loud) the exception
        # escaped past that line and `.<profile>.tmp-<guid>` stayed beside the
        # user's $PROFILE, with a fresh GUID per call so re-running the
        # installer piled them up. Measured with `chflags uchg` on a real
        # profile: 1 orphan after the first attempt, 2 after the second.
        # lib/wtsettings.ps1's Write-SettingsAtomic is the same shape and was
        # fixed for exactly this; this copy never was.
        #
        # A DIRECTORY at the destination forces both halves to fail on every
        # platform and both engines, with no privileges and no filesystem
        # flags: Test-Path says the path exists, File.Replace refuses it, and
        # File.WriteAllText refuses it too. The temp sibling is still created
        # first, because its parent is writable -- which is the whole point.
        BeforeEach {
            $script:leakDir = Join-Path $TestDrive ('leak-' + [guid]::NewGuid().Guid.Substring(0,8))
            New-Item -ItemType Directory -Force -Path $script:leakDir | Out-Null
            $script:leakTarget = Join-Path $script:leakDir 'Microsoft.PowerShell_profile.ps1'
            New-Item -ItemType Directory -Force -Path $script:leakTarget | Out-Null
        }

        It 'leaves no temp file beside an unwritable target' {
            try { Write-TextFileAtomic -Path $script:leakTarget -Content 'x' } catch { }
            try { Write-TextFileAtomic -Path $script:leakTarget -Content 'x' } catch { }
            # -Force, and PSIsContainer filtered out: the temp name starts with
            # a dot, so without -Force this counts nothing on Unix and passes
            # while measuring nothing.
            @(Get-ChildItem -LiteralPath $script:leakDir -Filter '*.tmp-*' -Force |
                Where-Object { -not $_.PSIsContainer }).Count |
                Should -Be 0 -Because 'two failed attempts must not leave two temp files in the user''s profile directory'
        }

        It 'blames the permissions it can see, not the volume it cannot' {
            # The message is a claim. "atomic write unavailable on this volume"
            # was printed BEFORE the write it describes, so it was printed on a
            # run where nothing was written at all -- and the next line then
            # died with a raw .NET "Access to the path ... is denied", which is
            # the diagnosis lib/update.ps1 turns into an instruction for the
            # very same file.
            $err = $null
            try { Write-TextFileAtomic -Path $script:leakTarget -Content 'x' } catch { $err = $_ }
            $err | Should -Not -BeNullOrEmpty -Because 'an unwritable destination has to be reported'
            "$err" | Should -Match "permissions" `
                -Because 'the failure must carry the same guidance the module half prints'
            "$err" | Should -Not -Match 'atomic write unavailable' `
                -Because 'the volume is not what refused the write'
        }
    }

    Context 'the destination is a symlink into a dotfiles repo' {
        # File.Replace operates on the LINK: it swapped a $PROFILE symlinked
        # into stow / chezmoi / nix home-manager for a regular file, orphaning
        # the repo copy. Nothing is lost on either side, which is what made it
        # silent -- the repo simply stops governing the profile, and the next
        # `chezmoi apply` / `home-manager switch` / `stow -R` conflicts on an
        # unexpected regular file or overwrites it, taking the loader with it.
        # Every other writer of a user-owned file in this repo is a plain
        # WriteAllText and follows the link; this was the lone outlier.
        BeforeEach {
            $script:sl = Join-Path $TestDrive ('sl-' + [guid]::NewGuid().Guid.Substring(0,8))
            New-Item -ItemType Directory -Force -Path (Join-Path $script:sl 'dotfiles') | Out-Null
            New-Item -ItemType Directory -Force -Path (Join-Path $script:sl 'home')     | Out-Null
            $script:slReal = Join-Path $script:sl 'dotfiles/powershell_profile.ps1'
            $script:slLink = Join-Path $script:sl 'home/Microsoft.PowerShell_profile.ps1'
            [System.IO.File]::WriteAllText($script:slReal,
                "# managed by my dotfiles repo`r`nSet-Alias ll Get-ChildItem`r`n",
                [System.Text.UTF8Encoding]::new($false))
            $script:slMade = $false
            try {
                New-Item -ItemType SymbolicLink -Path $script:slLink -Target $script:slReal -ErrorAction Stop | Out-Null
                $script:slMade = $true
            } catch { $script:slMade = $false }
        }

        It 'writes THROUGH a symlinked $PROFILE instead of replacing the link' {
            if (-not $script:slMade) {
                # Windows without Developer Mode or an elevated account cannot
                # create one. Skipped at RUN time, not with -Skip:, which is
                # evaluated at discovery and would never see this flag.
                Set-ItResult -Skipped -Because 'this platform or account cannot create symlinks'
                return
            }
            Write-TextFileAtomic -Path $script:slLink -Content 'LOADER-BLOCK'

            # -Force on Get-Item is load-bearing: without it a dotfile-shaped
            # path answers nothing on Unix and both sides compare $null.
            (Get-Item -LiteralPath $script:slLink -Force).LinkType |
                Should -Be 'SymbolicLink' -Because 'the link must survive the write'
            [System.IO.File]::ReadAllText($script:slReal, $script:enc) |
                Should -Be 'LOADER-BLOCK' -Because 'the dotfiles copy is what the link points at'
        }

        It 'still swaps atomically when the destination is a real file' {
            # The guard must not have turned the atomic replace off everywhere.
            # A hard link observes the difference: an atomic Replace swaps in a
            # brand-new file, so the original -- still reachable through the
            # second name -- keeps its OLD bytes. (PowerShell reports LinkType
            # 'HardLink' here, which is why the symlink test above is spelled
            # -eq 'SymbolicLink' and not "LinkType says anything".)
            $f    = Join-Path $script:sl 'plain.txt'
            $hard = Join-Path $script:sl 'plain.hardlink.txt'
            [System.IO.File]::WriteAllText($f, 'OLD', $script:enc)
            $made = $true
            try { New-Item -ItemType HardLink -Path $hard -Target $f -ErrorAction Stop | Out-Null }
            catch { $made = $false }
            if (-not $made) {
                Set-ItResult -Skipped -Because 'this platform or account cannot create hard links'
                return
            }
            Write-TextFileAtomic -Path $f -Content 'NEW'
            [System.IO.File]::ReadAllText($f, $script:enc)    | Should -Be 'NEW'
            [System.IO.File]::ReadAllText($hard, $script:enc) | Should -Be 'OLD'
        }
    }

    Context 'the destination''s own permissions' {
        # On macOS and Linux [System.IO.File]::Replace is a bare rename(2): the
        # file left in place is the temp, created 0666 less the umask, and the
        # rename asks only the DIRECTORY. So a private $PROFILE came back 0644
        # and a read-only one was rewritten and left writable, where
        # `tstyles register` refuses the same file.
        It 'refuses a $PROFILE it cannot write, as tstyles register does, and leaves it as it was' {
            $dir = Join-Path $TestDrive ('iro-' + [guid]::NewGuid().Guid.Substring(0,8))
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $p = Join-Path $dir 'Microsoft.PowerShell_profile.ps1'
            [System.IO.File]::WriteAllText($p, "# mine`r`n", $script:enc)
            (Get-Item -LiteralPath $p -Force).IsReadOnly = $true
            try {
                $locked = $false
                try { [System.IO.File]::Open($p, 'Open', 'Write', 'ReadWrite').Dispose() } catch { $locked = $true }
                if (-not $locked) {
                    Set-ItResult -Skipped -Because 'this account writes through a read-only file (root)'
                    return
                }

                $err = $null
                try { Write-TextFileAtomic -Path $p -Content 'NEW' } catch { $err = $_ }

                $err | Should -Not -BeNullOrEmpty
                "$err" | Should -Match 'permissions'
                "$err" | Should -Match ([regex]::Escape($p))
                [System.IO.File]::ReadAllText($p, $script:enc) | Should -BeExactly "# mine`r`n"
                (Get-Item -LiteralPath $p -Force).IsReadOnly | Should -BeTrue
                @(Get-ChildItem -LiteralPath $dir -Force).Count | Should -Be 1 -Because 'no temp of any name is left beside it'
            } finally {
                (Get-Item -LiteralPath $p -Force).IsReadOnly = $false
            }
        }

        It 'keeps a private $PROFILE private, through a real swap' {
            if ($PSVersionTable.PSVersion.Major -lt 6 -or $IsWindows) {
                Set-ItResult -Skipped -Because 'Windows has no mode bits for this to keep; ReplaceFile keeps the DACL'
                return
            }
            if (-not ([System.IO.File] | Get-Member -Static -Name GetUnixFileMode)) {
                Set-ItResult -Skipped -Because 'needs .NET 7 to read a mode'
                return
            }
            $dir = Join-Path $TestDrive ('imode-' + [guid]::NewGuid().Guid.Substring(0,8))
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $probe = Join-Path $dir 'probe'
            [System.IO.File]::WriteAllText($probe, 'x', $script:enc)
            $probeMode = [Convert]::ToString([int][System.IO.File]::GetUnixFileMode($probe), 8)
            Remove-Item -LiteralPath $probe -Force
            if ($probeMode -eq '600') {
                Set-ItResult -Skipped -Because 'umask 077: a lost mode would not show'
                return
            }

            $p = Join-Path $dir 'Microsoft.PowerShell_profile.ps1'
            [System.IO.File]::WriteAllText($p, 'OLD', $script:enc)
            [System.IO.File]::SetUnixFileMode($p, [Convert]::ToInt32('600', 8))
            $hard = Join-Path $dir 'profile.hardlink.ps1'
            try { New-Item -ItemType HardLink -Path $hard -Target $p -ErrorAction Stop | Out-Null }
            catch {
                Set-ItResult -Skipped -Because 'this filesystem cannot make a hard link'
                return
            }

            Write-TextFileAtomic -Path $p -Content 'NEW'

            [System.IO.File]::ReadAllText($p, $script:enc) | Should -BeExactly 'NEW'
            [Convert]::ToString([int][System.IO.File]::GetUnixFileMode($p), 8) | Should -Be '600'
            [System.IO.File]::ReadAllText($hard, $script:enc) | Should -BeExactly 'OLD' `
                -Because 'the mode must cross a real swap, not be kept by a write in place'
        }
    }
}

Describe 'Register-LoaderInProfile round-trips the user''s own bytes' {
    # The $PROFILE is the USER's file and predates us, and this function reads
    # the whole of it and writes the whole of it back. Read as UTF-8, a byte
    # that is not valid UTF-8 -- a latin-1 comment, a stray byte from an old
    # editor, anything at all in a Windows PowerShell 5.1 profile saved in the
    # ANSI codepage, which is its default -- decodes to U+FFFD and is written
    # back as ef bf bd. terminals.ps1's rc half (CHANGELOG 554) and
    # lib/update.ps1's $PROFILE half (CHANGELOG 292, this exact `# café`
    # fixture) were both moved to Get-RcFileEncoding for it. install.ps1's copy,
    # the third and the only one that runs on `iwr | iex`, never was.
    #
    # Measured on the shipped function before the fix:
    #   BEFORE 23 20 63 61 66 e9 0d 0a ...
    #   AFTER  23 20 63 61 66 ef bf bd 0d ...
    # on the first install AND on the re-install -- which is the path `tstyles
    # update` takes on every bootstrap install, and the one that keeps no copy.
    BeforeAll {
        $script:installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
        $TStylesInstallNoRun = $true
        . $script:installPath
        $script:begin = '# ===== TerminalStyles BEGIN ====='
        $script:end   = '# ===== TerminalStyles END ====='
        $script:body  = "$script:begin`r`nImport-Module 'X' -DisableNameChecking`r`n$script:end"
        # An older loader, standing in for what a previous install left. A
        # re-install over $script:body itself gives the fixture back byte for
        # byte whether or not it wrote anything, so a test seeded with it
        # passed against an installer that wrote nothing.
        $script:stale = "$script:begin`r`n. `"`$env:LOCALAPPDATA\TerminalStyles\tstyles.ps1`"`r`n$script:end"
        # Built from [char] codes so this file stays ASCII: 5.1 reads a BOM-less
        # .ps1 in the ANSI code page. A Latin-1 letter, a prompt glyph, Greek,
        # Cyrillic, CJK, an emoji and a Powerline glyph -- each kind came back
        # as '?', an ASCII look-alike or a byte pwsh 7 reads as U+FFFD.
        $script:text = '# caf' + [char]0xE9 + "`r`n'" + [char]0x276F + [char]0x03BB + [char]0x0416 +
            [char]0x65E5 + [char]::ConvertFromUtf32(0x1F680) + [char]0xE0B0 + "'`r`n"
    }
    BeforeEach {
        $script:fixture = Join-Path $TestDrive ('enc-' + [guid]::NewGuid().Guid.Substring(0,8))
        New-Item -ItemType Directory -Force -Path (Join-Path $script:fixture 'styles') | Out-Null
        $script:profileDir = Join-Path $script:fixture 'profile'
        New-Item -ItemType Directory -Force -Path $script:profileDir | Out-Null
        $script:profilePath = Join-Path $script:profileDir 'Microsoft.PowerShell_profile.ps1'
        # "# caf" + 0xE9 + CRLF -- a latin-1 'é', which is not valid UTF-8.
        $script:cafe = [byte[]]@(0x23, 0x20, 0x63, 0x61, 0x66, 0xE9, 0x0D, 0x0A)
    }
    function script:RegisterFixture {
        Register-LoaderInProfile -ProfilePath $script:profilePath -Label 'PowerShell 7' `
            -InstallDir $script:fixture -LoaderBegin $script:begin -LoaderEnd $script:end `
            -LoaderBody $script:body 6>&1 | Out-Null
    }
    function script:ProfileHex {
        ([System.BitConverter]::ToString([System.IO.File]::ReadAllBytes($script:profilePath)) -replace '-', '')
    }
    # Called unqualified, like the two above: this Describe is not
    # InModuleScope, and in an It body `script:` names a different scope from
    # the one this Describe body defined them in, so `script:BytesHex` is not
    # found there.
    function script:BytesHex([byte[]]$Bytes) {
        if ($null -eq $Bytes -or $Bytes.Length -eq 0) { return '' }
        [System.BitConverter]::ToString($Bytes) -replace '-', ''
    }
    # The first $Count bytes, or the whole file when it came back shorter, so a
    # mismatch shows where it starts.
    function script:HeadHex([byte[]]$Bytes, [int]$Count) {
        if ($Bytes.Length -lt $Count) { return BytesHex $Bytes }
        BytesHex ([byte[]]$Bytes[0..($Count - 1)])
    }
    # -Force: on Unix a dotfile comes back as nothing without it, and a count
    # of nothing passes while measuring nothing.
    function script:ProfileBaks {
        @(Get-ChildItem -LiteralPath $script:profileDir -Filter '*.bak-*' -Force)
    }

    It 'keeps a byte that is not valid UTF-8 (first install)' {
        [System.IO.File]::WriteAllBytes($script:profilePath,
            $script:cafe + [System.Text.Encoding]::ASCII.GetBytes("Set-Alias ll Get-ChildItem`r`n"))
        RegisterFixture
        [System.IO.File]::ReadAllBytes($script:profilePath) | Should -Contain 0xE9 `
            -Because 'the user''s own byte must survive a tool that was only asked to append a loader'
        ProfileHex | Should -Not -Match 'EFBFBD' `
            -Because 'U+FFFD in their file means the original byte is gone for good'
    }

    It 'keeps it on a RE-install too, where no backup is taken' {
        # The sharp one. `tstyles update` on a bootstrap install re-runs this
        # whole script, and the first-touch rule skips the backup for a file
        # that already carries our block -- so on this path the corruption is
        # unrecoverable. The count is asserted first, so the test proves there
        # is no copy to fall back on rather than assuming it.
        #
        # Over a STALE block: seeded with $script:body itself, the one this
        # writes, an installer that wrote nothing passed here.
        [System.IO.File]::WriteAllBytes($script:profilePath,
            $script:cafe + [System.Text.Encoding]::ASCII.GetBytes("`r`n$script:stale`r`n"))
        RegisterFixture
        @(Get-ChildItem -LiteralPath $script:profileDir -Filter '*.bak-*' -Force).Count |
            Should -Be 0 -Because 'a re-register only swaps our own block, so no backup is taken'
        [System.IO.File]::ReadAllBytes($script:profilePath) | Should -Contain 0xE9
        ProfileHex | Should -Not -Match 'EFBFBD'
        $after = (Get-ProfileFileEncoding).GetString([System.IO.File]::ReadAllBytes($script:profilePath))
        $after.Contains('tstyles.ps1') | Should -BeFalse -Because 'the stale block was replaced, so the write ran'
        $after.Contains($script:body) | Should -BeTrue
    }

    # A $PROFILE saved with a byte-order mark. ReadAllText(path, ISO-8859-1)
    # looks for one first and decodes by it, whatever encoding it is handed, and
    # the text went back out through ISO-8859-1, which has no byte for anything
    # above U+00FF. Measured: the BOM dropped and U+276F written as 3f, with no
    # backup on the re-install. That is the path every bootstrap `tstyles
    # update` runs.
    It 'keeps a UTF-8 byte-order mark and every character on a RE-install, where no backup is taken' {
        $utf8 = [System.Text.UTF8Encoding]::new($false)
        $bom  = [byte[]]@(0xEF, 0xBB, 0xBF)
        [System.IO.File]::WriteAllBytes($script:profilePath,
            [byte[]]($bom + $utf8.GetBytes($script:text + "`r`n" + $script:stale + "`r`n")))

        RegisterFixture

        @(ProfileBaks).Count | Should -Be 0 -Because 'this is the path that takes no backup'
        # The whole file, exactly: the BOM and the user's text as they were,
        # and the stale block replaced by the current one.
        ProfileHex | Should -BeExactly (BytesHex ([byte[]]($bom + $utf8.GetBytes($script:text + "`r`n" + $script:body + "`r`n"))))
    }

    It 'keeps a UTF-16 profile in UTF-16, BOM first' {
        # 5.1's `>` and Out-File write UTF-16LE. It came back as single bytes,
        # every glyph a 3f.
        $enc = [System.Text.UnicodeEncoding]::new($false, $true)
        $fixture = [byte[]]($enc.GetPreamble() + $enc.GetBytes($script:text))
        [System.IO.File]::WriteAllBytes($script:profilePath, $fixture)

        RegisterFixture

        $after = [System.IO.File]::ReadAllBytes($script:profilePath)
        HeadHex $after $fixture.Length | Should -BeExactly (BytesHex $fixture)
        $enc.GetString($after, $fixture.Length, $after.Length - $fixture.Length) |
            Should -MatchExactly '^\s*# ===== TerminalStyles BEGIN =====[\s\S]*# ===== TerminalStyles END =====\s*$' `
            -Because 'the block lands in the file''s own encoding'
        @(ProfileBaks).Count | Should -Be 1 -Because 'a first install keeps one copy'
        BytesHex ([System.IO.File]::ReadAllBytes((ProfileBaks)[0].FullName)) | Should -BeExactly (BytesHex $fixture)
    }

    It 'keeps a stray F3 behind a UTF-8 byte-order mark, the case 0.8.29 said it could not' {
        # 0.8.29 named this the one hole and said the byte came back EF BF BD.
        # Measured, it came back 3F: the BOM made ReadAllText decode as UTF-8,
        # F3 became U+FFFD, and ISO-8859-1 best-fits that to '?'.
        [System.IO.File]::WriteAllBytes($script:profilePath,
            [byte[]]@(0xEF, 0xBB, 0xBF, 0x23, 0x20, 0x78, 0xF3, 0x0D, 0x0A))

        RegisterFixture

        $after = [System.IO.File]::ReadAllBytes($script:profilePath)
        HeadHex $after 7 | Should -BeExactly 'EFBBBF232078F3'
        (Get-ProfileFileEncoding).GetString($after) | Should -Match ([regex]::Escape($script:begin)) `
            -Because 'the loader really did go in, so the write under test ran'
    }

    # No trailing newline in the fixture, so a 0D after the user's last byte can
    # only be the separator the write adds: an installer that wrote nothing, or
    # cut the byte, fails on it.
    It 'keeps the last byte of <Label>, which TrimEnd took for whitespace' -ForEach @(
        @{ Label = 'a-grave (C3 A0)';   Tail = [byte[]]@(0xC3, 0xA0) }
        @{ Label = 'a star (E2 98 85)'; Tail = [byte[]]@(0xE2, 0x98, 0x85) }
    ) {
        # Decoded through ISO-8859-1, 0xA0 is U+00A0 and 0x85 is U+0085, and
        # String.TrimEnd() counts both as whitespace.
        $fixture = [byte[]]([System.Text.Encoding]::ASCII.GetBytes('# voil') + $Tail)
        [System.IO.File]::WriteAllBytes($script:profilePath, $fixture)

        RegisterFixture

        $after = [System.IO.File]::ReadAllBytes($script:profilePath)
        HeadHex $after $fixture.Length | Should -BeExactly (BytesHex $fixture)
        $after.Length | Should -BeGreaterThan $fixture.Length -Because 'the block was added'
        $after[$fixture.Length] | Should -Be 0x0D
        (Get-ProfileFileEncoding).GetString($after) | Should -Match ([regex]::Escape($script:begin))
    }

    # Every bundled styles/*/profile.ps1 is pure ASCII with no byte-order mark.
    # Read byte for byte, a UTF-8-BOM copy of one starts with the BOM's three
    # characters and so is no longer that style: it is kept, backed up, and
    # gets the loader appended. A UTF-16 copy still matches, because its BOM is
    # not part of the text compared, and is then written back as UTF-16 holding
    # only the loader.
    It 'takes a bundled style saved as <Label> for that style: <Migrates>' -ForEach @(
        @{ Label = 'UTF-8 with BOM'; Kind = 'utf8bom'; Migrates = $false }
        @{ Label = 'UTF-16LE';       Kind = 'utf16le'; Migrates = $true }
    ) {
        $styleDir = Join-Path $script:fixture 'styles/sober'
        New-Item -ItemType Directory -Force -Path $styleDir | Out-Null
        $styleText = "# sober`r`nfunction global:prompt { 'PS> ' }`r`n"
        [System.IO.File]::WriteAllBytes((Join-Path $styleDir 'profile.ps1'), [System.Text.Encoding]::ASCII.GetBytes($styleText))
        $enc = if ($Kind -eq 'utf8bom') { [System.Text.UTF8Encoding]::new($true) }
               else { [System.Text.UnicodeEncoding]::new($false, $true) }
        $fixture = [byte[]]($enc.GetPreamble() + $enc.GetBytes($styleText))
        [System.IO.File]::WriteAllBytes($script:profilePath, $fixture)

        RegisterFixture

        Test-Path -LiteralPath (Join-Path $script:fixture 'current-style.ps1') | Should -Be $Migrates
        $after = [System.IO.File]::ReadAllBytes($script:profilePath)
        if ($Kind -eq 'utf8bom') {
            HeadHex $after $fixture.Length | Should -BeExactly (BytesHex $fixture) `
                -Because 'a profile that is not taken for a style keeps every byte'
            (Get-ProfileFileEncoding).GetString($after) | Should -Match ([regex]::Escape($script:begin))
            @(ProfileBaks).Count | Should -Be 1
            BytesHex ([System.IO.File]::ReadAllBytes((ProfileBaks)[0].FullName)) | Should -BeExactly (BytesHex $fixture)
        } else {
            HeadHex $after 2 | Should -BeExactly 'FFFE' -Because 'a UTF-16 profile stays UTF-16'
            $enc.GetString($after, 2, $after.Length - 2) | Should -BeExactly ($script:body + "`r`n") `
                -Because 'a migrated profile holds the loader alone'
        }
    }

    It 'still recognises a bundled style profile it has to migrate' {
        # The other side of the same change: the migration compares the user's
        # $PROFILE against every shipped profile.ps1, and reading the two with
        # DIFFERENT encodings would make a style whose banner is not pure ASCII
        # -- which is most of the sixteen -- never match itself, silently
        # switching the migration off.
        $styleDir = Join-Path $script:fixture 'styles/eva'
        New-Item -ItemType Directory -Force -Path $styleDir | Out-Null
        $styleBytes = [System.Text.Encoding]::UTF8.GetBytes(
            "# eva`r`nWrite-Host '" + [char]0x2500 + [char]0x2500 + " NERV " + [char]0x2500 + [char]0x2500 + "'`r`n")
        [System.IO.File]::WriteAllBytes((Join-Path $styleDir 'profile.ps1'), $styleBytes)
        [System.IO.File]::WriteAllBytes($script:profilePath, $styleBytes)

        RegisterFixture

        Test-Path -LiteralPath (Join-Path $script:fixture 'current-style.ps1') |
            Should -BeTrue -Because 'a $PROFILE that IS a bundled style must still be migrated into TerminalStyles'
    }
}

Describe 'Register-LoaderInProfile backup rule' {
    BeforeAll {
        $script:installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
        $TStylesInstallNoRun = $true
        . $script:installPath
        $script:begin = '# ===== TerminalStyles BEGIN ====='
        $script:end   = '# ===== TerminalStyles END ====='
        $script:body  = "$script:begin`r`nImport-Module `"`$env:LOCALAPPDATA\TerminalStyles\TerminalStyles.psd1`" -DisableNameChecking`r`n$script:end"
    }
    BeforeEach {
        # Fresh per-test install fixture with an empty styles dir (no migration match)
        $script:fixture = Join-Path $TestDrive ('inst-' + [guid]::NewGuid().Guid.Substring(0,8))
        New-Item -ItemType Directory -Force -Path (Join-Path $script:fixture 'styles') | Out-Null
        $script:profileDir = Join-Path $script:fixture 'profile'
        New-Item -ItemType Directory -Force -Path $script:profileDir | Out-Null
        $script:profilePath = Join-Path $script:profileDir 'Microsoft.PowerShell_profile.ps1'
    }
    function script:CountBaks {
        @(Get-ChildItem -LiteralPath $script:profileDir -Filter '*.ps1.bak-*' -Force).Count
    }

    It 'creates no backup for a fresh (nonexistent) profile' {
        Register-LoaderInProfile -ProfilePath $script:profilePath -Label 'PowerShell 7' `
            -InstallDir $script:fixture -LoaderBegin $script:begin -LoaderEnd $script:end -LoaderBody $script:body
        Test-Path -LiteralPath $script:profilePath | Should -BeTrue
        CountBaks | Should -Be 0
    }

    It 'backs up once when touching a profile with pre-existing user content' {
        [System.IO.File]::WriteAllText($script:profilePath, "# my custom prompt`r`nSet-Alias ll Get-ChildItem", [System.Text.UTF8Encoding]::new($false))
        Register-LoaderInProfile -ProfilePath $script:profilePath -Label 'PowerShell 7' `
            -InstallDir $script:fixture -LoaderBegin $script:begin -LoaderEnd $script:end -LoaderBody $script:body
        CountBaks | Should -Be 1
        $bak = Get-ChildItem -LiteralPath $script:profileDir -Filter '*.ps1.bak-*' -Force | Select-Object -First 1
        (Get-Content -LiteralPath $bak.FullName -Raw) | Should -Match 'my custom prompt'
    }

    It 'makes no new backup when a loader block is already present' {
        [System.IO.File]::WriteAllText($script:profilePath, "# existing`r`n`r`n$script:body`r`n", [System.Text.UTF8Encoding]::new($false))
        Register-LoaderInProfile -ProfilePath $script:profilePath -Label 'PowerShell 7' `
            -InstallDir $script:fixture -LoaderBegin $script:begin -LoaderEnd $script:end -LoaderBody $script:body
        CountBaks | Should -Be 0
    }

    # THE ENCODING HALF. Register-LoaderInProfile reads the WHOLE $PROFILE and
    # Write-TextFileAtomic writes the WHOLE file back, so the encoding it picks
    # decides whether the user's own bytes survive being appended to. Under
    # UTF-8 -- what both halves used -- any byte that is not valid UTF-8 decoded
    # to U+FFFD and was written back as EF BF BD. lib/update.ps1 was fixed for
    # exactly this in 0.8.24 (Get-RcFileEncoding, ISO-8859-1, which round-trips
    # every byte 0-255); the installer was the last writer in the repo that
    # still corrupted.
    #
    # Bytes, through [System.IO.File]::ReadAllBytes -- not Get-Content and not
    # Get-Item, which without -Force answers nothing at all for a dotfile on
    # Unix and lets both sides of an assertion pass while comparing nothing.
    #
    # 0xE9 is 'e' with an acute accent in latin-1: one byte, and not valid UTF-8
    # on its own.
    It 'preserves a byte that is not valid UTF-8 on first touch' {
        [System.IO.File]::WriteAllBytes($script:profilePath,
            [byte[]]@(0x23, 0x20, 0x63, 0x61, 0x66, 0xE9, 0x0D, 0x0A))   # "# cafe<0xE9>"
        Register-LoaderInProfile -ProfilePath $script:profilePath -Label 'PowerShell 7' `
            -InstallDir $script:fixture -LoaderBegin $script:begin -LoaderEnd $script:end -LoaderBody $script:body

        $bytes = [System.IO.File]::ReadAllBytes($script:profilePath)
        $bytes | Should -Contain 0xE9 -Because "the installer was asked to append three lines, not to rewrite the user's text"
        ($bytes -join ',') | Should -Not -Match '239,191,189' -Because 'EF BF BD is the replacement character being written back'
        # Not vacuous: the loader really did go in, so the write under test ran.
        [System.IO.File]::ReadAllText($script:profilePath, (Get-ProfileFileEncoding)) |
            Should -Match ([regex]::Escape($script:begin))
    }

    It 'preserves it on a RE-register, where no backup is taken' {
        # The half the severity turns on. The first-touch backup is deliberately
        # skipped once our BEGIN marker is in the file -- and that is every
        # `iwr -useb ... | iex` re-run, which install.ps1 documents as the
        # upgrade path and which registers unconditionally. So on this path the
        # round-trip ran with no .bak written and nothing printed about it:
        # nothing recovered, nothing announced.
        $head = [System.Text.Encoding]::GetEncoding(28591).GetBytes("$script:body`r`n# caf")
        [System.IO.File]::WriteAllBytes($script:profilePath, ($head + [byte[]]@(0xE9, 0x0D, 0x0A)))

        Register-LoaderInProfile -ProfilePath $script:profilePath -Label 'PowerShell 7' `
            -InstallDir $script:fixture -LoaderBegin $script:begin -LoaderEnd $script:end -LoaderBody $script:body

        CountBaks | Should -Be 0 -Because 'this is the path that takes no backup, which is why the bytes have to survive it'
        $bytes = [System.IO.File]::ReadAllBytes($script:profilePath)
        $bytes | Should -Contain 0xE9
        ($bytes -join ',') | Should -Not -Match '239,191,189'
    }

    It 'replaces only its own block when a stray BEGIN sits above it' {
        # install.ps1 keeps its own copy of the marker pattern -- it is fetched
        # and piped to iex before the module exists -- and had the same hole the
        # module half did: `BEGIN .*? END` under (?s) starts at the FIRST BEGIN
        # in the file and runs to the first END after it, so a $PROFILE carrying
        # a stray or duplicated marker lost every line in between. And this is
        # the branch that takes no backup, since the file already carries a
        # BEGIN -- the test directly above pins that.
        $stray = "$script:begin`r`nfunction prompt { 'keep-me> ' }`r`n"
        [System.IO.File]::WriteAllText($script:profilePath, "# existing`r`n$stray$script:body`r`n", [System.Text.UTF8Encoding]::new($false))

        Register-LoaderInProfile -ProfilePath $script:profilePath -Label 'PowerShell 7' `
            -InstallDir $script:fixture -LoaderBegin $script:begin -LoaderEnd $script:end -LoaderBody $script:body

        $after = [System.IO.File]::ReadAllText($script:profilePath, [System.Text.UTF8Encoding]::new($false))
        $after | Should -Match 'keep-me'
        $after | Should -Match '# existing'
        # One loader written, and the stray marker left where the user put it.
        ([regex]::Matches($after, [regex]::Escape($script:end))).Count   | Should -Be 1
        ([regex]::Matches($after, [regex]::Escape($script:begin))).Count | Should -Be 2
        CountBaks | Should -Be 0
    }
}

Describe 'Test-PolicyResolved' {
    BeforeAll {
        $script:installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
        $TStylesInstallNoRun = $true
        . $script:installPath
    }

    It 'returns true for policies that allow scripts' {
        foreach ($p in 'RemoteSigned','Bypass','Unrestricted') {
            Test-PolicyResolved -Policy $p | Should -BeTrue
        }
    }

    It 'returns false for blocking or empty policies' {
        foreach ($p in 'Restricted','AllSigned','') {
            Test-PolicyResolved -Policy $p | Should -BeFalse
        }
        Test-PolicyResolved -Policy $null | Should -BeFalse
    }

    It "rejects 'Undefined' -- it is the absence of an answer, not permission" {
        # An EFFECTIVE Get-ExecutionPolicy never returns it (an all-Undefined
        # machine resolves to the platform default), so this is the value of a
        # single SCOPE that was never written. It used to return $true, and the
        # post-check in Resolve-ExecutionPolicy was handing it the CurrentUser
        # scope: a write that did not land was announced as
        # "Done. CurrentUser policy is now Undefined" in green.
        Test-PolicyResolved -Policy 'Undefined'    | Should -BeFalse
        Test-PolicyResolved -Policy '  undefined ' | Should -BeFalse
    }

    It 'tolerates surrounding whitespace' {
        Test-PolicyResolved -Policy "  RemoteSigned `r`n" | Should -BeTrue
        Test-PolicyResolved -Policy "  Restricted  "       | Should -BeFalse
    }
}

Describe 'install.ps1 hardens its download' {
    BeforeAll {
        $script:installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
        $script:installSrc = [System.IO.File]::ReadAllText(
            $script:installPath, [System.Text.UTF8Encoding]::new($false))
        $script:installAst = [System.Management.Automation.Language.Parser]::ParseFile(
            $script:installPath, [ref]$null, [ref]$null)

        # The two tests below used to ask the whole FILE for `} finally {` and
        # `} catch {` with a (?s) match across it. install.ps1 has an unrelated
        # finally at line 363 and an unrelated catch at 576, either of which
        # satisfied the pattern on its own -- so deleting the try/catch the test
        # was named for left it green. Ask the AST which try statement actually
        # contains the code, instead of asking the text whether the keyword
        # appears anywhere after it.
        function script:Get-EnclosingTry {
            param([Parameter(Mandatory)][string]$Needle)
            $tries = @($script:installAst.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.TryStatementAst] }, $true))
            # Innermost wins: a nested try is the one that actually guards the line.
            @($tries | Where-Object { $_.Body.Extent.Text -match $Needle } |
                Sort-Object { $_.Extent.Text.Length } | Select-Object -First 1)
        }
    }

    It 'raises the TLS floor to 1.2 before downloading' {
        # On .NET Framework -- i.e. stock Windows PowerShell 5.1, which is
        # exactly who runs the bootstrap one-liner -- the default
        # SecurityProtocol can still omit TLS 1.2, and GitHub refuses anything
        # older. The failure reads as "the underlying connection was closed",
        # which looks like a network fault rather than a protocol one.
        $script:installSrc | Should -Match 'SecurityProtocol'
        $script:installSrc | Should -Match 'SecurityProtocolType\]::Tls12'
        $script:installSrc.IndexOf('Tls12') |
            Should -BeLessThan $script:installSrc.IndexOf('-OutFile $tempZip') `
            -Because 'raising the floor after the download would be pointless'
    }

    It 'does not lower the TLS floor, only raise it' {
        # -bor, never assignment: clobbering the value would disable protocols
        # the user's environment had deliberately enabled.
        $script:installSrc | Should -Match 'SecurityProtocol -bor'
    }

    It 'bounds the main download with a timeout' {
        # The far less important update-check call already had one. Without it a
        # stalled connection hangs on "Downloading" indefinitely.
        $script:installSrc | Should -Match '-OutFile \$tempZip -UseBasicParsing -TimeoutSec \d+'
    }

    It 'restores the preferences it changes' {
        # `iwr | iex` runs this body in the CALLER's scope, so a preference set
        # here outlives the install. Leaving $ErrorActionPreference on 'Stop'
        # turns every later non-terminating error in that session terminating.
        $script:installSrc | Should -Match '\$tstylesPrevEAP\s*=\s*\$ErrorActionPreference'
        $script:installSrc | Should -Match '\$ErrorActionPreference\s*=\s*\$tstylesPrevEAP'
        $script:installSrc | Should -Match '\$ProgressPreference\s*=\s*\$tstylesPrevProgress'
    }

    It 'restores them on the failure paths too' {
        # A finally, not a few lines at the end: the installer throws on plenty
        # of paths, and every one of them leaves the user's shell behind -- and
        # under `iwr | iex` that shell is the user's own, for the rest of the
        # session.
        $restoring = @($script:installAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.TryStatementAst] -and
            $n.Finally -and
            $n.Finally.Extent.Text -match '\$ErrorActionPreference\s*=\s*\$tstylesPrevEAP' }, $true))
        @($restoring).Count | Should -BeGreaterThan 0 `
            -Because 'the preference restore must sit in a finally, not merely somewhere after one'
        $restoring[0].Finally.Extent.Text |
            Should -Match '\$ProgressPreference\s*=\s*\$tstylesPrevProgress' `
            -Because 'both preferences are the caller''s, so both restore on the same path'
    }

    It 'saves console encodings before the UTF-8 switch' {
        # Setting [Console]::OutputEncoding also flips the console code page.
        # Save both encodings before that switch so the finally can restore them
        # without a second `chcp`.
        $script:installSrc | Should -Match '\$tstylesPrevOutputEncoding\s*=\s*\[Console\]::OutputEncoding'
        $script:installSrc | Should -Match '\$tstylesPrevInputEncoding\s*=\s*\[Console\]::InputEncoding'
        $script:installSrc.IndexOf('$tstylesPrevOutputEncoding') |
            Should -BeLessThan $script:installSrc.IndexOf('[Console]::OutputEncoding = [System.Text.UTF8Encoding]') `
            -Because 'the previous encodings must be captured before the UTF-8 assignment'
    }

    It 'restores console encodings in the same finally as preferences' {
        $restoring = @($script:installAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.TryStatementAst] -and
            $n.Finally -and
            $n.Finally.Extent.Text -match '\$ErrorActionPreference\s*=\s*\$tstylesPrevEAP' }, $true))
        @($restoring).Count | Should -BeGreaterThan 0
        $restoring[0].Finally.Extent.Text |
            Should -Match '\[Console\]::OutputEncoding\s*=\s*\$tstylesPrevOutputEncoding'
        $restoring[0].Finally.Extent.Text |
            Should -Match '\[Console\]::InputEncoding\s*=\s*\$tstylesPrevInputEncoding'
        # No second chcp to undo the first — restoring OutputEncoding is enough.
        $chcp = @($script:installAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.GetCommandName() -eq 'chcp' }, $true))
        @($chcp).Count | Should -Be 1
    }

    Context 'console encodings in a host without a console to set' {
        BeforeAll {
            # Setting a console encoding throws where no console is attached
            # -- the PowerShell ISE, or a detached process. In
            # the finally, an unguarded throw prints a red error after a good
            # install or replaces the real error of a failed one; in the try
            # body it aborts the install. So every set is try/catch'd, like the
            # TLS restore beside them.
            $script:mainTry = @($script:installAst.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.TryStatementAst] -and
                $n.Finally -and
                $n.Finally.Extent.Text -match '\$ErrorActionPreference\s*=\s*\$tstylesPrevEAP' }, $true))[0]
            $script:encodingSets = {
                param([System.Management.Automation.Language.Ast]$Root, [string]$Value)
                @($Root.FindAll({ param($n)
                    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                    $n.Left.Extent.Text -match '^\[Console\]::(Output|Input)Encoding$' -and
                    $n.Right.Extent.Text -match $Value }, $true))
            }
            $script:isGuarded = {
                param([System.Management.Automation.Language.Ast]$Node, [System.Management.Automation.Language.Ast]$Stop)
                # Its own try/catch: the nearest try wraps this one statement
                # alone, and its catch is empty -- a `catch { throw }`, or one
                # try round several sets, does not count.
                for ($p = $Node.Parent; $null -ne $p -and $p -ne $Stop; $p = $p.Parent) {
                    if ($p -is [System.Management.Automation.Language.TryStatementAst]) {
                        return ($p.CatchClauses.Count -eq 1 -and
                            $p.CatchClauses[0].Body.Statements.Count -eq 0 -and
                            $p.Body.Statements.Count -eq 1)
                    }
                }
                return $false
            }
            $script:isUnder = {
                param([System.Management.Automation.Language.Ast]$Node, [System.Management.Automation.Language.Ast]$Ancestor)
                for ($p = $Node.Parent; $null -ne $p; $p = $p.Parent) {
                    if ($p -eq $Ancestor) { return $true }
                }
                return $false
            }
        }

        It 'guards each restore in the finally with its own try/catch' {
            $script:mainTry | Should -Not -BeNullOrEmpty
            $restores = & $script:encodingSets $script:mainTry.Finally '^\$tstylesPrev(Output|Input)Encoding$'
            $restores.Count | Should -Be 2
            foreach ($r in $restores) {
                & $script:isGuarded $r $script:mainTry.Finally | Should -BeTrue -Because "'$($r.Extent.Text)' runs in the finally"
            }
        }

        It 'switches to UTF-8 inside the try whose finally restores it, guarded' {
            $switch = & $script:encodingSets $script:installAst 'UTF8Encoding'
            $switch.Count | Should -Be 1
            & $script:isUnder $switch[0] $script:mainTry.Body | Should -BeTrue `
                -Because 'an error between the switch and the try would skip the restore'
            & $script:isGuarded $switch[0] $script:mainTry.Body | Should -BeTrue `
                -Because 'a host that cannot set it should still install'
            $chcp = @($script:installAst.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and
                $n.GetCommandName() -eq 'chcp' }, $true))
            & $script:isUnder $chcp[0] $script:mainTry.Body | Should -BeTrue `
                -Because 'chcp flips the code page the finally puts back'
            & $script:isGuarded $chcp[0] $script:mainTry.Body | Should -BeTrue `
                -Because 'under the try, $ErrorActionPreference is Stop, and on 5.1 a chcp that writes to stderr then throws'
        }

        It 'saves the encodings and preferences before that try, so the finally has them' {
            foreach ($name in 'tstylesPrevOutputEncoding', 'tstylesPrevInputEncoding', 'tstylesPrevEAP', 'tstylesPrevProgress') {
                $saves = @($script:installAst.FindAll({ param($n)
                    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                    $n.Left.Extent.Text -eq ('$' + $name) }, $true))
                $saves.Count | Should -Be 1 -Because "`$$name is saved once"
                & $script:isUnder $saves[0] $script:mainTry | Should -BeFalse -Because "`$$name is saved before the try"
                $saves[0].Extent.StartOffset | Should -BeLessThan $script:mainTry.Extent.StartOffset
            }
        }
    }

    It 'runs chcp only on Windows' {
        # chcp is a Windows console command. `$null = & chcp ... 2>&1` does NOT
        # swallow its absence: a missing native command is a PowerShell error,
        # not stderr output, so on macOS and Linux the documented `iwr | iex`
        # one-liner opened with a red "The term 'chcp' is not recognized" block.
        # The install worked; it looked like it had failed before it started.
        $chcp = @($script:installAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.GetCommandName() -eq 'chcp' }, $true))
        @($chcp).Count | Should -Be 1

        $guards = @($script:installAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.IfStatementAst] -and
            $n.Clauses[0].Item1.Extent.Text -match "Get-TStylesPlatform\)\s*-eq\s*'Windows'" -and
            $n.Extent.StartOffset -lt $chcp[0].Extent.StartOffset -and
            $n.Extent.EndOffset -gt $chcp[0].Extent.EndOffset }, $true))
        @($guards).Count | Should -BeGreaterThan 0 `
            -Because 'the chcp call must sit inside a Windows-only branch'
    }

    It 'still installs when the TLS floor cannot be raised' {
        # pwsh 7 on Unix negotiates through the OS and may not expose
        # ServicePointManager at all. Not being able to raise the floor is not a
        # reason to refuse to install.
        $guard = script:Get-EnclosingTry -Needle 'SecurityProtocol\s*-bor'
        @($guard).Count | Should -Be 1 `
            -Because 'the SecurityProtocol write must sit inside a try, not merely before some later catch'
        $guard[0].CatchClauses.Count | Should -BeGreaterThan 0 `
            -Because 'a host without ServicePointManager must still reach the install'
    }
}

Describe 'the install panel names the engines it actually registered' {
    BeforeAll {
        $script:installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
        $TStylesInstallNoRun = $true
        . $script:installPath
    }

    It 'identifies the running engine without inverting the edition' {
        # The panel used to name "the other" engine as
        #   if ($PSVersionTable.PSEdition -eq 'Core') { 'Windows PowerShell 5.1' } else { 'PowerShell 7' }
        # which assumed the only two engines are pwsh 7 and Windows PowerShell
        # 5.1. That held while the probe looked for pwsh.exe / powershell.exe. It
        # stopped holding when the probe became platform-aware: on macOS the pair
        # is pwsh and pwsh-preview -- both Core -- so "more than one engine" became
        # true off Windows and Mac users were told the install was "Also wired up
        # for Windows PowerShell 5.1".
        $label = Get-CurrentEngineLabel
        $label | Should -BeIn @(Get-PowerShellEngineCandidate | ForEach-Object { $_.Label }) `
            -Because 'the running engine must be one of the ones this script probes for'

        # For EVERY platform, not just this one. The first version of this test
        # asked only about the default platform, which on macOS/Linux does list
        # 'PowerShell 7 (preview)' -- so it passed while the answer was wrong on
        # Windows, where the probe looks for pwsh.exe / powershell.exe and a
        # 7-preview build installs AS pwsh.exe. Returning a label absent from the
        # platform's list makes Write-InstallPanel's subtraction a no-op, and the
        # panel then tells the user to open a new tab for the engine they are
        # already in -- the same defect this function exists to fix, on the
        # platform this suite cannot run on.
        foreach ($platform in 'Windows', 'MacOS', 'Linux') {
            $expected = @((Get-PowerShellEngineCandidate -Platform $platform).Label)
            (Get-CurrentEngineLabel -Platform $platform) | Should -BeIn $expected `
                -Because "on $platform the label must be one the installer actually registers"
        }

        if ($PSVersionTable.PSEdition -eq 'Desktop') {
            $label | Should -Be 'Windows PowerShell 5.1'
        } elseif ($PSVersionTable.PSVersion.PSObject.Properties.Match('PreReleaseLabel').Count -gt 0 -and
                  $PSVersionTable.PSVersion.PreReleaseLabel) {
            $label | Should -Be 'PowerShell 7 (preview)'
        } else {
            $label | Should -Be 'PowerShell 7'
        }
    }

    It 'never names a Windows-only engine off Windows' {
        if ((Get-TStylesPlatform) -eq 'Windows') {
            Set-ItResult -Skipped -Because 'Windows PowerShell 5.1 is a real answer here'
            return
        }
        Get-CurrentEngineLabel | Should -Not -Match 'Windows PowerShell' `
            -Because 'Windows PowerShell does not exist on macOS or Linux'
        @(Get-PowerShellEngineCandidate | ForEach-Object { $_.Label }) |
            Should -Not -Contain 'Windows PowerShell 5.1'
    }

    It 'the panel subtracts the current engine from what it announces' {
        # AST, not source text: the comment explaining this fix names PSEdition
        # a few lines above the code, so a -Match over the body finds the
        # explanation and fails for the wrong reason. Comments are not in the AST.
        $ast = (Get-Command Write-InstallPanel).ScriptBlock.Ast

        $asks = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.GetCommandName() -eq 'Get-CurrentEngineLabel' }, $true))
        @($asks).Count | Should -BeGreaterThan 0 `
            -Because 'the other engines are the registered ones minus the current one'

        $editionReads = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.MemberExpressionAst] -and
            "$($n.Member.Extent.Text)" -eq 'PSEdition' }, $true))
        @($editionReads).Count | Should -Be 0 `
            -Because 'inverting the edition is what named Windows PowerShell 5.1 on a Mac'
    }

    It 'says nothing about a row that already names the engine the user is in' {
        # The trap a de-duplicated list walks straight into. Once a row can name
        # more than one engine -- "PowerShell 7 / PowerShell 7 (preview)", the
        # two names for ONE $PROFILE on a Mac carrying the preview build --
        # `$_ -ne (Get-CurrentEngineLabel)` matches it, and the panel goes back
        # to telling the user to open a new tab for the engine they are already
        # sitting in. That is the 0.8.21 defect arriving by a third route, so the
        # subtraction has to be membership, not string equality.
        #
        # Positional, filling the same two positions the installer fills, so this
        # measures what the panel DOES with the list rather than failing to bind.
        $current = Get-CurrentEngineLabel
        $rows = @(
            [pscustomobject]@{ ProfilePath = '/x/shared-profile.ps1'
                               Label  = "$current / Some Other Engine"
                               Labels = @($current, 'Some Other Engine') }
        )
        $out = Write-InstallPanel @('sober') $rows 6>&1 | Out-String

        $out | Should -Not -Match 'Also wired up' `
            -Because 'that one file is the one the caller is already loading out of'
        $out | Should -Match 'themes installed' -Because 'the panel itself must still print'
    }

    It 'still names a row whose $PROFILE really is a different file' {
        # The other direction: the subtraction must not swallow a genuine second
        # profile (Windows' two engines keep separate ones).
        $current = Get-CurrentEngineLabel
        $rows = @(
            [pscustomobject]@{ ProfilePath = '/x/shared-profile.ps1'
                               Label  = "$current / Some Other Engine"
                               Labels = @($current, 'Some Other Engine') }
            [pscustomobject]@{ ProfilePath = '/x/third-profile.ps1'
                               Label  = 'A Third Engine'; Labels = @('A Third Engine') }
        )
        $out = Write-InstallPanel @('sober') $rows 6>&1 | Out-String

        $out | Should -Match 'Also wired up for A Third Engine'
        $out | Should -Not -Match 'Also wired up for[^\r\n]*Some Other Engine' `
            -Because 'the user is already in the engine that shares that file'
    }
}

Describe 'the installer registers one loader per $PROFILE, not one per engine' {
    # install.ps1 probes for two engines. Off Windows they are `pwsh` and
    # `pwsh-preview`, and on a machine carrying the 7-preview build both report
    # the same $PROFILE -- so the loop wrote that one file twice, printed
    # "Registered loader:" twice, and handed the panel two labels for one file,
    # which is what made its "more than one engine" branch true and told the user
    # the install was "Also wired up for PowerShell 7" for the binary they were
    # running in.
    #
    # The module half of this rule lives in Resolve-PowerShellProfileTarget;
    # install.ps1 is fetched and piped to iex before the module exists, so the
    # copy is unavoidable and the parity test lives in
    # tests/Get-PowerShellEngineCandidate.Tests.ps1 with the other one.
    BeforeAll {
        $script:installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
        $TStylesInstallNoRun = $true
        . $script:installPath
    }
    BeforeEach {
        $script:d = Join-Path $TestDrive ([guid]::NewGuid().Guid.Substring(0,8))
        New-Item -ItemType Directory -Force -Path $script:d | Out-Null

        # A stand-in engine, never a real one -- the same device
        # Resolve-ExecutionPolicy's tests use. Get-Command hands back an
        # ExternalScriptInfo for a .ps1 path, and Get-ShellInfo's single
        # `& $cmd.Source -NoProfile -NonInteractive -Command '<one string>'`
        # binds to its param block exactly as a real engine's command line does.
        # Named apart from the Resolve-ExecutionPolicy stub further down: both
        # would otherwise live in the file's shared `script:` scope, and which
        # one a test got would depend on Describe order.
        function script:New-ProfileStubEngine {
            param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$ProfilePath)
            $path = Join-Path $script:d "$Name.ps1"
            $src = @'
param([switch]$NoProfile, [switch]$NonInteractive, [string]$Command)
Write-Output ('PROFILE=' + '__P__')
Write-Output 'POLICY=RemoteSigned'
'@.Replace('__P__', $ProfilePath)
            [System.IO.File]::WriteAllText($path, $src, [System.Text.UTF8Encoding]::new($false))
            # Every assertion below reads an empty plan if Get-Command cannot
            # resolve the stub, which would pass some of them vacuously. Fail
            # here, where the reason is legible.
            if (-not (Get-Command -Name $path -ErrorAction SilentlyContinue)) {
                throw "Stub engine '$path' is not resolvable by Get-Command on this platform."
            }
            $path
        }
    }

    It 'merges two engines that answer with the same file' {
        $shared = Join-Path $script:d 'Microsoft.PowerShell_profile.ps1'
        $plan = @(Get-EngineProfilePlan -Engine @(
            [pscustomobject]@{ Exe = (script:New-ProfileStubEngine -Name 'a' -ProfilePath $shared); Label = 'PowerShell 7' }
            [pscustomobject]@{ Exe = (script:New-ProfileStubEngine -Name 'b' -ProfilePath $shared); Label = 'PowerShell 7 (preview)' }
        ))

        $plan.Count | Should -Be 1 -Because 'it is one file'
        $plan[0].ProfilePath | Should -Be $shared
        @($plan[0].Labels) | Should -Be @('PowerShell 7', 'PowerShell 7 (preview)')
        $plan[0].Label | Should -Be 'PowerShell 7 / PowerShell 7 (preview)'
        @($plan[0].Engines).Count | Should -Be 2 `
            -Because 'the execution policy is per engine even where the profile is shared'
    }

    It 'keeps two engines with separate profiles apart' {
        $pa = Join-Path $script:d 'a-profile.ps1'
        $pb = Join-Path $script:d 'b-profile.ps1'
        $plan = @(Get-EngineProfilePlan -Engine @(
            [pscustomobject]@{ Exe = (script:New-ProfileStubEngine -Name 'a' -ProfilePath $pa); Label = 'PowerShell 7' }
            [pscustomobject]@{ Exe = (script:New-ProfileStubEngine -Name 'b' -ProfilePath $pb); Label = 'Windows PowerShell 5.1' }
        ))

        $plan.Count | Should -Be 2
        @($plan | ForEach-Object { $_.ProfilePath }) | Should -Be @($pa, $pb)
    }

    It 'skips an engine that is not on PATH without dropping the others' {
        $pa = Join-Path $script:d 'a-profile.ps1'
        $plan = @(Get-EngineProfilePlan -Engine @(
            [pscustomobject]@{ Exe = (Join-Path $script:d 'not-installed.ps1'); Label = 'PowerShell 7 (preview)' }
            [pscustomobject]@{ Exe = (script:New-ProfileStubEngine -Name 'a' -ProfilePath $pa); Label = 'PowerShell 7' }
        ) 6>$null)

        $plan.Count | Should -Be 1
        $plan[0].Label | Should -Be 'PowerShell 7'
    }

    It 'the panel says nothing extra for a plan that resolves to one shared file' {
        # The two halves together, which is where the user actually meets this:
        # the plan the loop builds, fed to the panel that describes it.
        $shared = Join-Path $script:d 'Microsoft.PowerShell_profile.ps1'
        $current = Get-CurrentEngineLabel
        $plan = @(Get-EngineProfilePlan -Engine @(
            [pscustomobject]@{ Exe = (script:New-ProfileStubEngine -Name 'a' -ProfilePath $shared); Label = $current }
            [pscustomobject]@{ Exe = (script:New-ProfileStubEngine -Name 'b' -ProfilePath $shared); Label = 'Some Other Engine' }
        ))

        $out = Write-InstallPanel -ThemeNames @('sober') -RegisteredProfile $plan 6>&1 | Out-String
        $out | Should -Not -Match 'Also wired up' `
            -Because 'both engines load out of the file the caller is already using'
    }
}

Describe 'Resolve-ExecutionPolicy verifies the effective policy, not the scope it wrote' {
    BeforeAll {
        $script:installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
        $TStylesInstallNoRun = $true
        . $script:installPath

        # A stand-in engine, never a real one. The only thing
        # Resolve-ExecutionPolicy asks of an engine is
        #   & $cmd.Source -NoProfile -NonInteractive -Command '<one string>'
        # plus the last non-empty line of its stdout -- and a .ps1 path answers
        # that exactly as powershell.exe does: Get-Command hands back an
        # ExternalScriptInfo whose .Source is the path, and the three arguments
        # bind to a param block. Nothing in this suite may launch the real
        # thing: `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force`
        # would rewrite the execution policy of the machine running the tests.
        #
        # The stub answers the two questions DIFFERENTLY, which is the whole
        # point of the fix. On a GPO-locked machine the CurrentUser scope reads
        # back the value just written to it while the EFFECTIVE policy -- the
        # one that decides whether the loader runs -- is unchanged.
        function script:New-StubEngine {
            param(
                [Parameter(Mandatory)][string]$Name,
                [Parameter(Mandatory)][string]$Effective,   # answer to `Get-ExecutionPolicy`
                [Parameter(Mandatory)][string]$CurrentUser  # answer to `... -Scope CurrentUser`
            )
            $dir = Join-Path $TestDrive ('engine-' + $Name)
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            $log  = Join-Path $dir 'asked.log'
            $path = Join-Path $dir 'engine.ps1'
            # An unrecognised question is answered with a value no branch treats
            # as success, so changing the shape of the command string without
            # updating this stub fails the tests instead of quietly passing them.
            $src = @'
param([switch]$NoProfile, [switch]$NonInteractive, [string]$Command)
Add-Content -LiteralPath '{LOG}' -Value "$Command"
$asked = @("$Command" -split ';')[-1].Trim()
if     ($asked -match '^Get-ExecutionPolicy$')                       { '{EFFECTIVE}' }
elseif ($asked -match '^Get-ExecutionPolicy\s+-Scope\s+CurrentUser$') { '{CURRENTUSER}' }
else                                                                  { 'Restricted' }
'@
            $src = $src.Replace('{LOG}', $log).Replace('{EFFECTIVE}', $Effective).Replace('{CURRENTUSER}', $CurrentUser)
            [System.IO.File]::WriteAllText($path, $src, [System.Text.UTF8Encoding]::new($false))
            # Resolve-ExecutionPolicy returns at its first line if Get-Command
            # cannot resolve -Exe, and every assertion below would then be
            # reading an empty string. Fail here, where the reason is legible.
            if (-not (Get-Command -Name $path -ErrorAction SilentlyContinue)) {
                throw "Stub engine '$path' is not resolvable by Get-Command on this platform."
            }
            [pscustomobject]@{ Path = $path; Log = $log }
        }

        # Read with [System.IO.File] and project with @(): an empty log must
        # count 0, and a missing one must not throw before the assertion runs.
        function script:Get-EngineCall {
            param([Parameter(Mandatory)]$Stub)
            if (-not [System.IO.File]::Exists($Stub.Log)) { return @() }
            @([System.IO.File]::ReadAllLines($Stub.Log) | Where-Object { "$_".Trim() })
        }
    }

    BeforeEach {
        # There is a human at the console and they answered yes. Without both,
        # Resolve-ExecutionPolicy returns before it launches anything -- which is
        # why every case below also counts the calls the stub actually received.
        Mock Test-InteractiveConsole { $true }
        Mock Read-Host { 'y' }
    }

    It 'does not claim success when a Group Policy overrides the CurrentUser write' {
        # `Set-ExecutionPolicy -Scope CurrentUser` SUCCEEDS under a
        # MachinePolicy/UserPolicy GPO -- it writes HKCU and only warns -- so the
        # scope reads back RemoteSigned while the effective policy stays
        # Restricted and the loader still cannot run. Asking the scope it just
        # wrote is structurally incapable of detecting that, and the installer
        # printed "Done. CurrentUser policy is now RemoteSigned" in green on
        # exactly the machines the prompt exists for.
        $stub = script:New-StubEngine -Name 'gpo' -Effective 'Restricted' -CurrentUser 'RemoteSigned'

        $out = (Resolve-ExecutionPolicy -Exe $stub.Path -Label 'Windows PowerShell 5.1' `
                    -EffectivePolicy 'Restricted' 6>&1 | Out-String)

        @(script:Get-EngineCall $stub).Count | Should -Be 1 `
            -Because 'the engine must actually have been launched, or this test measures nothing'
        $out | Should -Match 'Script execution is disabled' `
            -Because 'the prompt path must have been reached'
        $out | Should -Not -Match 'Done' `
            -Because 'the loader still cannot run on this machine'
        # Only the scope-free question can produce this value, whatever the
        # wording around it.
        $out | Should -Match "still 'Restricted'"
        $out | Should -Match 'overriding CurrentUser'
    }

    It 'does not claim success when the CurrentUser write never lands' {
        # The other half: when the HKCU write does not stick, the scoped
        # read-back is the string 'Undefined' -- and the success line then read
        # "Done. CurrentUser policy is now Undefined", a success claim naming the
        # word for "nothing is set here", with no error output anywhere.
        $stub = script:New-StubEngine -Name 'nowrite' -Effective 'Restricted' -CurrentUser 'Undefined'

        $out = (Resolve-ExecutionPolicy -Exe $stub.Path -Label 'Windows PowerShell 5.1' `
                    -EffectivePolicy 'Restricted' 6>&1 | Out-String)

        @(script:Get-EngineCall $stub).Count | Should -Be 1 `
            -Because 'the engine must actually have been launched, or this test measures nothing'
        $out | Should -Not -Match 'Done'
        $out | Should -Not -Match 'Undefined' `
            -Because 'Undefined is never an answer worth printing as a result'
        $out | Should -Match "still 'Restricted'"
    }

    It 'does claim success when the effective policy really changed' {
        # The complement, so a fix that simply always reports failure fails here.
        $stub = script:New-StubEngine -Name 'ok' -Effective 'RemoteSigned' -CurrentUser 'RemoteSigned'

        $out = (Resolve-ExecutionPolicy -Exe $stub.Path -Label 'PowerShell 7' `
                    -EffectivePolicy 'Restricted' 6>&1 | Out-String)

        @(script:Get-EngineCall $stub).Count | Should -Be 1
        $out | Should -Match 'Done'
        $out | Should -Match 'RemoteSigned' `
            -Because 'the value printed is the one the engine reported'
        $out | Should -Not -Match 'still'
    }
}

Describe 'the installer banner' {
    # Every user-facing message is a claim, and this one is three lines into a
    # first run: "tstyles  --  Windows Terminal themes for pwsh". The bootstrap
    # installer is the path README offers to macOS and Linux users, where there
    # is no Windows Terminal at all -- and the module styles Terminal.app,
    # iTerm2, kitty, WezTerm, Ghostty, Alacritty and VS Code on Windows too.
    # `tstyles help` has said "themed styles for your terminal" since 0.8.21,
    # with a comment above it recording exactly this reasoning; the banner was
    # never revisited.
    #
    # Behavioural, not a source-text match: the banner is captured and read.
    BeforeAll {
        $script:repoRoot    = Split-Path $PSScriptRoot -Parent
        $script:installPath = Join-Path $script:repoRoot 'install.ps1'
        $TStylesInstallNoRun = $true
        . $script:installPath
        Import-Module (Join-Path $script:repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null

        $script:banner = (Write-InstallBanner 6>&1 | Out-String)
    }

    It 'prints a banner at all' {
        # A capture that came back empty would make every assertion below pass
        # while measuring nothing.
        #
        # Not matched on the literal 'tstyles' any more: the wordmark DRAWS the
        # name in slab lettering, so the word itself does not appear in the
        # output. What still has to be true is that something substantial was
        # printed -- several lines of it -- and the tagline check below is what
        # pins the wording.
        $script:banner | Should -Not -BeNullOrEmpty
        @($script:banner -split "`n" | Where-Object { $_.Trim() }).Count |
            Should -BeGreaterOrEqual 5 -Because 'a wordmark plus a tagline is more than a line or two'
    }

    It 'prints the same wordmark the module does' {
        # install.ps1 is fetched and piped to iex before the module exists, so
        # it cannot read the art from lib/picker.ps1 -- the lettering is a
        # deliberate second copy, and this is the only place the two meet. Same
        # reasoning as the tagline assertion below it, which exists for the same
        # reason and has already caught one drift.
        #
        # Compared line for line after trimming trailing space only: leading
        # space is the art.
        $moduleArt = & (Get-Module TerminalStyles) { Get-TStylesWordmark }
        @($moduleArt).Count | Should -BeGreaterThan 3 -Because 'an empty list would match anything'

        $bannerLines = @($script:banner -split "`n" | ForEach-Object { $_.TrimEnd("`r") })
        foreach ($line in $moduleArt) {
            ($bannerLines -contains $line.TrimEnd()) | Should -BeTrue `
                -Because "the installer must print the module's own lettering, not a drifted copy of it: '$line'"
        }
    }

    It 'fits the 80-column floor the rest of the project assumes' {
        # Art that wraps is worse than no art: the first thing a new user sees
        # would arrive broken across lines.
        foreach ($line in ($script:banner -split "`n")) {
            $line.TrimEnd().Length | Should -BeLessOrEqual 78 -Because "'$($line.TrimEnd())' has to fit"
        }
    }

    It 'does not name one terminal' {
        $script:banner | Should -Not -Match 'Windows Terminal' `
            -Because 'the reader of this line is as likely to be on Terminal.app or kitty'
    }

    It 'prints the same tagline the module itself prints' {
        # install.ps1 is standalone -- it cannot dot-source lib/help.ps1, so this
        # test is the only place the two literals meet. Compared with .Contains,
        # not -match: -match is case-insensitive and would accept a drifted case.
        $help = (& (Get-Module TerminalStyles) { Show-TerminalStyleHelp } 6>&1 | Out-String)
        $m = [regex]::Match($help, '(?m)^tstyles - (?<tag>.+?)(?:\s*\(v[^)]*\))?\s*$')
        $m.Success | Should -BeTrue -Because 'the module title is where the wording is settled'
        $tag = $m.Groups['tag'].Value
        $tag | Should -Be 'themed styles for your terminal'
        $script:banner.Contains($tag) | Should -BeTrue `
            -Because "the banner must carry the module's own tagline, not a second literal of it"
    }
}

Describe 'the installer asks what a new window would find' {
    BeforeAll {
        $script:installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
        $TStylesInstallNoRun = $true
        . $script:installPath
    }

    BeforeEach {
        $script:savedPref = $env:PSExecutionPolicyPreference
        $env:PSExecutionPolicyPreference = 'Bypass'
        # A stand-in engine that, like a real one, lets an inherited policy win.
        $script:engine = Join-Path $TestDrive ([guid]::NewGuid().ToString('n') + '.ps1')
        [System.IO.File]::WriteAllText($script:engine, @'
param([switch]$NoProfile, [switch]$NonInteractive, [string]$Command)
$policy = if ($env:PSExecutionPolicyPreference) { $env:PSExecutionPolicyPreference } else { 'Restricted' }
if ($Command -match 'PROFILE=') { 'PROFILE=/somewhere/profile.ps1'; "POLICY=$policy" } else { $policy }
'@)
    }
    AfterEach {
        $env:PSExecutionPolicyPreference = $script:savedPref
    }

    It 'reads a new window''s policy from a session running under Bypass' {
        (Get-ShellInfo -Exe $script:engine -Label 'Windows PowerShell 5.1').Policy | Should -Be 'Restricted'
        $env:PSExecutionPolicyPreference | Should -Be 'Bypass'
    }

    It 'says an engine that is not installed is not there, under strict mode' {
        Set-StrictMode -Version Latest
        try {
            $result = $null
            $out = & {
                $script:result = Get-ShellInfo -Exe 'no-such-engine' -Label 'PowerShell 7'
            } 6>&1 | Out-String -Width 500
            $script:result | Should -BeNullOrEmpty
            $out | Should -Match 'not detected on PATH'
        } finally { Set-StrictMode -Off }
    }

    It 'does not call the policy fixed because this session runs under Bypass' {
        Mock Test-InteractiveConsole { $true }
        Mock Read-Host { 'y' }
        $out = Resolve-ExecutionPolicy -Exe $script:engine -Label 'Windows PowerShell 5.1' `
            -EffectivePolicy 'Restricted' 6>&1 | Out-String -Width 500
        $out | Should -Match "still 'Restricted'"
        $out | Should -Not -Match 'Done'
        $out | Should -Not -Match 'Process-scope' -Because 'the launch no longer carries one'
    }
}

Describe 'Register-LoaderInProfile refuses a half-written block' {
    # A BEGIN marker with no END: the tempered pattern matches nothing, so the
    # installer used to append a second, complete block under the orphan. It now
    # answers 'malformed' before any backup or write, as `tstyles register` does.
    BeforeAll {
        $script:installPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'install.ps1'
        $TStylesInstallNoRun = $true
        . $script:installPath
        $script:begin = '# ===== TerminalStyles BEGIN ====='
        $script:end   = '# ===== TerminalStyles END ====='
        $script:body  = "$script:begin`r`nImport-Module 'X' -DisableNameChecking`r`n$script:end"
        $script:half  = "# mine`r`n$script:begin`r`nImport-Module 'X' -DisableNameChecking`r`n"
        function script:New-Dir {
            $d = Join-Path $TestDrive ('half-' + [guid]::NewGuid().Guid.Substring(0, 8))
            New-Item -ItemType Directory -Force -Path (Join-Path $d 'styles') | Out-Null
            $d
        }
        function script:Write-Utf8([string]$Path, [string]$Text) {
            [System.IO.File]::WriteAllBytes($Path, [System.Text.UTF8Encoding]::new($false).GetBytes($Text))
        }
    }

    It 'returns malformed and writes nothing for a BEGIN with no END' {
        $d = New-Dir
        $p = Join-Path $d 'profile.ps1'
        Write-Utf8 $p $script:half
        $before = [System.IO.File]::ReadAllBytes($p)
        $r = Register-LoaderInProfile -ProfilePath $p -Label 'PowerShell 7' -InstallDir $d `
            -LoaderBegin $script:begin -LoaderEnd $script:end -LoaderBody $script:body 6>&1 |
            Where-Object { $_ -is [string] }
        $r | Should -Be 'malformed'
        [System.IO.File]::ReadAllBytes($p) | Should -Be $before
        @(Get-ChildItem -LiteralPath $d -Filter '*.bak-*' -Force).Count | Should -Be 0
    }

    It 'returns written for an ordinary profile' {
        $d = New-Dir
        $p = Join-Path $d 'profile.ps1'
        Write-Utf8 $p "# mine`r`n"
        $r = Register-LoaderInProfile -ProfilePath $p -Label 'PowerShell 7' -InstallDir $d `
            -LoaderBegin $script:begin -LoaderEnd $script:end -LoaderBody $script:body 6>&1 |
            Where-Object { $_ -is [string] }
        $r | Should -Be 'written'
        [System.IO.File]::ReadAllText($p) | Should -Match ([regex]::Escape($script:body))
    }

    It 'tells a refused file from a failed one in the footer' {
        $d = New-Dir
        # One the loader lands in: the only entry handed back.
        $clean = Join-Path $d 'clean.ps1'
        Write-Utf8 $clean "# mine`r`n"
        $refused = Join-Path $d 'refused.ps1'
        Write-Utf8 $refused $script:half
        # A directory where the profile should be: reading it throws.
        $failed = Join-Path $d 'failed.ps1'
        New-Item -ItemType Directory -Path $failed | Out-Null
        $planned = @(
            [pscustomobject]@{ Label = 'PowerShell 7 (preview)'; ProfilePath = $clean; Engines = @() }
            [pscustomobject]@{ Label = 'PowerShell 7'; ProfilePath = $refused; Engines = @() }
            [pscustomobject]@{ Label = 'Windows PowerShell 5.1'; ProfilePath = $failed; Engines = @() }
        )
        $out = @(Register-InstallProfiles -Planned $planned -InstallDir $d `
            -LoaderBegin $script:begin -LoaderEnd $script:end -LoaderBody $script:body `
            -LoaderImport "Import-Module 'X' -DisableNameChecking" 6>&1)
        $lines = @($out | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } |
            ForEach-Object { "$($_.MessageData)" })
        $objects = @($out | Where-Object { $_ -isnot [System.Management.Automation.InformationRecord] })
        $objects.Count | Should -Be 1 -Because 'the loader landed in one file'
        $objects[0].ProfilePath | Should -Be $clean
        [System.IO.File]::ReadAllText($clean) | Should -Match ([regex]::Escape($script:body))

        $lines | Should -Contain ("  ! $refused has a TerminalStyles BEGIN marker with no matching END.")
        $lines | Should -Contain "    Nothing was written. Complete or delete that block by hand and run this"
        $lines | Should -Contain "    again -- registering around it would leave two markers we cannot tell apart."
        $lines | Should -Contain "  TerminalStyles is installed, but will NOT auto-load in:"
        $lines | Should -Not -Contain ("    PowerShell 7 (preview)  ($clean)") -Because 'it will auto-load there'

        # Each file directly above the advice that fits it, and that advice
        # given once: "Fix the permissions" is no remedy for a half-written
        # block, and listed together the refused file's row sat right above it.
        $refusedAt = [array]::IndexOf($lines, "    PowerShell 7  ($refused)")
        $failedAt  = [array]::IndexOf($lines, "    Windows PowerShell 5.1  ($failed)")
        $refusedAt | Should -BeGreaterOrEqual 0
        $failedAt  | Should -BeGreaterOrEqual 0
        $lines[$refusedAt + 1] | Should -BeExactly '  Complete or delete the half-written block by hand, then re-run the installer.'
        $lines[$failedAt + 1]  | Should -BeExactly '  Fix the permissions and re-run the installer, or add this line yourself:'
        $lines[$failedAt + 2]  | Should -BeExactly "    Import-Module 'X' -DisableNameChecking"
        @($lines | Where-Object { $_ -like '*Fix the permissions*' }).Count | Should -Be 1
        @($lines | Where-Object { $_ -like '*Complete or delete the half-written block by hand, then re-run the installer.*' }).Count | Should -Be 1
    }
}
