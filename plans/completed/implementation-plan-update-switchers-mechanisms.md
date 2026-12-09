# Implementation Plan: update switchers mechanisms

- [ ] **🎟️update switchers mechanisms** (SPOON-0001)
  - **Description:** `ChromeProfileSwitcher.spoon` is the newest grid switcher and has the most solid popup and keyboard handling. Bring the same popup and keyboard behaviour to the two older switchers, `AppLauncherSwitcher.spoon` and `AppWindowSwitcher.spoon`. Each switcher keeps its own data source (Dock and running apps; the focused app's windows) and its own activation logic. Only the popup, key handling and lifecycle are replaced.

    Note: the ticket says `@Sources/...`, but the folder is `Source/`.

    **Popup and keyboard behaviour to adopt** (from `@Source/ChromeProfileSwitcher.spoon/init.lua`, `@Source/ChromeProfileSwitcher.spoon/grid.lua`, `@Source/ChromeProfileSwitcher.spoon/selector.lua`, `@Source/ChromeProfileSwitcher.spoon/matcher.lua`):
    | Concern | ChromeProfileSwitcher (target) | AppLauncherSwitcher (today) | AppWindowSwitcher (today) |
    |---|---|---|---|
    | Key capture | `hs.hotkey.modal` that binds a–z and Shift+a–z (case-insensitive). Only those keys are captured. | Global `hs.eventtap` keyDown. Every key goes through Lua and keys it doesn't use pass through. | Global `hs.eventtap` that uses `hs.keycodes.map` |
    | Cancel | Esc, the hotkey again (toggles), switching apps, an idle `timeout` | `Q` only. The hotkey again is ignored. | `Q` only |
    | Back | Delete returns to choosing a column | none | none |
    | Invalid key | Background flashes `flashColor`, state is unchanged | Passes the key through silently | Passes the key through silently |
    | Column highlight | Dims other cells' alpha to `dimAlpha` and draws a column outline. Element indices never shift. | Removes the letter elements and animates overlay rectangles with a timer | Redraws the whole grid, then `hs.canvas.transition` by hard-coded index math |
    | Mouse | Click a cell to select it (deferred `onSelect`) | none | none |
    | Errors | `_safely` xpcall boundary, idempotent and failure-isolated `_close()`, alert on internal error | none. An error can leave the eventtap running. | none |
    | Layout | Cells of fixed size; the popup sizes to its content and shrinks when tall; letters on each tile with a shadow halo | 66%×80% of the screen with a fixed 10×10 grid | 2/3 of the screen width and a fixed 620 px height, a fixed 3×5 grid (15 windows at most) |
    | Config | Documented `obj.*` variables, `_validateConfig()` on `start()`, `defaultHotkeys` and `bindHotkeys` | `bindHotKeys` (non-standard casing), `fadeDuration`, `dimAlpha`, `setPreferredScreen` | `obj.hotkey` and `bindHotkey()` |

  - **Design decisions** (3 and 5 confirmed by the user on 2026-12-04; 1, 2 and 4 are the plan's defaults):
    1. **Shared modules are copied into each Spoon.** Every Spoon ships as its own zip (`@Makefile`), so the two older Spoons can't `dofile` code from the Chrome Spoon. First generalize the modules in the Chrome Spoon without changing its behaviour. Then copy them **byte-identical** into both older Spoons, and add a `make check-shared` target that fails when the copies drift.
    2. **Split `matcher.lua`.** Move the grid-addressing half (`letter`, `number`, `rowCount`, `indexToAddress`, `addressToIndex`, `textColorFor`) into a new generic module, `address.lua`. Configure it per Spoon with `address.new{ columns = N, maxRows = M }`. The Chrome title matching (`profileForTitle`, `isDevTools`, `titleInfix`) stays in the Chrome Spoon's `matcher.lua`, which re-exports a 4-column `address` instance so its existing call sites keep working.
    3. **✅ Decided (2026-12-04): every switcher fills row by row.** ChromeProfileSwitcher and AppLauncherSwitcher already do. AppWindowSwitcher fills column by column today (`gridIndex`: `(col-1)*#rows + row`) and switches to row by row, so a given window may get a different letter pair than before. `address.lua` needs only row-major support: no `fill` option and no `columnHasCells` helper.
    4. **Backward-compatible public API.** AppLauncherSwitcher keeps `showGrid`, `setPreferredScreen` and `bindHotKeys`; `bindHotKeys` becomes an alias for the new standard `bindHotkeys`. AppWindowSwitcher keeps `showWindowChooser`, `obj.hotkey` and `bindHotkey()` as aliases over `show` and `bindHotkeys`. `fadeDuration` becomes a no-op and logs a deprecation warning in `_validateConfig()`; `dimAlpha` maps to `grid.dimAlpha`.
    5. **✅ Decided (2026-12-04): Esc closes the popup in every switcher; `Q` no longer does.** `Q` becomes an ordinary letter key (a column or row letter, or an invalid key that flashes).

  - **Scope:**
    - **In scope:**
      - `@Source/AppLauncherSwitcher.spoon/init.lua`: rewrite the UI and keyboard layer on top of the shared modules. Keep `getDockApps`, the running-apps window filter, `launchOrActivate` and the preferred screen.
      - `@Source/AppWindowSwitcher.spoon/init.lua`: rewrite the UI and keyboard layer. Keep how windows are gathered and sorted, and the focus/raise activation.
      - New vendored files in both Spoons: `grid.lua`, `selector.lua`, `address.lua`.
      - Generalizing (without changing behaviour) `@Source/ChromeProfileSwitcher.spoon/grid.lua`, `@Source/ChromeProfileSwitcher.spoon/selector.lua` and `@Source/ChromeProfileSwitcher.spoon/matcher.lua`, plus the new `address.lua`.
      - `@Makefile` (the `check-shared` target), regenerated `docs.json` for each Spoon, `@docs/` via `@build_docs.sh`, and rebuilt `@Spoons/AppLauncherSwitcher.spoon.zip` and `@Spoons/AppWindowSwitcher.spoon.zip`.
      - busted unit tests for the pure modules (`address.lua`, `selector.lua`).
    - **Out of scope:**
      - Chrome-specific behaviour in `@Source/ChromeProfileSwitcher.spoon/profiles.lua` and `@Source/ChromeProfileSwitcher.spoon/windows.lua`, including tracking windows across Spaces.
      - How AppLauncherSwitcher discovers apps (the Dock plist cache and the running-app filter rules) and its launch logic.
      - Which windows AppWindowSwitcher lists (`app:allWindows()` for the focused app) and how they are sorted.
      - `PasteLibrary.spoon` and the other Spoons.
      - Packaging and publishing scripts other than adding the `make` target.

  - **Implementation Tasks:**

    **Phase 1: Generalize the shared modules in ChromeProfileSwitcher (no behaviour change)**
    - [x] **Investigate:** Read `@Source/ChromeProfileSwitcher.spoon/grid.lua` for the hard-coded assumptions: `matcher.COLUMNS`, `p.displayName` / `p.color`, no icon, no header. Read `@Source/ChromeProfileSwitcher.spoon/selector.lua`, which uses `m.COLUMNS`, `m.number` and `m.addressToIndex`.
      - *Confirmed the hard-coded assumptions: grid.lua reads matcher.COLUMNS/MAX_ROWS, p.displayName/p.color and hs.screen.mainScreen(), and has no icon or header; selector.lua only needs m.COLUMNS, m.number and m.addressToIndex.*
    - [x] **Implement:** Create `Source/ChromeProfileSwitcher.spoon/address.lua`:
      - `address.new{ columns, maxRows }` returns a table with `COLUMNS`, `MAX_ROWS`, `letter`, `number`, `rowCount`, `indexToAddress`, `addressToIndex` and `textColorFor`.
      - It has no Hammerspoon dependencies. Move the code verbatim from `@Source/ChromeProfileSwitcher.spoon/matcher.lua` (lines 43–93) and replace the module constants with instance fields.
      - Add a guard: `columns * maxRows` must be at most 26×26, and `columns` and `maxRows` must each be at most 26, because each is addressed by a single letter.
      - *Added address.lua: address.new{columns, maxRows} returns an instance with the verbatim matcher code (constants turned into instance fields); it throws unless each size is an integer from 1 to 26 (and so columns*maxRows <= 676).*
    - [x] **Implement:** Change `@Source/ChromeProfileSwitcher.spoon/matcher.lua` to keep only the title-matching functions. Add `local A = dofile(hs.spoons.resourcePath("address.lua"))` and copy the fields of a 4×26 instance onto `M`, so `matcher.COLUMNS` and the other existing callers in `init.lua`, `grid.lua`, `selector.lua` and `windows.lua` keep working. `matcher.lua` must stay loadable under busted, so pass the address module in or fall back to `require` when `hs` is nil.
      - *matcher.lua now keeps only the title matching, loads address.lua with dofile under Hammerspoon or require() when hs is nil, and copies a 4x26 instance onto M. Added a .busted config (lpath ./?.lua) so specs can require the modules.*
    - [x] **Implement:** Generalize `@Source/ChromeProfileSwitcher.spoon/grid.lua`. Every new option defaults so the Chrome popup looks exactly the same:
      - Items may carry an optional `icon` (an `hs.image`). When it is present, draw an `image` element centered in the top part of the cell (`iconSize`, a new default such as 32) and move the label to the bottom (`labelPosition = "bottom"` when any item has an icon).
      - Add an optional `opts.header = { text =, icon = }`: a header strip above the grid (`headerHeight`, a new default) that shifts `rowY` and the column outline frames down. AppWindowSwitcher uses it for the app icon and name.
      - Add an optional `opts.screen` (an `hs.screen`) in place of `hs.screen.mainScreen()`, so AppLauncherSwitcher's `preferredScreenName` keeps working.
      - Add optional item fields `badge` (a boolean) and `opts.badgeColor`, which draw a thin inner tint rectangle. This replaces AppLauncherSwitcher's blue "running" tint.
      - Add every new key to `G.defaults`, so `_validateConfig`'s unknown-key check in `@Source/ChromeProfileSwitcher.spoon/init.lua:296-310` accepts them.
      - Make sure `highlightColumn` / `clearHighlight` also dim and restore the icon (`imageAlpha`) and the badge.
      - *grid.lua gained item icon/badge, opts.header, opts.screen and the defaults iconSize, badgeColor, headerHeight, headerFontSize; icon tiles put the letters at the top and the label at the bottom; paintCell() dims/restores icon imageAlpha and scales the badge alpha. Added badgeColor to the Chrome GRID_COLOR_KEYS. A side-by-side build in Hammerspoon of the original and new grid.lua (1 to 110 profiles) gave identical frames and canvas elements.*
    - [x] **Implement:** Change `@Source/ChromeProfileSwitcher.spoon/selector.lua` only as far as it has to change: it should still take any object with `COLUMNS`, `number` and `addressToIndex`. Row-major is decided (decision 3), so the `n <= count` column check stays as it is.
      - *Comment-only changes (items instead of profiles, accepts any address instance); logic untouched.*
    - [x] **Test:** Add `Source/ChromeProfileSwitcher.spoon/spec/address_spec.lua` and `spec/selector_spec.lua`, and run them with `busted` (it is at `/opt/homebrew/bin/busted`):
      - `address`: round-trips `indexToAddress` / `addressToIndex` for 4×26, 10×10 and 3×N; `addressToIndex` returns nil for empty trailing cells; `rowCount` clamps to `maxRows`.
      - `selector`: idle → column → select; an invalid column; an invalid row; `back()`; every key is invalid after `done`; a partial last row.
      - *Added spec/address_spec.lua, spec/selector_spec.lua and spec/matcher_spec.lua (checks matcher still loads without hs). busted: 42 successes, 0 failures.*
    - [x] **Verify:** Reload Hammerspoon. The Chrome popup should look and behave the same as before: column/row letters, highlight, flash, Delete, Esc, click, timeout. `spoon.ChromeProfileSwitcher:_validateConfig()` should report no new warnings.
      - *Loaded the worktree Spoon in the running Hammerspoon (via hs IPC, without touching ~/.hammerspoon) and drove it on timers: _validateConfig() 0 warnings; invalid key flashes; column A dims others to 0.35 and strokes the outline; Delete restores; click selects; hotkey toggles closed; idle timeout, Esc (real keystroke) and an app switch all close with no modal/timer/watcher left.*

    **Phase 2: Copy the modules and guard against drift**
    - [x] **Implement:** Copy `grid.lua`, `selector.lua` and `address.lua` from `Source/ChromeProfileSwitcher.spoon/` into `Source/AppLauncherSwitcher.spoon/` and `Source/AppWindowSwitcher.spoon/`, byte-identical. Add a header comment to each: `-- Shared with ChromeProfileSwitcher, AppLauncherSwitcher, AppWindowSwitcher. Edit in ChromeProfileSwitcher.spoon and run 'make sync-shared'.`
      - *Added the shared-module header comment to all three files in ChromeProfileSwitcher.spoon (so the copies stay byte-identical) and copied them into AppLauncherSwitcher.spoon and AppWindowSwitcher.spoon with make sync-shared.*
    - [x] **Implement:** In `@Makefile`, add a `SHARED := grid.lua selector.lua address.lua` variable and two targets:
      - `sync-shared` copies the files from the Chrome Spoon into the other two.
      - `check-shared` runs `cmp` on each copy and exits non-zero on a difference.
      - Make `all` depend on `check-shared`, so a zip with drifted copies is never built.
      - *Added SHARED/SHARED_SRC/SHARED_DEST, sync-shared, check-shared (cmp per copy, names each drifted or missing file, exits non-zero), a test target (busted in the Chrome Spoon), and all: check-shared $(SPOONS). Checked that a tampered copy fails check-shared and a re-sync passes.*

    **Phase 3: AppLauncherSwitcher**
    - [x] **Investigate:** In `@Source/AppLauncherSwitcher.spoon/init.lua`, separate what stays from what goes:
      - **Stays:** the data layer (lines 32–169: `getDockApps`, `launchOrActivate`, `refreshRunningApps`, the window filter) and the app-gathering and merging block at lines 227–250.
      - **Goes:** the UI at lines 182–429.
      - Also note the re-entrancy guards `_showInProgress` and `_activeCanvas`, which commit 23212cf added for opening lag. Keep the popup fast to open.
      - *Kept getDockApps (mtime cache), launchOrActivate, refreshRunningApps/scheduleRunningAppsRefresh and the merge block (now gatherApps). Commit 23212cf made opening fast through the Dock mtime cache and the background running-apps cache, both kept. The _showInProgress/_activeCanvas guards are replaced by the synchronous show() toggle on self._grid.*
    - [x] **Implement:** Add documented (`---`) configuration variables in the Chrome Spoon's style:
      - Add `obj.logger` (keep `obj._logger` as an alias), `obj.timeout = 10` and `obj.grid = {}` (overrides: `cellWidth`, `cellHeight`, `iconSize`, `addressColor`, …).
      - Add `obj.defaultHotkeys = { show = {...} }`.
      - Keep `obj.preferredScreenName` and `setPreferredScreen`.
      - Keep `obj.dimAlpha`, which feeds `grid.dimAlpha` when `grid.dimAlpha` is unset.
      - Keep `obj.fadeDuration`, deprecated and ignored with a one-time warning.
      - Choose defaults that look like today's popup: `cellWidth ≈ 110`, `cellHeight ≈ 96` and `iconSize ≈ 48` for a 10-column grid.
      - *Added logger (with _logger alias), timeout=10, grid={}, defaultHotkeys={show={{"ctrl","alt"},"a"}}, documented preferredScreenName, dimAlpha (feeds grid.dimAlpha unless grid.dimAlpha is set) and fadeDuration (nil by default; warns when set). Spoon grid defaults: cellWidth 110, cellHeight 96, iconSize 48, fontSize 12.*
    - [x] **Implement:** Load the shared modules with `dofile(hs.spoons.resourcePath(...))` and create `local addr = address.new{ columns = 10, maxRows = 10 }`.
      - Move the module-level side effects at lines 110–169 (creating the window filter, the first `refreshRunningApps()`, `subscribe`) into `start()`, and unsubscribe in `stop()`.
      - Make `init()` side-effect free. To keep existing configs that never call `start()` working, `show()` lazily calls `start()` if the Spoon was never started.
      - *Loads grid/selector/address via dofile(hs.spoons.resourcePath(...)), addr = address.new{columns=10, maxRows=10}. The window filter, first refresh and subscribe moved into start() (startRunningAppsTracking); stop() unsubscribes and stops the refresh timer. init() only sets _started=false; show() calls start() when not started.*
    - [x] **Implement:** Port the lifecycle and key handling from `@Source/ChromeProfileSwitcher.spoon/init.lua` (lines 199–211 and 352–501) into AppLauncherSwitcher:
      - `_safely`
      - `show()`, which toggles the popup when it is already open. Also replace the `showGrid` body with a call to `self:show()`.
      - The modal binds a–z, Shift+a–z, Esc and Delete.
      - The application watcher closes the popup and ignores Hammerspoon's own activation.
      - `_restartTimer`, `_onKey`, `_onBack`
      - `_choose(i)`: run `_close()` **first**, then `launchOrActivate(apps[i])`.
      - `_close()`, idempotent with a `pcall` per step.
      - Build the items as `{ displayName = app.text, icon = app.image, badge = runningBundleIDs[bundleID] }`. Pass `opts.screen` for the preferred screen.
      - Remove the `hs.eventtap`, `animateFade`, `fadeUnselectedColumns` and the element-removal code.
      - *Ported _safely, show() (toggles; showGrid calls it), the a-z/Shift/Esc/Delete modal, the app watcher ignoring Hammerspoon, _restartTimer, _onKey, _onBack, _choose (closes first, then launchOrActivate), the failure-isolated _close(). Items carry displayName/icon/badge; opts.screen comes from _screen(). Removed the eventtap, animateFade, fadeUnselectedColumns and element removal. Added a _gatherApps method so tests can feed fake apps.*
    - [x] **Implement:** Add `_validateConfig()`, covering the table, number and `grid` key checks from `@Source/ChromeProfileSwitcher.spoon/init.lua:250-320` minus the Chrome checks. Call it from `start()`.
      - *Checks grid type, preferredScreenName type, timeout > 0, dimAlpha in 0..1, deprecated fadeDuration, and grid keys (unknown, colors via a local parseColor for "#RRGGBB"/"#RGB"/tables, numbers >= 0); resets bad values, logs each once. Called from start().*
    - [x] **Implement:** Make `bindHotkeys(mapping)` the standard method, with `show` as the action name. Alias `obj.bindHotKeys = function(self, m) ... end`: it maps the legacy `showGrid` key to `show` and logs a deprecation message once.
      - *bindHotkeys(mapping) binds show (defaultHotkeys when nil). bindHotKeys maps showGrid to show, logs the deprecation once, and also start()s the Spoon when needed, so legacy configs (which never call start()) keep a warm running-apps cache like 1.x.*
    - [x] **Implement:** Bump `obj.version` to `"2.0"`, because the cancel key changes from Q to Esc and a lifecycle call (`start()`) is added. Rewrite the module doc block at lines 4–7 to describe the keys: column then row, Delete, Esc, click, and the timeout.
      - *version 2.0; rewrote the module doc block (keys, lifecycle and an Upgrading-from-1.x note).*
    - [x] **Test:** Hammerspoon console checks:
      - Run `hs.reload()` with an existing config that calls `bindHotKeys{showGrid=...}`. The popup should open and no errors should appear.
      - Typing a column then a row launches or activates the app.
      - Typing the same letter twice selects that column and row.
      - Delete goes back, Esc closes, and an invalid letter flashes.
      - Clicking a tile selects it.
      - Switching apps closes the popup, and so does the timeout.
      - Pressing the hotkey while the popup is open closes it.
      - A Dock with more than 100 apps is capped and logs a warning once.
      - After the popup closes, no stray modal is left. Check that typing in another app still works.
      - *Drove the worktree Spoon in the live Hammerspoon: legacy bindHotKeys{showGrid=...} + setPreferredScreen with no start() works (one deprecation warning); column then row and the same letter twice select; Q is an ordinary (invalid-column) letter; z flashes; Delete restores; click selects; the real hotkey opens and toggles closed; idle timeout, Esc and an app switch close; 130 fake apps show 100 and warn once; an error in a key handler closes the popup and is logged; no bare-letter hotkeys stay enabled after close.*
    - [x] **Verify:** The popup appears on the preferred screen, running apps show the badge tint, and opening takes no longer than before (`logger.setLogLevel("debug")` shows the timings).
      - *Popup frame lies within DELL U3818DW (the preferred screen); 12 of 26 apps carry the running badge (rendered PNG checked by eye). Open time with warm caches is 18-20 ms against 11-16 ms for the loaded 1.1 Spoon: a few ms more for the richer tiles, not perceptible. The first open after a fresh load is about 0.1 s while the Dock cache fills, as in 1.x.*

    **Phase 4: AppWindowSwitcher**
    - [x] **Investigate:** In `@Source/AppWindowSwitcher.spoon/init.lua`:
      - **Stays:** gathering windows and sorting them by title (lines 78–95) and activation (lines 168–172).
      - **Goes:** all module-level UI state and the UI at lines 17–74 and 102–262.
      - *Kept app:allWindows() sorted by lower-cased title (now sortedWindows, with a nil-title guard) and the activate(true)/focus/raise activation after 0.05 s; dropped all module-level UI state, showCanvas, drawGrid, fadeUnselectedColumns, gridIndex and the keycode eventtap.*
    - [x] **Implement:** Load the shared modules. Create `local addr = address.new{ columns = 3, maxRows = 26 }`, which lifts today's hard limit of 15 windows, because the grid now grows downward and shrinks to fit the screen.
      - Add documented variables: `logger`, `timeout`, `grid`, `columns` (default 3, validated to 1–26) and `defaultHotkeys = { show = { {"command","alt"}, "w" } }`.
      - Keep the deprecated `obj.hotkey` table: `bindHotkey()` maps it to `bindHotkeys{ show = { hotkey.mods, hotkey.key } }`.
      - *Loads grid/selector/address; show() builds address.new{columns = obj.columns, maxRows = 26} (columns validated 1-26, default 3). Added documented logger, timeout, grid (Spoon defaults cellWidth 360, headerFontSize 22), columns, defaultHotkeys={show={{"cmd","alt"},"w"}}; kept obj.hotkey, and bindHotkey() maps it to bindHotkeys{show={mods,key}} with a one-time deprecation warning.*
    - [x] **Implement:** Port the same lifecycle as Phase 3:
      - `show()` toggles the popup, `showWindowChooser` is an alias, and `_choose(i)` runs `_close()` first and then `win:application():activate(true); win:focus(); win:raise()` on `hs.timer.doAfter(0.05)`, as today.
      - Build the items as `{ displayName = win:title() }`, using the grid's `truncateTail` in place of `truncateText`.
      - Set `opts.header = { text = appName, icon = appIcon }`.
      - Replace the old `close()` with `_close()`, and keep `close` as a public alias. No more fade on hide, because `hs.canvas` `show(fadeTime)` delays teardown and races with re-opening.
      - This Spoon has no background watchers, so `start()` / `stop()` can be thin: `start` validates the config.
      - *show() toggles; showWindowChooser and close are aliases; items are {displayName = title or "(no title)"} with grid truncateTail; header = {app name, app icon}; _choose closes first, then activates on a retained 0.05 s timer inside _safely; _close() is failure-isolated with no fade; start() validates the config and stop() closes and cancels a pending activation.*
    - [x] **Implement:** Rewrite the module doc block (fixing the "swticher" typo) and bump `obj.version` to `"3.0"`. Document the row-major addressing change (decision 3) and the change from Q to Esc.
      - *version 3.0; new doc block (typo fixed) describing the keys, the growing grid, and an Upgrading-from-2.x note covering Esc instead of Q, row-major addressing and the deprecated hotkey/bindHotkey/showWindowChooser.*
    - [x] **Test:** Hammerspoon console checks:
      - With 1, 3, 4, 15 and more than 15 windows, the partial last row shows placeholders and empty cells flash.
      - A window title that is empty or very long is truncated and doesn't overlap the letters.
      - With no focused window, an alert appears and no modal is left behind.
      - The legacy `bindHotkey()` path still binds Cmd+Alt+W.
      - Run the same key, click, Esc, Delete, timeout and app-switch checks as Phase 3.
      - *With a stubbed focused app: 1/3/4/15/16/40 windows give 1/1/2/5/6/14 rows, placeholders in partial rows, empty cells invalid, 40 windows shrink tiles to fit (cellHeight 48); sorted order fills row-major (Alpha, Bravo, charlie / delta = A/B); an empty title shows "(no title)" and a long one truncates inside the letters (render checked); no focused window alerts with no modal left; the legacy hotkey+bindHotkey() path opens and toggles; key, Delete, click, timeout, Esc and app-switch checks pass; bad columns/timeout/grid keys are reset with warnings.*
    - [x] **Verify:** Selecting a window on another Space or a minimized window brings it forward, as it does today. The header shows the app's icon and name.
      - *Real Finder window: minimized, then chosen through the popup, it came back unminimized and focused. The header shows the Finder icon and name (render checked). Not tested: another Space (cannot create one safely from a script), but the activation calls are unchanged from 2.x.*

    **Phase 5: Docs, packaging, cleanup**
    - [ ] **Implement:** Regenerate `Source/AppLauncherSwitcher.spoon/docs.json` and `Source/AppWindowSwitcher.spoon/docs.json`, and refresh `@docs/AppLauncherSwitcher.html` and `@docs/AppWindowSwitcher.html` with `@build_docs.sh`. That script needs a `hammerspoon` checkout at `../hammerspoon` or `./hammerspoon`.
      - *Partly done. Regenerated Source/AppLauncherSwitcher.spoon/docs.json and Source/AppWindowSwitcher.spoon/docs.json with Hammerspoon's built-in hs.doc.builder.genJSON, normalized to the existing sorted 2-space style. NOT done: docs/*.html, docs/docs.json and docs/docs_index.json. build_docs.sh needs a hammerspoon checkout, and running the doc script from a fresh clone was blocked by the session's permission rules, so run ./build_docs.sh locally.*
    - [x] **Implement:** Run `make check-shared && make` to rebuild `@Spoons/AppLauncherSwitcher.spoon.zip` and `@Spoons/AppWindowSwitcher.spoon.zip`. Make sure the zips contain `grid.lua`, `selector.lua` and `address.lua`.
      - *make check-shared passed; rebuilt Spoons/AppLauncherSwitcher.spoon.zip and Spoons/AppWindowSwitcher.spoon.zip with their make targets (not bare make, which would also create a ChromeProfileSwitcher zip). Both zips contain grid.lua, selector.lua, address.lua, init.lua and docs.json, each byte-identical to Source.*
    - [x] **Implement:** Update `@README.md` if it lists keys or usage for these Spoons. Add a short "Upgrading" note: Q → Esc, the `start()` call, `bindHotKeys` → `bindHotkeys`, and the AppWindowSwitcher address order.
      - *README listed no keys or usage; added a short Grid switchers section (shared keys, make sync-shared/check-shared/test) and the Upgrading notes for AppLauncherSwitcher 2.0 and AppWindowSwitcher 3.0.*
    - [x] **Verify:** Acceptance criteria:
      - Both older switchers use the same tile look and the same keys as ChromeProfileSwitcher: column letter then row letter, Delete, Esc, an invalid-key flash, click to select, idle timeout, closing on an app switch, and the hotkey toggling the popup.
      - No `hs.eventtap` remains in either Spoon (`grep -n eventtap Source/App*Switcher.spoon/init.lua` prints nothing).
      - `make check-shared` passes, `busted` passes, and ChromeProfileSwitcher behaves the same as before.
      - Existing user configs (`bindHotKeys{showGrid=…}` and `bindHotkey()`) still work, with at most a deprecation log line.
      - *Both switchers use the shared tiles and keys (checked live in Phases 3 and 4); grep -n eventtap Source/App*Switcher.spoon/init.lua prints nothing; make check-shared passes; busted 42/42; the Chrome popup builds identically to before; the legacy bindHotKeys{showGrid=...} and hotkey+bindHotkey() paths work with a single deprecation warning each.*
