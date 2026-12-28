-- markdown preview (旧 markdown-preview.nvim) + kitehost (旧 live-server.nvim)
return {
  "selimacerbas/mdkite.nvim",
  ft = "markdown",
  dependencies = { { "selimacerbas/kitehost.nvim", main = "kitehost", opts = { notify = false } } },
  config = function()
    _G.src("800_markdown-preview.vim")
  end,
}
