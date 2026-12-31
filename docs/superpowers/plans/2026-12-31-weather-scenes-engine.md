# Scenes in the engine (weather, pull request 1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Teach TerminalStyles that a style may hold scenes, and how to pick one from the clock, with no shipped style using it yet.

**Architecture:** A style folder may contain `scenes/<name>/`. One pure function picks a scene name from the time (and, later, a weather code). The scene a style wears is kept in one small record in the data root, written only when an apply succeeds. `Read-StyleJson`, the single reader almost every caller already uses, overlays the active scene's files, so the Windows Terminal merge, the WezTerm and VS Code writers, the OSC packet and the swatches all follow without being touched. Backgrounds are keyed by `<style>-<scene>`.

**Tech Stack:** PowerShell (Windows PowerShell 5.1 and pwsh 7), Pester 5.

**Spec:** `docs/superpowers/specs/2026-12-31-weather-style-design.md`

## Global Constraints

- CI must be green on all four legs: pwsh 7, Windows PowerShell 5.1, macos-latest, ubuntu-latest. Nothing may need .NET Core-only APIs.
- No `styles/weather/` folder in this pull request. Tests build their own fixture style under `$TestDrive`.
- Tests never touch the real data root or the network: inside `InModuleScope TerminalStyles`, set `$script:TStylesDataRoot = Join-Path $TestDrive 'data'` (pattern: `tests/Background-Carryover.Tests.ps1:32`), put the fixture style under `<data root>/styles/<name>/`, and call background functions with `-NoFetch`.
- New code lives in `lib/scenes.ps1`. Files under `lib/` only define functions; they are dot-sourced in alphabetical order by `tstyles.ps1`.
- Scene names are lower-case: `dawn`, `day`, `dusk`, `night`, `rain`, `snow`, `storm`, `fog`. `day` always means the style's own top-level files; a `scenes/day/` folder is ignored.
- A scene's scheme takes the style's scheme `name`; a `name` in the scene's file is ignored. (Windows Terminal finds schemes by exact name; one name means no per-scene schemes pile up.)
- Every user-facing line must be true: the scene is named only where that scene's files were the ones read (CLAUDE.md, "Every user-facing message is a claim").
- A style with no `scenes/` folder must behave exactly as today, and cost at most one `Test-Path` more per file read.
- CHANGELOG entries name the mechanism and the user-visible consequence.

## Deviations from the spec, to tell the maintainer

- **Missing scene art:** none after all. An earlier draft of this plan dropped the spec's fallback; the build follows the spec: a scene with no picture shows the style's own. The scene cache is `cache/<style>/scenes/<scene>/`, inside the style's cache folder, rather than a sibling `cache/<style>-<scene>/`.
- **Picker:** the spec says the picker preview chooses a scene from stored data or the clock. In this pull request the picker never chooses; it previews and commits the scene last applied (or `day`). When the picker chooses is decided in a later pull request, because a choice made at preview and cancelled with Esc must be undone with the rest of the preview.
- **Sunrise formula and prefetch of the other seven files:** moved to pull requests 2 and 3, which own the coordinates and the art.
- **Scene theme fields (found in review):** a scene's `theme.json` can change only fields the style's own `theme.json` has. The spec says "the fields that differ"; a field named by the scene alone would stay on the Windows Terminal profile after the scene changed, so it is ignored.
- **Who downloads a scene's picture (found in review):** only the apply that chose the scene. The picker shows it once it is on disk and the style's own until then, so a preview never waits on the network.
- **The tuner (found in review):** `tstyles tune` works on a style's own files, its `day` scene. A save over another style removes that style's scenes; a save over the style being tuned keeps them. The spec left this to the builder.

## Review Focus

1. **A scene's `scheme.json` is malformed or empty.** Expect the same one-line named error as for a style's own file, naming the scene, before anything is written. (Task 3)
2. **The scene record is empty, truncated, not JSON, or names a scene whose folder was deleted.** Expect "no scene" (the `day` files), never a throw. (Task 2)
3. **The clock sits exactly on a boundary, or sunrise is not before sunset.** Expect boundaries to be inclusive at the start and exclusive at the end, and the fixed hours to be used when the sun times make no sense. (Task 1)
4. **A style tuned from a scened style.** It has no `scenes/` of its own; expect it to read its own colours and show the base's `day` background, whatever scene the base wears. (Task 4)
5. **An apply that fails after the scene was chosen.** Expect the record, and what every reader sees afterwards, to be the scene from the last successful apply. (Task 5)

