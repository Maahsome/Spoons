-- Shared with ChromeProfileSwitcher, AppLauncherSwitcher, AppWindowSwitcher. Edit in ChromeProfileSwitcher.spoon and run 'make sync-shared'.
--
-- grid.lua: draws a switcher's chooser popup with hs.canvas.
--
-- There is no header row or column of letters: each tile shows its own address, the column
-- letter on the left and the row letter on the right, in `addressColor` (yellow by default).
-- Tiles with an icon show it at the top, between the two letters, with the label underneath.
-- An optional header strip (an icon and a title) can sit above the tiles.
--
-- Effectful (hs.canvas, hs.screen, hs.timer). The address math lives in address.lua, which
-- the caller passes in (an address.new instance), so this file needs no dofile. Usage:
--
--   local g = grid.new(items, addr, { onSelect = function(i) ... end }):show()
--   g:highlightColumn(2); g:clearHighlight(); g:flash(); g:delete()

local G = {}
G.__index = G

-- Default sizes and colors. `new` copies these, then the caller's `opts`, over each other.
-- Each Spoon's _gridOpts merges the user's `grid` settings over this table, and its
-- _validateConfig() treats any key not listed here as unknown.
G.defaults = {
  cellWidth       = 180,
  cellHeight      = 64,
  gap             = 8,
  padding         = 16,   -- outer padding around the whole grid
  fontSize        = 16,   -- cell labels
  addressFontSize = 14,   -- column (left) and row (right) letters in each tile
  addressColor    = { red = 1, green = 0.85, blue = 0, alpha = 1 }, -- those letters: yellow
  cornerRadius    = 10,   -- cells and placeholders
  background      = { white = 0.08, alpha = 0.92 },
  flashColor      = { red = 0.6, alpha = 0.92 },
  flashDuration   = 0.15, -- seconds the background stays flashColor
  dimAlpha        = 0.35, -- alpha of cells outside the highlighted column
  iconSize        = 32,   -- largest icon edge, for items with an `icon` (shrinks to fit the tile)
  badgeColor      = { red = 0.2, green = 0.4, blue = 1, alpha = 0.35 }, -- tint of `badge` items
  headerHeight    = 48,   -- height of the `header` strip, when there is one
  headerFontSize  = 20,   -- its title
}

local BG_RADIUS = 14
-- hs.canvas draws text from the top of its frame. A line is about fontSize * TEXT_LINE_FACTOR
-- tall, so offsetting the frame by (height - fontSize * TEXT_LINE_FACTOR) / 2 centers it.
local TEXT_LINE_FACTOR = 1.3
-- Tile layout: | ADDRESS_INSET | letter (addressFontSize wide) | LABEL_GAP | name | ... mirrored
local ADDRESS_INSET = 8
local LABEL_GAP = 4
-- Icon tiles: the letters sit ICON_TILE_INSET from the top, the label as far from the bottom.
local ICON_TILE_INSET = 4
-- The badge tint sits this far inside its tile.
local BADGE_INSET = 3
-- A dark halo keeps the letters readable on light tiles.
local ADDRESS_SHADOW = { blurRadius = 2, color = { white = 0, alpha = 0.8 }, offset = { h = 0, w = 0 } }
-- The column outline sits this far outside the cells, in the gap, so it doesn't cover their edges.
local OUTLINE_OUTSET = 3
local PLACEHOLDER_COLOR = { white = 1, alpha = 0.15 }
local OUTLINE_COLOR = { white = 1, alpha = 1 }
local HEADER_TEXT_COLOR = { white = 1, alpha = 1 }
local MAX_SCREEN_FRACTION = 0.8

local function copy(t, overrides)
  local out = {}
  for k, v in pairs(t or {}) do out[k] = v end
  for k, v in pairs(overrides or {}) do out[k] = v end
  return out
end

local function textOffset(height, fontSize)
  return math.max(0, (height - fontSize * TEXT_LINE_FACTOR) / 2)
end

-- Height of the header strip plus the gap under it (0 without a header).
local function headerSpace(o)
  return o.header and (o.headerHeight + o.gap) or 0
end

-- Canvas size for `rows` rows with options `o`.
local function canvasSize(o, columns, rows)
  return 2 * o.padding + columns * o.cellWidth + math.max(0, columns - 1) * o.gap,
         2 * o.padding + headerSpace(o) + rows * o.cellHeight + math.max(0, rows - 1) * o.gap
end

