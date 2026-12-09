# Pester 5 tests: the generated WezTerm Lua module.
#
# WHY THIS FILE IS SHAPED LIKE THIS. Nothing here can ask a running WezTerm
# whether the config it produced is valid -- WezTerm is not installed on the
# machines this suite runs on, and a wrong key does not degrade: WezTerm shows an
# error window and falls back to the DEFAULT config, costing the user their whole
# terminal appearance rather than just the style.
#
# So the assertions pin the exact keys and shapes the WezTerm documentation and
# its `config/src/background.rs` define, and Get-WezTermStyleLua is the single
# place that decides them. Where a rule was verified against wezterm's source
# rather than its docs, the test says so, because those are the ones a future
# reader will most want to re-check.
#
# The option names and enum values this file pins were probed against a real
# wezterm 20240203-110809-5046fc22 on a developer machine, with validation on:
#
#   cat > /tmp/p.lua <<'EOF'
#   local wezterm = require 'wezterm'
#   local config = wezterm.config_builder()
#   config.<option> = <value>
#   return config
#   EOF
#   wezterm --config-file /tmp/p.lua ls-fonts 2>&1 >/dev/null
#
# config_builder() rejects an unknown field AND an invalid enum value, so empty
# output is the measurement. (A bare `local config = {}` does NOT validate, and
# a probe written that way proves nothing.) All sixteen bundled styles were
# rendered through this writer and loaded that way. None of it can run in CI,
# where there is no wezterm, which is why the values are pinned here instead.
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

