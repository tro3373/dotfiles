#!/usr/bin/env bash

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

write_stub() {
  local path="$1" name="$2"
  mkdir -p "$(dirname "${path}")"
  # shellcheck disable=SC2016 # stub が実行時に展開する
  printf '#!/bin/bash\nprintf "%s"\n((!$#)) || printf " [%%s]" "$@"\nexit "${STUB_RC:-0}"\n' "${name}" >"${path}"
  chmod +x "${path}"
}

test_vendored() {
  check "install は vendor に渡す" "vendor [install] [o/r] [s]" "$(gh skill install o/r s)"
  check "別名の skills と add は install として渡す" "vendor [install] [o/r]" "$(gh skills add o/r)"
  check "--scope user は vendor に渡す" "vendor [install] [--scope] [user] [o/r]" "$(gh skill install --scope user o/r)"
  check "空白を含む引数を 1 つのまま渡す" "vendor [install] [o/r] [a b]" "$(gh skill install o/r 'a b')"
  check "値が空の --dir は vendor に渡す" "vendor [install] [o/r] [--dir=]" "$(gh skill install o/r --dir=)"
  check "install の --dry-run は素通しの理由にならない" "vendor [install] [o/r] [--dry-run]" "$(gh skill install o/r --dry-run)"
  check "install の --all は残す" "vendor [install] [o/r] [--all]" "$(gh skill install o/r --all)"
  check "引数の無い update" "vendor [update]" "$(gh skill update)"
  check "update からは --all を外す" "vendor [update] [s]" "$(gh skill update --all s)"
  check "bin/skill も vendor に渡る" \
    "vendor [install] [--scope] [user] [--agent] [claude-code] [o/r]" "$("${bin_dir}/skill" o/r)"
}

test_passed_through() {
  local args
  for args in \
    "" \
    "pr list --all" \
    "api repos/o/r" \
    "skill" \
    "skill list" \
    "skill search install" \
    "skill install --help" \
    "skill install -h" \
    "skill install o/r --dir d" \
    "skill install o/r --dir=d" \
    "skill install o/r --scope project" \
    "skill install o/r --scope=project" \
    "skill update --all --dir d" \
    "skill update --dry-run"; do
    # shellcheck disable=SC2086 # 引数に分ける
    check "本物に渡す: gh ${args}" "$("${tmp}/real/gh" ${args})" "$(gh ${args})"
  done
}

test_exit_code() {
  check "本物の終了コードを返す" 4 "$(STUB_RC=4 gh pr list >/dev/null || echo "$?")"
  check "vendor の終了コードを返す" 3 "$(STUB_RC=3 gh skill update >/dev/null || echo "$?")"
}

test_real_gh_lookup() {
  mkdir -p "${tmp}/link" "${tmp}/copy"
  ln -s "${bin_dir}/gh" "${tmp}/link/gh"
  cp "${bin_dir}/gh" "${tmp}/copy/gh"
  check "自分への symlink が PATH にあっても本物を呼ぶ" "real [pr]" \
    "$(PATH="${tmp}/link:${PATH}" timeout 10 gh pr)"
  check "別の checkout の gh が PATH にあっても本物を呼ぶ" "real [pr]" \
    "$(PATH="${tmp}/copy:${PATH}" timeout 10 gh pr)"
  check "本物が無ければ終了コード 127" 127 \
    "$(PATH="${bin_dir}" /bin/bash "${bin_dir}/gh" pr 2>/dev/null || echo "$?")"
}

test_without_vendor() {
  check "vendor_skill.py が無ければ本物に渡す" "real [skill] [install] [o/r]" \
    "$(HOME="${tmp}/empty" gh skill install o/r)"
}

main() {
  set -euo pipefail
  local pass=0 fail=0 tmp bin_dir
  bin_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # local 変数なので定義時に展開する
  trap "rm -rf '${tmp}'" EXIT
  # lint-ignore: uppercase bin/gh が読む環境変数
  export HOME="${tmp}/home" PATH="${bin_dir}:${tmp}/real:/usr/bin:/bin"
  write_stub "${tmp}/real/gh" real
  write_stub "${HOME}/.agent-config/bin/vendor_skill.py" vendor
  test_vendored
  test_passed_through
  test_exit_code
  test_real_gh_lookup
  test_without_vendor
  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
