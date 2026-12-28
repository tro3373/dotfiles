#!/usr/bin/env bash

# extension/bookmark-edit/install.sh のテスト。HOME と user data dir は使い捨てを使う。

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

field() {
  python3 -c 'import json, sys; v = json.load(open(sys.argv[1]))[sys.argv[2]]; print(v if isinstance(v, str) else " ".join(v))' "$1" "$2"
}

main() {
  set -euo pipefail
  local here
  here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
  tmproot=$(mktemp -d)
  trap 'rm -rf "${tmproot}"' EXIT

  local default_dir=.config/google-chrome
  [[ ${OSTYPE} == darwin* ]] && default_dir='Library/Application Support/Google/Chrome'
  local out manifest
  out=$(env -u CHROME_USER_DATA_DIR -u XDG_CONFIG_HOME HOME="${tmproot}/home" "${here}/install.sh")
  manifest="${tmproot}/home/${default_dir}/NativeMessagingHosts/dot.bookmark_edit.json"

  check 'HOME の Chrome に登録する' 'dot.bookmark_edit' "$(field "${manifest}" name)"
  check 'host は、隣の host.py の絶対パス' "${here}/host.py" "$(field "${manifest}" path)"
  check 'host.py は実行できる' 'yes' "$([[ -x ${here}/host.py ]] && echo yes)"
  # 拡張の id は manifest の key から Chrome が決める値
  check '許可するのは、この拡張の id だけ' 'chrome-extension://nfghnghmjgenhjinoljbmelnampckilb/' \
    "$(field "${manifest}" allowed_origins)"
  check '残りの手順を出す' 'yes' "$([[ ${out} == *chrome://extensions* ]] && echo yes)"

  local first
  first=$(<"${manifest}")
  env -u CHROME_USER_DATA_DIR -u XDG_CONFIG_HOME HOME="${tmproot}/home" "${here}/install.sh" >/dev/null
  check '2 回流しても同じ中身' "${first}" "$(<"${manifest}")"

  CHROME_USER_DATA_DIR="${tmproot}/user data" HOME="${tmproot}/other" "${here}/install.sh" >/dev/null
  check 'CHROME_USER_DATA_DIR の下に登録する' "${first}" \
    "$(<"${tmproot}/user data/NativeMessagingHosts/dot.bookmark_edit.json")"
  check 'CHROME_USER_DATA_DIR を指定すると、HOME には書かない' 'no' \
    "$([[ -e ${tmproot}/other ]] && echo yes || echo no)"

  echo
  echo "pass=${pass} fail=${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
