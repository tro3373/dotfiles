-- yap: 会話を Markdown バッファで編集する AI agent
return {
  dir = vim.fn.expand("~/.local/share/yap"),
  name = "yap",
  cond = vim.fn.executable("yap") == 1,
  cmd = { "Yap", "YapAgents", "YapClear", "YapCompact", "YapEval", "YapFork", "YapGuard", "YapSessions" },
  config = function()
    require("harness").setup({
      model_groups = {
        agent = "anthropic/claude-sonnet-5-6",
        flash = "anthropic/claude-haiku-5-5",
      },
      -- 既存のキーと重なるものを無効にする
      keymaps = {
        sessions = "",
        sessions_all = "",
        guard = "",
        change_model = "",
        live = "",
        scratch = "",
        symbols = "",
      },
    })
    -- 危険なコマンドの承認は guard board でしか答えられない
    vim.api.nvim_create_user_command("YapGuard", function()
      require("harness").guard()
    end, { desc = "Toggle the yap guard board" })
    vim.api.nvim_create_user_command("YapSessions", function(cmd)
      require("harness").sessions(cmd.bang and "all" or nil)
    end, { bang = true, desc = "Pick a saved yap session (! for all projects)" })
  end,
}
