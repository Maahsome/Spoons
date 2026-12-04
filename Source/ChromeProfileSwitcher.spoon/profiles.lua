-- profiles.lua: pure parser for Chrome's `Local State` profile list.
--
-- No Hammerspoon dependencies, so it can be unit-tested with busted. All knowledge of
-- `Local State` field names lives in this file, so there is one place to fix if Chrome
-- changes them.

local M = {}

-- Fallback palette (0..1 RGB), used when a profile has no color in Local State.
-- Same shape as the Chrome-derived colors (red/green/blue/alpha).
M.palette = {
  { red = 0.26, green = 0.52, blue = 0.96, alpha = 1 },
  { red = 0.20, green = 0.66, blue = 0.33, alpha = 1 },
  { red = 0.98, green = 0.74, blue = 0.02, alpha = 1 },
  { red = 0.92, green = 0.26, blue = 0.21, alpha = 1 },
  { red = 0.61, green = 0.35, blue = 0.71, alpha = 1 },
  { red = 0.00, green = 0.59, blue = 0.65, alpha = 1 },
}

-- The name Chrome shows in its Profiles menu and window titles.
-- A profile still on its default name ("Your Chrome") shows the account's given name.
function M.displayName(p)
  local given = p.gaia_given_name or ""
  if p.is_using_default_name and given ~= "" then return given end
  return p.name or ""
end

-- Signed 32-bit ARGB integer -> { red, green, blue, alpha } in 0..1.
-- Accepts integral floats (JSON decoders may produce them). Chrome's alpha byte is
-- ignored on purpose: cells are always drawn opaque.
function M.argbToColor(n)
  if type(n) ~= "number" then return nil end
  local i = math.tointeger(n)
  if not i then return nil end
  local rgb = i & 0xFFFFFF -- masks the sign/alpha bits away
  return {
    red   = ((rgb >> 16) & 0xFF) / 255,
    green = ((rgb >>  8) & 0xFF) / 255,
    blue  = ( rgb        & 0xFF) / 255,
    alpha = 1,
  }
end

-- "Default" < "Profile 1" < "Profile 2" < "Profile 10" (natural order, not lexical).
-- Anything else sorts last; ties break on the dir name.
local function dirSortKey(dir)
  if dir == "Default" then return -1 end
  return tonumber(dir:match("^Profile (%d+)$")) or math.huge
end

local function copyColor(c)
  return { red = c.red, green = c.green, blue = c.blue, alpha = c.alpha }
end

