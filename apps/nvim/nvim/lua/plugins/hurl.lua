return {
  -- .hurl HTTP リクエスト実行
  {
    "jellydn/hurl.nvim",
    dependencies = { "MunifTanjim/nui.nvim", "nvim-lua/plenary.nvim", "nvim-treesitter/nvim-treesitter" },
    ft = "hurl",
    config = function()
      _G.src("800_hurl.vim")
    end,
  },
  { "MunifTanjim/nui.nvim", lazy = true },
}
