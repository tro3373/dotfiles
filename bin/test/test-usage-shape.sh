#!/usr/bin/env bash

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" && readonly script_dir
bin_dir="$(dirname "${script_dir}")" && readonly bin_dir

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

check_script() {
  local name
  name=$(basename "${file}")
  check "${name}: usage() は shebang の直後に共通の前置きで始まる" "${prelude}" "$(sed -n 3,7p "${file}")"
  check "${name}: -h の分岐は usage 0 の 1 行" "" "$(grep -nE '^\s*(-h|--help)( \| [^)]*)?\)\s*$' "${file}")"
  check "${name}: 不明な引数の分岐で usage を呼ぶなら rc は 2" "" "$(grep -nE '^\s*-?\*\)\s*usage [013]( ;;|\s+"Unknown)' "${file}")"
}

main() {
  set -euo pipefail
  local pass=0 fail=0 file prelude
  prelude=$(
    cat <<'EOF'
usage() {
  local rc="${1:-0}" name
  name=$(basename "$0")
  ((rc)) && exec >&2
  [[ -n ${2:-} ]] && printf '==> Error: %s\n' "$2"
EOF
  )
  while IFS= read -r file; do
    check_script
  done < <(grep -lE '^usage\(\) \{' "${bin_dir}"/* 2>/dev/null | sort)
  printf '%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
