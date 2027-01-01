# help.ps1 -- `tstyles help`, and the data behind it.
#
# Dot-sourced by tstyles.ps1, so everything here shares its $script: scope.
#
# Get-TerminalStyleHelpData is deliberately separate from the rendering: it is
# the one place that knows every subcommand, so a test can assert the dispatcher
# and the help agree rather than letting them drift.

function Get-TerminalStyleHelpData {
    # Single source of truth for `tstyles help`. Ordered command descriptors.
    # Name is the dispatch token AND the `help <Name>` topic key -- except for
    # the one entry carrying Dispatches = $false, `apply`, which documents
    # `tstyles <style>`: a mode rather than a word the dispatcher matches. The
    # picker is the other mode, described in the overview preamble
    # (Show-TerminalStyleHelp). A drift-guard test asserts every dispatched
    # subcommand has an entry and every dispatching entry names a subcommand.
    #
    # -Platform is a test seam; real callers omit it. Two topics describe what
    # the tool does to PowerShell engines and to shell rc files, and both
    # answers differ by platform -- the register topic named Windows
    # PowerShell 5.1 on macOS and Linux for four releases because the sentence
    # was a literal rather than a reading of the engine table the command
    # itself probes with.
    param([string]$Platform = (Get-TStylesPlatform))

    # Projected with ForEach-Object: member access on an empty array yields one
    # $null, so `.Label` on a candidate list that came back empty would be a
    # one-element list holding nothing, and the sentence would name it.
    $engineLabels = @(Get-PowerShellEngineCandidate -Platform $Platform |
                      ForEach-Object { $_.Label })

    @(
        [pscustomobject]@{
            # NOT a dispatch token, and the one entry that is not. `tstyles
            # <style>` is a MODE: the dispatcher falls through every subcommand
            # arm and matches the argument against the style list, so there is
            # no 'apply' word to type -- `tstyles help apply` is where the mode
            # is documented. Dispatches = $false is what tells the drift guard
            # in tests/Get-TerminalStyleHelpData.Tests.ps1 that this topic has
            # no matching subcommand on purpose; it is a named exception there,
            # not a blanket skip. It is deliberately NOT added to
            # $script:TStylesSubcommands: that list is also what
            # Test-StyleNameValid rejects style names against, and a style
            # called 'apply' would then be forbidden for a command that does
            # not dispatch.
            Name = 'apply'; Dispatches = $false
            Usage = '<style> [-KeepPrompt] [-NewWindow] [-City <name>]'
            Summary = 'Apply a style by name (umbrella, eva, ...)'
            Detail = @("The command this tool is for, and the only one that is not a",
                       "subcommand: 'tstyles eva' applies the style called eva to the",
                       "terminal you are sitting in, and records it so new tabs come up in",
                       "it too.",
                       "",
                       "  -KeepPrompt              Apply the colors, font, opacity and",
                       "                           background, but leave your own prompt and",
                       "                           banner alone -- for Oh My Posh, Starship,",
                       "                           or any prompt you would rather keep.",
                       "  -NewWindow               Terminal.app only: open a NEW window",
                       "                           carrying the style's background image. No",
                       "                           escape sequence can put an image on the",
                       "                           window you are already in. If the style",
                       "                           ships no image, or it could not be",
                       "                           downloaded, it says which -- it never just",
                       "                           opens nothing. The window's profile is",
                       "                           imported once and reused, and replaced once",
                       "                           the style changes -- unless Terminal.app",
                       "                           uses it as the default or startup profile,",
                       "                           or does not say; then it is left as it is",
                       "                           and the command says so.",
                       "  -Target <name>           Windows Terminal profile to apply to,",
                       "                           instead of the tab's own. 'defaults' is a",
                       "                           name in its own right -- it is what the",
                       "                           not-found message offers first -- and it",
                       "                           means Windows Terminal's profiles.defaults:",
                       "                           every profile that does not set a field",
                       "                           itself inherits it, so a style applied",
                       "                           there styles all of them. A later style",
                       "                           that writes no image (it has none, it",
                       "                           could not be fetched, or its theme.json",
                       "                           takes none), applied to defaults, clears",
                       "                           the image tstyles put there. Applied",
                       "                           to a profile showing an image tstyles",
                       "                           installed, it clears the image tstyles",
                       "                           put on defaults too: every profile",
                       "                           inheriting it loses it, and the apply",
                       "                           says so.",
                       "                           The profile can also come second, here and",
                       "                           for random and reset: tstyles eva 'Ubuntu'.",
                       "  -BackgroundImage <path>  Use this image instead of the style's,",
                       "                           where the style's theme.json takes an",
                       "                           image. An empty string ('') removes the",
                       "                           profile's own image, and one tstyles put",
                       "                           on profiles.defaults; an image you set",
                       "                           on profiles.defaults still shows. With",
                       "                           -Target defaults it removes the image",
                       "                           there, whoever set it. Both are Windows",
                       "                           Terminal only -- it is the only host",
                       "                           whose background this tool writes as a",
                       "                           setting.",
                       "  -City <name>             For a style that follows the weather (one",
                       "                           with a rain, snow, storm or fog scene):",
                       "                           the city to read the weather for. The name",
                       "                           is looked up at Open-Meteo.com and the",
                       "                           place found is named and kept; after that",
                       "                           only its coordinates, rounded to a tenth",
                       "                           of a degree, are sent, and only by",
                       "                           'tstyles <style>': weather that was read",
                       "                           is reused for 60 minutes. Such a style",
                       "                           asks for the city the first time it is",
                       "                           applied. -City '' forgets the city and",
                       "                           stops the lookup; the style then goes by",
                       "                           the clock.",
                       "",
                       "In WezTerm off Windows, once your wezterm.lua has the require line",
                       "the first apply prints, a style goes to the tab you run it in, and",
                       "to new tabs; other open tabs keep theirs. WezTerm draws one",
                       "background per window, so a window shows its active tab's style and",
                       "changes with the tab you switch to. A new tab takes the last style",
                       "applied anywhere, a split takes its tab's, and a restart forgets",
                       "each tab's own style. Font, size and padding are not set by a",
                       "style there: they come from your own wezterm.lua, and tstyles",
                       "font <name> prints the line that sets the font. For the keys a",
                       "style does set (colours, background, opacity, blur, cursor, tab",
                       "colour), a styled tab wins over your own lines, a colors table",
                       "included. Inside tmux, WezTerm only hears the tab's style with",
                       '`set -g allow-passthrough on` (not tested on a real tmux).',
                       "WezTerm on Windows still restyles every tab.",
                       "",
                       "Whatever the current terminal cannot show is named as the style is",
                       "applied, rather than dropped in silence.")
            Keys = @()
            Examples = @('tstyles eva', 'tstyles eva -KeepPrompt', "tstyles eva -BackgroundImage ''",
                         'tstyles eva -Target defaults')
        }
        [pscustomobject]@{
            Name = 'list'; Usage = 'list'; Summary = "List all styles; '*' marks the active one"
            Detail = @("Prints every available style (bundled + your own), one per line,",
                       "with the active style marked by an asterisk.")
            Keys = @(); Examples = @('tstyles list')
        }
        [pscustomobject]@{
            Name = 'current'; Usage = 'current'; Summary = 'Print the active style name'
            Detail = @("Prints just the name of the currently applied style. When none is",
                       "detected it prints nothing if its output is captured or piped, so",
                       '[ -n "$(tstyles current)" ] asks whether a style is on, and a',
                       "short note saying so at a console. In a WezTerm that styles one tab",
                       "at a time (see apply), it names the style last applied in this",
                       "pane, as list, tune and random do. A pane where none was (a split,",
                       "or a tab opened before the last apply) gets the last style applied",
                       "anywhere, which may not be the one that tab shows.")
            Keys = @(); Examples = @('tstyles current')
        }
        [pscustomobject]@{
            Name = 'share'; Usage = 'share [name] [-OutputPath file.svg]'; Summary = 'Save a palette image locally'
            Detail = @('Exports the named style or the active one to terminalstyles.svg',
                       'in the current directory. Use -OutputPath to choose a new file.',
                       'Includes the style name, colors and a sample prompt. No screenshot',
                       'or upload. Prints the saved path and never replaces an existing file.')
            Keys = @(); Examples = @('tstyles share', 'tstyles share eva -OutputPath eva.svg')
        }
        [pscustomobject]@{
            Name = 'show'; Usage = 'show <name>'; Summary = 'Preview a style without applying it'
            Detail = @("Repaints the palette so you can see a style, waits for a keypress,",
                       "then puts the terminal back. It writes nothing -- no settings file,",
                       "no profile, no current-style record -- which is the whole point: it",
                       "is the way to look at a style without committing to it.",
                       "",
                       "The cost of writing nothing is that a background, font and cursor",
                       "shape are not part of what you see. On Windows Terminal those are",
                       "most of a style, and the command says so on screen.")
            Keys = @(); Examples = @('tstyles show lain', 'tstyles show koholint')
        },
[pscustomobject]@{
            Name = 'random'; Usage = 'random'; Summary = 'Apply a random style'
            Detail = @("Picks a random style and applies it immediately.")
            Keys = @(); Examples = @('tstyles random')
        }
        [pscustomobject]@{
            Name = 'reset'; Usage = 'reset [-Target <name>]'; Summary = 'Take a style off a profile'
            Detail = @("Takes a style off the target profile. On Windows Terminal it removes",
                       "the colour scheme, tab title, tab colour, cursor, acrylic, opacity,",
                       "retro effect, font and padding keys whatever their value, a face set",
                       "with 'tstyles font' included, and the background only when tstyles",
                       "installed that image, no image shows, or a 'tstyles create' preview",
                       "left it there. An empty backgroundImage on the profile stays, though",
                       "it shows no image, because it is not an image tstyles installed. It",
                       "does not bring back what a style replaced: the first copy,",
                       "settings.json.bak-<timestamp>, may still have it.",
                       "",
                       "On Windows Terminal every PowerShell tab shares one prompt. Your own",
                       "comes back once no profile that runs PowerShell, and not",
                       "profiles.defaults, is still styled -- or, if the prompt is the one of",
                       "the style you reset, once none of them wears that style. The reset",
                       "says when the style's prompt stays. In any other terminal it is",
                       "removed whatever Windows Terminal still wears.",
                       "",
                       "-Target takes 'defaults' as well as a profile name: that is Windows",
                       "Terminal's profiles.defaults, which every profile inherits from, so",
                       "resetting it reaches the ones that never set those fields themselves.",
                       "",
                       "On Windows Terminal that means editing settings.json, and a",
                       "settings.json.bak is written first. In a VS Code terminal, a",
                       "style that was saved to the editor's own settings.json is taken",
                       "back out of it, from the record kept when it was written: your",
                       "earlier values come back, and any you changed since are left",
                       "alone and named. Elsewhere there is no settings.json to strip:",
                       "the reset is an escape sequence handing color control back to",
                       "the terminal's own profile, so there is nothing to back up and",
                       "no .bak is written. In WezTerm with the require line in your",
                       "wezterm.lua, it resets this tab to your own look and makes new tabs",
                       "open unstyled; other open tabs keep their styles. Without that line",
                       "the module this tool generated (terminalstyles.lua) is rewritten to",
                       "one that applies nothing, and other open tabs lose what it set,",
                       "though one you applied a style in can keep its colors until it is",
                       "closed or reset there. A reset in another terminal leaves the file",
                       "alone.",
                       "",
                       "A profile also inherits from profiles.defaults. A background image",
                       "this tool put THERE is cleared along with the profile only when the",
                       "profile is left with no image of its own -- which removes it from",
                       "every profile inheriting it, so the command says so.",
                       "An inherited colorScheme is left alone for the same reason it would",
                       "be removed: it belongs to every profile, not the one you named. Reset",
                       "names it and points at 'tstyles reset -Target defaults'. A profile",
                       "that sets no colorScheme and takes its style from profiles.defaults",
                       "is left alone for the same reason, and the command says so.")
            Keys = @(); Examples = @('tstyles reset', "tstyles reset 'Ubuntu'", "tstyles reset -Target 'Ubuntu'")
        }
        [pscustomobject]@{
            Name = 'tune'; Usage = 'tune [name]'; Summary = 'Live-tune a style; save as your own'
            Detail = @("Opens an arrow-key editor for the active style (or [name]). Adjusts",
                       "brightness, saturation, opacity, font face, and font size.",
                       "A knob the style does not set shows (not set), and",
                       "a save leaves it out unless you change it.",
                       "Saved styles land in your user dir and show up in 'tstyles list'.",
                       "",
                       "Outside Windows Terminal, brightness and saturation preview live;",
                       "opacity and font are recorded in the saved style but no terminal",
                       "there can show them, because no escape sequence carries them and",
                       "the Terminal.app profile carries only colors and a background.")
            Keys = @('Up/Down      select a knob',
                     'Left/Right   adjust it',
                     'R            reset color',
                     'Enter        save (Overwrite / Save as)',
                     'Esc          revert')
            Examples = @('tstyles tune', 'tstyles tune eva')
        }
        [pscustomobject]@{
            Name = 'create'; Usage = 'create'; Summary = 'Make a new style step by step, live (Windows Terminal)'
            Detail = @("Builds a new style one page at a time in the Windows Terminal window",
                       "you run it from, and that window is the preview: it changes as you go.",
                       "",
                       "  1. Background   a PNG, JPEG or GIF on this computer, typed or pasted",
                       "                  as a path, and how strongly it shows, how it fits",
                       "                  and where it sits.",
                       "  2. Colours      a palette pulled from the image. Change any colour;",
                       "                  one that is hard to read is kept, with a warning.",
                       "  3. Font and cursor",
                       "  4. Prompt       a shape, its symbol and its colours. It shows in the",
                       "                  sample session on the page; your own prompt changes",
                       "                  only when the style is applied.",
                       "  5. Name         a name no style has yet, yours or a bundled one; a",
                       "                  taken name is refused, never overwritten.",
                       "",
                       "The image, font and cursor preview through settings.json, recorded so",
                       "that Esc takes the preview back out -- or, after a closed tab, the",
                       "next tstyles command that writes settings.json does. The colours",
                       "preview at once. Enter on the last",
                       "page saves the style to your styles dir, with a copy of the image,",
                       "and applies it. 'tstyles <name>', 'tstyles tune <name>' and the",
                       "picker then treat it like any other style.",
                       "",
                       "Windows Terminal only for now: anywhere else it says so and changes",
                       "nothing. It takes no arguments; everything is chosen on its pages.")
            Keys = @('Up/Down          choose a control',
                     'Left/Right       change it (on Colours: lightness)',
                     'Shift+Left/Right Colours: hue',
                     'H                Colours: type a colour as #rrggbb',
                     'P                Colours: pull the palette again (keeps your changes)',
                     'Enter            next page; on the last, save and apply',
                     'PgUp             previous page (Backspace too, on pages with no text field)',
                     'Esc              cancel and take the preview back out')
            Examples = @('tstyles create')
        }
        [pscustomobject]@{
            Name = 'submit'; Usage = 'submit <name>'; Summary = 'Offer a style you made for the bundled catalogue'
            Detail = @("Checks one of your own styles against the catalogue's rules, packs it",
                       "into a zip in your data dir's submissions folder, and opens the Style",
                       "submission form on GitHub in your browser, filled in with its name and",
                       "description. Nothing is sent: you drag the zip into the form and press",
                       "Submit, and the maintainer decides whether it joins the catalogue.",
                       "",
                       "It checks first, and on a problem lists it and packs nothing: a",
                       "scheme missing a colour, a colour too faint on the background, a",
                       "theme.json setting a catalogue style does not set, a missing",
                       "prompt.sh, a description longer than a picker row, an image over",
                       "2 MB, or a name the catalogue already uses. The catalogue's own tests",
                       "run again when the maintainer adds it and have the final word.",
                       "A style saved by 'tstyles tune' builds on another style and is",
                       "refused; your README.md stays out of the zip.",
                       "",
                       "A style with a background image asks where the image comes from and",
                       "whether you may let everyone use it; without a yes, nothing is packed.",
                       "Bundled styles, and your copies that keep a bundled name, are refused.",
                       "It changes no terminal's settings.")
            Keys = @(); Examples = @('tstyles submit sunset')
        }
        [pscustomobject]@{
            Name = 'delete'; Usage = 'delete [name]'; Summary = 'Delete a style you made (bundled styles are refused)'
            Detail = @("With no name, lists the styles this command can act on.",
                       "",
                       "The folder is MOVED to .deleted/<name>-<timestamp> in your data dir",
                       "and kept for $($script:TStylesTrashKeepDays) days: 'tstyles trash' lists what is in there and",
                       "'tstyles restore <name>' puts one back. The cached background and any",
                       "Terminal.app profile are left alone.",
                       "",
                       "If your style shadows a bundled one of the same name, deleting yours",
                       "does not remove the name -- it reveals the bundled style again. The",
                       "confirmation says which of the two will happen, and names any style",
                       "tuned from this one that loses its adjustments or the background it",
                       "shows from this one.",
                       "On Windows Terminal and WezTerm, when the style in use was tuned",
                       "from this one and its background changes, it is applied again.",
                       "",
                       "Deleting the active style also resets it (or re-applies the bundled",
                       "one). On Windows Terminal that is done to profiles.defaults when the",
                       "style lives there and not on the profile itself. When it lives on",
                       "neither, and there is no bundled one, no profile is reset and only its",
                       "prompt goes. The confirmation says which will happen.",
                       "",
                       "A bundled style you have edited in place -- tuned with Overwrite, or",
                       "replaced by dropping a folder of the same name into your styles dir --",
                       "counts as yours and can be deleted. Where there is only one styles",
                       "dir (a bootstrap install) the name goes with it until the next",
                       "'tstyles update' puts the shipped copy back.")
            Keys = @(); Examples = @('tstyles delete', 'tstyles delete my-theme')
        }
        [pscustomobject]@{
            Name = 'trash'; Usage = 'trash'; Summary = 'List deleted styles and how long each has left'
            Detail = @("Deleting a style moves it to .deleted/<name>-<timestamp> in your data",
                       "dir. This lists what is in there, when each one went, and how many of",
                       "its $($script:TStylesTrashKeepDays) days are left.",
                       "",
                       "Read-only: it erases nothing. An entry past the window is shown in red",
                       "because the next 'tstyles delete' erases it -- that command names it",
                       "again, in red, on the screen you confirm.")
            Keys = @(); Examples = @('tstyles trash')
        }
        [pscustomobject]@{
            Name = 'restore'; Usage = 'restore [name]'; Summary = 'Put a deleted style back'
            Detail = @("Moves the newest trashed copy of <name> back into your styles dir under",
                       "the plain name -- the timestamp never comes with it. With no name, it",
                       "lists the trash.",
                       "",
                       "Nothing is overwritten: if a style of that name exists again the",
                       "restore refuses, says so, and leaves the trashed copy where it is. It",
                       "restores the folder and nothing else -- it does not re-apply the style",
                       "or undo the reset the delete performed.")
            Keys = @(); Examples = @('tstyles restore', 'tstyles restore my-theme')
        }
        [pscustomobject]@{
            # "and apply it to the active profile" is Windows Terminal only, and
            # this Summary is rendered by an overview loop with no platform
            # branch in it -- so on every other terminal the shortest
            # description of the command promised an apply the command then
            # declined. Phrased to be true everywhere; the Detail below draws
            # the platform line.
            Name = 'font'; Usage = 'font [name]'; Summary = 'Install a coding font (and apply it where tstyles can)'
            Detail = @("With no argument, lists available coding fonts with installed/installable",
                       "markers. With a font name, installs it (if not already present) and,",
                       "on Windows Terminal, applies it to the active profile.",
                       "",
                       "Every other terminal takes its font from its own preferences, so",
                       "the font is installed for you to select there by hand -- tstyles",
                       "says so rather than applying it.")
            Keys = @(); Examples = @('tstyles font', 'tstyles font ''JetBrains Mono''')
        }
        [pscustomobject]@{
            Name = 'register'; Usage = 'register'; Summary = 'Add the loader to your $PROFILE'
            # Built from the engine table rather than repeating it. This line
            # said "both PowerShell 7 and Windows PowerShell 5.1" on every
            # platform, and was wrong twice off Windows: there is no Windows
            # PowerShell there (the engines probed are pwsh and pwsh-preview),
            # and "both" is wrong wherever only one of them is installed --
            # register skips an engine it does not find, and says so.
            Detail = @("Adds the Import-Module loader (with a confirm prompt) to the `$PROFILE",
                       "of each PowerShell engine found on your PATH, so tstyles loads on",
                       "every new tab.",
                       "",
                       ("On {0} the engines looked for are: {1}." -f $Platform, ($engineLabels -join ', ')),
                       "An engine that is not installed is skipped, not written to.",
                       "So is one whose new windows could not load TerminalStyles (no copy of",
                       "the module for it, or an execution policy that would not run it):",
                       "register says why and what to run there.",
                       "Where two engines share one `$PROFILE it is written once.")
            Keys = @(); Examples = @('tstyles register')
        }
        [pscustomobject]@{
            Name = 'shell-init'; Usage = 'shell-init'; Summary = 'Style zsh/bash too, not just PowerShell'
            # Qualified per platform, the way the `font` and `reset` topics
            # already qualify themselves. This promised "a zsh or bash tab
            # comes up in the applied style" on every platform, and on Windows
            # no configuration can produce it: the apply path that stages
            # current-style.osc and current-prompt.sh runs only off Windows
            # Terminal, and shell/tstyles.sh has no MSYS/MinGW/Cygwin arm at
            # all -- under Git Bash it resolves TSTYLES_DATA to
            # $HOME/.local/share/TerminalStyles while the PowerShell side
            # stages to %LOCALAPPDATA%\TerminalStyles. So the command would
            # write (and, for a user with no bash, INVENT) rc files under
            # C:\Users\<you> that can never find a style to paint.
            Detail = $(if ($Platform -eq 'Windows') {
                @("The zsh/bash loader is a macOS/Linux feature, and this command cannot",
                  "deliver it on Windows -- it is listed here so the limit is not a",
                  "surprise.",
                  "",
                  "A Git Bash / MSYS shell shares your Windows home, so the loader would",
                  "go into C:\Users\<you>\.bashrc -- but the runtime it sources looks for",
                  "the applied style under `$HOME/.local/share/TerminalStyles, while the",
                  "apply writes it to %LOCALAPPDATA%\TerminalStyles. The tab would come",
                  "up with your own prompt and no style.",
                  "",
                  "On macOS and Linux the same command wires the shell side up in full:",
                  "the loader goes into the rc files zsh and bash read, and the",
                  "runtime finds the staged style where the apply put it.")
            } else {
                @("Adds a loader to the rc files your shells read -- ~/.zshrc, ~/.bashrc,",
                  "~/.bash_profile -- so a zsh or bash tab comes up in the applied style:",
                  "colors, prompt, and banner.",
                  "Also defines a 'tstyles' command for those shells.",
                  "",
                  "Files it does not name above, in the layouts that need them: your",
                  "~/.bash_login or ~/.profile, when that is the file your login shell",
                  "reads, and `$ZDOTDIR/.zshrc when you keep zsh config outside your home.",
                  "A missing rc file is created only when your login shell is zsh or bash.",
                  "",
                  "Colors belong to the terminal rather than to any one shell, so without",
                  "this a zsh user still sees the palette but keeps their own prompt.",
                  "Re-run it any time; it refreshes the block instead of adding a second.")
            })
            Keys = @(); Examples = @('tstyles shell-init')
        }
        [pscustomobject]@{
            Name = 'shell-remove'; Usage = 'shell-remove'; Summary = 'Remove the zsh/bash loader'
            Detail = @("Strips the loader block from your shell rc files and clears the staged",
                       "prompt. Your own prompt returns in the next tab. The inverse of",
                       "shell-init; leaves the PowerShell side untouched. A ~/.bash_profile",
                       "shell-init created, holding nothing else, is deleted.")
            Keys = @(); Examples = @('tstyles shell-remove')
        }
        [pscustomobject]@{
            Name = 'update'; Usage = 'update'; Summary = 'Update to the latest version'
            Detail = @("Updates TerminalStyles. PSGallery installs run Update-PSResource, or",
                       "Update-Module where PSResourceGet is not installed; bootstrap installs",
                       "re-run the installer. A Scoop or Homebrew install is left to its",
                       "package manager: this names the command to run (scoop update",
                       "terminalstyles, brew upgrade terminalstyles) and changes nothing.")
            Keys = @(); Examples = @('tstyles update')
        }
        [pscustomobject]@{
            Name = 'profiles'; Usage = 'profiles [-Clean]'
            Summary = 'Terminal.app profiles this tool has left behind (macOS)'
            Detail = @("Opening a style with -NewWindow imports a .terminal profile into",
                       "Terminal.app, and later runs reuse it. Once the style changes, the next",
                       "run deletes that profile and imports the new one, dropping anything",
                       "changed in it in Terminal's Settings -- but not while Terminal.app uses",
                       "it as the default or startup profile. Before 0.8.24 every run imported",
                       "ANOTHER copy -- Terminal.app numbers the collisions, so a style opened",
                       "four times left 'eva', 'eva 1', 'eva 2' and 'eva 3' in your profile list",
                       "for good. A run can still add a numbered copy where the import cannot land",
                       "on the style's own name: for example while a profile of that name exists",
                       "that TerminalStyles cannot prove it imported (imports made before 0.9.3",
                       "included), which it never reuses, replaces or deletes. It now records the",
                       "name Terminal.app gives such a copy when it sees it land.",
                       "",
                       "This lists them and, with -Clean, deletes only the numbered copies",
                       "TerminalStyles recorded making -- never your default or startup profile.",
                       "A numbered profile with no record, every copy made before that record",
                       "was kept included, is listed and left alone: Terminal.app's Duplicate",
                       "Profile names your own copy of 'eva' 'eva 1' too, so the name proves",
                       "nothing. Delete those in Terminal's Settings > Profiles. The unnumbered",
                       "profile is never touched: it may be one you made yourself.")
            Keys = @(); Examples = @('tstyles profiles', 'tstyles profiles -Clean')
        }
        [pscustomobject]@{
            Name = 'vscode'; Usage = 'vscode [on|off]'
            Summary = "Whether styles are saved to VS Code's settings.json"
            Detail = @("In a VS Code terminal (or Insiders, VSCodium, Cursor, Windsurf),",
                       "colors apply live like anywhere else. Saving a style -- so new",
                       "terminals and restarts keep its colors, font and cursor -- means",
                       "writing that editor's settings.json, and tstyles asks once per",
                       "editor before it does.",
                       "",
                       "  vscode       Show what is on record: which editor, its",
                       "               settings.json, whether saving is on, and the",
                       "               style saved there.",
                       "  vscode on    Turn saving on for this editor. Takes effect from",
                       "               the next apply; nothing is written now.",
                       "  vscode off   Take the saved style back out of settings.json,",
                       "               then turn saving off.",
                       "",
                       "Only the keys a style sets are written, each with a record of what",
                       "was there before, so a reset puts your own values back; a key you",
                       "change by hand afterwards is left alone. The first write keeps a",
                       "copy of the file beside it as settings.json.bak-<timestamp>.",
                       "There is no background image: VS Code has no setting for one.")
            Keys = @(); Examples = @('tstyles vscode', 'tstyles vscode on', 'tstyles vscode off')
        }
        [pscustomobject]@{
            Name = 'uninstall'; Usage = 'uninstall'; Summary = 'Remove the module (keeps your styles)'
            Detail = @("Removes the module and strips the loader from each PowerShell",
                       "engine's `$PROFILE that carries it. It also strips the zsh/bash loader",
                       "block from your shell rc files -- the same files shell-remove sweeps",
                       "-- so an uninstall does not leave a shell sourcing a runtime it just",
                       "deleted. A ~/.bash_profile shell-init created, holding nothing else,",
                       "is deleted too.",
                       "",
                       "A Scoop or Homebrew install keeps the module itself: everything else",
                       "is done, and the last line names the package manager's own uninstall",
                       "(scoop uninstall terminalstyles, brew uninstall terminalstyles).",
                       "",
                       "A style saved to a VS Code-family editor's settings.json (VS Code,",
                       "Insiders, VSCodium, Cursor, Windsurf) is taken back out of it, from",
                       "its record; a key you changed by hand since is left alone.",
                       "",
                       "The generated WezTerm module (terminalstyles.lua) is deleted. When",
                       "it was the per-tab one, WezTerm windows already open keep their look",
                       "until you close them or restart WezTerm, and the command says so.",
                       "With -DeleteData they drop their background image the next time",
                       "WezTerm reloads its config: its file goes with the data folder.",
                       "",
                       "Your saved styles and state are preserved unless you pass -DeleteData.",
                       "The confirmation names every file it is about to change, `$PROFILE,",
                       "rc and VS Code's settings.json alike, with what it will do to each,",
                       "and says of any other file it names that it leaves it alone. The",
                       "sign-off names anything it could not change or remove, the module",
                       "itself included. A line you added yourself that imports",
                       "TerminalStyles, in a `$PROFILE or profile.ps1, is named with its file",
                       "and line, in both places, and left for you to delete: once the module",
                       "is gone, every new pwsh tab shows a red error until you do.",
                       "",
                       "A second copy installed another way, such as a bootstrap install",
                       "beside a Gallery one, is left alone and named with the command that",
                       "removes it; -DeleteData deletes a bootstrap copy with the data folder",
                       "it is in. The Terminal.app profiles -NewWindow imported are named and",
                       "left in place too: delete them in Terminal > Settings > Profiles.")
            Keys = @(); Examples = @('tstyles uninstall', 'tstyles uninstall -DeleteData')
        }
        [pscustomobject]@{
            Name = 'help'; Usage = 'help [command]'; Summary = 'Show all commands, or details for one'
            Detail = @("With no argument, lists every command. With a command name, shows",
                       "detailed help for that command.")
            Keys = @(); Examples = @('tstyles help', 'tstyles help tune')
        }
    )
}

