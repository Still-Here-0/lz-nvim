-- One math renderer is active at a time, snacks.image (snacks.lua) or nabla
-- (nabla.lua). Snacks is the default; on WSL, where terminal images
-- are off (plugins/snacks.lua), nabla is. Math is drawn on top of its source
-- until moved.
--
-- Keys, only in the filetypes that can hold math:
--   <leader>mt  switch the renderer (snacks <-> nabla)
--   <leader>mm  move the math below its source / back on top (the renderer
--               stays as it is, on or off)
--   <leader>mp  popup with the math under the cursor, drawn by the renderer
--   <leader>mo  turn the renderer on / off
--   <leader>mr  restart the renderer
local M = {}

local backends = {
  snacks = require("config.math.snacks"),
  nabla = require("config.math.nabla"),
}

local state = {
  renderer = vim.fn.has("wsl") == 1 and "nabla" or "snacks",
  on = true,
  below = false,
}

-- Make the screen match the state: the active renderer draws (when on), the
-- other one does not.
local function apply()
  for name, backend in pairs(backends) do
    if name == state.renderer and state.on then
      backend.start(state.below)
    else
      backend.stop()
    end
  end
end

local function switch()
  local target = state.renderer == "snacks" and "nabla" or "snacks"
  if target == "snacks" and Snacks.image.config.enabled == false then
    vim.notify("Snacks images are disabled on WSL", vim.log.levels.WARN)
    return
  end
  state.renderer = target
  apply()
end

local function move()
  state.below = not state.below
  backends[state.renderer].set_below(state.below)
end

local function popup()
  backends[state.renderer].popup()
end

local function toggle()
  state.on = not state.on
  apply()
end

local function restart()
  local backend = backends[state.renderer]
  backend.stop()
  if state.on then
    backend.start(state.below)
  end
end

-- Has to run after snacks is set up and before the first file is read.
function M.setup()
  backends.snacks.setup()
  apply()

  vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("MathRender", { clear = true }),
    pattern = { "markdown", "tex", "quarto" },
    callback = function(a)
      local function map(lhs, fn, desc)
        vim.keymap.set("n", lhs, fn, { buffer = a.buf, desc = desc })
      end
      map("<leader>mt", switch, "Switch math renderer (snacks <-> nabla)")
      map("<leader>mm", move, "Move math below its source / on top")
      map("<leader>mp", popup, "Popup math under cursor")
      map("<leader>mo", toggle, "Toggle math renderer on/off")
      map("<leader>mr", restart, "Restart math renderer")
    end,
  })
end

return M
