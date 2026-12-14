#!/usr/bin/env bash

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

harness="${tmproot}/harness.vim"
cat >"${harness}" <<'VIM'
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
VIM

driver="${tmproot}/driver.vim"
cat >"${driver}" <<'VIM'
execute 'source ' . $po_harness
execute 'source ' . $po_funcs
execute 'edit ' . fnameescape($po_note)
silent! call OpenUrlOrFilePathOnCursor()
let s:out = []
for s:t in range(2, tabpagenr('$'))
  execute 'tabnext ' . s:t
  call add(s:out, fnamemodify(bufname(winbufnr(0)), ':t') . ':' . line('.'))
endfor
call writefile(s:out, $po_out)
qa!
VIM

new_repo() {
  local repo="${tmproot}/$1"
  mkdir -p "${repo}/vault/名前" "${repo}/vault/a" "${repo}/cwd" "${repo}/vault/sub/deep"
  printf 'x\n' >"${repo}/vault/sub/x.md"
  printf 'x\n\n# near\n' >"${repo}/vault/sub/deep/a.md"
  printf 'x\n' >"${tmproot}/outer.md"
  git -C "${repo}" init -q
  printf '# 先頭\n\ntext\n## 見出し A\nbody\n### a*b.c\n' >"${repo}/vault/名前.md"
  printf 'x\n' >"${repo}/vault/my note.md"
  printf 'x\n' >"${repo}/vault/a.md"
  printf 'x\n' >"${repo}/vault/b.md"
  printf 'x\n' >"${repo}/vault/b"
  printf 'x\n' >"${repo}/vault/img.png"
  printf 'x\n' >"${repo}/cwd/c.md"
  printf '%s' "${repo}"
}

run_case() {
  local repo note
  repo=$(new_repo "$1")
  note="${repo}/${3:-vault/note.md}"
  printf '%s\n' "$2" >"${note}"
  : >"${probe}"
  (cd "${repo}/cwd" && po_harness="${harness}" po_funcs="${funcs}" \
    po_note="${note}" po_out="${probe}" \
    nvim --headless --clean -S "${driver}" </dev/null >/dev/null 2>&1)
  tr '\n' ' ' <"${probe}" | sed 's/ $//'
}

main() {
  set -euo pipefail

  check '[[名前]] で 名前.md を開く' \
    '名前.md:1' "$(run_case plain '- [[名前]]')"

  check '空白を含む名前' \
    'my note.md:1' "$(run_case space '[[my note]]')"

  check '[[名前|別名]] は別名を捨てる' \
    '名前.md:1' "$(run_case alias '[[名前|表示名]]')"

  check '[[名前#見出し]] は見出し行へ' \
    '名前.md:4' "$(run_case heading '[[名前#見出し A]]')"

  check '[[名前#見出し|別名]]' \
    '名前.md:4' "$(run_case heading_alias '[[名前#見出し A|別名]]')"

  check '見出しは正規表現でなく文字列として照合する' \
    '名前.md:6' "$(run_case heading_literal '[[名前#a*b.c]]')"

  check '見出しが無ければ 1 行目' \
    '名前.md:1' "$(run_case heading_missing '[[名前#無い]]')"

  check '[[名前.md]] は .md を重ねない' \
    '名前.md:1' "$(run_case with_ext '[[名前.md]]')"

  check '存在しない対象は開かない' \
    '' "$(run_case missing '[[nope]]')"

  check '.md 以外の拡張子はそのまま開く' \
    'img.png:1' "$(run_case other_ext '[[img.png]]')"

  check 'nvim の cwd は探さない' \
    '' "$(run_case cwd '[[c]]')"

  check '[[dir/名前]] は親ディレクトリを遡って探す' \
    'x.md:1' "$(run_case ancestor '[[sub/x]]' vault/sub/deep/note.md)"

  check '遡った先でも git root 直下まで探す' \
    'c.md:1' "$(run_case ancestor_root '[[cwd/c]]' vault/sub/deep/note.md)"

  check '同名なら近いディレクトリを優先する' \
    'a.md:3' "$(run_case nearest '[[a#near]]' vault/sub/deep/note.md)"

  check 'git root の外は探さない' \
    '' "$(run_case outside '[[outer]]' vault/sub/deep/note.md)"

  run_case backtick "[[~/\`touch ${tmproot}/backtick/pwned\`]]" >/dev/null
  check '名前のバッククォートを command として実行しない' \
    'absent' "$([[ -e ${tmproot}/backtick/pwned ]] && echo present || echo absent)"

  check '1 行に複数あれば全て開き、同名のファイル・ディレクトリは開かない' \
    'a.md:1 b.md:1' "$(run_case multi '[[a]] and [[b]]')"

  echo
  echo "pass=${pass} fail=${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
