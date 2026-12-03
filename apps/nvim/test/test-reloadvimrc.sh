#!/usr/bin/env bash

# apps/vim/.vim/conf.d/102_funcs.vim の :Reloadvimrc のテスト (実 nvim headless)。
# vim.loader を有効にした nvim で、起動後に足した lua module を require する vimrc を
# 読み直せることを確かめる。
#
# 102_funcs.vim は本体 (g:is_* / g:plug) に依存するため、最小スタブを先に定義する。

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
funcs=$(cd "${script_dir}/../../vim/.vim/conf.d" && pwd)/102_funcs.vim

tmproot=$(mktemp -d)
trap 'rm -rf "${tmproot}"' EXIT
probe="${tmproot}/probe.txt"

pass=0
fail=0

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

# 起動時は lua/first.lua だけがある。driver が lua/added.lua を足し、
# vimrc を「added を require する」内容に書き換えてから :Reloadvimrc を打つ。
driver="${tmproot}/driver.vim"
cat >"${driver}" <<'VIM'
let g:is_wsl = 0
let g:is_orb = 0
let g:is_windows = 0
let g:is_mac = 0
let g:is_linux = 1
let g:winclip = ''
let g:plug = {}
function! g:plug.is_installed(name) abort
  return 0
endfunction
lua vim.loader.enable()
execute 'set runtimepath^=' . fnameescape($rv_rtp)
lua require("first")
execute 'source ' . $rv_funcs
call writefile(['vim.g.rv_added = "loaded"'], $rv_rtp . '/lua/added.lua')
call writefile(['lua require("added")'], $rv_vimrc)
let $MYVIMRC = $rv_vimrc
let g:rv_added = 'not loaded'
try
  Reloadvimrc
catch
  let g:rv_added = 'ERROR'
endtry
call writefile([g:rv_added], $rv_out)
qa!
VIM

main() {
  set -euo pipefail

  mkdir -p "${tmproot}/rtp/lua"
  echo 'return 1' >"${tmproot}/rtp/lua/first.lua"
  : >"${probe}"
  rv_rtp="${tmproot}/rtp" rv_funcs="${funcs}" rv_vimrc="${tmproot}/vimrc.vim" rv_out="${probe}" \
    XDG_CACHE_HOME="${tmproot}/cache" \
    nvim --headless --clean -S "${driver}" >/dev/null 2>&1

  check '起動後に足した lua module を require する vimrc を読み直せる' \
    'loaded' "$(cat "${probe}")"

  echo
  echo "pass=${pass} fail=${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
