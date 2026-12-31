# terminals.ps1 -- terminal backend detection and capability model.
#
# TerminalStyles began as a Windows Terminal tool: a style was applied by
# merging theme.json into WT's settings.json. Every other terminal describes
# itself differently (iTerm2 has Dynamic Profile JSON, Terminal.app has
# NSKeyedArchiver plists, the rest have plain-text configs), and none of them
# support the full WT field set. This file is the seam between "what a style
# asks for" and "what the host terminal can actually do".
#
# Two orthogonal axes:
#
#   Detection   -- which terminal is hosting THIS session (Get-TerminalKind).
#   Capability  -- which style fields that terminal can honour
#                  (Get-TerminalCapability), so callers degrade gracefully
#                  instead of writing settings nothing will read.
#
# Dot-sourced by tstyles.ps1. Kept separate because the WT-specific merge logic
# in tstyles.ps1 is already long, and because the adapters are the part most
# likely to grow (one block per terminal).

# Every capability a style can ask for. A terminal's capability record is a
# hashtable over exactly these keys, so a typo surfaces as a missing key rather
# than a silently-false feature test.
$script:TStylesCapabilityNames = @(
    'OscPalette',      # OSC 4/10/11/12 dynamic colors -- live retint, no config write
    # Can THIS MODULE write a config the terminal reads on startup? True only
    # where a writer exists: Windows Terminal's settings.json, Terminal.app's
    # .terminal profile, WezTerm's generated Lua module, and -- once its owner
    # has said yes -- a VS Code-family editor's settings.json. Not to be confused with a style surviving a new tab,
    # which works on every terminal and owes nothing to this flag -- that is
    # current-style.json plus the OSC re-emit in the startup block, and it
    # carries colors only. Reading Persist as "styles stick here" is what led
    # to five terminals claiming fonts and background images that no code ever
    # delivered.
    'Persist',
    'Font',            # font family + size
    'Opacity',         # window transparency
    'CursorShape',     # block / bar / underscore / filled
    'BackgroundImage', # a wallpaper behind the text
    # Can this module write the style's tabTitle into a config the terminal
    # reads? True only for Windows Terminal's settings.json. Not to be confused
    # with the tab title CHANGING when a style is applied, which happens on
    # every terminal and owes nothing to this flag -- that is the style's own
    # profile.ps1 ($Host.UI.RawUI.WindowTitle) and the staged prompt.sh (OSC 0),
    # both copied unconditionally by the apply. Reading TabTitle as "the title
    # works here" is what had iTerm2 and Terminal.app claiming it with no writer
    # behind either, the same shape as the font and background-image over-claims
    # trimmed in 0.8.x.
    'TabTitle',
    'TabColor',        # per-profile tab accent color
    'Padding'          # interior window padding
)

function Get-TerminalKind {
    # Identify the terminal emulator hosting this session.
    #
    # Every variable read here is inherited by whatever the terminal starts --
    # a VS Code launched with `code .`, another terminal started from a shell,
    # a pwsh inside WSL (Windows Terminal forwards WT_SESSION and WT_PROFILE_ID
    # through WSLENV). A marker proves only that its terminal is somewhere above
    # this process, so the order below follows which marker can be inherited
    # INTO which host:
    #
    #   - iTerm2, WezTerm, Ghostty, Terminal.app and VS Code set TERM_PROGRAM
    #     afresh in the sessions they host;
    #   - kitty and Alacritty never touch TERM_PROGRAM, so one beside their
    #     marker may have been inherited into them;
    #   - Windows Terminal sets no TERM_PROGRAM, and a tab's environment is
    #     rebuilt from the registry unless the profile turns
    #     compatibility.reloadEnvironmentVariables off, or `wt` was given a
    #     command line -- in those cases it inherits the environment of
    #     whatever ran `wt`. So another terminal's markers seldom reach a WT
    #     tab, while WT_SESSION reaches everything a tab starts.
    #
    # Where the environment cannot tell two readings apart, the ladder takes
    # the one that writes no config (see the kitty/Alacritty check). Returns
    # 'Unknown' rather than guessing -- callers fall back to the OSC path,
    # which works nearly everywhere and writes no file.
    #
    # -EnvTable (a hashtable standing in for $env:) and -Platform (what
    # Get-TStylesPlatform would answer) are test seams; real callers omit both.
    # Advanced, so a misspelled seam is a binding error, not a silent read of
    # the live platform.
    #
    # -IncludeWSLTab answers 'WindowsTerminalWSL' rather than 'Unknown' for a
    # WSL tab of Windows Terminal (see the WT_SESSION check at the end). It is
    # for a caller that has to say WHY a Windows Terminal argument was ignored,
    # Get-WTOnlyArgumentNote, where "this isn't Windows Terminal" would be
    # false. No capability record has that kind; never act on it.
    [CmdletBinding()]
    param(
        [hashtable]$EnvTable,
        [string]$Platform = (Get-TStylesPlatform),
        [switch]$IncludeWSLTab
    )

    $get = {
        param([string]$Name)
        if ($null -ne $EnvTable) { return $EnvTable[$Name] }
        return [System.Environment]::GetEnvironmentVariable($Name)
    }

    $program = & $get 'TERM_PROGRAM'
    $term    = & $get 'TERM'
    $vscode  = ($program -eq 'vscode')

    # kitty and Alacritty first: neither sets TERM_PROGRAM, and both KEEP one
    # they inherit, so a kitty window started from a VS Code terminal says
    # 'vscode' too. TERM settles that pair: kitty sets xterm-kitty and
    # Alacritty alacritty (xterm-256color without its terminfo), while VS Code
    # sets xterm-256color on macOS and Linux and no TERM at all on Windows.
    #
    # Any other TERM_PROGRAM beside these markers cannot be settled from here.
    # WezTerm keeps an inherited KITTY_WINDOW_ID and kitty keeps WEZTERM_* and
    # TERM_PROGRAM, so a WezTerm window started from a kitty shell and a kitty
    # window (term xterm-256color) started from a WezTerm shell carry the same
    # variables -- as do Terminal.app/kitty and Ghostty/kitty. This answers
    # kitty or Alacritty, which claim the OSC palette only, rather than WezTerm
    # or Terminal.app, whose writers would write a config that window may not
    # read. The cost: WezTerm, Ghostty or iTerm2 started from a kitty or
    # Alacritty shell is named as that terminal, and WezTerm's module is not
    # written for it. (-and and -or have equal precedence: the parentheses are
    # load-bearing.)
    if ((& $get 'KITTY_WINDOW_ID') -and (-not $vscode -or $term -eq 'xterm-kitty')) { return 'Kitty' }
    if ((& $get 'ALACRITTY_WINDOW_ID') -and (-not $vscode -or $term -like 'alacritty*')) { return 'Alacritty' }

    # VS Code sets TERM_PROGRAM=vscode in every terminal it starts and keeps
    # everything it inherits except VSCODE_*, ELECTRON_*, SNAP* and
    # GDK_PIXBUF_*, so a VS Code started from another terminal carries that
    # terminal's markers. iTerm2, WezTerm and Ghostty overwrite TERM_PROGRAM in
    # their own sessions, so 'vscode' beside their markers below means VS Code
    # is the host. So does 'vscode' beside WT_SESSION, save for a WT tab that
    # inherited it from the VS Code terminal `wt` was run in -- see the Windows
    # Terminal check. Cursor, Windsurf, VSCodium and Insiders set the same
    # value.
    if ($vscode) { return 'VSCode' }

    # Own markers before ITERM_SESSION_ID and TERM_PROGRAM: ITERM_SESSION_ID
    # survives into any child environment -- a tmux server whose environment
    # was captured under iTerm2, `ssh` with SendEnv, another terminal started
    # from an iTerm2 shell -- so a terminal's own marker has to outrank it.
    if (& $get 'GHOSTTY_RESOURCES_DIR') { return 'Ghostty' }
    # WezTerm was identified by TERM_PROGRAM alone, below the iTerm2 gate, while
    # exporting three unambiguous markers this function never read. So a WezTerm
    # window carrying an inherited ITERM_SESSION_ID resolved to 'ITerm2', and
    # WezTerm is the one terminal off Windows with a config writer: the whole
    # Persist/Font/Padding/BackgroundImage set switched off, the Lua module never
    # written, and the "add this line to your wezterm.lua" hint -- the user's only
    # clue -- never printed. The protection the three above get, for the one that
    # loses the most without it.
    if ((& $get 'WEZTERM_PANE') -or (& $get 'WEZTERM_EXECUTABLE') -or
        (& $get 'WEZTERM_UNIX_SOCKET')) { return 'WezTerm' }

    # ITERM_SESSION_ID is set even when TERM_PROGRAM has been clobbered by a
    # multiplexer, so it is the more reliable iTerm2 signal of the two.
    if (& $get 'ITERM_SESSION_ID')   { return 'ITerm2' }

    switch ($program) {
        'Apple_Terminal' { return 'AppleTerminal' }
        'iTerm.app'      { return 'ITerm2' }
        'WezTerm'        { return 'WezTerm' }
        'ghostty'        { return 'Ghostty' }
    }

    # Windows Terminal last, and only where its settings.json is reachable and
    # nothing contradicts it. WT puts WT_SESSION into every process a tab
    # starts and, through WSLENV, into WSL, where pwsh is a Linux install that
    # cannot reach WT's settings.json and the escape sequences WT renders are
    # the path that works. On Windows it is believed only with no TERM_PROGRAM
    # beside it. WT sets none, and a tab's environment is rebuilt from the
    # registry unless the profile turns compatibility.reloadEnvironmentVariables
    # off, or `wt` was given a command line, so a TERM_PROGRAM here was nearly
    # always set by a host started from a WT tab -- Git Bash's mintty sets
    # TERM_PROGRAM=mintty. The exception runs the other way: in those two cases
    # the tab inherits the environment of whatever ran `wt`, so a tab opened
    # from a VS Code terminal is taken for VS Code above, one opened from a
    # WezTerm shell for WezTerm, and one opened from a mintty shell gets the
    # escape sequences only. A host that sets no TERM_PROGRAM and none of the
    # markers above, started from a WT tab, still reads as Windows Terminal:
    # the environment cannot tell it from the tab.
    #
    # Get-TStylesPlatform, never $IsWindows: that is $null on Windows
    # PowerShell 5.1.
    if ($Platform -eq 'Windows' -and -not $program -and (& $get 'WT_SESSION')) { return 'WindowsTerminal' }

    # Off Windows, WT_SESSION with no host named above is a WSL tab of Windows
    # Terminal (or a multiplexer inside one). It stays 'Unknown', the
    # escape-sequence kind, unless the caller asked for it by name.
    if ($IncludeWSLTab -and $Platform -ne 'Windows' -and (& $get 'WT_SESSION')) { return 'WindowsTerminalWSL' }

    return 'Unknown'
}

