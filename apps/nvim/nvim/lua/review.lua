-- :Review - cwd の repo のブランチの差分を、使い捨ての worktree の tig status で見る (git_review --auto)。
-- バッファのディレクトリでなく cwd を使う (task.md のように repo の外のファイルを開いていることがある)。

local M = {}

local cmd = { "git_review", "--auto" }

function M.argv(cwd)
  if vim.env.TMUX then
    return vim.list_extend({ "tmux", "split-window", "-v", "-c", cwd }, cmd)
  end
  return vim.deepcopy(cmd)
end

function M.review()
  local cwd = vim.fn.getcwd()
  local argv = M.argv(cwd)
  if vim.env.TMUX then
    vim.system(argv)
    return
  end
  vim.cmd.tabnew()
  vim.fn.jobstart(argv, { term = true, cwd = cwd })
  vim.cmd.startinsert()
end

vim.api.nvim_create_user_command(
  "Review",
  M.review,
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

return M
