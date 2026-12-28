#!/usr/bin/env bash

# sd で yazi と oil を行き来するテスト (実 tmux・実 nvim・実 yazi。yazi.nvim と oil.nvim が要る)。
# 対象: apps/vim/.vim/conf.d/213_yazi.lua、212_oil.lua、apps/yazi/yazi/keymap.toml

check() {
  local desc="$1"
  shift
  for _ in $(seq 1 50); do
    if "$@"; then
      printf 'ok   - %s\n' "${desc}"
      return
    fi
    command sleep 0.2
  done
  failed=1
  printf 'FAIL - %s\n' "${desc}"
  tmux capture-pane -p -t s
}

nvim_expr() {
  nvim --server "${tmp}/nvim.sock" --remote-expr "$1" 2>/dev/null
}

expr_is() {
  [[ $(nvim_expr "$1") == "$2" ]]
}

screen_has() {
  tmux capture-pane -p -t s | command grep -qF -- "$1"
}

keys() {
  tmux send-keys -t s "$@"
}

yazi_shows() {
  command_is yazi && screen_has "$1"
}

command_is() {
  [[ $(tmux display-message -p -t s '#{pane_current_command}') == "$1" ]]
}

window_count_is() {
  [[ $(tmux list-windows -t s | wc -l) == "$1" ]]
}

pane_layout() {
  tmux list-panes -t s -F '#{pane_left},#{pane_top} #{pane_width}x#{pane_height} #{pane_active}'
}

pane_layout_is() {
  [[ $(pane_layout) == "$1" ]]
}

zoomed_is() {
  [[ $(tmux display-message -p -t s '#{window_zoomed_flag}') == "$1" ]]
}

# yazi の window が閉じて nvim に戻り、式が期待の値になったか
nvim_back() {
  command_is nvim && window_count_is 1 && expr_is "$1" "$2"
}

popup_shows() {
  expr_is '&filetype' yazi && screen_has "$1"
}

