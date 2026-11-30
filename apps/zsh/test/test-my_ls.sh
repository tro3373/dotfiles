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

# shellcheck disable=SC2016
readonly zsh_my_ls='has() { command -v "$1" >/dev/null; }; compdef() { :; }; source "$1"; shift; my_ls "$@"'

call_my_ls() {
  (
    cd "${work_dir}" || exit 1
    timeout 2 zsh -f -c "${zsh_my_ls}" my_ls "${alias_file}" "$@" 2>&1
    printf 'rc=%s' "$?"
  )
}

run_my_ls() {
  call_my_ls "$@" < <(sleep 5)
}

run_stdin() {
  printf '%s\n' "$1" | call_my_ls --stdin
}

main() {
  set -uo pipefail
  local pass=0 fail=0 work_dir
  work_dir=$(mktemp -d)
  touch "${work_dir}/a.txt" "${work_dir}/.hidden"
  mkdir "${work_dir}/sub"
  touch "${work_dir}/sub/b.txt"

  check 'パス無しの ls は cwd の一覧を出す' $'a.txt\nsub\nrc=0' "$(run_my_ls)"
  check 'パス無しの ls -a は隠しファイルも出す' $'.hidden\na.txt\nsub\nrc=0' "$(run_my_ls -a)"
  check 'ls -ltra は隠しファイルも含めて一覧を出す' '2' "$(run_my_ls -ltra | grep -cE ' (\.hidden|a\.txt)$')"
  check '標準入力が /dev/null のパス無しの ls も cwd の一覧を出す' $'a.txt\nsub\nrc=0' "$(call_my_ls </dev/null)"
  check 'パスを付けた ls はそのパスだけを出す' $'b.txt\nrc=0' "$(run_my_ls sub)"
  check 'オプションとパスを付けた ls もそのパスだけを出す' $'b.txt\nrc=0' "$(run_my_ls -a sub)"
  check '在らないパスの ls は cwd の一覧を出さない' 'rc=2' "$(run_my_ls nonexist | grep -v 'No such file')"
  check '--stdin はパスを標準入力から読む' $'a.txt\nrc=0' "$(run_stdin a.txt)"

  rm -rf "${work_dir}"
  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
