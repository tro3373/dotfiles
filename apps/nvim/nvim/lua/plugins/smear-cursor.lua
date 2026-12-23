-- カーソル移動アニメ (neovim 専用)。無効化
return {
  "sphamba/smear-cursor.nvim",
  enabled = false,
  event = "VeryLazy",
  config = function()
    _G.src("205_smear-cursor.vim")
  end,
}
