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
  local scanned='{"Items":[{"id":{"S":"a"},"n":{"N":"1"}},{"id":{"S":"b"},"tags":{"L":[{"S":"x"}]}}],"Count":2}'
  mkdir fake
  printf '#!/usr/bin/env bash\necho '\''%s'\''\n' "${scanned}" >fake/aws
  chmod +x fake/aws
  local fake_path="${tmp}/fake:${PATH}"
  PATH="${fake_path}" "${bin_dir}/aws_dynamo_dump" items csv
  check "CSV の終了コード" 0 "$?"
  check "CSV: 列名と、項目ごとの値" $'"id","n","tags"\n"a","1",""\n"b","","[{""S"":""x""}]"' "$(<items.csv)"
  PATH="${fake_path}" "${bin_dir}/aws_dynamo_dump" items
  check "JSON は応答のまま" "${scanned}" "$(<items.json)"
  printf '
%d passed, %d failed
' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
