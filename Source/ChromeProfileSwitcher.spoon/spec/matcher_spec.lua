-- matcher.lua must stay loadable without Hammerspoon: it requires address.lua when `hs` is nil.
local matcher = require("matcher")

describe("matcher", function()
  it("re-exports a 4-column, 26-row address instance", function()
    assert.are.equal(4, matcher.COLUMNS)
    assert.are.equal(26, matcher.MAX_ROWS)
    assert.are.same({ 1, 2 }, { matcher.indexToAddress(5) })
    assert.are.equal(5, matcher.addressToIndex(1, 2, 5))
    assert.are.equal(3, matcher.number("c"))
    assert.are.equal("D", matcher.letter(4))
    assert.are.equal(2, matcher.rowCount(5))
    assert.are.same({ white = 1, alpha = 1 }, matcher.textColorFor({ red = 0, green = 0, blue = 0 }))
  end)

  it("matches a profile by the longest title suffix", function()
    local profiles = { { displayName = "AWS" }, { displayName = "Prod AWS" } }
    local p = matcher.profileForTitle("Inbox - Google Chrome - Prod AWS", profiles)
    assert.are.equal("Prod AWS", p.displayName)
    assert.is_nil(matcher.profileForTitle("DevTools - x - Google Chrome - AWS", profiles))
    assert.is_true(matcher.isDevTools("DevTools - x"))
  end)
end)
