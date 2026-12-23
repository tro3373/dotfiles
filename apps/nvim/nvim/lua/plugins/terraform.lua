-- 設定あり (source)
return {
  "hashivim/vim-terraform",
  ft = "terraform",
  config = function()
    _G.src("800_vim-terraform.vim")
  end,
}
