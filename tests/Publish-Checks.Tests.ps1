#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Covers scripts/publish-checks.ps1: the checks scripts/publish.ps1 runs before
# it publishes.
#
#   Resolve-PublishApiKey: the hidden key is read whole on every system, and a
#     key that is clearly cut short is refused without its text appearing in
#     the message.
#   Get-PublishTreeChange: names every file under the given paths that differs
#     from HEAD (edited, added and never committed, deleted, untracked and not
#     ignored), and nothing else.
#   Get-ReleaseNotesProblem: answers whether the release notes belong to the
#     version, with a sentence that says which version they were written for
#     when they are another one's, and nothing when they are right.

BeforeAll {
    . (Join-Path (Split-Path $PSScriptRoot -Parent) 'scripts/publish-checks.ps1')

    $script:enc = [System.Text.UTF8Encoding]::new($false)

    function script:New-File {
        param([string]$Path, [string]$Content = 'x')
        $dir = Split-Path -Parent $Path
        if ($dir -and -not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        [System.IO.File]::WriteAllText($Path, $Content, $script:enc)
    }

    # stderr to $null and judge by exit code: 5.1 turns native stderr into a
    # terminating error under $ErrorActionPreference = 'Stop'.
    function script:Invoke-Git {
        param([Parameter(ValueFromRemainingArguments = $true)][string[]]$GitArgs)
        & git @GitArgs 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "git $($GitArgs -join ' ') failed ($LASTEXITCODE)" }
    }

    function script:New-TreeFixture {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        script:New-File (Join-Path $root '.gitignore') "styles/**/background.*`n"
        script:New-File (Join-Path $root 'lib/a.ps1') '# a'
        script:New-File (Join-Path $root 'lib/b.ps1') '# b'
        script:New-File (Join-Path $root 'styles/eva/theme.json') '{}'
        script:New-File (Join-Path $root 'CHANGELOG.md') '# Changelog'
        script:New-File (Join-Path $root 'tests/t.ps1') '# t'
        script:Invoke-Git -C $root init --quiet
        script:Invoke-Git -C $root config user.email 'test@example.com'
        script:Invoke-Git -C $root config user.name 'Test'
        script:Invoke-Git -C $root config core.autocrlf false
        script:Invoke-Git -C $root add -A
        script:Invoke-Git -C $root commit -m init --quiet
        return $root
    }
}

Describe 'Resolve-PublishApiKey' {
    It 'reads a hidden key whole on every system' {
        Mock Test-PublishConsole { $true }
        Mock Read-Host { ConvertTo-SecureString ('oy2' + ('k' * 43)) -AsPlainText -Force }
        Resolve-PublishApiKey | Should -Be ('oy2' + ('k' * 43))
        Should -Invoke Read-Host -Times 1 -Exactly
    }
    It 'returns a key passed with -ApiKey without prompting' {
        Mock Read-Host { throw 'prompted' }
        Resolve-PublishApiKey -ApiKey ('k' * 46) | Should -Be ('k' * 46)
        Should -Invoke Read-Host -Times 0 -Exactly
    }
    It 'refuses a passed key shorter than 20 characters, giving its length and not its text' {
        $err = $null
        try { Resolve-PublishApiKey -ApiKey 'abc123def' } catch { $err = $_.Exception.Message }
        $err | Should -BeLike '*9 characters long*'
        $err | Should -Not -BeLike '*abc123def*'
    }
    It 'refuses a key from the prompt that was cut short' {
        Mock Test-PublishConsole { $true }
        Mock Read-Host { ConvertTo-SecureString 'o' -AsPlainText -Force }
        { Resolve-PublishApiKey } | Should -Throw -ExpectedMessage '*is 1 character long,*'
    }
    It 'takes a key of 20 characters and refuses one of 19' {
        Resolve-PublishApiKey -ApiKey ('k' * 20) | Should -Be ('k' * 20)
        { Resolve-PublishApiKey -ApiKey ('k' * 19) } | Should -Throw -ExpectedMessage '*19 characters long*'
    }
    It 'refuses before prompting when there is no console' {
        Mock Test-PublishConsole { $false }
        Mock Read-Host { throw 'prompted' }
        { Resolve-PublishApiKey } | Should -Throw -ExpectedMessage 'No console to prompt*'
        Should -Invoke Read-Host -Times 0 -Exactly
    }
    It 'refuses an empty answer' {
        Mock Test-PublishConsole { $true }
        Mock Read-Host { New-Object System.Security.SecureString }
        { Resolve-PublishApiKey } | Should -Throw -ExpectedMessage 'No API key provided.'
    }
}

