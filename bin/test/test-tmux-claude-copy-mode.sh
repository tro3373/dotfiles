#!/usr/bin/env bash

# bin/tmux-claude-copy-mode と、apps/tmux/.tmux.conf の copy mode の binding のテスト (実 tmux 使用)。
# Claude Code の代わりに、全画面表示と書き出しを真似る fake の claude を pane で動かす。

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

# ctrl+o で transcript を開き、[ で会話を履歴へ書き出し、q で全画面表示へ戻る。
write_fake_claude() {
  cat >"${tmp}/fake-claude" <<'EOF'
#!/usr/bin/env bash
fullscreen() { printf '\e[?1049h\e[H\e[2Jprompt\n'; }
stty raw -echo
fullscreen
while IFS= read -rsn1 key; do
  case "${key}" in
    $'\x0f') printf '\e[H\e[2Jtranscript\n' ;;
    '[') printf '\e[?1049l'; seq -f 'line %g' 300 | sed 's/$/\r/' ;;
    q) fullscreen ;;
  esac
done
EOF
  chmod +x "${tmp}/fake-claude"
}

pane_value() {
  tmux display -p -t "$1" "$2"
}

wait_for() {
  local target="$1" format="$2" expected="$3" _
  for _ in $(seq 60); do
    [[ $(pane_value "${target}" "${format}") == "${expected}" ]] && return 0
    sleep 0.1
  done
  return 1
}

# send-keys で pane に送ったキーは binding を通らない。
# 別の session の pane で client を attach し、その端末へ打つ。
prefix_key() {
  tmux select-window -t "$1"
  tmux send-keys -t keyboard C-t "$2"
}

start_server() {
  # zsh -ic が rc で PATH を書き換えず、worktree の bin/ を引くようにする
  PATH="${bin_dir}:${PATH}" ZDOTDIR="${tmp}/zdotdir" \
    tmux -f "${conf}" new-session -d -s t -n claude -x 120 -y 30 \
    "exec -a claude bash '${tmp}/fake-claude'"
  tmux set -g prefix C-t
  tmux new-window -d -t t: -n shell 'bash --norc'
  tmux new-session -d -s keyboard -x 120 -y 32 'env -u TMUX tmux attach -t t'
  wait_for t:claude '#{alternate_on}' 1 || true
}

test_claude_pane() {
  local key
  for key in Space '[' ']'; do
    prefix_key t:claude "${key}"
    wait_for t:claude '#{pane_in_mode}' 1 || true
    check "${key}: Claude の pane で copy mode に入る" '1' "$(pane_value t:claude '#{pane_in_mode}')"
    check "${key}: 書き出した会話が、先頭の行から履歴に残る" '1' \
      "$(tmux capture-pane -p -t t:claude -S - | grep -cx 'line 1')"
    tmux send-keys -t t:claude -X cancel
    wait_for t:claude '#{alternate_on}' 1 || true
    check "${key}: copy mode を抜けると全画面表示に戻る" '1' "$(pane_value t:claude '#{alternate_on}')"
    # 次の key で、前の key の書き出しを先頭の行と取り違えないようにする
    tmux clear-history -t t:claude
  done
}

test_other_pane() {
  prefix_key t:shell Space
  wait_for t:shell '#{pane_in_mode}' 1 || true
  check 'Claude 以外の pane でも copy mode に入る' '1' "$(pane_value t:shell '#{pane_in_mode}')"
  tmux send-keys -t t:shell -X cancel
  wait_for t:shell '#{pane_in_mode}' 0 || true
  check 'Claude 以外の pane では、抜けた後に q を送らない' '0' \
    "$(tmux capture-pane -p -t t:shell | grep -c '\$ q$')"
}

main() {
  set -uo pipefail
  local pass=0 fail=0 tmp test_dir bin_dir conf
  test_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  bin_dir="$(dirname "${test_dir}")"
  if ! "${bin_dir}/tmux-sandbox" --inside; then
    exec "${bin_dir}/tmux-sandbox" "$0" "$@"
  fi
  conf="$(dirname "${bin_dir}")/apps/tmux/.tmux.conf"
  tmp=$(mktemp -d /tmp/tmux-claude-copy-mode-test.XXXXXX)
  # shellcheck disable=SC2064 # local 変数なので定義時に展開する
  trap "rm -rf '${tmp}'" EXIT
  mkdir -p "${tmp}/zdotdir"
  write_fake_claude
  start_server

  check 'fake の claude を pane_current_command が claude と見る' 'claude' "$(pane_value t:claude '#{pane_current_command}')"
  test_claude_pane
  test_other_pane

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
