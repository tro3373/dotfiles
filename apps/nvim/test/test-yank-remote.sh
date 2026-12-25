#!/usr/bin/env bash

start_outer() {
  local name="${1}" cmd="${2}"
  tmux -L "outer-${name}" -f "${tmp}/on.conf" new-session -d -s s -x 100 -y 30 "${cmd}" \; \
    pipe-pane -t s "cat >${tmp}/${name}.raw"
}

# 末尾の改行も比べるため、読んだ中身の後ろに . を付ける
read_buffer() {
  tmux -L "outer-${1}" show-buffer 2>/dev/null || true
  printf .
}

all_arrived() {
  local name
  for name in "${names[@]}"; do
    if [[ -z ${expected[${name}]} && ! -s ${tmp}/${name}.register ]]; then
      return 1
    fi
    if [[ $(read_buffer "${name}") != "${expected[${name}]}." ]]; then
      return 1
    fi
  done
  return 0
}

wait_arrival() {
  local deadline=$((SECONDS + 15))
  while ((SECONDS < deadline)); do
    all_arrived && return
    command sleep 0.2
  done
}

let_late_overwrites_land() { command sleep 0.5; }

check() {
  local name="${1}" got
  got=$(read_buffer "${name}")
  if [[ ${got} == "${expected[${name}]}." ]]; then
    echo "ok   - ${name}: ${desc[${name}]}"
    return
  fi
  printf 'FAIL - %s: %s\n  expected: %q\n  actual:   %q\n' \
    "${name}" "${desc[${name}]}" "${expected[${name}]}" "${got%.}"
  failed=1
}

# tmux は payload の改行を読み飛ばすので、端末へ書かれた byte 列そのものを見る
check_sent_in_one_line() {
  local name="${1}" payload
  payload=$(printf '%s' "${expected[${name}]}" | base64 | tr -d '\n')
  if grep -qaF "]52;c;${payload}" "${tmp}/${name}.raw"; then
    echo "ok   - ${name}: base64 が折り返す長さでも 1 行で送る"
    return
  fi
  echo "FAIL - ${name}: base64 が折り返す長さでも 1 行で送る"
  failed=1
}

cleanup() {
  local name
  for name in "${names[@]}"; do
    tmux -L "outer-${name}" kill-server 2>/dev/null || true
    tmux -L "inner-${name}" kill-server 2>/dev/null || true
  done
  trash "${tmp}"
}

env_line_of() {
  case "${1}" in
    started-over-ssh) echo 'export SSH_CONNECTION="1 2 3 4"' ;;
    started-in-vagrant) echo 'export SSH_CONNECTION="1 2 3 4" IS_VAGRANT=1' ;;
    *) echo "unset SSH_CONNECTION SSH_TTY REMOTEHOST" ;;
  esac
}

# 実際の clipboard へ書かないよう、X と Wayland を外す
write_vim() {
  local name="${1}" origin="${2}" keys="${3}"
  cat >"${tmp}/${name}.vim" <<VIM
let g:is_windows = 0 | let g:is_cygmsys2 = 0 | let g:is_mac = 0 | let g:is_linux = 1
let g:is_wsl = 0 | let g:is_orb = 0 | let g:is_ubuntu = 0
source ${root}/apps/vim/.vim/conf.d/100_base.vim
source ${root}/apps/vim/.vim/conf.d/102_funcs.vim
autocmd TextYankPost * call writefile(['yanked'], '${tmp}/${name}.register')
call timer_start(1000, {-> feedkeys("${keys//</\\<}", 't')})
VIM
  cat >"${tmp}/${name}.sh" <<SH
#!/usr/bin/env bash
unset DISPLAY WAYLAND_DISPLAY
$(env_line_of "${origin}")
exec vim --clean -n -S "${tmp}/${name}.vim" "${tmp}/in.txt"
SH
  chmod +x "${tmp}/${name}.sh"
}

# 既定の provider は tmux か実際の clipboard へ書くので、必ず差し替える
write_nvim() {
  local name="${1}" origin="${2}" keys="${3}" provider="${4}"
  local register="${tmp}/${name}.register"
  local copy="['tee', '${register}']"
  if [[ ${provider} == provider-shares-terminal-clipboard ]]; then
    copy="['tmux', '-L', 'outer-${name}', 'load-buffer', '-']"
  fi
  cat >"${tmp}/${name}.sh" <<SH
#!/usr/bin/env bash
$(env_line_of "${origin}")
export PATH="${tmp}/bin:\${PATH}"
exec nvim --clean -n \\
  --cmd "let g:clipboard = {'name': 'fake', 'copy': {'+': ${copy}, '*': ${copy}}, 'paste': {'+': ['cat', '${register}'], '*': ['cat', '${register}']}}" \\
  --cmd 'set rtp^=${root}/apps/nvim/nvim' \\
  -c 'lua require([[config.global]]) require([[config.compat]]) require([[config.base]]) require([[features.bufpaths]])' \\
  -c 'source ${root}/apps/vim/.vim/conf.d/102_funcs.vim' \\
  -c "lua vim.defer_fn(function() vim.api.nvim_input('${keys}') end, 1000)" "${tmp}/in.txt"
SH
  chmod +x "${tmp}/${name}.sh"
}

