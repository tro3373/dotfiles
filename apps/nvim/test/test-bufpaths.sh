#!/usr/bin/env bash

# apps/nvim/nvim/lua/features/bufpaths.lua の :CopyBufPaths のテスト (実 nvim headless)。
# 対象は、タブ (tabpage) の window に表示しているファイルの buffer。
# bufpaths.lua だけを --clean な nvim に読み込む。
# クリップボードの provider に依存しないよう、vim.fn.setreg を差し替えて渡された値を probe に書く。

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
conf=$(cd "${script_dir}/../nvim" && pwd)

tmproot=$(mktemp -d)
trap 'rm -rf "${tmproot}"' EXIT
probe="${tmproot}/probe.txt"

pass=0
fail=0

check() {
  local desc="$1" expected="$2" actual="$3"
  if [[ ${expected} != "${actual}" ]]; then
    fail=$((fail + 1))
    printf 'FAIL - %s\n  expected: %q\n  actual:   %q\n' "${desc}" "${expected}" "${actual}"
    return
  fi
  pass=$((pass + 1))
  printf 'ok   - %s\n' "${desc}"
}

driver="${tmproot}/driver.lua"
cat >"${driver}" <<'LUA'
vim.opt.rtp:prepend(vim.env.bp_conf)
vim.notify = function() end
local got = { "NOT_CALLED" }
vim.fn.setreg = function(reg, value)
  got = { reg, unpack(vim.split(value, "\n", { plain = true })) }
end
require("features.bufpaths")
-- bp_files の 1 つ目は今の window、2 つ目以降は bp_open (既定 tabedit) で開く
local open = vim.env.bp_open ~= "" and vim.env.bp_open or "tabedit"
local first = true
for f in vim.gsplit(vim.env.bp_files or "", ":", { plain = true, trimempty = true }) do
  vim.cmd((first and "edit" or open) .. " " .. vim.fn.fnameescape(f))
  first = false
end
if vim.env.bp_extra == "noname" then
  vim.cmd.tabnew()
elseif vim.env.bp_extra == "nofile" then
  vim.cmd.tabnew()
  vim.bo.buftype = "nofile"
  vim.api.nvim_buf_set_name(0, "scratch")
end
vim.cmd("CopyBufPaths")
vim.fn.writefile(got, vim.env.bp_out)
vim.cmd("qa!")
LUA

# $1=開くファイル (: 区切り・work からの相対パス)、$2=追加で開く buffer の種類、
# $3=2 つ目以降のファイルを開くコマンド。probe の中身を返す
run_case() {
  : >"${probe}"
  (
    cd "${tmproot}/work" || exit 1
    bp_conf="${conf}" bp_files="$1" bp_extra="${2:-}" bp_open="${3:-}" bp_out="${probe}" \
      env -u TMUX -u SSH_CONNECTION -u REMOTEHOST nvim --headless --clean -l "${driver}" >/dev/null 2>&1
  )
  cat "${probe}"
}

main() {
  set -euo pipefail

  mkdir -p "${tmproot}/work/sub dir"
  touch "${tmproot}/work/a.txt" "${tmproot}/work/sub dir/b.txt"
  local a="${tmproot}/work/a.txt" b="${tmproot}/work/sub dir/b.txt"

  check '別々のタブで開いた 2 ファイルを絶対パスで + レジスタへ入れる' \
    "$(printf '+\n%s\n%s' "${a}" "${b}")" "$(run_case 'a.txt:sub dir/b.txt')"

  check '同じタブに分割で開いたファイルも含める' \
    "$(printf '+\n%s\n%s' "${a}" "${b}")" "$(run_case 'a.txt:sub dir/b.txt' '' 'rightbelow split')"

  check 'どのタブにも表示していない buffer は含めない' \
    "$(printf '+\n%s' "${b}")" "$(run_case 'a.txt:sub dir/b.txt' '' edit)"

  check '複数のタブに表示している同じファイルは 1 回だけ' \
    "$(printf '+\n%s' "${a}")" "$(run_case 'a.txt:a.txt')"

  check '名前のない buffer は含めない' \
    "$(printf '+\n%s' "${a}")" "$(run_case 'a.txt' noname)"

  check 'ファイルでない buffer (buftype=nofile) は含めない' \
    "$(printf '+\n%s' "${a}")" "$(run_case 'a.txt' nofile)"

  check 'ファイルの buffer が無ければレジスタを書かない' \
    'NOT_CALLED' "$(run_case '')"

  echo
  echo "pass=${pass} fail=${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
