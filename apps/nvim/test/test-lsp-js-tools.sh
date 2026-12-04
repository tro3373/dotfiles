#!/usr/bin/env bash

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
nvim_dir=$(cd "${script_dir}/../nvim" && pwd)

tmproot=$(mktemp -d)
trap 'rm -rf "${tmproot}"' EXIT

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

setup_config() {
  mkdir -p "${tmproot}/config/nvim"
  ln -s "${nvim_dir}/init.lua" "${tmproot}/config/nvim/init.lua"
  ln -s "${nvim_dir}/lua" "${tmproot}/config/nvim/lua"
  local lock="${XDG_CONFIG_HOME:-${HOME}/.config}/nvim/lazy-lock.json"
  if [[ -f ${lock} ]]; then
    cp "${lock}" "${tmproot}/config/nvim/lazy-lock.json"
  fi
}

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

driver="${tmproot}/driver.lua"
cat >"${driver}" <<'LUA'
local out = {}
local names = { "oxlint", "oxfmt", "biome" }
local linters = { "oxlint", "biome" }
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

local unattached_grace_ms = 3000
vim.wait(unattached_grace_ms)
vim.wait(10000, function()
  for _, name in ipairs(linters) do
    if attached(name) and diag_count(name) == 0 then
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

probe() {
  local rel=${1#"${tmproot}"/}
  local out="${tmproot}/out-${rel//\//-}.txt"
  if [[ ! -f ${out} ]]; then
    PATH="${tmproot}/ox/node_modules/.bin:${tmproot}/biome/node_modules/.bin:${PATH}" \
      XDG_CONFIG_HOME="${tmproot}/config" probe_file="$1" probe_out="${out}" \
      timeout 60 nvim --headless -c "luafile ${driver}" >/dev/null 2>&1 || true
  fi
  sed -n "s/^$2=//p" "${out}" 2>/dev/null
}

main() {
  set -euo pipefail
  setup_config
  make_repo "${tmproot}/ox" oxlint oxfmt
  printf '{"singleQuote":true}\n' >"${tmproot}/ox/.oxfmtrc.json"
  printf 'a: "x"\n' >"${tmproot}/ox/a.yml"
  make_repo "${tmproot}/biome" @biomejs/biome
  printf '{}\n' >"${tmproot}/biome/biome.json"
  make_repo "${tmproot}/none"

  local ox="${tmproot}/ox" bi="${tmproot}/biome" none="${tmproot}/none"

  check 'ox: oxlint がつながる' 'on' "$(probe "${ox}/a.ts" oxlint)"
  check 'ox: oxfmt がつながる' 'on' "$(probe "${ox}/a.ts" oxfmt)"
  check 'ox: biome はつながらない' 'off' "$(probe "${ox}/a.ts" biome)"
  check 'ox: oxlint の診断が出る' 'yes' "$(probe "${ox}/a.ts" oxlint_diag)"
  check 'ox: 保存で oxfmt が整形する' 'const a = 1;' "$(probe "${ox}/a.ts" line1)"
  check 'ox: yml の保存は yamlls だけが整形する' 'a: "x"' "$(probe "${ox}/a.yml" line1)"

  check 'biome: biome がつながる' 'on' "$(probe "${bi}/a.ts" biome)"
  check 'biome: oxlint はつながらない' 'off' "$(probe "${bi}/a.ts" oxlint)"
  check 'biome: oxfmt はつながらない' 'off' "$(probe "${bi}/a.ts" oxfmt)"
  check 'biome: biome の診断が出る' 'yes' "$(probe "${bi}/a.ts" biome_diag)"

  check 'none: oxlint はつながらない' 'off' "$(probe "${none}/a.ts" oxlint)"
  check 'none: oxfmt はつながらない' 'off' "$(probe "${none}/a.ts" oxfmt)"
  check 'none: biome はつながらない' 'off' "$(probe "${none}/a.ts" biome)"
  check 'none: 保存で整形しない' 'const a = 1' "$(probe "${none}/a.ts" line1)"

  echo
  echo "pass=${pass} fail=${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
