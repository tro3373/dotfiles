#!/usr/bin/env bash

list_tests() {
  local file
  while IFS= read -r -d '' file; do
    [[ ! -f ${file} || /${file} =~ /\.?nouse/ ]] && continue
    printf '%s\0' "${file}"
  done < <(git ls-files --cached --others --exclude-standard -z -- \
    ':(glob)**/test/test-*.sh' ':(glob)**/*.test.js' ':(glob)**/*.test.mjs')
}

run_test() {
  local log_dir="$1" file="$2"
  local log="${log_dir}/${file//\//__}"
  local runner=(bash)
  if [[ ${file} != *.sh ]]; then
    runner=(node --test)
  fi
  "${runner[@]}" "${file}" >"${log}.running" 2>&1 </dev/null || {
    mv "${log}.running" "${log}.failed"
    printf '==> FAIL: %s\n' "${file}" >>"${log}.failed"
    return
  }
  mv "${log}.running" "${log}.passed"
}

count_logs() {
  find "${log_dir}" -name "*.$1" | wc -l | tr -d ' '
}

cleanup() {
  rm -rf "${log_dir}"
}

main() {
  set -euo pipefail
  if [[ ${1:-} == --run-one ]]; then
    run_test "$2" "$3"
    return
  fi
  local self
  self="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
  cd "$(git rev-parse --show-toplevel)"
  log_dir=$(mktemp -d) && readonly log_dir
  trap cleanup EXIT

  local jobs passed tests
  jobs=$((($(getconf _NPROCESSORS_ONLN) + 1) / 2))
  mapfile -d '' -t tests < <(list_tests)
  if [[ ${#tests[@]} -eq 0 ]]; then
    echo "==> Error: no tests found" >&2
    return 1
  fi

  printf '%s\0' "${tests[@]}" | xargs -0 -n 1 -P "${jobs}" "${self}" --run-one "${log_dir}"
  find "${log_dir}" -name '*.failed' -exec cat {} +
  passed=$(count_logs passed)
  echo "==> ${passed}/${#tests[@]} test files passed"
  [[ ${passed} -eq ${#tests[@]} ]]
}

main "$@"
