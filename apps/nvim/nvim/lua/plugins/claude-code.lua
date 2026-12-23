-- Claude Code は無効化。
-- 理由: <leader>cc が commentary の <leader>c の prefix になり timeoutlen 待ちで
-- コメントトグルが遅くなる。vim 側も claude-code は無効のため挙動を揃える。
-- 再有効化する場合は <leader>c と競合しないキーへ移すこと。
return {
  "greggh/claude-code.nvim",
  enabled = false,
  dependencies = { "nvim-lua/plenary.nvim" },
  cmd = { "ClaudeCode", "ClaudeCodeContinue", "ClaudeCodeResume", "ClaudeCodeVerbose" },
  keys = { { "<leader>cc", mode = { "n", "t" } } },
  config = function()
    _G.src("952_claude_code.vim")
  end,
}
