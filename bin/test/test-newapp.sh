#!/usr/bin/env bash

# bin/newapp のユニットテスト。一時ディレクトリに app を作らせ、config の中身を見る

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
  # shellcheck disable=SC2016
  bash -c 'source "$1" && compgen -A function | sort | paste -sd,' _ "$1"
}

main() {
  local pass=0 fail=0 status=0 script_dir dotpath
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  dotpath=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '${dotpath}'" EXIT
  local config="${dotpath}/apps/sample/config"

  DOTPATH="${dotpath}" "${script_dir}/../newapp" sample <<<n >/dev/null 2>&1 || status=$?
  check "ひな形は、OS 標準で入れる共通の導入だけを持つ" "0 install_common" "${status} $(defined_hooks "${config}")"
  check "ひな形の config は実行できる" "yes" "$([[ -x ${config} ]] && echo yes)"

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