Describe 'Get-WezTermStyleLua' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:scheme = [pscustomobject]@{
                name = 'eva'; background = '#0a0006'; foreground = '#ffe8e8'
                cursorColor = '#ff3d5a'; selectionBackground = '#4a0a14'
                black = '#0a0006'; red = '#c41e3a'; green = '#7aae7a'; yellow = '#e8c547'
                blue = '#6ed5ff'; purple = '#e5419e'; cyan = '#b8c5e0'; white = '#ffe8e8'
                brightBlack = '#4a1a20'; brightRed = '#ff3d5a'; brightGreen = '#9ec99e'
                brightYellow = '#f4d87a'; brightBlue = '#a8c5e8'; brightPurple = '#ff85b8'
                brightCyan = '#d4ddf0'; brightWhite = '#ffffff'
            }
            # The bundled `eva` theme.json field for field -- the shape fifteen
            # of the sixteen shipped styles have, so a test that changes one
            # field is asking about one field rather than about a fixture no
            # style resembles.
            $script:theme = [pscustomobject]@{
                colorScheme                        = 'eva'
                tabTitle                           = 'EVA // NERV'
                tabColor                           = '#ff3d5a'
                cursorShape                        = 'filledBox'
                useAcrylic                         = $false
                opacity                            = 100
                'experimental.retroTerminalEffect' = $false
                font = [pscustomobject]@{ face = 'Cascadia Code'; size = 11; weight = 'semi-bold' }
                padding = '12'
                backgroundImageOpacity = 0.4
                backgroundImageStretchMode = 'uniformToFill'
            }
        }

        Context 'the palette' {
            It 'defines a named scheme and selects it' {
                # A NAMED scheme, not a bare `colors` block: the precedence
                # between color_scheme and colors flipped in 20220903, and a
                # named scheme behaves the same on both sides of that change.
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme
                $lua | Should -Match "config\.color_schemes\['TerminalStyles eva'\]"
                $lua | Should -Match "config\.color_scheme = 'TerminalStyles eva'"
            }

            It 'emits ansi and brights as exactly eight entries each' {
                # WezTerm's type is Option<[RgbaColor; 8]>. Seven or sixteen is a
                # config error, not a truncation -- and a config error is the
                # user's whole appearance.
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme
                foreach ($key in 'ansi', 'brights') {
                    $m = [regex]::Match($lua, "$key = \{\s*([^}]*)\}")
                    $m.Success | Should -BeTrue -Because "$key must be present"
                    @($m.Groups[1].Value -split ',' | Where-Object { $_.Trim() }).Count |
                        Should -Be 8 -Because "$key is a fixed 8-element array"
                }
            }

            It 'puts the ansi colours in WezTerm order, not scheme.json order' {
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme
                $m = [regex]::Match($lua, "ansi = \{\s*([^}]*)\}")
                ($m.Groups[1].Value -split ',' | ForEach-Object { $_.Trim().Trim("'") } |
                    Where-Object { $_ }) | Should -Be @(
                        '#0a0006','#c41e3a','#7aae7a','#e8c547','#6ed5ff','#e5419e','#b8c5e0','#ffe8e8')
            }

            It 'sets cursor_border as well as cursor_bg' {
                # Only setting cursor_bg leaves the block cursor's outline wrong.
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme
                $lua | Should -Match "cursor_bg = '#ff3d5a'"
                $lua | Should -Match "cursor_border = '#ff3d5a'"
            }

            It 'drops a colour WezTerm would reject rather than emitting it' {
                # SrgbaTuple::from_str requires 1 + digits*3 == length, so
                # #RRGGBBAA is REJECTED. Emitting one is a config error.
                $bad = $script:scheme.PSObject.Copy()
                $bad.cursorColor = '#ff3d5aff'
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $bad
                $lua | Should -Not -Match 'ff3d5aff'
                $lua | Should -Match "background = '#0a0006'" -Because 'the valid ones still land'
            }
        }

        Context 'the background layers -- the reason this writer exists' {
            It 'emits the GIF as a layer with an absolute path' {
                # File.path is a plain String handed to fs::read: no config-dir
                # expansion, no ~, no $HOME. A path it cannot read is dropped
                # with only a log line -- no background and no error.
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme `
                    -Theme $script:theme -BackgroundImage '/abs/eva/background.gif'
                $lua | Should -Match "source = \{ File = \{ path = '/abs/eva/background\.gif' \} \}"
            }

            It 'puts a solid colour layer underneath the image' {
                # Once ANY background list exists WezTerm stops drawing the
                # pane's solid rect and clears the frame to transparent, so a
                # translucent or non-covering GIF would show the desktop.
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme `
                    -Theme $script:theme -BackgroundImage '/abs/eva/background.gif'
                $colorAt = $lua.IndexOf("source = { Color = '#0a0006' }")
                $fileAt  = $lua.IndexOf('source = { File =')
                $colorAt | Should -BeGreaterThan -1 -Because 'the base layer must exist'
                $colorAt | Should -BeLessThan $fileAt -Because 'layer 1 is the deepest'
            }

            It 'carries backgroundImageOpacity onto the layer, invariantly formatted' {
                # On a comma-decimal culture "0.4" would be written "0,4", which
                # is a Lua syntax error -- and a syntax error here is the whole
                # config. The same class of bug as the trash-stamp calendar.
                $saved = [System.Threading.Thread]::CurrentThread.CurrentCulture
                try {
                    [System.Threading.Thread]::CurrentThread.CurrentCulture = [cultureinfo]::GetCultureInfo('de-DE')
                    $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme `
                        -Theme $script:theme -BackgroundImage '/abs/b.gif'
                    $lua | Should -Match 'opacity = 0\.4'
                    $lua | Should -Not -Match 'opacity = 0,4'
                } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $saved }
            }

            It 'reads an image opacity that is not a number as fully opaque, rather than throwing' {
                # The per-tab look's rule (Get-WezTermImageOpacity), shared: the
                # [double] cast here threw on '40%' and took the apply with it.
                foreach ($v in '40%', '-1e400', 'NaN') {
                    $script:theme.backgroundImageOpacity = $v
                    $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme `
                        -Theme $script:theme -BackgroundImage '/abs/b.gif'
                    @($lua -split '\r?\n' | Where-Object { $_.Trim() -ceq 'opacity = 1,' }).Count |
                        Should -Be 1 -Because "'$v' is not a usable opacity"
                }
            }

            It 'writes a valid image opacity exactly as before' {
                # The shared rule must not move a value Windows Terminal itself
                # accepts: 0 to 1, as a number or as a string of one.
                foreach ($pair in @(@(0, '0'), @(0.4, '0.4'), @(1, '1'), @('0.35', '0.35'), @(0.123456789, '0.123456789'))) {
                    $script:theme.backgroundImageOpacity = $pair[0]
                    $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme `
                        -Theme $script:theme -BackgroundImage '/abs/b.gif'
                    @($lua -split '\r?\n' | Where-Object { $_.Trim() -ceq "opacity = $($pair[1])," }).Count |
                        Should -Be 1 -Because "$($pair[0]) is written as it was"
                }
            }

            It 'emits no background block for a style that ships none' {
                $lua = Get-WezTermStyleLua -StyleName 'sober' -Scheme $script:scheme -Theme $script:theme
                $lua | Should -Not -Match 'config\.background'
            }
        }

        Context 'theme.json' {
            It 'maps the Windows Terminal font weight to a WezTerm one' {
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $script:theme
                $lua | Should -Match "config\.font = wezterm\.font\('Cascadia Code', \{ weight = 'DemiBold' \} \)|weight = 'DemiBold'"
                $lua | Should -Not -Match "semi-bold" -Because 'that is not a WezTerm weight name'
            }

            It 'writes the face and the size each on its own: <Font>' -ForEach @(
                @{ Font = '{"size":14}';     Want = 'config.font_size = 14' }
                @{ Font = '{"face":"Hack"}'; Want = "config.font = wezterm.font('Hack', { weight = 'Regular' })" }
                @{ Font = '{"size":"big"}';  Want = '' }
            ) {
                $script:theme.font = $Font | ConvertFrom-Json
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $script:theme
                $got = @($lua -split '\r?\n' | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^config\.font' })
                ($got -join '; ') | Should -BeExactly $Want
            }

            It 'expands the padding shorthand to all four sides' {
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $script:theme
                $lua | Should -Match 'window_padding = \{ left = 12, right = 12, top = 12, bottom = 12 \}'
            }

        }

        Context 'theme.json cursorShape -> default_cursor_style' {
            It 'maps <Shape> to <Style>' -ForEach @(
                @{ Shape = 'bar';              Style = 'SteadyBar' }
                @{ Shape = 'filledBox';        Style = 'SteadyBlock' }
                @{ Shape = 'emptyBox';         Style = 'SteadyBlock' }
                @{ Shape = 'underscore';       Style = 'SteadyUnderline' }
                @{ Shape = 'doubleUnderscore'; Style = 'SteadyUnderline' }
                @{ Shape = 'vintage';          Style = 'SteadyUnderline' }
            ) {
                # All six of Windows Terminal's shapes, not the three the
                # bundled styles use: a user style may declare any of them.
                # emptyBox and doubleUnderscore have no WezTerm counterpart at
                # all -- there is no hollow cursor and no double rule -- so they
                # take the nearest shape, which is a decision this test pins
                # rather than an equivalence it claims.
                $t = $script:theme.PSObject.Copy()
                $t.cursorShape = $Shape
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $t
                $lua | Should -Match "config\.default_cursor_style = '$Style'"
            }

            It 'emits nothing at all for a shape it does not recognise' {
                # An unknown value is not a plain cursor. Measured on wezterm
                # 20240203-110809-5046fc22:
                #   error converting Lua table to Config (... Error processing
                #   Config::default_cursor_style: `EmptyBox` is not a valid
                #   DefaultCursorStyle variant ...)
                # and a config error drops WezTerm to its DEFAULT config: the
                # user's whole terminal appearance, for one word in a theme.json
                # this project has never seen.
                $t = $script:theme.PSObject.Copy()
                $t.cursorShape = 'lozenge'
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $t
                $lua | Should -Not -Match 'default_cursor_style'
            }

            It 'never emits a name outside the six this wezterm accepts' {
                # Probed one by one: all six below load with no output, and
                # 'EmptyBox' -- the plausible-looking name that is NOT a variant
                # -- is rejected, so the enum really is discriminated rather
                # than passed through.
                $accepted = @('SteadyBlock', 'BlinkingBlock', 'SteadyUnderline',
                              'BlinkingUnderline', 'SteadyBar', 'BlinkingBar')
                $domain = @('bar', 'vintage', 'filledBox', 'emptyBox', 'underscore',
                            'doubleUnderscore', '', $null, 'EmptyBox ', 'nonsense')
                $emitted = @($domain | ForEach-Object { Get-WezTermCursorStyle $_ } |
                             Where-Object { $_ })
                # Projected with ForEach-Object, not $x.Prop: member access on
                # an empty array yields one $null and would make this pass on a
                # mapper that returned nothing at all.
                $emitted.Count | Should -Be 6 -Because 'the six Windows Terminal shapes must all map'
                foreach ($v in $emitted) { $accepted | Should -Contain $v }
            }
        }

        Context 'theme.json opacity and useAcrylic -> window transparency' {
            It 'converts Windows Terminal''s 0-100 to WezTerm''s 0.0-1.0' {
                $t = $script:theme.PSObject.Copy()
                $t.opacity = 80
                $lua = Get-WezTermStyleLua -StyleName 'kitty' -Scheme $script:scheme -Theme $t
                $lua | Should -Match 'config\.window_background_opacity = 0\.8'
            }

            It 'writes that fraction invariantly on a comma-decimal culture' {
                # "0,8" is a Lua syntax error, and a syntax error here is the
                # user's whole config -- the same trap as the background layer's
                # opacity above.
                $saved = [System.Threading.Thread]::CurrentThread.CurrentCulture
                try {
                    [System.Threading.Thread]::CurrentThread.CurrentCulture = [cultureinfo]::GetCultureInfo('de-DE')
                    $t = $script:theme.PSObject.Copy()
                    $t.opacity = 80
                    $lua = Get-WezTermStyleLua -StyleName 'kitty' -Scheme $script:scheme -Theme $t
                    $lua | Should -Match 'window_background_opacity = 0\.8'
                    $lua | Should -Not -Match 'window_background_opacity = 0,8'
                } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $saved }
            }

            It 'says nothing for opacity 100, which is already the default' {
                # Fifteen of the sixteen bundled styles. 1.0 IS
                # window_background_opacity's default, so emitting it would
                # state a default into a file merged with the user's own config.
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $script:theme
                $lua | Should -Not -Match 'window_background_opacity'
            }

            It 'says nothing for an opacity that is not a number' {
                $t = $script:theme.PSObject.Copy()
                $t.opacity = 'mostly'
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $t
                $lua | Should -Not -Match 'window_background_opacity'
            }

            It 'carries the same fraction onto the base colour layer' {
                # THE HALF THAT ACTUALLY PAINTS. wezterm's render path, read at
                # 20240203-110809-5046fc22:
                #   paint.rs      -- with a `background` list it calls
                #                    render_backgrounds() and SKIPS the branch
                #                    that does .mul_alpha(window_background_opacity)
                #   background.rs -- render_background() uses
                #                    bg_color.mul_alpha(layer.def.opacity)
                # so for every bundled style (they all ship a GIF) the layer's
                # own opacity is the alpha that reaches the screen. Without this
                # line `kitty` would paint a fully opaque colour layer over a
                # correctly transparent window and the user would see nothing.
                $t = $script:theme.PSObject.Copy()
                $t.opacity = 80
                $lua = Get-WezTermStyleLua -StyleName 'kitty' -Scheme $script:scheme `
                    -Theme $t -BackgroundImage '/abs/kitty/background.gif'

                $lines = $lua -split "`n"
                $colorAt = -1; $fileAt = -1
                for ($i = 0; $i -lt $lines.Count; $i++) {
                    if ($colorAt -lt 0 -and $lines[$i] -match 'source = \{ Color =') { $colorAt = $i }
                    if ($fileAt  -lt 0 -and $lines[$i] -match 'source = \{ File =')  { $fileAt  = $i }
                }
                $colorAt | Should -BeGreaterThan -1 -Because 'the base colour layer must exist'
                $fileAt  | Should -BeGreaterThan $colorAt -Because 'the image layer follows it'
                @($lines[$colorAt..$fileAt] | Where-Object { $_.Trim() -eq 'opacity = 0.8,' }).Count |
                    Should -Be 1 -Because 'the style''s opacity belongs on the layer that is drawn'
            }

            It 'leaves the base colour layer alone for an opaque style' {
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme `
                    -Theme $script:theme -BackgroundImage '/abs/eva/background.gif'
                $lines = $lua -split "`n"
                $colorAt = -1; $fileAt = -1
                for ($i = 0; $i -lt $lines.Count; $i++) {
                    if ($colorAt -lt 0 -and $lines[$i] -match 'source = \{ Color =') { $colorAt = $i }
                    if ($fileAt  -lt 0 -and $lines[$i] -match 'source = \{ File =')  { $fileAt  = $i }
                }
                $fileAt | Should -BeGreaterThan $colorAt
                @($lines[$colorAt..$fileAt] | Where-Object { $_ -match 'opacity' }).Count |
                    Should -Be 0 -Because 'opacity 100 asks for nothing anywhere'
            }

            It 'guards the macOS blur behind the platform, not the file' {
                # useAcrylic is the blur. macos_window_background_blur is
                # macOS-only, and this file is written on Linux too, where
                # config_builder REJECTS a field it does not know -- costing the
                # user the whole config for a setting that could never have done
                # anything there. So the assignment must sit INSIDE the
                # target_triple test, not merely somewhere in the file.
                $t = $script:theme.PSObject.Copy()
                $t.opacity    = 80
                $t.useAcrylic = $true
                $lua = Get-WezTermStyleLua -StyleName 'kitty' -Scheme $script:scheme -Theme $t

                $lua | Should -Match 'config\.macos_window_background_blur = 20'
                [regex]::IsMatch($lua,
                    "if wezterm\.target_triple:find\('darwin'\) then\s*\r?\n\s*config\.macos_window_background_blur = 20\s*\r?\n\s*end") |
                    Should -BeTrue -Because 'an unguarded macos_* field is a config error on Linux'
            }

            It 'emits no blur for a style that does not ask for acrylic' {
                $t = $script:theme.PSObject.Copy()
                $t.opacity = 80
                $lua = Get-WezTermStyleLua -StyleName 'sober' -Scheme $script:scheme -Theme $t
                $lua | Should -Not -Match 'macos_window_background_blur'
            }

            It 'emits no blur where the window stays opaque' {
                # Acrylic on an opaque window blurs nothing: wezterm's macOS
                # window is setOpaque_(YES) whenever window_background_opacity
                # is >= 1.0 (window/src/os/macos/window.rs,
                # update_window_shadow), which is exactly what opacity 100 gives
                # -- and what Windows Terminal shows for the same theme.json.
                $t = $script:theme.PSObject.Copy()
                $t.useAcrylic = $true
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $t
                $lua | Should -Not -Match 'macos_window_background_blur'
            }
        }

        Context 'theme.json tabColor -> the tab bar' {
            It 'paints the active tab with the style''s accent' {
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $script:theme
                $lua | Should -Match "config\.colors\.tab_bar\.active_tab\.bg_color = '#ff3d5a'"
            }

            It 'MERGES into config.colors rather than replacing it' {
                # The trap. config.colors is the table the user is most likely
                # to have written themselves, and it is also where a
                # color_scheme's per-key overrides live -- so `config.colors = {`
                # would delete settings this module never asked about, in a file
                # the user cannot see being generated.
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $script:theme
                $lua | Should -Match 'config\.colors = config\.colors or \{\}'
                $lua | Should -Match 'config\.colors\.tab_bar = config\.colors\.tab_bar or \{\}'
                $lua | Should -Match 'config\.colors\.tab_bar\.active_tab = config\.colors\.tab_bar\.active_tab or \{\}'
                $lua | Should -Not -Match 'config\.colors = \{' `
                    -Because 'a wholesale assignment is what destroys the user''s own colors'
            }

            It 'leaves the inactive tabs to WezTerm' {
                # This config is global, not per-profile, so colouring inactive
                # tabs too would paint the whole bar the accent colour and erase
                # the active/inactive distinction. Windows Terminal's tabColor
                # tints the tab of the profile in front.
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $script:theme
                $lua | Should -Not -Match 'inactive_tab'
            }

            It 'picks tab text that can be read on <Accent>' -ForEach @(
                @{ Accent = '#ffb3c6'; Text = '#000000' }   # kitty's light pink
                @{ Accent = '#ff3d5a'; Text = '#000000' }   # eva's red: still light enough
                @{ Accent = '#2a2535'; Text = '#ffffff' }   # a dark accent
            ) {
                # Windows Terminal picks the tab's text colour from the accent's
                # luminance; WezTerm keeps its default light grey unless told,
                # which is unreadable on the light accents some styles ship.
                $t = $script:theme.PSObject.Copy()
                $t.tabColor = $Accent
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $t
                $lua | Should -Match "config\.colors\.tab_bar\.active_tab\.fg_color = '$Text'"
            }

            It 'picks the text for the colour WezTerm draws for a <Digits>-digit tab colour (<Accent> is drawn as <Drawn>)' -ForEach @(
                # WezTerm reads every form the way XParseColor does, keeping
                # each channel's top 8 bits (measured on 20260917-114457-b09b56c2:
                # '#fff000000' drew #ff0000, '#0000ffff0000' drew #00ff00, and
                # '#777' drew #707070, where Windows Terminal draws #777777). A
                # bg_color with no fg_color is "missing field `fg_color`", and
                # WezTerm refuses the whole config for it. The 9- and 12-digit
                # cases that are dark as drawn would be white read by their LAST
                # two digits, so they also pin which digits count; #777 takes
                # black text read as #777777 and white as drawn.
                @{ Digits = 3;  Accent = '#777';          Drawn = '#707070'; Text = '#ffffff' }
                @{ Digits = 9;  Accent = '#fff000000';    Drawn = '#ff0000'; Text = '#000000' }
                @{ Digits = 9;  Accent = '#0ff0ff0ff';    Drawn = '#0f0f0f'; Text = '#ffffff' }
                @{ Digits = 12; Accent = '#00ff00ff00ff'; Drawn = '#000000'; Text = '#ffffff' }
                @{ Digits = 12; Accent = '#ffff0000ffff'; Drawn = '#ff00ff'; Text = '#000000' }
            ) {
                $t = $script:theme.PSObject.Copy()
                $t.tabColor = $Accent
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $t
                $lua | Should -Match ("config\.colors\.tab_bar\.active_tab\.bg_color = '" + [regex]::Escape($Accent) + "'")
                $lua | Should -Match "config\.colors\.tab_bar\.active_tab\.fg_color = '$Text'"
            }

            It 'writes no tab colour at all when it cannot work out the text for it' {
                # Both or neither: a bg_color without its fg_color costs the
                # user their whole config (measured). Every colour
                # Test-WezTermHexColor accepts decodes today, so this pins the
                # rule for the day the check and the decoder drift apart.
                Mock Get-WezTermTabForeground { $null }
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $script:theme
                $lua | Should -Not -Match 'tab_bar'
            }

            It 'says nothing about the tab bar for a colour WezTerm would reject' {
                # #RRGGBBAA is not three channels; SrgbaTuple::from_str rejects
                # it, and a rejected colour is a config error.
                $t = $script:theme.PSObject.Copy()
                $t.tabColor = '#ff3d5aff'
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -Theme $t
                $lua | Should -Not -Match 'tab_bar'
            }

            It 'says nothing about the tab bar for a style that declares no tabColor' {
                $bare = [pscustomobject]@{ padding = '12' }
                $lua = Get-WezTermStyleLua -StyleName 'plain' -Scheme $script:scheme -Theme $bare
                $lua | Should -Not -Match 'tab_bar'
            }
        }

        Context 'backgroundImageStretchMode -> BackgroundSize' {
            It 'only ever emits a size this wezterm parses' {
                # BackgroundSize is Contain, Cover, or a dimension. `none` used
                # to map to 'Auto', which is not a variant, and the style that
                # declares `none` is the bundled `kitty` -- so applying it wrote
                # a module that took the user's whole WezTerm config down:
                #   error converting Lua table to Config (... Error processing
                #   background.width (types: Config, BackgroundLayer) expected
                #   either 'Contain', 'Cover', a number, or a string of the form
                #   '123px' ... but got String)
                $grammar = '^(Contain|Cover|\d+(\.\d+)?(px|%|pt|cell)?)$'
                foreach ($mode in 'uniform', 'uniformToFill', 'fill', 'none', '', 'wibble') {
                    Get-WezTermBackgroundSize $mode | Should -Match $grammar `
                        -Because "'$mode' must map to a BackgroundSize wezterm accepts"
                }
            }

            It 'is asking about every bundled style, not an empty list' {
                # The -ForEach below is expanded at DISCOVERY; if it ever
                # expanded to nothing the case would vanish and this file would
                # still report green, which is the failure mode this project
                # keeps finding in its own suite.
                $dirs = @(Get-ChildItem -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'styles') -Directory)
                $themed = @($dirs | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'theme.json') })
                $themed.Count | Should -BeGreaterThan 0
                $themed.Count | Should -Be $dirs.Count -Because 'every bundled style ships a theme.json'
            }

            It 'keeps every bundled style inside that grammar' -ForEach @(
                @(Get-ChildItem -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'styles') -Directory |
                    ForEach-Object {
                        $p = Join-Path $_.FullName 'theme.json'
                        if (Test-Path -LiteralPath $p) {
                            @{ Style = $_.Name
                               Mode  = [string]((Get-Content -LiteralPath $p -Raw | ConvertFrom-Json).backgroundImageStretchMode) }
                        }
                    })
            ) {
                # Driven off the shipped theme.json files rather than a list
                # here, so a style added with a new stretch mode is measured
                # instead of assumed. <Style> asks for <Mode>.
                Get-WezTermBackgroundSize $Mode |
                    Should -Match '^(Contain|Cover|\d+(\.\d+)?(px|%|pt|cell)?)$' `
                    -Because "$Style ships backgroundImageStretchMode '$Mode'"
            }
        }

        Context 'the file is a loadable Lua chunk' {
            It 'opens with a require and returns the module table' {
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme
                $lua | Should -Match "local wezterm = require 'wezterm'"
                $lua | Should -Match 'function M\.apply_to_config\(config\)'
                $lua.TrimEnd() | Should -Match 'return M$'
            }

            It 'balances its braces and parentheses' {
                # Cheap, but it is the one structural property a wrong edit to
                # the generator breaks first, and the cost of shipping it broken
                # is the user's entire config.
                $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme `
                    -Theme $script:theme -BackgroundImage '/abs/b.gif'
                ($lua.ToCharArray() | Where-Object { $_ -eq '{' }).Count |
                    Should -Be ($lua.ToCharArray() | Where-Object { $_ -eq '}' }).Count
                ($lua.ToCharArray() | Where-Object { $_ -eq '(' }).Count |
                    Should -Be ($lua.ToCharArray() | Where-Object { $_ -eq ')' }).Count
            }

            # THE BACKSLASH HALF, which the quote case above hid for as long as
            # it existed. `$Value -replace '\\', '\\\\'` is wrong by a factor of
            # two: a doubled backslash in the PATTERN means one backslash, but
            # in .NET's REPLACEMENT string only `$` is special, so four
            # backslashes stayed four. Lua decodes `\\\\` as two, so the path
            # WezTerm opened was not the path that was passed in --
            # `C:\Users\me\bg.gif` arrived as `C:\\Users\\me\\bg.gif`. It never
            # produced a syntax error, which is why nothing noticed.
            #
            # Round-tripped rather than regexed: the property that matters is
            # that the value survives, and a decoder makes the test say so in
            # the same terms WezTerm does. No Lua runtime exists on the CI
            # machines, so the decoder is the short-string rule by hand --
            # `\\` is one backslash, `\'` is a quote.
            BeforeAll {
                function script:ConvertFrom-LuaShortString {
                    param([Parameter(Mandatory)][string]$Literal)
                    $Literal.StartsWith("'") -and $Literal.EndsWith("'") | Should -BeTrue `
                        -Because 'the escaper must return a closed single-quoted literal'
                    $body = $Literal.Substring(1, $Literal.Length - 2)
                    $out = [System.Text.StringBuilder]::new()
                    for ($i = 0; $i -lt $body.Length; $i++) {
                        if ($body[$i] -ne '\') { [void]$out.Append($body[$i]); continue }
                        $i++
                        switch ($body[$i]) {
                            'r'     { [void]$out.Append("`r") }
                            'n'     { [void]$out.Append("`n") }
                            default { [void]$out.Append($body[$i]) }   # \\ -> \ , \' -> '
                        }
                    }
                    $out.ToString()
                }
            }

            It 'round-trips a Windows path through the Lua literal' {
                $path = 'C:\Users\me\bg.gif'
                $lit  = ConvertTo-WezTermLuaString -Value $path
                $lit | Should -Be "'C:\\Users\\me\\bg.gif'" -Because 'exactly two backslashes per input one'
                script:ConvertFrom-LuaShortString -Literal $lit | Should -Be $path
            }

            It 'round-trips a value carrying both a backslash and a quote' {
                # Pins the pass ORDER too: the backslash rule has to run first,
                # or the backslash it adds for the quote gets doubled.
                $raw = 'a' + [char]92 + [char]39 + 'b'          # a\'b
                $lit = ConvertTo-WezTermLuaString -Value $raw
                script:ConvertFrom-LuaShortString -Literal $lit | Should -Be $raw
            }

            It 'hands the generated module the path it was given' {
                # The escaper and its only real caller, checked together: the
                # background path is the one value that carries backslashes in
                # practice (style names cannot -- Test-StyleNameIsSingleSegment
                # rejects them -- and colours are hex-validated).
                $path = 'C:\Users\me\AppData\Local\TerminalStyles\cache\eva\background.gif'
                $lua  = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:scheme -BackgroundImage $path
                $line = @($lua -split "`n" | Where-Object { $_ -match 'File = \{ path = ' })
                @($line).Count | Should -Be 1 -Because 'the image layer must be emitted for this to mean anything'
                $lit = ([regex]::Match($line[0], "path = ('.*')")).Groups[1].Value
                script:ConvertFrom-LuaShortString -Literal $lit | Should -Be $path
            }

            It 'escapes a quote in a style name instead of ending the string' {
                # An unescaped quote is not a wrong colour, it is a syntax error.
                $lua = Get-WezTermStyleLua -StyleName "it's" -Scheme $script:scheme
                $lua | Should -Match "TerminalStyles it\\\\'s|TerminalStyles it\\'s"
                ($lua.ToCharArray() | Where-Object { $_ -eq '{' }).Count |
                    Should -Be ($lua.ToCharArray() | Where-Object { $_ -eq '}' }).Count
            }
        }
    }
}

