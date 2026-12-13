#!/usr/bin/env bash

# apps/vim/.vim/conf.d/214_image.lua のテスト (実 tmux と実 nvim、image.nvim と magick が要る)。
# markdown の画像が、記法のある行の末尾のすぐ下から、次の行のすぐ上までに描かれることを確かめる。
# tmux の status line が上にあるときは、端末へ送る位置がその行数だけ下がることも確かめる。
# pane の pty が端末と違う cell 寸法を報告しても、画像が端末の cell 寸法で作られることも確かめる。

# $1=説明、$2=markdown の 3 行目。画像の上端と下端の画面行を、3 行目の末尾と 4 行目の画面行と比べる
check() {
  local desc="$1" out="${tmp}/out" actual
  printf '# t\n\n%s\nBELOW\n' "$2" >"${tmp}/t.md"
  : >"${out}"
  tmux send-keys -t s "OUT=${out} nvim ${tmp}/t.md -c 'luafile ${tmp}/dump.lua'" Enter
  for _ in $(seq 1 100); do
    [[ -s ${out} ]] && break
    command sleep 0.2
  done
  actual=$(<"${out}")
  # 次の send-keys が終了中の nvim に届かないよう、shell に戻るまで待つ
  for _ in $(seq 1 50); do
    [[ $(tmux display -p -t s '#{pane_current_command}') != nvim ]] && break
    command sleep 0.1
  done
  if [[ ${actual} != ok* ]]; then
    fail=$((fail + 1))
    printf 'FAIL - %s\n  %s\n' "${desc}" "${actual}"
    return
  fi
  pass=$((pass + 1))
  printf 'ok   - %s\n' "${desc}"
}

# 外の端末へ届いた「画像を置く cursor 位置」の行
image_row() {
  command grep -aoP '\x1b\[\d+;\d+H\x1b_G' "${tmp}/term.log" | command grep -aoP '\d+(?=;)' | sort -u | tr '\n' ' ' | command sed 's/ $//' || true
}

# $1=status line が下のときに端末へ送った行、$2=上のときの行
check_status_shift() {
  local desc="status line が上なら、端末へ送る行が 1 行下がる"
  if [[ -z $1 || $2 != "$(($1 + 1))" ]]; then
    fail=$((fail + 1))
    printf 'FAIL - %s\n  bottom: %q\n  top:    %q\n' "${desc}" "$1" "$2"
    return
  fi
  pass=$((pass + 1))
  printf 'ok   - %s\n' "${desc}"
}

# pane の pty の cell 寸法を tmux の既定 (16x32) にし、表示する高さ (pixel) が端末の cell (10x21) の倍数かを見る
check_cell_size() {
  local desc="pane の pty の cell 寸法が端末と違っても、端末の cell 寸法で描く" height rows
  python3 - "$(tmux display -p -t s '#{pane_tty}')" <<'PY'
import fcntl, os, struct, sys, termios
fd = os.open(sys.argv[1], os.O_RDONLY | os.O_NOCTTY)
rows, cols, _, _ = struct.unpack("HHHH", fcntl.ioctl(fd, termios.TIOCGWINSZ, b"\0" * 8))
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, cols * 16, rows * 32))
PY
  : >"${tmp}/term.log"
  check "pane の pty の cell 寸法が 16x32" "![a](./t.png)"
  height=$(command grep -aoP '_G[^;\x1b]*a=p[^;\x1b]*' "${tmp}/term.log" | command grep -aoP '(?<=h=)\d+' | sort -u | tr '\n' ' ' | command sed 's/ $//' || true)
  rows=$(command grep -oP '(?<=image=)\d+-\d+' "${tmp}/out" || true)
  rows=$((${rows#*-} - ${rows%-*} + 1))
  if [[ ${height} != "$((rows * 21))" ]]; then
    fail=$((fail + 1))
    printf 'FAIL - %s\n  rows: %q\n  height: %q\n' "${desc}" "${rows}" "${height}"
    return
  fi
  pass=$((pass + 1))
  printf 'ok   - %s\n' "${desc}"
}

main() {
  set -euo pipefail
  if ! tmux-sandbox --inside; then
    exec tmux-sandbox "${BASH_SOURCE[0]}" "$@"
  fi
  tmp=$(mktemp -d /tmp/test-image-wrap.XXXXXX)
  trap 'trash "${tmp}"' EXIT
  pass=0
  fail=0
  magick -size 300x200 xc:red "${tmp}/t.png"
  cat >"${tmp}/dump.lua" <<'EOF'
vim.defer_fn(function()
  local img = require("image").get_images()[1]
  local line = vim.api.nvim_buf_get_lines(0, 2, 3, false)[1]
  local last = vim.fn.screenpos(0, 3, #line).row
  local below = vim.fn.screenpos(0, 4, 1).row
  local msg = "no image rendered"
  if img and img.is_rendered then
    -- rendered_geometry.y は 0 始まり、screenpos は 1 始まり
    local top = img.rendered_geometry.y + 1
    local bottom = top + img.rendered_geometry.height - 1
    local ok = top == last + 1 and bottom == below - 1
    msg = ("%s image=%d-%d line_end=%d below=%d"):format(ok and "ok" or "misplaced", top, bottom, last, below)
  end
  vim.fn.writefile({ msg }, vim.env.OUT)
  vim.cmd("qa!")
end, 3000)
EOF

  tmux -f /dev/null new-session -d -s s -x 80 -y 40
  tmux set -g allow-passthrough on
  tmux set -g status-position bottom
  # cell が 10x21 pixel の端末として attach し、端末へ届く出力を記録する
  python3 - "${tmp}/term.log" <<'PY' &
import fcntl, os, pty, struct, sys, termios
pid, fd = pty.fork()
if pid == 0:
    os.execvp("tmux", ["tmux", "attach", "-t", "s"])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 80, 80 * 10, 40 * 21))
with open(sys.argv[1], "ab") as log:
    while True:
        try:
            data = os.read(fd, 65536)
        except OSError:
            break
        if not data:
            break
        log.write(data)
        log.flush()
PY
  command sleep 1

  check "1 画面行に収まる行" "![a](./t.png)"
  check "折り返す行" "![a](./t.png) $(printf 'x%.0s' $(seq 1 150))"

  local bottom top
  : >"${tmp}/term.log"
  check "status line が下" "![a](./t.png)"
  bottom=$(image_row)
  tmux set -g status-position top
  : >"${tmp}/term.log"
  check "status line が上" "![a](./t.png)"
  top=$(image_row)
  check_status_shift "${bottom}" "${top}"
  check_cell_size

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  if [[ ${fail} -ne 0 ]]; then
    return 1
  fi
}

main "$@"
