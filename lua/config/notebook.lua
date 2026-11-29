-- Create and initialize Jupyter notebooks for jupytext.nvim (see plugins/jupytext.lua).
-- jupytext.nvim can only open a file that is already a valid notebook: an empty
-- .ipynb (made with `touch`, :e or the explorer's `a`) fails to parse. These
-- helpers write a minimal notebook (one empty markdown cell, Python 3 kernel)
-- and open it. Used by :NewNotebook / :InitNotebook, the <leader>jn / <leader>jN
-- keymaps in the Jupyter group (<leader>ji is Molten's kernel init) and the same
-- keys in the snacks explorer (plugins/snacks.lua).
local M = {}

local function skeleton()
  return {
    cells = {
      {
        cell_type = "markdown",
        id = string.format("%08x", math.random(0, 0xffffffff)),
        metadata = vim.empty_dict(),
        source = {},
      },
    },
    metadata = {
      kernelspec = { display_name = "Python 3", language = "python", name = "python3" },
      language_info = { name = "python" },
    },
    nbformat = 4,
    nbformat_minor = 5,
  }
end

local function absolute(path)
  return vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
end

local function is_blank(path)
  return vim.trim(table.concat(vim.fn.readfile(path), "\n")) == ""
end

local function is_notebook(path)
  local ok, nb = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), "\n"))
  return ok and type(nb) == "table" and nb.nbformat ~= nil
end

local function write_skeleton(path)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile({ vim.json.encode(skeleton()) }, path)
end

-- Open `path` in `win` (default: current window). With `reload`, a buffer
-- loaded while the file was still empty is wiped first, so jupytext.nvim reads
-- the new notebook instead of the stale empty buffer.
function M.open(path, win, reload)
  if reload then
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_get_name(buf) == path then
        vim.api.nvim_buf_delete(buf, { force = true })
      end
    end
  end
  if win and vim.api.nvim_win_is_valid(win) then
    vim.api.nvim_set_current_win(win)
  end
  vim.cmd.edit(vim.fn.fnameescape(path))
end

-- Write a notebook skeleton into an existing empty file. Refuses files with
-- content, so a real notebook (or anything else) is never overwritten.
-- Returns the absolute path and whether a skeleton was written, or nil.
function M.init(path)
  path = absolute(path)
  if not path:match("%.ipynb$") then
    vim.notify("Notebook: not an .ipynb file: " .. path, vim.log.levels.WARN)
    return
  end
  if vim.fn.filereadable(path) == 0 then
    vim.notify("Notebook: file does not exist: " .. path, vim.log.levels.ERROR)
    return
  end
  if is_notebook(path) then
    vim.notify("Notebook: already initialized: " .. vim.fn.fnamemodify(path, ":~:."), vim.log.levels.INFO)
    return path, false
  end
  if not is_blank(path) then
    vim.notify("Notebook: file is not empty and not a notebook, left untouched: " .. path, vim.log.levels.ERROR)
    return
  end
  write_skeleton(path)
  vim.notify("Notebook: initialized " .. vim.fn.fnamemodify(path, ":~:."), vim.log.levels.INFO)
  return path, true
end

-- Create a new notebook (".ipynb" is appended when missing). An existing empty
-- file is initialized; an existing notebook is just opened.
-- Returns the absolute path and whether a skeleton was written, or nil.
function M.create(path)
  path = absolute(path)
  if not path:match("%.ipynb$") then
    path = path .. ".ipynb"
  end
  if vim.fn.filereadable(path) == 1 then
    return M.init(path)
  end
  write_skeleton(path)
  vim.notify("Notebook: created " .. vim.fn.fnamemodify(path, ":~:."), vim.log.levels.INFO)
  return path, true
end

