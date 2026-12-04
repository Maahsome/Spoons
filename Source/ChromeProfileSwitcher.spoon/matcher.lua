-- matcher.lua: pure helpers for title matching, plus the popup's grid addressing.
--
-- Title matching maps a Chrome window title to a profile. Grid addressing (from address.lua,
-- re-exported here) maps a profile's position in the list to the popup's column/row letters
-- and back, and picks a readable label color for a cell. No Hammerspoon dependencies apart
-- from loading address.lua, so it can be unit-tested with busted.

-- Under Hammerspoon, address.lua is loaded from this Spoon's folder. Without `hs` (busted),
-- it is required, so put the Spoon's folder on package.path (see .busted).
local address = hs and dofile(hs.spoons.resourcePath("address.lua")) or require("address")

local M = {}

-- Chrome ends every normal window title with "<page title> - Google Chrome - <profile name>"
-- when more than one profile exists.
M.titleInfix = " - Google Chrome - "

local DEVTOOLS_PREFIX = "DevTools - "

-- True when `title` belongs to a DevTools window (which carries no profile suffix).
-- A non-string title returns false.
function M.isDevTools(title)
  return type(title) == "string" and title:sub(1, #DEVTOOLS_PREFIX) == DEVTOOLS_PREFIX
end

-- The profile entry whose display name ends `title`, or nil.
-- profiles: array from profiles.parse (entries need `displayName`). The caller's array is
-- not reordered. Names are compared as plain strings (never as Lua patterns), and the
-- longest display name wins, so "Prod AWS" beats "AWS".
function M.profileForTitle(title, profiles)
  if type(title) ~= "string" or title == "" or M.isDevTools(title) then return nil end
  if type(profiles) ~= "table" then return nil end

  local sorted = {}
  for _, p in ipairs(profiles) do
    -- an empty name would make the suffix just the infix and match any window
    if type(p.displayName) == "string" and p.displayName ~= "" then sorted[#sorted + 1] = p end
  end
  table.sort(sorted, function(a, b) return #a.displayName > #b.displayName end)

  for _, p in ipairs(sorted) do
    local suffix = M.titleInfix .. p.displayName
    if #title >= #suffix and title:sub(-#suffix) == suffix then return p end
  end
  return nil
end

-- Grid addressing ---------------------------------------------------------------------------
--
-- Lives in address.lua (shared with the other switcher Spoons). The fields of a 4-column,
-- 26-row instance are copied onto this module, so matcher.COLUMNS, matcher.indexToAddress
-- etc. keep working for init.lua, grid.lua, selector.lua and windows.lua.

for k, v in pairs(address.new({ columns = 4, maxRows = 26 })) do M[k] = v end

return M
