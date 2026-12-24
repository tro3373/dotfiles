-- fzf の preview が使う bat が動くかを調べ、失敗したら bat のエラー文を警告に出す。
-- preview の枠ではエラー文が途中で切れ、直し方まで読めない。
local M = {}

function M.run()
  if vim.fn.executable("bat") == 0 then
    return
  end
  vim.system({ "bat", "--color=never", "--paging=never" }, { stdin = "\n", text = true }, function(res)
    if res.code == 0 then
      return
    end
    -- bat は --color=never でもエラー文に色を付ける
    local msg = vim.trim(res.stderr:gsub("\27%[[%d;]*m", ""))
    vim.schedule(function()
      vim.notify("bat が失敗: " .. msg, vim.log.levels.WARN)
    end)
  end)
end

return M
