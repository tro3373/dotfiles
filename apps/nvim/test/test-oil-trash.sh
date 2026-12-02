#!/usr/bin/env bash

# apps/vim/.vim/conf.d/212_oil.lua の T (oil の一覧から trash へ移す) のテスト
# (実 nvim headless + 実 oil.nvim)。
#
# trash コマンドは PATH の先頭に置いた fake に差し替える。fake は cwd と引数を
# 記録し、渡されたパスを消す。
#
# 検証対象 (要件):
#   * normal の T : カーソル行の 1 件だけを渡す
#   * visual の T : 選択した行すべてを 1 回の呼び出しで渡す (下から上へ選んでも同じ)
#   * cwd         : nvim の cwd でなく、開いているディレクトリで trash を起動する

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

# $1=打つキー列。a.txt〜d.txt を持つディレクトリを oil で開き、a.txt の行から打つ。
# fake trash の記録 (cwd と引数) を標準出力に出す。
drive() {
  local keys="$1"
  local dir="${tmproot}/work/list"
  rm -rf "${tmproot}/work" "${tmproot}/log"
  mkdir -p "${dir}" "${tmproot}/work/elsewhere"
  touch "${dir}"/{a,b,c,d}.txt
  (
    cd "${tmproot}/work/elsewhere" &&
      PATH="${tmproot}/bin:${PATH}" OT_OIL="${oil_dir}" OT_CONF="${conf}" OT_DIR="${dir}" \
        OT_LOG="${tmproot}/log" OT_KEYS="${keys}" \
        nvim --headless -u NONE -i NONE -n -l "${driver}" >/dev/null 2>"${tmproot}/err"
  ) || cat "${tmproot}/err"
  sed "s,${dir},DIR,g" "${tmproot}/log" 2>/dev/null
}

main() {
  set -euo pipefail
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  conf=$(cd "${script_dir}/../../vim/.vim/conf.d" && pwd)/212_oil.lua
  oil_dir="${XDG_DATA_HOME:-${HOME}/.local/share}/nvim/lazy/oil.nvim"

  if [[ ! -d ${oil_dir} ]]; then
    echo "skip - oil.nvim が無い: ${oil_dir}"
    exit 0
  fi

  tmproot=$(mktemp -d)
  trap 'rm -rf "${tmproot}"' EXIT

  pass=0
  fail=0

  mkdir -p "${tmproot}/bin"
  cat >"${tmproot}/bin/trash" <<'SH'
#!/usr/bin/env bash
{
  printf 'cwd=%s\n' "${PWD}"
  printf 'arg=%s\n' "$@"
} >>"${OT_LOG}"
rm -rf -- "$@"
SH
  chmod +x "${tmproot}/bin/trash"

  driver="${tmproot}/driver.lua"
  cat >"${driver}" <<'LUA'
vim.opt.rtp:prepend(vim.env.OT_OIL)
package.preload["oil-git"] = function()
  return { setup = function() end }
end
dofile(vim.env.OT_CONF)

local function wait(cond)
  if not vim.wait(5000, cond, 20) then
    io.stderr:write("timeout\n")
    vim.cmd("cquit")
  end
end

require("oil").open(vim.env.OT_DIR)
wait(function()
  return vim.fn.search("^.*\\<a\\.txt$", "nw") > 0
end)
-- カーソルを a.txt の行に置いてから、テストごとのキー列を打つ
vim.fn.search("a\\.txt$", "w")
vim.api.nvim_feedkeys(vim.keycode(vim.env.OT_KEYS), "mx", false)
wait(function()
  return vim.uv.fs_stat(vim.env.OT_LOG) ~= nil
end)
vim.cmd("qa!")
LUA

  check 'normal の T はカーソル行の 1 件を渡す' \
    $'cwd=DIR\narg=DIR/a.txt' "$(drive 'T')"
  check 'visual の T は選択した 3 行を 1 回で渡す' \
    $'cwd=DIR\narg=DIR/a.txt\narg=DIR/b.txt\narg=DIR/c.txt' "$(drive 'VjjT')"
  check '下から上へ選んでも、上から順に渡す' \
    $'cwd=DIR\narg=DIR/a.txt\narg=DIR/b.txt\narg=DIR/c.txt' "$(drive 'jjVkkT')"
  check '文字単位の visual (v) でも選択した行を渡す' \
    $'cwd=DIR\narg=DIR/a.txt\narg=DIR/b.txt' "$(drive 'vjT')"

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
