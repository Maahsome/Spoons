-- Copyright (c) 2025 Christopher Maahs
-- MIT License

--- === AppWindowSwitcher ===
---
--- Keyboard-driven window switcher for the focused application: a popup grid of the app's
--- windows, sorted by title, under a header with the app's icon and name.
---
--- Each tile shows its column letter on the left and its row letter on the right. Type the
--- column letter, then the row letter, to bring that window forward (typing the same letter
--- twice picks that column and that row), or click the tile. An invalid letter flashes the
--- popup. Delete goes back to choosing a column. Esc, the hotkey again, switching to another
--- app, or `timeout` seconds without a key close it. The grid is `columns` wide (3 by default)
--- and grows downward, so there is no limit of 15 windows any more.
---
--- Configure it by setting the variables below on `spoon.AppWindowSwitcher` in
--- `~/.hammerspoon/init.lua`, then call `bindHotkeys()` and `start()`.
---
--- Upgrading from 2.x: Esc closes the popup (`Q` is now an ordinary letter). Windows fill the
--- grid row by row (A/A, B/A, C/A, A/B, ...) instead of column by column, so a window may get
--- a different letter pair. `hotkey` and `bindHotkey()` still work but are deprecated in favor
--- of `bindHotkeys{ show = ... }`, and `showWindowChooser()` is an alias for `show()`.
local obj = {}
obj.__index = obj

-- Metadata
obj.name = "AppWindowSwitcher"
obj.version = "3.0"
obj.author = "Christopher Maahs <cmaahs@gmail.com>"
obj.homepage = "https://github.com/Maahsome/Spoons"
obj.license = "MIT - https://opensource.org/licenses/MIT"

--- AppWindowSwitcher.logger
--- Variable
--- The Spoon's `hs.logger` instance. Its log level is `"info"` by default. Warnings about the
--- configuration and errors appear in the Hammerspoon Console.
obj.logger = hs.logger.new("AppWindowSwitcher", "info")

local grid     = dofile(hs.spoons.resourcePath("grid.lua"))
local selector = dofile(hs.spoons.resourcePath("selector.lua"))
local address  = dofile(hs.spoons.resourcePath("address.lua"))

local HAMMERSPOON_BUNDLE_ID = "org.hammerspoon.Hammerspoon"
local INTERNAL_ERROR_ALERT = "AppWindowSwitcher: internal error, see the Hammerspoon console"
-- Rows are typed as a single letter.
local MAX_ROWS = 26
-- Delay between closing the popup and focusing the window (as in 2.x).
local ACTIVATE_DELAY = 0.05

-- Defaults for the scalar settings; _validateConfig() falls back to these.
local DEFAULTS = {
  timeout = 10,
  columns = 3,
}

-- This Spoon's grid look (wide title tiles), laid between grid.defaults and the user's `grid`.
local GRID_DEFAULTS = {
  cellWidth      = 360,
  headerFontSize = 22,
}

-- grid settings that are colors.
local GRID_COLOR_KEYS = { background = true, flashColor = true, addressColor = true, badgeColor = true }

--- AppWindowSwitcher.timeout
--- Variable
--- Seconds without a key press before the popup closes by itself. Must be greater than 0.
--- Defaults to `10`.
obj.timeout = DEFAULTS.timeout

--- AppWindowSwitcher.columns
--- Variable
--- Number of columns in the grid, from 1 to 26. The grid grows downward (up to 26 rows) and
--- shrinks its tiles to fit the screen. Defaults to `3`.
obj.columns = DEFAULTS.columns

--- AppWindowSwitcher.grid
--- Variable
--- Popup size and color overrides, merged over the built-in defaults. Keys: `cellWidth`
--- (default 360), `cellHeight`, `gap`, `padding`, `fontSize`, `addressFontSize`,
--- `cornerRadius`, `headerHeight`, `headerFontSize` (22) (points), `flashDuration` (seconds),
--- `dimAlpha` (0–1), and `background` / `flashColor` / `addressColor` (colors: `"#RRGGBB"`,
--- `"#RGB"` or an `hs.drawing.color` table). E.g. `{ cellWidth = 300, addressColor = "#FFFFFF" }`.
--- Defaults to `{}`.
obj.grid = {}

