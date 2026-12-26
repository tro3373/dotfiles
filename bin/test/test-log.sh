#!/usr/bin/env bash

# bin/lib/log のユニットテスト。
#
# 担保したいのは:
#   * log・info・warn・die は、日時を付けた 1 行を色付きで stderr へ出す。stdout には出さない。
#   * die と、command が足りない hass は、終了コード 1 で抜ける。
#   * ink が無くても、メッセージは stderr に出る。

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) && readonly script_dir
bin_dir=$(cd "${script_dir}/.." && pwd) && readonly bin_dir
readonly esc=$'\033'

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

# usage: run <PATH> <lib を source した後に打つ command>
# stdout・stderr・終了コードを out・err・rc に入れる。日時は D に固定する。
run() {
  local err_file="${tmp}/err"
  out=$(PATH="$1" "${BASH}" -c "date() { echo D; }; source '${bin_dir}/lib/log'; $2" 2>"${err_file}" </dev/null)
  rc=$?
  err=$(<"${err_file}")
}

test_messages() {
  local name code
  while read -r name code; do
    run "${bin_dir}:${PATH}" "${name} 'a  b' '*'"
    check "${name} の stderr" "${esc}[${code}D a  b *${esc}[0m" "${err}"
    check "${name} は stdout に出さない" "" "${out}"
    check "${name} の終了コード" "$([[ ${name} == die ]] && echo 1 || echo 0)" "${rc}"
  done <<'TABLE'
log 0m
info 1;36m
warn 1;33m
die 1;31m
TABLE
}

test_hass() {
  run "${bin_dir}:${PATH}" "hass bash cat; echo next"
  check "全部あれば続ける" "next" "${out}"
  run "${bin_dir}:${PATH}" "hass bash no_such_command; echo next"
  check "無ければ続けない" "" "${out}"
  check "無ければ終了コード 1" "1" "${rc}"
  check "無い command の名前を出す" "${esc}[1;31mD ==> No no_such_command command exist.${esc}[0m" "${err}"
}

test_without_ink() {
  mkdir "${tmp}/path"
  ln -s "$(command -v cat)" "${tmp}/path/cat"
  run "${tmp}/path" "info hello"
  check "ink が無くても stderr に出す" "D hello" "${err}"
  check "ink が無くても stdout に出さない" "" "${out}"
}

main() {
  set -uo pipefail
  local pass=0 fail=0 tmp out err rc
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # local 変数なので定義時に展開する
  trap "rm -rf '${tmp}'" EXIT
  test_messages
  test_hass
  test_without_ink
  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
