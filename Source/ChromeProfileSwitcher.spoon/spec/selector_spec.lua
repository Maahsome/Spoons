local address = require("address")
local selector = require("selector")

describe("selector", function()
  -- 4 columns: items 1..4 in row A, 5..8 in row B, 9..10 in row C (a partial last row)
  local a = address.new({ columns = 4, maxRows = 26 })

  it("starts idle", function()
    local s = selector.new(10, a)
    assert.are.equal("idle", s.state)
    assert.is_nil(s.col)
  end)

  it("goes idle -> column -> select", function()
    local s = selector.new(10, a)
    assert.are.same({ action = "column", col = 2 }, s:key("b"))
    assert.are.equal("column", s.state)
    assert.are.same({ action = "select", index = 6 }, s:key("B")) -- column B, row B
    assert.are.equal("done", s.state)
  end)

  it("treats the same letter twice as that column and that row", function()
    local s = selector.new(10, a)
    s:key("a")
    assert.are.same({ action = "select", index = 1 }, s:key("a")) -- column A, row A
    local t = selector.new(10, a)
    t:key("b")
    assert.are.same({ action = "select", index = 6 }, t:key("b")) -- column B, row B
  end)

  it("rejects a column past COLUMNS or past the item count", function()
    local s = selector.new(10, a)
    assert.are.same({ action = "invalid" }, s:key("e")) -- only 4 columns
    assert.are.equal("idle", s.state)
    local few = selector.new(2, a)
    assert.are.same({ action = "invalid" }, few:key("c")) -- column C is empty
    assert.are.same({ action = "column", col = 2 }, few:key("b"))
  end)

  it("rejects a row with no item and keeps the column", function()
    local s = selector.new(10, a)
    s:key("d")
    assert.are.same({ action = "invalid" }, s:key("c")) -- D/C would be item 12
    assert.are.equal("column", s.state)
    assert.are.equal(4, s.col)
    assert.are.same({ action = "select", index = 8 }, s:key("b"))
  end)

  it("handles a partial last row", function()
    local s = selector.new(10, a)
    s:key("b")
    assert.are.same({ action = "select", index = 10 }, s:key("c")) -- B/C is the last item
    local t = selector.new(10, a)
    t:key("c")
    assert.are.same({ action = "invalid" }, t:key("c")) -- C/C would be item 11
  end)

  it("rejects anything that isn't a single letter", function()
    local s = selector.new(10, a)
    for _, k in ipairs({ "1", "", "ab", "@", false }) do
      assert.are.same({ action = "invalid" }, s:key(k))
    end
    assert.are.equal("idle", s.state)
    s:key("a")
    assert.are.same({ action = "invalid" }, s:key("9"))
    assert.are.equal("column", s.state)
  end)

  it("goes back from column to idle", function()
    local s = selector.new(10, a)
    s:key("c")
    assert.are.equal("idle", s:back())
    assert.is_nil(s.col)
    assert.are.same({ action = "column", col = 1 }, s:key("a"))
  end)

  it("ignores back() when idle or done", function()
    local s = selector.new(10, a)
    assert.are.equal("idle", s:back())
    s:key("a"); s:key("a")
    assert.are.equal("done", s:back())
  end)

  it("treats every key as invalid once done", function()
    local s = selector.new(10, a)
    s:key("a"); s:key("a")
    for _, k in ipairs({ "a", "b", "z", "1" }) do
      assert.are.same({ action = "invalid" }, s:key(k))
    end
    assert.are.equal("done", s.state)
  end)

  it("resets to idle from any state", function()
    local s = selector.new(10, a)
    s:key("a"); s:key("a")
    s:reset()
    assert.are.equal("idle", s.state)
    assert.are.same({ action = "column", col = 1 }, s:key("a"))
  end)

  it("works with other grid shapes", function()
    local wide = address.new({ columns = 10, maxRows = 10 })
    local s = selector.new(100, wide)
    s:key("j")
    assert.are.same({ action = "select", index = 100 }, s:key("j"))

    local narrow = address.new({ columns = 3, maxRows = 26 })
    local t = selector.new(16, narrow) -- rows A..E full, row F has 1 item
    assert.are.same({ action = "invalid" }, t:key("d"))
    t:key("a")
    assert.are.same({ action = "select", index = 16 }, t:key("f"))
  end)
end)
