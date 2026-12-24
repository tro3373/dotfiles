local M = {}

function M.list()
  local paths = {}
  local seen = {}
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
      local buf = vim.api.nvim_win_get_buf(win)
      local name = vim.api.nvim_buf_get_name(buf)
      if not seen[buf] and name ~= "" and vim.bo[buf].buftype == "" then
        seen[buf] = true
        table.insert(paths, name)
      end
    end
  end
  return paths
end

function M.copy()
  local paths = M.list()
  if #paths == 0 then
    vim.notify("CopyBufPaths: no file buffers", vim.log.levels.WARN)
    return
  end
  vim.fn.setreg("+", table.concat(paths, "\n"))
  require("features.terminal_clipboard").copy(paths)
  vim.notify(("CopyBufPaths: copied %d paths"):format(#paths))
end

vim.api.nvim_create_user_command(
  "CopyBufPaths",
  M.copy,
  { desc = "タブに表示しているファイルの絶対パスをクリップボードへコピー" }
)

return M
