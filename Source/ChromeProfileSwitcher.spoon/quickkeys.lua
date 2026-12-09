-- quickkeys.lua: the popup's optional single-key ("quick keys") mode.
--
-- The user lists profiles by name, each with one key (`profileKeys`). This module checks that
-- list, matches it against the parsed profile list, and maps a typed key to a grid index.
-- No Hammerspoon dependencies, so it can be unit-tested with busted.

local Q = {}

-- The lower-case key for a one-character string in [a-zA-Z0-9], else nil.
function Q.normalizeKey(k)
  if type(k) ~= "string" or not k:match("^[%a%d]$") then return nil end
  return k:lower()
end

-- Checks the shape of `profileKeys` (no profiles needed).
-- entries: array of { name = string, key = string }
-- Returns: cleaned, warnings
--   cleaned  - array of { name, key } (key lower-cased), bad entries dropped, input order kept
--   warnings - array of strings (always a table, possibly empty)
function Q.validate(entries)
  local warnings = {}
  local function warn(msg) warnings[#warnings + 1] = msg end
  if entries == nil then return {}, warnings end
  if type(entries) ~= "table" then
    warn("profileKeys: expected a table, got " .. type(entries) .. "; quick keys off")
    return {}, warnings
  end

  local cleaned, usedKeys, usedNames = {}, {}, {}
  for i, e in ipairs(entries) do
    if type(e) ~= "table" then
      warn(string.format("profileKeys[%d]: expected a table like { name = \"Work\", key = \"w\" }, got %s; skipped", i, type(e)))
    elseif type(e.name) ~= "string" or e.name == "" then
      warn(string.format("profileKeys[%d]: missing or empty name; skipped", i))
    else
      local key = Q.normalizeKey(e.key)
      if not key then
        warn(string.format("profileKeys: '%s' has an invalid key %s (one letter a-z or digit 0-9); skipped",
          e.name, type(e.key) == "string" and string.format("%q", e.key) or tostring(e.key)))
      elseif usedNames[e.name] then
        warn(string.format("profileKeys: '%s' is listed more than once; keeping the first", e.name))
      elseif usedKeys[key] then
        warn(string.format("profileKeys: key '%s' of '%s' is already used by '%s'; skipped",
          key, e.name, usedKeys[key]))
      else
        usedNames[e.name], usedKeys[key] = true, e.name
        cleaned[#cleaned + 1] = { name = e.name, key = key }
      end
    end
  end
  return cleaned, warnings
end

-- "Default" < "Profile 1" < "Profile 2" < "Profile 10"; anything else last, ties on the dir.
local function dirLess(a, b)
  local function k(dir)
    if dir == "Default" then return -1 end
    return tonumber(tostring(dir):match("^Profile (%d+)$")) or math.huge
  end
  local ka, kb = k(a.dir), k(b.dir)
  if ka ~= kb then return ka < kb end
  return tostring(a.dir) < tostring(b.dir)
end

local function shallowCopy(t)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  return out
end

-- Matches `profileKeys` against `list` (from profiles.parse; hidden profiles already left out).
-- Each entry matches a profile's displayName exactly; failing that, its dir. When several
-- profiles share the display name, the first in natural dir order wins.
-- Returns: quickList, keyToIndex, warnings
--   quickList  - shallow copies of the matched profiles, in entry order, each with
--                keyLabel = the key upper-cased
--   keyToIndex - lower-case key -> index in quickList
--   warnings   - validate's warnings, then one per unmatched name or ambiguity
function Q.resolve(entries, list)
  local cleaned, warnings = Q.validate(entries)
  local function warn(msg) warnings[#warnings + 1] = msg end

  local byName, byDir = {}, {}
  for _, p in ipairs(type(list) == "table" and list or {}) do
    if type(p.displayName) == "string" and p.displayName ~= "" then
      byName[p.displayName] = byName[p.displayName] or {}
      table.insert(byName[p.displayName], p)
    end
    if p.dir ~= nil then byDir[p.dir] = p end
  end

  local quickList, keyToIndex, usedDirs = {}, {}, {}
  for _, e in ipairs(cleaned) do
    local p
    local named = byName[e.name]
    if named then
      if #named > 1 then
        local sorted = { table.unpack(named) }
        table.sort(sorted, dirLess)
        p = sorted[1]
        warn(string.format("profileKeys: %d Chrome profiles are named '%s'; using '%s'",
          #named, e.name, tostring(p.dir)))
      else
        p = named[1]
      end
    else
      p = byDir[e.name]
    end

    if not p then
      warn(string.format("profileKeys: no Chrome profile named '%s'; left off the grid", e.name))
    elseif usedDirs[p.dir] then
      warn(string.format("profileKeys: '%s' is the same profile as '%s'; keeping the first",
        e.name, usedDirs[p.dir]))
    else
      usedDirs[p.dir] = e.name
      local q = shallowCopy(p)
      q.keyLabel = e.key:upper()
      quickList[#quickList + 1] = q
      keyToIndex[e.key] = #quickList
    end
  end
  return quickList, keyToIndex, warnings
end

-- Feeds one key in quick mode. Returns, like selector:key,
--   { action = "select", index = i } -- activate quickList[i]
--   { action = "invalid" }           -- flash
-- `ch` is case-insensitive.
function Q.keyAction(keyToIndex, ch)
  local key = Q.normalizeKey(ch)
  local i = key and type(keyToIndex) == "table" and keyToIndex[key]
  if i then return { action = "select", index = i } end
  return { action = "invalid" }
end

return Q
