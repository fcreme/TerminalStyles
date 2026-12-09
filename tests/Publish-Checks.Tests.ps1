#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Covers scripts/publish-checks.ps1: the checks scripts/publish.ps1 runs before
# it publishes. Task 1 covers Resolve-PublishApiKey: the hidden key is read
# whole on every system, and a key that is clearly cut short is refused
# without its text appearing in the message.

BeforeAll {
    . (Join-Path (Split-Path $PSScriptRoot -Parent) 'scripts/publish-checks.ps1')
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