-- Builds (but does not show) the popup for `items`, an array of tables with:
--   displayName - the label (truncated at the tail to fit)
--   color       - (optional) the tile's color, an { red, green, blue[, alpha] } table;
--                 defaults to a dark gray
--   icon        - (optional) an hs.image, drawn at the top of the tile. When any item has
--                 one, every label moves to the bottom of its tile.
--   badge       - (optional) true to tint the tile with `badgeColor` (e.g. a running app)
--   keyLabel    - (optional) a non-empty string drawn in the left letter slot instead of the
--                 column letter; the tile then has no row letter (a single-key selection)
-- Each tile shows its column letter on the left and its row letter on the right.
-- addr: an address.lua instance (COLUMNS, MAX_ROWS, rowCount, indexToAddress, letter,
-- textColorFor).
-- opts: overrides for G.defaults, plus
--   onSelect(i) - called after a click on cell i
--   header      - (optional) { text = string, icon = hs.image }: a strip above the tiles
--   screen      - (optional) the hs.screen to center on; defaults to hs.screen.mainScreen()
-- Only the first COLUMNS * MAX_ROWS items are drawn; the caller logs any overflow.
function G.new(items, addr, opts)
  local o = copy(G.defaults, opts)
  local self = setmetatable({ items = items, m = addr, o = o }, G)

  local columns = addr.COLUMNS
  local shown = math.min(#items, columns * addr.MAX_ROWS)
  local rows = addr.rowCount(shown)
  self.shown, self.rows = shown, rows

  local hasIcons = false
  for i = 1, shown do
    if items[i].icon then hasIcons = true; break end
  end

  local screen = (o.screen or hs.screen.mainScreen()):frame()
  local w, h = canvasSize(o, columns, rows)
  -- Tall-grid guard: shrink the cells (never below a line of text) so the popup fits.
  if rows > 0 and h > MAX_SCREEN_FRACTION * screen.h then
    local avail = MAX_SCREEN_FRACTION * screen.h - 2 * o.padding - headerSpace(o) + o.gap
    o.cellHeight = math.max(math.max(o.fontSize, o.addressFontSize) * 1.6, math.floor(avail / rows - o.gap))
    w, h = canvasSize(o, columns, rows)
  end

  local frame = {
    x = math.floor(screen.x + (screen.w - w) / 2),
    y = math.floor(screen.y + (screen.h - h) / 2),
    w = w,
    h = h,
  }

  self.canvas = hs.canvas.new(frame)
    :level(hs.canvas.windowLevels.modalPanel)
    :behavior({ "canJoinAllSpaces", "transient" })
    :clickActivating(false) -- a click must not bring Hammerspoon forward (the app watcher)

  self.idx = {}
  local function add(element)
    self.canvas:appendElements(element)
    self.idx[element.id] = self.canvas:elementCount()
  end

  local top = o.padding + headerSpace(o)
  local function colX(c) return o.padding + (c - 1) * (o.cellWidth + o.gap) end
  local function rowY(r) return top + (r - 1) * (o.cellHeight + o.gap) end

  add({ id = "bg", type = "rectangle", action = "fill", fillColor = copy(o.background),
    frame = { x = 0, y = 0, w = w, h = h },
    roundedRectRadii = { xRadius = BG_RADIUS, yRadius = BG_RADIUS } })

  -- Header strip: the icon (if any) on the left, the title next to it. Never dimmed.
  if o.header then
    local hx, hy, hh = o.padding, o.padding, o.headerHeight
    if o.header.icon then
      add({ id = "headerIcon", type = "image", image = o.header.icon, imageScaling = "scaleProportionally",
        frame = { x = hx, y = hy, w = hh, h = hh } })
      hx = hx + hh + o.gap
    end
    local off = textOffset(hh, o.headerFontSize)
    add({ id = "headerText", type = "text", text = tostring(o.header.text or ""),
      frame = { x = hx, y = hy + off, w = math.max(0, w - o.padding - hx), h = hh - off },
      textColor = copy(HEADER_TEXT_COLOR), textSize = o.headerFontSize, textLineBreak = "truncateTail" })
  end

  -- One frame around all of each column's rows (at least one row tall), grown by OUTLINE_OUTSET.
  self.columnFrames = {}
  local columnH = math.max(1, rows) * (o.cellHeight + o.gap) - o.gap
  for c = 1, columns do
    self.columnFrames[c] = { x = colX(c) - OUTLINE_OUTSET, y = rowY(1) - OUTLINE_OUTSET,
      w = o.cellWidth + 2 * OUTLINE_OUTSET, h = columnH + 2 * OUTLINE_OUTSET }
  end

  local radii = { xRadius = o.cornerRadius, yRadius = o.cornerRadius }
  -- copies: these may be the caller's tables, and highlightColumn changes alpha
  self.addressColor = copy(o.addressColor, { alpha = o.addressColor.alpha or 1 })
  self.badgeColor = copy(o.badgeColor, { alpha = o.badgeColor.alpha or 1 })
  local aw = o.addressFontSize -- letter slot: 1 em fits W and M
  local labelInset = ADDRESS_INSET + aw + LABEL_GAP
  -- Icon tiles: letters at the top, label at the bottom, icon in between (at most iconSize).
  local tagH = o.addressFontSize * TEXT_LINE_FACTOR
  local labelH = o.fontSize * TEXT_LINE_FACTOR
  local iconEdge = math.max(0, math.min(o.iconSize, o.cellWidth - 2 * labelInset,
    o.cellHeight - labelH - 3 * ICON_TILE_INSET))
  self.cellColors, self.labelColors, self.hasIcon, self.hasBadge = {}, {}, {}, {}
  self.hasRowTag = {}
  for i = 1, shown do
    local p = items[i]
    local c, r = addr.indexToAddress(i)
    local x, y = colX(c), rowY(r)
    local color = p.color or { white = 0.3 }
    -- copies: p.color belongs to the caller's item list, and highlightColumn changes alpha
    self.cellColors[i] = copy(color, { alpha = color.alpha or 1 })
    self.labelColors[i] = addr.textColorFor(color)
    add({ id = "cell" .. i, type = "rectangle", action = "fill", fillColor = copy(self.cellColors[i]),
      frame = { x = x, y = y, w = o.cellWidth, h = o.cellHeight },
      roundedRectRadii = radii, trackMouseDown = true })
    if p.badge then
      self.hasBadge[i] = true
      local br = math.max(0, o.cornerRadius - BADGE_INSET)
      add({ id = "badge" .. i, type = "rectangle", action = "fill", fillColor = copy(self.badgeColor),
        frame = { x = x + BADGE_INSET, y = y + BADGE_INSET,
          w = o.cellWidth - 2 * BADGE_INSET, h = o.cellHeight - 2 * BADGE_INSET },
        roundedRectRadii = { xRadius = br, yRadius = br } })
    end
    if p.icon and iconEdge > 0 then
      self.hasIcon[i] = true
      local iconTop = y + ICON_TILE_INSET + math.max(0, (o.cellHeight - labelH - 2 * ICON_TILE_INSET - iconEdge) / 2)
      add({ id = "icon" .. i, type = "image", image = p.icon, imageScaling = "scaleProportionally",
        imageAlpha = 1, frame = { x = x + (o.cellWidth - iconEdge) / 2, y = iconTop, w = iconEdge, h = iconEdge } })
    end
    local tagY, tagFrameH
    if hasIcons then
      tagY, tagFrameH = y + ICON_TILE_INSET, tagH
    else
      local aoff = textOffset(o.cellHeight, o.addressFontSize)
      tagY, tagFrameH = y + aoff, o.cellHeight - aoff
    end
    local function tag(id, text, tx, align)
      add({ id = id .. i, type = "text", text = text,
        frame = { x = tx, y = tagY, w = aw, h = tagFrameH },
        textColor = copy(self.addressColor), textSize = o.addressFontSize, textAlignment = align,
        withShadow = true, shadow = copy(ADDRESS_SHADOW) })
    end
    if type(p.keyLabel) == "string" and p.keyLabel ~= "" then
      tag("colTag", p.keyLabel, x + ADDRESS_INSET, "left")
    else
      self.hasRowTag[i] = true
      tag("colTag", addr.letter(c), x + ADDRESS_INSET, "left")
      tag("rowTag", addr.letter(r), x + o.cellWidth - ADDRESS_INSET - aw, "right")
    end
    -- added last, so a long name is never drawn under a letter
    local labelFrame
    if hasIcons then
      -- bottom of the tile; the letters are at the top, so the label may use the full width
      labelFrame = { x = x + ADDRESS_INSET, y = y + o.cellHeight - labelH - ICON_TILE_INSET,
        w = o.cellWidth - 2 * ADDRESS_INSET, h = labelH }
    else
      local off = textOffset(o.cellHeight, o.fontSize)
      labelFrame = { x = x + labelInset, y = y + off, w = o.cellWidth - 2 * labelInset, h = o.cellHeight - off }
    end
    add({ id = "label" .. i, type = "text", text = tostring(p.displayName or ""),
      frame = labelFrame,
      textColor = copy(self.labelColors[i]), textSize = o.fontSize, textAlignment = "center",
      textLineBreak = "truncateTail" })
  end

  -- Placeholders for the empty trailing cells of a partial last row: not selectable.
  for i = shown + 1, rows * columns do
    local c, r = addr.indexToAddress(i)
    add({ id = "empty" .. i, type = "rectangle", action = "stroke", strokeWidth = 1,
      strokeColor = copy(PLACEHOLDER_COLOR),
      frame = { x = colX(c), y = rowY(r), w = o.cellWidth, h = o.cellHeight },
      roundedRectRadii = radii })
  end

  -- Column outline: added once and toggled between "skip" and "stroke", so element indices
  -- never shift.
  add({ id = "colOutline", type = "rectangle", action = "skip", strokeWidth = 3,
    strokeColor = copy(OUTLINE_COLOR), frame = copy(self.columnFrames[1]),
    roundedRectRadii = { xRadius = o.cornerRadius + OUTLINE_OUTSET, yRadius = o.cornerRadius + OUTLINE_OUTSET } })

  self.canvas:mouseCallback(function(_, msg, id)
    if msg ~= "mouseDown" or type(id) ~= "string" then return end
    local n = id:match("^cell(%d+)$")
    if not n then return end
    local i = tonumber(n)
    -- Deferred, so an onSelect that deletes the grid doesn't tear the canvas down inside its
    -- own event handler.
    if self._clickTimer then self._clickTimer:stop() end
    self._clickTimer = hs.timer.doAfter(0, function()
      self._clickTimer = nil
      if self.canvas and self.o.onSelect then self.o.onSelect(i) end
    end)
  end)

  return self
end

local function set(self, id, key, value)
  self.canvas:elementAttribute(self.idx[id], key, value)
end

-- Sets cell i's colors (and its icon's and badge's alpha) to normal or dimmed.
local function paintCell(self, i, dim)
  local a = self.o.dimAlpha
  set(self, "cell" .. i, "fillColor", copy(self.cellColors[i], dim and { alpha = a } or nil))
  set(self, "label" .. i, "textColor", copy(self.labelColors[i], dim and { alpha = a } or nil))
  local tagColor = copy(self.addressColor, dim and { alpha = a } or nil)
  set(self, "colTag" .. i, "textColor", tagColor)
  if self.hasRowTag[i] then set(self, "rowTag" .. i, "textColor", copy(tagColor)) end
  if self.hasIcon[i] then set(self, "icon" .. i, "imageAlpha", dim and a or 1) end
  if self.hasBadge[i] then
    -- scaled, not replaced: the tint is already translucent
    set(self, "badge" .. i, "fillColor",
      copy(self.badgeColor, dim and { alpha = self.badgeColor.alpha * a } or nil))
  end
end

-- Shows the popup. Returns self.
function G:show()
  if self.canvas then self.canvas:show() end
  return self
end

-- Dims every cell (and its letters, icon and badge) outside column `col` and outlines that
-- column. Out-of-range columns are ignored. Returns self.
function G:highlightColumn(col)
  if not self.canvas or type(col) ~= "number" or col < 1 or col > self.m.COLUMNS then return self end
  for i = 1, self.shown do
    local c = self.m.indexToAddress(i)
    paintCell(self, i, c ~= col)
  end
  set(self, "colOutline", "frame", copy(self.columnFrames[col]))
  set(self, "colOutline", "action", "stroke")
  return self
end

-- Restores every cell's colors and hides the column outline. Returns self.
function G:clearHighlight()
  if not self.canvas then return self end
  for i = 1, self.shown do paintCell(self, i, false) end
  set(self, "colOutline", "action", "skip")
  return self
end

-- Tints the background with flashColor for flashDuration seconds (an invalid key). A second
-- flash while one is pending restarts it. Returns self.
function G:flash()
  if not self.canvas then return self end
  if self._flashTimer then self._flashTimer:stop() end
  set(self, "bg", "fillColor", copy(self.o.flashColor))
  self._flashTimer = hs.timer.doAfter(self.o.flashDuration, function()
    self._flashTimer = nil
    if self.canvas then set(self, "bg", "fillColor", copy(self.o.background)) end
  end)
  return self
end

-- Removes the popup and drops every reference. Safe to call more than once.
function G:delete()
  if self._flashTimer then self._flashTimer:stop(); self._flashTimer = nil end
  if self._clickTimer then self._clickTimer:stop(); self._clickTimer = nil end
  if self.canvas then
    self.canvas:mouseCallback(nil)
    self.canvas:delete()
  end
  self.canvas, self.idx, self.cellColors, self.labelColors = nil, nil, nil, nil
  self.columnFrames, self.addressColor, self.badgeColor = nil, nil, nil
  self.hasIcon, self.hasBadge, self.hasRowTag = nil, nil, nil
end

return G
