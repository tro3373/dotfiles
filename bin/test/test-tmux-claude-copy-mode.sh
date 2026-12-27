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

# Claude Code の真似: ctrl+o で transcript の表示を開け閉めし、
# transcript の中の [ で会話を途中で止まりながら書き出し、q で全画面表示に戻る。
# 入力欄に入った文字は、第 1 引数のファイルに書く。
write_fake_claude() {
  cat >"${tmp}/fake-claude" <<'EOF'
#!/usr/bin/env bash
input_file="$1"
ctrl_o=$'\x0f'
backspace=$'\x7f'
input=''
view=prompt
show_prompt() { printf '\e[?1049h\e[H\e[2Jprompt> %s' "${input}"; view=prompt; }
type_char() { input+="$1"; printf '%s' "${input}" >"${input_file}"; show_prompt; }
print_lines() { local i; for i in $(seq "$1" "$2"); do printf 'line %d\r\n' "${i}"; done; }
dump() {
  printf '\e[?1049l'
  sleep 0.2
  print_lines 1 150
  sleep 0.2
  print_lines 151 300
  view=dumped
}
on_key() {
  case "${view}:$1" in
    "prompt:${ctrl_o}") printf '\e[H\e[2Jtranscript'; view=transcript ;;
    "transcript:${ctrl_o}") show_prompt ;;
    'transcript:[') dump ;;
    dumped:q) show_prompt ;;
    "prompt:${backspace}") input="${input%?}"; printf '%s' "${input}" >"${input_file}"; show_prompt ;;
    prompt:*) type_char "$1" ;;
  esac
}
: >"${input_file}"
stty raw -echo
show_prompt
while IFS= read -rsn1 key; do
  on_key "${key}"
done
EOF
  chmod +x "${tmp}/fake-claude"
}

check_eventually() {
  local desc="$1" target="$2" format="$3" expected="$4"
  wait_for "${target}" "${format}" "${expected}"
  check "${desc}" "${expected}" "$(pane_value "${target}" "${format}")"
}

pane_value() {
  tmux display -p -t "$1" "$2"
}

wait_for() {
  local target="$1" format="$2" expected="$3" _
  for _ in $(seq 100); do
    [[ $(pane_value "${target}" "${format}") == "${expected}" ]] && return 0
    sleep 0.1
  done
  return 1
}

# send-keys で pane に送ったキーは binding を通らない。
prefix_key() {
  tmux select-window -t "$1"
  tmux send-keys -t keyboard C-t "$2"
}

history_count() {
  tmux capture-pane -p -t t:claude -S - | grep -cx "$1"
}

leave_copy_mode() {
  tmux send-keys -t t:claude -X cancel
  check_eventually "$1: copy mode を抜けると全画面表示に戻る" t:claude '#{alternate_on}' 1
  check "$1: 抜けた後は q を送る印が残らない" '' "$(pane_value t:claude '#{@claude_dumped}')"
  check "$1: 入力欄に文字が残らない" '' "$(cat "${tmp}/input")"
}

check_dumped() {
  check_eventually "$1: copy mode に入る" t:claude '#{pane_in_mode}' 1
  check "$1: 会話の先頭の行が履歴に 1 つだけある" '1' "$(history_count 'line 1')"
  # 前の書き出しの最後の 1 画面は、alternate screen を抜けた時に tmux が戻すので残る
  check "$1: 書き出しが途中で止まっても、最後の行まで履歴にある" '1' "$(($(history_count 'line 300') >= 1))"
}

start_server() {
  PATH="${bin_dir}:${PATH}" ZDOTDIR="${tmp}/zdotdir" \
    tmux -f "${conf}" new-session -d -s t -n claude -x 120 -y 30 \
    "exec -a claude bash '${tmp}/fake-claude' '${tmp}/input'"
  tmux set -g prefix C-t
  tmux new-window -d -t t: -n shell 'bash --norc'
  tmux new-session -d -s keyboard -x 120 -y 32 'env -u TMUX tmux attach -t t'
  wait_for t:claude '#{alternate_on}' 1 || true
}

test_claude_pane() {
  local key
  for key in Space '[' ']'; do
    prefix_key t:claude "${key}"
    check_dumped "${key}"
    leave_copy_mode "${key}"
  done
}

test_transcript_already_open() {
  tmux send-keys -t t:claude C-o
  sleep 0.3
  prefix_key t:claude Space
  check_dumped 'transcript を開いた後'
  leave_copy_mode 'transcript を開いた後'
}

test_pressed_twice() {
  prefix_key t:claude Space
  prefix_key t:claude Space
  check_dumped '2 回続けて押す'
  leave_copy_mode '2 回続けて押す'
}

test_mode_over_copy_mode() {
  prefix_key t:claude Space
  wait_for t:claude '#{pane_in_mode}' 1 || true
  sleep 0.5
  tmux run-shell -t t:claude 'echo over'
  check_eventually 'copy mode に別の mode を重ねても、全画面表示に戻さない' t:claude '#{alternate_on}' 0
  tmux send-keys -t t:claude -X cancel
  leave_copy_mode '重ねた mode と copy mode を抜ける'
}

test_other_pane() {
  prefix_key t:shell Space
  check_eventually 'Claude 以外の pane でも copy mode に入る' t:shell '#{pane_in_mode}' 1
  tmux send-keys -t t:shell -X cancel
  wait_for t:shell '#{pane_in_mode}' 0 || true
  check 'Claude 以外の pane では、抜けた後に q を送らない' '0' \
    "$(tmux capture-pane -p -t t:shell | grep -c '\$ q$')"
}

test_missing_pane() {
  local rc=0 message
  message=$("${bin_dir}/tmux-claude-copy-mode" '%999' 2>&1) || rc=$?
  check '無い pane を渡すと、エラーを出して失敗する' '1 ==> Error: no such pane: %999' "${rc} ${message}"
}

main() {
  set -uo pipefail
  local pass=0 fail=0 tmp bin_dir conf
  bin_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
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
  test_transcript_already_open
  test_pressed_twice
  test_mode_over_copy_mode
  test_other_pane
  test_missing_pane

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
