#!/usr/bin/env bash

# apps/vim/.vim/conf.d/102_funcs.vim の OpenUrlOrFilePathOnCursor が
# `path:行` 形式の参照を解決して開き、指定行へカーソルを置く挙動のテスト
# (実 nvim headless)。
#
# nvim は本体 (g:is_* / g:plug) 依存を持つため、最小スタブ harness.vim を先に
# source してから 102_funcs.vim を source する。隔離 git repo と note ファイルを
# 用意し、driver.vim が関数を呼んで「開かれた対象 + カーソル行」を probe に書く。
#
# 検証対象 (要件):
#   * 行番号なし : path                          => 1 行目
#   * 単一行     : path:42 / path:+42 / path#L42 => 42 行目
#   * 範囲       : path:42-99 / path#L42-L99     => 開始行 42 (終了行は無視)
#   * 末尾一致   : そのままで見つからなければ、パスの末尾が一致する追跡ファイル 1 件
#   * 存在しない : 解決できないパスは開かない (ERROR)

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

# g:is_* / g:plug を最小スタブする harness と、関数を駆動する driver を書き出す。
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
let g:before = tabpagenr('$')
let g:msg = execute('call OpenUrlOrFilePathOnCursor()', 'silent!')
" 1 行目: 開かれたファイルの basename (無ければ ERROR) / 2 行目: カーソル行
" 3 行目: 開かれたファイルのフルパス / 4 行目以降: 表示されたメッセージ
if tabpagenr('$') > g:before
  call writefile([fnamemodify(bufname(winbufnr(0)), ':t'), string(line('.')), expand('%:p')] + split(g:msg, "\n"), $po_out)
else
  call writefile(['ERROR', '0', ''] + split(g:msg, "\n"), $po_out)
endif
qa!
VIM

# 隔離 git repo と、200 行の target.go を用意する。$1=repo 名。
new_repo() {
  local repo="${tmproot}/$1"
  mkdir -p "${repo}/pkg"
  git -C "${repo}" init -q
  seq 200 >"${repo}/pkg/target.go"
  printf '%s' "${repo}"
}

# repo 内 note.md に参照行を置いて関数を駆動し、probe に結果を残す。
_drive() {
  local repo="$1" line="$2"
  printf '%s\n' "${line}" >"${repo}/note.md"
  : >"${probe}"
  po_harness="${harness}" po_funcs="${funcs}" \
    po_note="${repo}/note.md" po_out="${probe}" \
    nvim --headless --clean -S "${driver}" >/dev/null 2>&1
}

# "basename:カーソル行" を返す。
run_case() {
  local repo
  repo=$(new_repo "$1")
  _drive "${repo}" "$2"
  printf '%s:%s' "$(sed -n 1p "${probe}" 2>/dev/null)" "$(sed -n 2p "${probe}" 2>/dev/null)"
}

# 追跡ファイルを repo に足す。$1=repo, $2...=repo からの相対パス。
add_tracked() {
  local repo="$1" path
  shift
  for path in "$@"; do
    mkdir -p "$(dirname "${repo}/${path}")"
    seq 200 >"${repo}/${path}"
    git -C "${repo}" add -- "${path}"
  done
}

# 直前の _drive の結果を "repo からの相対パス:カーソル行" で返す。$1=repo。
opened() {
  local path
  path=$(sed -n 3p "${probe}")
  printf '%s:%s' "${path#"$1"/}" "$(sed -n 2p "${probe}")"
}

