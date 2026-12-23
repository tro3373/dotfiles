return {
  -- () 等の入力補完
  {
    "kana/vim-smartinput",
    dependencies = { "Shougo/context_filetype.vim", "cohama/vim-smartinput-endwise" },
    event = "InsertEnter",
    config = function()
      _G.src("301_vim-smartinput.vim")
    end,
  },
  { "Shougo/context_filetype.vim", lazy = true },
  -- end 補完 (vim-smartinput の dependency としてロード)
  { "cohama/vim-smartinput-endwise", lazy = true },
}
