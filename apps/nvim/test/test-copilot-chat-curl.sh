#!/usr/bin/env bash

# apps/vim/.vim/conf.d/951_copilot-chat.lua が、curl の応答 header の書き出し先を
# $XDG_RUNTIME_DIR から外すことのテスト (実 nvim headless)。通信はしない。

main() {
  set -euo pipefail
  local script_dir target plenary actual
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  target=$(cd "${script_dir}/../../vim/.vim/conf.d" && pwd)/951_copilot-chat.lua
  plenary="${XDG_DATA_HOME:-${HOME}/.local/share}/nvim/lazy/plenary.nvim"
  if [[ ! -d ${plenary} ]]; then
    echo "skip - plenary.nvim がない"
    return 0
  fi
  stub=$(mktemp --suffix=.lua)
  trap 'rm -f "${stub}"' EXIT

  cat >"${stub}" <<'LUA'
package.loaded["CopilotChat.config.providers"] = { copilot = {} }
package.loaded["CopilotChat.config.functions"] = { selection = {} }
package.loaded["CopilotChat"] = { setup = function() end }
LUA

  actual=$(XDG_RUNTIME_DIR=/nonexistent PLENARY="${plenary}" nvim --clean --headless \
    "+lua vim.opt.rtp:append(vim.env.PLENARY)" \
    "+luafile ${stub}" \
    "+luafile ${target}" \
    "+lua copilot_chat_setup()" \
    "+lua for _, m in ipairs({ 'get', 'post' }) do local a = require('plenary.curl')[m]('http://localhost', { dry_run = true }); for i, v in ipairs(a) do if v == '-D' then os.remove(a[i + 1]); io.stdout:write(m .. (vim.startswith(a[i + 1], '/nonexistent') and ':ng ' or ':ok ')) end end end" \
    "+qa!" 2>&1)
  if [[ ${actual} != "get:ok post:ok " ]]; then
    printf 'FAIL - header を XDG_RUNTIME_DIR に書かない\n  actual: %q\n' "${actual}"
    return 1
  fi
  echo "ok   - header を XDG_RUNTIME_DIR に書かない"
}

main "$@"
