#!/usr/bin/env bash

# apps/zsh/.zsh/30.alias.zsh の my_ls のテスト。
#
# 担保したいのは、標準入力が端末でない所 (Claude Code の Bash 等) で、
# パス無しの ls が標準入力を待たずに一覧を出すこと。
# exa (eza) は標準入力が端末でないと、そこからファイル名を読む。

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

# alias_file が呼ぶ zsh の関数を stub にして、my_ls を呼ぶ
# shellcheck disable=SC2016 # zsh -c の中で展開する
readonly zsh_my_ls='has() { command -v "$1" >/dev/null; }; compdef() { :; }; source "$1"; shift; my_ls "$@"'

call_my_ls() {
  (
    cd "${work_dir}" || exit 1
    timeout 2 zsh -f -c "${zsh_my_ls}" my_ls "${alias_file}" "$@" 2>&1
    printf 'rc=%s' "$?"
  )
}

# 書き手が開いたままの pipe を標準入力にする。標準入力を読むと時間切れで 124 になる
run_my_ls() {
  sleep 5 | call_my_ls "$@"
}

run_stdin() {
  printf '%s\n' "$1" | call_my_ls --stdin
}

main() {
  set -uo pipefail
  local pass=0 fail=0 work_dir
  work_dir=$(mktemp -d)
  # shellcheck disable=SC2064 # local 変数のため trap 定義時に展開する
  trap "rm -rf '${work_dir}'" EXIT
  touch "${work_dir}/a.txt" "${work_dir}/.hidden"
  mkdir "${work_dir}/sub"
  touch "${work_dir}/sub/b.txt"

  check 'パス無しの ls は cwd の一覧を出す' $'a.txt\nsub\nrc=0' "$(run_my_ls)"
  check 'パス無しの ls -a は隠しファイルも出す' $'.hidden\na.txt\nsub\nrc=0' "$(run_my_ls -a)"
  check 'ls -ltra は止まらない' 'rc=0' "$(run_my_ls -ltra | tail -n 1)"
  check 'パスを付けた ls はそのパスだけを出す' $'b.txt\nrc=0' "$(run_my_ls sub)"
  check 'オプションとパスを付けた ls もそのパスだけを出す' $'b.txt\nrc=0' "$(run_my_ls -a sub)"
  check '--stdin はパスを標準入力から読む' $'a.txt\nrc=0' "$(run_stdin a.txt)"

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
