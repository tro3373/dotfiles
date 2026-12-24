#!/usr/bin/env bash

# yank を端末へ送る設定のテスト (実 tmux と実 nvim)。
# 対象: lua/config/base.lua と conf.d/100_base.vim の TextYankPost。
# 手元の端末に見立てた外側の tmux の buffer に、yank した文字列が届くことを確かめる。

start_outer() {
  local name="${1}" cmd="${2}"
  tmux -L "outer-${name}" -f "${tmp}/on.conf" new-session -d -s s -x 100 -y 30 "${cmd}"
}

# 末尾の改行も比べるため、読んだ中身の後ろに . を付ける
read_buffer() {
  tmux -L "outer-${1}" show-buffer 2>/dev/null || true
  printf .
}

wait_buffer() {
  local name="${1}" expected="${2}"
  while ((SECONDS < deadline)); do
    [[ $(read_buffer "${name}") == "${expected}." ]] && break
    command sleep 0.2
  done
  # 期待値の後に別の中身で上書きされないことも見る
  command sleep 0.5
  read_buffer "${name}"
}

check() {
  local desc="${1}" name="${2}" expected="${3}" got
  got=$(wait_buffer "${name}" "${expected}")
  if [[ ${got} == "${expected}." ]]; then
    echo "ok   - ${desc}"
    return
  fi
  printf 'FAIL - %s\n  expected: %q\n  actual:   %q\n' "${desc}" "${expected}" "${got%.}"
  failed=1
}

cleanup() {
  local kind place
  for kind in lua vim; do
    for place in direct nested reattach charwise delete named; do
      tmux -L "outer-${kind}-${place}" kill-server 2>/dev/null || true
      tmux -L "inner-${kind}-${place}" kill-server 2>/dev/null || true
    done
  done
  trash "${tmp}"
}

# ssh: 1 なら ssh 先で起動した nvim、空なら手元の画面で起動した nvim
# copy: nvim 組み込みの clipboard provider が打つ command。
#   既定の provider は tmux か実際の clipboard へ書くので、必ず差し替える
write_nvim() {
  local name="${1}" ssh="${2}" keys="${3}" copy="${4}"
  local file="${tmp}/${name}.sh" env_line="unset SSH_CONNECTION SSH_TTY REMOTEHOST"
  if [[ -n ${ssh} ]]; then
    env_line='export SSH_CONNECTION="1 2 3 4"'
  fi
  cat >"${file}" <<SH
#!/usr/bin/env bash
${env_line}
exec nvim --clean -n \\
  --cmd "let g:clipboard = {'name': 'fake', 'copy': {'+': ${copy}, '*': ${copy}}, 'paste': {'+': ['true'], '*': ['true']}}" \\
  ${load[${name%%-*}]} \\
  -c "lua vim.defer_fn(function() vim.api.nvim_input('${keys}') end, 1000)" "${tmp}/in.txt"
SH
  chmod +x "${file}"
}

start_direct() {
  local name="${1}"
  write_nvim "$@"
  start_outer "${name}" "env -u TMUX ${tmp}/${name}.sh"
}

start_nested() {
  local name="${1}"
  write_nvim "$@"
  start_outer "${name}" "env -u TMUX tmux -L inner-${name} -f ${tmp}/external.conf new-session ${tmp}/${name}.sh"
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
  printf 'yanked text\nsecond line\n' >"${tmp}/in.txt"
  echo "set -s set-clipboard on" >"${tmp}/on.conf"
  # アプリが出す OSC52 を無視する設定。clip 経由なら届く
  echo "set -s set-clipboard external" >"${tmp}/external.conf"
  local -A load=(
    [lua]="--cmd 'set rtp^=${root}/apps/nvim/nvim' -c 'lua require([[config.global]]) require([[config.compat]]) require([[config.base]])'"
    [vim]="-c 'let g:is_linux = 1' -c 'source ${root}/apps/vim/.vim/conf.d/100_base.vim'"
  )

  local kind noop="['true']" shared
  for kind in lua vim; do
    start_direct "${kind}-direct" 1 yy "${noop}"
    start_nested "${kind}-nested" 1 yy "${noop}"
    start_nested "${kind}-reattach" "" yy "${noop}"
    start_nested "${kind}-charwise" "" yiw "${noop}"
    # provider と端末が同じ clipboard へ書く、手元の画面の再現
    shared="['tmux', '-L', 'outer-${kind}-delete', 'load-buffer', '-']"
    start_nested "${kind}-delete" "" yyjdd "${shared}"
    shared="['tmux', '-L', 'outer-${kind}-named', 'load-buffer', '-']"
    start_nested "${kind}-named" "" 'yyj\"ayy' "${shared}"
  done
  local deadline=$((SECONDS + 15))
  for kind in lua vim; do
    check "${kind}: ssh 先の tmux 外の yank が OSC52 で届く" "${kind}-direct" $'yanked text\n'
    check "${kind}: ssh 先の tmux 内の yank が clip 経由で届く" "${kind}-nested" $'yanked text\n'
    check "${kind}: SSH_CONNECTION 無しで起動した tmux 内の yank が届く" "${kind}-reattach" $'yanked text\n'
    check "${kind}: 文字単位の yank に改行を足さない" "${kind}-charwise" "yanked"
    check "${kind}: 削除した行を、前の yank で上書きしない" "${kind}-delete" $'second line\n'
    check "${kind}: 名前付き register への yank は clipboard に送らない" "${kind}-named" $'yanked text\n'
  done
  return "${failed}"
}

main "$@"
