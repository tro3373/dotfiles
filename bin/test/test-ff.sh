#!/usr/bin/env bash

bin_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) && readonly bin_dir

check() {
  local desc="$1" expected="$2" actual="$3"
  if [[ ${expected} != "${actual}" ]]; then
    fail=$((fail + 1))
    printf 'FAIL - %s
  expected: %q
  actual:   %q
' "${desc}" "${expected}" "${actual}"
    return
  fi
  pass=$((pass + 1))
  printf 'ok   - %s
' "${desc}"
}

main() {
  set -uo pipefail
  local pass=0 fail=0 tmp
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # local 変数なので定義時に展開する
  trap "rm -rf '${tmp}'" EXIT
  cd "${tmp}" || return 1
  local dir
  for dir in plain 'a,b' 'a&b' 'a\1b'; do
    mkdir "${dir}"
    touch "${dir}/file.txt"
    check "${dir}: 渡したディレクトリ名を付ける" "${dir}/file.txt" "$("${bin_dir}/ff" "${dir}")"
  done
  check "末尾の / を重ねない" "plain/file.txt" "$("${bin_dir}/ff" plain/)"
  check "絶対パスを保つ" "${tmp}/plain/file.txt" "$("${bin_dir}/ff" "${tmp}/plain")"
  check "名前で絞る" "" "$("${bin_dir}/ff" plain no_such_name)"
  printf '
%d passed, %d failed
' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
