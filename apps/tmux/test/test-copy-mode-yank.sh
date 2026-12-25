#!/usr/bin/env bash

# copy-mode の y が、選択した行を外側の端末の clipboard へ送ることを、OS ごとの設定で確かめる。

wait_until() {
  local deadline=$((SECONDS + 10))
  until "$@" >/dev/null 2>&1; do
    ((SECONDS < deadline)) || return 1
    command sleep 0.1
  done
}

inner_shows_text() { grep -q copyme < <(tmux -L inner capture-pane -p); }
outer_has_buffer() { tmux -L outer show-buffer; }

check_conf() {
  local os="$1" got
  cat >"${tmp}/inner.conf" <<EOF
set -s set-clipboard on
setw -g mode-keys vi
source-file ${root}/apps/tmux/.tmux/tmux.conf.${os}
EOF
  tmux -L outer -f "${tmp}/outer.conf" new-session -d -s s -x 100 -y 30 \
    "env -u TMUX tmux -L inner -f ${tmp}/inner.conf new-session 'echo copyme; command sleep 60'"
  wait_until inner_shows_text || true
  tmux -L inner copy-mode
  tmux -L inner send-keys -X history-top
  tmux -L inner send-keys -X begin-selection
  tmux -L inner send-keys -X end-of-line
  tmux -L outer send-keys y
  wait_until outer_has_buffer || true
  got=$(tmux -L outer show-buffer 2>/dev/null || true)
  tmux -L inner kill-server
  tmux -L outer kill-server 2>/dev/null || true
  if [[ ${got} != copyme ]]; then
    printf 'FAIL - %s: y で端末に届く\n  expected: copyme\n  actual:   %q\n' "${os}" "${got}"
    failed=1
    return
  fi
  echo "ok   - ${os}: y で端末に届く"
}

cleanup() {
  trash "${tmp}"
}

main() {
  set -euo pipefail
  if ! tmux-sandbox --inside; then
    exec tmux-sandbox "${BASH_SOURCE[0]}" "$@"
  fi
  failed=0
  root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
  tmp=$(mktemp -d /tmp/test-copy-mode-yank.XXXXXX)
  trap cleanup EXIT
  echo "set -s set-clipboard on" >"${tmp}/outer.conf"
  local os
  for os in linux macosx; do check_conf "${os}"; done
  return "${failed}"
}
main "$@"
