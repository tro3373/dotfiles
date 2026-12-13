#!/usr/bin/env bash

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) && readonly script_dir
alias_file=$(cd "${script_dir}/.." && pwd)/.zsh/30.alias.zsh && readonly alias_file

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

# git_worktree の stub は、GWT_OUT を stdout に出し、GWT_RC で終わる。
# shellcheck disable=SC2016
readonly zsh_gt='has() { command -v "$1" >/dev/null; }; compdef() { :; }; wlog() { :; }
git_worktree() { [[ -n $GWT_OUT ]] && print -r -- "$GWT_OUT"; return $GWT_RC; }
source "$1"; shift; gt "$@"; rc=$?; print -r -- "rc=$rc pwd=$PWD"'

run_gt() {
  (cd "${start_dir}" && timeout 5 zsh -f -c "${zsh_gt}" gt "${alias_file}" "$@" 2>&1)
}

main() {
  set -uo pipefail
  local pass=0 fail=0 work_dir start_dir dest_dir
  work_dir=$(mktemp -d)
  # shellcheck disable=SC2064 # local 変数なので定義時に展開する
  trap "rm -rf '${work_dir}'" EXIT
  start_dir="${work_dir}/start"
  dest_dir="${work_dir}/dest"
  mkdir -p "${start_dir}" "${dest_dir}"

  check "成功して path を出したら cd する" "rc=0 pwd=${dest_dir}" \
    "$(GWT_OUT="${dest_dir}" GWT_RC=0 run_gt -r)"
  check "失敗しても path を出したら cd し、終了コードは残す" "rc=1 pwd=${dest_dir}" \
    "$(GWT_OUT="${dest_dir}" GWT_RC=1 run_gt -r)"
  check "失敗して何も出さなければ cd しない" "rc=1 pwd=${start_dir}" \
    "$(GWT_OUT='' GWT_RC=1 run_gt -r)"
  check "path でない出力はそのまま出す" $'hello\nrc=0 pwd='"${start_dir}" \
    "$(GWT_OUT=hello GWT_RC=0 run_gt -l)"

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
