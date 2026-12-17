#!/usr/bin/env bash

# apps/nvim/nvim/lua/review.lua の :Review のテスト (実 nvim headless)。
# review.lua (と、<Leader>r の比較用に run.lua) だけを --clean な nvim に読み込む。
# 起動は vim.system / vim.fn.jobstart を差し替えて、渡された argv と cwd を probe に書く。
# tmux 自体は要らない。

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
vim.opt.rtp:prepend(vim.env.rv_conf)
vim.g.mapleader = " "
vim.notify = function() end
local out = {}
vim.system = function(argv)
  out = { "system " .. table.concat(argv, " ") }
end
vim.fn.jobstart = function(argv, opts)
  out = { "jobstart " .. table.concat(argv, " "), "cwd " .. opts.cwd, "term " .. tostring(opts.term) }
  return 1
end
require("review")
require("run")
vim.cmd.cd(vim.fn.fnameescape(vim.env.rv_cwd))
vim.cmd("edit " .. vim.fn.fnameescape(vim.env.rv_file))
vim.cmd("doautocmd FileType")
local function rhs(lhs)
  local m = vim.fn.maparg(lhs, "n", false, true)
  return m.rhs or "NONE"
end
local mode = vim.env.rv_mode
if mode == "launch" then
  vim.cmd("Review")
elseif mode == "maps" then
  out = { "R=" .. rhs(" R"), "r=" .. rhs(" r") }
end
vim.fn.writefile(out, vim.env.rv_out)
vim.cmd("qa!")
LUA

# $1=mode (launch|maps) $2=開くファイル (絶対パス) $3=TMUX の値 (空なら未設定)。probe の中身を返す
run_case() {
  : >"${probe}"
  (
    unset TMUX
    [[ -n ${3:-} ]] && export TMUX="$3"
    rv_conf="${conf}" rv_mode="$1" rv_file="$2" rv_cwd="${repo}" rv_out="${probe}" \
      nvim --headless --clean -l "${driver}" >/dev/null 2>&1
  )
  cat "${probe}"
}

main() {
  set -euo pipefail

  repo="${tmproot}/repo"
  mkdir -p "${repo}" "${tmproot}/outside"
  touch "${tmproot}/outside/task.md" "${repo}/a.lua"
  local outside="${tmproot}/outside/task.md"

  check 'tmux 内: cwd の下の pane で git_review --auto' \
    "system tmux split-window -v -c ${repo} git_review --auto" \
    "$(run_case launch "${outside}" /tmp/tmux-sock,1,0)"

  check 'tmux 外: 新しいタブの terminal で cwd (repo の外のファイルを開いていても)' \
    "$(printf 'jobstart git_review --auto\ncwd %s\nterm true' "${repo}")" \
    "$(run_case launch "${outside}")"

  check '<Leader>R は markdown でないバッファでも Review' \
    "$(printf 'R=<Cmd>Review<CR>\nr=<Cmd>Run<CR>')" \
    "$(run_case maps "${repo}/a.lua")"

  check 'markdown では <Leader>r が Review' \
    "$(printf 'R=<Cmd>Review<CR>\nr=<Cmd>Review<CR>')" \
    "$(run_case maps "${outside}")"

  echo
  echo "pass=${pass} fail=${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