Describe 'Write-WezTermStyleModule' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:h = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Path $script:h -Force | Out-Null
            $script:scheme = [pscustomobject]@{ background = '#0a0006'; foreground = '#ffe8e8' }
        }

        It 'writes into ~/.config/wezterm, which is on package.path' {
            # Fixed target on purpose: package.path carries that directory
            # whatever the config file's own location, so `require` resolves
            # even for a user whose config is ~/.wezterm.lua.
            Write-WezTermStyleModule -StyleName 'eva' -Scheme $script:scheme -HomeDir $script:h |
                Should -Be 'written'
            Test-Path -LiteralPath (Join-Path $script:h '.config/wezterm/terminalstyles.lua') |
                Should -BeTrue
        }

        It 'writes UTF-8 with no BOM' {
            # A BOM ahead of a Lua chunk is a parse error.
            Write-WezTermStyleModule -StyleName 'eva' -Scheme $script:scheme -HomeDir $script:h | Out-Null
            $bytes = [System.IO.File]::ReadAllBytes((Join-Path $script:h '.config/wezterm/terminalstyles.lua'))
            $bytes[0..2] | Should -Not -Be ([byte[]]@(0xEF,0xBB,0xBF))
        }

        It 'reports unchanged rather than rewriting an identical file' {
            # Rewriting would trip WezTerm's reload watch and repaint the window
            # for a style that did not change.
            Write-WezTermStyleModule -StyleName 'eva' -Scheme $script:scheme -HomeDir $script:h | Out-Null
            Write-WezTermStyleModule -StyleName 'eva' -Scheme $script:scheme -HomeDir $script:h |
                Should -Be 'unchanged'
        }

        It 'rewrites a module that differs from the new one only in case' {
            # The 'unchanged' check was -eq, which ignores case, so a style
            # renamed in case only -- or a background path that changed only in
            # case, a different file on a case-sensitive file system -- was
            # reported unchanged and the old module kept.
            Write-WezTermStyleModule -StyleName 'eva' -Scheme $script:scheme -HomeDir $script:h | Out-Null
            Write-WezTermStyleModule -StyleName 'Eva' -Scheme $script:scheme -HomeDir $script:h |
                Should -BeExactly 'written'
            [System.IO.File]::ReadAllText((Join-Path $script:h '.config/wezterm/terminalstyles.lua')) |
                Should -BeExactly (Get-WezTermStyleLua -StyleName 'Eva' -Scheme $script:scheme)
        }

        It 'drops a background path that does not exist rather than emitting it' {
            # It would be dropped by WezTerm anyway, silently, into a log file.
            Write-WezTermStyleModule -StyleName 'eva' -Scheme $script:scheme `
                -BackgroundImage (Join-Path $script:h 'nope.gif') -HomeDir $script:h | Out-Null
            [System.IO.File]::ReadAllText((Join-Path $script:h '.config/wezterm/terminalstyles.lua')) |
                Should -Not -Match 'nope\.gif'
        }

        It 'returns a status, never a bare boolean' {
            Write-WezTermStyleModule -StyleName 'eva' -Scheme $script:scheme -HomeDir $script:h |
                Should -BeOfType [string]
        }

        It 'still says failed when the module cannot be written' {
            # The write moved into Write-WezTermModuleText, which reset now
            # shares, and nothing above pinned this answer, so the move could
            # have lost it unseen. A folder at the module path stands in for a
            # file that cannot be written: reading and writing it both throw,
            # on .NET Framework and .NET alike, with no chmod -- so it holds on
            # the Windows legs and when the suite runs as root.
            New-Item -ItemType Directory -Path (Get-WezTermModulePath -HomeDir $script:h) -Force | Out-Null
            Write-WezTermStyleModule -StyleName 'eva' -Scheme $script:scheme -HomeDir $script:h |
                Should -BeExactly 'failed'
        }
    }
}

Describe 'Clear-WezTermStyleModule and the module a reset leaves' {
    # The writer had an apply half and uninstall's Remove-Item, and no reset
    # half. `tstyles reset` in WezTerm sent the OSC reset and nothing else, and
    # that hands the colours back to WezTerm's configured palette -- which, with
    # this module loaded, is the style's own color_scheme. So nothing on screen
    # changed, every new window still came up in the whole style, and reset
    # printed "Reset WezTerm to its unstyled default."
    #
    # These pin the reset half, and the one question reset and uninstall both
    # ask about the file: does it still apply a style?
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:h = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Path $script:h -Force | Out-Null
            $script:scheme = [pscustomobject]@{ background = '#0a0006'; foreground = '#ffe8e8' }
        }

        It 'rewrites a style module into one that applies nothing' {
            Write-WezTermStyleModule -StyleName 'eva' -Scheme $script:scheme -HomeDir $script:h |
                Should -Be 'written'
            $p = Get-WezTermModulePath -HomeDir $script:h
            [System.IO.File]::ReadAllText($p) |
                Should -Match ([regex]::Escape("config.color_scheme = 'TerminalStyles eva'")) `
                -Because 'the fixture has to be a real styled module, or the clear proves nothing'

            Clear-WezTermStyleModule -HomeDir $script:h | Should -BeExactly 'cleared'

            [System.IO.File]::Exists($p) | Should -BeTrue `
                -Because 'rewritten, not deleted: a deleted module can drop off WezTerm''s reload watch list'
            $text = [System.IO.File]::ReadAllText($p, [System.Text.UTF8Encoding]::new($false))
            $text | Should -BeExactly (Get-WezTermUnstyledLua)
            $text | Should -Not -Match 'color_scheme'
            # A BOM ahead of a Lua chunk is a parse error, here as on apply.
            ([System.IO.File]::ReadAllBytes($p))[0..2] | Should -Not -Be ([byte[]]@(0xEF,0xBB,0xBF))
        }

        It 'the module a reset leaves sets nothing, keeps apply_to_config callable, and is ASCII' {
            # Statements only, so this pins what the file DOES: it assigns no
            # config field, and require still returns a table whose
            # apply_to_config can be called. The wiring line's pcall guards only
            # the require, so an empty chunk -- whose require returns true --
            # would make `ts.apply_to_config(config)` a config error, and a
            # config error is the user's whole wezterm.lua replaced by defaults.
            Get-WezTermModuleCode (Get-WezTermUnstyledLua) | Should -BeExactly (
                (@('local M = {}', 'function M.apply_to_config(config)', '  return config', 'end', 'return M')) -join [char]10)
            (Get-WezTermUnstyledLua) | Should -Match ([regex]::Escape((Get-WezTermWiringLine))) `
                -Because 'the file still says how it is loaded'
            @((Get-WezTermUnstyledLua).ToCharArray() | Where-Object { [int]$_ -gt 127 }).Count | Should -Be 0
        }

        It 'Get-WezTermModuleCode drops comments, blank lines and CR, and keeps indentation' {
            # CR LF fed in explicitly, so every leg runs the Windows line ending
            # and not only the legs where AppendLine writes it. A plain
            # line-feed split gets this wrong: each kept line keeps its CR, and
            # the two forms of one file stop comparing equal.
            $lines = '-- head', 'local M = {}', '', '  -- note', '  return config', ''
            $crlf = $lines -join ([string][char]13 + [char]10)
            $lf   = $lines -join [char]10
            $want = 'local M = {}' + [char]10 + '  return config'
            Get-WezTermModuleCode $crlf | Should -BeExactly $want
            Get-WezTermModuleCode $lf   | Should -BeExactly $want
        }

        It 'Test-WezTermModuleStyled: a style module is styled; the reset''s module, a reworded one and no module are not' {
            $p = Get-WezTermModulePath -HomeDir $script:h

            Write-WezTermStyleModule -StyleName 'eva' -Scheme $script:scheme -HomeDir $script:h | Out-Null
            Test-WezTermModuleStyled -Path $p | Should -BeTrue -Because 'an apply wrote a style into it'

            Clear-WezTermStyleModule -HomeDir $script:h | Out-Null
            Test-WezTermModuleStyled -Path $p | Should -BeFalse -Because 'a reset took the style out'

            # Comments never decide. The header quotes the wiring line, and a
            # reworded header must not make every module an older reset left
            # read as styled -- to the next reset, or to a failed uninstall.
            [System.IO.File]::WriteAllText($p,
                ((Get-WezTermUnstyledLua) -replace '^-- [^\r\n]*', '-- an older header'),
                [System.Text.UTF8Encoding]::new($false))
            [System.IO.File]::ReadAllText($p) | Should -Match '^-- an older header' -Because 'the fixture must really differ'
            Test-WezTermModuleStyled -Path $p | Should -BeFalse -Because 'only its comments changed'

            Remove-Item -LiteralPath $p
            Test-WezTermModuleStyled -Path $p | Should -BeFalse -Because 'no module styles nothing'

            # A file it cannot read counts as styled: that answer's message
            # names the file, so the user goes and looks. The other answer
            # would print a success line nobody had checked.
            New-Item -ItemType Directory -Path $p | Out-Null
            Test-WezTermModuleStyled -Path $p | Should -BeTrue -Because 'a path it cannot read is not known to be clean'
        }

        It 'Test-WezTermModuleStyled and the write agree on a module that differs from the reset''s only in case' {
            # The pair this file pins: the predicate's -cne and the write's
            # 'unchanged' check have to be the same comparison. Case-sensitive
            # now, so a reset's module in other case reads as styled -- it is
            # not the module a reset leaves, and Lua's names are case-sensitive
            # -- and reset rewrites it rather than answering 'none'.
            $path = Get-WezTermModulePath -HomeDir $script:h
            [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $path))
            $variant = (Get-WezTermUnstyledLua).Replace('return M', 'return m')
            $variant | Should -Not -BeExactly (Get-WezTermUnstyledLua) -Because 'the probe must differ'
            [System.IO.File]::WriteAllText($path, $variant, [System.Text.UTF8Encoding]::new($false))

            Test-WezTermModuleStyled -Path $path | Should -BeTrue
            Clear-WezTermStyleModule -HomeDir $script:h | Should -BeExactly 'cleared'
            [System.IO.File]::ReadAllText($path) | Should -BeExactly (Get-WezTermUnstyledLua)
        }

        It 'Clear-WezTermStyleModule says none and creates nothing where there is no module' {
            Clear-WezTermStyleModule -HomeDir $script:h | Should -BeExactly 'none'
            [System.IO.File]::Exists((Get-WezTermModulePath -HomeDir $script:h)) | Should -BeFalse
            [System.IO.Directory]::Exists((Join-Path $script:h '.config')) | Should -BeFalse `
                -Because 'reset must not create a module, or ~/.config/wezterm, where there was none'
        }

        It 'Clear-WezTermStyleModule leaves an already-unstyled module untouched' {
            # A rewrite trips WezTerm's reload watch and repaints every window,
            # so a second reset must not write the same bytes again. A fixed
            # past timestamp, so the check does not lean on how finely the
            # filesystem records one.
            Write-WezTermStyleModule -StyleName 'eva' -Scheme $script:scheme -HomeDir $script:h | Out-Null
            Clear-WezTermStyleModule -HomeDir $script:h | Should -BeExactly 'cleared'
            $p = Get-WezTermModulePath -HomeDir $script:h
            [System.IO.File]::SetLastWriteTimeUtc($p, [datetime]::new(2001, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))

            Clear-WezTermStyleModule -HomeDir $script:h | Should -BeExactly 'none'
            [System.IO.File]::GetLastWriteTimeUtc($p).Year | Should -Be 2001 -Because 'nothing was rewritten'
        }

        It 'Clear-WezTermStyleModule says failed, not cleared, when the module cannot be written' {
            # A folder at the module path: Test-Path sees it, it cannot be read
            # (so it counts as styled), and it cannot be written -- on every leg,
            # as root too, with no chmod.
            $p = Get-WezTermModulePath -HomeDir $script:h
            New-Item -ItemType Directory -Path $p -Force | Out-Null
            Clear-WezTermStyleModule -HomeDir $script:h | Should -BeExactly 'failed'
            [System.IO.Directory]::Exists($p) | Should -BeTrue
        }
    }
}

Describe 'Test-WezTermStyleWired' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:h = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            New-Item -ItemType Directory -Path (Join-Path $script:h '.config/wezterm') -Force | Out-Null
        }

        It 'sees the line the tool tells the user to add' {
            [System.IO.File]::WriteAllText((Join-Path $script:h '.config/wezterm/wezterm.lua'),
                "local config = {}`n" + (Get-WezTermWiringLine) + "`nreturn config`n")
            Test-WezTermStyleWired -HomeDir $script:h | Should -BeTrue
        }

        It 'still sees it when the user reformatted it' {
            # Matching the require, not the literal line: a user who renamed the
            # local or moved it into their own function is still wired up.
            [System.IO.File]::WriteAllText((Join-Path $script:h '.config/wezterm/wezterm.lua'),
                "local mine = require('terminalstyles')`nmine.apply_to_config(config)`n")
            Test-WezTermStyleWired -HomeDir $script:h | Should -BeTrue
        }

        It 'is false for a config that never loads the module' {
            [System.IO.File]::WriteAllText((Join-Path $script:h '.config/wezterm/wezterm.lua'),
                "local config = {}`nreturn config`n")
            Test-WezTermStyleWired -HomeDir $script:h | Should -BeFalse
        }

        It 'is false when there is no config at all' {
            Test-WezTermStyleWired -HomeDir $script:h | Should -BeFalse
        }

        It 'never creates a file it was only asked about' {
            Test-WezTermStyleWired -HomeDir $script:h | Out-Null
            Test-Path -LiteralPath (Join-Path $script:h '.config/wezterm/wezterm.lua') | Should -BeFalse
        }

        Context 'the ambient config paths' {
            BeforeEach {
                # A wired config outside the sandbox: what WEZTERM_CONFIG_FILE
                # names in every WezTerm pane (WezTerm sets it), and what
                # XDG_CONFIG_HOME leads to on a machine that sets that.
                $script:elsewhere = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
                New-Item -ItemType Directory -Path (Join-Path $script:elsewhere 'wezterm') -Force | Out-Null
                $script:wired = Join-Path (Join-Path $script:elsewhere 'wezterm') 'wezterm.lua'
                [System.IO.File]::WriteAllText($script:wired, (Get-WezTermWiringLine) + "`n")
                $script:savedEnv = @{}
                foreach ($n in 'WEZTERM_CONFIG_FILE', 'XDG_CONFIG_HOME') {
                    $script:savedEnv[$n] = [Environment]::GetEnvironmentVariable($n)
                    [Environment]::SetEnvironmentVariable($n, $null)
                }
                $script:envValue = @{ WEZTERM_CONFIG_FILE = $script:wired; XDG_CONFIG_HOME = $script:elsewhere }
            }
            AfterEach {
                foreach ($n in $script:savedEnv.Keys) { [Environment]::SetEnvironmentVariable($n, $script:savedEnv[$n]) }
            }

            It 'keeps a bound -HomeDir away from <Var>' -ForEach @(
                @{ Var = 'WEZTERM_CONFIG_FILE' }
                @{ Var = 'XDG_CONFIG_HOME' }
            ) {
                # A bound -HomeDir is a sandbox, as it is for Get-WezTermModuleDir
                # (CLAUDE.md). Run inside WezTerm, the 'is false' cases above
                # read the operator's own wezterm.lua through this variable, and
                # failed when it was wired.
                [Environment]::SetEnvironmentVariable($Var, $script:envValue[$Var])
                Test-WezTermStyleWired -HomeDir $script:h | Should -BeFalse
            }

            It 'still puts <Var> first when no -HomeDir is bound' -ForEach @(
                @{ Var = 'WEZTERM_CONFIG_FILE' }
                @{ Var = 'XDG_CONFIG_HOME' }
            ) {
                # WezTerm's own lookup order, which the real check must keep
                # following: these come before ~/.config/wezterm/wezterm.lua.
                [Environment]::SetEnvironmentVariable($Var, $script:envValue[$Var])
                @(Get-WezTermConfigCandidate)[0] | Should -Be $script:wired
            }
        }
    }
}

