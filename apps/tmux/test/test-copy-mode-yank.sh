#!/usr/bin/env bash

wait_until() {
  local deadline=$((SECONDS + 10))
  until "$@" >/dev/null 2>&1; do
    ((SECONDS < deadline)) || return 1
    command sleep 0.1
  done
}

inner_shows_text() { grep -q copyme < <(tmux -L inner capture-pane -p); }
outer_has_buffer() { tmux -L outer show-buffer; }

# .tmux.conf は ~/.tmux の OS 別の設定も読むので、HOME ごとこの checkout に向ける
start_nested_tmux() {
  mkdir "${tmp}/home"
  ln -s "${root}/apps/tmux/.tmux" "${tmp}/home/.tmux"
  echo "set -s set-clipboard on" >"${tmp}/outer.conf"
  tmux -L outer -f "${tmp}/outer.conf" new-session -d -s s -x 100 -y 30 \
    "env -u TMUX HOME=${tmp}/home tmux -L inner -f ${root}/apps/tmux/.tmux.conf new-session 'echo copyme; command sleep 60'"
  wait_until inner_shows_text
}

cleanup() {
  tmux -L inner kill-server 2>/dev/null || true
  tmux -L outer kill-server 2>/dev/null || true
  trash "${tmp}"
}

main() {
  set -euo pipefail
  if ! tmux-sandbox --inside; then
    exec tmux-sandbox "${BASH_SOURCE[0]}" "$@"
  fi
  local got
  root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
  tmp=$(mktemp -d /tmp/test-copy-mode-yank.XXXXXX)
  trap cleanup EXIT
  start_nested_tmux
  tmux -L inner copy-mode
  tmux -L inner send-keys -X history-top
  tmux -L inner send-keys -X begin-selection
  tmux -L inner send-keys -X end-of-line
  tmux -L outer send-keys y
  wait_until outer_has_buffer || true
  got=$(tmux -L outer show-buffer 2>/dev/null || true)
  if [[ ${got} != copyme ]]; then
    printf 'FAIL - copy-mode の y で端末に届く\n  expected: copyme\n  actual:   %q\n' "${got}"
    return 1
  fi
  echo "ok   - copy-mode の y で端末に届く"
}
main "$@"
