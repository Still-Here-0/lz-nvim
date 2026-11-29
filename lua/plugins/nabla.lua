-- nabla.nvim provides the math parser and ASCII drawing. config/math/nabla.lua
-- draws with it and config/math/init.lua decides when.
return {
  {
    "jbyuki/nabla.nvim",
    ft = { "markdown", "tex", "quarto" },
  },
}