--- AppWindowSwitcher.defaultHotkeys
--- Variable
--- Default hotkey mapping, used by `bindHotkeys()` with no argument. `show` opens the popup.
obj.defaultHotkeys = { show = { { "cmd", "alt" }, "w" } }

--- AppWindowSwitcher.hotkey
--- Variable
--- Deprecated: the hotkey that `bindHotkey()` binds, as `{ mods = {...}, key = "w" }`.
--- Use `bindHotkeys{ show = { mods, key } }` instead.
obj.hotkey = { mods = { "cmd", "alt" }, key = "w" }

------------------------------------------------------------
-- Helpers
------------------------------------------------------------

-- `t` if it is a table, else {} (so a bad value set after start() can't throw).
local function tableOr(t)
  return type(t) == "table" and t or {}
end

-- A color setting as an hs.drawing.color table: "#RRGGBB", "RRGGBB", "#RGB" or a table.
-- Returns the table, or nil and an error message.
local function parseColor(v)
  if type(v) == "table" then return v end
  if type(v) == "string" then
    local hex = v:match("^#?(%x+)$")
    if hex and #hex == 3 then hex = hex:gsub("(%x)", "%1%1") end
    if hex and #hex == 6 then
      return {
        red = tonumber(hex:sub(1, 2), 16) / 255,
        green = tonumber(hex:sub(3, 4), 16) / 255,
        blue = tonumber(hex:sub(5, 6), 16) / 255,
        alpha = 1,
      }
    end
  end
  return nil, "expected \"#RRGGBB\", \"#RGB\" or an hs.drawing.color table, got " .. tostring(v)
end

local function validColumns(v)
  return type(v) == "number" and v == math.floor(v) and v >= 1 and v <= 26
end

-- The focused app's windows, sorted by title (case-insensitive).
local function sortedWindows(app)
  local windows = app:allWindows()
  table.sort(windows, function(a, b)
    return (a:title() or ""):lower() < (b:title() or ""):lower()
  end)
  return windows
end

------------------------------------------------------------
-- Lifecycle and hotkeys
------------------------------------------------------------

--- AppWindowSwitcher:init()
--- Method
--- Initializes the Spoon. `hs.loadSpoon` calls it; you don't need to call it yourself.
---
--- Parameters:
---  * None
---
--- Returns:
---  * The AppWindowSwitcher object
function obj:init()
  self._started = false
  return self
end

--- AppWindowSwitcher:start()
--- Method
--- Checks the configuration variables, logging a warning for each problem and resetting
--- invalid values to their defaults. The Spoon has no background watchers, so this is all it
--- does; the first popup calls it if you don't. Safe to call repeatedly.
---
--- Parameters:
---  * None
---
--- Returns:
---  * The AppWindowSwitcher object
function obj:start()
  self:_validateConfig()
  self._started = true
  return self
end

--- AppWindowSwitcher:stop()
--- Method
--- Closes the popup if it is open. Safe to call repeatedly, and before `start()`.
---
--- Parameters:
---  * None
---
--- Returns:
---  * The AppWindowSwitcher object
function obj:stop()
  self:_close()
  if self._activateTimer then self._activateTimer:stop(); self._activateTimer = nil end
  self._started = false
  return self
end

--- AppWindowSwitcher:bindHotkeys(mapping)
--- Method
--- Binds hotkeys. `mapping` is a table like `{ show = {{"cmd","alt"}, "w"} }`.
--- Calling it again replaces the previous bindings; with no argument it binds `defaultHotkeys`.
---
--- Parameters:
---  * mapping - (optional) a table mapping action names (`show`) to `{ mods, key }` pairs
---
--- Returns:
---  * The AppWindowSwitcher object
function obj:bindHotkeys(mapping)
  local spec = { show = function() self:_safely("show", self.show, self) end }
  hs.spoons.bindHotkeysToSpec(spec, mapping or self.defaultHotkeys)
  return self
end

--- AppWindowSwitcher:bindHotkey()
--- Method
--- Deprecated: use `bindHotkeys`. Binds the `hotkey` variable (`{ mods = {...}, key = "w" }`)
--- to `show`.
---
--- Parameters:
---  * None
---
--- Returns:
---  * The AppWindowSwitcher object
function obj:bindHotkey()
  if not self._warnedBindHotkey then
    self._warnedBindHotkey = true
    self.logger.w("bindHotkey and hotkey are deprecated; use bindHotkeys{ show = { mods, key } }")
  end
  local hk = self.hotkey
  if type(hk) ~= "table" or type(hk.mods) ~= "table" or type(hk.key) ~= "string" then
    self.logger.w("hotkey: expected { mods = {...}, key = \"...\" }; binding defaultHotkeys")
    return self:bindHotkeys()
  end
  return self:bindHotkeys({ show = { hk.mods, hk.key } })
end

-- Error boundary for every entry point Hammerspoon calls (hotkey, modal keys, timers, app
-- watcher, clicks). Runs fn(...); if it throws, logs the traceback as `where: ...`, closes the
-- popup (so no modal is left capturing letters) and shows an alert. Never throws.
-- Returns: ok, followed by fn's results (or the error message).
function obj:_safely(where, fn, ...)
  local res = table.pack(xpcall(fn, debug.traceback, ...))
  if not res[1] then
    self.logger.e(where .. ": " .. tostring(res[2]))
    pcall(self._close, self)
    pcall(hs.alert.show, INTERNAL_ERROR_ALERT)
  end
  return table.unpack(res, 1, res.n)
end

-- Logs `msg` as a warning unless it was already logged since the last _validateConfig().
-- Returns true if it was logged.
function obj:_warnOnce(msg)
  self._warned = self._warned or {}
  if self._warned[msg] then return false end
  self._warned[msg] = true
  self.logger.w(msg)
  return true
end

-- Checks every configuration variable. Logs one warning per problem (through _warnOnce, after
-- clearing what was logged before), resets invalid values to their defaults, and never throws.
-- Called by start(); can be called by hand. Returns the array of warnings.
function obj:_validateConfig()
  self._warned = {}
  local warnings = {}
  local function warn(msg) warnings[#warnings + 1] = msg end
  local function show(v) return type(v) == "string" and string.format("%q", v) or tostring(v) end

  -- 1. Types
  if type(self.grid) ~= "table" then
    warn(string.format("grid: expected a table, got %s; using {}", type(self.grid)))
    self.grid = {}
  end

  -- 2. Numbers
  if type(self.timeout) ~= "number" or self.timeout <= 0 then
    warn(string.format("timeout: must be a number > 0, got %s; using %s", show(self.timeout), DEFAULTS.timeout))
    self.timeout = DEFAULTS.timeout
  end
  if not validColumns(self.columns) then
    warn(string.format("columns: must be an integer from 1 to 26, got %s; using %s", show(self.columns), DEFAULTS.columns))
    self.columns = DEFAULTS.columns
  end

  -- 3. Grid
  local keys = {}
  for k in pairs(self.grid) do keys[#keys + 1] = tostring(k) end
  table.sort(keys)
  for _, k in ipairs(keys) do
    local v, default = self.grid[k], grid.defaults[k]
    if default == nil then
      warn("grid: unknown setting '" .. k .. "'")
    elseif GRID_COLOR_KEYS[k] then
      local _, err = parseColor(v)
      if err then warn("grid." .. k .. ": " .. err .. "; using the default") end
    elseif type(default) == "number" and (type(v) ~= "number" or v < 0) then
      warn("grid." .. k .. ": must be a number >= 0, got " .. tostring(v) .. "; using the default")
    end
  end

  for _, w in ipairs(warnings) do self:_warnOnce(w) end
  return warnings
end

-- Options passed to grid.new: this Spoon's GRID_DEFAULTS, then the valid settings from
-- `self.grid` (known keys only; colors parsed; numbers >= 0), with `extra` (e.g. onSelect,
-- header) laid over them. Invalid settings are dropped so the defaults apply; _validateConfig()
-- warns about them. grid.new merges the result over grid.defaults.
function obj:_gridOpts(extra)
  local o = {}
  for k, v in pairs(GRID_DEFAULTS) do o[k] = v end
  for k, v in pairs(tableOr(self.grid)) do
    local default = grid.defaults[k]
    if GRID_COLOR_KEYS[k] then
      o[k] = parseColor(v) -- nil (dropped) when invalid
    elseif type(default) == "number" then
      if type(v) == "number" and v >= 0 then o[k] = v end
    elseif default ~= nil then
      o[k] = v
    end
  end
  for k, v in pairs(extra or {}) do o[k] = v end
  return o
end

------------------------------------------------------------
-- Popup
------------------------------------------------------------

--- AppWindowSwitcher:show()
--- Method
--- Shows the window popup for the focused application. Type a column letter (on the left of
--- each tile) then a row letter (on the right) to bring that window forward, or click its tile.
--- An invalid letter flashes the popup. Delete goes back to choosing a column. Esc, switching to
--- another app, or `timeout` seconds without a key close it. Calling `show()` while the popup is
--- open closes it.
---
--- Parameters:
---  * None
---
--- Returns:
---  * None
function obj:show()
  if self._grid then return self:_close() end -- pressing the hotkey again toggles it off
  if not self._started then self:start() end

  local fw = hs.window.focusedWindow()
  if not fw then hs.alert.show("No focused window") return end
  local app = fw:application()
  if not app then hs.alert.show("Could not get application") return end

  local windows = sortedWindows(app)
  if #windows == 0 then
    hs.alert.show("No windows found")
    return
  end
  local bundleID = app:bundleID()
  local header = {
    text = app:name() or "",
    icon = bundleID and hs.image.imageFromAppBundle(bundleID) or nil,
  }

  local columns = validColumns(self.columns) and self.columns or DEFAULTS.columns
  local addr = address.new({ columns = columns, maxRows = MAX_ROWS })
  local limit = addr.COLUMNS * addr.MAX_ROWS
  if #windows > limit then
    self:_warnOnce(string.format("showing the first %d of %d windows", limit, #windows))
  end

  local items = {}
  for i = 1, math.min(#windows, limit) do
    local title = windows[i]:title()
    items[i] = { displayName = (title and title ~= "") and title or "(no title)" }
  end

  self._windows = windows
  self._sel = selector.new(#items, addr)
  -- Stored before show(), so _close() can still delete the canvas if show() throws.
  self._grid = grid.new(items, addr, self:_gridOpts({
    onSelect = function(i) self:_safely("click", self._choose, self, i) end,
    header = header,
  }))
  self._grid:show()

  -- While the modal is active it captures these keys in every app; every exit runs _close().
  -- Handlers look up self._onKey etc. at call time and run inside _safely.
  self._modal = hs.hotkey.modal.new()
  for b = string.byte("a"), string.byte("z") do
    local ch = string.char(b)
    local handler = function() self:_safely("key " .. ch, self._onKey, self, ch) end
    self._modal:bind({}, ch, handler)
    self._modal:bind({ "shift" }, ch, handler) -- case-insensitive
  end
  self._modal:bind({}, "escape", function() self:_safely("escape", self._close, self) end)
  self._modal:bind({}, "delete", function() self:_safely("delete", self._onBack, self) end)
  self._modal:enter()

  -- Switching apps closes the popup. Hammerspoon's own activation is ignored, in case a click
  -- on the canvas brings it forward.
  self._appWatcher = hs.application.watcher.new(function(_, event, activated)
    self:_safely("app watcher", function()
      if event ~= hs.application.watcher.activated then return end
      if activated and activated:bundleID() == HAMMERSPOON_BUNDLE_ID then return end
      self:_close()
    end)
  end):start()

  self:_restartTimer()
end

--- AppWindowSwitcher:showWindowChooser()
--- Method
--- Deprecated alias for `show()`.
---
--- Parameters:
---  * None
---
--- Returns:
---  * None
function obj:showWindowChooser()
  return self:show()
end

--- AppWindowSwitcher:close()
--- Method
--- Closes the popup if it is open.
---
--- Parameters:
---  * None
---
--- Returns:
---  * None
function obj:close()
  return self:_close()
end

-- Handles one letter key typed while the popup is open.
function obj:_onKey(ch)
  if not self._sel or not self._grid then return end
  local r = self._sel:key(ch)
  if r.action == "column" then
    self._grid:highlightColumn(r.col)
    self:_restartTimer()
  elseif r.action == "select" then
    self:_choose(r.index)
  else
    self._grid:flash()
    self:_restartTimer()
  end
end

-- Delete while the popup is open: back to choosing a column.
function obj:_onBack()
  if not self._sel or not self._grid then return end
  self._sel:back()
  self._grid:clearHighlight()
  self:_restartTimer()
end

-- Closes the popup and brings window `i` forward (by keyboard or click). A no-op when the popup
-- is already closed (e.g. a deferred click after Esc) or `i` isn't a window.
function obj:_choose(i)
  local win = self._windows and self._windows[i]
  if not win then return end
  self.logger.i("focusing " .. tostring(win:title()))
  -- Tear down the modal and canvas FIRST: otherwise the modal still holds the letter keys
  -- while the window takes focus.
  self:_close()
  if self._activateTimer then self._activateTimer:stop() end
  self._activateTimer = hs.timer.doAfter(ACTIVATE_DELAY, function()
    self._activateTimer = nil
    self:_safely("activate", function()
      local app = win:application()
      if app then app:activate(true) end
      win:focus()
      win:raise()
    end)
  end)
end

-- Closes the popup and releases its timer, app watcher, modal and canvas. Idempotent, and
-- failure-isolated: the fields are cleared first, and each step runs in its own pcall (logging
-- any error), so one failing step never leaves the modal capturing letters or the canvas up.
-- The modal goes before the canvas, so the letter keys are released first. No fade: a fading
-- canvas would outlive the popup and race with re-opening it.
function obj:_close()
  local timer, watcher, modal, g = self._timer, self._appWatcher, self._modal, self._grid
  self._timer, self._appWatcher, self._modal, self._grid = nil, nil, nil, nil
  self._sel, self._windows = nil, nil

  local function step(what, fn, target)
    if target == nil then return end
    local ok, err = pcall(fn, target)
    if not ok then self.logger.e("close: " .. what .. ": " .. tostring(err)) end
  end
  step("timer", function(t) t:stop() end, timer)
  step("app watcher", function(w) w:stop() end, watcher)
  step("modal exit", function(m) m:exit() end, modal)
  step("modal delete", function(m) m:delete() end, modal)
  step("grid", function(c) c:delete() end, g)
end

-- (Re)starts the idle timer that closes the popup after `timeout` seconds without a key.
function obj:_restartTimer()
  if self._timer then self._timer:stop() end
  -- start() guarantees a positive number; the fallback covers a bad value set later.
  local timeout = self.timeout
  if type(timeout) ~= "number" or timeout <= 0 then timeout = DEFAULTS.timeout end
  self._timer = hs.timer.doAfter(timeout, function() self:_safely("idle timer", self._close, self) end)
end

return obj
