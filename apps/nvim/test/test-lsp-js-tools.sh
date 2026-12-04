#!/usr/bin/env bash

# apps/nvim/nvim/lua/plugins/lsp.lua の JS/TS 用 LSP (oxlint・oxfmt・biome) のテスト (実 nvim headless)。
#
# この worktree の init.lua と lua/ を一時の XDG_CONFIG_HOME に張り、plugin は普段の
# stdpath("data") のものを使う。repo は一時ディレクトリに作り、npm で oxlint・oxfmt・Biome を入れる。
#
# 検証対象:
#   * oxlint と oxfmt の入った repo: oxlint・oxfmt がつながり、biome はつながらない
#     oxlint の診断が出る。保存すると oxfmt で整形される
#   * Biome の入った repo: biome がつながり、oxlint・oxfmt はつながらない。Biome の診断が出る
#   * どちらも無い repo: 3 つともつながらない

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
nvim_dir=$(cd "${script_dir}/../nvim" && pwd)

tmproot=$(mktemp -d)
trap 'rm -rf "${tmproot}"' EXIT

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

setup_config() {
  mkdir -p "${tmproot}/config/nvim"
  ln -s "${nvim_dir}/init.lua" "${tmproot}/config/nvim/init.lua"
  ln -s "${nvim_dir}/lua" "${tmproot}/config/nvim/lua"
  local lock="${XDG_CONFIG_HOME:-${HOME}/.config}/nvim/lazy-lock.json"
  if [[ -f ${lock} ]]; then
    cp "${lock}" "${tmproot}/config/nvim/lazy-lock.json"
  fi
}

# $1=repo のディレクトリ, 残り=npm で入れる package。
make_repo() {
  local dir="$1"
  shift
  mkdir -p "${dir}"
  git -C "${dir}" init -q
  printf '{"name":"probe","private":true}\n' >"${dir}/package.json"
  if [[ $# -gt 0 ]]; then
    npm --prefix "${dir}" install --save-dev --no-audit --no-fund "$@" >/dev/null
  fi
  printf 'const a = 1\nvar  b=2;;\ndebugger;\nexport {a,b}\n' >"${dir}/a.ts"
}

# a.ts を開き、つながった LSP・その LSP ごとの診断の件数・保存後の 1 行目を書き出す。
driver="${tmproot}/driver.lua"
cat >"${driver}" <<'LUA'
local out = {}
local names = { "oxlint", "oxfmt", "biome" }
vim.cmd.edit(vim.fn.fnameescape(vim.env.probe_file))
local buf = vim.api.nvim_get_current_buf()

local function attached(name)
  return #vim.lsp.get_clients({ bufnr = buf, name = name }) > 0
end
local function diag_count(name)
  local n = 0
  for _, c in ipairs(vim.lsp.get_clients({ bufnr = buf, name = name })) do
    n = n + #vim.diagnostic.get(buf, { namespace = vim.lsp.diagnostic.get_namespace(c.id) })
    n = n + #vim.diagnostic.get(buf, { namespace = vim.lsp.diagnostic.get_namespace(c.id, true) })
  end
  return n
end

-- 起動を待つ。つながらない repo を「off」と見るため、先に一定の時間を置く
vim.wait(3000)
vim.wait(10000, function()
  for _, name in ipairs(names) do
    if attached(name) and name ~= "oxfmt" and diag_count(name) == 0 then
      return false
    end
  end
  return true
end, 100)

for _, name in ipairs(names) do
  table.insert(out, name .. "=" .. (attached(name) and "on" or "off"))
  table.insert(out, name .. "_diag=" .. (diag_count(name) > 0 and "yes" or "no"))
end
vim.cmd("silent! write")
table.insert(out, "line1=" .. vim.fn.readfile(vim.env.probe_file)[1])
vim.fn.writefile(out, vim.env.probe_out)
vim.cmd("qa!")
LUA

# $1=repo のディレクトリ, $2=key。driver の出力から key の値を返す。
probe() {
  local out
  out="${tmproot}/out-${1##*/}.txt"
  if [[ ! -f ${out} ]]; then
    XDG_CONFIG_HOME="${tmproot}/config" probe_file="$1/a.ts" probe_out="${out}" \
      timeout 60 nvim --headless -c "luafile ${driver}" >/dev/null 2>&1 || true
  fi
  sed -n "s/^$2=//p" "${out}" 2>/dev/null
}

main() {
  set -euo pipefail
  setup_config
  make_repo "${tmproot}/ox" oxlint oxfmt
  make_repo "${tmproot}/biome" @biomejs/biome
  printf '{}\n' >"${tmproot}/biome/biome.json"
  make_repo "${tmproot}/none"

  local ox="${tmproot}/ox" bi="${tmproot}/biome" none="${tmproot}/none"

  check 'ox: oxlint がつながる' 'on' "$(probe "${ox}" oxlint)"
  check 'ox: oxfmt がつながる' 'on' "$(probe "${ox}" oxfmt)"
  check 'ox: biome はつながらない' 'off' "$(probe "${ox}" biome)"
  check 'ox: oxlint の診断が出る' 'yes' "$(probe "${ox}" oxlint_diag)"
  check 'ox: 保存で oxfmt が整形する' 'const a = 1;' "$(probe "${ox}" line1)"

  check 'biome: biome がつながる' 'on' "$(probe "${bi}" biome)"
  check 'biome: oxlint はつながらない' 'off' "$(probe "${bi}" oxlint)"
  check 'biome: oxfmt はつながらない' 'off' "$(probe "${bi}" oxfmt)"
  check 'biome: biome の診断が出る' 'yes' "$(probe "${bi}" biome_diag)"

  check 'none: oxlint はつながらない' 'off' "$(probe "${none}" oxlint)"
  check 'none: oxfmt はつながらない' 'off' "$(probe "${none}" oxfmt)"
  check 'none: biome はつながらない' 'off' "$(probe "${none}" biome)"
  check 'none: 保存で整形しない' 'const a = 1' "$(probe "${none}" line1)"

  echo
  echo "pass=${pass} fail=${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
