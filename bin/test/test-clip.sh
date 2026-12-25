#!/usr/bin/env bash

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

# tmux は payload の改行を読み飛ばすので、clip が書いた byte 列そのものを見る
sent_payloads() {
  local cmd="$1" deadline=$((SECONDS + 10))
  tmux -L raw -f "${tmp}/tmux.conf" new-session -d -s s "command sleep 0.5; ${cmd}; command sleep 20" \; \
    pipe-pane -t s "cat >${tmp}/raw"
  until grep -qa ']52;' "${tmp}/raw" 2>/dev/null || ((SECONDS >= deadline)); do command sleep 0.1; done
  tmux -L raw kill-server
  grep -oaE ']52;c;[A-Za-z0-9+/=]+'$'\a' "${tmp}/raw" | tr -d '\a' || true
}

wait_buffer() {
  local deadline=$((SECONDS + 10))
  until tmux -L "$1" show-buffer >/dev/null 2>&1 || ((SECONDS >= deadline)); do command sleep 0.1; done
}

copied_with_end_mark() {
  local name="$1" cmd="$2"
  tmux -L "${name}" -f "${tmp}/tmux.conf" new-session -d -s s "${cmd}; command sleep 20"
  wait_buffer "${name}"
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

  check "改行を含む日本語がそのまま届く" $'あ\nb\n.' "$(copied_with_end_mark multiline "printf 'あ\nb\n' | ${clip}")"
  check "base64 が折り返す長さでも 1 行で送る" "]52;c;$(printf '%s' "${long}" | base64 | tr -d '\n')" \
    "$(sent_payloads "printf ${long} | ${clip}")"
  check "stdout を捨てる呼び方でも届く" "a." "$(copied_with_end_mark silent "printf a | ${clip} >/dev/null 2>&1")"
  perl -MPOSIX -e 'setsid; exec @ARGV' "${clip}" <<<"a" >/dev/null 2>"${tmp}/err" || rc=$?
  check "端末が無ければ失敗する" 1 "${rc}"
  check "端末が無い理由を stderr に出す" 1 "$(grep -c /dev/tty "${tmp}/err")"

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
