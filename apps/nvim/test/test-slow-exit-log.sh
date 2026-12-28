#!/usr/bin/env bash

check() {
  local desc="$1" expected="$2" actual="$3"
  if [[ ${expected} != "${actual}" ]]; then
    failed=1
    printf 'FAIL - %s\n  expected: %q\n  actual:   %q\n' "${desc}" "${expected}" "${actual}"
    return
  fi
  printf 'ok   - %s\n' "${desc}"
}

contains() {
  if grep -qE -- "$2" "$1" 2>/dev/null; then
    echo yes
    return
  fi
  echo no
}

exit_nvim() {
  local state_name="$1" lua_before_quit="$2"
  XDG_STATE_HOME="${tmp}/${state_name}" timeout 20 nvim --headless --clean "${tmp}/note.txt" \
    --cmd "set rtp^=${conf}" -c 'lua require("features.slow_exit_log")' -c "lua ${lua_before_quit}" -c qa >/dev/null 2>&1
}

exit_nvim_with_tui() {
  local state_name="$1" lua_before_quit="$2"
  XDG_STATE_HOME="${tmp}/${state_name}" timeout 20 script -qec "nvim --clean '${tmp}/note.txt' \
    --cmd 'set rtp^=${conf}' -c 'lua require(\"features.slow_exit_log\")' -c 'lua ${lua_before_quit}' -c qa" \
    /dev/null </dev/null >/dev/null 2>&1
}

exit_embedded_nvim_under_shell() {
  local state_name="$1"
  XDG_STATE_HOME="${tmp}/${state_name}" timeout 20 bash -c '
    sleep 2 | nvim --headless --embed --clean --cmd "set rtp^=$1" \
      -c "lua require(\"features.slow_exit_log\")" -c qa >/dev/null 2>&1
    sleep 1' _ "${conf}"
}

watch_pids() {
  local state_name="$1" server_lives="$2" tui_lives="$3"
  mkdir -p "${tmp}/${state_name}"
  sleep "${server_lives}" &
  local server=$!
  sleep "${tui_lives}" &
  "${conf}/lua/features/slow_exit_log.sh" "${tmp}/${state_name}/slow-exit.log" context "${server}" "$!"
}

log_of() { find "${tmp}/$1" -name slow-exit.log 2>/dev/null; }

wait_log() {
  local deadline=$((SECONDS + 10))
  while ((SECONDS < deadline)); do
    [[ -n $(log_of "$1") ]] && return
    sleep 0.1
  done
}

main() {
  set -euo pipefail
  if [[ $(uname) != Linux ]]; then
    echo "skip - Linux だけで動く"
    return
  fi

  local script_dir conf failed=0
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  conf=$(cd "${script_dir}/../nvim" && pwd)
  tmp=$(mktemp -d)
  trap 'trash "${tmp}"' EXIT
  echo hi >"${tmp}/note.txt"
  printf '#!/usr/bin/env bash\ntrap "" TERM HUP\nfor _ in {1..50}; do sleep 0.1; done\n' >"${tmp}/stubborn-child"
  chmod +x "${tmp}/stubborn-child"

  exit_nvim fast '' &
  exit_nvim slow "vim.fn.jobstart({'${tmp}/stubborn-child'}) vim.wait(300)" &
  exit_nvim_with_tui slow-tui "vim.fn.jobstart({\"${tmp}/stubborn-child\"}) vim.wait(300)" &
  exit_embedded_nvim_under_shell other-parent &
  watch_pids under-threshold 0.3 0.3 &
  watch_pids tui-only-slow 0.1 1 &
  wait
  wait_log slow
  wait_log slow-tui

  check 'すぐ終われば何も記録しない' '' "$(log_of fast)"

  local log
  log=$(log_of slow)
  check '遅い終了は 1 件だけ記録する' 1 "$(grep -c '^===' "${log:-/dev/null}")"
  check '終了を待たせた子プロセスの名前が残る' yes "$(contains "${log}" 'stubborn-child')"
  check '開いていたファイルが残る' yes "$(contains "${log}" "file=${tmp}/note.txt")"
  check '本体が消えるまでの ms が残る' yes "$(contains "${log}" 'server\([0-9]+\)=[0-9]{3,5}$')"
  check '計測する script 自身は載せない' no "$(contains "${log}" 'slow_exit_log.sh')"

  check '画面側のプロセスが消えるまでの ms も残る' yes \
    "$(contains "$(log_of slow-tui)" 'server\([0-9]+\)=[0-9]+ tui\([0-9]+\)=[0-9]+$')"
  check '親が nvim でなければ、親の終了を待たない' '' "$(log_of other-parent)"
  check '0.5 秒より短い終了は記録しない' '' "$(log_of under-threshold)"
  check '最初の確認より前に消えたプロセスは、上限の ms で残る' yes \
    "$(contains "$(log_of tui-only-slow)" 'server\([0-9]+\)=<=[0-9]{3} tui\([0-9]+\)=[0-9]{3,4}$')"

  check 'plugin の終了処理より先に計測が始まる順で読み込む' \
    $'require("features.slow_exit_log")\nrequire("config.lazy")' \
    "$(grep -oE 'require\("(features\.slow_exit_log|config\.lazy)"\)' "${conf}/init.lua")"

  return "${failed}"
}

main "$@"
