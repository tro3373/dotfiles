#!/usr/bin/env bash

# apps/vim/.vim/conf.d/951_copilot-chat.lua の copilot_chat_open のテスト (実 nvim headless)。
# CopilotChat は stub に置き換え、開くだけか質問を送るかと、対象になる文字列を確かめる。

# $1=説明、$2=期待する "呼ばれた関数|選択した文字列"、$3=選択するキー、$4=copilot_chat_open の引数
check() {
  local desc="$1" expected="$2" keys="$3" visual="$4" actual
  actual=$(KEYS="${keys}" nvim --clean --headless \
    "+luafile ${stub}" \
    "+luafile ${target}" \
    "+lua vim.cmd('normal! ' .. vim.keycode(vim.env.KEYS))" \
    "+lua copilot_chat_open(${visual})" \
    "+lua io.stdout:write(_G.called .. '|' .. copilot_chat_selected(0))" \
    "+qa!" 2>&1)
  if [[ ${expected} != "${actual}" ]]; then
    fail=$((fail + 1))
    printf 'FAIL - %s\n  expected: %q\n  actual:   %q\n' "${desc}" "${expected}" "${actual}"
    return
  fi
  pass=$((pass + 1))
  printf 'ok   - %s\n' "${desc}"
}

main() {
  set -euo pipefail
  local script_dir
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  target=$(cd "${script_dir}/../../vim/.vim/conf.d" && pwd)/951_copilot-chat.lua
  stub=$(mktemp --suffix=.lua)
  trap 'rm -f "${stub}"' EXIT
  pass=0
  fail=0

  cat >"${stub}" <<'LUA'
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "hello world", "あいう えお", "   " })
package.loaded["CopilotChat"] = {
  config = {
    window = { layout = "float", relative = "cursor", height = 0.5 },
    prompts = { AutoJp = { prompt = "auto", system_prompt = "sys" } },
  },
  open = function(config)
    _G.called = "open" .. (config.window.row and "" or " (row なし)")
  end,
  ask = function(prompt, config)
    _G.called = ("ask %s %s"):format(prompt, config.system_prompt) .. (config.window.row and "" or " (row なし)")
  end,
}
LUA

  check "選択が無ければ開くだけ" "open|" "gg" false
  check "行の一部の選択は、選んだ文字だけで質問を送る" "ask auto sys|world" "ggwve<Esc>" true
  check "マルチバイト文字の途中で切れない" "ask auto sys|あいう" "2ggvll<Esc>" true
  check "行選択は行全体で質問を送る" $'ask auto sys|hello world\nあいう えお' "ggVj<Esc>" true
  check "空白だけの選択は開くだけ" "open|   " "3ggV<Esc>" true
  check "選択した後でも、選択なしで開けば質問を送らない" "open|world" "ggwve<Esc>" false

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  if [[ ${fail} -ne 0 ]]; then
    return 1
  fi
}

main "$@"
