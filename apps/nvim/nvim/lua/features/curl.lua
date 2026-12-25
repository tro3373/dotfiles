-- JSON の API を curl で叩く。
local M = {}

local function quote(s)
  return '"' .. s:gsub('[\\"]', "\\%0") .. '"'
end

-- opts: { url, token, timeout_sec, method?, headers?, body? }。body は JSON 文字列。
-- cb(err, 応答本文) を job の終了時に呼ぶ。HTTP の status はエラーにしない。vim.system の job を返す。
-- token を argv (ps で見える) に載せないよう、curl の設定を stdin で渡す
function M.request(opts, cb)
  local conf = { "url = " .. quote(opts.url), "header = " .. quote("Authorization: Bearer " .. opts.token) }
  if opts.method then
    table.insert(conf, "request = " .. opts.method)
  end
  for _, header in ipairs(opts.headers or {}) do
    table.insert(conf, "header = " .. quote(header))
  end
  if opts.body then
    table.insert(conf, "header = " .. quote("Content-Type: application/json"))
    table.insert(conf, "data-raw = " .. quote(opts.body))
  end
  local cmd = { "curl", "-sS", "-m", tostring(opts.timeout_sec), "-K", "-" }
  return vim.system(cmd, { stdin = table.concat(conf, "\n"), text = true }, function(res)
    if res.code == 0 then
      cb(nil, res.stdout)
      return
    end
    local stderr = vim.trim(res.stderr or "")
    cb(stderr ~= "" and stderr or ("curl exit " .. res.code))
  end)
end

return M
