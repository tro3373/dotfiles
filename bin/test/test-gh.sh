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
  check "別名の skills と add は install として渡す" "vendor [install] [o/r] [s]" "$(gh skills add o/r s)"
  check "--scope user は vendor に渡す" "vendor [install] [--scope] [user] [o/r] [s]" "$(gh skill install --scope user o/r s)"
  check "空白を含む引数を 1 つのまま渡す" "vendor [install] [o/r] [a b]" "$(gh skill install o/r 'a b')"
  check "値が空の --dir= は vendor に渡す" "vendor [install] [o/r] [s] [--dir=]" "$(gh skill install o/r s --dir=)"
  check "値が空の --dir は vendor に渡す" "vendor [install] [o/r] [s] [--dir] []" "$(gh skill install o/r s --dir '')"
  check "install の --dry-run は素通しの理由にならない" "vendor [install] [o/r] [s] [--dry-run]" "$(gh skill install o/r s --dry-run)"
  check "install の --all は残す" "vendor [install] [o/r] [--all]" "$(gh skill install o/r --all)"
  check "引数の無い update" "vendor [update]" "$(gh skill update 2>/dev/null)"
  check "update からは --all を外す" "vendor [update] [s]" "$(gh skill update --all s 2>/dev/null)"
  check "update からは --all=true を外す" "vendor [update] [a b]" "$(gh skill update --all=true 'a b' 2>/dev/null)"
  check "bin/skill も vendor に渡る" \
    "vendor [install] [--scope] [user] [--agent] [claude-code] [o/r] [s]" "$("${bin_dir}/skill" o/r s)"
}

test_last_option_wins() {
  check "--scope は最後の値で決める" "vendor [install] [o/r] [s] [--scope] [project] [--scope] [user]" \
    "$(gh skill install o/r s --scope project --scope user)"
  check "--dir は最後の値で決める" "vendor [install] [o/r] [s] [--dir] [d] [--dir=]" \
    "$(gh skill install o/r s --dir d --dir=)"
  check "--dry-run は最後の値で決める" 2 "$(gh skill update --dry-run --dry-run=false 2>/dev/null || echo "$?")"
}

test_options_before_subcommand() {
  check "skill の後ろの option" "vendor [install] [--scope=user] [o/r] [s]" "$(gh skill --scope=user install o/r s)"
  check "gh の後ろの option" "vendor [install] [--scope] [user] [o/r] [s]" "$(gh --scope user skill install o/r s)"
}

rejected() {
  local rc=0
  gh "$@" >"${tmp}/out" 2>&1 || rc=$?
  printf '%s:%s' "${rc}" "$(grep -c '^==> Error: ' "${tmp}/out")"
}

test_rejected() {
  check "skill 名の無い install" 2:1 "$(rejected skill install o/r)"
  check "引数の無い install" 2:1 "$(rejected skill install)"
  check "claude-code 以外の --agent" 2:1 "$(rejected skill install o/r s --agent codex)"
  check "update の --force" 2:1 "$(rejected skill update --force)"
  check "update の --unpin" 2:1 "$(rejected skill update s --unpin)"
}

test_passed_through() {
  local args
  for args in \
    "" \
    "pr list --all" \
    "pr create --body skill install" \
    "api repos/o/r" \
    "skill" \
    "skill list" \
    "skill search install" \
    "skill install --help" \
    "skill install --help=true" \
    "skill install -h" \
    "skill install o/r --dir d" \
    "skill install o/r --dir=d" \
    "skill install o/r --scope project" \
    "skill install o/r --scope=project" \
    "skill update --all --dir d" \
    "skill update --dry-run" \
    "skill update --dry-run=true"; do
    # shellcheck disable=SC2086 # 引数に分ける
    check "本物に渡す: gh ${args}" "$("${tmp}/real/gh" ${args})" "$(gh ${args})"
  done
}

test_exit_code() {
  check "本物の終了コードを返す" 4 "$(STUB_RC=4 gh pr list >/dev/null || echo "$?")"
  check "vendor の終了コードを返す" 3 "$(STUB_RC=3 gh skill update >/dev/null 2>&1 || echo "$?")"
}

test_real_gh_lookup() {
  mkdir -p "${tmp}/link" "${tmp}/copy" "${tmp}/tools"
  ln -s "$(command -v head)" "$(command -v grep)" "${tmp}/tools/"
  ln -s "${bin_dir}/gh" "${tmp}/link/gh"
  cp "${bin_dir}/gh" "${tmp}/copy/gh"
  check "自分への symlink が PATH にあっても本物を呼ぶ" "real [pr]" \
    "$(PATH="${tmp}/link:${PATH}" timeout 10 gh pr)"
  check "別の checkout の gh が PATH にあっても本物を呼ぶ" "real [pr]" \
    "$(PATH="${tmp}/copy:${PATH}" timeout 10 gh pr)"
  check "本物の後ろに自分がもう 1 度あっても本物を呼ぶ" "real [pr]" \
    "$(PATH="${PATH}:${bin_dir}" timeout 10 gh pr)"
  check "本物が無ければ終了コード 127" 127 \
    "$(PATH="${bin_dir}:${tmp}/tools" /bin/bash "${bin_dir}/gh" pr 2>/dev/null || echo "$?")"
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
  test_last_option_wins
  test_options_before_subcommand
  test_rejected
  test_passed_through
  test_exit_code
  test_real_gh_lookup
  test_without_vendor
  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
