-- Copyright (c) 2025 Christopher Maahs
-- MIT License

--- === AppLauncherSwitcher ===
---
--- Keyboard-driven app launcher and switcher: a popup grid of your Dock apps, followed by the
--- other apps that have a visible window. Running apps are tinted.
---
--- Each tile shows its column letter on the left and its row letter on the right. Type the
--- column letter, then the row letter, to launch or activate that app (typing the same letter
--- twice picks that column and that row), or click the tile. An invalid letter flashes the
--- popup. Delete goes back to choosing a column. Esc, the hotkey again, switching to another
--- app, or `timeout` seconds without a key close it.
---
--- Configure it by setting the variables below on `spoon.AppLauncherSwitcher` in
--- `~/.hammerspoon/init.lua`, then call `bindHotkeys()` and `start()`.
---
--- Upgrading from 1.x: Esc closes the popup (`Q` is now an ordinary letter); call `start()`
--- (the first popup starts the Spoon if you don't); `bindHotKeys{ showGrid = ... }` still
--- works but is deprecated in favor of `bindHotkeys{ show = ... }`; `fadeDuration` is ignored.
local obj = {}
obj.__index = obj

-- Metadata
obj.name = "AppLauncherSwitcher"
obj.version = "2.0"
obj.author = "Christopher Maahs <cmaahs@gmail.com>"
obj.homepage = "https://github.com/Maahsome/Spoons"
obj.license = "MIT - https://opensource.org/licenses/MIT"

--- AppLauncherSwitcher.logger
--- Variable
--- The Spoon's `hs.logger` instance. Its log level is `"info"` by default. Warnings about the
--- configuration and errors appear in the Hammerspoon Console. For timings of each popup, set
--- `spoon.AppLauncherSwitcher.logger.setLogLevel("debug")`.
obj.logger = hs.logger.new("AppLauncherSwitcher", "info")
-- Deprecated alias (1.x).
obj._logger = obj.logger

local grid     = dofile(hs.spoons.resourcePath("grid.lua"))
local selector = dofile(hs.spoons.resourcePath("selector.lua"))
local address  = dofile(hs.spoons.resourcePath("address.lua"))

-- 10 columns by 10 rows: at most 100 apps.
local addr = address.new({ columns = 10, maxRows = 10 })

local HAMMERSPOON_BUNDLE_ID = "org.hammerspoon.Hammerspoon"
local INTERNAL_ERROR_ALERT = "AppLauncherSwitcher: internal error, see the Hammerspoon console"

-- Defaults for the scalar settings; _validateConfig() falls back to these.
local DEFAULTS = {
  timeout  = 10,
  dimAlpha = 0.35,
}

-- This Spoon's grid look (icon tiles), laid between grid.defaults and the user's `grid`.
local GRID_DEFAULTS = {
  cellWidth  = 110,
  cellHeight = 96,
  iconSize   = 48,
  fontSize   = 12,
}

-- grid settings that are colors.
local GRID_COLOR_KEYS = { background = true, flashColor = true, addressColor = true, badgeColor = true }

--- AppLauncherSwitcher.timeout
--- Variable
--- Seconds without a key press before the popup closes by itself. Must be greater than 0.
--- Defaults to `10`.
obj.timeout = DEFAULTS.timeout

--- AppLauncherSwitcher.grid
--- Variable
--- Popup size and color overrides, merged over the built-in defaults. Keys: `cellWidth`
--- (default 110), `cellHeight` (96), `iconSize` (48), `gap`, `padding`, `fontSize` (12),
--- `addressFontSize`, `cornerRadius` (points), `flashDuration` (seconds), `dimAlpha` (0–1),
--- and `background` / `flashColor` / `addressColor` / `badgeColor` (colors: `"#RRGGBB"`,
--- `"#RGB"` or an `hs.drawing.color` table). `addressColor` is the color of the column and row
--- letters; `badgeColor` tints running apps. E.g. `{ cellWidth = 130, badgeColor = "#2E7D32" }`.
--- Defaults to `{}`.
obj.grid = {}

--- AppLauncherSwitcher.dimAlpha
--- Variable
--- Opacity of the tiles outside the chosen column, from 0 to 1. Used when `grid.dimAlpha` is
--- not set. Defaults to `0.35`.
obj.dimAlpha = DEFAULTS.dimAlpha

--- AppLauncherSwitcher.preferredScreenName
--- Variable
--- Name of the screen (as `hs.screen:name()` reports it) to show the popup on, or `nil` for the
--- main screen. When no screen has that name, the main screen is used. See `setPreferredScreen`.
obj.preferredScreenName = nil

--- AppLauncherSwitcher.fadeDuration
--- Variable
--- Deprecated and ignored: the column highlight is immediate. Setting it logs a warning.
obj.fadeDuration = nil

--- AppLauncherSwitcher.defaultHotkeys
--- Variable
--- Default hotkey mapping, used by `bindHotkeys()` with no argument. `show` opens the popup.
obj.defaultHotkeys = { show = { { "ctrl", "alt" }, "a" } }

------------------------------------------------------------
-- Data: Dock apps, running apps, launching
------------------------------------------------------------
local dockPlist = os.getenv("HOME") .. "/Library/Preferences/com.apple.dock.plist"
local dockAppsCache = {}
local dockAppsCacheMtime = nil

local function logDuration(label, startTime)
  obj.logger.df("%s: %.3fs", label, hs.timer.secondsSinceEpoch() - startTime)
end

local function decodeURL(str)
  return (str:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

-- The Dock's persistent apps, re-read only when the Dock's plist changes.
local function getDockApps()
  local attrs = hs.fs.attributes(dockPlist)
  local mtime = attrs and attrs.modification
  if mtime and dockAppsCacheMtime == mtime then
    return dockAppsCache
  end

  local choices = {}
  local plist = hs.plist.read(dockPlist)
  if not plist then return choices end

  local apps = plist["persistent-apps"] or {}
  for _, entry in ipairs(apps) do
    local urlData = entry["tile-data"] and entry["tile-data"]["file-data"]
    if urlData and urlData["_CFURLString"] then
      local path = decodeURL(urlData["_CFURLString"]:gsub("^file://", ""))
      if string.match(path, "%.app/?$") and hs.fs.attributes(path) then
        local info = hs.application.infoForBundlePath(path)
        local bundleID = info and info.CFBundleIdentifier
        local name = (info and (info.CFBundleDisplayName or info.CFBundleName))
                      or hs.fs.displayName(path)
                      or path:match("([^/]+)%.app")

        local icon = hs.image.imageFromAppBundle(bundleID)
                    or hs.image.imageFromPath(path .. "/Contents/Resources/AppIcon.icns")
                    or hs.image.imageFromName("NSApplicationIcon")

        table.insert(choices, {
          text = name,
          appPath = path,
          bundleID = bundleID,
          image = icon,
        })
      end
    end
  end
  dockAppsCache = choices
  dockAppsCacheMtime = mtime
  return choices
end

local function launchOrActivate(app)
  if not app then return end
  if app.bundleID then
    local inst = hs.application.get(app.bundleID)
    if inst and inst:isRunning() then
      inst:activate()
    else
      hs.application.launchOrFocusByBundleID(app.bundleID)
    end
  else
    hs.application.open(app.appPath)
  end
end

-- Running apps (with a visible window), kept fresh in the background by a window filter so
-- that opening the popup never waits for it. Created by start(), released by stop().
local visibleWindowFilter = nil
local runningAppsCache = {}
local runningAppsRefreshTimer = nil

local function refreshRunningApps()
  if not visibleWindowFilter then return end
  local windows = visibleWindowFilter:getWindows()
  local apps, seen = {}, {}
  for _, win in ipairs(windows) do
    local app = win:application()
    if app then
      local name = app:name()
      local bundleID = app:bundleID()
      if name and bundleID and not seen[bundleID] then
        local lowerName = name:lower()
        if not (
          lowerName:match("service") or
          lowerName:match("helper") or
          lowerName:match("agent") or
          lowerName:match("daemon") or
          lowerName:match("windowserver") or
          bundleID:match("org%.hammerspoon")
        ) then
          local icon = hs.image.imageFromAppBundle(bundleID)
                      or hs.image.imageFromName("NSApplicationIcon")
          table.insert(apps, {
            text = name,
            appPath = app:path(),
            bundleID = bundleID,
            image = icon,
          })
          seen[bundleID] = true
        end
      end
    end
  end
  runningAppsCache = apps
end

local function scheduleRunningAppsRefresh()
  if runningAppsRefreshTimer then
    runningAppsRefreshTimer:stop()
  end
  runningAppsRefreshTimer = hs.timer.doAfter(0.5, function()
    runningAppsRefreshTimer = nil
    refreshRunningApps()
  end)
end

local function startRunningAppsTracking()
  if visibleWindowFilter then return end
  visibleWindowFilter = hs.window.filter.new()
    :setDefaultFilter{}
    :setOverrideFilter({ visible = true })
  refreshRunningApps()
  visibleWindowFilter:subscribe({
    hs.window.filter.windowCreated,
    hs.window.filter.windowDestroyed,
    hs.window.filter.windowUnhidden,
    hs.window.filter.windowHidden,
    hs.window.filter.windowMinimized,
    hs.window.filter.windowUnminimized,
  }, scheduleRunningAppsRefresh)
end

local function stopRunningAppsTracking()
  if runningAppsRefreshTimer then
    runningAppsRefreshTimer:stop()
    runningAppsRefreshTimer = nil
  end
  if visibleWindowFilter then
    visibleWindowFilter:unsubscribeAll()
    visibleWindowFilter = nil
  end
  runningAppsCache = {}
end

-- The Dock apps followed by the other running apps (no duplicates), and a set of the running
-- apps' bundle IDs.
local function gatherApps()
  local dockApps = getDockApps()
  local runningApps = runningAppsCache or {}
  local seen, apps = {}, {}

  for _, app in ipairs(dockApps) do
    table.insert(apps, app)
    if app.bundleID then seen[app.bundleID] = true end
  end
  for _, app in ipairs(runningApps) do
    if not seen[app.bundleID] then
      table.insert(apps, app)
      seen[app.bundleID] = true
    end
  end

  local runningBundleIDs = {}
  for _, app in ipairs(runningApps) do
    if app.bundleID then
      runningBundleIDs[app.bundleID] = true
    end
  end
  return apps, runningBundleIDs
end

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

------------------------------------------------------------
-- Lifecycle and hotkeys
------------------------------------------------------------

--- AppLauncherSwitcher:init()
--- Method
--- Initializes the Spoon. `hs.loadSpoon` calls it; you don't need to call it yourself. It has
--- no side effects: tracking running apps starts with `start()`.
---
--- Parameters:
---  * None
---
--- Returns:
---  * The AppLauncherSwitcher object
function obj:init()
  self._started = false
  return self
end

--- AppLauncherSwitcher:start()
--- Method
--- Checks the configuration variables (logging a warning for each problem, and resetting invalid
--- values to their defaults), then starts tracking running apps in the background, so the popup
--- opens without delay. Safe to call repeatedly.
---
--- Parameters:
---  * None
---
--- Returns:
---  * The AppLauncherSwitcher object
function obj:start()
  self:_validateConfig()
  startRunningAppsTracking()
  self._started = true
  self.logger.i("started")
  return self
end

--- AppLauncherSwitcher:stop()
--- Method
--- Closes the popup if it is open and stops tracking running apps.
--- Safe to call repeatedly, and before `start()`.
---
--- Parameters:
---  * None
---
--- Returns:
---  * The AppLauncherSwitcher object
function obj:stop()
  self:_close()
  stopRunningAppsTracking()
  self._started = false
  self.logger.i("stopped")
  return self
end

--- AppLauncherSwitcher:bindHotkeys(mapping)
--- Method
--- Binds hotkeys. `mapping` is a table like `{ show = {{"ctrl","alt"}, "a"} }`.
--- Calling it again replaces the previous bindings; with no argument it binds `defaultHotkeys`.
---
--- Parameters:
---  * mapping - (optional) a table mapping action names (`show`) to `{ mods, key }` pairs
---
--- Returns:
---  * The AppLauncherSwitcher object
function obj:bindHotkeys(mapping)
  local spec = { show = function() self:_safely("show", self.show, self) end }
  hs.spoons.bindHotkeysToSpec(spec, mapping or self.defaultHotkeys)
  return self
end

--- AppLauncherSwitcher:bindHotKeys(mapping)
--- Method
--- Deprecated: use `bindHotkeys`. Binds hotkeys from a 1.x mapping such as
--- `{ showGrid = {{"cmd","alt"}, "."} }` (`showGrid` is treated as `show`), and starts the
--- Spoon if it isn't started yet, as 1.x did when it was loaded.
---
--- Parameters:
---  * mapping - a table mapping `showGrid` (or `show`) to a `{ mods, key }` pair
---
--- Returns:
---  * The AppLauncherSwitcher object
function obj:bindHotKeys(mapping)
  if not self._warnedBindHotKeys then
    self._warnedBindHotKeys = true
    self.logger.w("bindHotKeys is deprecated; use bindHotkeys{ show = ... }")
  end
  local m = {}
  for k, v in pairs(tableOr(mapping)) do
    m[k == "showGrid" and "show" or k] = v
  end
  if not self._started then self:start() end
  return self:bindHotkeys(next(m) and m or nil)
end

--- AppLauncherSwitcher:setPreferredScreen(name)
--- Method
--- Shows the popup on the screen with this name (see `preferredScreenName`).
---
--- Parameters:
---  * name - a screen name as `hs.screen:name()` reports it, or `nil` for the main screen
---
--- Returns:
---  * The AppLauncherSwitcher object
function obj:setPreferredScreen(name)
  self.preferredScreenName = name
  self.logger.i(string.format("preferred screen set to: %s", tostring(name)))
  return self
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

  -- 1. Types
  if type(self.grid) ~= "table" then
    warn(string.format("grid: expected a table, got %s; using {}", type(self.grid)))
    self.grid = {}
  end
  if self.preferredScreenName ~= nil and type(self.preferredScreenName) ~= "string" then
    warn(string.format("preferredScreenName: expected a string or nil, got %s; using the main screen",
      type(self.preferredScreenName)))
    self.preferredScreenName = nil
  end

  -- 2. Numbers
  local function checkNumber(field, ok, rule)
    local v = self[field]
    if type(v) ~= "number" or not ok(v) then
      warn(string.format("%s: must be a number %s, got %s; using %s",
        field, rule, type(v) == "string" and string.format("%q", v) or tostring(v), DEFAULTS[field]))
      self[field] = DEFAULTS[field]
    end
  end
  checkNumber("timeout", function(v) return v > 0 end, "> 0")
  checkNumber("dimAlpha", function(v) return v >= 0 and v <= 1 end, "from 0 to 1")

  -- 3. Deprecated
  if self.fadeDuration ~= nil then
    warn("fadeDuration is deprecated and ignored; the column highlight is immediate")
  end

  -- 4. Grid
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

-- Options passed to grid.new: this Spoon's GRID_DEFAULTS, then `dimAlpha`, then the valid
-- settings from `self.grid` (known keys only; colors parsed; numbers >= 0), with `extra`
-- (e.g. onSelect, screen) laid over them. Invalid settings are dropped so the defaults apply;
-- _validateConfig() warns about them. grid.new merges the result over grid.defaults.
function obj:_gridOpts(extra)
  local o = {}
  for k, v in pairs(GRID_DEFAULTS) do o[k] = v end
  local dim = self.dimAlpha
  if type(dim) == "number" and dim >= 0 and dim <= 1 then o.dimAlpha = dim end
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

-- The apps for the popup and the set of running bundle IDs (see gatherApps). A method, so a
-- test can replace it on the instance.
function obj:_gatherApps()
  return gatherApps()
end

-- The screen to show the popup on: the one named `preferredScreenName`, else the main screen.
function obj:_screen()
  local name = self.preferredScreenName
  if type(name) == "string" then
    for _, s in ipairs(hs.screen.allScreens()) do
      if s:name() == name then return s end
    end
  end
  return hs.screen.mainScreen()
end

------------------------------------------------------------
-- Popup
------------------------------------------------------------

--- AppLauncherSwitcher:show()
--- Method
--- Shows the app popup: the Dock's apps, then the other apps with a visible window (running
--- apps are tinted). Type a column letter (on the left of each tile) then a row letter (on the
--- right) to launch or activate an app, or click its tile. An invalid letter flashes the
--- popup. Delete goes back to choosing a column. Esc, switching to another app, or `timeout`
--- seconds without a key close it. Calling `show()` while the popup is open closes it.
--- Starts the Spoon first if `start()` was never called.
---
--- Parameters:
---  * None
---
--- Returns:
---  * None
function obj:show()
  if self._grid then return self:_close() end -- pressing the hotkey again toggles it off
  if not self._started then self:start() end

  local startTime = hs.timer.secondsSinceEpoch()
  local apps, running = self:_gatherApps()
  logDuration("show: app collection", startTime)
  if #apps == 0 then
    hs.alert.show("AppLauncherSwitcher: no apps found")
    return
  end
  local limit = addr.COLUMNS * addr.MAX_ROWS
  if #apps > limit then
    -- once per start(), not on every popup
    self:_warnOnce(string.format("showing the first %d of %d apps", limit, #apps))
  end

  local items = {}
  for i = 1, math.min(#apps, limit) do
    local app = apps[i]
    items[i] = {
      displayName = app.text,
      icon = app.image,
      badge = app.bundleID ~= nil and running[app.bundleID] == true,
    }
  end

  self._apps = apps
  self._sel = selector.new(#items, addr)
  -- Stored before show(), so _close() can still delete the canvas if show() throws.
  self._grid = grid.new(items, addr, self:_gridOpts({
    onSelect = function(i) self:_safely("click", self._choose, self, i) end,
    screen = self:_screen(),
  }))
  self._grid:show()
  logDuration("show: popup visible", startTime)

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
  self._appWatcher = hs.application.watcher.new(function(_, event, app)
    self:_safely("app watcher", function()
      if event ~= hs.application.watcher.activated then return end
      if app and app:bundleID() == HAMMERSPOON_BUNDLE_ID then return end
      self:_close()
    end)
  end):start()

  self:_restartTimer()
  logDuration("show: total", startTime)
end

--- AppLauncherSwitcher:showGrid()
--- Method
--- Deprecated alias for `show()`.
---
--- Parameters:
---  * None
---
--- Returns:
---  * None
function obj:showGrid()
  return self:show()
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

-- Closes the popup and launches or activates app `i` (by keyboard or click). A no-op when the
-- popup is already closed (e.g. a deferred click after Esc) or `i` isn't an app.
function obj:_choose(i)
  local app = self._apps and self._apps[i]
  if not app then return end
  self.logger.i("launching " .. tostring(app.text))
  -- Tear down the modal and canvas FIRST: otherwise the modal still holds the letter keys
  -- while the app takes focus, and the app watcher fires during activation.
  self:_close()
  launchOrActivate(app)
end

-- Closes the popup and releases its timer, app watcher, modal and canvas. Idempotent, and
-- failure-isolated: the fields are cleared first, and each step runs in its own pcall (logging
-- any error), so one failing step never leaves the modal capturing letters or the canvas up.
-- The modal goes before the canvas, so the letter keys are released first.
function obj:_close()
  local timer, watcher, modal, g = self._timer, self._appWatcher, self._modal, self._grid
  self._timer, self._appWatcher, self._modal, self._grid = nil, nil, nil, nil
  self._sel, self._apps = nil, nil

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
