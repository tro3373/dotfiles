#!/usr/bin/env bash

# bin/mongo_dump_restore のユニットテスト。
#
# mongodump と mongorestore は、受けた引数を記録するだけの stub に差し替える。

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
bin_dir=$(cd "${script_dir}/.." && pwd)
target="${bin_dir}/mongo_dump_restore"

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
  local name="$1"
  cat >"${stub_dir}/${name}" <<EOF
#!/usr/bin/env bash
echo "${name} \$*" >>"${work}/calls"
EOF
  chmod +x "${stub_dir}/${name}"
}

setup_case() {
  work=$(mktemp -d -p "${tmproot}")
  stub_dir="${work}/stub"
  mkdir -p "${stub_dir}"
  write_stub mongodump
  write_stub mongorestore
  cd "${work}" || exit 1
}

run_target() {
  PATH="${stub_dir}:${bin_dir}:${PATH}" "${target}" "$@" >/dev/null 2>&1
}

calls() {
  cat "${work}/calls" 2>/dev/null
}

test_default_dumps() {
  setup_case
  run_target -d d1 -c c1
  check '既定は成功する' '0' "$?"
  check '既定は mongodump を呼ぶ' "mongodump -d d1 -c c1 -o ${work}/backup" "$(calls)"
}

test_dump_refuses_existing_backup() {
  setup_case
  mkdir backup
  run_target -d d1 -c c1
  check 'backup があれば dump は失敗する' '1' "$?"
  check 'backup があれば mongodump を呼ばない' '' "$(calls)"
}

test_r_restores() {
  setup_case
  mkdir -p backup/d1
  touch backup/d1/c1.bson
  run_target -d d1 -c c1 -r
  check '-r は成功する' '0' "$?"
  check '-r は mongorestore に bson を渡す' "mongorestore -d d1 -c c1 ${work}/backup/d1/c1.bson" "$(calls)"
}

test_restore_needs_bson() {
  setup_case
  run_target -d d1 -c c1 -r
  check 'bson が無ければ restore は失敗する' '1' "$?"
  check 'bson が無ければ mongorestore を呼ばない' '' "$(calls)"
}

test_requires_database_and_collection() {
  setup_case
  run_target -c c1
  check '-d が無ければ使い方の誤り' '2' "$?"
  run_target -d d1
  check '-c が無ければ使い方の誤り' '2' "$?"
  run_target -c c1 -d
  check '-d の値が無ければ使い方の誤り' '2' "$?"
  check '引数の誤りでは何も呼ばない' '' "$(calls)"
}

main() {
  local tmproot pass=0 fail=0
  tmproot=$(mktemp -d)
  # shellcheck disable=SC2064 # local 変数のため trap 定義時に展開が必要
  trap "rm -rf '${tmproot}'" EXIT

  test_default_dumps
  test_dump_refuses_existing_backup
  test_r_restores
  test_restore_needs_bson
  test_requires_database_and_collection

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  ((fail == 0))
}
main "$@"