function Get-TerminalCapability {
    # The capability record for a terminal kind: a hashtable keyed by
    # $script:TStylesCapabilityNames, every value a [bool].
    #
    # These are deliberately conservative. A capability marked $false means
    # "TerminalStyles will not try", which degrades to a plainer theme; marking
    # something $true that the terminal ignores is worse, because the user is
    # told a setting was applied and sees nothing change.
    #
    # Get-UnsupportedStyleField is what makes that concrete: it walks a style's
    # theme.json against this record and every $false flag whose field the style
    # declares becomes a word in the apply's "can't show" line. So turning a flag
    # on next to a new writer also stops the field being named, with nothing in
    # the notice to edit -- the one exception being VS Code's cursor branch
    # there, which still names a shape its writer cannot map while CursorShape
    # is on. Several arms below justify a $false by naming that notice; the
    # notice used to ask two hardcoded questions and mention none of them,
    # which made the justification circular.
    param(
        [string]$Kind = (Get-TerminalKind),
        [string]$Platform = (Get-TStylesPlatform)
    )

    # Baseline: nothing. Each block below turns on only what it can prove.
    $caps = @{}
    foreach ($n in $script:TStylesCapabilityNames) { $caps[$n] = $false }

    switch ($Kind) {
        'WindowsTerminal' {
            # The original target, and still the only one that honours the whole
            # theme.json field set.
            foreach ($n in $script:TStylesCapabilityNames) { $caps[$n] = $true }
        }
        'ITerm2' {
            # iTerm2 can do every one of these, through a Dynamic Profile
            # dropped in ~/Library/Application Support/iTerm2/DynamicProfiles/,
            # which it picks up live with no restart. Nothing in this module
            # writes one yet, and a capability is a promise about what
            # TerminalStyles will deliver -- not about what the terminal could
            # do in principle.
            #
            # Claiming them cost more than leaving them off: BackgroundImage in
            # particular meant a style that ships a GIF reported success,
            # painted nothing (the apply path only builds a profile when the
            # kind is AppleTerminal), skipped the "can't show: background image"
            # notice that explains a plain result, and still had the picker
            # prefetch megabytes of GIFs that could never be drawn.
            #
            # TabTitle went the same way, one round later: nothing here writes
            # an iTerm2 Dynamic Profile, so no tab title is written either. The
            # title a user sees change on an apply is the style's prompt setting
            # it, which needs no capability at all -- see the flag's comment
            # above.
            $caps.OscPalette = $true
        }
        'AppleTerminal' {
            # Persistence goes through a .terminal profile plist. No per-profile
            # tab accent color.
            #
            # BackgroundImage is $true, but it is the one capability here that
            # cannot be delivered to the CURRENT window: there is no escape
            # sequence for an image, so it can only arrive as part of a profile,
            # which means a new window. New-AppleTerminalProfile builds that
            # profile; Apply-StyleNonWT stages it and tells the user how to open
            # it rather than seizing the screen on every apply.
            #
            # OscPalette is $true on the strength of a round-trip probe against
            # Terminal.app 470 (macOS 26): OSC 4/10/11/12 all answered their
            # query form, setting OSC 11 to #ff00ff read back as ff00/0000/ff00,
            # and OSC 111 / OSC 104 restored the profile defaults exactly. So the
            # picker's live preview and its Esc revert both work here with the
            # same escape packets Windows Terminal uses -- no AppleScript needed
            # on the hot path.
            # Font / Opacity / CursorShape are deliberately NOT claimed. The
            # profile this module builds carries colors and a background image
            # and nothing else (see Get-AppleTerminalProfileData), so a style's
            # font and opacity are dropped on the way through. Terminal.app
            # would honour them in a profile; until the profile carries them,
            # saying so here would suppress the "can't show" notice and leave
            # the user comparing an unchanged font against the screenshot.
            #
            # TabTitle is not claimed either, for the reason the flag's own
            # comment gives: Get-AppleTerminalProfileData emits name, type,
            # ProfileCurrentVersion and twenty colour keys -- measured, 23 keys,
            # no CustomTitle and no TitleDisplaysCustomTitle -- so no tab title
            # is written anywhere. The title still changes on an apply, because
            # the style's prompt sets it, exactly as it does on kitty or Ghostty
            # where this flag has always been $false.
            $caps.OscPalette      = $true
            $caps.Persist         = $true
            $caps.BackgroundImage = $true
        }
        # Ghostty / kitty / Alacritty keep their settings in a config file this
        # module has never learned to write -- ghostty's `config`, `kitty.conf`,
        # `alacritty.toml`. Each can do fonts and opacity, but none of it reaches
        # the user through TerminalStyles. What genuinely works on all three is
        # the OSC retint, which is the whole live-preview path, so that is what
        # is claimed.
        #
        # Adding a writer for any of these is the moment to turn its flags on --
        # one terminal at a time, next to the code that delivers it, which is
        # what the WezTerm arm below now does.
        'Ghostty' {
            $caps.OscPalette = $true
        }
        'WezTerm' {
            # lib/wezterm.ps1 generates a Lua module that the user loads from
            # their own wezterm.lua with one pcall-guarded require. Everything
            # claimed here is written by Get-WezTermStyleLua and nothing else is.
            #
            # BackgroundImage is the reason this writer exists: WezTerm is the
            # only terminal off Windows that ANIMATES a GIF, and every bundled
            # style ships one. Terminal.app gets a still first frame at best.
            #
            # Font and Padding are `config.font`/`font_size` and
            # `window_padding`, claimed on Windows only. Off Windows the per-tab
            # module styles one tab at a time, and a font or padding is a
            # property of the whole window: the module does not write either,
            # so both stay the user's own and the notice names them.
            #
            # Font, where it is claimed, is a promise about the STYLE APPLY --
            # the face a style declares in its theme.json. `tstyles font <name>`
            # asks a different question and must not read this flag; it asks
            # Test-FontCommandCanApply (lib/fonts.ps1), because the only font
            # writer that command reaches is Set-ProfileFont, which knows
            # Windows Terminal's settings.json alone.
            #
            # Persist is the module itself, which WezTerm reads on startup --
            # and, because required files are on its config reload watch list,
            # rewriting it also restyles a RUNNING window.
            #
            # Opacity, CursorShape and TabColor are claimed as of the round that
            # added them to Get-WezTermStyleLua, each next to the line that
            # writes it and each proved accepted by wezterm
            # 20240203-110809-5046fc22 with config_builder validation on:
            #
            #   Opacity      window_background_opacity, from theme.json's 0-100
            #                opacity, plus the same fraction on the base colour
            #                background layer -- with a layer list that is the
            #                alpha WezTerm actually multiplies by, so the window
            #                setting alone would have left the one bundled style
            #                that asks for transparency painting an opaque
            #                layer over a transparent window. useAcrylic adds
            #                macos_window_background_blur, guarded behind
            #                wezterm.target_triple:find('darwin') because the
            #                file is also read on Linux and an unknown field
            #                there costs the whole config.
            #   CursorShape  default_cursor_style, mapping all six Windows
            #                Terminal shapes and emitting nothing for a value it
            #                does not recognise (an invalid enum is a config
            #                error, which is the user's whole appearance).
            #   TabColor     colors.tab_bar.active_tab.bg_color / .fg_color,
            #                merged field by field into whatever the user's own
            #                config.colors already holds.
            #
            # TabTitle stays $false: nothing writes a tab title into this module
            # -- the title a user sees change on an apply is the style's own
            # prompt, which needs no capability, exactly as on Terminal.app and
            # kitty. The theme's experimental.retroTerminalEffect has no WezTerm
            # analogue and no capability flag either; it is dropped in silence,
            # as it is on every terminal but Windows Terminal.
            $caps.OscPalette      = $true
            $caps.Persist         = $true
            $caps.Font            = ($Platform -eq 'Windows')
            $caps.Padding         = ($Platform -eq 'Windows')
            $caps.BackgroundImage = $true
            $caps.Opacity         = $true
            $caps.CursorShape     = $true
            $caps.TabColor        = $true
        }
        'Kitty' {
            $caps.OscPalette = $true
        }
        'Alacritty' {
            $caps.OscPalette = $true
        }
        'VSCode' {
            # The integrated terminal honours OSC colors for the session, and
            # lib/vscodewriter.ps1 writes the rest into the editor's own
            # settings.json -- but only for an editor it can identify, whose
            # owner has said yes (asked once; see Request-VSCodeWriterConsent).
            # So the claim is CONDITIONAL, and Test-VSCodeWriterActive is the
            # same answer the writer itself acts on: the "can't show" notice and
            # the write cannot disagree about one apply.
            #
            # Font and CursorShape are terminal.integrated.fontFamily/fontSize/
            # fontWeight and terminal.integrated.cursorStyle. Opacity, Padding,
            # TabColor, TabTitle and BackgroundImage have no VS Code setting --
            # terminal.background is a solid colour -- so they stay off. The
            # notice names them as it does everywhere: Opacity only when a style
            # asks for transparency, and TabTitle never, because the style's
            # prompt sets the title on every terminal.
            $caps.OscPalette = $true
            if (Test-VSCodeWriterActive) {
                $caps.Persist     = $true
                $caps.Font        = $true
                $caps.CursorShape = $true
            }
        }
        default {
            # Unknown terminal: assume only the lowest common denominator. Nearly
            # every emulator written in the last two decades handles OSC 4/10/11,
            # and getting it wrong costs one stray escape sequence, not a
            # corrupted config file.
            $caps.OscPalette = $true
        }
    }

    return $caps
}

function Test-TerminalCapability {
    # Convenience predicate: does $Kind support $Capability?
    # Throws on an unknown capability name so a typo fails loudly at the call
    # site instead of quietly reading as "unsupported".
    param(
        [Parameter(Mandatory)][string]$Capability,
        [string]$Kind = (Get-TerminalKind)
    )
    if ($script:TStylesCapabilityNames -notcontains $Capability) {
        throw "Unknown terminal capability '$Capability'. Known: $($script:TStylesCapabilityNames -join ', ')"
    }
    return [bool](Get-TerminalCapability -Kind $Kind)[$Capability]
}

function Get-TerminalDisplayName {
    # Human-readable name for messages ("Ghostty", not "Ghostty" == kind by
    # accident). Kept as an explicit map so renaming a kind doesn't silently
    # change user-facing output.
    param([string]$Kind = (Get-TerminalKind))
    switch ($Kind) {
        'WindowsTerminal' { 'Windows Terminal' }
        'AppleTerminal'   { 'Terminal.app' }
        'ITerm2'          { 'iTerm2' }
        'Ghostty'         { 'Ghostty' }
        'WezTerm'         { 'WezTerm' }
        'Kitty'           { 'kitty' }
        'Alacritty'       { 'Alacritty' }
        'VSCode'          { 'VS Code terminal' }
        default           { 'this terminal' }
    }
}

function Test-HostOutputVisible {
    # True when this session's stdout is a terminal a human is looking at.
    #
    # Guards everything the module prints at load time -- the OSC palette and
    # the style's banner. `pwsh -c '...' > out.txt` from a $PROFILE that imports
    # TerminalStyles would otherwise prepend a banner and ~280 bytes of escape
    # sequences to out.txt, quietly corrupting the output of any script that
    # captures it. Redirected output has no terminal listening, so suppressing
    # is free.
    try {
        return -not [Console]::IsOutputRedirected
    } catch {
        # No console object at all (hosted runspace, some CI harnesses).
        return $false
    }
}

function Test-StyledHost {
    # True when the host terminal can actually render a style, and therefore
    # when it makes sense to load the style's prompt/banner at startup.
    #
    # Replaces the old Test-InWindowsTerminal gate. The original reasoning was
    # "only WT renders the colors, so only load the themed prompt there" -- that
    # reasoning is right, but WT is no longer the only terminal that qualifies.
    # Any terminal that can take an OSC palette, or that we can write a config
    # for, will render the style; a bare pipe or a dumb host will not.
    param([string]$Kind = (Get-TerminalKind))
    $caps = Get-TerminalCapability -Kind $Kind
    return [bool]($caps.OscPalette -or $caps.Persist)
}

function Get-CurrentStyleRecordPath {
    # Where the "which style is applied" record lives. Every apply writes it,
    # on Windows Terminal too (Apply-StyleDirect, the picker, apply.ps1):
    # Get-CurrentStyleName asks it first, and is left with only it when
    # current-style.ps1 has nothing to byte-compare (-KeepPrompt, or a style
    # with no profile.ps1). Off
    # Windows Terminal it is also what the startup re-emit reads to restore
    # colors in a new tab.
    Join-Path $script:TStylesDataRoot 'current-style.json'
}

function Set-CurrentStyleRecord {
    # Record the applied style. Best-effort: a failure to write the record makes
    # `tstyles current` and the startup re-emit forget the choice, but it must
    # never take down an apply that already succeeded.
    param(
        [Parameter(Mandatory)][string]$StyleName,
        [string]$Kind = (Get-TerminalKind)
    )
    try {
        $record = [pscustomobject]@{
            name      = $StyleName
            terminal  = $Kind
            appliedAt = (Get-Date).ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
            # Says this release wrote the record: every colorScheme it put in
            # settings.json is a style folder's name. Test-ThemeSchemeIsProof
            # reads it; a record without it may be an older release's.
            schemeByFolder = $true
        }
        $json = $record | ConvertTo-Json -Depth 5
        [System.IO.File]::WriteAllText((Get-CurrentStyleRecordPath), $json, [System.Text.UTF8Encoding]::new($false))
    } catch { }

    # A scene chosen for this apply (lib/scenes.ps1) becomes the style's
    # recorded scene HERE, the one place every apply reports success, and not
    # where it was chosen: an apply that fails never reaches this line, so the
    # record stays on the scene that is really applied. Its own try, so a
    # style record that could not be written does not cost the scene.
    #
    # The choice is NOT let go of here: that is the apply's own finally. Half
    # of an apply runs after this line -- the staged shell state, the prompt,
    # the "Style applied" label -- and it has to go on reading the scene being
    # applied. Dropped here, it read the record instead, and when this write
    # had failed (it is best-effort) that was the PREVIOUS scene.
    try {
        $held = Get-PendingStyleScene -StyleName $StyleName
        if ($held) { Set-StyleSceneRecord -StyleName $StyleName -Scene $held.Scene -Time $held.Time }
    } catch { }
}

function Get-CurrentStyleRecord {
    # The recorded style, or $null when there is none / the file is unreadable
    # or corrupt. Corruption self-heals: the next apply overwrites it.
    $path = Get-CurrentStyleRecordPath
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try {
        $json = [System.IO.File]::ReadAllText($path, [System.Text.UTF8Encoding]::new($false))
        if (-not $json.Trim()) { return $null }
        $record = $json | ConvertFrom-Json
        if (-not $record.name) { return $null }
        return $record
    } catch {
        return $null
    }
}

function Test-ThemeSchemeIsProof {
    # Could an apply of this style have put its theme.json's colorScheme on a
    # Windows Terminal profile, though no style folder has that name? Only an
    # older release's could, so $true takes its record: of this very style,
    # applied in Windows Terminal, without schemeByFolder. This release writes
    # a colorScheme only when it names an installed style, and otherwise
    # nothing, but records the style all the same; an apply in another terminal
    # records it and never writes that settings.json; and no record can mean a
    # reset cleared it. In each, trusting a theme.json that says `Campbell`
    # would strip a profile the user set up by hand with Campbell.
    #
    # Half of the proof: the caller also asks Test-WTSchemeDefined.
    param([Parameter(Mandatory)][string]$StyleName)
    $record = Get-CurrentStyleRecord
    if (-not $record) { return $false }
    if ([string]$record.name -ne $StyleName) { return $false }
    if ([string]$record.terminal -ne 'WindowsTerminal') { return $false }
    return -not ($record.PSObject.Properties.Match('schemeByFolder').Count -and $record.schemeByFolder -eq $true)
}

function Clear-CurrentStyleRecord {
    # Forget the applied style (used by `tstyles reset`). -Force so the write
    # survives a read-only attribute; missing file is not an error.
    $path = Get-CurrentStyleRecordPath
    if (Test-Path -LiteralPath $path) {
        Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    }
}

function Write-HostOscPacket {
    # Emit raw escape bytes to the terminal.
    #
    # [Console]::Out.Write, NOT Write-Host: Write-Host routes through the
    # PowerShell host's formatting layer, which can swallow or re-encode control
    # characters (and in a transcript or a redirected stream would write the
    # escapes as visible text). Console.Out goes straight at stdout, which is
    # where the terminal is listening. Flush so the repaint happens now rather
    # than whenever the buffer next drains -- the picker depends on that
    # immediacy for per-keystroke preview.
    # Returns $true when the bytes actually reached a terminal, $false when
    # there was none to reach. Callers MUST NOT assume success: an apply that
    # silently painted nothing and still reported "Style applied" is exactly the
    # confusion this return value exists to prevent.
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Packet)
    if (-not $Packet) { return $false }

    # Never write escape bytes into a redirected stream. The module re-emits the
    # applied style's palette when it loads, and a $PROFILE that imports it turns
    # every `pwsh -c ... > out.txt` and every piped invocation into a file with
    # ~280 bytes of OSC glued to the front of the real output. Redirected stdout
    # means nothing is listening for escape sequences, so there is nothing to
    # lose by staying quiet. (The shell loader makes the same check via $-.)
    try {
        if ([Console]::IsOutputRedirected) { return $false }
    } catch {
        # No console at all (a runspace, a hosted app): also nothing to paint.
        return $false
    }

    try {
        [Console]::Out.Write($Packet)
        [Console]::Out.Flush()
        return $true
    } catch {
        # A redirected/absent console (CI, a job runspace) has nothing to paint.
        # Silent by design: colors are cosmetic, and throwing here would abort an
        # otherwise-successful apply.
        return $false
    }
}

function Invoke-TerminalStyleOscApply {
    <#
    .SYNOPSIS
    Retint the live terminal to $Scheme via OSC. Returns a STATUS, not a bool.

    .DESCRIPTION
    `painted`     the packet reached the terminal.
    `nocolors`    the scheme carried nothing this tool can read, so nothing was
                  sent. The terminal was never asked and is not at fault.
    `noterminal`  there was a packet, and no terminal to take it -- redirected
                  stdout, a runspace, a hosted app.
    `unsupported` this terminal kind cannot take an OSC palette at all.

    A status names the category, which is what a caller branches on. This
    returned $true/$false, and `nocolors` and `noterminal` arrived as the same
    $false -- so a hand-authored style whose values are X11 colour words
    ("black") or `rgb()` made `tstyles <name>` print "Style applied" and then
    "this terminal did not accept live color changes" at a terminal that had
    repainted perfectly for the style before it. Callers MUST NOT assume
    success: an apply that silently painted nothing and still reported "Style
    applied" is what this return value exists to prevent.

    The packet is built here and tested BEFORE the write, so Write-HostOscPacket
    keeps its bool and its empty-packet guard: an empty string really did paint
    nothing, which is all that function is asked.
    #>
    param(
        [Parameter(Mandatory)]$Scheme,
        [string]$Kind = (Get-TerminalKind)
    )
    if (-not (Get-TerminalCapability -Kind $Kind).OscPalette) { return 'unsupported' }
    $packet = Get-SchemeOscPacket -Scheme $Scheme
    if (-not $packet) { return 'nocolors' }
    # Report what actually happened, not what the terminal is capable of. The
    # two differ whenever stdout is redirected -- a pipe, a file, an agent shell
    # -- and reporting capability there made `tstyles <name>` claim success
    # while changing nothing on screen.
    if (Write-HostOscPacket -Packet $packet) { return 'painted' }
    return 'noterminal'
}

