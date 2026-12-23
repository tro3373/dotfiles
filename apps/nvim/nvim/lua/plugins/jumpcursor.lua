-- カーソル下へのジャンプ
return {
  "skanehira/jumpcursor.vim",
  event = "VeryLazy",
  config = function()
    _G.src("305_jumpcursor.vim")
  end,
}
