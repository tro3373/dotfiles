local M = {}

local clip = vim.fn.expand("~/.dot/bin/clip")

local function is_started_over_ssh()
  return (vim.env.REMOTEHOST or "") .. (vim.env.SSH_CONNECTION or "") ~= ""
end

function M.copy(lines)
  if vim.env.IS_VAGRANT == "1" then
    return
  end
  -- tmux は起動後に別の端末から attach されるので、起動時の環境で ssh 先かを決められない
  if vim.env.TMUX and vim.fn.executable(clip) == 1 then
    vim.fn.system({ clip }, lines)
    return
  end
  if not is_started_over_ssh() then
    return
  end
  -- vim.fn.system の子プロセスは /dev/tty を開けず、tmux 外の clip は失敗する。
  require("vim.ui.clipboard.osc52").copy("+")(lines)
end

return M
