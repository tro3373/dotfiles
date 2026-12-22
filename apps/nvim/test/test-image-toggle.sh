#!/usr/bin/env bash

# apps/vim/.vim/conf.d/214_image.lua の <Leader>iv のテスト (実 tmux と実 nvim、image.nvim と magick が要る)。
# svg の buffer が画像とコードの間で切り替わり、コード側で編集・保存できることを確かめる。

main() {
  set -euo pipefail
  if ! tmux-sandbox --inside; then
    exec tmux-sandbox "${BASH_SOURCE[0]}" "$@"
  fi
  tmp=$(mktemp -d /tmp/test-image-toggle.XXXXXX)
  trap 'trash "${tmp}"' EXIT
  printf '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40">\n<rect width="40" height="40"/>\n</svg>\n' >"${tmp}/t.svg"
  cat >"${tmp}/run.lua" <<'EOF'
local dir = vim.env.OUT_DIR
local out = {}
local function check(desc, ok)
  out[#out + 1] = (ok and "ok   - " or "FAIL - ") .. desc
end
local function toggle()
  vim.api.nvim_feedkeys(" iv", "mx", false)
  vim.wait(700)
end
local function lines()
  return vim.api.nvim_buf_get_lines(0, 0, -1, true)
end
local function drawn()
  local images = require("image").get_images({ buffer = vim.api.nvim_get_current_buf() })
  return #images == 1 and images[1].is_rendered
end
local function none()
  return #require("image").get_images({ buffer = vim.api.nvim_get_current_buf() }) == 0
end
local function run()
  vim.cmd.edit(dir .. "/t.svg")
  local number = vim.go.number
  vim.wait(700)
  check("開くと画像になる", vim.bo.filetype == "image_nvim" and drawn())
  toggle()
  check("コードになる", #lines() == 3 and vim.bo.filetype == "svg" and vim.bo.modifiable and vim.bo.buftype == "")
  check("コードでは画像が消える", none())
  check("行番号が戻る", vim.wo.number == number)
  vim.cmd("silent! undo")
  check("undo しても空にならない", #lines() == 3)
  vim.cmd("split")
  vim.wait(300)
  check("分割してもコードのまま", #lines() == 3 and none())
  vim.cmd("close")
  vim.fn.setline(2, "<!-- edited -->")
  toggle()
  check("未保存なら画像にしない", lines()[2] == "<!-- edited -->" and vim.bo.filetype == "svg")
  vim.cmd("silent write")
  check("保存できる", vim.fn.readfile(dir .. "/t.svg")[2] == "<!-- edited -->")
  toggle()
  check("画像に戻る", vim.bo.filetype == "image_nvim" and drawn())
  toggle()
  check("もう一度コードになり、編集が残る", lines()[2] == "<!-- edited -->" and none())
end
vim.defer_fn(function()
  local ok, err = pcall(run)
  if not ok then
    check(tostring(err), false)
  end
  vim.fn.writefile(out, dir .. "/out.tmp")
  vim.fn.rename(dir .. "/out.tmp", dir .. "/out")
  vim.cmd("qa!")
end, 2000)
EOF
  tmux -f /dev/null new-session -d -s s -x 80 -y 40
  tmux set -g allow-passthrough on
  # 端末の寸法が要るので attach しておく
  python3 - <<'PY' &
import fcntl, os, pty, struct, termios
pid, fd = pty.fork()
if pid == 0:
    os.execvp("tmux", ["tmux", "attach", "-t", "s"])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 80, 800, 840))
try:
    while os.read(fd, 65536):
        pass
except OSError:
    pass
PY
  command sleep 1
  tmux send-keys -t s "OUT_DIR=${tmp} nvim -c 'luafile ${tmp}/run.lua'" Enter
  for _ in $(seq 1 150); do
    [[ -s ${tmp}/out ]] && break
    command sleep 0.2
  done
  if [[ ! -s ${tmp}/out ]]; then
    echo "FAIL - nvim did not write the result"
    return 1
  fi
  cat "${tmp}/out"
  if command grep -q '^FAIL' "${tmp}/out"; then
    return 1
  fi
}

main "$@"