function Invoke-TerminalStyleOscReset {
    # Hand color control back to the terminal's own configured scheme.
    # Still a bool, deliberately: Get-OscResetPacket is a constant and is never
    # empty, so the `nocolors` answer its apply sibling has cannot arise here.
    param([string]$Kind = (Get-TerminalKind))
    if (-not (Get-TerminalCapability -Kind $Kind).OscPalette) { return $false }
    return (Write-HostOscPacket -Packet (Get-OscResetPacket))
}

# === zsh / bash support ====================================================
#
# TerminalStyles is a PowerShell module, but a Mac user's login shell is
# usually zsh. The colors are a property of the terminal, not the shell, so
# they apply either way -- but the prompt and banner would not, and a zsh user
# would get a half-applied style.
#
# The shell side therefore reads only precomputed files. It never starts
# pwsh: the loader runs on every interactive shell start, and paying
# PowerShell's startup cost there would be felt on every new tab.

function Get-ShellRuntimePath {
    # Staged copy of shell/tstyles.sh under the data root.
    #
    # The loader block in ~/.zshrc points here rather than at the module
    # directory, because a PSResourceGet upgrade installs to a NEW versioned
    # directory -- a path baked into ~/.zshrc at install time would dangle after
    # the first update. The data root is stable across versions.
    Join-Path $script:TStylesDataRoot 'tstyles.sh'
}

function Get-ShellPromptPath { Join-Path $script:TStylesDataRoot 'current-prompt.sh' }
function Get-ShellOscPath    { Join-Path $script:TStylesDataRoot 'current-style.osc' }

function Get-ShellCliPath { Join-Path $script:TStylesDataRoot 'tstyles-cli.ps1' }

# WHY the last staging step failed, in the OS's own words.
#
# A status names the CATEGORY of failure, which is what the caller branches on,
# and it cannot also carry the reason -- but the reason is the actionable half:
# "access is denied" and "no space left on the device" send the user to two
# different places. Set by the function that returns the non-'ok' status, and
# valid only for the caller that just received one.
$script:TStylesShellStagingError = $null

function Copy-ShellFileAsLf {
    <#
    .SYNOPSIS
    Stage a shell script into the data root with LF endings, whatever the
    source has.

    .DESCRIPTION
    The LAST line of defence, and the only one standing where it matters. A CR
    is part of the token to zsh and bash, so one in a staged .sh is not a
    cosmetic difference -- it is

        tstyles.sh:37: command not found: ^M
        tstyles.sh:41: parse error near `in^M'

    on every interactive shell, which is what PSGallery 0.8.32 and 0.8.33
    shipped. Three guards already exist and every one of them sits upstream of
    here: .gitattributes stops a Windows checkout converting the file,
    tests/Shell-Files-Are-LF pins the repo, and scripts/publish.ps1 refuses to
    publish a package carrying one. None of them protects a machine that
    ALREADY has a bad copy, and none of them runs at the moment the bytes land
    in somebody's home directory. This does.

    It also means a user stuck on one of those releases recovers by applying a
    style, which matters because that failure blocks its own cure: the
    `tstyles` shell function is defined by the very file that is broken, so
    `tstyles update` from zsh cannot run. Recovering meant knowing to open pwsh
    and call Invoke-TerminalStylesUpdate by hand, and nothing said so.

    Copy-Item is a byte copy, so it faithfully reproduces whatever it is given.
    Read, strip, write -- and write with a UTF8Encoding that emits no BOM,
    because a BOM at the top of a sourced script is the same class of bug in a
    different disguise.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Destination
    )
    $text = [System.IO.File]::ReadAllText($Source, [System.Text.UTF8Encoding]::new($false))
    # -replace, not TrimEnd: a CR in the MIDDLE of the file is the one that
    # breaks a line, and 0.8.32 had one on every line.
    $text = $text -replace "`r`n", "`n" -replace "`r", "`n"
    [System.IO.File]::WriteAllText($Destination, $text, [System.Text.UTF8Encoding]::new($false))
}

