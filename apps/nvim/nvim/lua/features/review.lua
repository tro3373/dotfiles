local function review()
  local cwd = vim.fn.getcwd()
  if vim.env.TMUX then
    vim.system({
      "tmux",
      "new-window",
      "-a",
      "-n",
      "review",
      "-c",
      cwd,
      "zsh",
      "-ic",
      "git_review --auto || { echo 'Press Enter to close'; read -r _; }",
    }, { text = true }, function(res)
      if res.code ~= 0 then
        vim.schedule(function()
          vim.notify("Review: tmux new-window failed: " .. vim.trim(res.stderr), vim.log.levels.ERROR)
        end)
      end
    end)
    return
  end
  vim.cmd.tabnew()
  vim.fn.jobstart({ "git_review", "--auto" }, { term = true, cwd = cwd })
  vim.cmd.startinsert()
end

vim.api.nvim_create_user_command(
  "Review",
  review,
  { desc = "ブランチの差分を使い捨て worktree の tig status で見る" }
)

vim.keymap.set(
  "n",
  "<Leader>R",
  "<Cmd>Review<CR>",
  { silent = true, desc = "Review: ブランチの差分を tig で見る" }
)

vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("review-markdown", { clear = true }),
  pattern = "markdown",
  callback = function(ev)
    vim.keymap.set("n", "<Leader>r", "<Cmd>Review<CR>", {
      buffer = ev.buf,
      silent = true,
      desc = "Review: ブランチの差分を tig で見る",
    })
  end,
})
