#!/usr/bin/env bash

# apps/vim/.vim/conf.d/102_funcs.vim の OpenUrlOrFilePathOnCursor が
# Obsidian の wikilink `[[名前]]` を `名前.md` として解決して開く挙動のテスト
# (実 nvim headless)。test-path-open.sh と同じ stub harness 方式。
#
# 検証対象:
#   * [[名前]] / 空白を含む名前 / [[名前|別名]] / [[名前.md]]
#   * [[名前#見出し]] は見出し行へ移動
#   * 存在しない対象は開かない
#   * 1 行に複数あれば全て開く
#   * 名前だけのファイル・ディレクトリがあっても二重に開かない

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
funcs=$(cd "${script_dir}/../../vim/.vim/conf.d" && pwd)/102_funcs.vim

tmproot=$(mktemp -d)
trap 'rm -rf "${tmproot}"' EXIT
probe="${tmproot}/probe.txt"

pass=0
fail=0

# desc / expected / actual を比較し、pass・fail カウンタを更新する。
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

# 開かれたタブごとに "basename:カーソル行" を 1 行ずつ probe に書く (開かれなければ空)。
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

# 隔離 git repo を用意する。ノートは vault/ 配下。$1=repo 名。
new_repo() {
  local repo="${tmproot}/$1"
  mkdir -p "${repo}/vault"
  git -C "${repo}" init -q
  printf '# 先頭\n\ntext\n## 見出し A\nbody\n### a.b (c)\n' >"${repo}/vault/名前.md"
  printf 'x\n' >"${repo}/vault/my note.md"
  printf 'x\n' >"${repo}/vault/a.md"
  printf 'x\n' >"${repo}/vault/b.md"
  printf '%s' "${repo}"
}

# vault/note.md に行を置いて関数を駆動し、開かれたタブを " " 区切りで返す。
run_case() {
  local repo
  repo=$(new_repo "$1")
  printf '%s\n' "$2" >"${repo}/vault/note.md"
  : >"${probe}"
  po_harness="${harness}" po_funcs="${funcs}" \
    po_note="${repo}/vault/note.md" po_out="${probe}" \
    nvim --headless --clean -S "${driver}" >/dev/null 2>&1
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
    '名前.md:6' "$(run_case heading_literal '[[名前#a.b (c)]]')"

  check '見出しが無ければ 1 行目' \
    '名前.md:1' "$(run_case heading_missing '[[名前#無い]]')"

  check '[[名前.md]] は .md を重ねない' \
    '名前.md:1' "$(run_case with_ext '[[名前.md]]')"

  check '存在しない対象は開かない' \
    '' "$(run_case missing '[[nope]]')"

  check '1 行に複数あれば全て開く' \
    'a.md:1 b.md:1' "$(run_case multi '[[a]] and [[b]]')"

  local repo
  repo=$(new_repo dup)
  mkdir -p "${repo}/vault/名前" "${repo}/vault/a"
  printf 'x\n' >"${repo}/vault/b"
  printf '%s\n' '[[名前]] [[a]] [[b]]' >"${repo}/vault/note.md"
  : >"${probe}"
  po_harness="${harness}" po_funcs="${funcs}" \
    po_note="${repo}/vault/note.md" po_out="${probe}" \
    nvim --headless --clean -S "${driver}" >/dev/null 2>&1
  check '同名のファイル・ディレクトリがあっても二重に開かない' \
    '名前.md:1 a.md:1 b.md:1' "$(tr '\n' ' ' <"${probe}" | sed 's/ $//')"

  echo
  echo "pass=${pass} fail=${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
