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

install_fake_curl() {
  mkdir -p "${fake_bin}"
  cat >"${fake_bin}/curl" <<'EOF'
#!/usr/bin/env bash

respond_move() {
  [[ $1 =~ /lists/([^/]+)/tasks/([^/]+)/move\?destinationTasklist=(.+)$ ]] || exit 22
  [[ ${BASH_REMATCH[2]} == "${FAKE_FAIL_MOVE:-}" ]] && exit 22
  echo "${BASH_REMATCH[2]}: ${BASH_REMATCH[1]} => ${BASH_REMATCH[3]}" >>"${FAKE_DIR}/moved"
  echo '{}'
}

respond_tasks() {
  [[ $1 =~ /lists/([^/]+)/tasks\?(.+)$ ]] || exit 22
  local page="${BASH_REMATCH[1]}" query="&${BASH_REMATCH[2]}&" filter='.'
  [[ ${query} =~ \&pageToken=([^\&]+)\& ]] && page+=".${BASH_REMATCH[1]}"
  if [[ ${query} == *'&showCompleted=false&'* ]]; then
    filter='if .items then .items |= map(select(.status != "completed")) else . end'
  fi
  jq "${filter}" "${FAKE_DIR}/${page}.json" || exit 22
}

main() {
  local url="${*: -1}"
  case "$*" in
    *' -X POST '*) respond_move "${url}" ;;
    *oauth2.googleapis.com/token*) echo '{"access_token":"new-secret","expires_in":3600}' ;;
    */users/@me/lists) cat "${FAKE_DIR}/lists.json" ;;
    *) respond_tasks "${url}" ;;
  esac
}
main "$@"
EOF
  chmod +x "${fake_bin}/curl"
}

put_tasks() { cat >"${tmproot}/$1.json"; }

