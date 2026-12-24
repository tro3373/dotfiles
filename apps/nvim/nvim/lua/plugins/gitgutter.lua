-- git 差分表示 (vim-gitgutter)
return {
  "airblade/vim-gitgutter",
  -- event 遅延は nvim 起動引数 (`nvim file`) で発火漏れし初期 gutter が出ない
  lazy = false,
  config = function()
    _G.src("303_vim-gitgutter.vim")
  end,
}
