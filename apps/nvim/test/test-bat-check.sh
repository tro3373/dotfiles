#!/usr/bin/env bash

# features/bat_check.lua のテスト (nvim --clean headless)。
# bat は PATH の先頭に置いた stub に差し替える。

write_driver() {
  cat >"$1" <<'LUA'
vim.opt.rtp:prepend(vim.env.nvim_conf)
local bin = vim.env.stub_dir .. "/bat"
local path = vim.env.PATH
local fail, total = 0, 0

local function check(desc, body, want)
  total = total + 1
  vim.env.PATH = path
  vim.fn.delete(bin)
  if body then
    vim.fn.writefile({ "#!/bin/sh", body }, bin)
    vim.fn.setfperm(bin, "rwxr-xr-x")
  else
    vim.env.PATH = vim.env.stub_dir
  end
  local got = {}
  vim.notify = function(msg, level)
    table.insert(got, { msg, level })
  end
  require("features.bat_check").run()
  vim.wait(want and 3000 or 300, function()
    return #got > 0
  end)
  local ok = vim.deep_equal(got, want and { { want, vim.log.levels.WARN } } or {})
  if not ok then
    fail = fail + 1
  end
  print(("%s - %s"):format(ok and "ok  " or "FAIL", desc))
  if not ok then
    print(vim.inspect(got))
  end
end

check("成功したら警告しない", "exit 0", nil)
check(
  "失敗したら色を除いたエラー文を警告する",
  [[printf '\033[31m[bat error]\033[0m: broken cache\n' >&2; exit 1]],
  "bat が失敗: [bat error]: broken cache"
)
check("bat が無ければ警告しない", nil, nil)

print(("pass=%d fail=%d"):format(total - fail, fail))
os.exit(fail == 0 and 0 or 1)
LUA
}

main() {
  set -euo pipefail

  local script_dir nvim_conf
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  nvim_conf=$(cd "${script_dir}/../nvim" && pwd)

  # EXIT trap は main を抜けた後に走るので local にしない
  tmproot=$(mktemp -d)
  trap 'rm -rf "${tmproot}"' EXIT

  mkdir "${tmproot}/bin"
  write_driver "${tmproot}/driver.lua"
  nvim_conf="${nvim_conf}" stub_dir="${tmproot}/bin" PATH="${tmproot}/bin:${PATH}" \
    nvim --headless --clean -l "${tmproot}/driver.lua"
}

main "$@"