function Sync-ShellRuntime {
    # Refresh the staged runtime from the module. Runs on every apply, and from
    # the staged-copies refresh (Invoke-StagedCopiesRefresh) at the first command
    # after an update, so an upgraded module's runtime replaces the staged copy
    # without the user having to re-run shell-init.
    #
    # Returns a STATUS, not a boolean:
    #   'ok'       -- tstyles.sh and the generated shim are staged and current
    #   'nosource' -- shell/tstyles.sh is not in the module: a broken install
    #   'failed'   -- the data root would not take the write; the reason is in
    #                 $script:TStylesShellStagingError
    #
    # The last two are two unrelated things that used to be one $false, and the
    # caller printed the FIRST cause for both. So a user whose data root was
    # read-only, root-owned after a sudo install, or simply full was told
    # "shell/tstyles.sh missing from the module" -- which sends them to reinstall
    # the module, the one action that cannot help -- while the directory really
    # at fault was never named. Same rule as Unregister-ShellLoader's
    # statuses, and the same reason.
    $script:TStylesShellStagingError = $null
    $src = Join-Path (Join-Path $script:TStylesModuleRoot 'shell') 'tstyles.sh'
    if (-not (Test-Path -LiteralPath $src)) { return 'nosource' }
    try {
        # -ErrorAction Stop because Copy-Item ALSO writes the failure to the
        # error stream: without it a red "Access to the path ... is denied"
        # printed immediately above the message that contradicted it.
        # Through Copy-ShellFileAsLf, not Copy-Item: this is the last point at
        # which these bytes are ours, and a CR here is `command not found: ^M`
        # on every interactive shell.
        Copy-ShellFileAsLf -Source $src -Destination (Get-ShellRuntimePath)

        # Entry point for the `tstyles` shell function. Generated rather than
        # shipped because a BOOTSTRAP or HOMEBREW install is not on
        # $env:PSModulePath, so `Import-Module TerminalStyles` by name would find
        # nothing there and a path has to be baked in. Get-ModuleImportTarget
        # decides that for this shim and for the $PROFILE loader
        # Invoke-TerminalStylesRegister writes, so the two cannot disagree.
        #
        # A PSGallery install (and a Scoop one, which is on the path) is the other
        # case and needs the opposite. Its module root is a VERSION-stamped
        # directory, and Update-PSResource
        # installs alongside rather than in place -- three versions are a normal
        # sight under ~/.local/share/powershell/Modules/TerminalStyles. Baking
        # that path in pinned the shell's `tstyles` to whichever version was
        # current when shell-init last ran, permanently: `tstyles update` from
        # zsh ran Update-PSResource, printed "Update complete", and the next
        # `tstyles` still executed the old code, so the user silently kept every
        # bug the release had fixed.
        #
        # "Regenerated on every apply, so an upgrade refreshes the path" -- the
        # note that used to stand here -- cannot be true of it. The regeneration
        # runs INSIDE the module the shim just loaded, so $script:TStylesModuleRoot
        # is the stale root and it rewrites the same stale path. A fixed point.
        # Nothing reachable from the shell could break out of it.
        #
        # By name, PowerShell's own autoload picks the highest version, which is
        # what an update is for. The user module directory is on the default
        # PSModulePath in any pwsh, whatever shell started it.
        $importTarget = Get-ModuleImportTarget
        $importLine = if ($importTarget.Kind -eq 'Path') {
            # Escaped (as Get-LoaderImportLine does, which also doubles the curly
            # quotes) for the single-quoted string it is interpolated into. An
            # apostrophe in the path -- ~/Documents/O'Brien/... is an ordinary macOS
            # home -- otherwise closed the quote early and produced a shim that
            # could not parse, so every `tstyles` call from zsh died on a syntax
            # error while Sync-ShellRuntime reported success.
            "Import-Module '$([System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($importTarget.Value))' -DisableNameChecking"
        } else {
            "Import-Module $($importTarget.Value) -DisableNameChecking"
        }
        $cli = @"
# Generated by TerminalStyles -- do not edit; rewritten on every style apply and by
# the first tstyles command after the module is updated.
# Entry point for the ``tstyles`` shell function in tstyles.sh.
`$ErrorActionPreference = 'Stop'
# Load the library WITHOUT its shell-startup behaviour. A normal import
# re-emits the CURRENTLY applied style's palette and dot-sources its
# profile.ps1 -- so ``tstyles list`` from zsh repainted the terminal and printed
# the old style's banner before it listed anything.
`$global:TStylesNoAutoLoad = `$true
$importLine
Invoke-TerminalStyle @args
"@
        [System.IO.File]::WriteAllText((Get-ShellCliPath), $cli, [System.Text.UTF8Encoding]::new($false))
        # Record which release these two files came from, only now that both are
        # down: a failed copy returns above and leaves the old stamp, so the next
        # check still sees them as stale. While a refresh has failed in this
        # session ($script:TStylesStagedRefreshFailed) Update-StagedStamp leaves
        # the module member alone: the copies that refresh could not reach are
        # still old, and stamping the running release here would hide them from
        # the next command's retry.
        Update-StagedStamp -Group module
        return 'ok'
    } catch {
        $script:TStylesShellStagingError = $_.Exception.Message
        return 'failed'
    }
}

function Set-ShellStyleState {
    # Stage everything the zsh/bash loader needs for $StyleName:
    #   current-style.osc  -- the exact escape packet, so a new tab restores the
    #                         palette with one `cat` and no computation
    #   current-prompt.sh  -- the style's prompt/banner, if it ships one
    #
    # Best-effort throughout: a PowerShell user with no shell integration set up
    # should never see an apply fail because these could not be written.
    #
    # Best effort still has to REPORT, so it returns 'ok' or 'failed' (with the
    # reason in $script:TStylesShellStagingError) rather than nothing. The catch
    # below used to be `} catch { }`, and these two files are what every FUTURE
    # zsh/bash tab reads: one failed write left them on the PREVIOUS style while
    # the apply printed its ordinary green success block and told the user the
    # style was saved for the next tab. The half that repaints THIS tab has
    # always reported its own failure precisely; this is the half that decides
    # every tab after it.
    #
    # Every call site must CONSUME the status -- a bare statement would emit it
    # into `tstyles`' own output. tests/Picker-ShellStateStaging.Tests.ps1 walks
    # the AST for that.
    param(
        [Parameter(Mandatory)][string]$StyleName,
        [Parameter(Mandatory)][string]$StyleDir,
        [Parameter(Mandatory)]$Scheme,
        [switch]$KeepPrompt,
        # The refresh (Invoke-StagedCopiesRefresh) runs Sync-ShellRuntime itself,
        # and only when tstyles.sh already exists: it must never create a copy
        # the user did not have, which the runtime sync below would do.
        [switch]$SkipRuntime
    )
    $script:TStylesShellStagingError = $null
    try {
        $enc = [System.Text.UTF8Encoding]::new($false)
        [System.IO.File]::WriteAllText((Get-ShellOscPath),
            (Get-SchemeOscPacket -Scheme $Scheme), $enc)

        $promptSrc = Join-Path $StyleDir 'prompt.sh'
        $promptDst = Get-ShellPromptPath
        if (-not $KeepPrompt -and (Test-Path -LiteralPath $promptSrc)) {
            # Same rule as tstyles.sh above: a style's prompt.sh is sourced by
            # the same shells and breaks the same way.
            Copy-ShellFileAsLf -Source $promptSrc -Destination $promptDst
        } elseif (Test-Path -LiteralPath $promptDst) {
            # -KeepPrompt, or a style with no shell prompt: drop the previous
            # style's, or the old prompt would outlive the style that installed it.
            Remove-Item -LiteralPath $promptDst -Force -ErrorAction SilentlyContinue
        }

        # Deliberately NOT folded into the status above. A stale or unwritten
        # tstyles.sh does not change what the next tab looks like: the rc block
        # sources whatever is there, and the palette and prompt staged above are
        # the new style's. shell-init is the command that promises the runtime,
        # and it reports this failure with the path and the reason.
        if (-not $SkipRuntime) { [void](Sync-ShellRuntime) }
        # After the copies, so a throw above leaves the previous `shell` member
        # naming what the files still hold.
        Update-StagedStamp -Group shell -StyleName $StyleName -KeepPrompt:$KeepPrompt
        return 'ok'
    } catch {
        $script:TStylesShellStagingError = $_.Exception.Message
        return 'failed'
    }
}

function Get-UnsupportedStyleField {
    <#
    .SYNOPSIS
    The parts of a style this terminal cannot show, named for the user.

    .DESCRIPTION
    The reader the capability table never had. The notice was two hardcoded
    questions -- background image and tab color -- so the four flags the table
    keeps $false expressly to trigger it could not produce a word on screen:
    Font, Opacity, CursorShape and Padding had no reader anywhere outside
    terminals.ps1. The table's own comments assert the opposite -- "saying so
    here would suppress the 'can't show' notice", at AppleTerminal's
    Font/Opacity/CursorShape, and the same argument at WezTerm's Opacity before
    the writer learned to deliver it -- which made the rationale circular: the
    flags stayed off to trigger a notice that never mentioned them.

    Measured on the bundled `forest` on Terminal.app before this existed: the
    style declares font, opacity, cursorShape, tabColor and padding, the table
    says no to all five, and the apply printed "Terminal.app can't show: tab
    color." So a user comparing an unchanged Cascadia-Code-less window against
    the screenshot was told about the one field they could not see anyway.

    Driven off the capability record so a flag is load-bearing: flip one on next
    to a new writer and the field stops being named, with nothing here to edit.
    The one exception is VS Code's cursor branch below: settings.json takes
    three cursor shapes, so a shape outside them is still named while the
    CursorShape flag is on.

    Two fields are deliberately NOT asked about:

      colorScheme  -- the palette has its own, better notices upstream
                      ('nocolors', the redirected-output note, and the
                      per-slot unreadable-hex list).
      tabTitle     -- the style's prompt.ps1/prompt.sh sets the title on EVERY
                      terminal, so "can't show: tab title" would be false
                      wherever the flag is $false. See the flag's comment.

    Returns a [string[]] of human-readable field names, in a fixed order so the
    same style on the same terminal always reads the same. Empty when the style
    ships no theme.json: with nothing declared there is no claim to fall short
    of, and asking would cost a background resolution (up to four serial
    10-second HTTP attempts) for a style that declares no background.
    #>
    param(
        [Parameter(Mandatory)][AllowNull()]$Theme,
        [Parameter(Mandatory)][string]$StyleDir,
        [Parameter(Mandatory)][string]$Kind
    )

    if (-not $Theme) { return @() }

    $caps = Get-TerminalCapability -Kind $Kind
    $unsupported = @()

    $declares = {
        param([string]$Name)
        return ($Theme.PSObject.Properties.Match($Name).Count -gt 0)
    }

    # Capability first, deliberately -- and this is the ONLY background
    # resolution on the unsupported path. Get-StyleBundledBackground can make up
    # to four serial 10-second HTTP attempts against the gifs branch, so as the
    # left operand it ran even where the answer could not matter. Ordered this
    # way it is mutually exclusive with Publish-StyleBackgroundProfile's call,
    # which needs $caps.BackgroundImage to be true.
    #
    # Asked of the resolved IMAGE rather than the theme key, because the key is
    # a placeholder: every bundled theme.json carries "{{BACKGROUND_IMAGE}}"
    # whether or not an image exists to substitute into it.
    if (-not $caps.BackgroundImage -and (Get-StyleBundledBackground -StyleDir $StyleDir)) {
        $unsupported += 'background image'
    }
    if ((& $declares 'font') -and -not $caps.Font) { $unsupported += 'font' }

    # Opacity is the one field where "declared" is not the same as "asked for".
    # Fifteen of the sixteen bundled styles set opacity 100 with useAcrylic
    # false, which is a request for an ordinary opaque window -- exactly what a
    # terminal that cannot do transparency already gives. Naming it there would
    # be noise on every apply and would teach the user to ignore the line that
    # carries the real drops.
    if (-not $caps.Opacity) {
        $wantsTransparency = $false
        if (& $declares 'opacity') {
            $parsed = 0.0
            if ([double]::TryParse("$($Theme.opacity)", [System.Globalization.NumberStyles]::Float,
                                   [cultureinfo]::InvariantCulture, [ref]$parsed)) {
                if ($parsed -lt 100) { $wantsTransparency = $true }
            }
        }
        if ((& $declares 'useAcrylic') -and $Theme.useAcrylic) { $wantsTransparency = $true }
        if ($wantsTransparency) { $unsupported += 'opacity' }
    }
    if ((& $declares 'cursorShape') -and -not $caps.CursorShape) {
        $unsupported += 'cursor shape'
    } elseif ($Kind -eq 'VSCode' -and (& $declares 'cursorShape') -and
              -not (Get-VSCodeCursorStyle -CursorShape "$($Theme.cursorShape)")) {
        # VS Code takes three shapes, and Get-VSCodeStylePlan writes nothing for
        # one it cannot map -- so the flag being on does not cover THIS style's
        # cursor.
        $unsupported += 'cursor shape'
    }
    if ((& $declares 'padding')     -and -not $caps.Padding)     { $unsupported += 'padding' }
    if ((& $declares 'tabColor')    -and -not $caps.TabColor)    { $unsupported += 'tab color' }

    return @($unsupported)
}

function Show-UnsupportedStyleField {
    # The notice both apply doors print for the fields above. Shared for the
    # reason Show-ShellStagingFailure is: `tstyles <name>` printed it and the
    # picker's confirm path printed nothing at all, so `tstyles` + Enter on
    # Terminal.app said not one word about any dropped field.
    #
    # Leading blank line, no trailing one: the callers own their own spacing.
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Field,
        [Parameter(Mandatory)][string]$Kind
    )
    if (@($Field).Count -eq 0) { return }
    Write-Host ""
    Write-Host ("  {0} can't show: {1}." -f (Get-TerminalDisplayName -Kind $Kind),
                (@($Field) -join ', ')) -ForegroundColor DarkGray
}

function Show-ShellStagingFailure {
    # The notice both apply doors print when Set-ShellStyleState could not
    # stage. Written once on purpose: `tstyles <name>` and the picker stage the
    # same two files, they have already drifted apart over exactly this -- the
    # picker did not stage them at all for several releases -- and a notice that
    # exists on one door and not the other is the defect this whole file is
    # being edited for.
    #
    # Leading blank line, no trailing one: the callers own their own spacing.
    #
    # -Refresh is the notice for the refresh a newer release triggers
    # (Invoke-StagedCopiesRefresh): nothing was being applied, so the copies keep
    # the release before this one, not a previous style, and PowerShell's
    # current-style.ps1 is among them.
    #
    # -Restore is the notice for shell-init's restore of the recorded style
    # (Restore-ShellStyleStateFromRecord): shell-remove had deleted the copies, so
    # nothing is staged and "keep the PREVIOUS style" would be false.
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Status,
        [switch]$Refresh,
        [switch]$Restore
    )
    if ($Status -eq 'ok') { return }
    Write-Host ""
    Write-Host ("  Could not stage the shell files under {0}: {1}" -f
                $script:TStylesDataRoot, $script:TStylesShellStagingError) -ForegroundColor Yellow
    if ($Refresh) {
        Write-Host "  New tabs keep the copies from the release before this one until that is fixed." -ForegroundColor Yellow
    } elseif ($Restore) {
        Write-Host "  New zsh/bash tabs will not show the style until that is fixed." -ForegroundColor Yellow
    } else {
        Write-Host "  New zsh/bash tabs will keep the PREVIOUS style until that is fixed." -ForegroundColor Yellow
    }
}

function Clear-ShellStyleState {
    # Inverse of Set-ShellStyleState. The staged runtime (tstyles.sh) stays --
    # it is the loader's target, and removing it would break the block in
    # ~/.zshrc rather than just unstyling the shell.
    foreach ($p in @((Get-ShellOscPath), (Get-ShellPromptPath))) {
        if (Test-Path -LiteralPath $p) {
            Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-ShellLoaderBlock {
    # The block written into ~/.zshrc / ~/.bashrc. Marker comments match the
    # PowerShell loader's so uninstall can strip both with one pattern.
    #
    # Guarded on the runtime existing: if the user removes TerminalStyles
    # without running uninstall, the block does nothing instead of printing
    # "no such file" on every shell start.
    #
    # An `if` rather than `[ -r ... ] && . ...`. The && form is silent but it is
    # NOT a no-op: when the runtime is gone the compound command is false, and
    # since this block is the last thing in the rc file, the whole file exits 1.
    # `set -e; source ~/.bashrc` then aborts before doing any work,
    # `source ~/.bashrc && next-step` skips next-step, and every new terminal
    # opens with a failed-status indicator and no failing command to explain it.
    # Verified: healthy 0, orphaned 1, both shells. The `if` form exits 0 either
    # way.
    # SINGLE-quoted, not double. Double quotes protect spaces and apostrophes
    # but not $, ` or \ -- and a home directory containing a '$' is perfectly
    # legal. With `"..."` the shell expanded it, the path came out wrong, and
    # the runtime silently never loaded: no colours, no prompt, no error, on
    # every shell forever. Single quotes make every byte literal; an embedded
    # apostrophe is closed, escaped and reopened, which is the only character
    # single quotes cannot carry.
    #
    # Written LF-only whatever this file was checked out with. A here-string
    # takes its newlines from the source file, so a Windows checkout that
    # converted terminals.ps1 to CRLF (.gitattributes pins *.ps1 to LF now)
    # wrote a carriage return on every line of the block into ~/.zshrc, and zsh
    # and bash read a CR as part of the token: `fi^M` is not `fi`.
    $runtime = (Get-ShellRuntimePath).Replace("'", "'\''")
    return @"
# ===== TerminalStyles BEGIN =====
if [ -r '$runtime' ]; then . '$runtime'; fi
# ===== TerminalStyles END =====
"@ -replace "`r`n", "`n" -replace "`r", "`n"
}

function Get-ShellRcCandidate {
    # The rc files worth registering in, with the shell each belongs to.
    # ~/.bash_profile is included because macOS Terminal.app starts bash as a
    # LOGIN shell, which reads .bash_profile and never .bashrc.
    param(
        # Test seam: real callers omit it and the live $HOME is used.
        [string]$HomeDir = $HOME,
        # The zsh config directory, normally $env:ZDOTDIR. Its own seam,
        # because -HomeDir alone could not sandbox it -- see below.
        [string]$ZDotDir
    )

    # -HomeDir means a SANDBOX, and the ambient $env:ZDOTDIR is not part of it.
    #
    # This read used to be $env:ZDOTDIR directly, which made -HomeDir a seam
    # that leaked: three of the four candidates honoured it and the fourth
    # reached straight past it into the caller's real environment. The test
    # suite paid for that. tests/Uninstall-ReversesShellInit.Tests.ps1 calls
    # shell-init with -HomeDir pointed at a TestDrive, and on any machine with
    # ZDOTDIR set -- the standard XDG zsh layout, and every dotfile framework
    # that relocates zsh config, which is exactly the setup this candidate was
    # ADDED for -- running the suite appended a loader block to the developer's
    # own zsh config, pointing at a Pester temp path that is deleted when the
    # run ends. Nothing removed it; the run reported PASS=27 FAIL=0.
    #
    # So a caller that sandboxes the home and says nothing about the zsh config
    # dir gets no ZDOTDIR candidate at all. A caller that wants one names it.
    # Callers that sandbox neither -- `tstyles shell-init`, and uninstall's
    # bare call -- still get the live environment, so the feature is unchanged
    # for every real user.
    if (-not $PSBoundParameters.ContainsKey('ZDotDir')) {
        $ZDotDir = if ($PSBoundParameters.ContainsKey('HomeDir')) { $null } else { $env:ZDOTDIR }
    }

    # $ZDOTDIR first when it is set: zsh reads $ZDOTDIR/.zshrc and does NOT read
    # ~/.zshrc, so for anyone with a relocated config (the standard XDG layout,
    # and every dotfile framework that uses one) the block went into a file zsh
    # never opens. shell-init reported success and no shell ever loaded it.
    $zdot = @()
    if ($ZDotDir -and (Test-Path -LiteralPath $ZDotDir)) {
        $zdotRc = Join-Path $ZDotDir '.zshrc'
        if ($zdotRc -ne (Join-Path $HomeDir '.zshrc')) {
            $zdot = @([pscustomobject]@{ Shell = 'zsh'; Path = $zdotRc })
        }
    }
    $zdot
    @(
        [pscustomobject]@{ Shell = 'zsh';  Path = (Join-Path $HomeDir '.zshrc') }
        [pscustomobject]@{ Shell = 'bash'; Path = (Join-Path $HomeDir '.bashrc') }
        [pscustomobject]@{ Shell = 'bash'; Path = (Join-Path $HomeDir '.bash_profile') }
    )
}


function Get-LoginShell {
    <#
    .SYNOPSIS
    Which shell this user logs in to, as one of zsh, bash, sh or other -- the
    one reader of $env:SHELL.

    .DESCRIPTION
    shell-init read $env:SHELL twice, two ways. The writes took anything
    without 'zsh' anywhere in its PATH for bash, and the closing line took any
    leaf that was not bash or zsh for a POSIX sh. So pwsh, fish, tcsh and nu
    were both at once: a ~/.bash_profile was invented for them and their
    ~/.profile registered, and the run ended on "the loader needs your
    ~/.profile". /opt/zsh-tools/bin/bash was taken for zsh.

    By the PROGRAM's name, not a path substring: a trailing .exe, '-static'
    (Debian's zsh-static, bash-static) and a version suffix (zsh5, ksh93) are
    dropped, and the restricted rbash and rzsh count as their shells.

    'sh' is an allowlist of shells known to read ~/.profile as a login shell,
    because the closing line for that kind claims they do: sh, dash, ash and
    the ksh family. yash is not on it (it reads ~/.yash_profile).

    Unset or empty -- Windows, and some daemons -- is 'bash' with an empty
    Name, the answer both cases had before.
    #>
    param([string]$Shell = $env:SHELL)
    $parts = @(([string]$Shell).Trim() -split '[\\/]' | Where-Object { $_ })
    if ($parts.Count -eq 0) { return [pscustomobject]@{ Kind = 'bash'; Name = '' } }
    $name = $parts[$parts.Count - 1] -replace '\.exe$', ''
    $base = ($name -replace '-static$', '') -replace '-?[0-9][0-9.]*$', ''
    $kind = switch -Regex ($base) {
        '^r?zsh$'  { 'zsh'; break }
        '^r?bash$' { 'bash'; break }
        '^(sh|dash|ash|ksh|mksh|lksh|pdksh|oksh|loksh|posh)$' { 'sh'; break }
        default    { 'other' }
    }
    [pscustomobject]@{ Kind = $kind; Name = $name }
}

function Get-BashLoginFile {
    <#
    .SYNOPSIS
    The file a bash login shell reads in this home, or nothing.

    .DESCRIPTION
    bash reads the FIRST of ~/.bash_profile, ~/.bash_login and ~/.profile that
    exists, and stops. shell-init had two branches that created or chose a
    login file, and both reduced that order to "does ~/.profile exist". So a
    home whose login setup lived in ~/.bash_login got a new ~/.bash_profile,
    which login bash then read instead -- measured: an export in ~/.bash_login
    was set before the run and gone after it -- or, with a ~/.profile beside
    it, the loader went into the ~/.profile login bash never opens.
    #>
    param([string]$HomeDir = $HOME)
    foreach ($leaf in '.bash_profile', '.bash_login', '.profile') {
        $p = Join-Path $HomeDir $leaf
        if ([System.IO.File]::Exists($p)) { return $p }
    }
}

function Get-BashLoginSeed {
    <#
    .SYNOPSIS
    The lines shell-init puts in a ~/.bash_profile it creates, ahead of the
    loader block.

    .DESCRIPTION
    A bare ~/.bash_profile would leave the user's own ~/.bashrc unloaded in
    login shells, so the file sources it, which is the conventional shape. LF,
    because it is shell code like the block. shell-remove deletes a
    ~/.bash_profile that holds exactly these lines once the block is out (see
    Unregister-ShellLoader), so changing the text strands the files earlier
    releases made.
    #>
    "# Created by TerminalStyles: bash login shells read this file, never`n" +
    "# ~/.bashrc. Sourcing it here is the conventional way to get both.`n" +
    '[ -r "$HOME/.bashrc" ] && . "$HOME/.bashrc"' + "`n"
}

function Get-ShellRcRemovalCandidate {
    <#
    .SYNOPSIS
    Every rc file the loader could be IN -- a superset of the files it is
    written to.

    .DESCRIPTION
    Registration and removal are not the same list, and treating them as one
    left a block that nothing could ever take out.

    `Get-ShellRcCandidate` is the REGISTRATION list, and ~/.bash_login and
    ~/.profile are not on it: login bash reads each only when nothing ahead of
    it in its order exists, and ~/.profile is sh's. shell-init registers in one
    only when it IS the file the login shell reads (Get-BashLoginFile for bash;
    ~/.profile for a POSIX sh). Sweep both.

    Removal iterated the REGISTRATION list, so it never looked at ~/.profile.
    `tstyles shell-remove` reported "removed from ~/.bashrc" and "Open a new tab
    to get your original prompt back" while the block sat in ~/.profile, which
    is precisely the file the login shell reads. After `tstyles uninstall` it
    pointed at a deleted data root, on every login shell, with nothing left on
    the machine to remove it and no message that it was there.

    So: write to the narrow list, sweep the wide one. A file with no block
    returns 'none' from Unregister-ShellLoader and a file that does not exist is
    never created, so the extra entry costs nothing when it was never used.
    #>
    param(
        # Same seams as Get-ShellRcCandidate, forwarded exactly -- binding
        # -HomeDir there means a sandbox and suppresses the ambient $env:ZDOTDIR,
        # and that rule has to survive the hop through here.
        [string]$HomeDir = $HOME,
        [string]$ZDotDir
    )
    $splat = @{}
    if ($PSBoundParameters.ContainsKey('HomeDir')) { $splat.HomeDir = $HomeDir }
    if ($PSBoundParameters.ContainsKey('ZDotDir')) { $splat.ZDotDir = $ZDotDir }

    @(Get-ShellRcCandidate @splat) +
    @([pscustomobject]@{ Shell = 'bash'; Path = (Join-Path $HomeDir '.bash_login') }) +
    @([pscustomobject]@{ Shell = 'sh';   Path = (Join-Path $HomeDir '.profile') })
}