function Show-TerminalStyleHelp {
    # Renders `tstyles help`. No -Command: the overview (USAGE + COMMANDS +
    # EXAMPLES + docs link). With -Command: that command's detail, or a
    # not-found message. Data comes from Get-TerminalStyleHelpData. All ASCII,
    # lightly colorized to match the picker/tuner.
    param([string]$Command)

    $data = Get-TerminalStyleHelpData

    if ($Command) {
        # No .ToLower(). PowerShell's -eq is already both case-insensitive and
        # culture-INVARIANT, which .ToLower() is not: it lowercases with the
        # current culture, so under tr-TR / az-AZ an uppercase 'I' becomes the
        # dotless 'i' and `tstyles help LIST` looked up "list" -- printing
        # "No help topic 'LIST'." directly above a topics line containing 'list'.
        # The dispatcher accepts `tstyles LIST` in the same session, because it
        # compares with a bare -eq like everything else here. This was the only
        # culture-sensitive comparison left in the module.
        $entry = $data | Where-Object { $_.Name -eq $Command } | Select-Object -First 1
        if (-not $entry) {
            Write-Host "No help topic '$Command'." -ForegroundColor Yellow
            Write-Host ("Topics: " + (($data.Name) -join ', ')) -ForegroundColor DarkGray
            return
        }
        Write-Host ""
        Write-Host ("tstyles " + $entry.Usage) -ForegroundColor Cyan -NoNewline
        Write-Host (" - " + $entry.Summary)
        if ($entry.Detail) {
            Write-Host ""
            foreach ($line in $entry.Detail) { Write-Host ("  " + $line) }
        }
        if ($entry.Keys) {
            Write-Host ""
            Write-Host "KEYS" -ForegroundColor DarkGray
            foreach ($k in $entry.Keys) { Write-Host ("  " + $k) }
        }
        if ($entry.Examples) {
            Write-Host ""
            Write-Host "EXAMPLES" -ForegroundColor DarkGray
            foreach ($e in $entry.Examples) { Write-Host ("  " + $e) }
        }
        Write-Host ""
        return
    }

    # Overview. Module version is best-effort (no disk I/O); omitted if absent.
    $ver = $ExecutionContext.SessionState.Module.Version
    # Not "for Windows Terminal". This module styles Terminal.app, iTerm2,
    # kitty, WezTerm, Ghostty, Alacritty and VS Code as well, and the line was
    # the first thing a macOS or Linux user read -- naming the one terminal
    # they were not using.
    $title = if ($ver) { "tstyles - themed styles for your terminal (v$ver)" }
             else       { "tstyles - themed styles for your terminal" }

    Write-Host ""
    Write-Host $title -ForegroundColor Cyan
    Write-Host ""
    Write-Host "USAGE" -ForegroundColor DarkGray
    Write-Host "  tstyles [command] [args]"
    Write-Host ""
    Write-Host "COMMANDS" -ForegroundColor DarkGray
    Write-Host "  (no command)      Open the interactive picker"
    # The `<style>` line is the apply descriptor's own, not a literal beside
    # it: it used to be typed here, which is how the tool's primary command
    # ended up with a line in this list, no `help` topic, and two of its four
    # flags (-KeepPrompt, -BackgroundImage) named nowhere in the help at all.
    # One entry, printed here like every other, and `tstyles help apply`
    # reaches the same record.
    foreach ($e in $data) {
        Write-Host ("  " + ('{0,-16}' -f $e.Usage) + "  " + $e.Summary)
    }
    Write-Host ""
    Write-Host "EXAMPLES" -ForegroundColor DarkGray
    Write-Host "  tstyles                 # pick interactively"
    Write-Host "  tstyles eva             # apply 'eva'"
    Write-Host "  tstyles tune eva        # tune + save your own"
    Write-Host ""
    Write-Host "More: https://github.com/fcreme/TerminalStyles" -ForegroundColor DarkGray
    Write-Host ""
}