-- Ask for a path relative to `dir`, then create and open the notebook.
function M.prompt_create(dir, on_created)
  dir = vim.fs.normalize(dir)
  Snacks.input({ prompt = "New notebook (.ipynb added if missing)", default = dir .. "/" }, function(value)
    if not value or vim.trim(value) == "" or value:sub(-1) == "/" then
      return
    end
    local path, wrote = M.create(value)
    if path then
      if on_created then
        on_created(path, wrote)
      else
        M.open(path, nil, wrote)
      end
    end
  end)
end

local function current_dir()
  local name = vim.api.nvim_buf_get_name(0)
  if name == "" or vim.bo.buftype ~= "" then
    return vim.fn.getcwd()
  end
  return vim.fs.dirname(name)
end

-- Snacks explorer actions: act on the directory/file under the cursor, refresh
-- the tree, and open the notebook in the main window.
local function explorer_reveal(picker, path, reload)
  local Tree = require("snacks.explorer.tree")
  Tree:refresh(vim.fs.dirname(path))
  require("snacks.explorer.actions").update(picker, { target = path })
  M.open(path, picker.main, reload)
end

M.explorer_actions = {
  notebook_new = {
    desc = "New notebook",
    action = function(picker)
      M.prompt_create(picker:dir(), function(path, wrote)
        explorer_reveal(picker, path, wrote)
      end)
    end,
  },
  notebook_init = {
    desc = "Initialize notebook",
    action = function(picker, item)
      if not item or item.dir then
        vim.notify("Notebook: select an .ipynb file", vim.log.levels.WARN)
        return
      end
      local path, wrote = M.init(item.file)
      if path then
        explorer_reveal(picker, path, wrote)
      end
    end,
  },
}

-- Insert an empty code cell (a fenced block, as jupytext's markdown style writes
-- it) below the cursor, or below the code cell the cursor is in, and start
-- typing inside it. The language comes from the buffer's first fence (else
-- python). Mapped to <leader>jC in notebook buffers (plugins/quarto.lua).
function M.insert_code_cell()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local lang, open, after = nil, nil, row
  for i, line in ipairs(lines) do
    local fence_lang = line:match("^%s*```%s*([%w_+-]*)")
    if fence_lang then
      if open then
        if row >= open and row <= i then
          after = i
        end
        open = nil
      else
        open = i
        lang = lang or (fence_lang ~= "" and fence_lang or nil)
      end
    end
  end
  local new = { "```" .. (lang or "python"), "", "```" }
  if lines[after] and vim.trim(lines[after]) ~= "" then
    table.insert(new, 1, "")
  end
  if lines[after + 1] and vim.trim(lines[after + 1]) ~= "" then
    table.insert(new, "")
  end
  vim.api.nvim_buf_set_lines(0, after, after, false, new)
  local fence_row = after + (new[1] == "" and 2 or 1)
  vim.api.nvim_win_set_cursor(0, { fence_row + 1, 0 })
  vim.cmd.startinsert()
end

function M.setup()
  vim.api.nvim_create_user_command("NewNotebook", function(opts)
    if opts.args == "" then
      M.prompt_create(current_dir())
      return
    end
    local path, wrote = M.create(opts.args)
    if path then
      M.open(path, nil, wrote)
    end
  end, { nargs = "?", complete = "file", desc = "Create a Jupyter notebook and open it" })

  vim.api.nvim_create_user_command("InitNotebook", function(opts)
    local target = opts.args ~= "" and opts.args or vim.api.nvim_buf_get_name(0)
    if target == "" then
      vim.notify("Notebook: no file given", vim.log.levels.WARN)
      return
    end
    local path, wrote = M.init(target)
    if path then
      M.open(path, nil, wrote)
    end
  end, { nargs = "?", complete = "file", desc = "Initialize an empty .ipynb file and reopen it" })

  vim.keymap.set("n", "<leader>jn", function()
    M.prompt_create(current_dir())
  end, { desc = "New notebook" })
  vim.keymap.set("n", "<leader>jN", "<cmd>InitNotebook<cr>", { desc = "Initialize notebook file (current file)" })
end

return M
