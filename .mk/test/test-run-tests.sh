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

put() {
  mkdir -p "${repo}/$(dirname "$1")"
  printf '%s\n' "$2" >"${repo}/$1"
}

new_repo() {
  repo=$(mktemp -d "${tmp}/repo.XXXXXX")
  git -C "${repo}" init -q
}

run() {
  rc=0
  out=$(cd "${repo}" && "${target}" 2>&1) || rc=$?
}

test_all_pass() {
  new_repo
  put bin/test/test-a.sh 'echo noise-a'
  put apps/x/test/test-b.sh 'echo noise-b'
  put ext/c.test.js 'require("node:test")("c", () => {})'
  put ext/d.test.mjs 'import test from "node:test"; test("d", () => {})'
  git -C "${repo}" add bin
  run
  check '全部通れば件数だけを出して 0 で終わる' "0 ==> 4/4 test files passed" "${rc} ${out}"
}

test_failure_shows_only_failed_output() {
  new_repo
  put bin/test/test-good.sh 'echo noise'
  put bin/test/test-bad.sh 'echo broken; exit 3'
  run
  check '落ちたテストの出力だけを出して 1 で終わる' \
    $'1 broken\n==> FAIL: bin/test/test-bad.sh\n==> 1/2 test files passed' "${rc} ${out}"
}

test_node_failure() {
  new_repo
  put ext/bad.test.mjs 'import test from "node:test"; test("x", () => { throw new Error("boom") })'
  run
  check 'node のテストが落ちても 1 で終わる' "1 1" "${rc} $(grep -c '^==> FAIL: ext/bad.test.mjs$' <<<"${out}")"
}

test_skips_retired_and_ignored() {
  new_repo
  put .gitignore 'tmp'
  put bin/test/test-good.sh 'true'
  put bin/.nouse/test/test-old.sh 'false'
  put apps/nouse/test/test-old.sh 'false'
  put tmp/test/test-ignored.sh 'false'
  put bin/test/helper.sh 'false'
  run
  check '使っていない置き場・ignore・命名に合わないファイルは流さない' "0 ==> 1/1 test files passed" "${rc} ${out}"
}

test_env_is_untouched() {
  new_repo
  put bin/test/test-env.sh 'env | cut -d= -f1 | sort; exit 1'
  local expected
  expected=$(cd "${repo}" && bash bin/test/test-env.sh) || true
  run
  check 'テストに渡る環境変数は、直に打ったときと同じ' \
    "${expected}" "$(grep -v '^==> ' <<<"${out}")"
}

test_no_tests() {
  new_repo
  run
  check 'テストが 1 本も見つからなければ失敗する' "1 ==> Error: no tests found" "${rc} ${out}"
}

main() {
  set -euo pipefail
  target="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/run-tests.sh" && readonly target
  tmp=$(mktemp -d) && readonly tmp
  trap 'rm -rf "${tmp}"' EXIT
  pass=0 fail=0 repo='' out='' rc=0
  test_all_pass
  test_failure_shows_only_failed_output
  test_node_failure
  test_skips_retired_and_ignored
  test_env_is_untouched
  test_no_tests
  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