Describe 'Get-PublishTreeChange' {
    BeforeAll {
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) { $script:noGit = $true }
        $script:paths = @('lib', 'styles', 'CHANGELOG.md')
    }
    BeforeEach {
        if ($script:noGit) { Set-ItResult -Skipped -Because 'git is not available'; return }
        $script:root = script:New-TreeFixture
    }

    It 'returns nothing for a tree that matches its commit' {
        @(Get-PublishTreeChange -RepoRoot $script:root -Path $script:paths).Count | Should -Be 0
    }
    It 'names a tracked file edited and not committed' {
        script:New-File (Join-Path $script:root 'lib/a.ps1') "# a`n# edited"
        (@(Get-PublishTreeChange -RepoRoot $script:root -Path $script:paths) -join '|') | Should -Be 'lib/a.ps1'
    }
    It 'names a file that was git-added and never committed' {
        script:New-File (Join-Path $script:root 'lib/new.ps1') '# new'
        script:Invoke-Git -C $script:root add 'lib/new.ps1'
        (@(Get-PublishTreeChange -RepoRoot $script:root -Path $script:paths) -join '|') | Should -Be 'lib/new.ps1'
    }
    It 'names a tracked file deleted from disk' {
        Remove-Item -LiteralPath (Join-Path $script:root 'lib/b.ps1')
        (@(Get-PublishTreeChange -RepoRoot $script:root -Path $script:paths) -join '|') | Should -Be 'lib/b.ps1'
    }
    It 'names an untracked file that is not ignored' {
        script:New-File (Join-Path $script:root 'styles/eva/extra.json') '{}'
        (@(Get-PublishTreeChange -RepoRoot $script:root -Path $script:paths) -join '|') | Should -Be 'styles/eva/extra.json'
    }
    It 'ignores an ignored file under a checked folder' {
        script:New-File (Join-Path $script:root 'styles/eva/background.gif') 'GIF89a'
        @(Get-PublishTreeChange -RepoRoot $script:root -Path $script:paths).Count | Should -Be 0
    }
    It 'ignores changes outside the paths it is given' {
        script:New-File (Join-Path $script:root 'tests/t.ps1') "# t`n# edited"
        script:New-File (Join-Path $script:root 'notes.txt') 'untracked'
        @(Get-PublishTreeChange -RepoRoot $script:root -Path $script:paths).Count | Should -Be 0
    }
    It 'checks a single file given by name' {
        script:New-File (Join-Path $script:root 'CHANGELOG.md') "# Changelog`n- edited"
        (@(Get-PublishTreeChange -RepoRoot $script:root -Path $script:paths) -join '|') | Should -Be 'CHANGELOG.md'
    }
    It 'throws when the folder is not a git repo' {
        $plain = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Path $plain -Force | Out-Null
        { Get-PublishTreeChange -RepoRoot $plain -Path $script:paths } | Should -Throw -ExpectedMessage 'git status failed in*'
    }
}

Describe 'Get-ReleaseNotesProblem' {
    It 'accepts notes that open with v<version>:' {
        Get-ReleaseNotesProblem -Notes 'v1.2.3: Faster picker.' -Version '1.2.3' | Should -BeNullOrEmpty
    }
    It 'names the version the notes were written for' {
        Get-ReleaseNotesProblem -Notes 'v1.2.2: Older.' -Version '1.2.3' |
            Should -Be "The ReleaseNotes in TerminalStyles.psd1 are for 1.2.2, not 1.2.3. Write the notes for 1.2.3, opening with 'v1.2.3: '."
    }
    It 'does not take notes for 1.2.30 as notes for 1.2.3' {
        Get-ReleaseNotesProblem -Notes 'v1.2.30: Later.' -Version '1.2.3' | Should -BeLike '*are for 1.2.30, not 1.2.3.*'
    }
    It 'reads the dots in the version as dots' {
        Get-ReleaseNotesProblem -Notes 'v1x2x3: Odd.' -Version '1.2.3' |
            Should -Be "The ReleaseNotes in TerminalStyles.psd1 do not open with 'v1.2.3:'. Open them with 'v1.2.3: ', so nobody can mistake them for another version's."
    }
    It 'calls blank notes missing' -ForEach @(@{ Notes = $null }, @{ Notes = '' }, @{ Notes = '   ' }) {
        Get-ReleaseNotesProblem -Notes $Notes -Version '1.2.3' |
            Should -Be "TerminalStyles.psd1 has no ReleaseNotes. Write the notes for 1.2.3, opening with 'v1.2.3: '."
    }
}