function Get-RcFileEncoding {
    <#
    .SYNOPSIS
    The encoding a file the user owns -- an rc file, a $PROFILE, a style's
    profile.ps1 -- is decoded and written back with, unless it opens with a
    UTF-16 or UTF-32 byte-order mark, and the one a file this module creates is
    written in.

    .DESCRIPTION
    ISO-8859-1 maps every byte 0-255 to one character and back, so decoding a
    file's RAW BYTES through it and writing the text back gives the same bytes
    whatever the file is, a UTF-8 byte-order mark included. Only from the raw
    bytes, which is what Read-RcFileText does: [System.IO.File]::ReadAllText(
    path, enc) looks for a byte-order mark first and decodes by it whatever enc
    says, so a profile saved as UTF-8 with a BOM, or as UTF-16, came back with
    every character above U+00FF as '?' or an ASCII look-alike, and no BOM. The
    markers this module looks for are pure ASCII either way. Text a caller
    adds would go out one byte per character too, so it goes through
    ConvertTo-RcFileText first, which turns it into the characters of its UTF-8
    bytes.

    It used to be UTF-8. Both halves read the WHOLE file and write the WHOLE
    file back, so a single byte that is not valid UTF-8 -- a latin-1 comment, a
    stray byte from an old editor -- was decoded to U+FFFD on the first
    shell-init and written back as the replacement character. The user's own
    content, silently and permanently corrupted, by a tool that was only asked
    to append three lines.
    #>
    return [System.Text.Encoding]::GetEncoding(28591)
}

function Read-RcFileText {
    <#
    .SYNOPSIS
    A file the user owns -- an rc file, a $PROFILE, a style's profile.ps1 -- as
    text, and the encoding that writes that text back to the same bytes.

    .DESCRIPTION
    The one decoder for a file the USER owns. Register-ShellLoader and
    Unregister-ShellLoader (shell-init, shell-remove, and uninstall's $PROFILE
    strip) and Invoke-TerminalStylesRegister read the whole file and write the
    whole file back, so they read through this and write with the Encoding it
    returns. The read-only checks that must agree with them about a file --
    Test-ShellLoaderPresent and Test-WezTermStyleWired -- read through it too.
    So does Save-TunedStyle, for a style's profile.ps1: an Overwrite of a style
    the user wrote reads that file and writes it back over itself.
    install.ps1 carries a twin, Read-ProfileFileText, for the reason it carries
    Get-ProfileFileEncoding; tests/Bootstrap-ModuleSync.Tests.ps1 compares the
    two token for token.

    From the raw bytes, never [System.IO.File]::ReadAllText(path, enc). That
    overload looks for a byte-order mark first and decodes by it whatever enc
    says, so a UTF-8-BOM or UTF-16 profile arrived as Unicode text and was
    written back out through ISO-8859-1, which has no byte for anything above
    U+00FF.

    The table, by the file's first bytes:
      * No byte-order mark, or a UTF-8 one: ISO-8859-1 over every byte. A UTF-8
        BOM becomes three characters at the start of Text, and since
        ISO-8859-1's preamble is empty, the write puts the same three bytes
        back. Byte-exact for any content: invalid UTF-8, a 5.1 profile in the
        ANSI code page.
      * A UTF-16 or UTF-32 byte-order mark: decoded in that encoding, the mark
        left out of Text. The Encoding returned carries the mark, so
        WriteAllText writes it first and the block lands in the file's own
        encoding. UTF-32LE is checked before UTF-16LE, as
        StreamReader.DetectEncoding checks it, because FF FE 00 00 starts with
        FF FE. These five marks are exactly the set ReadAllText sniffs.

    Limit: a code unit that is not valid in a UTF-16 or UTF-32 file's own
    encoding -- a lone surrogate, an odd trailing byte, usually from an ANSI
    append -- comes back, and is written back, as U+FFFD. That is what
    PowerShell itself reads there.

    A file that cannot be read THROWS, as an error of our own that names it, the
    rule Read-VSCodeSettingsText follows. Not a bare rethrow and not a local
    $ErrorActionPreference = 'Stop': in an advanced function either of those
    ends only the CALLER's statement, so a caller with no try above it went on
    with $null -- and a writer that goes on builds the whole file from nothing.
    The try covers the read alone, because 'Could not read' is the claim it
    makes; the decoders below replace rather than throw.

    .OUTPUTS
    [pscustomobject] Text     = the file's content
                     Encoding = what to write Text back with
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
    } catch {
        throw ("Could not read {0}: {1}" -f $Path, $_.Exception.GetBaseException().Message)
    }
    $n   = $bytes.Length
    $enc = Get-RcFileEncoding
    if ($n -ge 4 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE -and $bytes[2] -eq 0 -and $bytes[3] -eq 0) {
        $enc = [System.Text.UTF32Encoding]::new($false, $true)
    } elseif ($n -ge 4 -and $bytes[0] -eq 0 -and $bytes[1] -eq 0 -and $bytes[2] -eq 0xFE -and $bytes[3] -eq 0xFF) {
        $enc = [System.Text.UTF32Encoding]::new($true, $true)
    } elseif ($n -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        $enc = [System.Text.UnicodeEncoding]::new($false, $true)
    } elseif ($n -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
        $enc = [System.Text.UnicodeEncoding]::new($true, $true)
    }
    $skip = $enc.GetPreamble().Length
    [pscustomobject]@{ Text = $enc.GetString($bytes, $skip, $n - $skip); Encoding = $enc }
}

function ConvertTo-RcFileText {
    <#
    .SYNOPSIS
    Text TerminalStyles adds to a file the user owns, in the form that writes it
    out as UTF-8 through the Encoding Read-RcFileText returned.

    .DESCRIPTION
    A file read one byte per character (Get-RcFileEncoding) is written back the
    same way, so text added to it goes out one byte per character too: a path
    under /Users/jos<e-acute> landed as the single byte E9, not C3 A9, and
    anything above U+00FF as '?'. zsh, bash and pwsh read those files as UTF-8,
    so the loader then named a path that does not exist. Converted here, the
    added text is the characters its UTF-8 bytes decode to through ISO-8859-1,
    and the write puts those bytes down. A UTF-16 or UTF-32 file is read as
    text and takes the text as it is.

    Every writer that adds text to such a file calls this: Register-ShellLoader,
    Invoke-TerminalStylesRegister and Save-TunedStyle. install.ps1 carries a
    twin, ConvertTo-ProfileFileText, for Register-LoaderInProfile.
    #>
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory)][System.Text.Encoding]$Encoding
    )
    if ($Encoding.CodePage -ne (Get-RcFileEncoding).CodePage) { return $Text }
    return $Encoding.GetString([System.Text.UTF8Encoding]::new($false).GetBytes($Text))
}

function Test-PathIsSymlink {
    <#
    .SYNOPSIS
    Is this path a symlink (or other reparse point) rather than a real file?

    .DESCRIPTION
    The files this project writes on the user's behalf -- the `$PROFILE`, the rc
    files, Windows Terminal's `settings.json` -- are very often symlinks into a
    dotfiles repo: stow, chezmoi, nix home-manager all work that way.

    Every writer here except one is a plain `[System.IO.File]::WriteAllText`,
    which FOLLOWS such a link and updates the repo's copy in place. The
    exception was the temp-sibling-plus-`[System.IO.File]::Replace` shape:
    Replace operates on the link itself, so it swapped the link for a regular
    file. Nothing is lost on either side, which is what made it silent -- but
    the dotfiles repo stops governing the file, and the next `chezmoi apply` /
    `home-manager switch` / `stow -R` either conflicts on an unexpected regular
    file or overwrites it, taking our block with it. Replace also only needs
    write permission on the CONTAINING directory, so it succeeded on a link
    pointing into a read-only nix store -- a permission barrier the module half
    correctly refuses at. On macOS and Linux a regular file had the same
    exposure, since Replace is a bare rename(2) there; Initialize-ReplaceTemp
    closes it.

    `-Force` on Get-Item is load-bearing, and is the reason this is a function
    rather than an inline test: without it a dotfile on Unix comes back as
    nothing and every path most likely to be a link reads as "not a link".

    SYMLINKS only, which is why the test is `-eq 'SymbolicLink'` and not
    "LinkType says anything". PowerShell also reports `LinkType = 'HardLink'`
    for an ordinary file that simply has a second name, and a hard link is not
    a pointer to be preserved -- both names ARE the file. Taking every non-empty
    LinkType would have turned the atomic replace off for a plain file with two
    names, which is what `tests/Write-SettingsAtomic.Tests.ps1` builds to prove
    the replace is atomic at all.

    Anything that cannot be read answers `$false`: an atomic write to a file we
    cannot even stat is no worse than what happened before.
    #>
    param([Parameter(Mandatory)][string]$Path)
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return $false }
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if ($item.PSObject.Properties.Match('LinkType').Count -gt 0 -and
            $item.LinkType -eq 'SymbolicLink') { return $true }
        return (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq
                [System.IO.FileAttributes]::ReparsePoint)
    } catch { return $false }
}

function Initialize-ReplaceTemp {
    <#
    .SYNOPSIS
    Start the temp a temp-plus-Replace writer swaps in as a copy of the file it
    replaces, after asking the file itself whether it may be written.

    .DESCRIPTION
    Both atomic writers -- Write-SettingsAtomic here, Write-TextFileAtomic in
    install.ps1 -- write a temp sibling and swap it in with
    `[System.IO.File]::Replace`. On Windows that is ReplaceFile, which keeps the
    replaced file's ACL and refuses a read-only target. On macOS and Linux it is
    a bare rename(2), and that had two consequences:

    - The file left in place is the temp, created 0666 less the umask, with no
      ACL or extended attributes. A `$PROFILE` or settings.json made 0600 came
      back 0644.
    - rename(2) asks only the DIRECTORY for permission. A file made read-only
      (chmod 444, chezmoi's `readonly_`) was rewritten and left writable, where
      every in-place writer in this repo refuses it.

    So off Windows, before the temp exists, this opens the file for writing
    without truncating it: that refuses exactly what a plain write refuses (mode
    bits, an ACL deny, the immutable flag, a read-only mount) and lets root
    through as a plain write would. Opening for writing also takes .NET's
    advisory lock on Unix, so a file another .NET process holds unshared is
    refused too -- the answer the in-place writers give. Then it copies the file
    to the temp with `[System.IO.File]::Copy`, which carries the permission bits
    (and on macOS the ACL and extended attributes); the writer's WriteAllText
    then truncates and refills the temp, keeping all of that, and the swap
    changes only the content. Not Get/SetUnixFileMode: they need .NET 7 and carry
    no ACL. Not a write in place: the swap is what keeps a reader from ever
    seeing a half-written file.

    Still lost on Linux: extended attributes and POSIX ACLs (File.Copy carries
    only the mode there). Owner and group become the writer's, as before.

    Throws an IOException naming the file, with the OS error as its
    InnerException, so a caller that reports GetBaseException() does not repeat
    the prefix. A temp the copy left half-written is removed first.

    NOTE: install.ps1 carries a twin, compared token for token by
    tests/Bootstrap-ModuleSync.Tests.ps1 -- keep them in sync.
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$TempPath
    )
    if ((Get-TStylesPlatform) -eq 'Windows') { return }
    if (-not [System.IO.File]::Exists($Path)) { return }
    try {
        [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write,
                               [System.IO.FileShare]::ReadWrite).Dispose()
        [System.IO.File]::Copy($Path, $TempPath, $true)
    } catch {
        $reason = $_.Exception.GetBaseException()
        if ([System.IO.File]::Exists($TempPath)) {
            Remove-Item -LiteralPath $TempPath -Force -ErrorAction SilentlyContinue
        }
        throw [System.IO.IOException]::new(("Could not write {0}: {1}" -f $Path, $reason.Message), $reason)
    }
}

function Save-FirstTouchBackup {
    <#
    .SYNOPSIS
    Back up a user's own config file the FIRST time TerminalStyles edits it.

    .DESCRIPTION
    Every rc file and $PROFILE this project writes is a file the USER owns and
    that predates us. install.ps1 has backed one up since it was written --
    `<path>.bak-<timestamp>`, once, skipped when the loader block is already
    there, pinned by tests/Install-Hardening.Tests.ps1 -- and the module half
    never did. So `tstyles shell-init` and `tstyles register` rewrote a
    hand-maintained .zshrc or profile.ps1 with no copy kept anywhere, and
    `shell-remove` rewrote it again on the way out.

    FIRST TOUCH is the whole rule, and the reason is that a backup taken later
    is worth less: once our block is in the file, a fresh copy would capture a
    file that already carries it. The pristine version -- the one the user
    would actually want back -- exists only before we first write. That is also
    why the block being present means SKIP rather than "back up again".

    Returns the backup path when one was written, else $null. Never throws: a
    failed backup must not stop the operation, which is itself recoverable.

    NOTE the guard order. `$Content -match ''` is TRUE for every string, so a
    bare `-match $BlockPattern` with an empty pattern would report "already
    ours" and silently skip the backup on every call -- the exact opposite of
    the intent. The `$BlockPattern -and` is load-bearing.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Content,
        # Matches when the file already carries our block. Empty/absent means
        # "cannot tell", which errs toward taking the backup.
        [AllowEmptyString()][string]$BlockPattern
    )

    if ($BlockPattern -and $Content -match $BlockPattern) { return $null }
    if (-not (Test-Path -LiteralPath $Path)) { return $null }

    try {
        $bak = "$Path.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item -LiteralPath $Path -Destination $bak -Force -ErrorAction Stop
        return $bak
    } catch { return $null }
}

function Get-ShellLoaderSpanPattern {
    # The BEGIN..END span of the loader block, as a regex for use with the
    # Singleline option. The one copy: Register-ShellLoader refreshes with it and
    # Find-ShellLoaderBlockWithCR looks inside the same span.
    #
    # The span is TEMPERED -- it may not cross a second BEGIN -- and that is
    # the whole of what keeps this path from eating the user's own lines.
    # `BEGIN .*? END` under Singleline is lazy in the END, not in the BEGIN:
    # the match still starts at the FIRST BEGIN in the file and runs to the
    # first END anywhere after it. So an rc file carrying a stray or
    # duplicated BEGIN -- a hand edit, a merged dotfile, an interrupted
    # write, the inputs Unregister-ShellLoader's docstring already names --
    # had every line between that marker and the real block's END replaced
    # by this three-line block. With no way back: Register-ShellLoader's
    # first-touch rule skips a file that already carries a BEGIN, so the one path that can
    # destroy content the user wrote was the one path that never took a
    # copy. Refusing to cross a BEGIN makes the match fail at the stray
    # marker and start again at the real one, which is the block we own.
    $begin = '# ===== TerminalStyles BEGIN ====='
    $end   = '# ===== TerminalStyles END ====='
    return [regex]::Escape($begin) + '(?:(?!' + [regex]::Escape($begin) + ')[\s\S])*?' + [regex]::Escape($end)
}