-- Parse a decoded `Local State` table into an ordered profile list.
-- opts: { order = { dir, ... }, hidden = { dir, ... } }
-- Returns: list, warnings
--   list     - array of { dir, name, displayName, color, colorSource, ambiguous? },
--              or nil if the table has no profile list
--   warnings - array of strings (always a table, possibly empty)
function M.parse(localState, opts)
  opts = opts or {}
  local profile = type(localState) == "table" and localState.profile
  local cache = type(profile) == "table" and profile.info_cache
  if type(cache) ~= "table" then return nil, { "Local State has no profile.info_cache" } end

  local warnings = {}
  local function warn(msg) warnings[#warnings + 1] = msg end

  local hidden = {}
  for _, d in ipairs(opts.hidden or {}) do hidden[d] = true end

  local byDir, known = {}, {}
  for dir, p in pairs(cache) do
    if type(dir) ~= "string" or type(p) ~= "table" then
      warn("info_cache entry '" .. tostring(dir) .. "' is not a profile table, skipped")
    else
      known[dir] = true
      if not hidden[dir] then
        local color = M.argbToColor(p.profile_highlight_color) or M.argbToColor(p.default_avatar_fill_color)
        byDir[dir] = {
          dir = dir,
          name = p.name,
          displayName = M.displayName(p),
          color = color,
          colorSource = color and "chrome" or nil,
        }
      end
    end
  end

  -- Ordering: explicit order first, then the rest naturally sorted by dir.
  local list, used = {}, {}
  for _, dir in ipairs(opts.order or {}) do
    if byDir[dir] then
      if not used[dir] then
        list[#list + 1] = byDir[dir]
        used[dir] = true
      end
    elseif known[dir] then
      warn("order: profile dir '" .. tostring(dir) .. "' is hidden")
    else
      warn("order: unknown profile dir '" .. tostring(dir) .. "'")
    end
  end
  local rest = {}
  for dir, p in pairs(byDir) do
    if not used[dir] then rest[#rest + 1] = p end
  end
  table.sort(rest, function(a, b)
    local ka, kb = dirSortKey(a.dir), dirSortKey(b.dir)
    if ka ~= kb then return ka < kb end
    return a.dir < b.dir
  end)
  for _, p in ipairs(rest) do list[#list + 1] = p end

  -- Palette fallback, assigned by final position so it is deterministic.
  for i, p in ipairs(list) do
    if not p.color then
      p.color = copyColor(M.palette[(i - 1) % #M.palette + 1])
      p.colorSource = "palette"
    end
  end

  -- Duplicate display names break window-title matching (iteration 02): flag every
  -- profile that shares a name, and warn once per collision.
  local first = {}
  for _, p in ipairs(list) do
    local owner = first[p.displayName]
    if owner then
      warn("duplicate display name '" .. p.displayName .. "' (" .. owner.dir .. ", " .. p.dir .. ")")
      owner.ambiguous = true
      p.ambiguous = true
    else
      first[p.displayName] = p
    end
  end

  return list, warnings
end

-- Formats a config value for a warning: strings quoted, tables as their sorted keys (never
-- an address), everything else with tostring.
local function describe(value)
  if type(value) == "string" then return string.format("%q", value) end
  if type(value) == "table" then
    local keys = {}
    for k in pairs(value) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    return "table {" .. table.concat(keys, ", ") .. "}"
  end
  return tostring(value)
end

-- "#RRGGBB", "RRGGBB", "#RGB" or "RGB" (any case) -> red, green, blue in 0..1, or nil.
local function parseHex(s)
  if type(s) ~= "string" then return nil end
  local hex = s:match("^#?(%x%x%x%x%x%x)$")
  if not hex then
    local short = s:match("^#?(%x%x%x)$")
    if not short then return nil end
    hex = short:gsub("%x", "%0%0")
  end
  return tonumber(hex:sub(1, 2), 16) / 255,
         tonumber(hex:sub(3, 4), 16) / 255,
         tonumber(hex:sub(5, 6), 16) / 255
end

-- Parse a user color into { red, green, blue, alpha } (0..1). Always returns a new table.
-- Accepts "#RRGGBB", "RRGGBB", "#RGB", "RGB", or a Hammerspoon drawing-color table:
-- { red, green, blue [, alpha] } (missing components are 0), { hex [, alpha] } or
-- { white [, alpha] }. Alpha defaults to 1.
-- Returns: color, or nil plus "invalid color: <value>".
function M.parseColor(value)
  local function invalid() return nil, "invalid color: " .. describe(value) end

  if type(value) == "string" then
    local r, g, b = parseHex(value)
    if not r then return invalid() end
    return { red = r, green = g, blue = b, alpha = 1 }
  end
  if type(value) ~= "table" then return invalid() end

  local alpha = value.alpha
  if alpha == nil then
    alpha = 1
  elseif type(alpha) ~= "number" then
    return invalid()
  end

  if value.hex ~= nil then
    local r, g, b = parseHex(value.hex)
    if not r then return invalid() end
    return { red = r, green = g, blue = b, alpha = alpha }
  end
  if value.white ~= nil then
    if type(value.white) ~= "number" then return invalid() end
    return { red = value.white, green = value.white, blue = value.white, alpha = alpha }
  end
  if value.red == nil and value.green == nil and value.blue == nil then return invalid() end
  local out = { alpha = alpha }
  for _, k in ipairs({ "red", "green", "blue" }) do
    local v = value[k]
    if v == nil then
      v = 0
    elseif type(v) ~= "number" then
      return invalid()
    end
    out[k] = v
  end
  return out
end

-- Apply per-profile color overrides (`colors[dir]`) to a parsed profile list, in place.
-- A valid override sets `color` (a fresh table) and `colorSource = "config"`. Invalid colors and
-- dirs not in the list are skipped silently; the config check reports them once.
-- Returns: list
function M.applyColors(list, colors)
  if type(list) ~= "table" or type(colors) ~= "table" then return list end
  for _, p in ipairs(list) do
    local value = colors[p.dir]
    if value ~= nil then
      local color = M.parseColor(value)
      if color then
        p.color = color
        p.colorSource = "config"
      end
    end
  end
  return list
end

-- Config problems that can be found from `Local State` alone (no side effects).
-- cfg: { colors = { [dir] = color }, hidden = { dir, ... } }. `order` is checked by parse().
-- Returns: array of warning strings (possibly empty)
function M.configWarnings(localState, cfg)
  cfg = cfg or {}
  local warnings = {}
  local profile = type(localState) == "table" and localState.profile
  local cache = type(profile) == "table" and profile.info_cache
  local known = {}
  if type(cache) == "table" then
    for dir in pairs(cache) do known[dir] = true end
  end

  if type(cfg.colors) == "table" then
    local dirs = {}
    for dir in pairs(cfg.colors) do dirs[#dirs + 1] = dir end
    table.sort(dirs, function(a, b) return tostring(a) < tostring(b) end)
    for _, dir in ipairs(dirs) do
      if not known[dir] then
        warnings[#warnings + 1] = "colors: unknown profile dir '" .. tostring(dir) .. "'"
      end
      local _, err = M.parseColor(cfg.colors[dir])
      if err then
        warnings[#warnings + 1] = "colors['" .. tostring(dir) .. "']: " .. err
      end
    end
  end

  if type(cfg.hidden) == "table" then
    for _, dir in ipairs(cfg.hidden) do
      if not known[dir] then
        warnings[#warnings + 1] = "hidden: unknown profile dir '" .. tostring(dir) .. "'"
      end
    end
  end

  return warnings
end

return M
