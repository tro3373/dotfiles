-- v で選択範囲を段階拡張
return {
  "terryma/vim-expand-region",
  event = "VeryLazy",
  config = function()
    _G.src("305_vim-expand-region.vim")
  end,
}