Describe 'both apply paths reach both publishers' {
    # The duplication guard. Publish-StyleWezTermConfig is a sibling of
    # Publish-StyleBackgroundProfile rather than a branch inside it, so the two
    # apply paths each call two publishers -- and the picker forgetting one of
    # them is a defect this project has already shipped once, recorded in the
    # comment above the picker's call site.
    InModuleScope TerminalStyles {
        It 'Apply-StyleNonWT calls both' {
            $src = (Get-Command Apply-StyleNonWT).ScriptBlock.ToString()
            $src | Should -Match 'Publish-StyleBackgroundProfile'
            $src | Should -Match 'Publish-StyleWezTermConfig'
        }

        It 'the picker calls both' {
            $src = (Get-Command Invoke-TerminalStyle).ScriptBlock.ToString()
            $src | Should -Match 'Publish-StyleBackgroundProfile'
            $src | Should -Match 'Publish-StyleWezTermConfig'
        }

        It 'the WezTerm publisher declines every other terminal' {
            Publish-StyleWezTermConfig -StyleName 'eva' -StyleDir '/tmp/eva' `
                -Scheme ([pscustomobject]@{ background = '#000000' }) -Kind 'AppleTerminal' |
                Should -BeNullOrEmpty
        }
    }
}

Describe 'the WezTerm capability table matches what the writer emits' {
    InModuleScope TerminalStyles {
        BeforeAll {
            $script:capScheme = [pscustomobject]@{
                background = '#0a0006'; foreground = '#ffe8e8'; cursorColor = '#ff3d5a'
            }
            # A style that asks for EVERY field the notice can name, so both
            # directions below are actually exercised.
            $script:capTheme = [pscustomobject]@{
                tabTitle    = 'EVA // NERV'
                tabColor    = '#ff3d5a'
                cursorShape = 'filledBox'
                useAcrylic  = $true
                opacity     = 80
                font        = [pscustomobject]@{ face = 'Cascadia Code'; size = 11 }
                padding     = '12'
            }
        }

        It 'claims exactly what Get-WezTermStyleLua writes' {
            # -Platform Windows: font and padding are claimed there only (the
            # per-tab module off Windows writes neither), and pinning it keeps
            # all four CI legs asserting the same thing.
            $caps = Get-TerminalCapability -Kind 'WezTerm' -Platform Windows
            $caps.OscPalette      | Should -BeTrue
            $caps.BackgroundImage | Should -BeTrue -Because 'the animated GIF is the point'
            $caps.Font            | Should -BeTrue
            $caps.Padding         | Should -BeTrue
            $caps.Persist         | Should -BeTrue
            $caps.Opacity         | Should -BeTrue -Because 'window_background_opacity plus the layer alpha'
            $caps.CursorShape     | Should -BeTrue -Because 'default_cursor_style'
            $caps.TabColor        | Should -BeTrue -Because 'colors.tab_bar.active_tab'
        }

        It 'claims <Flag> only if the generated module really carries it' -ForEach @(
            @{ Flag = 'Font';            Option = 'config\.font = ' }
            @{ Flag = 'Padding';         Option = 'config\.window_padding' }
            @{ Flag = 'Opacity';         Option = 'config\.window_background_opacity' }
            @{ Flag = 'CursorShape';     Option = 'config\.default_cursor_style' }
            @{ Flag = 'TabColor';        Option = 'config\.colors\.tab_bar\.active_tab' }
            @{ Flag = 'BackgroundImage'; Option = 'config\.background' }
            @{ Flag = 'TabTitle';        Option = 'tab_title|set_title' }
        ) {
            # Both directions, against the writer's OUTPUT rather than its
            # source text. A flag turned on with no line behind it makes a style
            # report success, paint nothing, and suppress the notice that would
            # have explained why; a flag left off next to a line that DOES run
            # makes the apply print "WezTerm can't show: X" about something it
            # has just done. TabTitle is the second case's control: nothing
            # writes one, and the title still changes because the style's own
            # prompt sets it.
            $lua = Get-WezTermStyleLua -StyleName 'eva' -Scheme $script:capScheme `
                -Theme $script:capTheme -BackgroundImage '/abs/eva/background.gif'
            if ((Get-TerminalCapability -Kind 'WezTerm' -Platform Windows)[$Flag]) {
                $lua | Should -Match $Option -Because "WezTerm claims $Flag"
            } else {
                $lua | Should -Not -Match $Option -Because "WezTerm does not claim $Flag"
            }
        }
    }
}

