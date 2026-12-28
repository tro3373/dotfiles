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

log_of() { find "${tmp}/$1" -name slow-exit.log 2>/dev/null; }

wait_log() {
  local deadline=$((SECONDS + 10))
  while ((SECONDS < deadline)); do
    [[ -n $(log_of "$1") ]] && return
    sleep 0.1
  done
}

line_of() { grep -nF "require(\"$1\")" "${conf}/init.lua" | cut -d: -f1; }

loaded_before_plugins() {
  if (($(line_of features.slow_exit_log) < $(line_of config.lazy))); then
    echo yes
    return
  fi
  echo no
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
  wait
  wait_log slow
  sleep 1

  check 'すぐ終われば何も記録しない' '' "$(log_of fast)"

  local log
  log=$(log_of slow)
  check '遅い終了は 1 件だけ記録する' 1 "$(grep -c '^===' "${log:-/dev/null}")"
  check '終了を待たせた子プロセスの名前が残る' yes "$(contains "${log}" 'stubborn-child')"
  check '開いていたファイルが残る' yes "$(contains "${log}" "file=${tmp}/note.txt")"
  check '本体が消えるまでの ms が残る' yes "$(contains "${log}" 'server\([0-9]+\)=[0-9]{3,5}$')"
  check '計測する script 自身は載せない' no "$(contains "${log}" 'slow_exit_log.sh')"

  check 'plugin の終了処理より先に計測が始まる順で読み込む' yes "$(loaded_before_plugins)"

  return "${failed}"
}

main "$@"
