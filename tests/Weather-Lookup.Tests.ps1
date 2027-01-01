# Pester 5 tests: the stored city, and the two questions asked of Open-Meteo.
#
# No test here reaches the network: Invoke-WeatherRequest is the one function
# that does, and it is mocked -- the "fake service". The data root is under
# $TestDrive.
#
# What is pinned, because each is a promise the wiki makes to the user:
#   * what is sent: the city name once, to find it, and after that only the
#     coordinates rounded to a tenth of a degree;
#   * what is kept: the city, those rounded coordinates, the last weather code
#     and when it was fetched;
#   * how often: a code younger than 60 minutes is reused with no request;
#   * and that every failure -- no city, a declined city, a timeout, an answer
#     that is not what was asked for -- means "no weather", never an error.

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
Describe 'the stored city and the weather lookup' {

    BeforeEach {
        $script:TStylesDataRoot = Join-Path $TestDrive ('data-' + [guid]::NewGuid().ToString('n'))
        New-Item -ItemType Directory -Force -Path $script:TStylesDataRoot | Out-Null
        $script:file = Join-Path $script:TStylesDataRoot 'weather.json'
        $script:noon = [datetime]::new(2026, 6, 21, 12, 0, 0, [System.DateTimeKind]::Utc)
        function script:Set-WeatherFile([string]$Json) {
            [System.IO.File]::WriteAllText($script:file, $Json, [System.Text.UTF8Encoding]::new($false))
        }
    }

    Context 'Read-WeatherSettings' {
        It 'is empty when there is no file' {
            $s = Read-WeatherSettings
            $s.City      | Should -BeNullOrEmpty
            $s.Latitude  | Should -BeNullOrEmpty
            $s.Declined  | Should -BeFalse
        }

        It 'is empty, and does not throw, for <Case>' -ForEach @(
            @{ Case = 'an empty file';            Json = '' }
            @{ Case = 'a truncated file';         Json = '{"city":"Mad' }
            @{ Case = 'a file that is an array';  Json = '[1,2]' }
            @{ Case = 'a latitude off the globe'; Json = '{"city":"X","latitude":123.4,"longitude":10}' }
            @{ Case = 'a longitude off the globe'; Json = '{"city":"X","latitude":10,"longitude":-200}' }
            @{ Case = 'coordinates that are words'; Json = '{"city":"X","latitude":"north","longitude":"west"}' }
            @{ Case = 'a latitude with no longitude'; Json = '{"city":"X","latitude":10}' }
        ) {
            Set-WeatherFile $Json
            $s = Read-WeatherSettings
            $s.Latitude  | Should -BeNullOrEmpty
            $s.Longitude | Should -BeNullOrEmpty
        }

        It 'reads back what Save-WeatherSettings wrote, under a comma-decimal culture too' {
            $saved = [cultureinfo]::CurrentCulture
            try {
                [cultureinfo]::CurrentCulture = [cultureinfo]::GetCultureInfo('de-DE')
                Save-WeatherSettings -City 'Madrid' -Country 'Spain' -Latitude 40.4 -Longitude -3.7 | Should -BeTrue
                $s = Read-WeatherSettings
            } finally { [cultureinfo]::CurrentCulture = $saved }
            $s.City      | Should -BeExactly 'Madrid'
            $s.Country   | Should -BeExactly 'Spain'
            $s.Latitude  | Should -Be 40.4
            $s.Longitude | Should -Be -3.7
            $s.Declined  | Should -BeFalse
            (Get-Content -LiteralPath $script:file -Raw) | Should -Match '"latitude":\s*40\.4'
        }

        It 'remembers a declined city, with no place' {
            Save-WeatherSettings -City 'Madrid' -Latitude 40.4 -Longitude -3.7 | Out-Null
            Save-WeatherSettings -Declined | Out-Null
            $s = Read-WeatherSettings
            $s.Declined | Should -BeTrue
            $s.City     | Should -BeNullOrEmpty
            $s.Latitude | Should -BeNullOrEmpty
            (Get-Content -LiteralPath $script:file -Raw) | Should -Not -Match 'Madrid|40\.4'
        }

        It 'leaves no temporary file behind' {
            Save-WeatherSettings -City 'Madrid' -Latitude 40.4 -Longitude -3.7 | Out-Null
            @(Get-ChildItem -LiteralPath $script:TStylesDataRoot -Force).Name | Should -Be @('weather.json')
        }
    }

    Context 'Get-TimeZoneCitySuggestion' {
        It 'suggests <Want> for <Id>' -ForEach @(
            @{ Id = 'Europe/Madrid';                  Want = 'Madrid' }
            @{ Id = 'America/New_York';               Want = 'New York' }
            @{ Id = 'America/Argentina/Buenos_Aires'; Want = 'Buenos Aires' }
            @{ Id = 'Asia/Ho_Chi_Minh';               Want = 'Ho Chi Minh' }
        ) {
            Get-TimeZoneCitySuggestion -TimeZoneId $Id | Should -BeExactly $Want
        }

        It 'suggests nothing for <Id>, which names no city' -ForEach @(
            @{ Id = 'UTC' }
            @{ Id = 'Etc/GMT+5' }
            @{ Id = 'Etc/UTC' }
            @{ Id = '' }
            @{ Id = 'Not A Real Zone Standard Time' }
        ) {
            Get-TimeZoneCitySuggestion -TimeZoneId $Id | Should -BeNullOrEmpty
        }

        It 'does not throw for this machine''s own zone' {
            { Get-TimeZoneCitySuggestion } | Should -Not -Throw
        }
    }

    Context 'Find-WeatherCity' {
        It 'finds a city, rounds its coordinates to a tenth of a degree, and sends only its name' {
            Mock Invoke-WeatherRequest {
                [pscustomobject]@{ results = @([pscustomobject]@{
                    name = 'Madrid'; country = 'Spain'; latitude = 40.4165; longitude = -3.70256 }) }
            }
            $r = Find-WeatherCity -Name 'madrid'
            $r.Status    | Should -BeExactly 'found'
            $r.Name      | Should -BeExactly 'Madrid'
            $r.Country   | Should -BeExactly 'Spain'
            $r.Latitude  | Should -Be 40.4
            $r.Longitude | Should -Be -3.7
            Should -Invoke Invoke-WeatherRequest -Times 1 -Exactly -ParameterFilter {
                $Uri -ceq 'https://geocoding-api.open-meteo.com/v1/search?name=madrid&count=1&language=en&format=json'
            }
        }

        It 'escapes a name so it cannot add to the request' {
            Mock Invoke-WeatherRequest { [pscustomobject]@{} }
            [void](Find-WeatherCity -Name 'São Paulo&count=99')
            Should -Invoke Invoke-WeatherRequest -Times 1 -Exactly -ParameterFilter {
                $Uri -ceq 'https://geocoding-api.open-meteo.com/v1/search?name=S%C3%A3o%20Paulo%26count%3D99&count=1&language=en&format=json'
            }
        }

        It 'says none when the service knows no such place' {
            Mock Invoke-WeatherRequest { [pscustomobject]@{ generationtime_ms = 0.5 } }
            (Find-WeatherCity -Name 'Qwertyuiop').Status | Should -BeExactly 'none'
        }

        It 'says none for a match with coordinates that are not on the globe' {
            Mock Invoke-WeatherRequest {
                [pscustomobject]@{ results = @([pscustomobject]@{ name = 'X'; latitude = 'n/a'; longitude = 10 }) }
            }
            (Find-WeatherCity -Name 'X').Status | Should -BeExactly 'none'
        }

        It 'says error when the service cannot be reached' {
            Mock Invoke-WeatherRequest { throw 'The operation has timed out.' }
            (Find-WeatherCity -Name 'Madrid').Status | Should -BeExactly 'error'
        }

        It 'asks nothing for a blank name' {
            Mock Invoke-WeatherRequest { throw 'must not be called' }
            (Find-WeatherCity -Name '   ').Status | Should -BeExactly 'none'
            Should -Invoke Invoke-WeatherRequest -Times 0 -Exactly
        }
    }

    Context 'Get-WeatherCodeNow' {
        BeforeEach {
            Save-WeatherSettings -City 'Madrid' -Country 'Spain' -Latitude 40.4 -Longitude -3.7 | Out-Null
        }

        It 'asks for the weather at the rounded coordinates and nothing else, and keeps the answer' {
            Mock Invoke-WeatherRequest { [pscustomobject]@{ current = [pscustomobject]@{ weather_code = 63 } } }
            $saved = [cultureinfo]::CurrentCulture
            try {
                [cultureinfo]::CurrentCulture = [cultureinfo]::GetCultureInfo('de-DE')
                Get-WeatherCodeNow -Now $script:noon | Should -Be 63
            } finally { [cultureinfo]::CurrentCulture = $saved }
            Should -Invoke Invoke-WeatherRequest -Times 1 -Exactly -ParameterFilter {
                $Uri -ceq 'https://api.open-meteo.com/v1/forecast?latitude=40.4&longitude=-3.7&current=weather_code'
            }
            $s = Read-WeatherSettings
            $s.WeatherCode | Should -Be 63
            $s.FetchedAt   | Should -Be $script:noon
            $s.City        | Should -BeExactly 'Madrid'
        }

        It 'reuses a code younger than 60 minutes without a request' {
            Mock Invoke-WeatherRequest { [pscustomobject]@{ current = [pscustomobject]@{ weather_code = 63 } } }
            [void](Get-WeatherCodeNow -Now $script:noon)
            Get-WeatherCodeNow -Now $script:noon.AddMinutes(59) | Should -Be 63
            Should -Invoke Invoke-WeatherRequest -Times 1 -Exactly
        }

        It 'asks again once the code is 60 minutes old' {
            Mock Invoke-WeatherRequest { [pscustomobject]@{ current = [pscustomobject]@{ weather_code = 63 } } }
            [void](Get-WeatherCodeNow -Now $script:noon)
            Mock Invoke-WeatherRequest { [pscustomobject]@{ current = [pscustomobject]@{ weather_code = 0 } } }
            Get-WeatherCodeNow -Now $script:noon.AddMinutes(60) | Should -Be 0
        }

        It 'does not trust a code stamped in the future' {
            Mock Invoke-WeatherRequest { [pscustomobject]@{ current = [pscustomobject]@{ weather_code = 63 } } }
            [void](Get-WeatherCodeNow -Now $script:noon.AddDays(2))
            Mock Invoke-WeatherRequest { [pscustomobject]@{ current = [pscustomobject]@{ weather_code = 1 } } }
            Get-WeatherCodeNow -Now $script:noon | Should -Be 1
        }

        It 'with -NoNetwork uses a fresh stored code and never asks' {
            Mock Invoke-WeatherRequest { [pscustomobject]@{ current = [pscustomobject]@{ weather_code = 71 } } }
            [void](Get-WeatherCodeNow -Now $script:noon)
            Mock Invoke-WeatherRequest { throw 'must not be called' }
            Get-WeatherCodeNow -Now $script:noon.AddMinutes(10) -NoNetwork | Should -Be 71
            Get-WeatherCodeNow -Now $script:noon.AddMinutes(90) -NoNetwork | Should -BeNullOrEmpty
        }

        It 'is no weather, and no error, when <Case>' -ForEach @(
            @{ Case = 'the service cannot be reached';   Answer = { throw 'timed out' } }
            @{ Case = 'the answer has no current block'; Answer = { [pscustomobject]@{ error = $true } } }
            @{ Case = 'the code is not a number';        Answer = { [pscustomobject]@{ current = [pscustomobject]@{ weather_code = 'rain' } } } }
            @{ Case = 'the code is out of range';        Answer = { [pscustomobject]@{ current = [pscustomobject]@{ weather_code = 12345 } } } }
            @{ Case = 'the answer is a string';          Answer = { '<html>captive portal</html>' } }
        ) {
            Mock Invoke-WeatherRequest $Answer
            Get-WeatherCodeNow -Now $script:noon | Should -BeNullOrEmpty
            (Read-WeatherSettings).WeatherCode | Should -BeNullOrEmpty
            (Read-WeatherSettings).City | Should -BeExactly 'Madrid'
        }

        It 'asks nothing when there is no city' {
            Remove-Item -LiteralPath $script:file -Force
            Mock Invoke-WeatherRequest { throw 'must not be called' }
            Get-WeatherCodeNow -Now $script:noon | Should -BeNullOrEmpty
            Should -Invoke Invoke-WeatherRequest -Times 0 -Exactly
        }

        It 'asks nothing when the city was declined' {
            Save-WeatherSettings -Declined | Out-Null
            Mock Invoke-WeatherRequest { throw 'must not be called' }
            Get-WeatherCodeNow -Now $script:noon | Should -BeNullOrEmpty
            Should -Invoke Invoke-WeatherRequest -Times 0 -Exactly
        }

        It 'forgets the stored code when the city changes' {
            Mock Invoke-WeatherRequest { [pscustomobject]@{ current = [pscustomobject]@{ weather_code = 63 } } }
            [void](Get-WeatherCodeNow -Now $script:noon)
            Save-WeatherSettings -City 'Oslo' -Country 'Norway' -Latitude 59.9 -Longitude 10.7 | Out-Null
            (Read-WeatherSettings).WeatherCode | Should -BeNullOrEmpty
        }
    }

    Context 'Invoke-WeatherRequest' {
        It 'names itself TerminalStyles-Weather, with a timeout, and nothing else of the machine' {
            Mock Invoke-RestMethod { 'ok' }
            Invoke-WeatherRequest -Uri 'https://api.open-meteo.com/v1/forecast?x=1' -TimeoutSec 2 | Should -Be 'ok'
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                $UserAgent -ceq 'TerminalStyles-Weather' -and $TimeoutSec -eq 2 -and
                "$Uri" -ceq 'https://api.open-meteo.com/v1/forecast?x=1'
            }
        }

        It 'refuses a host that is not Open-Meteo''s' {
            Mock Invoke-RestMethod { 'ok' }
            { Invoke-WeatherRequest -Uri 'https://example.com/v1/forecast' } | Should -Throw
            { Invoke-WeatherRequest -Uri 'http://api.open-meteo.com/v1/forecast' } | Should -Throw
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly
        }
    }
}
}