function Register-ShellLoader {
    # Add (or refresh) the loader block in one rc file. Returns the action taken
    # so the caller can report it: 'added', 'updated', 'unchanged', 'skipped',
    # 'malformed', or 'failed' when the file could not be read or written.
    #
    # 'malformed' is the same state Unregister-ShellLoader names, on the same
    # bytes: a BEGIN marker with no matching END. It was missing here, and the
    # refresh branch below then matched nothing, wrote the file back
    # byte-for-byte and returned 'updated' -- so shell-init printed the file in
    # cyan as registered and told the user to `source` it, having written
    # nothing, and said the same on every run afterwards. In the shape this
    # state usually arrives in -- a block deleted by hand down to its first line
    # -- there is no loader in that file at all. The status vocabulary exists so
    # the two halves of the pair cannot disagree about what a file is: about
    # what its bytes say. A file neither half could read is the one they name
    # differently, and on purpose. 'failed' here claims only that no loader was
    # written, which a failed read makes true. Unregister-ShellLoader's 'failed'
    # claims the block is still in the file, which a failed read cannot know,
    # so that half answers 'unreadable'.
    #
    # 'failed' rather than an exception: shell-init registers into several rc
    # files in a loop, and one unwritable file (read-only, owned by root, on a
    # full disk) used to abort the whole command with a raw .NET
    # MethodInvocationException -- after some files had already been written and
    # before anything was reported, so the user saw a stack trace and had no
    # idea which of their rc files had been touched.
    #
    # The read is guarded as well as the write, as Unregister-ShellLoader's is.
    # It was not: with no try above it, a failed read left $content empty and
    # the append below went ahead, so an rc file the user could write but not
    # read was replaced by the bare block and reported 'added'; under the shell
    # shim's Stop it aborted the loop instead.
    #
    # Only touches a file that already exists, unless -Create is passed: silently
    # creating ~/.bashrc on a machine that only uses zsh would be a surprise.
    #
    # -Seed is what a file -Create makes holds ahead of the block, written in
    # the same one write: the ~/.bash_profile shell-init creates used to get its
    # seed from a second writer first, and this function then found an existing
    # file with no block and backed it up as "your original". An existing file
    # ignores -Seed.
    param(
        [Parameter(Mandatory)][string]$Path,
        [switch]$Create,
        [switch]$Force,
        [string]$Seed = ''
    )
    $begin = '# ===== TerminalStyles BEGIN ====='
    $end   = '# ===== TerminalStyles END ====='
    $block = Get-ShellLoaderBlock
    # The encoding of a file -Create makes. An existing file is written back in
    # the one its read chose (Read-RcFileText).
    $enc   = Get-RcFileEncoding

    $exists = Test-Path -LiteralPath $Path
    if (-not $exists -and -not $Create) { return 'skipped' }

    $content = $Seed
    if ($exists) {
        try { $read = Read-RcFileText -Path $Path } catch { return 'failed' }
        $content = $read.Text
        $enc     = $read.Encoding
    }
    # In the form the write turns into UTF-8, and compared in that form below,
    # so a block an earlier release wrote as Latin-1 is refreshed.
    $block = ConvertTo-RcFileText -Text $block -Encoding $enc

    if ($content -match [regex]::Escape($begin)) {
        # The span is TEMPERED; Get-ShellLoaderSpanPattern says why.
        $pattern = Get-ShellLoaderSpanPattern
        # A BEGIN with no END to close it. Everything below assumes the span
        # exists: the Replace would match nothing, write the identical bytes
        # back and report 'updated'. Checked before the -Force branch, because
        # -Force skips the comparison and went straight to that Replace.
        #
        # [regex]::IsMatch with the Singleline option rather than -notmatch:
        # PowerShell's operator has no Singleline, so `.` would not cross the
        # newlines between the markers and every ordinary multi-line block would
        # be called malformed.
        if (-not [regex]::IsMatch($content, $pattern, 'Singleline')) { return 'malformed' }
        if (-not $Force) {
            # Already registered. Compare the body so an upgraded data root or
            # runtime path is picked up without -Force. -ceq: a path that
            # changed only in case (a home folder renamed /home/Jo -> /home/jo)
            # is a different path on a case-sensitive volume.
            $existing = [regex]::Match($content, $pattern, 'Singleline').Value
            if ($existing.Trim() -ceq $block.Trim()) { return 'unchanged' }
        }
        # The block goes in as it is. This overload reads its third argument as
        # a .NET REPLACEMENT string, where `$` is special, and the block carries
        # the data-root path: a `$_` there put the whole rc file into the quoted
        # path, `$&`, `$0`, `${0}` and `$+` the old block, `` $` `` and `$'` the
        # text either side of it, and `$$` wrote a path one `$` short. Each said
        # 'updated', on the one path that takes no backup, and the five that copy
        # text compounded on every later run. `$$` is the grammar's own escape
        # for a literal `$`, so doubling every one leaves nothing to expand. The
        # append below joins strings and never had this problem;
        # ConvertTo-WezTermLuaString (lib/wezterm.ps1) met the same grammar from
        # the backslash side.
        $updated = [regex]::Replace($content, $pattern, $block.Trim().Replace('$', '$$'), 'Singleline')
        try { [System.IO.File]::WriteAllText($Path, $updated, $enc) } catch { return 'failed' }
        return 'updated'
    }

    # Append. A newline guard keeps the block from landing on the same line as
    # whatever the user's rc file ended with.
    # One newline before the block, and Unregister-ShellLoader substitutes
    # exactly one back. It used to append a blank line as well and give only one
    # back, so every init/remove cycle grew the file by a line -- shell-remove
    # was not the byte-exact reversal it is documented to be.
    $sep = if ($content -and -not $content.EndsWith("`n")) { "`n" } else { '' }
    # First touch: this is the one moment the user's pristine file still exists.
    # The refresh path above does not back up, and should not -- the block is
    # already there, so a copy would capture a file that carries it.
    $bak = Save-FirstTouchBackup -Path $Path -Content $content -BlockPattern ([regex]::Escape($begin))
    try {
        [System.IO.File]::WriteAllText($Path, $content + $sep + $block.Trim() + "`n", $enc)
    } catch { return 'failed' }
    if ($bak) { Write-Host "    backed up your original to: $bak" -ForegroundColor DarkGray }
    return 'added'
}

function Test-ShellLoaderPresent {
    <#
    .SYNOPSIS
    Is the loader block in this rc file? Reads; never writes.

    .DESCRIPTION
    Unregister-ShellLoader answers the same question, but only by stripping the
    block. The uninstall consent listing has to name the files it is about to
    change BEFORE the user has agreed to change anything, so it needs the
    question asked on its own.

    Read through Read-RcFileText, as Unregister-ShellLoader reads it, so the
    listing and the strip cannot disagree about a file. And an Ordinal Contains
    rather than -match: the marker is a fixed string, and -match would write to
    the automatic $Matches for a caller that never asked it to.

    A file it cannot read answers $false, on purpose. The uninstall listing
    names what will be stripped, and Unregister-ShellLoader strips nothing from
    such a file: it answers 'unreadable', and uninstall's sign-off names it.
    #>
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        $content = (Read-RcFileText -Path $Path).Text
    } catch { return $false }
    return $content.Contains('# ===== TerminalStyles BEGIN =====')
}

function Find-ShellLoaderBlockWithCR {
    <#
    .SYNOPSIS
    The rc files whose TerminalStyles block carries a carriage return. Reads;
    never writes.

    .DESCRIPTION
    A block written from a CRLF checkout of terminals.ps1 has a CR on every
    line, which zsh and bash read as part of the token, so the file dies where
    the loader is sourced. Writing the block LF-only stops new ones; this finds
    the ones already there. CRs elsewhere in the file are the user's own and do
    not count: only the BEGIN..END span Register-ShellLoader refreshes is looked
    at (Get-ShellLoaderSpanPattern).

    Read through Read-RcFileText, as Register-ShellLoader reads the file. A
    missing or unreadable file is skipped without a word: nothing can be said
    about what it holds, and the caller names what it found.
    #>
    param([Parameter(Mandatory)][string[]]$Path)
    $pattern = Get-ShellLoaderSpanPattern
    foreach ($p in $Path) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        try { $text = (Read-RcFileText -Path $p).Text } catch { continue }
        $m = [regex]::Match($text, $pattern, 'Singleline')
        if ($m.Success -and $m.Value.Contains("`r")) { $p }
    }
}

function Get-UninstallShellRcTarget {
    <#
    .SYNOPSIS
    The rc files an uninstall will actually strip the loader from.

    .DESCRIPTION
    The removal superset filtered down to the files that really carry a block,
    so the consent listing names what will change and nothing else. Pure: it
    reads the files and writes none of them.

    Seams forwarded by what the caller BOUND, the same rule Get-ShellRcCandidate
    documents -- binding -HomeDir means a sandbox and suppresses the ambient
    $env:ZDOTDIR, and that has to survive every hop.
    #>
    [CmdletBinding()]
    param([string]$HomeDir, [string]$ZDotDir)

    $splat = @{}
    if ($PSBoundParameters.ContainsKey('HomeDir')) { $splat.HomeDir = $HomeDir }
    if ($PSBoundParameters.ContainsKey('ZDotDir')) { $splat.ZDotDir = $ZDotDir }

    @(Get-ShellRcRemovalCandidate @splat | Where-Object { Test-ShellLoaderPresent -Path $_.Path })
}

function Remove-ShellLoaderBlockText {
    # The loader block taken out of rc-file text: the one copy of the pattern
    # Unregister-ShellLoader strips with and the uninstall consent screen
    # previews with. Tempered exactly as Register-ShellLoader's span is: `.*?`
    # anchored at the first BEGIN would swallow everything up to the first END,
    # so a stray BEGIN above a real block cost the user's own lines.
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $pattern = '\r?\n?' + (Get-ShellLoaderSpanPattern) + '\r?\n?'
    [regex]::Replace($Text, $pattern, "`n", 'Singleline')
}

function Test-ShellInitBashProfile {
    <#
    .SYNOPSIS
    Is this ~/.bash_profile one shell-init created, holding nothing else once
    the loader block is out?

    .DESCRIPTION
    Such a file goes when the loader does: left in place it shadows a
    ~/.bash_login the user keeps (bash reads the first of the two), and the
    next shell-init backed it up as "your original". Only the COMMENTED seed
    (Get-BashLoginSeed) counts: the bare `[ -r "$HOME/.bashrc" ] ...` line is
    one users write themselves. Never a symlink: a dotfile manager that adopted
    the file keeps it in its own store, and deleting the link would leave the
    block there to come back on the next re-link. -Text is the file's text
    with the block already out; omitted, the file is read.
    #>
    param([Parameter(Mandatory)][string]$Path, [string]$Text)
    if ((Split-Path -Leaf $Path) -cne '.bash_profile') { return $false }
    if (Test-PathIsSymlink -Path $Path) { return $false }
    if (-not $PSBoundParameters.ContainsKey('Text')) {
        try { $Text = Remove-ShellLoaderBlockText -Text (Read-RcFileText -Path $Path).Text } catch { return $false }
    }
    return ($Text.Replace("`r`n", "`n").TrimEnd("`n") -ceq (Get-BashLoginSeed).TrimEnd("`n"))
}

function Unregister-ShellLoader {
    <#
    .SYNOPSIS
    Strip the loader block from one rc file.

    .OUTPUTS
    'removed'    -- the block was there and is gone
    'none'       -- no block in this file (or the file does not exist)
    'malformed'  -- a BEGIN marker with no matching END; nothing was removed
    'failed'     -- the block is there and the file could not be written
    'unreadable' -- the file is there and could not be read; nothing was
                    written, and whether it holds a block is not known
    'deleted'    -- the block was there, and the file was a ~/.bash_profile
                    shell-init created that held nothing else, so it is gone
                    (Test-ShellInitBashProfile)

    A STATUS, not a boolean, because the failure modes are not the same
    thing and were being reported as one. Two of them lied to the user:

      * A BEGIN with no END (hand-edited rc, interrupted write) made the
        Replace match nothing. The unchanged text was written back and $true
        returned, so shell-remove said the loader was removed and a new tab
        would restore the prompt -- while every new shell still sourced the
        runtime.
      * An unwritable rc file (read-only dotfiles, a symlink into a nix or
        chezmoi store) returned the same $false as "there was no block here",
        and the caller turned that into "No shell loader was registered." --
        telling the user the opposite of the truth and sending them looking for
        a block the tool had just denied existed.

    Callers must compare explicitly. `if (Unregister-ShellLoader ...)` is true
    for EVERY status now, including 'none'.
    #>
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return 'none' }
    $begin = '# ===== TerminalStyles BEGIN ====='
    $end   = '# ===== TerminalStyles END ====='
    # The READ is guarded as well as the write. It was not, so an rc file this
    # user cannot read threw a raw MethodInvocationException straight out of
    # both callers -- past every remaining rc file, past the WezTerm cleanup and
    # past the $PROFILE strip, in the middle of an uninstall.
    #
    # 'unreadable', not 'failed'. 'failed' says the block is still in the file,
    # and a file nothing was read from says nothing about what it holds. As
    # 'failed', a mode-000 rc file that never carried a block -- or a dotfile
    # symlink whose target is gone, on a pwsh whose Test-Path counts one as
    # existing, as 7.7's does -- was printed "could not write ... The loader is
    # still there", and shell-remove closed on "NOT fully removed".
    #
    # Through Read-RcFileText, and written back below with the Encoding it
    # chose: the bytes, a byte-order mark included, are the user's.
    try {
        $read = Read-RcFileText -Path $Path
    } catch { return 'unreadable' }
    $content = $read.Text
    $enc     = $read.Encoding
    if ($content -notmatch [regex]::Escape($begin)) { return 'none' }

    # Tempered exactly as Register-ShellLoader's span is, and for the same
    # reason: `.*?` anchored at the first BEGIN swallows everything up to the
    # first END, so a stray BEGIN above a real block made shell-remove -- and
    # uninstall, which strips through this function -- delete the user's own
    # lines and report 'removed'. The 'malformed' guard below could not catch
    # it: `$stripped -eq $content` only fires when there is no END ANYWHERE, and
    # this input matched fine. Removal takes no backup either, by the same
    # first-touch rule, so the loss was silent and total.
    $stripped = Remove-ShellLoaderBlockText -Text $content
    if ($stripped -eq $content) { return 'malformed' }

    # A ~/.bash_profile shell-init created, holding nothing else, goes with
    # the block. Its own status, so the line the user reads says the file is
    # gone, not only the block.
    if (Test-ShellInitBashProfile -Path $Path -Text $stripped) {
        try {
            Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
            return 'deleted'
        } catch { }
    }

    # Same reasoning as Register-ShellLoader: one unwritable rc file must not
    # take down a shell-remove that has already stripped others.
    try { [System.IO.File]::WriteAllText($Path, $stripped, $enc) } catch { return 'failed' }
    return 'removed'
}

