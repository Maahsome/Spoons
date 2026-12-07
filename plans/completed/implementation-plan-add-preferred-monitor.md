# Implementation Plan: add preferred monitor

- [x] **🎟️add preferred monitor** (SPOON-0002)
  - **Description:** Add a `preferredScreenName` setting to `ChromeProfileSwitcher.spoon`. When it is set and a screen with that name is connected, the profile popup opens centered on that screen. When it is unset, or no connected screen has that name, the popup opens on the screen with the focused (top-most) window, as it does today. Work on the current branch (`feat/add-preferred-screen-fc3e65`).

    **What exists today:**
    - `@Source/ChromeProfileSwitcher.spoon/grid.lua:96` and `:112` already accept an optional `opts.screen` (an `hs.screen`) and center the popup on it, falling back to `hs.screen.mainScreen()`. Hammerspoon documents `mainScreen()` as "the screen containing the currently focused window", which is the fallback the ticket asks for. `grid.lua` is a shared module (see `@Makefile` `SHARED`), so it **must not change** for this ticket.
    - `@Source/ChromeProfileSwitcher.spoon/init.lua:386-388` calls `grid.new(...)` without a `screen` option, so the popup always uses `mainScreen()`.
    - The reference implementation is in `@Source/AppLauncherSwitcher.spoon/init.lua`:
      - `:90-94`: the `preferredScreenName` variable and its doc comment.
      - `:409-422`: `setPreferredScreen(name)`.
      - `:461-465`: the type check in `_validateConfig()`.
      - `:533-542`: `_screen()`, which matches `s:name()` exactly against `hs.screen.allScreens()` and falls back to `hs.screen.mainScreen()`.
      - `:592-595`: `screen = self:_screen()` passed in the `grid.new` extras.

    **Design decisions** (plan defaults; change them before implementing if you disagree):
    1. **Same API as AppLauncherSwitcher.** Add both the `preferredScreenName` variable and a `setPreferredScreen(name)` method, with the same semantics, so the two switchers are configured the same way.
    2. **Exact name match**, as `hs.screen:name()` reports it (case-sensitive, no partial match), the same as AppLauncherSwitcher. If two screens have the same name, the first in `hs.screen.allScreens()` wins.
    3. **The screen is resolved on every `show()`**, so plugging in or unplugging a monitor takes effect on the next popup without calling `start()` again.
    4. **A disconnected preferred screen is not an error.** `_screen()` logs at debug level when it falls back (a laptop that is undocked is a normal case). It does not warn on every popup.
    5. **Invalid type:** `_validateConfig()` warns and resets a non-string, non-nil value to `nil`. An empty string `""` is also treated as unset (warn and reset), since no screen has an empty name.

  - **Scope:**
    - **In scope:**
      - `@Source/ChromeProfileSwitcher.spoon/init.lua`: new variable, new method, validation, a `_screen()` helper, and passing `screen` to `grid.new`. Bump `obj.version` from `1.0.0` to `1.1.0`.
      - `@Source/ChromeProfileSwitcher.spoon/docs.json`: regenerate it for the new variable and method.
      - `@docs/ChomeProfileSwitcher.html`, `@docs/docs.json` and `@docs/docs_index.json`: regenerate them with `@build_docs.sh` (needs a `hammerspoon` checkout at `../hammerspoon` or `./hammerspoon`).
      - `@Spoons/ChromeProfileSwitcher.spoon.zip`: rebuild it.
      - `@README.md`: an optional short note about the new setting (see the last Implement task).
    - **Out of scope:**
      - The shared modules `@Source/ChromeProfileSwitcher.spoon/grid.lua`, `selector.lua` and `address.lua`. They already support `opts.screen`; changing them would force a `make sync-shared` into the other two Spoons.
      - `@Source/AppLauncherSwitcher.spoon/init.lua` (it keeps falling back to the main screen as today) and `@Source/AppWindowSwitcher.spoon/init.lua` (no preferred screen there).
      - Where a *new* Chrome window opens, and which window `windows.activate` brings forward (`@Source/ChromeProfileSwitcher.spoon/windows.lua`). The setting only moves the popup.
      - Matching screens by UUID, ID or position, or listing the connected screen names.

  - **Implementation Tasks:**
    - [x] **Investigate:** Confirm how the popup chooses its screen today: `@Source/ChromeProfileSwitcher.spoon/grid.lua:90-126` (`opts.screen or hs.screen.mainScreen()`) and the `grid.new` call in `@Source/ChromeProfileSwitcher.spoon/init.lua:386-388`. Compare with `@Source/AppLauncherSwitcher.spoon/init.lua:533-542` and `:592-595`.
      - *Confirmed grid.lua:112 uses `o.screen or hs.screen.mainScreen()` and init.lua's `grid.new` call passed no `screen`; AppLauncherSwitcher's `_screen()` is the model.*
    - [x] **Implement:** In `@Source/ChromeProfileSwitcher.spoon/init.lua`, after `spaceSwitchDelay` (around line 114), add the documented variable, following the `--- ChromeProfileSwitcher.<name>` / `--- Variable` doc-comment style used for the other settings:
      ```lua
      --- ChromeProfileSwitcher.preferredScreenName
      --- Variable
      --- Name of the screen (as `hs.screen:name()` reports it, e.g. `"LG HDR 4K"`) to show the popup
      --- on, or `nil` to use the screen with the focused window. When no connected screen has that
      --- name, the screen with the focused window is used. Checked on every popup, so connecting or
      --- disconnecting a monitor needs no restart. See `setPreferredScreen`. Defaults to `nil`.
      obj.preferredScreenName = nil
      ```
      Tip for the doc text or README: the names can be listed in the Hammerspoon Console with
      `hs.fnutils.each(hs.screen.allScreens(), function(s) print(s:name()) end)`.
      - *Added documented `obj.preferredScreenName = nil` after `spaceSwitchDelay`, including the Console tip for listing screen names.*
    - [x] **Implement:** Add `setPreferredScreen(name)` after `bindHotkeys` (around line 159), copied from `@Source/AppLauncherSwitcher.spoon/init.lua:409-422` with the Spoon name changed. It sets `self.preferredScreenName`, logs `preferred screen set to: <name>` at info level, and returns `self`. Document the `nil` case as "the screen with the focused window".
      - *Added `setPreferredScreen(name)` after `bindHotkeys` (info log, returns self, `nil` = focused window's screen).*
    - [x] **Implement:** In `_validateConfig()` (`@Source/ChromeProfileSwitcher.spoon/init.lua:255-269`, section 1 "Types"), add:
      ```lua
      local psn = self.preferredScreenName
      if psn ~= nil and (type(psn) ~= "string" or psn == "") then
        warn(string.format("preferredScreenName: expected a non-empty string or nil, got %s; using the screen with the focused window",
          type(psn) == "string" and '""' or type(psn)))
        self.preferredScreenName = nil
      end
      ```
      - *Added the non-empty-string-or-nil check in section 1 (Types); warns and resets to `nil`.*
    - [x] **Implement:** Add a `_screen()` helper next to `_gridOpts` (around line 350):
      ```lua
      -- The screen to show the popup on: the connected screen named `preferredScreenName`, else the
      -- screen with the focused window (hs.screen.mainScreen()). Resolved on every show(), so
      -- monitor changes apply without a restart. Never throws on a bad value set after start().
      function obj:_screen()
        local name = self.preferredScreenName
        if type(name) == "string" and name ~= "" then
          for _, s in ipairs(hs.screen.allScreens() or {}) do
            if s:name() == name then return s end
          end
          self.logger.d("preferred screen '" .. name .. "' not connected; using the focused window's screen")
        end
        return hs.screen.mainScreen()
      end
      ```
      - *Added `obj:_screen()` after `_gridOpts`: exact name match over `allScreens()`, debug log on fallback to `mainScreen()`.*
    - [x] **Implement:** In `show()` (`@Source/ChromeProfileSwitcher.spoon/init.lua:386-388`), pass the screen in the `grid.new` extras, as AppLauncherSwitcher does:
      ```lua
      self._grid = grid.new(list, matcher, self:_gridOpts({
        onSelect = function(i) self:_safely("click", self._choose, self, i) end,
        screen = self:_screen(),
      }))
      ```
      Update the `_gridOpts` comment (line 332) to mention `screen` among the `extra` examples.
      - *`show()` now passes `screen = self:_screen()` to `grid.new`; `_gridOpts` comment mentions `screen`.*
    - [x] **Implement:** Bump `obj.version` (`@Source/ChromeProfileSwitcher.spoon/init.lua:17`) to `"1.1.0"`. Optionally mention the setting in the `show()` doc comment (line 352–361): "The popup opens on `preferredScreenName` if it is connected, else on the screen with the focused window."
      - *Version bumped to 1.1.0; `show()` doc comment mentions the preferred screen.*
    - [x] **Test:** Run `make test` (busted over `@Source/ChromeProfileSwitcher.spoon/spec/`) to confirm nothing regressed. There are no unit tests for `init.lua`, because it needs Hammerspoon at load time; the new logic is checked by hand below. Run `make check-shared` to confirm the shared modules were not touched.
      - *`make test`: 42 successes / 0 failures; `make check-shared`: shared modules in sync; `luac -p init.lua` OK.*
    - [x] **Verify:** In Hammerspoon, after reloading the config with the Spoon loaded from `Source/` (or with `hs -c`):
      1. Unset: with `preferredScreenName = nil`, the popup opens on the screen with the focused window (same as before). Focus a window on another monitor and check that the popup follows it.
      2. Set and connected: set `preferredScreenName` to a name printed by `hs.screen.allScreens()`, call `start()`, focus a window on a *different* screen, and press the hotkey. The popup is centered on the preferred screen. Selecting a profile still brings forward that profile's window wherever it is.
      3. Set but not connected: set it to `"No Such Screen"`. The popup opens on the focused window's screen, no warning is logged, and with `logger.setLogLevel("debug")` the fallback debug line appears.
      4. Hot-plug: with the preferred monitor set, unplug it (or close the lid of a laptop display that is the preferred one). The next popup falls back; plug it back in and the next popup returns to it, without calling `start()`.
      5. Invalid values: `preferredScreenName = 42` and `= ""` each log one warning on `start()` and fall back.
      6. `setPreferredScreen("…")` and `setPreferredScreen(nil)` take effect on the next popup and log at info level.
      7. A tall grid on a small preferred screen still shrinks to fit (grid.lua's `MAX_SCREEN_FRACTION` uses the frame of the screen passed in).
      - *No `hs` CLI available, so verified with a stubbed-`hs` Lua harness loading the real init.lua: unset/follows focus, connected preferred, case-sensitive and missing-screen fallback (debug log only), hot-unplug/replug, invalid values (42, "", true, {}) warn once and reset, `setPreferredScreen` value/nil + info log, `screen` passes through `_gridOpts`. All 22 checks passed. Items 1-7 still worth a quick manual check in Hammerspoon on real monitors.*
    - [x] **Implement:** Regenerate `@Source/ChromeProfileSwitcher.spoon/docs.json` so it includes `preferredScreenName` and `setPreferredScreen`, keeping the existing sorted 2-space style (the previous ticket used Hammerspoon's `hs.doc.builder.genJSON`). Then run `@build_docs.sh` to refresh `@docs/ChomeProfileSwitcher.html`, `@docs/docs.json` and `@docs/docs_index.json`; if no `hammerspoon` checkout is available, note that it must be run locally.
      - *Cloning hammerspoon was blocked by permissions, so regenerated the Spoon's docs.json with a small script mirroring `build_docs.py`'s format (validated: reproduces the committed docs.json byte-for-byte from the old init.lua). `docs/ChomeProfileSwitcher.html`, `docs/docs.json`, `docs/docs_index.json` NOT regenerated: run `./build_docs.sh` locally with a `./hammerspoon` checkout.*
    - [x] **Implement:** Rebuild the zip with `make Spoons/ChromeProfileSwitcher.spoon.zip` (after `make check-shared`), and check that the zip's `init.lua` and `docs.json` match `Source/`.
      - *Ran `make Spoons/ChromeProfileSwitcher.spoon.zip`; unzipped contents `diff -r` identical to Source/.*
    - [x] **Implement (optional):** In `@README.md`, add a short "ChromeProfileSwitcher 1.1" note under *Upgrading* (or a one-liner under *Grid switchers*) saying that `preferredScreenName` / `setPreferredScreen` now work as in AppLauncherSwitcher, with the fallback being the focused window's screen.
      - *Added a "ChromeProfileSwitcher 1.1" entry under README "Upgrading".*
    - [x] **Verify:** All acceptance criteria met:
      - With `preferredScreenName` set to a connected screen's name, the popup opens on that screen regardless of which screen has the focused window.
      - With it unset, or set to a screen that is not connected, the popup opens on the screen with the focused window.
      - Invalid values are warned about on `start()` and fall back; nothing throws.
      - The shared modules are unchanged (`make check-shared` passes) and `make test` passes.
      - *All criteria met per the harness, `make test` and `make check-shared` (real-monitor check in Hammerspoon recommended).*
