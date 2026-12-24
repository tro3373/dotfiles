return {
  {
    "junegunn/fzf.vim",
    dependencies = { "junegunn/fzf" },
    event = "VeryLazy",
    config = function()
      _G.src("222_fzf.vim")
      require("features.bat_check").run()
    end,
  },
  -- fuzzy finder 本体 + vim 統合 (fzf バイナリはシステム PATH のものを利用するため build 不要)
  { "junegunn/fzf" },
}