---

### Task 1: The scene chooser

**Files:**
- Create: `lib/scenes.ps1`
- Test: `tests/Scene-Chooser.Tests.ps1`

**Interfaces:**
- Produces: `Get-SceneForMoment -Now <datetime> [-Sunrise <datetime>] [-Sunset <datetime>] [-WeatherCode <int>]` returning `[pscustomobject]@{ Scene = <string>; Time = <string> }`. `Time` is one of `dawn`, `day`, `dusk`, `night`. `Scene` is a weather scene when the code names one, else equal to `Time`. Pure: no I/O, no `Get-Date`.

- [ ] **Step 1: Write the failing tests** in `tests/Scene-Chooser.Tests.ps1` (import the module as `tests/Style-BackgroundFit.Tests.ps1` does; call through `InModuleScope`). Use dates on 2026-06-15.

  Without `-Sunrise`/`-Sunset` (fixed hours: sunrise 06:30, sunset 19:00):

  | Now | Time |
  |---|---|
  | 05:59 | night |
  | 06:00 | dawn |
  | 07:29 | dawn |
  | 07:30 | day |
  | 17:59 | day |
  | 18:00 | dusk |
  | 19:29 | dusk |
  | 19:30 | night |
  | 00:00 | night |

  With `-Sunrise 05:10 -Sunset 21:40`: 04:40 dawn, 06:09 dawn, 06:10 day, 20:40 dusk, 22:09 dusk, 22:10 night.

  With `-Sunrise 21:00 -Sunset 05:00` (not before): same answers as the fixed-hours table.

  Weather codes at `Now` 12:00 (`Time` stays `day`): 95, 96, 99 -> `storm`; 71, 73, 75, 77, 85, 86 -> `snow`; 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82 -> `rain`; 45, 48 -> `fog`; 0, 1, 2, 3, 999 -> `day`. At 23:00 with code 61: `Scene` `rain`, `Time` `night`. `-WeatherCode` not bound: `Scene` equals `Time`.

- [ ] **Step 2: Run** `pwsh -NoProfile -Command "Invoke-Pester -Path tests/Scene-Chooser.Tests.ps1 -Output Detailed"`. Expected: FAIL, `Get-SceneForMoment` is not recognized.

- [ ] **Step 3: Implement `Get-SceneForMoment`** in `lib/scenes.ps1`. Dawn is `[sunrise - 30 min, sunrise + 60 min)`, dusk is `[sunset - 60 min, sunset + 30 min)`, day lies between them, night is the rest. Tell "not bound" from a value with `$PSBoundParameters.ContainsKey`.

- [ ] **Step 4: Run** the same command. Expected: PASS.

- [ ] **Step 5: Commit** `lib/scenes.ps1` and the test: `scenes: choose a scene from the clock and a weather code`.

### Task 2: The scene record and the active scene

**Files:**
- Modify: `lib/scenes.ps1`
- Test: `tests/Scene-Record.Tests.ps1`

**Interfaces:**
- Produces:
  - `Test-StyleHasScenes -StyleDir <string>` -> `[bool]`: `<StyleDir>/scenes` is a directory.
  - `Resolve-StyleScene -StyleDir <string> -Choice <pscustomobject from Task 1>` -> `@{ Scene; Time }` naming what the style can actually show: `Choice.Scene` if `scenes/<Scene>/scheme.json` exists (or it is `day`); else `Choice.Time` by the same test; else `day`. `Time` is passed through.
  - `Get-StyleSceneRecord -StyleName <string>` -> `@{ Scene; Time; ChosenAt }` or `$null`.
  - `Set-StyleSceneRecord -StyleName <string> -Scene <string> -Time <string> [-Now <datetime>]`.
  - `Set-PendingStyleScene -StyleName <string> -Scene <string> -Time <string>` and `Clear-PendingStyleScene -StyleName <string>`: an in-memory choice for an apply in progress.
  - `Get-StyleActiveScene -StyleDir <string>` -> scene name or `$null`. `$null` when the style has no `scenes/`, when the scene is `day`, or when `scenes/<scene>/scheme.json` is missing. The pending choice wins over the record.
