-- nvim-treesitter (main は nvim 0.12 nightly 要求のため master へ pin)
return {
  "nvim-treesitter/nvim-treesitter",
  branch = "master",
  build = ":TSUpdate",
  event = { "BufReadPost", "BufNewFile" },
  config = function()
    _G.src("206_nvim-treesitter.vim")
  end,
}
