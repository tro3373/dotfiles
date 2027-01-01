#!/usr/bin/env bash

# bin/tmux_ssh_dog -s のテスト。outer の tmux を端末に見立て、その中で手元役の tmux (inner) に attach する。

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

tmux_outer() { tmux -L outer "$@"; }
tmux_inner() { tmux -L inner "$@"; }

wait_for() {
  local deadline=$((SECONDS + 10))
  until "$@" || ((SECONDS >= deadline)); do command sleep 0.1; done
}
client_is() { [[ $(tmux_inner list-clients -F '#{client_session}' | sort | xargs) == "$1" ]]; }
screen_has() { [[ $(tmux_outer capture-pane -p -t "$1" 2>&1) == *"$2"* ]]; }
file_has() { grep -qF "$2" "$1" 2>/dev/null; }
yes_no() { if "$@"; then echo yes; else echo no; fi; }

# 偽の ssh は、画面に印を出し、ファイルに書かれた終了コードを読むまで待つ
write_stub() {
  mkdir -p "${tmp}/bin"
  cat >"${tmp}/bin/ssh" <<EOS
#!/usr/bin/env bash
echo "SSH[\$*] TMUX[\${TMUX:-}] TERM[\${TERM}]"
until [[ -s ${tmp}/rc ]]; do command sleep 0.1; done
exit "\$(cat "${tmp}/rc")"
EOS
  chmod +x "${tmp}/bin/ssh"
}

finish_ssh() { echo "$1" >"${tmp}/rc"; }

run_in_pane() {
  : >"${tmp}/rc"
  : >"${tmp}/result"
  tmux_inner send-keys -t work "$1; echo rc=\$? >${tmp}/result" Enter
}

test_swap_and_return() {
  run_in_pane "${target} -s z"
  wait_for screen_has term 'SSH[z]'
  check "ssh が tmux の外で window に出る" yes "$(yes_no screen_has term 'SSH[z] TMUX[] TERM[xterm-256color]')"
  check "手元の session は残る" "other work" "$(tmux_inner list-sessions -F '#S' | xargs)"
  check "入れ替えたら 0 を返す" "rc=0" "$(cat "${tmp}/result")"
  finish_ssh 130
  wait_for client_is work
  check "ssh が終わると元の session に戻る" yes "$(yes_no client_is work)"
}

test_wait_on_ssh_error() {
  run_in_pane "${target} -s z"
  wait_for screen_has term 'SSH[z]'
  finish_ssh 255
  wait_for screen_has term 'Press Enter'
  check "接続に失敗したら Enter を待つ" yes "$(yes_no screen_has term 'Press Enter')"
  tmux_outer send-keys -t term Enter
  wait_for client_is work
  check "Enter で元の session に戻る" yes "$(yes_no client_is work)"
}

test_not_swapped() {
  local desc="$1" command="$2"
  run_in_pane "${command}"
  wait_for file_has "${tmp}/result" rc=
  check "${desc}" "rc=1 work" "$(cat "${tmp}/result") $(tmux_inner list-clients -F '#{client_session}' | xargs)"
}

test_zsh_function() {
  cat >"${tmp}/ssh.zsh" <<EOS
export HOME=${tmp}/home PATH=${target%/*}:\$PATH
$(sed -n '/^function ssh()/,/^}/p' "${alias_zsh}")
ssh z
echo "after ssh function"
EOS
  run_in_pane "zsh -f ${tmp}/ssh.zsh"
  wait_for screen_has term 'SSH[z]'
  check "zsh の ssh 関数から入れ替わる" yes "$(yes_no screen_has term 'SSH[z] TMUX[]')"
  finish_ssh 0
  wait_for client_is work
  wait_for file_has "${tmp}/result" rc=
  check "zsh の ssh 関数は 2 度目の ssh をしない" 0 "$(tmux_inner capture-pane -p -t work | grep -cF 'SSH[z]' || true)"
}

test_only_the_calling_session() {
  tmux_outer new-window -d -n term2 "env -u TMUX tmux -L inner attach -t other"
  wait_for client_is "other work"
  run_in_pane "${target} -s z"
  wait_for screen_has term 'SSH[z]'
  check "別の session を映す window は変わらない" yes "$(yes_no client_is other)"
  finish_ssh 0
  wait_for client_is "other work"
  check "終わると両方の window が元に戻る" yes "$(yes_no client_is "other work")"
}

cleanup() {
  trash "${tmp}"
}

main() {
  set -euo pipefail
  if ! tmux-sandbox --inside; then
    exec tmux-sandbox "${BASH_SOURCE[0]}" "$@"
  fi
  local target alias_zsh
  target=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/tmux_ssh_dog
  alias_zsh=${target%/bin/*}/apps/zsh/.zsh/30.alias.zsh
  pass=0
  fail=0
  tmp=$(mktemp -d /tmp/test-tmux_ssh_dog.XXXXXX)
  trap cleanup EXIT
  write_stub
  # lint-ignore: uppercase tmux_ssh_dog と command が読む環境変数
  export PATH="${tmp}/bin:${PATH}" SHELL=/bin/sh TMUX_SSH_PREFIX_DOG_ENABLE_SERVERS=,z,
  tmux_inner -f /dev/null new-session -d -s work sh
  tmux_inner new-session -d -s other sh
  tmux_outer -f /dev/null start-server \; set -g remain-on-exit on \; new-session -d -s term -n term "env -u TMUX tmux -L inner attach -t work"
  wait_for client_is work

  test_swap_and_return
  test_wait_on_ssh_error
  test_not_swapped "対象外の接続先は入れ替えない" "${target} -s example"
  test_not_swapped "引数付きの ssh は入れ替えない" "${target} -s z ls"
  test_not_swapped "端末の無い呼び出しは入れ替えない" "${target} -s z </dev/null"
  test_not_swapped "tmux の外では入れ替えない" "env -u TMUX ${target} -s z"
  test_zsh_function
  test_only_the_calling_session

  tmux_inner kill-server
  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
