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

put_bad() {
  local path="$1" shebang="$2"
  mkdir -p "${repo}/$(dirname "${path}")"
  printf '%s\ncd /tmp\n' "${shebang}" >"${repo}/${path}"
}

run() {
  local rc=0 out
  out=$(cd "${repo}" && "${target}" 2>&1) || rc=$?
  flagged="$((rc != 0)) $(cut -d: -f1 <<<"${out}" | sort -u | paste -sd' ')"
}

new_repo() {
  repo=$(mktemp -d "${tmp}/repo.XXXXXX")
  git -C "${repo}" init -q
}

test_flags_shell_scripts() {
  new_repo
  put_bad bin/no-ext '#!/usr/bin/env bash'
  put_bad 'bin/with space.sh' '#!/bin/sh'
  git -C "${repo}" add bin/no-ext
  run
  check '拡張子に関わらず shebang で選び、警告があれば失敗する' '1 bin/no-ext bin/with space.sh' "${flagged}"
}

test_skips_others() {
  new_repo
  printf 'ignored\n' >"${repo}/.gitignore"
  put_bad bin/.nouse/old '#!/usr/bin/env bash'
  put_bad apps/x/nouse/old '#!/usr/bin/env bash'
  put_bad lib/.todo/old '#!/usr/bin/env bash'
  put_bad docs/note.md '#!/usr/bin/env bash'
  put_bad bin/zsh-script '#!/usr/bin/env zsh'
  put_bad bin/plain 'text'
  put_bad ignored '#!/usr/bin/env bash'
  run
  check '使っていない置き場・文書・shell でない物・ignore は検査しない' '0 ' "${flagged}"
}

main() {
  set -euo pipefail
  target="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lint-sh.sh" && readonly target
  tmp=$(mktemp -d) && readonly tmp
  trap 'rm -rf "${tmp}"' EXIT
  pass=0 fail=0 repo='' flagged=''
  test_flags_shell_scripts
  test_skips_others
  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
