#!/usr/bin/env bash
#
# fix-exif-dates の引数の扱いを確かめる。exiftool が無くても、メディアを探す前までで決まる振る舞いだけを見る。

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" && readonly script_dir
readonly target="${script_dir}/../fix-exif-dates.sh"

fail() {
  printf 'FAIL %s\n  want: %q\n  got:  %q\n' "${name}" "$1" "$2" >&2
  fails=$((fails + 1))
}

run() {
  out=$(cd "${work_dir}" && bash "${target}" "$@" 2>"${work_dir}/err")
  rc=$?
  err=$(<"${work_dir}/err")
}

expect() {
  local want_rc="$1" want_out="$2" want_err="$3"
  [[ ${rc} -ne ${want_rc} ]] && fail "rc ${want_rc}" "${rc}"
  [[ ${out} != *"${want_out}"* ]] && fail "stdout has ${want_out}" "${out}"
  [[ ${err} != *"${want_err}"* ]] && fail "stderr has ${want_err}" "${err}"
  passes=$((passes + 1))
}

main() {
  local fails=0 passes=0 name out err rc work_dir
  work_dir=$(mktemp -d)
  # shellcheck disable=SC2064 # work_dir は main の local なので、定義時に展開する
  trap "command rm -rf '${work_dir}'" EXIT

  name='-t を渡すと引数の解釈を抜けて、メディアを探しに行く'
  run -t 2024-07-15
  expect 1 '' 'メディアファイルが見つからない'

  name='-h は usage を標準出力に出して 0'
  run -h
  expect 0 'Usage: fix-exif-dates.sh -t DT' ''

  name='-t が無いとエラーと usage を標準エラーに出して 2'
  run
  expect 2 '' '==> Error: -t / --date は必須。'

  name='不明なオプションはエラーと usage を標準エラーに出して 2'
  run -x
  expect 2 '' '不明なオプション: -x'

  printf '%d passed, %d failed\n' "$((passes - fails))" "${fails}"
  [[ ${fails} -eq 0 ]]
}
main "$@"
