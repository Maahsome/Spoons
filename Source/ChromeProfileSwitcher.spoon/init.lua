--- === ChromeProfileSwitcher ===
---
--- Keyboard-driven Google Chrome profile switcher: a popup grid of profiles,
--- selected by typing a column letter then a row letter, or with one key each (`profileKeys`).
---
--- Configure it by setting the variables below on `spoon.ChromeProfileSwitcher` in
--- `~/.hammerspoon/init.lua` **before** calling `start()`, which checks them and logs a warning
--- for each problem. Profiles are keyed by their Chrome profile directory (`"Default"`,
--- `"Profile 2"`, ...), except in `profileKeys`, which names them. Profiles are re-read on every popup, so changes made
--- after `start()` still apply on the next popup (they just aren't checked).

local obj = {}
obj.__index = obj

-- Metadata
obj.name     = "ChromeProfileSwitcher"
obj.version  = "1.2.0"
obj.author   = "Christopher Maahs"
obj.homepage = "https://git.alteryx.com/christopher.maahs/chrome-profile-switcher"
obj.license  = "MIT - https://opensource.org/licenses/MIT"

--- ChromeProfileSwitcher.logger
--- Variable
--- The Spoon's `hs.logger` instance. Its log level is `"info"` by default. Warnings about the
--- configuration and errors appear in the Hammerspoon Console. For more detail, set e.g.
--- `spoon.ChromeProfileSwitcher.logger.setLogLevel("debug")`.
obj.logger = hs.logger.new("ChromeProfileSwitcher", "info")

local profiles = dofile(hs.spoons.resourcePath("profiles.lua"))
local matcher  = dofile(hs.spoons.resourcePath("matcher.lua"))
local windows  = dofile(hs.spoons.resourcePath("windows.lua"))
local grid     = dofile(hs.spoons.resourcePath("grid.lua"))
local selector = dofile(hs.spoons.resourcePath("selector.lua"))
local quickkeys = dofile(hs.spoons.resourcePath("quickkeys.lua"))

-- Debug aid (read-only; see tests/QA.md): lets `hs -c` check that stop() unsubscribed the
-- window filter, e.g. `spoon.ChromeProfileSwitcher._windows.wf == nil`.
obj._windows = windows

local HAMMERSPOON_BUNDLE_ID = "org.hammerspoon.Hammerspoon"

local HOME = os.getenv("HOME")
local DEFAULT_USER_DATA_DIR = HOME .. "/Library/Application Support/Google/Chrome"

-- Defaults for the scalar settings; _validateConfig() falls back to these.
local DEFAULTS = {
  chromeAppName     = "Google Chrome",
  chromeUserDataDir = DEFAULT_USER_DATA_DIR,
  timeout           = 10,
  spaceSwitchDelay  = 0.3,
}

-- grid settings that are colors (parsed like `colors` values).
local GRID_COLOR_KEYS = { background = true, flashColor = true, addressColor = true, badgeColor = true }

-- `t` if it is a table, else {} (so a bad value set after start() can't throw).
local function tableOr(t)
  return type(t) == "table" and t or {}
end

-- `self.chromeUserDataDir` if it is a non-empty string, else the default. start() validates the
-- setting; this only keeps show() before start() (or a bad value set later) from throwing.
local function userDataDir(self)
  local dir = self.chromeUserDataDir
  if type(dir) == "string" and dir ~= "" then return dir end
  return DEFAULTS.chromeUserDataDir
end

local INTERNAL_ERROR_ALERT = "ChromeProfileSwitcher: internal error, see the Hammerspoon console"

--- ChromeProfileSwitcher.colors
--- Variable
--- Per-profile cell colors keyed by profile directory, e.g. `{ ["Profile 2"] = "#0052CC" }`.
--- A color is `"#RRGGBB"`, `"RRGGBB"`, `"#RGB"` or an `hs.drawing.color` table
--- (`{red=, green=, blue=}`, `{hex="#…"}` or `{white=}`, each with an optional `alpha`).
--- Overrides Chrome's own profile color; profiles not listed keep Chrome's color.
--- Defaults to `{}`.
obj.colors = {}

--- ChromeProfileSwitcher.order
--- Variable
--- Profile directories shown first in the grid, in this order, e.g. `{ "Profile 2", "Default" }`.
--- The remaining profiles follow in natural directory order (`Default`, `Profile 1`, `Profile 2`, …).
--- Defaults to `{}`.
obj.order = {}

--- ChromeProfileSwitcher.hidden
--- Variable
--- Profile directories left out of the grid entirely, e.g. `{ "Profile 1" }`. Defaults to `{}`.
obj.hidden = {}

--- ChromeProfileSwitcher.profileKeys
--- Variable
--- Optional "quick keys" mode: the profiles to show, by name, each with a single key that
--- activates it with one press while the popup is open. An ordered array, e.g.
--- ```
--- spoon.ChromeProfileSwitcher.profileKeys = {
---   { name = "Work",     key = "w" },
---   { name = "Personal", key = "p" },
---   { name = "Prod AWS", key = "a" },
--- }
--- ```
--- `name` is the profile's name as Chrome shows it (and `printProfiles()` prints it), compared
--- exactly; a profile directory (`"Profile 2"`) also works. `key` is one letter `a`–`z` or digit
--- `0`–`9`, case-insensitive. Only the listed profiles are shown, in this order, each tile showing
--- its key. A name that matches no Chrome profile (or a hidden one) is left off the grid with a
--- warning; an invalid or repeated key is skipped with a warning. `order` is ignored in this mode;
--- `hidden` and `colors` still apply. If no entry matches a profile, the normal two-key grid is
--- shown. Defaults to `{}` (the normal two-key grid).
obj.profileKeys = {}

--- ChromeProfileSwitcher.chromeAppName
--- Variable
--- The Chrome application name, used to find its windows and with `open -a` to launch a profile.
--- Defaults to `"Google Chrome"`. The window tracker is per app, so call `start()` again after
--- changing it.
obj.chromeAppName = DEFAULTS.chromeAppName

--- ChromeProfileSwitcher.chromeUserDataDir
--- Variable
--- Chrome's user data directory (the folder that contains `Local State`).
--- Defaults to `~/Library/Application Support/Google/Chrome`.
obj.chromeUserDataDir = DEFAULTS.chromeUserDataDir

--- ChromeProfileSwitcher.timeout
--- Variable
--- Seconds without a key press before the popup closes by itself. Must be greater than 0.
--- Defaults to `10`.
obj.timeout = DEFAULTS.timeout

--- ChromeProfileSwitcher.spaceSwitchDelay
--- Variable
--- Seconds to wait after switching to another Space before focusing the profile's window.
--- Must be 0 or more. Defaults to `0.3`.
obj.spaceSwitchDelay = DEFAULTS.spaceSwitchDelay

--- ChromeProfileSwitcher.preferredScreenName
--- Variable
--- Name of the screen (as `hs.screen:name()` reports it, e.g. `"LG HDR 4K"`) to show the popup
--- on, or `nil` to use the screen with the focused window. When no connected screen has that
--- name, the screen with the focused window is used. Checked on every popup, so connecting or
--- disconnecting a monitor needs no restart. To list the connected screen names, run
--- `hs.fnutils.each(hs.screen.allScreens(), function(s) print(s:name()) end)` in the
--- Hammerspoon Console. See `setPreferredScreen`. Defaults to `nil`.
obj.preferredScreenName = nil

--- ChromeProfileSwitcher.grid
--- Variable
--- Popup size and color overrides, merged over the built-in defaults. Keys: `cellWidth`,
--- `cellHeight`, `gap`, `padding`, `fontSize`, `addressFontSize`, `cornerRadius` (points),
--- `flashDuration` (seconds), `dimAlpha` (0–1), and `background` / `flashColor` / `addressColor`
--- (colors, in any form `colors` accepts). `addressColor` is the color of the column (left) and
--- row (right) letters in each tile; defaults to yellow.
--- E.g. `{ cellWidth = 150, addressColor = "#FFFFFF" }`. Defaults to `{}`.
obj.grid = {}

--- ChromeProfileSwitcher.defaultHotkeys
--- Variable
--- Default hotkey mapping. `show` opens the profile popup.
obj.defaultHotkeys = { show = { { "ctrl", "alt" }, "p" } }

--- ChromeProfileSwitcher:init()
--- Method
--- Initializes the Spoon. `hs.loadSpoon` calls it; you don't need to call it yourself.
---
--- Parameters:
---  * None
---
--- Returns:
---  * The ChromeProfileSwitcher object
function obj:init()
  self._started = false
  return self
end

--- ChromeProfileSwitcher:bindHotkeys(mapping)
--- Method
--- Binds hotkeys. `mapping` is a table like `{ show = {{"ctrl","alt"}, "p"} }`.
--- Calling it again replaces the previous bindings; with no argument it binds `defaultHotkeys`.
---
--- Parameters:
---  * mapping - (optional) a table mapping action names (`show`) to `{ mods, key }` pairs
---
--- Returns:
---  * The ChromeProfileSwitcher object
function obj:bindHotkeys(mapping)
  local spec = { show = function() self:_safely("show", self.show, self) end }
  hs.spoons.bindHotkeysToSpec(spec, mapping or self.defaultHotkeys)
  return self
end

--- ChromeProfileSwitcher:setPreferredScreen(name)
--- Method
--- Shows the popup on the screen with this name (see `preferredScreenName`). Takes effect on
--- the next popup.
---
--- Parameters:
---  * name - a screen name as `hs.screen:name()` reports it, or `nil` for the screen with the
---    focused window
---
--- Returns:
---  * The ChromeProfileSwitcher object
function obj:setPreferredScreen(name)
  self.preferredScreenName = name
  self.logger.i(string.format("preferred screen set to: %s", tostring(name)))
  return self
end

--- ChromeProfileSwitcher:start()
--- Method
--- Checks the configuration variables (logging a warning for each problem, and resetting invalid
--- values to their defaults), then starts tracking Chrome's windows on every Space, so the most
--- recently used window of a profile can be brought forward. Safe to call repeatedly (the
--- tracker is replaced).
---
--- Parameters:
---  * None
---
--- Returns:
---  * The ChromeProfileSwitcher object
function obj:start()
  self:_validateConfig()
  windows.start(self.chromeAppName)
  self._started = true
  self.logger.i("started")
  return self
end

--- ChromeProfileSwitcher:stop()
--- Method
--- Stops tracking Chrome's windows and closes the popup if it is open.
--- Safe to call repeatedly, and before `start()`.
---
--- Parameters:
---  * None
---
--- Returns:
---  * The ChromeProfileSwitcher object
function obj:stop()
  self:_close()
  windows.stop()
  self._started = false
  self.logger.i("stopped")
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

-- Reads Chrome's `Local State` (on every call, so profile changes are picked up without a
-- reload) and returns the ordered profile list, or nil after alerting and logging an error.
function obj:_loadProfiles()
  local path = userDataDir(self) .. "/Local State"
  local ok, data = pcall(hs.json.read, path)
  if not ok or type(data) ~= "table" then
    self.logger.e("cannot read " .. path)
    hs.alert.show("ChromeProfileSwitcher: cannot read Chrome's Local State")
    return nil
  end
  local list, warnings = profiles.parse(data, {
    order = tableOr(self.order),
    hidden = tableOr(self.hidden),
  })
  for _, w in ipairs(warnings) do self:_warnOnce(w) end
  if not list then
    self.logger.e("unexpected Local State format in " .. path)
    hs.alert.show("ChromeProfileSwitcher: unexpected format in Chrome's Local State")
    return nil
  end
  return profiles.applyColors(list, tableOr(self.colors))
end

-- Logs `msg` as a warning unless it was already logged since the last _validateConfig().
-- Keeps per-popup warnings (e.g. an unknown dir in `order`) from repeating on every show().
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
  for _, field in ipairs({ "colors", "order", "hidden", "profileKeys", "grid" }) do
    if type(self[field]) ~= "table" then
      warn(string.format("%s: expected a table, got %s; using {}", field, type(self[field])))
      self[field] = {}
    end
  end
  for _, field in ipairs({ "chromeAppName", "chromeUserDataDir" }) do
    local v = self[field]
    if type(v) ~= "string" or v == "" then
      warn(string.format("%s: expected a non-empty string, got %s; using %q",
        field, type(v) == "string" and '""' or type(v), DEFAULTS[field]))
      self[field] = DEFAULTS[field]
    end
  end
  local psn = self.preferredScreenName
  if psn ~= nil and (type(psn) ~= "string" or psn == "") then
    warn(string.format("preferredScreenName: expected a non-empty string or nil, got %s; using the screen with the focused window",
      type(psn) == "string" and '""' or type(psn)))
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
  checkNumber("spaceSwitchDelay", function(v) return v >= 0 end, ">= 0")
  local _, keyWarnings = quickkeys.validate(self.profileKeys)
  for _, w in ipairs(keyWarnings) do warn(w) end

  -- 3. Profile dirs and colors, against Local State
  local path = self.chromeUserDataDir .. "/Local State"
  local ok, data = pcall(hs.json.read, path)
  if not ok or type(data) ~= "table" then
    warn("cannot read " .. path .. "; profile dirs in colors, order and hidden not checked")
  else
    local parsed, parseWarnings = profiles.parse(data, { order = self.order, hidden = self.hidden })
    for _, w in ipairs(parseWarnings) do warn(w) end
    if parsed and #self.profileKeys > 0 then
      local _, _, resolveWarnings = quickkeys.resolve(self.profileKeys, parsed)
      -- validate's warnings were added above; keep only the ones about matching profiles
      local seen = {}
      for _, w in ipairs(keyWarnings) do seen[w] = true end
      for _, w in ipairs(resolveWarnings) do
        if not seen[w] then warn(w) end
      end
    end
    for _, w in ipairs(profiles.configWarnings(data, { colors = self.colors, hidden = self.hidden })) do
      warn(w)
    end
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
      local _, err = profiles.parseColor(v)
      if err then warn("grid." .. k .. ": " .. err .. "; using the default") end
    elseif type(default) == "number" and (type(v) ~= "number" or v < 0) then
      warn("grid." .. k .. ": must be a number >= 0, got " .. tostring(v) .. "; using the default")
    end
  end

  -- 5. Chrome app (best effort)
  local app = self.chromeAppName .. ".app"
  if not hs.fs.attributes("/Applications/" .. app) and not hs.fs.attributes(HOME .. "/Applications/" .. app) then
    warn("chromeAppName: '" .. app .. "' not found in /Applications or ~/Applications; is the name right?")
  end

  for _, w in ipairs(warnings) do self:_warnOnce(w) end
  return warnings
end

-- Options passed to windows.activate by _choose.
function obj:_activateOpts()
  local dir = userDataDir(self)
  return {
    spaceSwitchDelay = self.spaceSwitchDelay,
    chromeUserDataDir = dir,
    chromeUserDataDirIsCustom = dir ~= DEFAULT_USER_DATA_DIR,
  }
end

-- Options passed to grid.new: the valid settings from `self.grid` (known keys only; colors
-- parsed into tables; numbers >= 0), with `extra` (e.g. onSelect, screen) laid over them. Invalid
-- settings are dropped so the defaults apply; _validateConfig() warns about them.
-- grid.new merges the result over grid.defaults.
function obj:_gridOpts(extra)
  local o = {}
  for k, v in pairs(tableOr(self.grid)) do
    local default = grid.defaults[k]
    if GRID_COLOR_KEYS[k] then
      o[k] = profiles.parseColor(v) -- nil (dropped) when invalid
    elseif type(default) == "number" then
      if type(v) == "number" and v >= 0 then o[k] = v end
    elseif default ~= nil then
      o[k] = v
    end
  end
  for k, v in pairs(extra or {}) do o[k] = v end
  return o
end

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

--- ChromeProfileSwitcher:show()
--- Method
--- Shows the profile chooser popup. Type a column letter (`A`–`D`, on the left of each tile)
--- then a row letter (on the right) to activate a profile, or click its cell. An invalid
--- letter flashes the popup. Delete goes back to choosing a column. When `profileKeys` is set,
--- only those profiles are shown, each with its key on the left, and one press of that key
--- activates it (an unbound key flashes; Delete does nothing). Esc, switching to another
--- app, or `timeout` seconds without a key close it. Calling `show()` while the popup is open
--- closes it. The popup opens on `preferredScreenName` if it is connected, else on the screen
--- with the focused window.
---
--- After a selection, the most recently used window of that profile comes forward (switching
--- to its Space if needed). If the profile has no window, a new one opens in that profile.
---
--- Parameters:
---  * None
---
--- Returns:
---  * None
function obj:show()
  if self._grid then return self:_close() end -- pressing the hotkey again toggles it off

  local list = self:_loadProfiles()
  if not list then return end -- _loadProfiles has already alerted
  if #list == 0 then
    hs.alert.show("No Chrome profiles found")
    return
  end
  -- Quick-keys mode: only the profiles in `profileKeys`, one key each. The full list is kept
  -- for windows.activate, so title matching still sees every profile ("AWS" vs "Prod AWS").
  local quick = false
  if #tableOr(self.profileKeys) > 0 then
    local quickList, keyToIndex, warnings = quickkeys.resolve(self.profileKeys, list)
    for _, w in ipairs(warnings) do self:_warnOnce(w) end
    if #quickList > 0 then
      quick = true
      self._allProfiles, self._keyMap = list, keyToIndex
      list = quickList
    else
      self:_warnOnce("profileKeys: no entry matches a Chrome profile; showing the normal grid")
    end
  end

  local limit = matcher.COLUMNS * matcher.MAX_ROWS
  if #list > limit then
    -- once per start(), not on every popup
    self:_warnOnce(string.format("showing the first %d of %d profiles", limit, #list))
  end

  self._profiles = list
  self._sel = (not quick) and selector.new(math.min(#list, limit), matcher) or nil
  -- Stored before show(), so _close() can still delete the canvas if show() throws.
  self._grid = grid.new(list, matcher, self:_gridOpts({
    onSelect = function(i) self:_safely("click", self._choose, self, i) end,
    screen = self:_screen(),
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
  if quick then
    for d = 0, 9 do
      local ch = tostring(d)
      self._modal:bind({}, ch, function() self:_safely("key " .. ch, self._onKey, self, ch) end)
    end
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
end

--- ChromeProfileSwitcher:printProfiles()
--- Method
--- Prints each profile shown in the grid to the Hammerspoon Console as `dir<TAB>name`, in grid
--- order. Use it to find the profile directories that `colors`, `order` and `hidden` are keyed
--- by, and the names that `profileKeys` uses. Profiles listed in `hidden` are left out; remove
--- them from `hidden` to see every profile. Doesn't open the popup.
---
--- Parameters:
---  * None
---
--- Returns:
---  * The list of profiles (tables with `dir` and `displayName` fields), or `nil` if Chrome's
---    `Local State` can't be read (an alert has already been shown)
function obj:printProfiles()
  local list = self:_loadProfiles()
  if not list then return nil end
  for _, p in ipairs(list) do print(p.dir .. "\t" .. tostring(p.displayName)) end
  return list
end

-- Handles one letter (or, in quick-keys mode, digit) key typed while the popup is open.
function obj:_onKey(ch)
  if not self._grid then return end
  if self._keyMap then
    local r = quickkeys.keyAction(self._keyMap, ch)
    if r.action == "select" then
      self:_choose(r.index)
    else
      self._grid:flash()
      self:_restartTimer()
    end
    return
  end
  if not self._sel then return end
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

-- Backspace while the popup is open: back to choosing a column.
function obj:_onBack()
  if self._keyMap or not self._sel or not self._grid then return end -- no column state in quick mode
  self._sel:back()
  self._grid:clearHighlight()
  self:_restartTimer()
end

-- Closes the popup and activates profile `i` (by keyboard or click). A no-op when the popup
-- is already closed (e.g. a deferred click after Esc) or `i` isn't a profile.
function obj:_choose(i)
  local list = self._profiles
  local profile = list and list[i]
  if not profile then return end
  -- every profile (not only the quick-keys subset), so title matching picks the right one
  local all = self._allProfiles or list
  self.logger.i("selected " .. tostring(profile.displayName))
  -- Tear down the modal and canvas FIRST: otherwise the modal still holds the letter keys
  -- while Chrome takes focus, and the app watcher fires during activation.
  self:_close()
  windows.activate(profile, all, matcher, self:_activateOpts())
end

-- Closes the popup and releases its timer, app watcher, modal and canvas. Idempotent, and
-- failure-isolated: the fields are cleared first, and each step runs in its own pcall (logging
-- any error), so one failing step never leaves the modal capturing letters or the canvas up.
-- The modal goes before the canvas, so the letter keys are released first.
function obj:_close()
  local timer, watcher, modal, g = self._timer, self._appWatcher, self._modal, self._grid
  self._timer, self._appWatcher, self._modal, self._grid = nil, nil, nil, nil
  self._sel, self._profiles, self._keyMap, self._allProfiles = nil, nil, nil, nil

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
  -- start() guarantees a positive number; the fallback covers show() before start().
  local timeout = self.timeout
  if type(timeout) ~= "number" or timeout <= 0 then timeout = DEFAULTS.timeout end
  self._timer = hs.timer.doAfter(timeout, function() self:_safely("idle timer", self._close, self) end)
end

return obj