setup_google() {
  rm -f "${tmproot}"/*.json
  : >"${tmproot}/moved"
  echo '{"access_token":"t","expires_in":3600,"refresh_token_expires_in":3600}' >"${tmproot}/.gtasks.token"
  put_tasks lists <<<'{"items":[{"id":"L1","title":"To Do"},{"id":"L2","title":"In Progress"},{"id":"L9","title":"Done"}]}'
  put_tasks L1 <<<'{"items":[{"id":"a","updated":"2026-01-01","title":"A","status":"needsAction"}]}'
  put_tasks L2 <<<'{"items":[{"id":"b","updated":"2026-01-02","title":"B","status":"needsAction"}]}'
}

gtasks() {
  rc=0
  HOME="${tmproot}" TMPDIR="${tmproot}" FAKE_DIR="${tmproot}" PATH="${fake_bin}:${PATH}" \
    "${bin_dir}/gtasks" "$@" >"${tmproot}/out" 2>&1 </dev/null || rc=$?
}

moved() { cat "${tmproot}/moved"; }

test_moves_from_every_source() {
  gtasks -m 'To Do' 'In Progress' 'Done'
  check '-m は全部の移動元のタスクを、最後の引数のリストへ移す' $'a: L1 => L9\nb: L2 => L9' "$(moved)"
  check '-m は移し終えたら終了コード 0' 0 "${rc}"
}

test_completed_stays() {
  put_tasks L1 <<<'{"items":[
    {"id":"a","updated":"2026-01-01","title":"A","status":"needsAction"},
    {"id":"z","updated":"2026-01-01","title":"Z","status":"completed"}]}'
  gtasks -m 'To Do' 'Done'
  check '-m は完了済みのタスクを移さない' 'a: L1 => L9' "$(moved)"
}

test_child_follows_parent() {
  put_tasks L1 <<<'{"items":[
    {"id":"a","updated":"2026-01-01","title":"A"},
    {"id":"a1","updated":"2026-01-01","title":"A1","parent":"a"}]}'
  gtasks -m 'To Do' 'Done'
  check '-m は子のタスクを単独で移さない' 'a: L1 => L9' "$(moved)"
}

test_moves_every_page() {
  put_tasks L1 <<<'{"nextPageToken":"p2","items":[{"id":"a","updated":"2026-01-01","title":"A"}]}'
  put_tasks L1.p2 <<<'{"items":[{"id":"c","updated":"2026-01-03","title":"C"}]}'
  gtasks -m 'To Do' 'Done'
  check '-m は 2 ページ目のタスクも移す' $'a: L1 => L9\nc: L1 => L9' "$(moved)"
}

test_multiline_title() {
  put_tasks L1 <<<'{"items":[{"id":"a","updated":"2026-01-01","title":"A\nrest\tof title"}]}'
  gtasks -m 'To Do' 'Done'
  check '-m は改行を含む題のタスクを 1 回だけ移す' 'a: L1 => L9' "$(moved)"
  check '-m は改行を含む題でも終了コード 0' 0 "${rc}"
}

test_empty_source() {
  put_tasks L1 <<<'{"kind":"tasks#tasks"}'
  gtasks -m 'To Do' 'In Progress' 'Done'
  check '-m は空の移動元があっても、残りの移動元から移す' 'b: L2 => L9' "$(moved)"
  check '-m は空の移動元があっても終了コード 0' 0 "${rc}"
}

test_unknown_source_skipped() {
  gtasks -m 'No Such' 'In Progress' 'Done'
  check '-m は無い移動元を飛ばし、残りから移す' 'b: L2 => L9' "$(moved)"
}

test_unknown_destination() {
  gtasks -m 'To Do' 'No Such'
  check '-m は移動先が無ければ何も移さない' '' "$(moved)"
  check '-m は移動先が無ければ終了コード 1' 1 "${rc}"
}

test_destination_required() {
  gtasks -m 'To Do'
  check '-m はリストが 1 つだけなら何も移さない' '' "$(moved)"
  check '-m はリストが 1 つだけなら終了コード 1' 1 "${rc}"
}

test_fetch_failure_moves_nothing() {
  rm "${tmproot}/L2.json"
  gtasks -m 'To Do' 'In Progress' 'Done'
  check '-m は移動元の取得に 1 つでも失敗したら何も移さない' '' "$(moved)"
  check '-m は取得に失敗したら 0 以外で終わる' failed "$( ((rc)) && echo failed)"
}

test_move_failure_stops() {
  FAKE_FAIL_MOVE=a gtasks -m 'To Do' 'In Progress' 'Done'
  check '-m は 1 件の移動に失敗したら、続きを移さない' '' "$(moved)"
  check '-m は移動に失敗したら 0 以外で終わる' failed "$( ((rc)) && echo failed)"
}

test_tsv_empty_list() {
  put_tasks L1 <<<'{"kind":"tasks#tasks"}'
  (cd "${tmproot}" && gtasks -t 'To Do' 'In Progress' && exit "${rc}") || rc=$?
  check '-t は空のリストがあっても、残りのリストを書き出す' b "$(cut -f4 "${tmproot}"/gtasks.*.tsv)"
  check '-t は何も移さない' '' "$(moved)"
}

test_ambiguous_list() {
  put_tasks lists <<<'{"items":[{"id":"L1","title":"To Do"},{"id":"L8","title":"Done"},{"id":"L9","title":"Done"}]}'
  gtasks -m 'To Do' 'Done'
  check '-m は同じ名前の移動先が 2 つあれば何も移さない' '' "$(moved)"
  check '-m は同じ名前の移動先が 2 つあれば終了コード 1' 1 "${rc}"
}

test_list_every_page() {
  put_tasks L1 <<<'{"nextPageToken":"p2","items":[{"id":"a"}]}'
  put_tasks L1.p2 <<<'{"items":[{"id":"c"}]}'
  gtasks 'To Do'
  check 'オプションなしは全ページのタスクを出力する' 2 "$(grep -cE '"id": "(a|c)"' "${tmproot}/out")"
}

test_secret_not_shown() {
  echo '{"access_token":"old-secret","refresh_token":"refresh-secret","expires_in":-9,"refresh_token_expires_in":3600}' \
    >"${tmproot}/.gtasks.token"
  printf 'CLIENT_ID=id\nCLIENT_SECRET=client-secret\n' >"${tmproot}/.gtasks"
  gtasks -m 'To Do' 'Done'
  check 'token を更新した後も移す' 'a: L1 => L9' "$(moved)"
  check 'secret を画面に出さない' 0 "$(grep -c -- '-secret' "${tmproot}/out" || true)"
}

test_work_dir_removed() {
  gtasks -m 'To Do' 'Done'
  check '取得した JSON の一時ディレクトリを残さない' '' "$(find "${tmproot}" -mindepth 1 -type d -name 'tmp.*')"
}

test_list_moves_nothing() {
  gtasks 'To Do'
  check '-m なしは何も移さない' '' "$(moved)"
  check '-m なしはタスクを出力する' 1 "$(grep -c '"id": "a"' "${tmproot}/out")"
}

main() {
  set -euo pipefail
  local pass=0 fail=0 rc=0
  local tmproot
  tmproot=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '${tmproot}'" EXIT
  local fake_bin="${tmproot}/bin"
  install_fake_curl

  local test_case
  for test_case in $(compgen -A function test_); do
    setup_google
    "${test_case}"
  done

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
