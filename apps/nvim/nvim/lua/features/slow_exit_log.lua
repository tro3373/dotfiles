if vim.fn.has("linux") == 0 then
  return
end

local watcher = vim.fs.joinpath(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)), "slow_exit_log.sh")
local log_path = vim.fs.joinpath(vim.fn.stdpath("log"), "slow-exit.log")

-- 端末で起動した nvim は、画面側の親プロセスと --embed の本体に分かれる。
-- 端末の切断や :detach の後は、本体の親が systemd などに変わる
local function tui_pid()
  local restarting = (vim.v.exitreason or ""):find("^restart")
  if restarting or not vim.list_contains(vim.v.argv, "--embed") then
    return nil
  end
  local parent = vim.uv.os_getppid()
  local parent_exe = vim.uv.fs_readlink(("/proc/%d/exe"):format(parent))
  if parent_exe ~= vim.uv.fs_readlink("/proc/self/exe") then
    return nil
  end
  return tostring(parent)
end

local function describe()
  local clients = vim.tbl_map(function(client)
    return client.name
  end, vim.lsp.get_clients())
  return ("file=%s ft=%s lsp=%s"):format(vim.api.nvim_buf_get_name(0), vim.bo.filetype, table.concat(clients, ","))
end

vim.api.nvim_create_autocmd("VimLeavePre", {
  group = vim.api.nvim_create_augroup("SlowExitLog", { clear = true }),
  callback = function()
    local cmd = { watcher, log_path, describe(), tostring(vim.fn.getpid()), tui_pid() }
    pcall(vim.fn.jobstart, cmd, { detach = true })
  end,
  desc = "終了が遅かったときだけ記録する",
})
