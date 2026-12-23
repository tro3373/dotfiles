#!/usr/bin/env bash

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
local out = {}
vim.system = function(argv, _, on_exit)
  local quoted = vim.tbl_map(function(a)
    return "[" .. a .. "]"
  end, argv)
  out = { "system " .. table.concat(quoted, " ") }
  on_exit({ code = 1, stderr = "no space for new pane\n" })
end
vim.schedule = function(fn)
  fn()
end
vim.notify = function(msg)
  table.insert(out, "notify " .. msg)
end
vim.fn.jobstart = function(argv, opts)
  out = {
    "jobstart " .. table.concat(argv, " "),
    "cwd " .. opts.cwd,
    "term " .. tostring(opts.term),
    "tabs " .. #vim.api.nvim_list_tabpages(),
  }
  return 1
end
require("features.review")
require("features.run")
vim.cmd.cd(vim.fn.fnameescape(vim.env.rv_cwd))
for f in vim.gsplit(vim.env.rv_file, ":", { plain = true }) do
  vim.cmd("edit " .. vim.fn.fnameescape(f))
end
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

run_case() {
  local mode="$1" file="$2" tmux="${3:-}"
  : >"${probe}"
  (
    unset TMUX TMUX_PANE
    [[ -n ${tmux} ]] && export TMUX="${tmux}" TMUX_PANE='%9'
    rv_conf="${conf}" rv_mode="${mode}" rv_file="${file}" rv_cwd="${repo}" rv_out="${probe}" \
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

  check 'tmux 内: 右隣の window の対話 zsh で git_review --auto。window を開けない失敗を通知' \
    "$(printf '%s\n%s' "system [tmux] [new-window] [-a] [-n] [review] [-c] [${repo}] [zsh] [-ic] [git_review --auto || { echo 'Press Enter to close'; read -r _; }]" 'notify Review: tmux new-window failed: no space for new pane')" \
    "$(run_case launch "${outside}" /tmp/tmux-sock,1,0)"

  check 'tmux 外: 新しいタブの terminal で cwd (repo の外のファイルを開いていても)' \
    "$(printf 'jobstart git_review --auto\ncwd %s\nterm true\ntabs 2' "${repo}")" \
    "$(run_case launch "${outside}")"

  check '<Leader>R は markdown でないバッファでも Review' \
    "$(printf 'R=<Cmd>Review<CR>\nr=<Cmd>Run<CR>')" \
    "$(run_case maps "${repo}/a.lua")"

  check 'markdown では <Leader>r が Review' \
    "$(printf 'R=<Cmd>Review<CR>\nr=<Cmd>Review<CR>')" \
    "$(run_case maps "${outside}")"

  check 'markdown を開いた後も、他のバッファの <Leader>r は Run' \
    "$(printf 'R=<Cmd>Review<CR>\nr=<Cmd>Run<CR>')" \
    "$(run_case maps "${outside}:${repo}/a.lua")"

  echo
  echo "pass=${pass} fail=${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