main() {
  set -euo pipefail
  if ! tmux-sandbox --inside; then
    exec tmux-sandbox "${BASH_SOURCE[0]}" "$@"
  fi
  local lazy_dir="${XDG_DATA_HOME:-${HOME}/.local/share}/nvim/lazy"
  if ! command -v yazi >/dev/null || [[ ! -d ${lazy_dir}/yazi.nvim || ! -d ${lazy_dir}/oil.nvim ]]; then
    echo "skip - yazi, yazi.nvim or oil.nvim is missing"
    exit 0
  fi
  tmp=$(mktemp -d /tmp/test-yazi-oil-toggle.XXXXXX)
  # trash は socket を移せないので、先に nvim を終わらせて socket を消させる
  trap 'nvim_expr "execute(\"qa!\")" || true; command sleep 0.5; trash "${tmp}"' EXIT
  failed=0
  mkdir -p "${tmp}/work/sub"
  touch "${tmp}/work/top.txt" "${tmp}/work/sub/inner.txt"
  local config
  config="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../yazi/yazi" && pwd)"

  tmux -f /dev/null new-session -e "YAZI_CONFIG_HOME=${config}" -d -s s -x 120 -y 30
  keys "nvim --listen ${tmp}/nvim.sock ${tmp}/work/top.txt" Enter
  check "nvim が起動する" expr_is 'v:vim_did_enter' 1
  command sleep 1
  local nvim_pane
  nvim_pane=$(tmux display-message -p -t s '#{pane_id}')

  keys sd
  check "sd で yazi が開く" yazi_shows top.txt
  tmux select-window -t "${nvim_pane}"
  keys sd
  check "開いたままの yazi があれば、2 つ目を開かずそこに移る" yazi_shows top.txt
  check "yazi の window は 1 つだけ" window_count_is 2

  keys g g
  command sleep 0.5
  keys l
  check "yazi で sub に入る" yazi_shows "${tmp}/work/sub"
  command sleep 0.5
  keys f
  command sleep 0.5
  keys -l sd
  command sleep 1
  check "入力欄では sd が文字になる" command_is yazi
  # 入力欄を抜け、入力欄を閉じ、残った絞り込みを解く
  for _ in 1 2 3; do
    keys Escape
    command sleep 0.4
  done

  keys s d
  check "yazi の sd で、移動先のディレクトリが oil で開く" nvim_back 'bufname()' "oil://${tmp}/work/sub/"
  command sleep 0.5

  keys sd
  check "oil の sd で、同じディレクトリの yazi に戻る" yazi_shows "${tmp}/work/sub"
  command sleep 0.5
  keys q
  check "yazi を q で閉じても oil に切り替わらず、元の buffer に戻る" nvim_back 'bufname()' "oil://${tmp}/work/sub/"

  nvim_expr "execute('edit ${tmp}/work/top.txt')" >/dev/null
  keys sd
  check "Enter を試すために yazi を開く" yazi_shows top.txt
  command sleep 0.5
  keys g g
  command sleep 0.5
  keys Enter
  check "ディレクトリで Enter を押すと、yazi のまま中に入る" yazi_shows "${tmp}/work/sub"
  command sleep 0.5
  keys -l -- -
  check "- で親ディレクトリに上がる" yazi_shows top.txt
  command sleep 0.5
  keys Enter
  check "もう一度 Enter で中に入る" yazi_shows "${tmp}/work/sub"
  command sleep 0.5
  keys Enter
  check "ファイルで Enter を押すと、nvim で開く" nvim_back 'expand("%:t")' inner.txt

  nvim_expr "execute('edit ${tmp}/work/top.txt')" >/dev/null
  keys sd
  check "もう一度 yazi が開く" yazi_shows top.txt
  command sleep 0.5
  keys s s
  check "yazi の ss で検索の入力欄が出る" screen_has "Search via fd"
  keys Escape
  command sleep 0.3
  keys Escape
  command sleep 0.3
  keys q
  check "yazi を q で閉じるとファイルに戻る" nvim_back 'expand("%:t")' top.txt

  keys sd
  check "e を試すために yazi を開く" yazi_shows top.txt
  command sleep 0.5
  keys e
  check "yazi の e でも oil が開く" nvim_back 'bufname()' "oil://${tmp}/work/"
  nvim_expr "execute('edit ${tmp}/work/top.txt')" >/dev/null

  tmux split-window -d -v -t "${nvim_pane}" 'command sleep 1000'
  nvim_expr "execute('split | resize 3')" >/dev/null
  command sleep 0.5
  local before splits
  before=$(pane_layout)
  splits=$(nvim_expr 'winrestcmd()')
  keys sd
  check "上下に分けた pane でも yazi が開く" yazi_shows top.txt
  check "yazi は nvim の pane と同じ位置と大きさ" pane_layout_is "${before}"
  command sleep 0.5
  keys q
  check "q で閉じると nvim に戻る" nvim_back 'expand("%:t")' top.txt
  check "閉じた後も pane の配置は同じ" pane_layout_is "${before}"
  check "閉じた後も nvim の中の分割は同じ" expr_is 'winrestcmd()' "${splits}"

  tmux resize-pane -Z -t "${nvim_pane}"
  keys sd
  check "zoom した pane でも yazi が開く" yazi_shows top.txt
  check "yazi も zoom のまま" zoomed_is 1
  command sleep 0.5
  keys q
  check "zoom した nvim に戻る" nvim_back 'expand("%:t")' top.txt
  check "nvim も zoom のまま" zoomed_is 1
  tmux resize-pane -Z -t "${nvim_pane}"
  tmux kill-pane -a -t "${nvim_pane}"
  nvim_expr "execute('only')" >/dev/null

  keys sD
  check "sD で oil が直接開く" expr_is 'bufname()' "oil://${tmp}/work/"

  nvim_expr "execute('edit ${tmp}/work/top.txt')" >/dev/null
  nvim_expr "luaeval('(function() vim.env.TMUX = nil return 1 end)()')" >/dev/null
  keys sd
  check "tmux の外では popup で開く" popup_shows top.txt
  check "popup は全画面" expr_is 'winwidth(0) == &columns && winheight(0) == &lines - &cmdheight' 1
  command sleep 0.5
  keys s d
  check "popup の yazi でも sd で oil が開く" expr_is 'bufname()' "oil://${tmp}/work/"

  nvim_expr "execute('edit ${tmp}/work/sub/inner.txt')" >/dev/null
  nvim_expr "luaeval('(function() vim.fn.executable = function() return 0 end return 1 end)()')" >/dev/null
  keys sd
  check "yazi が無ければ oil で開く" expr_is 'bufname()' "oil://${tmp}/work/sub/"
  return "${failed}"
}

main "$@"
