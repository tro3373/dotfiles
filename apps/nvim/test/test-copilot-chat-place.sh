#!/usr/bin/env bash

# apps/vim/.vim/conf.d/951_copilot-chat.lua の copilot_chat_place のテスト (実 nvim headless)。
# plugin を読まずに、popup の位置と高さの計算だけを確かめる。

# $1=説明、$2=期待する "row height"、$3..=top bottom cursor last want
check() {
  local desc="$1" expected="$2" actual args
  shift 2
  args=$(printf '%s,' "$@")
  args=${args%,}
  actual=$(nvim --clean --headless \
    "+luafile ${target}" \
    "+lua io.stdout:write(table.concat({ copilot_chat_place(${args}) }, ' '))" \
    "+qa!" 2>&1)
  if [[ ${expected} != "${actual}" ]]; then
    fail=$((fail + 1))
    printf 'FAIL - %s\n  expected: %q\n  actual:   %q\n' "${desc}" "${expected}" "${actual}"
    return
  fi
  pass=$((pass + 1))
  printf 'ok   - %s\n' "${desc}"
}

main() {
  set -euo pipefail
  local script_dir
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  target=$(cd "${script_dir}/../../vim/.vim/conf.d" && pwd)/951_copilot-chat.lua
  pass=0
  fail=0

  # 画面は 40 行で cmdline が 1 行 (last = 39)、設定された高さは 20
  check "下に収まれば、カーソルの 1 行下に出す" "1 20" 6 6 6 39 20
  check "選択があれば、選択の最後の行の 1 行下に出す" "5 20" 6 10 6 39 20
  check "下に収まらず上に収まれば、枠の下端を対象の 1 行上にする" "-22 20" 31 31 31 39 20
  check "上に出すときも、選択の最初の行に被らない" "-22 20" 31 35 31 39 20
  check "どちらにも収まらず下が広ければ、下に出して高さを縮める" "1 17" 20 20 20 39 20
  check "どちらにも収まらず上が広ければ、上に出して高さを縮める" "-21 19" 22 22 22 39 20
  check "空きが無くても、高さは 2 を下回らない" "-40 2" 2 39 38 39 20

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  if [[ ${fail} -ne 0 ]]; then
    return 1
  fi
}

main "$@"
