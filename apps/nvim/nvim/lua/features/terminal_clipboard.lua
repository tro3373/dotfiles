local M = {}

local function is_started_over_ssh()
  return (vim.env.REMOTEHOST or "") .. (vim.env.SSH_CONNECTION or "") ~= ""
end

function M.copy(lines)
  -- tmux は起動後に別の端末から attach されるので、起動時の環境で ssh 先かを決められない
  if not vim.env.TMUX and not is_started_over_ssh() then
    return
  end
  require("vim.ui.clipboard.osc52").copy("+")(lines)
end

return M
