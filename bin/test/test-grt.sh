#!/usr/bin/env bash

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) && readonly script_dir
bin_dir=$(cd "${script_dir}/.." && pwd) && readonly bin_dir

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

install_fakes() {
  mkdir -p "${fake_bin}"
  ln -s "${bin_dir}/gtasks_to_tasks" "${fake_bin}/gtasks_to_tasks"
  cat >"${fake_bin}/gog" <<'EOF'
#!/usr/bin/env bash
[[ $1 == --client=* ]] && shift
case "$1 $2" in
  'auth list') echo '{"accounts":[{"client":"private","valid":true}]}' ;;
  'tasks list') echo '[{"id":"a","title":"A","position":"1"},{"id":"b","title":"B","position":"2"}]' ;;
  'tasks done')
    [[ $4 == "${FAKE_FAIL_DONE:-}" ]] && exit 1
    echo "$4" >>"${FAKE_DIR}/completed"
    ;;
  *) exit 2 ;;
esac
EOF
  cat >"${fake_bin}/tasks" <<'EOF'
#!/usr/bin/env bash
[[ $1 == where ]] && exit 0
[[ -n ${FAKE_FAIL_APPEND:-} ]] && exit 1
cat >>"${FAKE_DIR}/index.md"
echo "${FAKE_DIR}/index.md"
EOF
  cat >"${fake_bin}/v" <<'EOF'
#!/usr/bin/env bash
cat >"${FAKE_DIR}/opened"
EOF
  chmod +x "${fake_bin}"/{gog,tasks,v}
}

grt() {
  rc=0
  : >"${tmproot}/completed"
  : >"${tmproot}/index.md"
  : >"${tmproot}/opened"
  GOG_USE_CLIENT_ID=private FAKE_DIR="${tmproot}" PATH="${fake_bin}:${PATH}" \
    "${bin_dir}/grt" "$@" >/dev/null 2>&1 </dev/null || rc=$?
}

test_append_then_complete() {
  grt -c L1 all
  check '-c は書き出したタスクを追記する' $'- [ ] A\n- [ ] B' "$(cat "${tmproot}/index.md")"
  check '-c は追記したタスクを完了にする' $'a\nb' "$(cat "${tmproot}/completed")"
  check '追記したファイルを開く' "${tmproot}/index.md" "$(cat "${tmproot}/opened")"
}

test_append_failure() {
  FAKE_FAIL_APPEND=1 grt -c L1 all
  check '-c は追記に失敗したら何も完了にしない' '' "$(cat "${tmproot}/completed")"
  check '-c は追記に失敗したら 0 以外で終わる' failed "$( ((rc)) && echo failed)"
}

test_complete_failure() {
  FAKE_FAIL_DONE=b grt -c L1 all
  check '-c は途中で完了に失敗しても、追記した内容を残す' $'- [ ] A\n- [ ] B' "$(cat "${tmproot}/index.md")"
  check '-c は完了に失敗したら 0 以外で終わる' failed "$( ((rc)) && echo failed)"
}

main() {
  set -euo pipefail
  local pass=0 fail=0 rc=0
  local tmproot
  tmproot=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '${tmproot}'" EXIT
  local fake_bin="${tmproot}/bin"
  install_fakes

  test_append_then_complete
  test_append_failure
  test_complete_failure

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
