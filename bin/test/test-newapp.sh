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

defined_hooks() {
  bash -c 'source "$1" && compgen -A function | grep -E "^(install|setting)_" | paste -sd,' _ "$1"
}

run_install() {
  bash -c 'install_via_os_default() { echo os-default; }; source "$1" && install_common' _ "$1"
}

main() {
  local pass=0 fail=0 status=0 script_dir
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  dotpath=$(mktemp -d) && readonly dotpath
  trap 'rm -rf "${dotpath}"' EXIT
  local config="${dotpath}/apps/sample/config"

  DOTPATH="${dotpath}" "${script_dir}/../newapp" sample <<<n >/dev/null 2>&1 || status=$?
  check "ひな形が持つ hook は、共通の導入だけ" "0 install_common" "${status} $(defined_hooks "${config}")"
  check "ひな形の導入は、OS 標準で入れる" "os-default" "$(run_install "${config}")"
  check "ひな形の config は実行できる" "yes" "$([[ -x ${config} ]] && echo yes)"

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
