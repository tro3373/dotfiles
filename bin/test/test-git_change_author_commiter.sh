#!/usr/bin/env bash

bin_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) && readonly bin_dir

check() {
  local desc="$1" expected="$2" actual="$3"
  if [[ ${expected} != "${actual}" ]]; then
    fail=$((fail + 1))
    printf 'FAIL - %s
  expected: %q
  actual:   %q
' "${desc}" "${expected}" "${actual}"
    return
  fi
  pass=$((pass + 1))
  printf 'ok   - %s
' "${desc}"
}

main() {
  set -uo pipefail
  local pass=0 fail=0 tmp
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # local 変数なので定義時に展開する
  trap "rm -rf '${tmp}'" EXIT
  cd "${tmp}" || return 1
  mkdir fake
  cat >fake/git <<'FAKE'
#!/usr/bin/env bash
echo "$1" >>git.log
FAKE
  printf '#!/usr/bin/env bash\ncat >/dev/null\nexit 130\n' >fake/fzf
  chmod +x fake/git fake/fzf
  PATH="${tmp}/fake:${PATH}" timeout 10 "${bin_dir}/git_change_author_commiter" name mail >/dev/null 2>&1 <<<$'s\n\n'
  check "commit を選ばずに閉じる: 終了コード 1" 1 "$?"
  check "commit を選ばずに閉じる: 履歴を書き換えない" 0 "$(grep -c filter-branch git.log)"
  printf '
%d passed, %d failed
' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
