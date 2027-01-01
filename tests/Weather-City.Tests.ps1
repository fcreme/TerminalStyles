# Pester 5 tests: the city question, -City, and an apply that follows the
# weather.
#
# No network: Invoke-WeatherRequest is mocked (the fake service). No console:
# Test-InteractiveConsole and Read-Host are mocked. Data root under $TestDrive.
#
# The promises pinned here:
#   * the user is told which service is contacted and what is sent BEFORE
#     anything is sent, and is asked for the city once;
#   * the time zone only suggests -- nothing is kept that the user did not
#     confirm;
#   * only an explicit "none" (or -City "") is remembered as a no; a typo, a
#     network failure or an unanswered question asks again next time;
#   * nothing asks, and nothing reaches the network, unless the user typed
#     `tstyles <style>`: not `tstyles random`, not the picker, not apply.ps1,
#     not a session with no console;
#   * the success line names a weather scene only when the weather was really
#     read.

#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeDiscovery {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}

BeforeAll {
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $script:repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
}

InModuleScope TerminalStyles {
Describe 'a style that follows the weather' {

    BeforeEach {
        $script:TStylesDataRoot = Join-Path $TestDrive ('data-' + [guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Force -Path $script:TStylesDataRoot | Out-Null
        $script:TStylesCurrent = Join-Path $script:TStylesDataRoot 'current-style.ps1'
        $utf8 = [System.Text.UTF8Encoding]::new($false)

        # fx: night + rain scenes, so it follows the weather.
        $script:fx = Join-Path $script:TStylesDataRoot 'styles/fx'
        foreach ($s in 'night', 'rain') {
            New-Item -ItemType Directory -Force -Path (Join-Path $script:fx "scenes/$s") | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $script:fx "scenes/$s/scheme.json"),
                '{"background":"#202020","foreground":"#e0e0e0"}', $utf8)
        }
        [System.IO.File]::WriteAllText((Join-Path $script:fx 'scheme.json'),
            '{"name":"fx","background":"#101010","foreground":"#f0f0f0"}', $utf8)

        # hours: a night scene only. It has scenes but no weather ones.
        $script:hours = Join-Path $script:TStylesDataRoot 'styles/hours'
        New-Item -ItemType Directory -Force -Path (Join-Path $script:hours 'scenes/night') | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $script:hours 'scenes/night/scheme.json'),
            '{"background":"#202020","foreground":"#e0e0e0"}', $utf8)
        [System.IO.File]::WriteAllText((Join-Path $script:hours 'scheme.json'),
            '{"name":"hours","background":"#101010","foreground":"#f0f0f0"}', $utf8)

        foreach ($n in 'fx', 'hours') { Clear-PendingStyleScene -StyleName $n }

        $script:hostLines = [System.Collections.Generic.List[string]]::new()
        $script:answers   = [System.Collections.Generic.Queue[string]]::new()
        $script:asked     = [System.Collections.Generic.List[string]]::new()
        $script:requests  = [System.Collections.Generic.List[string]]::new()
        # What had been printed when the first request went out.
        $script:saidBeforeFirstRequest = $null

        Mock Write-Host { $script:hostLines.Add("$Object") }
        Mock Test-InteractiveConsole { $true }
        Mock Get-TimeZoneCitySuggestion { 'Madrid' }
        Mock Read-Host {
            $script:asked.Add("$Prompt")
            if ($script:answers.Count -eq 0) { throw "Read-Host asked a question the test did not expect: $Prompt" }
            $script:answers.Dequeue()
        }
        Mock Invoke-WeatherRequest {
            if ($script:requests.Count -eq 0) { $script:saidBeforeFirstRequest = ($script:hostLines -join "`n") }
            $script:requests.Add($Uri)
            if ($Uri -match 'geocoding-api') {
                if ($Uri -match 'name=Madrid') {
                    return [pscustomobject]@{ results = @([pscustomobject]@{ name = 'Madrid'; country = 'Spain'; latitude = 40.4165; longitude = -3.70256 }) }
                }
                if ($Uri -match 'name=Oslo') {
                    return [pscustomobject]@{ results = @([pscustomobject]@{ name = 'Oslo'; country = 'Norway'; latitude = 59.91273; longitude = 10.74609 }) }
                }
                return [pscustomobject]@{ generationtime_ms = 0.3 }
            }
            [pscustomobject]@{ current = [pscustomobject]@{ weather_code = 63 } }
        }
        function script:Set-Answers { foreach ($a in $args) { $script:answers.Enqueue([string]$a) } }
        function script:Get-Said { $script:hostLines -join "`n" }
    }

    Context 'Test-StyleFollowsWeather' {
        It 'is true for a style with a rain, snow, storm or fog scene' {
            Test-StyleFollowsWeather -StyleDir $script:fx | Should -BeTrue
        }
        It 'is false for a style whose scenes are all times of day' {
            Test-StyleFollowsWeather -StyleDir $script:hours | Should -BeFalse
        }
    }

    Context 'the first-run question (Initialize-StyleWeather)' {
        It 'says which service and what is sent before anything is sent, then keeps the confirmed city' {
            Set-Answers '' 'y'
            Initialize-StyleWeather -StyleDir $script:fx
            $script:saidBeforeFirstRequest | Should -Match 'Open-Meteo'
            $script:saidBeforeFirstRequest | Should -Match 'coordinates'
            $script:saidBeforeFirstRequest | Should -Match 'name'
            $script:asked[0] | Should -Match '\[Madrid\]'
            $script:asked[1] | Should -Match 'Madrid, Spain'
            $s = Read-WeatherSettings
            $s.City     | Should -BeExactly 'Madrid'
            $s.Latitude | Should -Be 40.4
            Get-Said | Should -Match 'tstyles fx -City'
        }

        It 'takes a typed city over the suggestion' {
            Set-Answers 'Oslo' ''
            Initialize-StyleWeather -StyleDir $script:fx
            (Read-WeatherSettings).City | Should -BeExactly 'Oslo'
            $script:requests[0] | Should -Match 'name=Oslo'
        }

        It 'keeps nothing the user did not confirm: "n" asks once more, a second "n" leaves no city' {
            Set-Answers '' 'n' 'Madrid' 'n'
            Initialize-StyleWeather -StyleDir $script:fx
            $s = Read-WeatherSettings
            $s.City     | Should -BeNullOrEmpty
            $s.Declined | Should -BeFalse -Because 'the question is asked again next time'
            Get-Said | Should -Match 'clock'
        }

        It 'asks once more when no such place is found, then gives up for this run only' {
            Set-Answers 'Qwertyuiop' 'Asdfghjkl'
            Initialize-StyleWeather -StyleDir $script:fx
            @($script:asked).Count | Should -Be 2
            Get-Said | Should -Match "No place called 'Qwertyuiop'"
            (Read-WeatherSettings).Declined | Should -BeFalse
            (Read-WeatherSettings).City     | Should -BeNullOrEmpty
        }

        It 'remembers "<Answer>" as a no, and sends nothing' -ForEach @(
            @{ Answer = 'none' }, @{ Answer = 'NONE' }, @{ Answer = ' none ' }
        ) {
            Set-Answers $Answer
            Initialize-StyleWeather -StyleDir $script:fx
            (Read-WeatherSettings).Declined | Should -BeTrue
            @($script:requests).Count | Should -Be 0
            Get-Said | Should -Match 'tstyles fx -City'
        }

        It 'does not ask again once declined' {
            Save-WeatherSettings -Declined | Out-Null
            Initialize-StyleWeather -StyleDir $script:fx
            @($script:asked).Count | Should -Be 0
            @($script:hostLines).Count | Should -Be 0
        }

        It 'does not ask again once a city is stored' {
            Save-WeatherSettings -City 'Madrid' -Country 'Spain' -Latitude 40.4 -Longitude -3.7 | Out-Null
            Initialize-StyleWeather -StyleDir $script:fx
            @($script:asked).Count | Should -Be 0
        }

        It 'uses the clock and asks again next time when the service cannot be reached' {
            Mock Invoke-WeatherRequest { throw 'timed out' }
            Set-Answers ''
            Initialize-StyleWeather -StyleDir $script:fx
            @($script:asked).Count | Should -Be 1
            Get-Said | Should -Match 'Could not reach Open-Meteo'
            (Read-WeatherSettings).Declined | Should -BeFalse
            (Read-WeatherSettings).City     | Should -BeNullOrEmpty
        }

        It 'skips this run, and asks again next time, on an empty answer with nothing to suggest' {
            Mock Get-TimeZoneCitySuggestion { $null }
            Set-Answers ''
            Initialize-StyleWeather -StyleDir $script:fx
            $script:asked[0] | Should -Not -Match '\[\]'
            @($script:requests).Count | Should -Be 0
            (Read-WeatherSettings).Declined | Should -BeFalse
        }

        It 'neither asks nor prints in a session with no console' {
            Mock Test-InteractiveConsole { $false }
            Initialize-StyleWeather -StyleDir $script:fx
            @($script:asked).Count | Should -Be 0
            @($script:hostLines).Count | Should -Be 0
            @($script:requests).Count | Should -Be 0
        }

        It 'does not ask for a style that does not follow the weather' {
            Initialize-StyleWeather -StyleDir $script:hours
            @($script:asked).Count | Should -Be 0
            @($script:hostLines).Count | Should -Be 0
        }

        It 'says so, and keeps no city, when the city could not be saved' {
            Mock Save-WeatherSettings { $false }
            Set-Answers '' 'y'
            Initialize-StyleWeather -StyleDir $script:fx
            Get-Said | Should -Not -Match 'City saved'
            Get-Said | Should -Match 'could not be saved'
        }
    }

    Context 'Set-WeatherCity (-City)' {
        It 'looks the city up, keeps it and names what it found, without asking' {
            Set-WeatherCity -Name 'Oslo' -StyleName 'fx'
            (Read-WeatherSettings).City | Should -BeExactly 'Oslo'
            Get-Said | Should -Match 'Oslo, Norway'
            @($script:asked).Count | Should -Be 0
        }

        It 'works with no console' {
            Mock Test-InteractiveConsole { $false }
            Set-WeatherCity -Name 'Oslo' -StyleName 'fx'
            (Read-WeatherSettings).City | Should -BeExactly 'Oslo'
        }

        It 'forgets the city and turns the lookup off for an empty name' {
            Save-WeatherSettings -City 'Madrid' -Country 'Spain' -Latitude 40.4 -Longitude -3.7 | Out-Null
            Set-WeatherCity -Name '' -StyleName 'fx'
            $s = Read-WeatherSettings
            $s.Declined | Should -BeTrue
            $s.City     | Should -BeNullOrEmpty
            @($script:requests).Count | Should -Be 0
            Get-Said | Should -Match 'clock'
        }

        It 'leaves the stored city alone and says so when <Case>' -ForEach @(
            @{ Case = 'no such place is found';          Name = 'Qwertyuiop'; Fail = $false; Says = "No place called 'Qwertyuiop'" }
            @{ Case = 'the service cannot be reached';   Name = 'Oslo';       Fail = $true;  Says = 'Could not reach Open-Meteo' }
        ) {
            Save-WeatherSettings -City 'Madrid' -Country 'Spain' -Latitude 40.4 -Longitude -3.7 | Out-Null
            if ($Fail) { Mock Invoke-WeatherRequest { throw 'timed out' } }
            Set-WeatherCity -Name $Name -StyleName 'fx'
            (Read-WeatherSettings).City | Should -BeExactly 'Madrid'
            Get-Said | Should -Match ([regex]::Escape($Says))
            Get-Said | Should -Match 'unchanged'
        }
    }

    Context 'Update-StyleScene' {
        BeforeEach {
            $script:midnight = [datetime]::new(2026, 6, 21, 23, 30, 0, [System.DateTimeKind]::Utc)
            $script:noonUtc  = [datetime]::new(2026, 6, 21, 12, 0, 0, [System.DateTimeKind]::Utc)
        }

        It 'with -Lookup reads the weather and chooses its scene' {
            Save-WeatherSettings -City 'Madrid' -Country 'Spain' -Latitude 40.4 -Longitude -3.7 | Out-Null
            $r = Update-StyleScene -StyleDir $script:fx -Now $script:midnight -Lookup
            $r.Scene | Should -BeExactly 'rain'
            $r.Time  | Should -BeExactly 'night'
            @($script:requests).Count | Should -Be 1
        }

        It 'without -Lookup never reaches the network, and goes by the sun at the stored city' {
            Save-WeatherSettings -City 'Madrid' -Country 'Spain' -Latitude 40.4 -Longitude -3.7 | Out-Null
            $r = Update-StyleScene -StyleDir $script:fx -Now $script:midnight
            $r.Scene | Should -BeExactly 'night'
            @($script:requests).Count | Should -Be 0
        }

        It 'without -Lookup still uses weather fetched within the hour' {
            Save-WeatherSettings -City 'Madrid' -Country 'Spain' -Latitude 40.4 -Longitude -3.7 `
                -WeatherCode 63 -FetchedAt $script:midnight.AddMinutes(-20) | Out-Null
            (Update-StyleScene -StyleDir $script:fx -Now $script:midnight).Scene | Should -BeExactly 'rain'
            @($script:requests).Count | Should -Be 0
        }

        It 'goes by the clock, naming no weather scene, when the lookup fails' {
            Save-WeatherSettings -City 'Madrid' -Country 'Spain' -Latitude 40.4 -Longitude -3.7 | Out-Null
            Mock Invoke-WeatherRequest { throw 'timed out' }
            $r = Update-StyleScene -StyleDir $script:fx -Now $script:midnight -Lookup
            $r.Scene | Should -BeExactly 'night'
        }

        It 'does not ask the weather for a style with no weather scene, but uses the city''s sun' {
            Save-WeatherSettings -City 'Madrid' -Country 'Spain' -Latitude 40.4 -Longitude -3.7 | Out-Null
            (Update-StyleScene -StyleDir $script:hours -Now $script:midnight -Lookup).Scene | Should -BeExactly 'night'
            (Update-StyleScene -StyleDir $script:hours -Now $script:noonUtc -Lookup).Scene  | Should -BeExactly 'day'
            @($script:requests).Count | Should -Be 0
        }

        It 'goes by the fixed hours when there is no city' {
            $r = Update-StyleScene -StyleDir $script:fx -Now ([datetime]::new(2026, 6, 21, 23, 0, 0)) -Lookup
            $r.Scene | Should -BeExactly 'night'
            @($script:requests).Count | Should -Be 0
        }
    }

    Context 'applying' {
        BeforeEach {
            Mock Get-TerminalKind { 'AppleTerminal' }
            Mock Write-HostOscPacket { $true }
            Mock Get-StyleBundledBackground { $null }
            Mock Show-UpdateNoticeIfAvailable { }
            Mock Invoke-StagedCopiesRefresh { }
            Mock Get-SceneForMoment -ParameterFilter { $PesterBoundParameters.ContainsKey('WeatherCode') } {
                [pscustomobject]@{ Scene = 'rain'; Time = 'night' }
            }
            Mock Get-SceneForMoment { [pscustomobject]@{ Scene = 'night'; Time = 'night' } }
        }

        It '`tstyles fx` asks for the city, reads the weather and names the scene' {
            Set-Answers '' 'y'
            Invoke-TerminalStyle fx
            (Read-WeatherSettings).City | Should -BeExactly 'Madrid'
            $script:hostLines | Should -Contain 'fx (night, rain)'
        }

        It '`tstyles fx -City Oslo` sets the city without asking, then applies' {
            Invoke-TerminalStyle fx -City Oslo
            (Read-WeatherSettings).City | Should -BeExactly 'Oslo'
            @($script:asked).Count | Should -Be 0
            $script:hostLines | Should -Contain 'fx (night, rain)'
        }

        It '`tstyles fx -City ""` forgets the city and applies by the clock' {
            Save-WeatherSettings -City 'Madrid' -Country 'Spain' -Latitude 40.4 -Longitude -3.7 | Out-Null
            Invoke-TerminalStyle fx -City ''
            (Read-WeatherSettings).Declined | Should -BeTrue
            $script:hostLines | Should -Contain 'fx (night)'
            @($script:requests).Count | Should -Be 0
        }

        It 'names no weather scene when the weather could not be read' {
            Save-WeatherSettings -City 'Madrid' -Country 'Spain' -Latitude 40.4 -Longitude -3.7 | Out-Null
            Mock Invoke-WeatherRequest { throw 'timed out' }
            Invoke-TerminalStyle fx
            $script:hostLines | Should -Contain 'fx (night)'
            $script:hostLines | Should -Not -Contain 'fx (night, rain)'
        }

        It 'Apply-StyleDirect without -Weather neither asks nor reaches the network' {
            Apply-StyleDirect -StyleName 'fx'
            @($script:asked).Count    | Should -Be 0
            @($script:requests).Count | Should -Be 0
            $script:hostLines | Should -Contain 'fx (night)'
        }

        It '`tstyles random` neither asks nor reaches the network' {
            Mock Get-AvailableStyles { @(Get-Item -LiteralPath $script:fx) }
            Invoke-TerminalStyle random
            @($script:asked).Count    | Should -Be 0
            @($script:requests).Count | Should -Be 0
        }

        It 'refuses -City with <Command>, which applies no style' -ForEach @(
            @{ Command = 'list' }, @{ Command = 'current' }, @{ Command = 'random' }, @{ Command = 'tune' }
        ) {
            { Invoke-TerminalStyle $Command -City Oslo } | Should -Throw '*-City*'
            @($script:requests).Count | Should -Be 0
        }

        It 'refuses -City with no style at all' {
            { Invoke-TerminalStyle -City Oslo } | Should -Throw '*-City*'
        }
    }
}
}

Describe 'who may ask the weather' {
    It 'only the named apply passes -Weather to Apply-StyleDirect' {
        $root = Split-Path $PSScriptRoot -Parent
        $hits = @()
        foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $root 'lib') -Filter '*.ps1') + @(Get-Item (Join-Path $root 'tstyles.ps1'), (Join-Path $root 'terminals.ps1'), (Join-Path $root 'apply.ps1'))) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
            $hits += @($ast.FindAll({ param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and
                $n.GetCommandName() -eq 'Apply-StyleDirect' -and $n.Extent.Text -match '-Weather\b' }, $true) |
                ForEach-Object { "$($f.Name)" })
        }
        $hits | Should -Be @('tstyles.ps1')
    }

    It 'apply.ps1 chooses its scene without -Lookup' {
        $root = Split-Path $PSScriptRoot -Parent
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'apply.ps1'), [ref]$null, [ref]$null)
        $calls = @($ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Update-StyleScene' }, $true))
        $calls.Count | Should -Be 1
        $calls[0].Extent.Text | Should -Not -Match '-Lookup'
    }
}

Describe 'what the user is told about the weather' {
    BeforeAll {
        $script:root = Split-Path $PSScriptRoot -Parent
        # Line breaks folded, so a sentence wrapped in the page still matches.
        $script:wiki = [System.IO.File]::ReadAllText((Join-Path $script:root 'docs/wiki/Using-tstyles.md')) -replace '\s+', ' '
    }

    It '`tstyles help apply` documents -City, and how to forget the city' {
        $help = InModuleScope TerminalStyles { Show-TerminalStyleHelp -Command 'apply' 6>&1 | Out-String -Width 500 }
        $help | Should -Match '-City <name>'
        $help | Should -Match "-City ''"
        $help | Should -Match 'Open-Meteo'
    }

    It 'the wiki names the service, its terms and the credit it asks for' {
        $script:wiki | Should -Match 'Open-Meteo'
        $script:wiki | Should -Match 'non-commercial'
        $script:wiki | Should -Match '\[Weather data by Open-Meteo\.com\]\(https://open-meteo\.com/\)'
    }

    It 'the wiki says what is sent in the words the code uses' {
        # The User-Agent and the two hosts, read from the one function that
        # makes the request, so the page cannot drift from it.
        $src = [System.IO.File]::ReadAllText((Join-Path $script:root 'lib/weather.ps1'))
        $src | Should -Match "-UserAgent 'TerminalStyles-Weather'"
        $script:wiki | Should -Match 'TerminalStyles-Weather'
        foreach ($h in 'api.open-meteo.com', 'geocoding-api.open-meteo.com') {
            $src         | Should -Match ([regex]::Escape("'$h'"))
            $script:wiki | Should -Match ([regex]::Escape($h))
        }
        $script:wiki | Should -Match 'tenth of a degree'
        $script:wiki | Should -Match 'weather\.json'
        $script:wiki | Should -Match 'once an hour|60 minutes'
    }

    It 'the wiki does not claim a bundled style follows the weather while none does' {
        $styles = Join-Path $script:root 'styles'
        $following = @(Get-ChildItem -LiteralPath $styles -Directory | Where-Object {
            $d = $_.FullName
            @('rain', 'snow', 'storm', 'fog' | Where-Object { Test-Path -LiteralPath (Join-Path $d "scenes/$_/scheme.json") }).Count -gt 0 })
        if ($following.Count -eq 0) {
            $script:wiki | Should -Match 'No bundled style has a weather scene yet'
        } else {
            $script:wiki | Should -Not -Match 'No bundled style has a weather scene yet'
        }
    }
}
