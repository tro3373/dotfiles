#!/usr/bin/env bash

# bin/clip が、呼ばれた端末へ stdin を OSC52 で送ることを、隔離した tmux の pane で確かめる。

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

wait_file() {
  local file="$1" deadline=$((SECONDS + 10))
  while [[ ! -s ${file} ]] && ((SECONDS < deadline)); do command sleep 0.1; done
}

# 末尾の改行も比べるため、読んだ中身の後ろに . を付ける
copied_by() {
  local name="$1" cmd="$2"
  tmux -L "${name}" -f "${tmp}/tmux.conf" new-session -d -s s \
    "${cmd}; echo \$? >${tmp}/${name}.rc; command sleep 10"
  wait_file "${tmp}/${name}.rc"
  command sleep 0.3
  tmux -L "${name}" show-buffer 2>/dev/null || true
  tmux -L "${name}" kill-server
  printf .
}

cleanup() {
  trash "${tmp}"
}

main() {
  set -euo pipefail
  if ! tmux-sandbox --inside; then
    exec tmux-sandbox "${BASH_SOURCE[0]}" "$@"
  fi
  pass=0
  fail=0
  local clip rc=0 long
  clip=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/clip
  tmp=$(mktemp -d /tmp/test-clip.XXXXXX)
  trap cleanup EXIT
  echo "set -s set-clipboard on" >"${tmp}/tmux.conf"
  long=$(printf 'x%.0s' {1..500})

  check "改行を含む日本語がそのまま届く" $'あ\nb\n.' "$(copied_by multiline "printf 'あ\nb\n' | ${clip}")"
  check "base64 が折り返す長さでも届く" "${long}." "$(copied_by long "printf ${long} | ${clip}")"
  check "stdout を捨てる呼び方でも届く" "a." "$(copied_by silent "printf a | ${clip} >/dev/null 2>&1")"
  perl -MPOSIX -e 'setsid; exec @ARGV' "${clip}" <<<"a" >/dev/null 2>"${tmp}/err" || rc=$?
  check "端末が無ければ失敗する" 1 "${rc}"
  check "端末が無い理由を stderr に出す" 1 "$(grep -c /dev/tty "${tmp}/err")"

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
