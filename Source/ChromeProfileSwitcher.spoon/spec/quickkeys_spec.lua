local quickkeys = require("quickkeys")

-- A profile list shaped like profiles.parse output.
local function profilesList()
  return {
    { dir = "Default",   displayName = "Personal" },
    { dir = "Profile 1", displayName = "Work" },
    { dir = "Profile 2", displayName = "AWS" },
    { dir = "Profile 3", displayName = "Prod AWS" },
  }
end

local function contains(warnings, fragment)
  for _, w in ipairs(warnings) do
    if w:find(fragment, 1, true) then return true end
  end
  return false
end

describe("quickkeys.normalizeKey", function()
  it("lower-cases letters and accepts digits", function()
    assert.are.equal("w", quickkeys.normalizeKey("w"))
    assert.are.equal("w", quickkeys.normalizeKey("W"))
    assert.are.equal("3", quickkeys.normalizeKey("3"))
  end)

  it("rejects anything else", function()
    assert.is_nil(quickkeys.normalizeKey(""))
    assert.is_nil(quickkeys.normalizeKey("ab"))
    assert.is_nil(quickkeys.normalizeKey("!"))
    assert.is_nil(quickkeys.normalizeKey(" "))
    assert.is_nil(quickkeys.normalizeKey(nil))
    assert.is_nil(quickkeys.normalizeKey(3))
  end)
end)

