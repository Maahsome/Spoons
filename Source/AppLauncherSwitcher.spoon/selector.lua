-- Shared with ChromeProfileSwitcher, AppLauncherSwitcher, AppWindowSwitcher. Edit in ChromeProfileSwitcher.spoon and run 'make sync-shared'.
--
-- selector.lua: the popup's two-key selection state machine.
--
-- The first letter picks a column (A..COLUMNS) and the second picks a row; together they
-- address one item. States: "idle" (choosing a column), "column" (choosing a row in `col`)
-- and "done" (an item was selected; every further key is invalid). An invalid key never
-- changes state. In the "column" state every letter is a row letter, so pressing the same
-- letter twice means that column and that row; back() is the only way to re-pick a column.
-- No Hammerspoon dependencies, so it can be unit-tested with busted.

local S = {}
S.__index = S

-- A new selector in the "idle" state.
-- count: number of items in the grid (already clamped to COLUMNS * MAX_ROWS by the
-- caller); m: an address.lua instance, or anything else with COLUMNS, number and
-- addressToIndex (the grid fills row-major).
function S.new(count, m)
  return setmetatable({ count = count, m = m, state = "idle", col = nil }, S)
end

-- Feeds one key and returns what the popup should do:
--   { action = "column", col = c }   -- highlight column c (state is now "column")
--   { action = "select", index = i } -- activate item i (state is now "done")
--   { action = "invalid" }           -- flash; the state is unchanged
-- `letter` is case-insensitive; anything that isn't a single letter is invalid.
function S:key(letter)
  if self.state == "done" then return { action = "invalid" } end
  local n = self.m.number(letter)
  if not n then return { action = "invalid" } end
  if self.state == "idle" then
    -- column n is non-empty iff its first-row cell exists, i.e. n <= count
    if n <= self.m.COLUMNS and n <= self.count then
      self.state, self.col = "column", n
      return { action = "column", col = n }
    end
    return { action = "invalid" }
  end
  -- "column": n is a row letter
  local i = self.m.addressToIndex(self.col, n, self.count)
  if i then
    self.state = "done"
    return { action = "select", index = i }
  end
  return { action = "invalid" }
end

-- Goes back from "column" to "idle" (Delete). Other states are unchanged.
-- Returns the new state.
function S:back()
  if self.state == "column" then self.state, self.col = "idle", nil end
  return self.state
end

-- Returns to "idle" from any state, including "done".
function S:reset()
  self.state, self.col = "idle", nil
end

return S
