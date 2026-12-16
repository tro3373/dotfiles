#!/usr/bin/env bash

# 206_nvim-treesitter.lua の highlight.disable の判定のテスト (nvim --clean headless)。
#
# nvim-treesitter は stub に差し替え、setup に渡された disable を直接呼ぶ。
# parser の install や lazy.nvim の起動は要らない。

write_driver() {
  cat >"$1" <<'LUA'
local opts
package.loaded["nvim-treesitter.configs"] = {
  setup = function(o)
    opts = o
  end,
}
dofile(vim.env.ts_conf)

local cases = {
  { "tla", "tlaplus", true, "vim syntax が無い filetype は treesitter" },
  { "yaml", "yaml", true, "ホワイトリストの言語は vim syntax があっても treesitter" },
  { "python", "python", false, "vim syntax がある filetype は vim syntax のまま" },
}
local fail = 0
for _, c in ipairs(cases) do
  local ft, lang, want, desc = unpack(c)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].filetype = ft
  local got = not opts.highlight.disable(lang, buf)
  if got ~= want then
    fail = fail + 1
  end
  print(("%s - %s (%s)"):format(got == want and "ok  " or "FAIL", desc, ft))
end
print(("pass=%d fail=%d"):format(#cases - fail, fail))
os.exit(fail == 0 and 0 or 1)
LUA
}

main() {
  set -euo pipefail

  local script_dir conf
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  conf=$(cd "${script_dir}/../../vim/.vim/conf.d" && pwd)/206_nvim-treesitter.lua

  # EXIT trap は main を抜けた後に走るので local にしない
  tmproot=$(mktemp -d)
  trap 'rm -rf "${tmproot}"' EXIT

  write_driver "${tmproot}/driver.lua"
  ts_conf="${conf}" nvim --headless --clean -l "${tmproot}/driver.lua"
}

main "$@"
