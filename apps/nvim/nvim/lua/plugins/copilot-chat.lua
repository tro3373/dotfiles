-- Copilot Chat (設定は 951_copilot-chat.vim が luafile + setup + <C-l> マップを行う)
return {
  "CopilotC-Nvim/CopilotChat.nvim",
  dependencies = { "nvim-lua/plenary.nvim" },
  cmd = { "CopilotChat", "CopilotChatOpen", "CopilotChatToggle" },
  keys = {
    { "<C-l>", mode = { "n", "v" } },
    { "<Leader>,", mode = { "n", "v" } },
    { "<Leader>.", mode = { "n", "v" } },
  },
  config = function()
    _G.src("951_copilot-chat.vim")
  end,
}
