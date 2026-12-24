-- vim から tig
return {
  "iberianpig/tig-explorer.vim",
  event = "VeryLazy",
  config = function()
    _G.src("301_tig-001-explorer.vim")
    _G.src("301_tig-002-nvr.vim")
  end,
}