- The record is one file, `<data root>/style-scenes.json`, an object keyed by style name: `{ "weather": { "scene": "rain", "time": "night", "chosenAt": "<ISO 8601 UTC>" } }`. UTF-8 without BOM, written to a temporary file in the same folder and moved into place.

- [ ] **Step 1: Write the failing tests.** A helper in the test file builds a fixture style `fx` under `<data root>/styles/fx/` with a top-level `scheme.json` and `scenes/night/scheme.json`, `scenes/rain/scheme.json`. Assert:
  - `Test-StyleHasScenes` is `$true` for `fx`, `$false` for a folder without `scenes/`.
  - `Resolve-StyleScene` with choice `rain`/`night` -> `rain`/`night`; `storm`/`night` -> `night`/`night`; `snow`/`dusk` -> `day`/`dusk`.
  - Set then get round-trips `Scene`, `Time`, and `ChosenAt` equal to the `-Now` given; a second style's record survives the first being rewritten.
  - `Get-StyleSceneRecord` returns `$null`, without throwing, when the file is absent, zero bytes, `{"fx":`, `[]`, or `"x"`.
  - `Get-StyleActiveScene` is `rain` after `Set-StyleSceneRecord fx rain night`; `$null` for scene `day`; `$null` after `scenes/rain` is deleted; `$null` for a style with no `scenes/` even when the record names one.
  - With record `rain` and pending `night`, active is `night`; after `Clear-PendingStyleScene`, `rain`.
  - The written file has no BOM (first byte is `{`).

- [ ] **Step 2: Run** `Invoke-Pester -Path tests/Scene-Record.Tests.ps1`. Expected: FAIL, functions not recognized.

- [ ] **Step 3: Implement** the six functions in `lib/scenes.ps1`. `Get-StyleActiveScene` must test for `scenes/` before it reads the record.

- [ ] **Step 4: Run** it again. Expected: PASS.

- [ ] **Step 5: Commit**: `scenes: record which scene a style wears`.

### Task 3: `Read-StyleJson` reads the active scene

**Files:**
- Modify: `lib/stylefiles.ps1` (`Read-StyleJson`, `Get-StyleUnreadableFile`)
- Modify: `docs/wiki/Creating-a-Style.md` (new section "Scenes")
- Test: `tests/Scene-ReadStyleJson.Tests.ps1`

**Interfaces:**
- Consumes: `Get-StyleActiveScene` (Task 2).
- Produces: unchanged signature `Read-StyleJson -StyleDir -FileName`. With an active scene: for `scheme.json`, the scene's object with `name` replaced by the style's own scheme name; for `theme.json`, the style's object with each property present in `scenes/<scene>/theme.json` overriding it, except `colorScheme`, which stays the style's. A scene with no `theme.json` gives the style's unchanged.

- [ ] **Step 1: Write the failing tests** with the Task 2 fixture, extended so the top-level scheme has `name: fx`, `background: #111111`; `scenes/rain/scheme.json` has `name: other`, `background: #222222`; top-level `theme.json` has `colorScheme: fx`, `backgroundImageOpacity: 0.4`, `tabColor: #aaaaaa`; `scenes/rain/theme.json` has `colorScheme: other`, `tabColor: #bbbbbb`. Assert:
  - No record: `background` is `#111111`.
  - Record `rain`: scheme `background` `#222222` and `name` `fx`; theme `tabColor` `#bbbbbb`, `backgroundImageOpacity` `0.4`, `colorScheme` `fx`.
  - Record `night` (no theme file there): theme equals the style's.
  - `scenes/rain/scheme.json` containing `[` : `Read-StyleJson` throws a message containing `fx` and `scenes/rain/scheme.json`, and `Get-StyleUnreadableFile -StyleDir <fx>` returns a non-null result whose `Message` contains the same.
  - A style with no `scenes/`: results identical to before, and `Get-StyleSceneRecord` is never called (`Should -Invoke ... -Times 0` on a mock).

