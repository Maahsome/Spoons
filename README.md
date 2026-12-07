# Spoons

A repository of custom Hammerspoon Spoons

## Grid switchers

`AppLauncherSwitcher`, `AppWindowSwitcher` and `ChromeProfileSwitcher` share one popup and the
same keys: type the column letter (left of each tile), then the row letter (right), or click a
tile. Delete goes back to choosing a column; Esc, the hotkey again, switching apps or the idle
`timeout` close the popup; an invalid letter flashes it.

The shared modules (`grid.lua`, `selector.lua`, `address.lua`) are edited in
`Source/ChromeProfileSwitcher.spoon` and copied to the other two with `make sync-shared`;
`make check-shared` (run by `make`) fails if a copy drifts. `make test` runs the unit tests
(needs `busted`).

### Upgrading

- **AppLauncherSwitcher 2.0** (from 1.x):
  - Esc closes the popup. `Q` is now an ordinary letter.
  - Call `start()` after configuring. If you don't, the first popup (or `bindHotKeys`) starts it.
  - `bindHotKeys{ showGrid = ... }` still works but is deprecated. Use
    `bindHotkeys{ show = ... }`.
  - `fadeDuration` is ignored.
- **AppWindowSwitcher 3.0** (from 2.x):
  - Esc closes the popup. `Q` is now an ordinary letter.
  - Windows fill the grid row by row (A/A, B/A, C/A, A/B, …) instead of column by column, so
    a window may get a different letter pair. There is no longer a 15-window limit.
  - `hotkey` + `bindHotkey()` and `showWindowChooser()` still work but are deprecated. Use
    `bindHotkeys{ show = ... }` and `show()`.
- **ChromeProfileSwitcher 1.1** (from 1.0):
  - New `preferredScreenName` setting and `setPreferredScreen(name)` method, as in
    AppLauncherSwitcher. When that screen is connected, the popup opens on it. Otherwise (or
    when unset) the popup opens on the screen with the focused window, as before.