Describe 'the background is drawn once, never tiled' {
    InModuleScope TerminalStyles {
        BeforeAll {
            $script:scheme = [pscustomobject]@{ background = '#101010'; foreground = '#f0f0f0' }
        }

        It 'says NoRepeat on both axes for every stretch mode' {
            # WezTerm TILES a background layer by default. Contain deliberately
            # leaves space -- it fits the image inside the pane without cropping
            # -- so a wide window has bare strips at the sides, and WezTerm fills
            # them with copies. Reported on `tombraider` (uniform -> Contain) as
            # the image duplicating once the terminal got wide enough.
            #
            # Asserted over the whole stretch-mode domain, not just the one that
            # was reported: Cover crops to fill and so hides the symptom today,
            # but nothing stops a style from being re-authored to `uniform`.
            foreach ($mode in 'none', 'fill', 'uniform', 'uniformToFill', $null) {
                $theme = [pscustomobject]@{
                    backgroundImage            = '{{BACKGROUND_IMAGE}}'
                    backgroundImageStretchMode = $mode
                }
                $lua = Get-WezTermStyleLua -StyleName 'probe' -Scheme $script:scheme `
                           -Theme $theme -BackgroundImage '/tmp/bg.gif'
                $lua | Should -Match "repeat_x = 'NoRepeat'" -Because "stretch mode '$mode' must draw one image"
                $lua | Should -Match "repeat_y = 'NoRepeat'" -Because "stretch mode '$mode' must draw one image"
            }
        }

        It 'matches Windows Terminal, which has no tiling mode at all' {
            # The styles are authored against Windows Terminal, and none of its
            # four backgroundImageStretchMode values tile: `none` draws one copy
            # at natural size, `fill` stretches one, `uniform` and `uniformToFill`
            # scale one. Repeating is this writer inventing a look no style asked
            # for, which is why it is unconditional rather than a mapped value.
            # Each maps to a size that draws ONE image -- Contain fits it,
            # Cover crops it, 100% stretches it. None of the three repeats, and
            # WezTerm has no size that implies repeating either: tiling is a
            # separate axis, which is exactly why it had to be turned off
            # explicitly rather than falling out of the size mapping.
            $expected = @{
                'none'          = 'Contain'   # draw at natural size: nearest without cropping or distorting
                'fill'          = '100%'      # stretch to the pane
                'uniform'       = 'Contain'   # scale to fit
                'uniformToFill' = 'Cover'     # scale to fill, cropping
            }
            foreach ($mode in $expected.Keys) {
                Get-WezTermBackgroundSize -Mode $mode | Should -Be $expected[$mode] `
                    -Because "'$mode' draws exactly one image, scaled this way"
            }
        }

        It 'every bundled style that ships a background says it' {
            $repoRoot = Split-Path $PSScriptRoot -Parent
            $checked = 0
            foreach ($d in Get-ChildItem (Join-Path $repoRoot 'styles') -Directory) {
                $tp = Join-Path $d.FullName 'theme.json'
                if (-not (Test-Path -LiteralPath $tp)) { continue }
                $theme = [System.IO.File]::ReadAllText($tp, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
                if ($theme.PSObject.Properties.Match('backgroundImage').Count -eq 0) { continue }
                $lua = Get-WezTermStyleLua -StyleName $d.Name -Scheme $script:scheme `
                           -Theme $theme -BackgroundImage '/tmp/bg.gif'
                $lua | Should -Match "repeat_x = 'NoRepeat'" -Because "$($d.Name) ships a background"
                $checked++
            }
            $checked | Should -BeGreaterThan 10 -Because 'a loop that never ran would pass silently'
        }
    }
}

Describe 'the background sits where the style puts it' {
    InModuleScope TerminalStyles {
        BeforeAll { $script:scheme = [pscustomobject]@{ background = '#101010'; foreground = '#f0f0f0' } }

        It 'maps every Windows Terminal alignment onto both WezTerm axes' {
            # Windows Terminal says it in one value that carries both axes;
            # WezTerm takes two. This was hardcoded to Center/Middle for every
            # style, so a composition built around where its image sits was
            # silently re-centred -- tombraider's own README says "right-aligned
            # image so text sits on the left half".
            $expected = @{
                'left'        = @('Left',   'Middle'); 'right'       = @('Right',  'Middle')
                'top'         = @('Center', 'Top');    'bottom'      = @('Center', 'Bottom')
                'topLeft'     = @('Left',   'Top');    'topRight'    = @('Right',  'Top')
                'bottomLeft'  = @('Left',   'Bottom'); 'bottomRight' = @('Right',  'Bottom')
                'center'      = @('Center', 'Middle')
            }
            foreach ($k in $expected.Keys) {
                $a = Get-WezTermBackgroundAlignment $k
                $a.H | Should -Be $expected[$k][0] -Because "'$k' is horizontally $($expected[$k][0])"
                $a.V | Should -Be $expected[$k][1] -Because "'$k' is vertically $($expected[$k][1])"
            }
        }

        It 'emits only values the real binary accepts, and is case-exact' {
            # 'left' is rejected where 'Left' is accepted, and a rejected value
            # is not a differently-placed image -- it is the user's whole config
            # replaced by the default one. Nothing is passed through from the
            # theme; an unrecognised value centres rather than guessing, which is
            # Windows Terminal's own default.
            $hOk = @('Left', 'Center', 'Right'); $vOk = @('Top', 'Middle', 'Bottom')
            foreach ($k in 'left','right','top','bottom','topLeft','topRight','bottomLeft',
                           'bottomRight','center','TOPLEFT','  right  ','nonsense','',$null) {
                $a = Get-WezTermBackgroundAlignment $k
                $a.H | Should -BeIn $hOk -Because "'$k' must not reach the config as an invalid variant"
                $a.V | Should -BeIn $vOk -Because "'$k' must not reach the config as an invalid variant"
            }
            (Get-WezTermBackgroundAlignment 'nonsense').H | Should -Be 'Center'
            (Get-WezTermBackgroundAlignment $null).V      | Should -Be 'Middle'
        }

        It 'carries each bundled style its own declared alignment' {
            $repoRoot = Split-Path $PSScriptRoot -Parent
            $checked = 0; $nonCentre = 0
            foreach ($d in Get-ChildItem (Join-Path $repoRoot 'styles') -Directory) {
                $tp = Join-Path $d.FullName 'theme.json'
                if (-not (Test-Path -LiteralPath $tp)) { continue }
                $theme = [System.IO.File]::ReadAllText($tp, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
                if ($theme.PSObject.Properties.Match('backgroundImage').Count -eq 0) { continue }
                $want = Get-WezTermBackgroundAlignment ($theme.backgroundImageAlignment)
                $lua = Get-WezTermStyleLua -StyleName $d.Name -Scheme $script:scheme `
                           -Theme $theme -BackgroundImage '/tmp/bg.gif'
                $lua | Should -Match "horizontal_align = '$($want.H)'" -Because "$($d.Name) declares $($theme.backgroundImageAlignment)"
                $lua | Should -Match "vertical_align = '$($want.V)'"   -Because "$($d.Name) declares $($theme.backgroundImageAlignment)"
                if ($want.H -ne 'Center' -or $want.V -ne 'Middle') { $nonCentre++ }
                $checked++
            }
            $checked   | Should -BeGreaterThan 10 -Because 'a loop that never ran would pass silently'
            $nonCentre | Should -BeGreaterThan 0  -Because 'if every style centred, this would pass against the hardcoded value it replaced'
        }
    }
}

Describe 'Publish-StyleWezTermConfig per tab' {
    # Packets are compared by bytes (Test-SameBytes, tests/Assert-SameBytes.ps1):
    # on pwsh 7 -ceq ignores ESC and BEL, and a filter that cannot see them
    # matches a packet that lost them.
    InModuleScope TerminalStyles {
        BeforeAll { . (Join-Path $PSScriptRoot 'Assert-SameBytes.ps1') }
        BeforeEach {
            $script:savedData = $script:TStylesDataRoot
            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:h = Join-Path $script:root 'home'
            New-Item -ItemType Directory -Path $script:h -Force | Out-Null
            $script:TStylesDataRoot = Join-Path $script:root 'data'
            New-Item -ItemType Directory -Path $script:TStylesDataRoot -Force | Out-Null
            $script:scheme = [pscustomobject]@{ background = '#0a0006'; foreground = '#ffe8e8' }
            Mock Get-StyleBundledBackground { $null }
            Mock Write-HostOscPacket { $true }
            Mock Write-Host {}
        }
        AfterEach { $script:TStylesDataRoot = $script:savedData }

        It 'per-tab: writes the per-tab module with this style as default and tags this tab' {
            Mock Test-WezTermPerTab { $true }
            Mock Write-WezTermTabModule { 'written' }
            Mock Write-WezTermStyleModule { 'written' }
            Mock Invoke-WezTermTabTag { 'painted' }

            $r = Publish-StyleWezTermConfig -StyleName 'eva' -StyleDir '/tmp/eva' -Scheme $script:scheme `
                -Kind 'WezTerm' -HomeDir $script:h

            $r | Should -Be (Get-WezTermModulePath -HomeDir $script:h)
            Should -Invoke Write-WezTermTabModule -Times 1 -Exactly -ParameterFilter { $DefaultStyle -eq 'eva' }
            Should -Invoke Write-WezTermStyleModule -Times 0 -Exactly
            Should -Invoke Invoke-WezTermTabTag -Times 1 -Exactly -ParameterFilter { $Value -eq 'eva' }
        }

        It 'per-tab: a failed module write names the module, tags nothing and returns nothing' {
            Mock Test-WezTermPerTab { $true }
            Mock Write-WezTermTabModule { 'failed' }
            Mock Invoke-WezTermTabTag { 'painted' }
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $true }

            $r = Publish-StyleWezTermConfig -StyleName 'eva' -StyleDir '/tmp/eva' -Scheme $script:scheme `
                -Kind 'WezTerm' -HomeDir $script:h

            $r | Should -BeNullOrEmpty
            Should -Invoke Invoke-WezTermTabTag -Times 0 -Exactly
            ($out -join ' ') | Should -Match ([regex]::Escape((Get-WezTermModulePath -HomeDir $script:h)))
        }

        It 'off per-tab: writes the single-style module exactly as before' {
            Mock Test-WezTermPerTab { $false }
            Mock Write-WezTermTabModule { 'written' }
            Mock Invoke-WezTermTabTag { 'painted' }

            Publish-StyleWezTermConfig -StyleName 'eva' -StyleDir '/tmp/eva' -Scheme $script:scheme `
                -Kind 'WezTerm' -HomeDir $script:h | Out-Null

            Should -Invoke Write-WezTermTabModule -Times 0 -Exactly
            Should -Invoke Invoke-WezTermTabTag -Times 0 -Exactly
            $lua = [System.IO.File]::ReadAllText((Get-WezTermModulePath -HomeDir $script:h), [System.Text.UTF8Encoding]::new($false))
            $lua | Should -Match ([regex]::Escape("config.color_scheme = 'TerminalStyles eva'"))
        }

        It 'the not-wired notice promises <Promise> on <Platform>' -ForEach @(
            @{ Platform = 'Windows'; Promise = 'every style you apply repaints the running window'; Not = 'restyles the tab' }
            @{ Platform = 'MacOS';   Promise = 'each style you apply restyles the tab you run it in'; Not = 'repaints the running window' }
            @{ Platform = 'Linux';   Promise = 'each style you apply restyles the tab you run it in'; Not = 'repaints the running window' }
        ) {
            Mock Test-WezTermPerTab { $false }
            $lines = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $lines.Add([string]$Object) }
            # No config under $script:h: not wired, so the notice prints.
            Publish-StyleWezTermConfig -StyleName 'eva' -StyleDir '/tmp/eva' -Scheme $script:scheme `
                -Kind 'WezTerm' -HomeDir $script:h -Platform $Platform | Out-Null
            $text = $lines -join ' '
            $text | Should -Match 'Then '
            $text | Should -Match ([regex]::Escape($Promise))
            $text | Should -Not -Match ([regex]::Escape($Not))
        }

        It 'off per-tab: removes the per-tab marker' {
            Mock Test-WezTermPerTab { $false }
            $marker = Get-WezTermTabMarkerPath
            [System.IO.File]::WriteAllText($marker, '')
            [System.IO.File]::Exists($marker) | Should -BeTrue -Because 'the fixture'

            Publish-StyleWezTermConfig -StyleName 'eva' -StyleDir '/tmp/eva' -Scheme $script:scheme `
                -Kind 'WezTerm' -HomeDir $script:h | Out-Null

            [System.IO.File]::Exists($marker) | Should -BeFalse
        }

        It 'redirected output: no tag bytes reach the stream and no record is written' {
            Mock Set-WezTermTabRecord { 'ok' }
            Invoke-WezTermTabTag -Value 'eva' -OutputRedirected $true | Should -Be 'noterminal'
            Invoke-WezTermTabTag -Value '/unstyled' -WithReset -OutputRedirected $true | Should -Be 'noterminal'
            Should -Invoke Write-HostOscPacket -Times 0 -Exactly
            Should -Invoke Set-WezTermTabRecord -Times 0 -Exactly
            [System.IO.File]::Exists((Get-WezTermTabRecordPath)) | Should -BeFalse
        }

        It 'a write that reached no terminal is noterminal and records nothing' {
            Mock Write-HostOscPacket { $false }
            Mock Set-WezTermTabRecord { 'ok' }
            Invoke-WezTermTabTag -Value 'eva' -OutputRedirected $false | Should -Be 'noterminal'
            Should -Invoke Set-WezTermTabRecord -Times 0 -Exactly
        }

        It 'records the unstyled tag as '''', the record''s word for unstyled, and still sends the tag' {
            # The tag says /unstyled to the Lua; the record says '' to every
            # reader (Get-WezTermTabRecord, Get-CurrentStyleName). Recorded as
            # the tag, a reset tab read as no style at all and fell through to
            # whatever was last applied anywhere. Through the real record, in
            # this Describe's data root, keyed by a socket that exists.
            $sock = Join-Path $script:root 'gui-sock'
            [System.IO.File]::WriteAllText($sock, '')
            $savedSock = $env:WEZTERM_UNIX_SOCKET; $savedPane = $env:WEZTERM_PANE
            try {
                $env:WEZTERM_UNIX_SOCKET = $sock; $env:WEZTERM_PANE = '7'
                Invoke-WezTermTabTag -Value $script:WezTermTagUnstyled -WithReset -OutputRedirected $false |
                    Should -Be 'painted'
                Get-WezTermTabRecord | Should -BeExactly ''
                Should -Invoke Write-HostOscPacket -Times 1 -Exactly -ParameterFilter {
                    Test-SameBytes -Actual $Packet -Expected ((Get-OscResetPacket) + (Get-WezTermTagPacket -Value '/unstyled')) }

                Invoke-WezTermTabTag -Value 'eva' -OutputRedirected $false | Should -Be 'painted'
                Get-WezTermTabRecord | Should -BeExactly 'eva' -Because 'a style name is recorded as it is sent'
            } finally {
                $env:WEZTERM_UNIX_SOCKET = $savedSock; $env:WEZTERM_PANE = $savedPane
            }
        }

        It 'per-tab: a failed module write says what this tab and new ones get, true for both doors' {
            # `tstyles <name>` leaves this tab in the new palette; the picker's
            # confirm puts the tab back to its own style. "WezTerm keeps your
            # colors from this session" was true of the first and false of the
            # second, so per tab the notice says only what holds for both.
            Mock Test-WezTermPerTab { $true }
            Mock Write-WezTermTabModule { 'failed' }
            Mock Invoke-WezTermTabTag { 'painted' }
            $lines = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $lines.Add([string]$Object) }

            Publish-StyleWezTermConfig -StyleName 'eva' -StyleDir '/tmp/eva' -Scheme $script:scheme `
                -Kind 'WezTerm' -HomeDir $script:h | Out-Null

            $lines | Should -Contain ('  Could not write ' + (Get-WezTermModulePath -HomeDir $script:h))
            $lines | Should -Contain '  This tab keeps the colors it has now, and new tabs and windows will not'
            $lines | Should -Contain '  get this style''s colors.'
            ($lines -join ' ') | Should -Not -Match 'keeps your colors from this session'
        }

        It 'hands the tag the OutputRedirected it is given, <Redirected>' -ForEach @(
            @{ Redirected = $true }
            @{ Redirected = $false }
        ) {
            # The seam Apply-StyleNonWT carries for the console check. Not
            # forwarded, the tag asked [Console] itself, so a test or caller that
            # pinned the seam still got the real console's answer for the tag.
            Mock Test-WezTermPerTab { $true }
            Mock Test-WezTermStyleWired { $true }
            Mock Write-WezTermTabModule { 'written' }
            Mock Invoke-WezTermTabTag { 'painted' }
            Publish-StyleWezTermConfig -StyleName 'eva' -StyleDir '/tmp/eva' -Scheme $script:scheme `
                -Kind 'WezTerm' -HomeDir $script:h -OutputRedirected $Redirected | Out-Null
            Should -Invoke Invoke-WezTermTabTag -Times 1 -Exactly -ParameterFilter { $OutputRedirected -eq $Redirected }
        }

        It 'Apply-StyleNonWT hands its OutputRedirected to the WezTerm publisher, <Redirected>' -ForEach @(
            @{ Redirected = $true }
            @{ Redirected = $false }
        ) {
            $savedCurrent = $script:TStylesCurrent
            try {
                $script:TStylesCurrent = Join-Path $script:TStylesDataRoot 'current-style.ps1'
                $dir = Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'alpha'
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $dir 'scheme.json'),
                    (@{ name = 'alpha'; background = '#101010'; foreground = '#eeeeee' } | ConvertTo-Json),
                    [System.Text.UTF8Encoding]::new($false))
                Mock Get-TerminalKind { 'WezTerm' }
                Mock Publish-StyleWezTermConfig { $null }
                Mock Publish-StyleVSCodeConfig { $null }
                Apply-StyleNonWT -StyleName 'alpha' -StyleDir $dir -OutputRedirected $Redirected | Out-Null
                Should -Invoke Publish-StyleWezTermConfig -Times 1 -Exactly -ParameterFilter { $OutputRedirected -eq $Redirected }
            } finally { $script:TStylesCurrent = $savedCurrent }
        }

        It 'off per-tab: a failed module write keeps its wording' {
            Mock Test-WezTermPerTab { $false }
            Mock Write-WezTermStyleModule { 'failed' }
            $lines = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $lines.Add([string]$Object) }

            Publish-StyleWezTermConfig -StyleName 'eva' -StyleDir '/tmp/eva' -Scheme $script:scheme `
                -Kind 'WezTerm' -HomeDir $script:h | Out-Null

            $lines | Should -Contain '  WezTerm keeps your colors from this session, but a new window will not.'
        }

        It 'painted: writes the tag packet, records the value, and leads with the OSC reset under -WithReset' {
            Mock Set-WezTermTabRecord { 'ok' }
            Invoke-WezTermTabTag -Value 'eva' -OutputRedirected $false | Should -Be 'painted'
            Should -Invoke Write-HostOscPacket -Times 1 -Exactly -ParameterFilter {
                Test-SameBytes -Actual $Packet -Expected (Get-WezTermTagPacket -Value 'eva') }
            Should -Invoke Set-WezTermTabRecord -Times 1 -Exactly -ParameterFilter { $Value -eq 'eva' }

            Invoke-WezTermTabTag -Value '/unstyled' -WithReset -OutputRedirected $false | Should -Be 'painted'
            Should -Invoke Write-HostOscPacket -Times 1 -Exactly -ParameterFilter {
                Test-SameBytes -Actual $Packet -Expected ((Get-OscResetPacket) + (Get-WezTermTagPacket -Value '/unstyled')) }
        }
    }
}
