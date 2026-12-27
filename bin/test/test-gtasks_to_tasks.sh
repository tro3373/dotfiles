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

install_fake_gog() {
  mkdir -p "${fake_bin}"
  cat >"${fake_bin}/gog" <<'EOF'
#!/usr/bin/env bash

complete_task() {
  [[ $2 == "${FAKE_FAIL_DONE:-}" ]] && exit 1
  echo "$1/$2" >>"${FAKE_DIR}/completed"
  echo "completed $2"
}

list_tasks() {
  local filter='.[:2]'
  [[ " $* " == *' --all '* ]] && filter='.'
  jq "${filter}" "${FAKE_DIR}/$3.json"
}

main() {
  [[ $1 == --client=* ]] && shift
  case "$1 $2" in
    'auth list') cat "${FAKE_DIR}/auth.json" ;;
    'tasks list') list_tasks "$@" ;;
    'tasks done') complete_task "$3" "$4" ;;
    *) exit 2 ;;
  esac
}
main "$@"
EOF
  chmod +x "${fake_bin}/gog"
}

setup_google() {
  : >"${tmproot}/completed"
  echo '{"accounts":[{"client":"private","valid":true}]}' >"${tmproot}/auth.json"
  cat >"${tmproot}/L1.json" <<'EOF'
[
  {"id":"a","title":"A","position":"1","status":"needsAction"},
  {"id":"a1","title":"A1","position":"1","status":"needsAction","parent":"a"},
  {"id":"b","title":"B","position":"2","status":"needsAction"},
  {"id":"z","title":"Z","position":"3","status":"completed"}
]
EOF
}

gtasks_to_tasks() {
  rc=0
  HOME="${tmproot}" GOG_USE_CLIENT_ID=private FAKE_DIR="${tmproot}" PATH="${fake_bin}:${PATH}" \
    "${bin_dir}/gtasks_to_tasks" "$@" >"${out:-${tmproot}/out}" 2>"${tmproot}/err" </dev/null || rc=$?
}

completed() { cat "${tmproot}/completed"; }

test_default_completes_nothing() {
  gtasks_to_tasks L1 all
  check '-c なしは何も完了にしない' '' "$(completed)"
  check '-c なしは未完了のタスクを書き出す' $'- [ ] A\n  - [ ] A1\n- [ ] B' "$(cat "${tmproot}/out")"
  check '-c なしは終了コード 0' 0 "${rc}"
}

test_complete_all() {
  gtasks_to_tasks -c L1 all
  check '-c all は書き出した親のタスクを全部完了にする' $'L1/a\nL1/b' "$(completed)"
  check '-c の標準出力は書き出したタスクだけ' $'- [ ] A\n  - [ ] A1\n- [ ] B' "$(cat "${tmproot}/out")"
}

test_complete_only_selected() {
  gtasks_to_tasks -c L1 b
  check '-c <id> は指定したタスクだけを完了にする' L1/b "$(completed)"
  check '-c <id> は指定したタスクだけを書き出す' '- [ ] B' "$(cat "${tmproot}/out")"
}

test_complete_comma_separated() {
  gtasks_to_tasks -c L1 b,a
  check '-c <id>,<id> は指定したタスクを全部完了にする' $'L1/b\nL1/a' "$(completed)"
}

test_unknown_id_not_completed() {
  gtasks_to_tasks -c L1 b,nope
  check '-c は書き出せなかった id を完了にしない' L1/b "$(completed)"
}

test_no_task() {
  gtasks_to_tasks -c L1 nope
  check '-c は該当するタスクが無ければ何も完了にしない' '' "$(completed)"
  check '-c は該当するタスクが無ければ終了コード 1' 1 "${rc}"
}

test_fetch_failure() {
  rm "${tmproot}/L1.json"
  gtasks_to_tasks -c L1 all
  check '-c は取得に失敗したら何も完了にしない' '' "$(completed)"
  check '-c は取得に失敗したら終了コード 1' 1 "${rc}"
  check '取得の失敗を、タスクが無いこととして報告しない' 0 "$(grep -c 'No task selected' "${tmproot}/err" || true)"
}

test_write_failure() {
  out=/dev/full gtasks_to_tasks -c L1 all
  check '-c は出力先に書けなければ何も完了にしない' '' "$(completed)"
  check '-c は出力先に書けなければ終了コード 1' 1 "${rc}"
}

test_untitled_task() {
  echo '[{"id":"a","title":"A","position":"1"},{"id":"u","title":"","position":"2"},{"id":"b","title":"B","position":"3"}]' \
    >"${tmproot}/L1.json"
  gtasks_to_tasks -c L1 all
  check '-c は題が空のタスクがあっても全部書き出す' $'- [ ] A\n- [ ] \n- [ ] B' "$(cat "${tmproot}/out")"
  check '-c は題が空のタスクも完了にする' $'L1/a\nL1/u\nL1/b' "$(completed)"
}

test_pipe_to() {
  gtasks_to_tasks -c --pipe-to "cat >'${tmproot}/piped'" L1 b
  check '--pipe-to は書き出したタスクをコマンドへ渡す' '- [ ] B' "$(cat "${tmproot}/piped")"
  check '--pipe-to はコマンドが成功したら完了にする' L1/b "$(completed)"
}

test_pipe_to_failure() {
  gtasks_to_tasks -c --pipe-to 'cat >/dev/null; exit 3' L1 all
  check '--pipe-to はコマンドが失敗したら何も完了にしない' '' "$(completed)"
  check '--pipe-to はコマンドが失敗したら終了コード 1' 1 "${rc}"
}

test_complete_failure() {
  FAKE_FAIL_DONE=a gtasks_to_tasks -c L1 all
  check '-c は完了に失敗したら 0 以外で終わる' failed "$( ((rc)) && echo failed)"
}

test_invalid_auth() {
  echo '{"accounts":[{"client":"private","valid":false}]}' >"${tmproot}/auth.json"
  gtasks_to_tasks -c L1 all
  check '-c は認証が切れていれば何も完了にしない' '' "$(completed)"
  check '-c は認証が切れていれば終了コード 1' 1 "${rc}"
}

main() {
  set -euo pipefail
  local pass=0 fail=0 rc=0
  local tmproot
  tmproot=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '${tmproot}'" EXIT
  local fake_bin="${tmproot}/bin"
  install_fake_gog

  local test_case
  for test_case in $(compgen -A function test_); do
    setup_google
    "${test_case}"
  done

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