function Remove-ShellLoaderBlock {
    <#
    .SYNOPSIS
    Strip the loader from a list of rc files and report what happened to each.

    .DESCRIPTION
    ONE implementation of the reporting rule, because there are two callers --
    `tstyles shell-remove` and `tstyles uninstall` -- and they diverged.
    shell-remove switched on every one of Unregister-ShellLoader's statuses;
    uninstall kept `if ((Unregister-ShellLoader -Path $c.Path) -eq 'removed')`,
    which is an explicit comparison against exactly one of them and throws the
    rest away. So an unwritable rc file (the managed-dotfile case that
    function's docstring names) and a BEGIN with no END printed nothing at all,
    were counted as nothing, and the command signed off on "TerminalStyles
    uninstalled." with the block still in files its own consent screen had just
    listed by name -- after step 1 had removed the module, so `shell-remove`
    could no longer take them out either.

    .OUTPUTS
    [pscustomobject] Removed    = how many blocks went
                     Problems   = the paths still carrying one
                     Unreadable = the paths it could not read: nothing was
                                  removed from them, and whether they carry a
                                  block is not known

    The caller decides what to say about those, because the two
    commands close on different sentences. Neither gets to decide whether a
    failure is mentioned at all.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Path)

    $removed = 0
    $problems = @()
    $unreadable = @()
    foreach ($p in $Path) {
        switch (Unregister-ShellLoader -Path $p) {
            'removed' {
                Write-Host ("  removed the loader from {0}" -f $p) -ForegroundColor Green
                $removed++
            }
            'deleted' {
                Write-Host ("  removed the loader from {0}, and deleted the file:" -f $p) -ForegroundColor Green
                Write-Host "    it held only the lines shell-init created it with." -ForegroundColor DarkGray
                $removed++
            }
            'malformed' {
                Write-Host ("  ! {0} has a TerminalStyles BEGIN marker with no matching END." -f $p) -ForegroundColor Red
                Write-Host "    Nothing was removed. Delete the block by hand -- it still loads on every shell." -ForegroundColor Red
                $problems += $p
            }
            'failed' {
                Write-Host ("  ! could not write {0}" -f $p) -ForegroundColor Red
                Write-Host "    The loader is still there. Check the file's permissions (a read-only" -ForegroundColor Red
                Write-Host "    dotfile, or a symlink into a managed store) and remove the block by hand." -ForegroundColor Red
                $problems += $p
            }
            'unreadable' {
                Write-Host ("  ! could not read {0}" -f $p) -ForegroundColor Red
                Write-Host "    Nothing was removed from it. If it holds the loader block, delete that" -ForegroundColor Red
                Write-Host "    by hand once it can be read -- check its permissions, and where a symlink points." -ForegroundColor Red
                $unreadable += $p
            }
            # 'none' is the ordinary case for an rc file that never carried a
            # block, and says nothing on purpose.
        }
    }
    [pscustomobject]@{ Removed = $removed; Problems = @($problems); Unreadable = @($unreadable) }
}

function Invoke-TerminalStylesShellInit {
    # `tstyles shell-init` -- register the loader in the user's zsh/bash rc
    # files so a non-PowerShell shell picks up the applied style too.
    # `tstyles shell-remove` (-Remove) takes it back out.
    #
    # Idempotent: re-running refreshes a stale block rather than appending a
    # second one. -Force rewrites even a block that already matches.
    [CmdletBinding()]
    param(
        [switch]$Force,
        [switch]$Remove,
        # Test seam: real callers omit it and the live $HOME is used.
        [string]$HomeDir = $HOME,
        # The zsh config dir. Omitted by real callers, who get $env:ZDOTDIR.
        [string]$ZDotDir,
        # Test seam, the same shape as Get-PowerShellEngineCandidate's and
        # Get-TStylesDataRoot's: real callers omit it. It exists so the Windows
        # caveat below can be exercised from the macOS and Linux CI legs --
        # there is no Windows runner carrying an MSYS bash for it otherwise,
        # and this message is a claim about what the command delivers there.
        [string]$Platform = (Get-TStylesPlatform)
    )

    # Forwarded by what the caller actually BOUND, not by value. All three
    # cases -- bare, sandboxed, and explicitly named -- are then decided in one
    # place, Get-ShellRcCandidate, where each is directly testable. Resolving
    # here as well would duplicate the rule in a second frame, and only one of
    # the two could be covered by a test that does not write to the real $HOME.
    $splat = @{}
    if ($PSBoundParameters.ContainsKey('HomeDir')) { $splat.HomeDir = $HomeDir }
    if ($PSBoundParameters.ContainsKey('ZDotDir')) { $splat.ZDotDir = $ZDotDir }

    $candidates = Get-ShellRcCandidate @splat

    if ($Remove) {
        # The WIDE list: shell-init can register into ~/.bash_login or
        # ~/.profile, which are not registration candidates. Sweeping the narrow list left that block in
        # place while reporting the loader removed.
        $candidates = Get-ShellRcRemovalCandidate @splat

        # Each status reported for what it is, through the helper uninstall
        # sweeps with too. A failure and a malformed block both used to read as
        # "nothing was registered", so the user was told the loader was gone
        # while every new shell still sourced it.
        #
        # A file it could not read is neither: not a leftover, since nothing
        # says a block is in it, and not "nothing was registered", since nothing
        # says one is not.
        #
        # Projected with ForEach-Object rather than `$candidates.Path`: member
        # access on an empty collection yields one $null, and a list with one
        # empty path in it is not the same as an empty list. Unreadable is
        # filtered for the same reason: @($null) is one element, so a result
        # without that field would announce an unread file with no path.
        $swept = Remove-ShellLoaderBlock -Path @($candidates | ForEach-Object { $_.Path })
        $removed  = $swept.Removed
        $problems = $swept.Problems
        $unread   = @($swept.Unreadable | Where-Object { $_ })
        Clear-ShellStyleState
        if ($problems.Count -gt 0) {
            Write-Host ""
            Write-Host "  Shell loader NOT fully removed. See the file(s) above." -ForegroundColor Yellow
        } elseif ($removed -eq 0 -and $unread.Count -gt 0) {
            Write-Host ""
            Write-Host "  No shell loader was removed. See the file(s) above." -ForegroundColor Yellow
        } elseif ($removed -eq 0) {
            Write-Host "  No shell loader was registered." -ForegroundColor Gray
        } else {
            Write-Host ""
            Write-Host "  Open a new tab to get your original prompt back."
        }
        return
    }

    # WHAT THIS COMMAND CAN DELIVER HERE, said BEFORE it writes anything.
    #
    # On Windows it cannot deliver the thing it is for, and every message
    # around it said otherwise: `tstyles help shell-init` promised "a zsh or
    # bash tab comes up in the applied style", and the run itself printed two
    # green "added" lines and "source ~/.bashrc" -- for rc files it had just
    # INVENTED, since $env:SHELL is unset on Windows and the bash rescue below
    # then creates ~/.bashrc and ~/.bash_profile for a shell the user may not
    # have.
    #
    # The gap is not WSL. A WSL bash reads /home/<user>, which this command
    # never touches, and pwsh running inside WSL is an ordinary Linux install
    # where both halves already agree. It is an MSYS/Cygwin bash -- Git Bash --
    # sharing the Windows $HOME: shell/tstyles.sh has no MINGW/MSYS/CYGWIN arm,
    # so it resolves TSTYLES_DATA to $HOME/.local/share/TerminalStyles, while
    # the PowerShell side stages to %LOCALAPPDATA%\TerminalStyles. Measured:
    # under a `uname` stub returning MINGW64_NT-10.0, MSYS_NT-10.0 or
    # CYGWIN_NT-10.0 the runtime resolves the Linux path in all three. Nothing
    # it needs is at that path, so the tab keeps the user's own prompt and the
    # shell's `tstyles` command answers "not initialised. Run this once from
    # pwsh: tstyles shell-init" -- the command they just ran.
    #
    # The block is still written rather than refused: it is inert, removing it
    # is `tstyles shell-remove`, and the honest fix for the gap is to make the
    # two halves agree on a data root, not to decide for the user. What changed
    # is that the limit is stated first, where consent is given, instead of
    # implied to be absent.
    if ($Platform -eq 'Windows') {
        Write-Host ""
        Write-Host "  On Windows this does not produce a styled zsh/bash tab." -ForegroundColor Yellow
        Write-Host "  A Git Bash / MSYS shell shares this home, so the loader would be read --" -ForegroundColor Gray
        Write-Host "  but it looks for the applied style under `$HOME/.local/share/TerminalStyles," -ForegroundColor Gray
        Write-Host "  and an apply stages it to %LOCALAPPDATA%\TerminalStyles. The tab comes up" -ForegroundColor Gray
        Write-Host "  with your own prompt, and 'tstyles' in that shell reports 'not initialised'." -ForegroundColor Gray
        Write-Host "  The zsh/bash loader is a macOS/Linux feature; on Windows, PowerShell is" -ForegroundColor Gray
        Write-Host "  where tstyles styles your shell." -ForegroundColor Gray
        Write-Host "  Writing the block anyway (it is inert; 'tstyles shell-remove' takes it out)." -ForegroundColor DarkGray
    }

    # Two different failures, two different sentences. One boolean here named
    # the first cause for both, so a user whose data root would not take the
    # write was told their install was missing a file.
    $sync = Sync-ShellRuntime
    if ($sync -eq 'nosource') {
        Write-Error "Could not stage the shell runtime (shell/tstyles.sh missing from the module). Reinstall TerminalStyles."
        return
    } elseif ($sync -ne 'ok') {
        Write-Error ("Could not write the shell runtime into {0}: {1} Check that directory's permissions and free space." -f
                     $script:TStylesDataRoot, $script:TStylesShellStagingError)
        return
    }

    # `tstyles shell-remove` deletes current-style.osc and current-prompt.sh but
    # leaves the record of the applied style, so without this a new tab came up
    # unstyled while `tstyles current` still named one. Not on Windows: the
    # loader paints nothing there (said above), so staging would promise a tab.
    $restored = $null
    if ($Platform -ne 'Windows') { $restored = Restore-ShellStyleStateFromRecord }
    # The claim is made only where the closing output says a loader is
    # registered: an 'unchanged' block counts, a file nothing was written to
    # does not.
    $sayRestored = {
        if ($restored) {
            Write-Host ("  New zsh/bash tabs will show {0} again." -f $restored) -ForegroundColor Gray
        }
    }

    # Register in every rc file the user actually has. Registering only the
    # login shell's would miss the common case of someone who uses zsh
    # interactively but keeps a bash rc for scripts -- and costs nothing.
    # Shell is carried alongside Path because everything below has to know
    # which shell a touched file belongs to, and asking the path ('*zshrc')
    # would be a second implementation of what Get-ShellRcCandidate already
    # decided -- one that also has no answer for ~/.profile.
    $touched = @()
    foreach ($c in $candidates) {
        $action = Register-ShellLoader -Path $c.Path -Force:$Force
        if ($action -ne 'skipped') {
            $touched += [pscustomobject]@{ Path = $c.Path; Shell = $c.Shell; Action = $action }
        }
    }

    # WHICH SHELL THE USER ACTUALLY LOGS IN TO, decided once, by Get-LoginShell
    # (the one reader of $env:SHELL). Everything below -- create a login file,
    # register one, name a file to source -- follows it. It used to live inside
    # the "nothing existed" fallback, and on every other path all three
    # decisions assumed bash: a zsh user with a leftover ~/.bashrc got a
    # ~/.bash_profile invented for them, "source ~/.bashrc", and a new zsh tab
    # with nothing in it.
    $login      = Get-LoginShell
    $loginShell = $login.Kind
    $bashrc      = $candidates | Where-Object { $_.Path -like '*.bashrc' }       | Select-Object -First 1
    $bashProfile = $candidates | Where-Object { $_.Path -like '*.bash_profile' } | Select-Object -First 1
    $dotProfile  = Join-Path $HomeDir '.profile'

    # The zsh rescue. For zsh the ONLY file is likely to be absent, and then not
    # a line of the loop above reached the shell the user opens tabs in.
    #
    # The FIRST zsh candidate is the file zsh will actually read:
    # Get-ShellRcCandidate puts $ZDOTDIR/.zshrc ahead of ~/.zshrc, and zsh reads
    # ~/.zshrc only when ZDOTDIR is unset -- so "some .zshrc was written" is not
    # the test; "the one zsh opens was written" is.
    if ($loginShell -eq 'zsh') {
        $zshrc = $candidates | Where-Object { $_.Shell -eq 'zsh' } | Select-Object -First 1
        if ($zshrc -and -not (Test-Path -LiteralPath $zshrc.Path)) {
            $action = Register-ShellLoader -Path $zshrc.Path -Create -Force:$Force
            $touched += [pscustomobject]@{ Path = $zshrc.Path; Shell = 'zsh'; Action = $action }
            if ($action -ne 'failed') {
                Write-Host ""
                Write-Host ("  Created {0}, the file zsh reads on every new tab --" -f $zshrc.Path) -ForegroundColor DarkGray
                Write-Host "  you had no zsh rc file, and zsh is your login shell." -ForegroundColor DarkGray
            }
        }
    }

    # Nothing existed to register in: create the rc file for a zsh or bash
    # login shell rather than doing nothing. A POSIX sh, or a shell that is
    # neither, gets nothing created -- it reads none of these files.
    if (-not $touched -and $loginShell -in @('zsh', 'bash')) {
        $target = $candidates | Where-Object Shell -eq $loginShell | Select-Object -First 1
        $action = Register-ShellLoader -Path $target.Path -Create
        $touched += [pscustomobject]@{ Path = $target.Path; Shell = $target.Shell; Action = $action }
    }

    # THE LOGIN FILE. A login shell -- every Terminal.app window, ssh and tty
    # logins -- reads its own file, and for bash that is never ~/.bashrc. bash
    # reads the FIRST of ~/.bash_profile, ~/.bash_login and ~/.profile that
    # exists. Two branches here used to ask only whether ~/.profile existed, so
    # a ~/.bash_login was shadowed by a new ~/.bash_profile (measured: an
    # export in it was set before the run and gone after it, under green
    # 'added' lines) or passed over for a ~/.profile login bash never opens.
    #
    # ~/.bash_profile is a registration candidate, so the loop above already
    # did it when it is the one. A ~/.bash_login or ~/.profile is registered
    # here, only when it is the file this login shell reads. With none of them
    # and a ~/.bashrc, a ~/.bash_profile is created that sources it -- a bare
    # one would leave their ~/.bashrc unloaded in login shells -- with the seed
    # and the block in one write, so there is nothing of the user's to back up.
    if ($loginShell -eq 'bash') {
        $loginFile = Get-BashLoginFile -HomeDir $HomeDir
        if ($loginFile -and $bashProfile -and $loginFile -ne $bashProfile.Path) {
            $action = Register-ShellLoader -Path $loginFile -Force:$Force
            if ($action -ne 'skipped') {
                $touched += [pscustomobject]@{ Path = $loginFile; Shell = 'bash'; Action = $action }
            }
        } elseif (-not $loginFile -and $bashrc -and $bashProfile -and (Test-Path -LiteralPath $bashrc.Path)) {
            $action = Register-ShellLoader -Path $bashProfile.Path -Create -Seed (Get-BashLoginSeed) -Force:$Force
            $touched += [pscustomobject]@{ Path = $bashProfile.Path; Shell = 'bash'; Action = $action }
            if ($action -eq 'added') {
                Write-Host ""
                if ($Platform -eq 'MacOS') {
                    Write-Host ("  Created {0}, which is what bash reads for a login shell" -f $bashProfile.Path) -ForegroundColor DarkGray
                    Write-Host "  (Terminal.app opens one). It sources your ~/.bashrc." -ForegroundColor DarkGray
                } else {
                    Write-Host ("  Created {0}, which is what bash reads for a login shell." -f $bashProfile.Path) -ForegroundColor DarkGray
                    Write-Host "  It sources your ~/.bashrc." -ForegroundColor DarkGray
                }
            }
        }
    } elseif ($loginShell -eq 'sh' -and (Test-Path -LiteralPath $dotProfile)) {
        # dash, ash and the ksh family read ~/.profile as a login shell, and
        # the block is POSIX (`if [ -r '...' ]; then . '...'; fi`).
        $action = Register-ShellLoader -Path $dotProfile -Force:$Force
        if ($action -ne 'skipped') {
            $touched += [pscustomobject]@{ Path = $dotProfile; Shell = 'sh'; Action = $action }
        }
    }
    # 'other' (pwsh, fish, tcsh, nu): nothing beyond the files the loop found.

    Write-Host ""
    foreach ($t in $touched) {
        $color = switch ($t.Action) {
            'added'     { 'Green' }
            'updated'   { 'Cyan' }
            'failed'    { 'Red' }
            'malformed' { 'Red' }
            default     { 'Gray' }
        }
        Write-Host ("  {0,-9} {1}" -f $t.Action, $t.Path) -ForegroundColor $color
        if ($t.Action -eq 'failed') {
            # Read OR write: Register-ShellLoader says 'failed' for both, and
            # this line is the only explanation shell-init prints.
            Write-Host "            (could not read or write it -- check the file's permissions)" -ForegroundColor DarkGray
        }
        if ($t.Action -eq 'malformed') {
            Write-Host "            (a TerminalStyles BEGIN marker with no matching END -- nothing" -ForegroundColor DarkGray
            Write-Host "             was written. Delete that line by hand and run this again.)" -ForegroundColor DarkGray
        }
    }
    Write-Host ""
    # Name a file that was actually registered, and one the login shell reads.
    # This was hardcoded to ~/.zshrc, then the first file in candidate order,
    # which told a zsh user to source ~/.bashrc. The filter is on the statuses
    # that mean "there is no loader in this file": 'malformed' writes nothing
    # either, and naming it sent the user to source a file with no loader.
    #
    # One arm per kind of login shell:
    # - zsh and bash: a file of that shell if one was written, else the first.
    # - sh: ~/.profile only, with `.`, because dash has no `source` and never
    #   reads ~/.bashrc; with no ~/.profile written there is nothing to name.
    # - other: no claim about which files it reads. Name a zsh or bash file to
    #   source in one of those, and say which one it reaches.
    $written = @($touched | Where-Object { $_.Action -notin @('failed', 'malformed') })
    $shorten = { param([string]$p) if ($p.StartsWith($HomeDir)) { '~' + $p.Substring($HomeDir.Length) } else { $p } }

    if ($loginShell -eq 'other') {
        if ($written.Count -eq 0) {
            Write-Host ("  Nothing was written. Your login shell, {0}, is not zsh or bash, so no rc" -f $login.Name) -ForegroundColor DarkGray
            Write-Host "  file was created for it -- for a shell that is neither, the loader goes only" -ForegroundColor DarkGray
            Write-Host "  into zsh and bash rc files you already have." -ForegroundColor DarkGray
        } else {
            # Built from what was written, so it promises no shell it did not reach.
            $zshW   = @($written | Where-Object { $_.Shell -eq 'zsh' })
            $rcW    = @($written | Where-Object { (Split-Path -Leaf $_.Path) -ceq '.bashrc' })
            $loginW = @($written | Where-Object { (Split-Path -Leaf $_.Path) -cin @('.bash_profile', '.bash_login') })
            $reach = @()
            if ($zshW.Count)   { $reach += 'zsh' }
            if ($rcW.Count)    { $reach += 'bash' }
            if ($loginW.Count) { $reach += 'login bash (bash -l)' }
            $hint = (@($zshW) + @($rcW) + @($loginW) + @($written) | Select-Object -First 1).Path
            Write-Host ("  Your login shell is {0}, which is not zsh or bash. The loader takes effect" -f $login.Name) -ForegroundColor DarkGray
            Write-Host ("  in a {0} you start; in one already open, run:  source {1}" -f ($reach -join ' or '), (& $shorten $hint)) -ForegroundColor DarkGray
            & $sayRestored
        }
        if ($login.Name -like 'pwsh*') {
            Write-Host "  pwsh itself is styled through your `$PROFILE: run  tstyles register" -ForegroundColor DarkGray
        }
        if ($Platform -eq 'Windows' -and $written.Count) {
            Write-Host "  The tab will look the same either way -- see the note above." -ForegroundColor DarkGray
        }
        Write-Host ""
        return
    }

    $hintPath = if ($loginShell -eq 'sh') {
        (@($written | Where-Object { $_.Path -eq $dotProfile }) | Select-Object -First 1).Path
    } else {
        (@($written | Where-Object { $_.Shell -eq $loginShell }) + $written | Select-Object -First 1).Path
    }
    # On Windows the sign-off also says what sourcing that file will not do.
    # The closing line is the last thing read and it is where "it worked" gets
    # inferred from, so printing the same one on the platform where the loader
    # finds nothing to paint is the shape this project ships most often: a
    # success line on a path that silently no-opped.
    if ($hintPath) {
        # `.` is POSIX and works in bash and zsh too, but those two keep
        # `source` so the line the overwhelming majority of users read is
        # byte-identical to what it has always been.
        $sourceVerb = if ($loginShell -eq 'sh') { '.' } else { 'source' }
        Write-Host ("  Open a new tab, or run:  {0} {1}" -f $sourceVerb, (& $shorten $hintPath)) -ForegroundColor DarkGray
        & $sayRestored
        if ($Platform -eq 'Windows') {
            Write-Host "  The tab will look the same either way -- see the note above." -ForegroundColor DarkGray
        }
    } elseif ($loginShell -eq 'sh') {
        # The honest form of "open a new tab": for this shell a new tab picks up
        # nothing, because nothing it reads was written.
        Write-Host ("  Nothing was written to a file {0} reads -- the loader needs your ~/.profile." -f $login.Name) -ForegroundColor DarkGray
    } else {
        Write-Host "  Open a new tab to pick it up." -ForegroundColor DarkGray
    }
    Write-Host ""
}

