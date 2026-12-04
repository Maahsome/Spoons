-- Shared with ChromeProfileSwitcher, AppLauncherSwitcher, AppWindowSwitcher. Edit in ChromeProfileSwitcher.spoon and run 'make sync-shared'.
--
-- address.lua: grid addressing for the switcher popups.
--
-- A grid is COLUMNS wide and fills row-major: index i (1-based, in item order) sits in
-- column ((i - 1) % COLUMNS) + 1 and row floor((i - 1) / COLUMNS) + 1. Both are shown as
-- letters (1 -> "A"), and an address is typed column first. At most MAX_ROWS rows are drawn.
-- No Hammerspoon dependencies, so it can be unit-tested with busted. Usage:
--
--   local addr = address.new{ columns = 4, maxRows = 26 }
--   addr.indexToAddress(5) --> 1, 2

local A = {}

-- Each of the column and the row is typed as a single letter.
A.MAX_LETTERS = 26

local function checkCount(name, v)
  if type(v) ~= "number" or v ~= math.floor(v) or v < 1 or v > A.MAX_LETTERS then
    error(string.format("address.new: %s must be an integer from 1 to %d, got %s",
      name, A.MAX_LETTERS, tostring(v)), 3)
  end
end

-- A new addressing instance for a grid `columns` wide and at most `maxRows` tall.
-- opts: { columns = 1..26, maxRows = 1..26 }. Throws on anything else.
-- Returns a table with COLUMNS, MAX_ROWS, letter, number, rowCount, indexToAddress,
-- addressToIndex and textColorFor (all called with a dot, not a colon).
function A.new(opts)
  opts = opts or {}
  checkCount("columns", opts.columns)
  checkCount("maxRows", opts.maxRows)
  local columns, maxRows = math.tointeger(opts.columns), math.tointeger(opts.maxRows)
  if columns * maxRows > A.MAX_LETTERS * A.MAX_LETTERS then
    error("address.new: columns * maxRows must be at most 676", 2)
  end

  local M = { COLUMNS = columns, MAX_ROWS = maxRows }

  -- The letter for 1..26 ("A".."Z").
  function M.letter(n) return string.char(64 + n) end

  -- The number (1..26) for a single letter, case-insensitive; nil for anything else.
  function M.number(letter)
    if type(letter) ~= "string" or #letter ~= 1 then return nil end
    local b = letter:upper():byte()
    if b < 65 or b > 90 then return nil end
    return b - 64
  end

  -- Rows needed for `n` items, clamped to MAX_ROWS (0 for 0).
  function M.rowCount(n)
    return math.min(math.ceil(n / M.COLUMNS), M.MAX_ROWS)
  end

  -- Index (1-based) -> column number, row number.
  function M.indexToAddress(i)
    return ((i - 1) % M.COLUMNS) + 1, ((i - 1) // M.COLUMNS) + 1
  end

  -- Column and row numbers -> index, or nil for an empty cell, an address out of range, or
  -- an index past COLUMNS * MAX_ROWS. `count` is the number of items in the grid.
  function M.addressToIndex(col, row, count)
    if col < 1 or col > M.COLUMNS or row < 1 then return nil end
    local i = (row - 1) * M.COLUMNS + col
    if i > count or i > M.COLUMNS * M.MAX_ROWS then return nil end
    return i
  end

  -- Black or white text for a cell of color `c` ({ red, green, blue } in 0..1), whichever
  -- contrasts more by WCAG relative luminance. Missing components count as 0 (callers
  -- normalize other color shapes to RGB first). Returns a new table on every call, because
  -- callers change its alpha.
  function M.textColorFor(c)
    local function lin(v)
      v = v or 0
      return v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
    end
    local L = 0.2126 * lin(c.red) + 0.7152 * lin(c.green) + 0.0722 * lin(c.blue)
    local black, white = (L + 0.05) / 0.05, 1.05 / (L + 0.05)
    return black >= white and { white = 0, alpha = 1 } or { white = 1, alpha = 1 }
  end

  return M
end

return A
