-- インデントガイド (vim-indent-guides: 既存設定を source)
return {
  "nathanaelkane/vim-indent-guides",
  event = { "BufReadPost", "BufNewFile" },
  config = function()
    _G.src("304_vim-indent-guides.vim")
  end,
}