- [ ] **Step 2: Run** `Invoke-Pester -Path tests/Scene-ReadStyleJson.Tests.ps1`. Expected: FAIL on the `rain` assertions.

- [ ] **Step 3: Implement** the overlay in `Read-StyleJson`, reusing its existing parse and error path for the scene's file so the error wording stays one rule; make `Get-StyleUnreadableFile` check the active scene's files as well.

- [ ] **Step 4: Run** the new file and `tests/Style-README-Accuracy.Tests.ps1`, `tests/Get-SchemeSwatch.Tests.ps1`, `tests/Select-StyleThemeFields.Tests.ps1`. Expected: PASS.

- [ ] **Step 5: Add the "Scenes" section** to `docs/wiki/Creating-a-Style.md`: the folder layout, that `day` is the top-level files, that a scene's `scheme.json` is complete and its `name` is ignored, that a scene's `theme.json` holds only the fields that differ, the eight names. State that no bundled style has scenes yet.

- [ ] **Step 6: Commit**: `scenes: Read-StyleJson reads the scene a style wears`.

### Task 4: Backgrounds per scene

**Files:**
- Modify: `lib/scenes.ps1`, `lib/background.ps1` (`Get-StyleBackgroundCacheDir`, `Get-StyleBundledBackground`)
- Test: `tests/Scene-Background.Tests.ps1`

**Interfaces:**
- Consumes: `Get-StyleActiveScene`.
- Produces: `Get-StyleBackgroundKey -StyleDir <string>` -> `<leaf>-<scene>` when the style itself has an active scene, else `<leaf>`. `Get-StyleBundledBackground` and `Get-StyleBackgroundCacheDir` use the key where they use the style's leaf name today, for the cache folder (`<data root>/cache/<key>/`) and for the remote name (`.../gifs/<key>.<ext>`).

- [ ] **Step 1: Write the failing tests** (all with `-NoFetch`; seed files by hand):
  - `fx` with record `rain`: key is `fx-rain`; cache dir ends in `cache/fx-rain`; with `cache/fx-rain/background.gif` seeded, `Get-StyleBundledBackground -StyleDir <fx> -NoFetch` returns that path.
  - `fx` with no record, and with scene `day`: key `fx`, cache dir `cache/fx`.
  - Record `rain`, only `cache/fx/background.gif` seeded: returns `$null` (no fallback).
  - A style tuned from `fx` (build it the way `tests/Background-Carryover.Tests.ps1` builds a tuned style), base record `rain`, `cache/fx/background.gif` and `cache/fx-rain/background.gif` both seeded: the tuned style resolves `cache/fx/background.gif`.
  - A style with no `scenes/`: key equals its leaf name.

- [ ] **Step 2: Run** `Invoke-Pester -Path tests/Scene-Background.Tests.ps1`. Expected: FAIL.

- [ ] **Step 3: Implement.** The tuned case follows from computing the key on the directory asked about before `Get-TunedBaseDir` redirects to the base; a tuned child has no `scenes/`, so it gets the base's plain name. Leave the picker's prefetch job (`tstyles.ps1` near 1883) alone.

- [ ] **Step 4: Run** the new file plus `tests/Background-Carryover.Tests.ps1` and every `tests/*Background*.Tests.ps1`. Expected: PASS.

- [ ] **Step 5: Commit**: `scenes: a scene has its own background file and cache folder`.

### Task 5: Applying chooses the scene, and says which

