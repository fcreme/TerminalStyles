#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Runs scripts/publish.ps1 end to end, with -WhatIf, inside a throwaway git repo
# under $TestDrive, and checks what it refuses before it stages anything.
# The script is only ever run from a fixture copy: never from the real checkout,
# and never without -WhatIf, so nothing here can reach the Gallery.

BeforeAll {
    $script:realRepo = Split-Path $PSScriptRoot -Parent
    $script:enc = [System.Text.UTF8Encoding]::new($false)

    function script:New-File {
        param([string]$Path, [string]$Content = 'x')
        $dir = Split-Path -Parent $Path
        if ($dir -and -not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        [System.IO.File]::WriteAllText($Path, $Content, $script:enc)
    }

    # stderr to $null and judge by exit code. Continue, because on 5.1 even a
    # redirected stderr line is an error record, and under Stop it would end
    # the helper before the exit code is read.
    function script:Invoke-Git {
        param([Parameter(ValueFromRemainingArguments = $true)][string[]]$GitArgs)
        $ErrorActionPreference = 'Continue'
        & git @GitArgs 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "git $($GitArgs -join ' ') failed ($LASTEXITCODE)" }
    }

    # A committed repo that holds just enough of the module for publish.ps1 to
    # stage it. Every call gets a fresh folder.
    #
    # NotAManifestKey is there on purpose: Test-ModuleManifest refuses it, so a
    # run that passes every check stops right after staging, before the smoke
    # test starts another engine.
    function script:New-PublishFixture {
        param(
            [string]$Version = '1.2.3',
            [string]$Notes = 'v1.2.3: Stub notes.',
            [string]$Unreleased = ''
        )
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null

        script:New-File (Join-Path $root '.gitignore') "out/`n"
        foreach ($f in 'TerminalStyles.psm1', 'tstyles.ps1', 'terminals.ps1', 'apply.ps1',
                       'lib/stub.ps1', 'styles/stub/prompt.sh', 'shell/tstyles.sh') {
            script:New-File (Join-Path $root $f) '# stub'
        }
        script:New-File (Join-Path $root 'README.md') 'stub'
        script:New-File (Join-Path $root 'LICENSE') 'stub'
        script:New-File (Join-Path $root 'fonts.json') '{"fonts":[]}'
        script:New-File (Join-Path $root 'CHANGELOG.md') (
            "# Changelog`n`n## [Unreleased]`n`n$Unreleased`n`n## [$Version] - 2026-12-09`n`n- Stub.`n")

        foreach ($s in 'publish.ps1', 'Get-PublishStagePlan.ps1', 'publish-checks.ps1') {
            script:New-File (Join-Path $root "scripts/$s") ([System.IO.File]::ReadAllText((Join-Path $script:realRepo "scripts/$s")))
        }

        $notesEsc = $Notes -replace "'", "''"
        script:New-File (Join-Path $root 'TerminalStyles.psd1') @"
@{
    RootModule      = 'TerminalStyles.psm1'
    ModuleVersion   = '$Version'
    GUID            = 'b0b0b0b0-0000-4000-8000-000000000001'
    NotAManifestKey = 'Test-ModuleManifest refuses this key, so a run that passes every check stops right after staging'
    PrivateData     = @{ PSData = @{ ReleaseNotes = '$notesEsc' } }
}
"@

        script:Invoke-Git -C $root init --quiet
        script:Invoke-Git -C $root config user.email 'test@example.com'
        script:Invoke-Git -C $root config user.name 'Test'
        script:Invoke-Git -C $root config core.autocrlf false
        script:Invoke-Git -C $root add -A
        script:Invoke-Git -C $root commit -m init --quiet
        return $root
    }
}

Describe 'publish.ps1 refuses a tree that differs from its commit' {
    BeforeAll {
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) { $script:noGit = $true }
    }
    BeforeEach {
        if ($script:noGit) { Set-ItResult -Skipped -Because 'git is not available'; return }
    }

    It 'refuses a tracked file edited and not committed, in a dry run too' {
        $root = New-PublishFixture
        $publish = Join-Path $root 'scripts/publish.ps1'
        [System.IO.File]::AppendAllText((Join-Path $root 'lib/stub.ps1'), "`n# not committed")
        { & $publish -WhatIf 6>$null } | Should -Throw -ExpectedMessage '*differ from the commit*lib/stub.ps1*'
        [System.IO.Directory]::Exists((Join-Path $root 'out/TerminalStyles')) | Should -BeFalse
    }
    It 'refuses a file that was git-added and never committed' {
        $root = New-PublishFixture
        $publish = Join-Path $root 'scripts/publish.ps1'
        script:New-File (Join-Path $root 'lib/added.ps1') '# added'
        script:Invoke-Git -C $root add 'lib/added.ps1'
        { & $publish -WhatIf 6>$null } | Should -Throw -ExpectedMessage '*lib/added.ps1*'
    }
    It 'removes the previous stage even when it refuses' {
        $root = New-PublishFixture
        $publish = Join-Path $root 'scripts/publish.ps1'
        script:New-File (Join-Path $root 'out/TerminalStyles/TerminalStyles.psd1') 'stale'
        [System.IO.File]::AppendAllText((Join-Path $root 'lib/stub.ps1'), "`n# not committed")
        { & $publish -WhatIf 6>$null } | Should -Throw -ExpectedMessage '*lib/stub.ps1*'
        [System.IO.Directory]::Exists((Join-Path $root 'out/TerminalStyles')) | Should -BeFalse
    }
    It 'refuses release notes written for another version' {
        $root = New-PublishFixture -Version '1.2.3' -Notes 'v1.2.2: Older.'
        { & (Join-Path $root 'scripts/publish.ps1') -WhatIf 6>$null } | Should -Throw -ExpectedMessage '*are for 1.2.2, not 1.2.3*Nothing was staged*'
        [System.IO.Directory]::Exists((Join-Path $root 'out/TerminalStyles')) | Should -BeFalse
    }
    It 'refuses entries under Unreleased before staging anything' {
        $root = New-PublishFixture -Unreleased '- Pending change.'
        { & (Join-Path $root 'scripts/publish.ps1') -WhatIf 6>$null } | Should -Throw -ExpectedMessage '*still has 1 entry under*Nothing was staged*'
        [System.IO.Directory]::Exists((Join-Path $root 'out/TerminalStyles')) | Should -BeFalse
    }
    It 'gets past every check on a tree that matches its commit' {
        $root = New-PublishFixture
        $publish = Join-Path $root 'scripts/publish.ps1'
        $err = $null
        try { & $publish -WhatIf 6>$null } catch { $err = $_.Exception.Message }
        $err | Should -Not -BeNullOrEmpty -Because 'the fixture manifest stops Test-ModuleManifest'
        $err | Should -Not -BeLike '*differ from the commit*'
        $err | Should -Not -BeLike '*ReleaseNotes*'
        $err | Should -Not -BeLike '*still has*'
        [System.IO.File]::Exists((Join-Path $root 'out/TerminalStyles/lib/stub.ps1')) | Should -BeTrue
    }
}
