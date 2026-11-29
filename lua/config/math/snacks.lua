-- Draws math ($...$ and $$...$$) with snacks.image. config/math/init.lua
-- decides when this renderer is the active one; this file only draws:
--   * on top of the LaTeX source, concealing it (default)
--   * below the LaTeX source, on virtual lines, with the source left visible
-- Snacks' own hiding of the cursor line in insert/visual mode is removed, so the
-- images stay where they were put until the position is changed.
local M = {}

local below = false
local instances = {} ---@type table<number, snacks.image.inline>

-- Below the source, the images of one buffer line share virtual lines: one
-- extmark per line holds them side by side, laid out like nabla's art.
local ns = vim.api.nvim_create_namespace("math_snacks_below")
---@class math.snacks.item
---@field id number placement id
---@field col number display column of the formula's source
---@field width number
---@field lines table[] one { text, hl } chunk per virtual line
---@field start? number display column the image is drawn at
---@type table<number, table<string, {row: number, above: boolean, items: table<number, math.snacks.item>, mark?: number}>>
local groups = {} -- groups[buf]["<row>b" | "<row>a"]
local owned = {} ---@type table<number, {buf: number, key: string}[]> placement id -> groups it feeds

local function refresh(buf, key)
  local g = groups[buf] and groups[buf][key]
  if not g then
    return
  end
  if not vim.api.nvim_buf_is_valid(buf) then
    groups[buf] = nil
    return
  end
  local items = vim.tbl_values(g.items)
  if #items == 0 then
    if g.mark then
      vim.api.nvim_buf_del_extmark(buf, ns, g.mark)
    end
    groups[buf][key] = nil
    return
  end
  table.sort(items, function(a, b)
    if a.col ~= b.col then
      return a.col < b.col
    end
    return a.id < b.id
  end)
  -- An image wider than the gap to the next formula pushes that one to the right
  -- instead of being drawn over it.
  local nrows, x = 0, 0
  for _, it in ipairs(items) do
    it.start = math.max(it.col, x)
    x = it.start + it.width
    nrows = math.max(nrows, #it.lines)
  end
  local vlines = {}
  for r = 1, nrows do
    local chunks, at = {}, 0
    for _, it in ipairs(items) do
      if it.start > at then
        chunks[#chunks + 1] = { string.rep(" ", it.start - at) }
      end
      local line = it.lines[r]
      chunks[#chunks + 1] = line and { line[1], line[2] } or { string.rep(" ", it.width) }
      at = it.start + it.width
    end
    vlines[r] = chunks
  end
  g.mark = vim.api.nvim_buf_set_extmark(buf, ns, g.row, 0, {
    id = g.mark,
    virt_lines = vlines,
    virt_lines_above = g.above,
    strict = false,
  })
end

--- Take the virtual lines of a placement out of the shared ones.
---@param p snacks.image.Placement
local function drop(p)
  for _, o in ipairs(owned[p.id] or {}) do
    local g = groups[o.buf] and groups[o.buf][o.key]
    if g then
      g.items[p.id] = nil
      refresh(o.buf, o.key)
    end
  end
  owned[p.id] = nil
end

--- Put the virtual lines of a placement into the shared ones of `row`.
---@param p snacks.image.Placement
local function add(p, row, above, col, lines)
  local key = row .. (above and "a" or "b")
  groups[p.buf] = groups[p.buf] or {}
  local g = groups[p.buf][key] or { row = row, above = above, items = {} }
  groups[p.buf][key] = g
  g.items[p.id] = {
    id = p.id,
    col = col,
    width = vim.fn.strdisplaywidth(lines[1][1]),
    lines = lines,
  }
  owned[p.id] = owned[p.id] or {}
  table.insert(owned[p.id], { buf = p.buf, key = key })
  refresh(p.buf, key)
end

-- Math images of every buffer snacks is drawing.
---@param fn fun(inst: snacks.image.inline, id: number, img: snacks.image.Placement)
local function each_math_image(fn)
  for buf, inst in pairs(instances) do
    if not vim.api.nvim_buf_is_valid(buf) then
      instances[buf] = nil
    else
      for id, img in pairs(inst.imgs) do
        if img.opts.type == "math" then
          fn(inst, id, img)
        end
      end
    end
  end
end

-- Has to run after snacks is set up and before the first file is read.
function M.setup()
  local inline = require("snacks.image.inline")
  local placement = require("snacks.image.placement")

  -- Snacks keeps no list of its per-buffer inline instances; keep one here so
  -- the images can be reached.
  local new = inline.new
  function inline.new(buf)
    local self = new(buf)
    instances[buf] = self
    return self
  end

  -- Snacks' version also hid the images touching the cursor line (insert and
  -- visual mode). Only the part that shows images again is kept.
  function inline:conceal()
    for _, img in pairs(self.imgs) do
      img:show()
    end
  end

  -- Below the source the images go on virtual lines shared by the formulas of a
  -- line (see `groups`). A formula that fits on one line is always drawn inline
  -- next to its source by snacks; it is taken to a virtual line too, starting
  -- under the `$`. A taller one is marked inline with an icon and drawn on
  -- virtual lines; the icon is dropped, the source is not hidden.
  local render = placement._render
  function placement:_render(extmarks)
    drop(self)
    if not (below and self.opts.type == "math") then
      return render(self, extmarks)
    end
    local kept = {}
    for _, e in ipairs(extmarks) do
      if e.virt_text_pos == "inline" and not e.virt_lines then
        e.virt_lines = { { e.virt_text[1] } }
      end
      if e.virt_lines then
        if not self.hidden then
          local range = self.opts.range or { e.row + 1, e.col }
          local first = vim.api.nvim_buf_get_lines(self.buf, range[1] - 1, range[1], false)[1] or ""
          local lines = {}
          for _, l in ipairs(e.virt_lines) do
            lines[#lines + 1] = l[#l]
          end
          add(self, e.row, e.virt_lines_above or false, vim.fn.strdisplaywidth(first:sub(1, range[2])), lines)
        end
      else
        kept[#kept + 1] = e
      end
    end
    -- Snacks finds the images of a buffer again by their extmarks (to keep, move
    -- or close them on the next update). Without one it would make a new image
    -- on every update and never close the old ones, so each keeps an invisible
    -- one over its source.
    local range = self.opts.range
    if range then
      kept[#kept + 1] = { row = range[1] - 1, col = range[2], end_row = range[3] - 1, end_col = range[4] }
    end
    return render(self, kept)
  end

  -- Closing a placement also takes its virtual lines out of the shared ones.
  local del = placement.del
  function placement:del()
    drop(self)
    return del(self)
  end

  -- Read by snacks each time it creates an image: concealing the source is what
  -- puts the image on top of it.
  Snacks.image.config.doc.conceal = function(_, type)
    return type == "math" and not below
  end
end

--- Draw the math of every buffer again.
---@param is_below boolean
function M.start(is_below)
  below = is_below
  Snacks.image.config.math.enabled = true
  for buf, inst in pairs(instances) do
    if vim.api.nvim_buf_is_valid(buf) then
      inst:update()
    else
      instances[buf] = nil
    end
  end
end

--- Remove every math image and stop snacks from making new ones.
function M.stop()
  Snacks.image.config.math.enabled = false
  each_math_image(function(inst, id, img)
    img:close()
    inst.imgs[id] = nil
  end)
end

--- Move the images. Existing ones were created with the old setting: change it
--- and clear the state snacks compares against so the next update redraws them.
---@param is_below boolean
function M.set_below(is_below)
  below = is_below
  each_math_image(function(_, _, img)
    img.opts.conceal = Snacks.image.config.doc.conceal(nil, "math")
    img._state = nil
    img:update()
  end)
end

--- Float with the image of the formula under the cursor (closes when the cursor
--- moves). Snacks only finds math while it is enabled, so it is enabled for the
--- moment the float is made when the renderer is off.
function M.popup()
  local math = Snacks.image.config.math
  local was = math.enabled
  math.enabled = true
  Snacks.image.hover()
  if not was then
    vim.defer_fn(function() math.enabled = was end, 500)
  end
end

return M