describe("quickkeys.validate", function()
  it("passes a valid list unchanged with no warnings", function()
    local cleaned, warnings = quickkeys.validate({
      { name = "Work", key = "w" },
      { name = "Personal", key = "P" },
      { name = "AWS", key = "1" },
    })
    assert.are.same({
      { name = "Work", key = "w" },
      { name = "Personal", key = "p" },
      { name = "AWS", key = "1" },
    }, cleaned)
    assert.are.same({}, warnings)
  end)

  it("treats nil as empty and warns about a non-table", function()
    assert.are.same({}, (quickkeys.validate(nil)))
    local cleaned, warnings = quickkeys.validate("Work")
    assert.are.same({}, cleaned)
    assert.is_true(contains(warnings, "expected a table"))
  end)

  it("drops entries that aren't tables or have no name", function()
    local cleaned, warnings = quickkeys.validate({
      "Work",
      { key = "a" },
      { name = "", key = "b" },
      { name = "Ok", key = "c" },
    })
    assert.are.same({ { name = "Ok", key = "c" } }, cleaned)
    assert.are.equal(3, #warnings)
    assert.is_true(contains(warnings, "profileKeys[1]"))
    assert.is_true(contains(warnings, "profileKeys[2]: missing or empty name"))
    assert.is_true(contains(warnings, "profileKeys[3]: missing or empty name"))
  end)

  it("drops a bad key", function()
    local cleaned, warnings = quickkeys.validate({
      { name = "Work", key = "ww" },
      { name = "Home" },
      { name = "AWS", key = "!" },
    })
    assert.are.same({}, cleaned)
    assert.are.equal(3, #warnings)
    assert.is_true(contains(warnings, "'Work' has an invalid key"))
  end)

  it("keeps the first of a duplicate key", function()
    local cleaned, warnings = quickkeys.validate({
      { name = "Work", key = "w" },
      { name = "Web", key = "W" },
    })
    assert.are.same({ { name = "Work", key = "w" } }, cleaned)
    assert.is_true(contains(warnings, "key 'w' of 'Web' is already used by 'Work'"))
  end)

  it("keeps the first of a duplicate name", function()
    local cleaned, warnings = quickkeys.validate({
      { name = "Work", key = "w" },
      { name = "Work", key = "x" },
    })
    assert.are.same({ { name = "Work", key = "w" } }, cleaned)
    assert.is_true(contains(warnings, "'Work' is listed more than once"))
  end)
end)

describe("quickkeys.resolve", function()
  it("keeps entry order, matches by display name and adds keyLabel", function()
    local list = profilesList()
    local q, keys, warnings = quickkeys.resolve({
      { name = "Prod AWS", key = "a" },
      { name = "Work", key = "w" },
    }, list)
    assert.are.same({}, warnings)
    assert.are.equal(2, #q)
    assert.are.equal("Profile 3", q[1].dir)
    assert.are.equal("A", q[1].keyLabel)
    assert.are.equal("Profile 1", q[2].dir)
    assert.are.equal("W", q[2].keyLabel)
    assert.are.same({ a = 1, w = 2 }, keys)
  end)

  it("falls back to a profile dir", function()
    local q, keys, warnings = quickkeys.resolve({ { name = "Profile 2", key = "2" } }, profilesList())
    assert.are.same({}, warnings)
    assert.are.equal("AWS", q[1].displayName)
    assert.are.same({ ["2"] = 1 }, keys)
  end)

  it("prefers a display name over a dir", function()
    local list = profilesList()
    list[#list + 1] = { dir = "Profile 9", displayName = "Default" }
    local q = quickkeys.resolve({ { name = "Default", key = "d" } }, list)
    assert.are.equal("Profile 9", q[1].dir)
  end)

  it("leaves a missing name off the grid with a warning", function()
    local q, keys, warnings = quickkeys.resolve({
      { name = "Wrok", key = "w" },
      { name = "AWS", key = "a" },
    }, profilesList())
    assert.are.equal(1, #q)
    assert.are.equal("Profile 2", q[1].dir)
    assert.are.same({ a = 1 }, keys)
    assert.are.same({ "profileKeys: no Chrome profile named 'Wrok'; left off the grid" }, warnings)
  end)

  it("warns about a shared display name and uses the first in natural dir order", function()
    local list = {
      { dir = "Profile 10", displayName = "Work" },
      { dir = "Profile 2", displayName = "Work" },
    }
    local q, _, warnings = quickkeys.resolve({ { name = "Work", key = "w" } }, list)
    assert.are.equal("Profile 2", q[1].dir)
    assert.is_true(contains(warnings, "2 Chrome profiles are named 'Work'; using 'Profile 2'"))
  end)

  it("keeps the first entry when two entries reach the same profile", function()
    local q, _, warnings = quickkeys.resolve({
      { name = "Work", key = "w" },
      { name = "Profile 1", key = "x" },
    }, profilesList())
    assert.are.equal(1, #q)
    assert.is_true(contains(warnings, "'Profile 1' is the same profile as 'Work'"))
  end)

  it("does not mutate the input profiles", function()
    local list = profilesList()
    local q = quickkeys.resolve({ { name = "Work", key = "w" } }, list)
    assert.is_nil(list[2].keyLabel)
    assert.are_not.equal(list[2], q[1])
    assert.are.same(profilesList(), list)
  end)

  it("returns an empty list when nothing resolves", function()
    local q, keys, warnings = quickkeys.resolve({ { name = "Nope", key = "n" } }, profilesList())
    assert.are.same({}, q)
    assert.are.same({}, keys)
    assert.are.equal(1, #warnings)
  end)

  it("includes validate's warnings", function()
    local _, _, warnings = quickkeys.resolve({ { name = "Work", key = "??" } }, profilesList())
    assert.is_true(contains(warnings, "invalid key"))
  end)
end)

describe("quickkeys.keyAction", function()
  local keys = { w = 1, ["3"] = 2 }

  it("selects a bound key, case-insensitively", function()
    assert.are.same({ action = "select", index = 1 }, quickkeys.keyAction(keys, "w"))
    assert.are.same({ action = "select", index = 1 }, quickkeys.keyAction(keys, "W"))
    assert.are.same({ action = "select", index = 2 }, quickkeys.keyAction(keys, "3"))
  end)

  it("rejects an unbound or invalid key", function()
    assert.are.same({ action = "invalid" }, quickkeys.keyAction(keys, "x"))
    assert.are.same({ action = "invalid" }, quickkeys.keyAction(keys, "escape"))
    assert.are.same({ action = "invalid" }, quickkeys.keyAction(nil, "w"))
  end)
end)
