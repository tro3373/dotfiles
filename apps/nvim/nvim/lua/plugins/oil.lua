-- ファイラ (oil.nvim) + git 装飾 (oil-git.nvim)。vaffle の後継。
-- 設定本体は conf.d/212_oil.vim → 212_oil.lua (SSoT)。
return {
  "stevearc/oil.nvim",
  -- oil は netrw を乗っ取りディレクトリ buffer を oil 化する。vaffle と同様に
  -- 起動時 autocmd 登録が要るため eager ロードする。
  lazy = false,
  dependencies = {
    "nvim-tree/nvim-web-devicons",
    "malewicz1337/oil-git.nvim",
  },
  config = function()
    _G.src("212_oil.vim")
  end,
}
