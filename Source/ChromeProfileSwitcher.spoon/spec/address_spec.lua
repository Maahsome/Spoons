local address = require("address")

describe("address", function()
  describe("new", function()
    it("exposes COLUMNS and MAX_ROWS", function()
      local a = address.new({ columns = 10, maxRows = 10 })
      assert.are.equal(10, a.COLUMNS)
      assert.are.equal(10, a.MAX_ROWS)
    end)

    it("rejects missing, fractional and out-of-range sizes", function()
      assert.has_error(function() address.new() end)
      assert.has_error(function() address.new({ columns = 4 }) end)
      assert.has_error(function() address.new({ columns = 0, maxRows = 4 }) end)
      assert.has_error(function() address.new({ columns = 27, maxRows = 1 }) end)
      assert.has_error(function() address.new({ columns = 3, maxRows = 27 }) end)
      assert.has_error(function() address.new({ columns = 2.5, maxRows = 4 }) end)
      assert.has_error(function() address.new({ columns = "4", maxRows = 4 }) end)
    end)

    it("accepts the 26 x 26 maximum", function()
      local a = address.new({ columns = 26, maxRows = 26 })
      assert.are.equal(676, a.addressToIndex(26, 26, 676))
    end)

    it("keeps instances independent", function()
      local a = address.new({ columns = 4, maxRows = 26 })
      local b = address.new({ columns = 3, maxRows = 5 })
      assert.are.same({ 1, 2 }, { a.indexToAddress(5) })
      assert.are.same({ 2, 2 }, { b.indexToAddress(5) })
    end)
  end)

  describe("letter and number", function()
    local a = address.new({ columns = 4, maxRows = 26 })

    it("maps 1..26 to A..Z and back, case-insensitively", function()
      for n = 1, 26 do
        local l = a.letter(n)
        assert.are.equal(n, a.number(l))
        assert.are.equal(n, a.number(l:lower()))
      end
      assert.are.equal("A", a.letter(1))
      assert.are.equal("Z", a.letter(26))
    end)

    it("returns nil for anything but a single letter", function()
      assert.is_nil(a.number(""))
      assert.is_nil(a.number("AB"))
      assert.is_nil(a.number("1"))
      assert.is_nil(a.number("@"))
      assert.is_nil(a.number("["))
      assert.is_nil(a.number(nil))
      assert.is_nil(a.number(5))
    end)
  end)

  local shapes = {
    { columns = 4, maxRows = 26 },
    { columns = 10, maxRows = 10 },
    { columns = 3, maxRows = 26 },
    { columns = 3, maxRows = 5 },
    { columns = 1, maxRows = 7 },
  }
  for _, shape in ipairs(shapes) do
    describe(string.format("%dx%d", shape.columns, shape.maxRows), function()
      local a = address.new(shape)
      local cap = shape.columns * shape.maxRows

      it("round-trips every index through its address", function()
        for i = 1, cap do
          local c, r = a.indexToAddress(i)
          assert.is_true(c >= 1 and c <= shape.columns)
          assert.is_true(r >= 1 and r <= shape.maxRows)
          assert.are.equal(i, a.addressToIndex(c, r, cap))
        end
      end)

      it("fills row by row", function()
        assert.are.same({ 1, 1 }, { a.indexToAddress(1) })
        assert.are.same({ shape.columns, 1 }, { a.indexToAddress(shape.columns) })
        assert.are.same({ 1, 2 }, { a.indexToAddress(shape.columns + 1) })
      end)

      it("returns nil past the last item, out of range, or past the grid", function()
        local count = shape.columns + 1 -- one full row plus one cell
        if count <= cap then
          assert.are.equal(count, a.addressToIndex(1, 2, count))
          if shape.columns > 1 then assert.is_nil(a.addressToIndex(2, 2, count)) end
        end
        assert.is_nil(a.addressToIndex(0, 1, cap))
        assert.is_nil(a.addressToIndex(shape.columns + 1, 1, cap))
        assert.is_nil(a.addressToIndex(1, 0, cap))
        assert.is_nil(a.addressToIndex(1, shape.maxRows + 1, cap + 100))
      end)

      it("clamps rowCount to maxRows", function()
        assert.are.equal(0, a.rowCount(0))
        assert.are.equal(1, a.rowCount(1))
        assert.are.equal(1, a.rowCount(shape.columns))
        assert.are.equal(math.min(2, shape.maxRows), a.rowCount(shape.columns + 1))
        assert.are.equal(shape.maxRows, a.rowCount(cap))
        assert.are.equal(shape.maxRows, a.rowCount(cap + 1))
        assert.are.equal(shape.maxRows, a.rowCount(10000))
      end)
    end)
  end

  describe("textColorFor", function()
    local a = address.new({ columns = 4, maxRows = 26 })

    it("picks white on dark and black on light", function()
      assert.are.same({ white = 1, alpha = 1 }, a.textColorFor({ red = 0, green = 0, blue = 0.2 }))
      assert.are.same({ white = 0, alpha = 1 }, a.textColorFor({ red = 1, green = 1, blue = 0.8 }))
      assert.are.same({ white = 1, alpha = 1 }, a.textColorFor({ white = 0.3 })) -- no RGB: dark
    end)

    it("returns a new table every call", function()
      local c = { red = 0, green = 0, blue = 0 }
      assert.are_not.equal(a.textColorFor(c), a.textColorFor(c))
    end)
  end)
end)
