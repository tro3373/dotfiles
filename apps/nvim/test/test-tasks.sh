#!/usr/bin/env bash

# tasks.lua だけを --clean な nvim に読み込む (lazy.nvim / mason 等を起動しない)。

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

setup() {
  local script_dir
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  conf=$(cd "${script_dir}/../nvim" && pwd)
  tmproot=$(mktemp -d)
  fakebin="${tmproot}/bin"
  index="${tmproot}/store/repo/index.md"
  other="${tmproot}/other.md"
  probe="${tmproot}/probe.txt"
  add_args="${tmproot}/add.args"
  add_seen="${tmproot}/add.seen"
  add_count="${tmproot}/add.count"
  fidget_rtp="${tmproot}/fidget"
  spinner_log="${tmproot}/spinner.log"
  notes="${tmproot}/notes.txt"
  # stdpath("log") のディレクトリは nvim の版で違う
  log="$(XDG_STATE_HOME="${tmproot}/state" nvim --clean --headless -c 'lua io.write(vim.fn.stdpath("log"))' -c 'qa!' 2>/dev/null)/tasks.log"
  mkdir -p "${fakebin}" "$(dirname "${index}")"
  cat >"${fakebin}/tasks" <<EOS
#!/usr/bin/env bash
if [[ \$1 == where ]]; then
  printf '{"place":"main","index":"%s"}\n' "${index}"
  exit 0
fi
[[ \$1 != index || \$2 != add ]] && exit 2
shift 2
echo "\$*" >"${add_args}"
echo x >>"${add_count}"
cp "${index}" "${add_seen}"
sleep "\${FAKE_ADD_SLEEP:-0}"
sed -i 2d "${index}"
if [[ \${FAKE_ADD_EXIT:-0} != 0 ]]; then
  [[ -n \${FAKE_ADD_PARTIAL:-} ]] && echo 20260101-000000
  echo "fake add failed" >&2
  exit "\${FAKE_ADD_EXIT}"
fi
echo 20260101-000001
exit 0
EOS
  chmod +x "${fakebin}/tasks"

  mkdir -p "${fidget_rtp}/lua/fidget"
  cat >"${fidget_rtp}/lua/fidget/progress.lua" <<LUA
local function log(line)
  vim.fn.writefile({ line }, "${spinner_log}", "a")
end
return {
  handle = {
    create = function(m)
      log("create " .. m.title .. ": " .. m.message)
      return {
        finish = function()
          log("finish")
        end,
      }
    end,
  },
}
LUA

  driver="${tmproot}/driver.lua"
  cat >"${driver}" <<'LUA'
vim.opt.rtp:prepend(vim.env.md_conf)
if vim.env.md_fidget and vim.env.md_fidget ~= "" then
  vim.opt.rtp:prepend(vim.env.md_fidget)
end
-- headless の -l では ERROR の通知が例外になるので、通知を記録するだけにする
local level_name = {}
for name, level in pairs(vim.log.levels) do
  level_name[level] = name
end
local notes = {}
vim.notify = function(msg, level)
  table.insert(notes, level_name[level] .. "\t" .. msg)
end
require("features.tasks")
vim.cmd.edit(vim.fn.fnameescape(vim.env.md_file))
local buf = vim.api.nvim_get_current_buf()
if vim.env.md_cursor and vim.env.md_cursor ~= "" then
  vim.api.nvim_win_set_cursor(0, { tonumber(vim.env.md_cursor), 0 })
end
local edit = vim.env.md_edit
if edit and edit ~= "" then
  vim.api.nvim_buf_set_lines(buf, 0, 1, false, { edit })
end
-- md_shift=1: 開いた後に、他の tasks が一覧を作り直した体でディスクの先頭へ行を足す
if vim.env.md_shift == "1" then
  local disk = vim.fn.readfile(vim.env.md_file)
  table.insert(disk, 1, "- ⬜ [後から足されたタスク](x/task.md)")
  vim.fn.writefile(disk, vim.env.md_file)
end
local function run_cmd(cmd)
  local ok, err = pcall(vim.cmd, cmd)
  if not ok then
    table.insert(notes, "EXCEPTION\t" .. tostring(err))
  end
end
run_cmd(vim.env.md_cmd)
local modifiable_during = vim.bo[buf].modifiable and "1" or "0"
if vim.env.md_cmd2 and vim.env.md_cmd2 ~= "" then
  run_cmd(vim.env.md_cmd2)
end
vim.wait(5000, function()
  for _, n in ipairs(notes) do
    if not vim.startswith(n, "WARN\t") then
      return true
    end
  end
  return false
end, 20)
if vim.env.md_cmd_after and vim.env.md_cmd_after ~= "" then
  local before = #notes
  run_cmd(vim.env.md_cmd_after)
  vim.wait(5000, function()
    return #notes > before
  end, 20)
end
vim.wait(200)
local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
local after = vim.bo[buf].modifiable and "1" or "0"
vim.fn.writefile({ table.concat(lines, "|"), tostring(#vim.api.nvim_list_tabpages()), modifiable_during, after }, vim.env.md_out)
vim.fn.writefile(notes, vim.env.md_notes)
vim.cmd("qa!")
LUA
}

reset() {
  printf '%s\n' '- [ ] a' '  - a の詳細' '- [ ] b' >"${index}"
  printf '%s\n' '- [ ] x' '  - y' >"${other}"
  rm -f "${probe}" "${add_args}" "${add_seen}" "${add_count}" "${notes}" "${log}" "${spinner_log}"
}

run() {
  local file="$1" cmd="$2" edit="${3:-}"
  reset
  PATH="${fakebin}:${PATH}" md_conf="${conf}" md_file="${file}" md_cmd="${cmd}" md_edit="${edit}" md_out="${probe}" md_notes="${notes}" md_cmd2="${MD_CMD2:-}" md_cmd_after="${MD_CMD_AFTER:-}" md_fidget="${MD_FIDGET:-}" \
    md_shift="${MD_SHIFT:-}" md_cursor="${MD_CURSOR:-}" XDG_STATE_HOME="${tmproot}/state" nvim --headless --clean -l "${driver}" >/dev/null 2>&1
  buffer=$(sed -n 1p "${probe}" 2>/dev/null)
  tabs=$(sed -n 2p "${probe}" 2>/dev/null)
  modifiable_during=$(sed -n 3p "${probe}" 2>/dev/null)
  modifiable_after=$(sed -n 4p "${probe}" 2>/dev/null)
}

notes_of_level() {
  awk -F'\t' -v lv="$1" '$1 == lv { print $2 }' "${notes}" 2>/dev/null
}

read_or_none() {
  cat "$1" 2>/dev/null || echo none
}

test_range_passes_lines() {
  run "${index}" '2,3TasksAdd'
  check 'range: 選んだ行範囲を tasks index add --lines に渡す' '--lines 2,3' "$(read_or_none "${add_args}")"
  check 'range: 終わったら index.md を読み直す' '- [ ] a|- [ ] b' "${buffer}"
  check 'range: タブを開かない' '1' "${tabs}"
}

test_range_saves_buffer_first() {
  run "${index}" '1,1TasksAdd' '- [ ] 書き換えた a'
  check 'range-save: tasks index add を呼ぶ前に、編集中の buffer を保存する' \
    $'- [ ] 書き換えた a\n  - a の詳細\n- [ ] b' "$(read_or_none "${add_seen}")"
}

test_no_range_passes_cursor_line() {
  MD_CURSOR=3 run "${index}" 'TasksAdd'
  check 'no-range: カーソル行を tasks index add --lines に渡す' '--lines 3,3' "$(read_or_none "${add_args}")"
  check 'no-range: 終わったら index.md を読み直す' '- [ ] a|- [ ] b' "${buffer}"
}

test_no_range_saves_buffer_first() {
  run "${index}" 'TasksAdd' '- [ ] 書き換えた a'
  check 'no-range-save: 範囲なしでも、tasks index add を呼ぶ前に編集中の index.md を保存する' \
    $'- [ ] 書き換えた a\n  - a の詳細\n- [ ] b' "$(read_or_none "${add_seen}")"
}

test_range_on_stale_buffer() {
  MD_SHIFT=1 run "${index}" '2,3TasksAdd'
  check 'stale: buffer がディスクと違えば tasks index add を呼ばない' 'none' "$(read_or_none "${add_args}")"
  check 'stale: ログに buffer とディスクの食い違いを書く' 'stale: buffer 3 行 / disk 4 行 / 最初に違う行 1' \
    "$(grep -o 'stale: .*' "${log}" 2>/dev/null)"
  check 'stale: ディスクの中身を読み直す' '- ⬜ [後から足されたタスク](x/task.md)|- [ ] a|  - a の詳細|- [ ] b' "${buffer}"
}

test_range_on_other_file() {
  run "${other}" '1,2TasksAdd'
  check 'other: buffer が index.md でなければ tasks index add を呼ばない' 'none' "$(read_or_none "${add_args}")"
  check 'other: buffer を変えない' '- [ ] x|  - y' "${buffer}"
  check 'other: ログに理由・buffer・index・範囲を書く' \
    $'[TasksAdd] index.md の行で打つ: '"${index}"$'\n  buffer: '"${other}"$'\n  index: '"${index}"$'\n  range: 1,2' \
    "$(sed -E '1s/^[0-9: -]+ //' "${log}" 2>/dev/null | grep -v -e '^  cwd: ' -e '^  buffer_real: ')"
}

test_failure_notifies_and_logs() {
  FAKE_ADD_EXIT=1 run "${index}" '2,3TasksAdd'
  check 'failed: タブを開かない' '1' "${tabs}"
  check 'failed: 失敗したら ERROR を通知する' '1' "$(notes_of_level ERROR | grep -c '終了コード 1')"
  check 'failed: ログに終了コードと argv と job の stderr を書く' \
    $'終了コード 1\n  argv: tasks index add --lines 2,3\n    fake add failed' \
    "$(grep -o -e '終了コード [0-9]*' -e '  argv: .*' -e '^    fake add failed' "${log}" 2>/dev/null)"
  check 'failed: 終わったら index.md を読み直して編集可に戻す' '- [ ] a|- [ ] b 1' "${buffer} ${modifiable_after}"
}

test_partial_failure_notifies_added_ids() {
  FAKE_ADD_EXIT=1 FAKE_ADD_PARTIAL=1 run "${index}" '2,3TasksAdd'
  check 'partial: 途中で失敗しても、積んだ ID を ERROR の通知に出す' '1' \
    "$(notes_of_level ERROR | grep -c '積んだ: 20260101-000000')"
}

test_rerun_after_finish_runs() {
  MD_CMD_AFTER='1TasksAdd' run "${index}" '2,3TasksAdd'
  check 'rerun-after: 終わった後の :TasksAdd は再び走る' '2' "$(wc -l <"${add_count}" 2>/dev/null)"
  check 'rerun-after: 終わった後は実行中の WARN を出さない' '0' "$(notes_of_level WARN | grep -c '実行中')"
}

test_success_notifies_ids() {
  run "${index}" '2,3TasksAdd'
  check 'success: 積んだタスクの ID を INFO で通知する' '[TasksAdd] 積んだ: 20260101-000001' "$(notes_of_level INFO)"
  check 'success: ログを書かない' 'none' "$(read_or_none "${log}")"
}

test_index_is_locked_while_running() {
  FAKE_ADD_SLEEP=1 run "${index}" '2,3TasksAdd'
  check 'lock: 走っている間は index.md の buffer を編集不可にする' '0' "${modifiable_during}"
  check 'lock: 終わったら編集可に戻す' '1' "${modifiable_after}"
}

test_rerun_while_running_is_refused() {
  FAKE_ADD_SLEEP=1 MD_CMD2='2,3TasksAdd' run "${index}" '2,3TasksAdd'
  check 'rerun: 走っている間の :TasksAdd は WARN を通知する' '1' "$(notes_of_level WARN | grep -c '実行中')"
  check 'rerun: tasks index add は 1 回しか呼ばない' '1' "$(wc -l <"${add_count}")"
  check 'rerun: 最初の job の結果は通知される' '[TasksAdd] 積んだ: 20260101-000001' "$(notes_of_level INFO)"
}

test_spinner_with_fidget() {
  MD_FIDGET="${fidget_rtp}" run "${index}" '2,3TasksAdd'
  check 'spinner: fidget.nvim があれば、走っている間スピナーを出し、終わったら閉じる' \
    $'create TasksAdd: tasks index add --lines 2,3\nfinish' "$(read_or_none "${spinner_log}")"
  check 'spinner: スピナーを出しても結果を通知する' '[TasksAdd] 積んだ: 20260101-000001' "$(notes_of_level INFO)"
}

test_no_spinner_without_fidget() {
  run "${index}" '2,3TasksAdd'
  check 'no-spinner: fidget.nvim が無ければスピナーを出さずに結果を通知する' \
    'none|[TasksAdd] 積んだ: 20260101-000001' "$(read_or_none "${spinner_log}")|$(notes_of_level INFO)"
  check 'no-spinner: fidget.nvim が無くても :TasksAdd は例外を出さない' '' "$(notes_of_level EXCEPTION)"
}

main() {
  set -uo pipefail
  setup
  trap 'rm -rf "${tmproot}"' EXIT
  local pass=0 fail=0

  test_range_passes_lines
  test_range_saves_buffer_first
  test_no_range_passes_cursor_line
  test_no_range_saves_buffer_first
  test_range_on_stale_buffer
  test_range_on_other_file
  test_failure_notifies_and_logs
  test_partial_failure_notifies_added_ids
  test_rerun_after_finish_runs
  test_spinner_with_fidget
  test_no_spinner_without_fidget
  test_success_notifies_ids
  test_index_is_locked_while_running
  test_rerun_while_running_is_refused

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