add_case() {
  local name="${1}" place="${2}" origin="${3}" keys="${4}" provider="${5}"
  names+=("${name}")
  expected[${name}]="${6}"
  desc[${name}]="${7}"
  case "${name%%-*}" in
    lua) write_nvim "${name}" "${origin}" "${keys}" "${provider}" ;;
    vim) write_vim "${name}" "${origin}" "${keys}" ;;
  esac
  case "${place}" in
    outside-tmux) start_outer "${name}" "env -u TMUX ${tmp}/${name}.sh" ;;
    inside-tmux) start_outer "${name}" "env -u TMUX tmux -L inner-${name} -f ${tmp}/on.conf new-session ${tmp}/${name}.sh" ;;
  esac
}

add_yank_cases() {
  local kind="${1}"
  add_case "${kind}-direct" outside-tmux started-over-ssh yy separate-provider \
    $'yanked text\n' "ssh 先の tmux 外の yank が OSC52 で届く"
  add_case "${kind}-nested" inside-tmux started-over-ssh yy separate-provider \
    $'yanked text\n' "ssh 先の tmux 内の yank が届く"
  add_case "${kind}-reattach" inside-tmux started-locally yy separate-provider \
    $'yanked text\n' "SSH_CONNECTION 無しで起動した tmux 内の yank が届く"
  add_case "${kind}-charwise" inside-tmux started-locally yiw separate-provider \
    "yanked" "文字単位の yank に改行を足さない"
  add_case "${kind}-blockwise" inside-tmux started-locally '<C-v>jly' separate-provider \
    $'ya\nse\n' "矩形の yank を、provider が書く中身と揃える"
  add_case "${kind}-unnamed" inside-tmux started-locally '\"\"yy' separate-provider \
    $'yanked text\n' "無名 register を明示した yank も届く"
  add_case "${kind}-local" outside-tmux started-locally yy separate-provider \
    "" "tmux 外の手元の yank は端末に送らない"
  add_case "${kind}-vagrant" inside-tmux started-in-vagrant yy separate-provider \
    "" "IS_VAGRANT の yank は端末に送らない"
  add_case "${kind}-named" inside-tmux started-locally 'yyj\"ayy' provider-shares-terminal-clipboard \
    $'yanked text\n' "名前付き register への yank は clipboard に送らない"
}

main() {
  set -euo pipefail
  if ! tmux-sandbox --inside; then
    exec tmux-sandbox "${BASH_SOURCE[0]}" "$@"
  fi
  failed=0
  root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
  tmp=$(mktemp -d /tmp/test-yank-remote.XXXXXX)
  # EXIT trap は main を抜けた後に走り、local の変数を読めない
  names=()
  declare -gA expected=() desc=()
  trap cleanup EXIT
  local long
  long=$(printf 'x%.0s' {1..90})
  printf 'yanked text\nsecond line\n%s\n' "${long}" >"${tmp}/in.txt"
  echo "set -s set-clipboard on" >"${tmp}/on.conf"
  mkdir "${tmp}/bin"
  cat >"${tmp}/bin/pandoc" <<'SH'
#!/usr/bin/env bash
[[ " $* " == *" --quiet "* ]] || echo "[WARNING] missing title" >&2
echo "<p>rich</p>"
SH
  chmod +x "${tmp}/bin/pandoc"

  add_yank_cases lua
  add_yank_cases vim
  add_case "lua-delete" inside-tmux started-locally yyjdd provider-shares-terminal-clipboard \
    $'second line\n' "削除した行を、前の yank で上書きしない"
  add_case vim-delete inside-tmux started-locally yyjdd no-provider \
    $'yanked text\n' "削除した行は端末に送らない"
  add_case vim-long outside-tmux started-over-ssh Gyy no-provider \
    "${long}"$'\n' "長い行の yank が届く"
  add_case vim-clippath inside-tmux started-locally ':call ClipFullPath()<CR>' no-provider \
    "${tmp}/in.txt" "tmux 内の ClipFullPath が届く"
  add_case lua-richtext inside-tmux started-locally ':call CopyAsRichText()<CR>' separate-provider \
    $'<p>rich</p>\n' "tmux 内の CopyAsRichText が届く"
  add_case lua-bufpaths inside-tmux started-locally ':CopyBufPaths<CR>' separate-provider \
    "${tmp}/in.txt" "SSH_CONNECTION 無しで起動した tmux 内の :CopyBufPaths が届く"
  add_case lua-clippath inside-tmux started-locally ':call ClipFullPath()<CR>' separate-provider \
    "${tmp}/in.txt" "SSH_CONNECTION 無しで起動した tmux 内の ClipFullPath が届く"
  add_case lua-clippath-direct outside-tmux started-over-ssh ':call ClipFullPath()<CR>' separate-provider \
    "${tmp}/in.txt" "ssh 先の tmux 外の ClipFullPath が OSC52 で届く"
  add_case lua-clippath-vagrant inside-tmux started-in-vagrant ':call ClipFullPath()<CR>' separate-provider \
    "${tmp}/in.txt" "IS_VAGRANT でも ClipFullPath は届く"

  wait_arrival
  let_late_overwrites_land
  local name
  for name in "${names[@]}"; do check "${name}"; done
  check_sent_in_one_line vim-long
  return "${failed}"
}

main "$@"
