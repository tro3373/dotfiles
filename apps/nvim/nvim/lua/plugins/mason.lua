return {
  -- LSP サーバ管理 (バイナリは :Mason / :LspInstall でインストール)
  -- cmd は :Mason 系を全て lazy トリガーに登録 (起動直後の :MasonInstall も効く)
  {
    "williamboman/mason.nvim",
    cmd = { "Mason", "MasonInstall", "MasonUpdate", "MasonUninstall", "MasonUninstallAll", "MasonLog" },
    opts = {},
  },
  -- mason 導入済みサーバを vim.lsp.enable で自動有効化 (vim-lsp-settings 相当)。
  -- setup は nvim-lspconfig の config 末尾で settings 登録後に呼ぶ。
  { "mason-org/mason-lspconfig.nvim", lazy = true },
}
