-- windows.lua: everything that touches Chrome's windows (effectful).
--
-- Owns a long-lived hs.window.filter so focus history builds up from the moment the Spoon
-- starts, finds the most recently used window for a profile, brings it forward (switching
-- Spaces when needed), and opens a new window in a profile when none exists.

local W = {}

W.appName = "Google Chrome"
W.log = hs.logger.new("ChromeProf.win", "info")

local DEFAULT_SPACE_SWITCH_DELAY = 0.3

-- Starts tracking Chrome's windows. Calling it again replaces the previous filter.
function W.start(appName)
  W.stop()
  W.appName = appName or W.appName
  -- new(false) rejects everything, then only Chrome is allowed. No currentSpace
  -- restriction, so windows on every Space are tracked.
  W.wf = hs.window.filter.new(false):setAppFilter(W.appName, {})
  -- a subscription keeps the filter actively tracking focus order
  W.wf:subscribe(hs.window.filter.windowFocused, function() end)
end

-- Stops tracking and cancels a pending delayed focus. Safe to call repeatedly.
function W.stop()
  if W.wf then
    W.wf:unsubscribeAll()
    W.wf = nil
  end
  if W._focusTimer then
    W._focusTimer:stop()
    W._focusTimer = nil
  end
end

-- The most recently used window of `profile`, or nil.
function W.findWindow(profile, profiles, matcher)
  local candidates = W.wf and W.wf:getWindows(hs.window.filter.sortByFocusedLast) or {}
  if #candidates == 0 then
    -- no focus history yet: front-to-back z-order (on-screen only), then everything Chrome has
    candidates = hs.fnutils.filter(hs.window.orderedWindows(), function(w)
      local a = w:application()
      return a and a:name() == W.appName
    end)
    local app = hs.application.get(W.appName)
    if app then
      for _, w in ipairs(app:allWindows()) do
        if not hs.fnutils.contains(candidates, w) then candidates[#candidates + 1] = w end
      end
    end
  end
  for _, w in ipairs(candidates) do
    -- minimized windows report isStandard() inconsistently, so allow them explicitly
    if w:isStandard() or w:isMinimized() then
      local p = matcher.profileForTitle(w:title(), profiles)
      if p and p.dir == profile.dir then return w end
    end
  end
  return nil
end

-- `win` re-resolved by id, or nil if it no longer exists (e.g. closed during a delay).
local function stillThere(win)
  local ok, id = pcall(win.id, win)
  if not ok or not id then return nil end
  return hs.window.get(id)
end

-- Runs fn() for a timer callback; logs instead of raising if it throws (no error dialog,
-- and the caller's state stays consistent).
local function guarded(what, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if not ok then W.log.e(what .. ": " .. tostring(err)) end
end

local function cancelFocusTimer()
  if W._focusTimer then
    W._focusTimer:stop()
    W._focusTimer = nil
  end
end

-- Focuses `win`, then checks once more after a short delay. When Chrome isn't frontmost,
-- activating the app can bring its previous key window forward *after* win:focus()
-- (seen on 2026-11-24 with that window on another display), so focus again if that happened.
local FOCUS_RETRY_DELAY = 0.25
local function focusWindow(win, dir)
  cancelFocusTimer()
  win:focus()
  W._focusTimer = hs.timer.doAfter(FOCUS_RETRY_DELAY, function()
    W._focusTimer = nil
    guarded("focus retry", function()
      local w = stillThere(win)
      if not w then
        W.log.i("window closed before focus: " .. tostring(dir))
        return
      end
      local fw = hs.window.focusedWindow()
      if not fw or fw:id() ~= w:id() then
        W.log.i("focus retry: window " .. w:id())
        w:focus()
      end
    end)
  end)
end

local function isOnActiveSpace(win)
  local active = hs.spaces.activeSpaces() or {} -- { [screenUUID] = spaceID, ... }, one per display
  for _, spaceId in ipairs(hs.spaces.windowSpaces(win) or {}) do
    for _, a in pairs(active) do
      if a == spaceId then return true end
    end
  end
  return false
end

-- Makes `profile` the active Chrome profile. Returns the focused window, or nil when a new
-- window is being launched.
-- opts: { spaceSwitchDelay, chromeUserDataDir, chromeUserDataDirIsCustom }
function W.activate(profile, profiles, matcher, opts)
  opts = opts or {}
  if profile.ambiguous then
    -- two profiles share a display name: a title can't tell them apart, so never focus a
    -- possibly wrong window
    hs.alert.show("Ambiguous profile name '" .. tostring(profile.displayName) .. "', opening a new window")
    W.log.i("launch (ambiguous): " .. profile.dir)
    return W.launch(profile, opts)
  end
  if not hs.application.get(W.appName) then
    W.log.i("launch (" .. W.appName .. " not running): " .. profile.dir)
    return W.launch(profile, opts)
  end

  local win = W.findWindow(profile, profiles, matcher)
  if not win then
    W.log.i("launch (no window): " .. profile.dir)
    return W.launch(profile, opts)
  end

  if win:isMinimized() then win:unminimize() end

  cancelFocusTimer() -- a quick repeat activation wins over a pending one

  if isOnActiveSpace(win) then
    W.log.i("focus: " .. profile.dir .. " window " .. win:id())
    focusWindow(win, profile.dir)
    return win
  end

  local target = (hs.spaces.windowSpaces(win) or {})[1]
  if not target then
    -- focusing lets macOS switch Spaces itself, the best remaining option
    W.log.e("no Space found for " .. profile.dir .. " window " .. win:id() .. "; focusing directly")
    focusWindow(win, profile.dir)
    return win
  end
  W.log.i("gotoSpace " .. tostring(target) .. ": " .. profile.dir .. " window " .. win:id())
  local ok, err = hs.spaces.gotoSpace(target)
  if not ok then
    W.log.e("gotoSpace " .. tostring(target) .. " failed: " .. tostring(err) .. "; focusing directly")
    focusWindow(win, profile.dir)
    return win
  end
  W._focusTimer = hs.timer.doAfter(opts.spaceSwitchDelay or DEFAULT_SPACE_SWITCH_DELAY, function()
    W._focusTimer = nil
    guarded("focus after gotoSpace", function()
      local w = stillThere(win)
      if not w then
        W.log.i("window closed before focus: " .. profile.dir)
        return
      end
      focusWindow(w, profile.dir)
    end)
  end)
  return win
end

-- Opens a new Chrome window in `profile` (starting Chrome if needed).
-- opts: { chromeUserDataDir, chromeUserDataDirIsCustom }
function W.launch(profile, opts)
  -- -n is required: without it `open -a` only activates a running Chrome and drops --args
  local args = { "-na", W.appName, "--args", "--profile-directory=" .. profile.dir }
  if opts and opts.chromeUserDataDirIsCustom then
    args[#args + 1] = "--user-data-dir=" .. opts.chromeUserDataDir
  end
  -- keep a reference so the task isn't garbage-collected while it runs
  local task
  task = hs.task.new("/usr/bin/open", function(code, _, err)
    if W._launchTask == task then W._launchTask = nil end
    if code ~= 0 then
      local msg = "Could not launch " .. tostring(profile.displayName) .. ": "
        .. ((err and err ~= "" and err) or tostring(code))
      W.log.e(msg)
      hs.alert.show(msg)
    end
  end, args)
  local function startFailed(why)
    if W._launchTask == task then W._launchTask = nil end
    local msg = "Could not launch " .. tostring(profile.displayName) .. ": open failed to start"
    W.log.e(msg .. " (" .. why .. ")")
    hs.alert.show(msg)
    return nil
  end
  if not task then return startFailed("hs.task.new returned nil") end
  W._launchTask = task
  W.log.i("open " .. table.concat(args, " "))
  local ok, started = pcall(task.start, task)
  if not ok then return startFailed(tostring(started)) end
  if not started then return startFailed("task:start() returned " .. tostring(started)) end
  return nil
end

return W
