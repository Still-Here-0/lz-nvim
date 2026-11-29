-- Let snacks.image display .svg files (used for files opened in a buffer and
-- for images linked in markdown). snacks converts non-PNG images with
-- ImageMagick, and ImageMagick 6 cannot draw draw.io SVGs (CSS var() colors,
-- foreignObject text), so they come out as a blank square. Firefox renders them
-- correctly: this module makes snacks run Firefox headless as the first
-- conversion step of any local .svg and hands the resulting PNG to the rest of
-- snacks' pipeline.
--
-- The PNG goes to Neovim's per-session temp dir (removed when Neovim exits) and
-- is rendered once per file version: its name carries the svg path and mtime,
-- so re-exporting the svg renders it again.
local M = {}

local uv = vim.uv or vim.loop

-- Parent of tempname(): the directory Neovim creates for this session and
-- deletes on exit.
local tmp_dir = vim.fn.fnamemodify(vim.fn.tempname(), ":h")

-- Pixel size of the svg, from the width/height (or viewBox) of its root tag.
-- Firefox shows the svg at its own size in the top-left corner of the window,
-- so the window has to be exactly that size.
local function svg_size(path)
  local fd = assert(io.open(path, "rb"))
  local head = fd:read(65536) or ""
  fd:close()
  local tag = assert(head:match("<svg[^>]*>"), "no <svg> root tag")

  local function attr(name)
    return tag:match("%s" .. name .. '="([^"]*)"')
  end
  local function px(value)
    local n, unit = (value or ""):match("^%s*([%d%.]+)%s*(%a*)%s*$")
    n = tonumber(n)
    if n and (unit == "" or unit == "px") then
      return n
    elseif n and unit == "pt" then
      return n * 96 / 72
    end
  end

  local w, h = px(attr("width")), px(attr("height"))
  if not (w and h) then
    local vw, vh = (attr("viewBox") or ""):match("^%s*[%d%.%-]+[%s,]+[%d%.%-]+[%s,]+([%d%.]+)[%s,]+([%d%.]+)")
    w, h = tonumber(vw), tonumber(vh)
  end
  assert(w and h, "no usable width/height or viewBox in the <svg> root tag")
  return math.ceil(w), math.ceil(h)
end

---@param svg string
---@param png string
---@param done fun(err?: string)
local function render(svg, png, done)
  local ok, w, h = pcall(svg_size, svg)
  if not ok then
    return done(w)
  end
  -- A throwaway profile and --no-remote keep this from attaching to a running
  -- Firefox; one profile per render so parallel renders do not lock each other.
  local profile = vim.fn.tempname()
  vim.fn.mkdir(profile, "p")
  local started, err = pcall(vim.system, {
    "firefox",
    "--headless",
    "--no-remote",
    "--profile",
    profile,
    "--screenshot",
    png,
    "--window-size=" .. w .. "," .. h,
    vim.uri_from_fname(svg),
  }, { text = true, timeout = 30000 }, vim.schedule_wrap(function(res)
    vim.fn.delete(profile, "rf")
    if res.code ~= 0 or not uv.fs_stat(png) then
      return done(("firefox exited with code %d\n%s"):format(res.code, res.stderr or ""))
    end
    done()
  end))
  if not started then
    vim.fn.delete(profile, "rf")
    done(tostring(err))
  end
end

function M.setup()
  local convert = require("snacks.image.convert")
  local snacks_convert = convert.convert

  convert.convert = function(opts)
    local src = convert.norm((convert.get_page(opts.src)))
    local stat = not convert.is_uri(src) and uv.fs_stat(src) or nil
    if not stat or vim.fn.fnamemodify(src, ":e"):lower() ~= "svg" then
      return snacks_convert(opts)
    end

    local name = vim.fn.fnamemodify(src, ":t:r"):gsub("[^%w%.]+", "-")
    local png = ("%s/%s-%s.png"):format(tmp_dir, vim.fn.sha256(src .. stat.mtime.sec):sub(1, 8), name)

    -- From here snacks sees a plain PNG (which only needs its "identify" step).
    local conv = snacks_convert(vim.tbl_extend("force", opts, { src = png }))
    if uv.fs_stat(png) then
      return conv
    end

    -- The PNG does not exist yet: prepend a step that renders it, and start the
    -- conversion from that step.
    local step = { name = "svg", file = png, ft = "png", meta = conv.meta, done = false, cmd = {} }
    table.insert(conv.steps, 1, step)
    function conv:run()
      self._step = 1
      render(src, png, function(err)
        vim.schedule(function()
          self:on_step(err)
        end)
      end)
    end
    return conv
  end
end

return M
