#!/usr/bin/env bash

# ssh 先の yank のテスト (実 tmux と実 nvim)。
# 対象: lua/config/base.lua の yank_post_in_remote と、init.vim で動く nvim が読む conf.d/100_base.vim の PassThroughClip。
# ssh 先の nvim で yank した文字列が、手元の端末に見立てた外側の tmux の buffer に届くことを確かめる。

start_outer() {
  local name="${1}" cmd="${2}"
  tmux -L "outer-${name}" -f "${tmp}/on.conf" new-session -d -s s -x 100 -y 30 "${cmd}"
}

wait_buffer() {
  local name="${1}" got=""
  for _ in $(seq 1 75); do
    got=$(tmux -L "outer-${name}" show-buffer 2>/dev/null || true)
    [[ -n ${got} ]] && break
    command sleep 0.2
  done
  printf '%s' "${got}"
}

check() {
  local desc="${1}" name="${2}" got
  got=$(wait_buffer "${name}")
  if [[ ${got} == "yanked text" ]]; then
    echo "ok   - ${desc}"
    return
  fi
  echo "FAIL - ${desc}: got '${got}'"
  failed=1
}

cleanup() {
  local name
  for name in outer-{lua,vim}-{direct,nested} inner-{lua,vim}; do
    tmux -L "${name}" kill-server 2>/dev/null || true
  done
  trash "${tmp}"
}

main() {
  set -euo pipefail
  if ! tmux-sandbox --inside; then
    exec tmux-sandbox "${BASH_SOURCE[0]}" "$@"
  fi
  failed=0
  root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
  tmp=$(mktemp -d /tmp/test-yank-remote.XXXXXX)
  trap cleanup EXIT
  echo "yanked text" >"${tmp}/in.txt"
  echo "set -s set-clipboard on" >"${tmp}/on.conf"
  # アプリが出す OSC52 を無視する設定。clip 経由なら届く
  echo "set -s set-clipboard external" >"${tmp}/external.conf"
  # nvim 組み込みの clipboard provider も tmux へ書くので、何もしない物に差し替える
  cat >"${tmp}/nvim.sh" <<SH
#!/usr/bin/env bash
export SSH_CONNECTION="1 2 3 4"
exec nvim \\
  --cmd "let g:clipboard = {'name': 'noop', 'copy': {'+': 'true', '*': 'true'}, 'paste': {'+': 'true', '*': 'true'}}" \\
  -c "lua vim.defer_fn(function() vim.cmd('normal! yy') end, 2000)" "\$@" "${tmp}/in.txt"
SH
  cp "${tmp}/nvim.sh" "${tmp}/lua.sh"
  cat >"${tmp}/vim.sh" <<SH
#!/usr/bin/env bash
exec "${tmp}/nvim.sh" -u NONE -c "source ${root}/apps/vim/.vim/conf.d/100_base.vim"
SH
  chmod +x "${tmp}"/*.sh

  local kind
  for kind in lua vim; do
    start_outer "${kind}-direct" "env -u TMUX ${tmp}/${kind}.sh"
    start_outer "${kind}-nested" "env -u TMUX tmux -L inner-${kind} -f ${tmp}/external.conf new-session ${tmp}/${kind}.sh"
  done
  for kind in lua vim; do
    check "${kind} の設定、ssh 先の tmux 外: OSC52 で届く" "${kind}-direct"
    check "${kind} の設定、ssh 先の tmux 内: clip 経由で届く" "${kind}-nested"
  done
  return "${failed}"
}

main "$@"
