-- インライン git blame
return {
  "tveskag/nvim-blame-line",
  event = { "BufReadPost", "BufNewFile" },
  config = function()
    _G.src("309_nvim-blame-line.vim")
  end,
}