# === Terminal.app profiles (colors + background image) =====================
#
# OSC escape sequences cover colors, but there is no escape sequence for a
# background image -- an image can only reach Terminal.app through a profile.
# So a style that ships one is applied by writing a .terminal profile and
# opening it, which gives a new window carrying the whole style.
#
# The profile format is unforgiving: colors are NSKeyedArchiver archives of
# NSColor, and the image is an archive of an NSMutableData holding a
# security-scoped bookmark. Get any of that wrong and Terminal rejects the file
# wholesale as "corrupt", naming no key. shell/appleterminal.js builds those
# blobs; this half assembles them into a plist.

# scheme.json field -> Terminal.app profile key. Terminal names the magenta slot
# "Magenta" where a Windows Terminal scheme calls it "purple".
$script:TStylesAppleColorMap = [ordered]@{
    background          = 'BackgroundColor'
    foreground          = 'TextColor'
    cursorColor         = 'CursorColor'
    selectionBackground = 'SelectionColor'
    black               = 'ANSIBlackColor'
    red                 = 'ANSIRedColor'
    green               = 'ANSIGreenColor'
    yellow              = 'ANSIYellowColor'
    blue                = 'ANSIBlueColor'
    purple              = 'ANSIMagentaColor'
    cyan                = 'ANSICyanColor'
    white               = 'ANSIWhiteColor'
    brightBlack         = 'ANSIBrightBlackColor'
    brightRed           = 'ANSIBrightRedColor'
    brightGreen         = 'ANSIBrightGreenColor'
    brightYellow        = 'ANSIBrightYellowColor'
    brightBlue          = 'ANSIBrightBlueColor'
    brightPurple        = 'ANSIBrightMagentaColor'
    brightCyan          = 'ANSIBrightCyanColor'
    brightWhite         = 'ANSIBrightWhiteColor'
}

function Get-AppleTerminalColorSpec {
    <#
    .SYNOPSIS
    A scheme's colours as Terminal.app profile keys, in the form the JXA helper
    reads: canonical `#rrggbb`.

    .DESCRIPTION
    Pure, and separate from the osascript call, because the question it answers
    -- which of a style's colour slots reach Terminal.app -- is the question
    Get-SchemeOscPacket answers for the live window, and the two used to give
    different answers.

    This half handed the raw scheme value straight to appleterminal.js, which
    tests `^[0-9a-fA-F]{6}$` and skips anything else without a word. So a slot
    written `#013`, `#0011339f`, ` #ff0000` or `##aa0000` -- every one of which
    ConvertTo-NormalHex admits, and every one of which the OSC path therefore
    paints -- was dropped from the `.terminal` profile, and Terminal.app filled
    it from its own profile defaults instead. Measured on a six-slot scheme of
    those forms: six OSC sequences emitted, `Get-SchemeUnreadableSlots` reporting
    nothing skipped, and two keys in the profile.

    Asking ConvertTo-NormalHex makes it one rule with one implementation, and
    leaves the regex in the JS as a last-resort guard over input that has already
    been normalised rather than as a second, stricter notion of "a colour".
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Scheme)

    $colors = [ordered]@{}
    foreach ($field in $script:TStylesAppleColorMap.Keys) {
        # No outer `if ($hex)` guard: ConvertTo-NormalHex takes $null and an
        # empty string and answers $null, which is the same "not a colour" this
        # loop already skips.
        $norm = ConvertTo-NormalHex -Hex $Scheme.$field
        if ($norm) { $colors[$script:TStylesAppleColorMap[$field]] = $norm }
    }
    return $colors
}

function Get-AppleTerminalProfileData {
    # Run the JXA helper over a scheme (+ optional image) and return a hashtable
    # of Terminal profile key -> base64 archive. Returns $null when the helper
    # is missing or fails; callers fall back to the OSC-only path.
    param(
        [Parameter(Mandatory)]$Scheme,
        [string]$BackgroundImage
    )
    $helper = Join-Path (Join-Path $script:TStylesModuleRoot 'shell') 'appleterminal.js'
    if (-not (Test-Path -LiteralPath $helper)) { return $null }

    $colors = Get-AppleTerminalColorSpec -Scheme $Scheme

    $tmpRoot  = [System.IO.Path]::GetTempPath()
    $runId    = [guid]::NewGuid().Guid.Substring(0, 8)
    $specPath = Join-Path $tmpRoot "tstyles-spec-$runId.json"
    $outPath  = Join-Path $tmpRoot "tstyles-out-$runId.json"
    $enc      = [System.Text.UTF8Encoding]::new($false)

    try {
        $spec = [pscustomobject]@{
            colors = $colors
            image  = if ($BackgroundImage) { $BackgroundImage } else { '' }
        }
        [System.IO.File]::WriteAllText($specPath, ($spec | ConvertTo-Json -Depth 5), $enc)

        & osascript -l JavaScript $helper $specPath $outPath *> $null
        if (-not (Test-Path -LiteralPath $outPath)) { return $null }

        $json = [System.IO.File]::ReadAllText($outPath, $enc)
        if (-not $json.Trim()) { return $null }

        $result = @{}
        foreach ($p in ($json | ConvertFrom-Json).PSObject.Properties) {
            $result[$p.Name] = [string]$p.Value
        }
        if ($result.Count -eq 0) { return $null }

        # A partial answer is no longer allowed to pass as a whole one. Every
        # value above was normalised to `#rrggbb`, so the helper's own hex guard
        # can no longer reject one -- if a key still went missing, the archiver
        # failed on it and the profile will show Terminal.app's default for that
        # slot with nothing on screen saying so. Not fatal: the rest of the
        # profile, the background image included, is still worth writing, and
        # returning $null here would take the whole feature down over one slot.
        $missing = @($colors.Keys | Where-Object { -not $result.ContainsKey($_) })
        if ($missing.Count -gt 0) {
            Write-Warning ("Terminal.app profile: {0} color(s) could not be archived and keep Terminal's own default -- {1}." -f
                           $missing.Count, ($missing -join ', '))
        }
        return $result
    } catch {
        return $null
    } finally {
        foreach ($f in @($specPath, $outPath)) {
            if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
        }
    }
}

function ConvertTo-AppleTerminalBackground {
    # Terminal.app renders a still image but NOT an animated GIF: a profile
    # pointing at one gets a blank background, with no error anywhere. Every
    # bundled background in this project is a GIF, so without this the feature
    # appears to do nothing at all -- which is exactly how it was first reported.
    #
    # Converts a GIF to a static PNG (sips takes the first frame) and caches the
    # result beside the original. Anything already static is returned unchanged.
    # On failure the original path is returned: a background that silently does
    # not render is no worse than the state before, and is not worth failing an
    # apply over.
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { return $Path }
    if ([System.IO.Path]::GetExtension($Path).ToLowerInvariant() -ne '.gif') { return $Path }

    $still = [System.IO.Path]::ChangeExtension($Path, '.still.png')
    # Reuse a previous conversion unless the source has since changed.
    if (Test-Path -LiteralPath $still) {
        try {
            if ((Get-Item -LiteralPath $still).LastWriteTimeUtc -ge (Get-Item -LiteralPath $Path).LastWriteTimeUtc) {
                return $still
            }
        } catch { }
    }

    if (-not (Get-Command sips -ErrorAction SilentlyContinue)) { return $Path }
    try {
        & sips -s format png $Path --out $still *> $null
        if ((Test-Path -LiteralPath $still) -and (Get-Item -LiteralPath $still).Length -gt 0) {
            return $still
        }
    } catch { }
    return $Path
}

function New-AppleTerminalProfile {
    # Write a .terminal profile for $StyleName and return its path.
    #
    # Emitted as an XML plist rather than binary: the values that must be binary
    # are already base64 <data>, and XML keeps the file inspectable when
    # something goes wrong -- which, given how silently Terminal rejects a bad
    # profile, matters more here than the few hundred bytes it costs.
    param(
        [Parameter(Mandatory)][string]$StyleName,
        [Parameter(Mandatory)]$Scheme,
        [string]$BackgroundImage,
        [string]$ProfileName,
        [string]$OutPath
    )
    if (-not $ProfileName) { $ProfileName = "TerminalStyles $StyleName" }
    if (-not $OutPath) {
        $dir = Join-Path $script:TStylesDataRoot 'profiles'
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        $OutPath = Join-Path $dir "$StyleName.terminal"
    }

    # Animated GIFs do not render in Terminal.app; hand the profile a still.
    if ($BackgroundImage) {
        $BackgroundImage = ConvertTo-AppleTerminalBackground -Path $BackgroundImage
    }

    $data = Get-AppleTerminalProfileData -Scheme $Scheme -BackgroundImage $BackgroundImage
    if (-not $data) { return $null }

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine('<?xml version="1.0" encoding="UTF-8"?>')
    [void]$sb.AppendLine('<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">')
    [void]$sb.AppendLine('<plist version="1.0">')
    [void]$sb.AppendLine('<dict>')
    # type + ProfileCurrentVersion are what mark this as an importable window
    # setting; without them Terminal opens the file as a document instead.
    [void]$sb.AppendLine('	<key>name</key>')
    [void]$sb.AppendLine("	<string>$([System.Security.SecurityElement]::Escape($ProfileName))</string>")
    [void]$sb.AppendLine('	<key>type</key>')
    [void]$sb.AppendLine('	<string>Window Settings</string>')
    [void]$sb.AppendLine('	<key>ProfileCurrentVersion</key>')
    [void]$sb.AppendLine('	<real>2.0699999999999998</real>')
    foreach ($key in ($data.Keys | Sort-Object)) {
        [void]$sb.AppendLine("	<key>$key</key>")
        [void]$sb.AppendLine("	<data>$($data[$key])</data>")
    }
    [void]$sb.AppendLine('</dict>')
    [void]$sb.AppendLine('</plist>')

    [System.IO.File]::WriteAllText($OutPath, $sb.ToString(), [System.Text.UTF8Encoding]::new($false))
    return $OutPath
}
