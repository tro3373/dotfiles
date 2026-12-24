-- linting / fixing (ALE)。設定は 251_ale.vim を SSoT で source し、
-- nvim-lspconfig との重複を避けるため ALE 自身の LSP/補完機能のみ無効化する。
return {
  "dense-analysis/ale",
  event = { "BufReadPost", "BufNewFile" },
  config = function()
    _G.src("251_ale.vim")
    vim.g.ale_disable_lsp = 1
    vim.g.ale_completion_enabled = 0
  end,
}
