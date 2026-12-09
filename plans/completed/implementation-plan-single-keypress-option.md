# Implementation Plan: single keypress option

- [ ] **🎟️single keypress option** (SPOON-0003)
  - **Description:** Add an optional "quick keys" mode to `ChromeProfileSwitcher.spoon`. The user lists the Chrome profiles to show in the grid by **name**, and gives each one a **single key**. While the popup is open, one press of that key activates the profile. Profile names that don't match an existing Chrome profile are left off the grid, and a warning is logged. If the option is not set, or is empty, the grid and the two-key (column letter, then row letter) selection work exactly as they do today.

    **What exists today:**
    - `@Source/ChromeProfileSwitcher.spoon/init.lua:242-262` `_loadProfiles()` reads `Local State` on every popup and returns the ordered list from `profiles.parse` (`order` / `hidden`) and `profiles.applyColors`.
    - `@Source/ChromeProfileSwitcher.spoon/init.lua:378-433` `show()` builds `selector.new(...)` and `grid.new(...)`, then binds a–z and Shift+a–z, plus `escape` and `delete`, on an `hs.hotkey.modal`. `_onKey` (`:455-468`) feeds the selector. `_choose(i)` (`:480-489`) calls `windows.activate(profile, list, matcher, opts)`.
    - `@Source/ChromeProfileSwitcher.spoon/windows.lua:38` `findWindow(profile, profiles, matcher)` matches window titles against **all** profiles passed in, and the longest display name wins (`@Source/ChromeProfileSwitcher.spoon/matcher.lua` `profileForTitle`). In quick mode it must still get the **full** profile list, not only the quick-key subset. Otherwise a window of an unlisted "Prod AWS" profile could match the listed "AWS" profile.
    - `@Source/ChromeProfileSwitcher.spoon/grid.lua:244-246` draws `addr.letter(c)` on the left and `addr.letter(r)` on the right of every tile. `grid.lua` is a **shared** module (`@Makefile` `SHARED`, copied byte-identical to AppLauncherSwitcher and AppWindowSwitcher by `make sync-shared`).
    - Profile entries carry `dir` and `displayName` (`@Source/ChromeProfileSwitcher.spoon/profiles.lua:22` `displayName`, `:61` `parse`).

  - **Design decisions** (these are plan defaults; change them before implementing if you disagree):
    1. **New variable `profileKeys`**, an ordered array, so the grid order is the order the user wrote:
       ```lua
       spoon.ChromeProfileSwitcher.profileKeys = {
         { name = "Work",     key = "w" },
         { name = "Personal", key = "p" },
         { name = "Prod AWS", key = "a" },
       }
       ```
       It defaults to `{}`. An empty array (or `nil`) means today's two-key grid.
    2. **Matching by name, as the ticket asks.** `name` is compared exactly (case-sensitive) to the profile's `displayName`, the name Chrome shows and the name `printProfiles()` prints. If no display name matches, `name` is also tried as a profile **directory** (`"Profile 2"`), to stay consistent with `colors`, `order` and `hidden`. When two profiles share a display name, the first in natural directory order wins and a warning is logged.
    3. **Keys:** one character, `a`–`z` or `0`–`9`, case-insensitive (Shift+letter works too). A missing or invalid key, or a key that is already used, logs a warning and the entry is dropped. A profile listed twice keeps its first entry.
    4. **Missing profiles are left off** (the ticket's requirement). This is checked on every popup, because profiles are re-read on every popup. Each missing name is logged once through `_warnOnce`, so it doesn't repeat on every popup. If **no** entries resolve, the popup falls back to the normal two-key grid and logs a warning, so the hotkey never shows an empty popup.
    5. **Other settings in quick mode:** `colors` still applies. `hidden` still wins: a hidden profile counts as missing. `order` is ignored, because `profileKeys` defines the order.
    6. **Tile labels:** each tile shows its key, upper-cased, in the left letter slot in `addressColor`. The right letter slot is empty. This needs a small **backward-compatible** addition to the shared `grid.lua`: an optional per-item `keyLabel` field. When it is set, the field replaces the column letter, and no row letter is drawn. The other two Spoons never set it, so their output doesn't change. They still get the updated file through `make sync-shared`, because `make check-shared` requires byte-identical copies.
    7. **Keys in quick mode:** a bound key activates its profile immediately. Any other letter or digit flashes, as today's invalid key does. `delete` is a no-op, because there is no column state. `escape`, the hotkey again, switching apps, the idle `timeout` and clicking a cell all behave as today. The digits `0`–`9` are bound only in quick mode.
    8. **Pure logic goes into a new module, `quickkeys.lua`** (no Hammerspoon dependencies, unit-tested with busted, Chrome-only, **not** shared). `init.lua` only wires it in.
    9. **Version** bump: `obj.version` `1.1.0` → `1.2.0` (a new feature).

  - **Scope:**
    - **In scope:**
      - New `@Source/ChromeProfileSwitcher.spoon/quickkeys.lua` and `@Source/ChromeProfileSwitcher.spoon/spec/quickkeys_spec.lua`.
      - `@Source/ChromeProfileSwitcher.spoon/init.lua`: the `profileKeys` variable and its docs, validation in `_validateConfig()`, quick mode in `show()`/`_onKey`/`_onBack`/`_choose`, the full list kept for `windows.activate`, the `show()` doc comment, and the version bump.
      - `@Source/ChromeProfileSwitcher.spoon/grid.lua`: the optional `keyLabel` item field, then `make sync-shared` into `@Source/AppLauncherSwitcher.spoon/grid.lua` and `@Source/AppWindowSwitcher.spoon/grid.lua`.
      - Regenerated `@Source/ChromeProfileSwitcher.spoon/docs.json`, `@docs/` (via `@build_docs.sh`), and rebuilt zips in `@Spoons/` (Chrome; and AppLauncher/AppWindow because their `grid.lua` changed).
      - `@README.md`: a release note and a configuration example.
    - **Out of scope:**
      - `@Source/ChromeProfileSwitcher.spoon/selector.lua` and `@Source/ChromeProfileSwitcher.spoon/address.lua` (no changes: quick mode doesn't use the selector).
      - Window finding and activation in `@Source/ChromeProfileSwitcher.spoon/windows.lua`, and title matching in `@Source/ChromeProfileSwitcher.spoon/matcher.lua`.
      - Global hotkeys per profile (keys that work without opening the popup), and quick keys for AppLauncherSwitcher or AppWindowSwitcher.
      - Keys other than `a`–`z` / `0`–`9` (function keys, punctuation, modifiers).

  - **Implementation Tasks:**
    - [x] **Investigate:** Read `show()`, `_onKey`, `_onBack`, `_choose` and `_close` in `@Source/ChromeProfileSwitcher.spoon/init.lua:378-512`. Read the tile-letter drawing in `@Source/ChromeProfileSwitcher.spoon/grid.lua:233-246` and `paintCell` (`:281-295`). Confirm that `windows.findWindow` (`@Source/ChromeProfileSwitcher.spoon/windows.lua:38`) uses the list it is given for title matching.
      - *Read init.lua `show()` (:416), `_onKey` (:487), `_onBack` (:502), `_choose` (:511), `_close` (:526); grid.lua tag drawing (:236-246) and `paintCell` (:281). Confirmed `windows.findWindow` passes its `profiles` argument straight to `matcher.profileForTitle`, so the full list must be passed in quick mode.*
    - [x] **Implement:** Create `@Source/ChromeProfileSwitcher.spoon/quickkeys.lua`, a pure module modelled on the style of `@Source/ChromeProfileSwitcher.spoon/selector.lua`:
      - `Q.normalizeKey(k)`: returns the lower-case key for a one-character string in `[a-zA-Z0-9]`, else `nil`.
      - `Q.validate(entries)`: checks the shape only (no profiles needed). It returns `cleaned, warnings`. It warns for: `profileKeys` not a table; an entry that isn't a table; a missing or empty `name`; an invalid `key`; a duplicate key; a duplicate name. Bad entries are dropped. Used by `_validateConfig()`.
      - `Q.resolve(entries, list)`: returns `quickList, keyToIndex, warnings`. It runs `validate`, then matches each entry to a profile in `list` (from `profiles.parse`): by `displayName` first, then by `dir` (design decision 2). Unmatched names get a warning such as `profileKeys: no Chrome profile named 'X'; left off the grid`. When several profiles share a display name, it warns. `quickList` holds **shallow copies** of the matched profiles with a `keyLabel = key:upper()` field added, in entry order. `keyToIndex` maps each lower-case key to its index in `quickList`.
      - `Q.keyAction(keyToIndex, ch)`: returns `{ action = "select", index = i }` or `{ action = "invalid" }`. Mirrors `selector:key` so `_onKey` stays uniform.
      - *Created `quickkeys.lua` with `normalizeKey`, `validate`, `resolve` (display name first, then dir; for a shared display name, the first in natural dir order; a second entry that reaches the same profile is skipped with a warning) and `keyAction`. No Hammerspoon dependencies.*
    - [x] **Implement:** In `@Source/ChromeProfileSwitcher.spoon/grid.lua`, inside the per-item loop (around `:244`): when `p.keyLabel` is a non-empty string, call `tag("colTag", p.keyLabel, …)` and skip the `rowTag` element. Record `self.hasRowTag[i]` and make `paintCell` (`:288-289`) set `rowTag` only when that tag exists. Document `keyLabel` in the `G.new` item comment (`:83-90`). Without `keyLabel`, the elements and the output must stay exactly as they are today. Then run `make sync-shared` and `make check-shared`.
      - *Added the optional `keyLabel` item field: drawn as `colTag`, no `rowTag`; `self.hasRowTag[i]` guards `paintCell`; documented in the `G.new` comment. Without `keyLabel` the elements are unchanged. Ran `make sync-shared` and `make check-shared` (in sync).*
    - [x] **Implement:** In `@Source/ChromeProfileSwitcher.spoon/init.lua`:
      - Load the module: `local quickkeys = dofile(hs.spoons.resourcePath("quickkeys.lua"))`.
      - After `hidden` (around `:87`), add the documented variable. Follow the `--- ChromeProfileSwitcher.<name>` / `--- Variable` style, and include the example from design decision 1, the key rules, the "missing names are left off" behaviour, and that `order` is ignored and `hidden`/`colors` still apply. Set `obj.profileKeys = {}`.
      - `_validateConfig()`: add `profileKeys` to the table type checks (`:270`). Append `quickkeys.validate(self.profileKeys)` warnings. In section 3, where `Local State` is readable, run `quickkeys.resolve` against the parsed list and append its "no Chrome profile named" warnings.
      - `show()`: after `_loadProfiles()`, if `tableOr(self.profileKeys)` is non-empty, call `quickkeys.resolve`, route its warnings through `_warnOnce`, and if `#quickList > 0` enter quick mode. Set `self._allProfiles = list`, `self._profiles = quickList` and `self._keyMap = keyToIndex`, and set `self._sel = nil`. Build the grid from `quickList` (the `grid.new` call is otherwise unchanged; clicks still use `onSelect(i)`). If nothing resolves, warn once and continue with the normal path. In quick mode, also bind `0`–`9` on the modal (letters are already bound).
      - `_onKey(ch)`: in quick mode (`self._keyMap`), use `quickkeys.keyAction`. `select` → `_choose(index)`; else `_grid:flash()` and `_restartTimer()`. Keep the existing selector path for normal mode. Relax the `not self._sel` guard so quick mode isn't rejected.
      - `_onBack()`: return early in quick mode.
      - `_choose(i)`: pass `self._allProfiles or list` (the **full** list) to `windows.activate`, so title matching still sees every profile.
      - `_close()`: also clear `self._keyMap` and `self._allProfiles`.
      - Update the `show()` doc comment (`:356-376`) to describe quick mode. Bump `obj.version` to `"1.2.0"`.
      - *Wired in `quickkeys`, documented `obj.profileKeys = {}`, and added `profileKeys` to the table check, the `validate` warnings and the Local State `resolve` warnings (without repeating the validate ones). Quick mode is in `show()`: `_allProfiles`/`_keyMap`, no selector, digits 0-9 bound, falls back to the normal grid with a warning when nothing resolves. Also changed `_onKey`, `_onBack` (a no-op in quick mode), `_choose` (passes the full list to `windows.activate`) and `_close`. Updated the module, `show()` and `printProfiles()` docs, and bumped the version to 1.2.0. The 'first N of M' warning now counts the list that is actually shown.*
    - [x] **Test:** Add `@Source/ChromeProfileSwitcher.spoon/spec/quickkeys_spec.lua` (run with `make test`, see `@Source/ChromeProfileSwitcher.spoon/.busted`). Cover:
      - `normalizeKey`: `"w"`, `"W"` → `"w"`; `"3"`; rejects `""`, `"ab"`, `"!"`, `nil`, numbers.
      - `validate`: a non-table; entries with a missing or empty name; a bad key; a duplicate key (the first wins); a duplicate name; a valid list passes unchanged with no warnings.
      - `resolve`: entry order is kept; matches by display name; falls back to a dir; a missing name is left off with a warning; duplicate display names warn and use the first; `keyLabel` is upper-cased; `keyToIndex` indexes into `quickList`; the input profiles are not mutated; nothing resolves → an empty `quickList`.
      - `keyAction`: a bound key (case-insensitive) → select; an unbound key → invalid.
      - Run the existing `address_spec`, `selector_spec` and `matcher_spec` to confirm that nothing regressed.
      - *Added `spec/quickkeys_spec.lua` (24 tests, covering every listed case plus a dir-vs-name precedence case and a same-profile-twice case). `make test`: 61 successes / 0 failures, including the existing address, selector and matcher specs.*
    - [x] **Implement:** Regenerate the docs and packages: the Spoon's `docs.json` (as in the previous tickets, see `@plans/completed/implementation-plan-add-preferred-monitor.md`), then `@build_docs.sh` for `@docs/`, then `make` (which runs `check-shared`) to rebuild `@Spoons/ChromeProfileSwitcher.spoon.zip`, `@Spoons/AppLauncherSwitcher.spoon.zip` and `@Spoons/AppWindowSwitcher.spoon.zip`.
      - *Running `build_docs.sh` with a fresh Hammerspoon checkout was blocked by the permission policy. As in the previous ticket, regenerated the Spoon's `docs.json` with a script that mirrors `build_docs.py` and reproduces the committed `docs.json` byte-for-byte from the old `init.lua`. `docs/*.html`, `docs/docs.json` and `docs/docs_index.json` are NOT regenerated: run `./build_docs.sh` locally (a sparse `./hammerspoon` checkout, which is gitignored, is now present). `make` rebuilt the Chrome zip; the AppLauncher and AppWindow zips needed `make -B` because make tracks directory mtimes. The `grid.lua`/`init.lua` in each zip match `Source/`.*
    - [x] **Implement:** Update `@README.md`. Add a **ChromeProfileSwitcher 1.2** release note next to the 1.1 note (around `:31`) and a short `profileKeys` example. Mention `printProfiles()` for finding names.
      - *Added a one-line pointer in the Grid switchers intro, plus a ChromeProfileSwitcher 1.2 upgrade note with a `profileKeys` example and a `printProfiles()` hint.*
    - [ ] **Verify** (manually in Hammerspoon, reload after copying the Spoon):
      - With `profileKeys` unset: the popup and two-key selection are unchanged (A–D columns, row letters, Delete, flash on an invalid key).
      - With 3 valid entries: only those 3 tiles show, in the listed order, each showing its key on the left with no row letter. Pressing a key (with or without Shift) activates that profile at once. A digit key works. An unbound key flashes. Delete does nothing. Esc, the hotkey again, the timeout and a click still work.
      - With one misspelled name: that tile is missing, and the Hammerspoon Console shows one warning (not one per popup).
      - With all names wrong: the normal grid shows, with a warning.
      - A duplicate key or an invalid key logs a warning on `start()`.
      - Two profiles whose names overlap (e.g. "AWS" and "Prod AWS"), with only "AWS" listed: pressing its key brings forward an "AWS" window, not a "Prod AWS" window (the full list is passed to `windows.activate`).
      - AppLauncherSwitcher and AppWindowSwitcher popups look the same as before; `make check-shared` passes.
      - *BLOCKED (needs a person): these checks run in a live Hammerspoon with real Chrome profiles, which this session can't drive (no `hs` CLI). Automated checks passed: busted 61/0, `luac -p` on every module, `make check-shared`, and the zip contents match `Source/`.*