**Files:**
- Modify: `lib/scenes.ps1`, `lib/applystyle.ps1` (`Apply-StyleDirect`, `Apply-StyleNonWT`, `Show-CurrentStyle`), `terminals.ps1` (`Set-CurrentStyleRecord`), `apply.ps1`, `tstyles.ps1` (the picker's applied-name line near 2663), `CHANGELOG.md`
- Test: `tests/Scene-Apply.Tests.ps1`

**Interfaces:**
- Consumes: everything above.
- Produces:
  - `Update-StyleScene -StyleDir <string> [-Now <datetime>]` -> the resolved `@{ Scene; Time }`, or `$null` for a style with no `scenes/`. Calls `Get-SceneForMoment` with the clock only (pull request 2 adds sun times and the weather code here), resolves it, and sets it pending. Writes nothing to disk.
  - `Set-CurrentStyleRecord` persists a pending scene for the style it records (`Set-StyleSceneRecord`) and clears the pending entry.
  - `Get-StyleAppliedLabel -StyleName <string>` -> the name to print, per the table. It reads the pending entry, else the record, and never the chooser. A style with no `scenes/` gets its bare name even if a stale record names it.

    | scene | time | label |
    |---|---|---|
    | none (no `scenes/`) | | `fx` |
    | `day` | `day` | `fx (day)` |
    | `dusk` | `dusk` | `fx (dusk)` |
    | `rain` | `night` | `fx (night, rain)` |
    | `night`, resolved from a `storm` choice | `night` | `fx (night)` |

- Behaviour:
  - `Apply-StyleDirect` and `apply.ps1` call `Update-StyleScene` once the style directory is resolved and before any style file is read, and clear the pending entry on every exit path, success or not.
  - The picker is not changed except for its label.
  - "Style applied:" lines in `Apply-StyleDirect`, `Apply-StyleNonWT`, the picker and `apply.ps1` print `Get-StyleAppliedLabel`.
  - `tstyles current`: the interactive row shows the label; the redirected, script-readable output stays the bare style name (`lib/applystyle.ps1`, the `Write-Host $current` branch and the comment under it).

- [ ] **Step 1: Write the failing tests:**
  - `Update-StyleScene` on `fx` with `-Now` 23:00: returns `night`/`night`; `Get-StyleActiveScene` is `night`; `style-scenes.json` does not exist yet.
  - Then `Set-CurrentStyleRecord -StyleName fx -Kind <kind used by an existing test>`: the record on disk says `night`; pending is cleared.
  - `Update-StyleScene` on a style with no `scenes/` returns `$null` and sets nothing.
  - `Get-StyleAppliedLabel` for each row of the table.
  - Failed apply: record `rain`/`night` on disk; mock the step `Apply-StyleDirect` runs after choosing (follow `tests/Apply-PromptStep.Tests.ps1` for how an apply is driven in a sandbox on a non-Windows-Terminal kind) so it writes an error and returns; call `Apply-StyleDirect -StyleName fx` at a mocked 12:00. After it: record still `rain`/`night`, `Get-StyleActiveScene` is `rain`.
  - Successful apply through the same sandbox at a mocked 23:00: record `night`/`night`, and the captured "Style applied:" line ends with `fx (night)`.
  - `Show-CurrentStyle` with output redirected prints exactly `fx`.

- [ ] **Step 2: Run** `Invoke-Pester -Path tests/Scene-Apply.Tests.ps1`. Expected: FAIL.

- [ ] **Step 3: Implement.** Give `Update-StyleScene` a `-Now` seam and have callers leave it unbound; do not call `Get-Date` anywhere else for this.

- [ ] **Step 4: Run** the whole suite: `pwsh -NoProfile -Command "Invoke-Pester -Path tests -Output Minimal"`. Expected: no new failures against `main`. (On this Mac 15 `tstyles uninstall` tests fail on `main` too, because they see the really installed module; they are not this change.)

- [ ] **Step 5: CHANGELOG**, under `[Unreleased]` / `### Added`: styles may hold scenes; what a scene is; that the scene is chosen from the clock at apply; that the record is `style-scenes.json` in the data dir; that no bundled style uses scenes yet.

- [ ] **Step 6: Commit**: `scenes: an apply chooses the scene and names it`.

### Task 6: Pull request

- [ ] **Step 1:** Push `feature/weather-style` and open a pull request against `main` titled `Styles can hold scenes, chosen from the clock`. The body states: what this adds, that nothing user-visible changes until a style with scenes ships, the three deviations from the spec listed above, and which tests ran where. Include the spec and this plan in the pull request.
- [ ] **Step 2:** Wait for CI on all four legs. Fix what fails on Windows PowerShell 5.1 in the branch; do not skip tests.
- [ ] **Step 3:** Do not merge. The maintainer merges.