# 書かれたパスを、追跡ファイルのパスの末尾と比べて開く挙動。
test_suffix() {
  local repo other

  repo=$(new_repo suffix)
  add_tracked "${repo}" api/app/internal/x.go api/app/xinternal/y.go \
    api/app/internal/dup.go batch/internal/dup.go \
    internal/direct.go api/app/internal/direct.go 'web/app/[id]/page.tsx' web/app/i/page.tsx
  mkdir -p "${repo}/sub/internal"
  seq 200 >"${repo}/sub/internal/untracked.go"

  _drive "${repo}" '- internal/x.go:157'
  check '末尾が一致する追跡ファイルを開く' 'api/app/internal/x.go:157' "$(opened "${repo}")"

  _drive "${repo}" '- [x](internal/x.go#L157)'
  check 'Markdownリンクでも末尾一致で開く' 'api/app/internal/x.go:157' "$(opened "${repo}")"

  _drive "${repo}" '- internal/direct.go:3'
  check 'そのままのパスで見つかれば末尾一致より優先' 'internal/direct.go:3' "$(opened "${repo}")"

  _drive "${repo}" '- app/[id]/page.tsx:5'
  check '名前の [ ] を glob として扱わない' 'ERROR:0' \
    "$(sed -n 1p "${probe}"):$(sed -n 2p "${probe}")"

  _drive "${repo}" '- [page](app/[id]/page.tsx:5)'
  check 'リンク先の [ ] は文字として一致させる' 'web/app/[id]/page.tsx:5' "$(opened "${repo}")"

  _drive "${repo}" '- x.go:157'
  check '/ を含まない名前は末尾一致で開かない' 'ERROR' "$(sed -n 1p "${probe}")"

  _drive "${repo}" '- internal/y.go'
  check 'ディレクトリ名の途中からは一致しない' 'ERROR' "$(sed -n 1p "${probe}")"

  _drive "${repo}" '- internal/untracked.go'
  check '追跡していないファイルは開かない' 'ERROR' "$(sed -n 1p "${probe}")"

  _drive "${repo}" '- internal/dup.go:9'
  check '複数に一致したら開かない' 'ERROR' "$(sed -n 1p "${probe}")"
  check '複数に一致したら候補を表示する' '2' \
    "$(sed -n '4,$p' "${probe}" | command grep -cE '(api/app|batch)/internal/dup\.go$')"

  other="${tmproot}/outside"
  mkdir -p "${other}"
  (cd "${repo}/api" && _drive "${other}" '- internal/x.go:157')
  check 'メモが repo の外なら cwd の repo から探す' 'api/app/internal/x.go:157' "$(opened "${repo}")"
}

main() {
  set -euo pipefail

  check '行番号なしは 1 行目' \
    'target.go:1' "$(run_case plain '- pkg/target.go')"

  check ':128 で 128 行目' \
    'target.go:128' "$(run_case colon '- pkg/target.go:128')"

  check ':+128 で 128 行目' \
    'target.go:128' "$(run_case colon_plus '- pkg/target.go:+128')"

  check '#L128 で 128 行目' \
    'target.go:128' "$(run_case hash_l '- pkg/target.go#L128')"

  check ':128-150 で開始行 128' \
    'target.go:128' "$(run_case range_colon '- pkg/target.go:128-150')"

  check '#L128-L150 で開始行 128' \
    'target.go:128' "$(run_case range_hash '- pkg/target.go#L128-L150')"

  check 'Markdownリンク内の :128-150 でも開始行 128' \
    'target.go:128' "$(run_case range_md '- [requests](pkg/target.go:128-150) を参照')"

  # shellcheck disable=SC2016 # バッククォートは文字として渡す
  check 'バッククォートの直前に空白なしで文字があっても開く' \
    'target.go:157' "$(run_case code_prefix '- 【7】`pkg/target.go:157`')"

  # shellcheck disable=SC2016 # バッククォートは文字として渡す
  check 'バッククォートの直後に空白なしで文字があっても開く' \
    'target.go:157' "$(run_case code_suffix '- `pkg/target.go:157`を参照')"

  # shellcheck disable=SC2016 # バッククォートは文字として渡す
  check '行番号がバッククォートの外にあっても 128 行目' \
    'target.go:128' "$(run_case code_lnum '- `pkg/target.go`:128')"

  check '解決できないパスは開かない' \
    'ERROR:0' "$(run_case missing '- pkg/nope.go:128-150')"

  test_suffix

  echo
  echo "pass=${pass} fail=${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
