-- ウィンドウサイズ変更等のサブモード
return {
  "kana/vim-submode",
  event = "VeryLazy",
  config = function()
    _G.src("223_vim-submode.vim")
  end,
}
