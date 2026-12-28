#!/usr/bin/env bash

usage() {
  local rc="${1:-0}" name
  name=$(basename "$0")
  ((rc)) && exec >&2
  [[ -n ${2:-} ]] && printf '==> Error: %s\n' "$2"
  cat <<EOF
${name} - Append a record to LOG when nvim takes too long to exit.

  ${name} LOG CONTEXT SERVER_PID [TUI_PID]
  ${name} -h  # Show this usage

Exit codes: 0 success / 1 failure / 2 usage error
EOF
  exit "${rc}"
}

uptime_ms() {
  local seconds
  read -r seconds _ </proc/uptime
  echo $((${seconds/./} * 10))
}

elapsed_ms() { echo $(($(uptime_ms) - started_ms)); }

is_running() {
  local stat
  stat=$(ps -o stat= -p "$1") || return 1
  [[ ${stat} != Z* ]]
}

any_running() { ((${#exited_ms[@]} < ${#pids[@]})); }

note_exits() {
  local bound="${1:-}" pid
  for pid in "${pids[@]}"; do
    [[ -n ${exited_ms[${pid}]:-} ]] && continue
    is_running "${pid}" && continue
    exited_ms[${pid}]="${bound}$(elapsed_ms)"
  done
}

process_tree() {
  ps -eo pid,ppid,stat,etimes,wchan:20,args | awk -v roots="${pids[*]}" -v self="$$" '
    BEGIN { n = split(roots, r, " "); for (i = 1; i <= n; i++) keep[r[i]] = 1 }
    NR == 1 { print; next }
    { pid[NR] = $1; ppid[NR] = $2; line[NR] = $0 }
    END {
      do {
        grew = 0
        for (i = 2; i <= NR; i++)
          if (!(pid[i] in keep) && (ppid[i] in keep) && pid[i] != self) { keep[pid[i]] = 1; grew = 1 }
      } while (grew)
      for (i = 2; i <= NR; i++) if (pid[i] in keep) print line[i]
    }'
}

exit_summary() {
  local role=server pid
  for pid in "${pids[@]}"; do
    printf ' %s(%s)=%s' "${role}" "${pid}" "${exited_ms[${pid}]:-still-running}"
    role=tui
  done
}

main() {
  set -euo pipefail
  local started_ms
  started_ms=$(uptime_ms)
  local threshold_s=0.5 give_up_ms=60000

  [[ ${1:-} == -h ]] && usage 0
  if (($# < 3)); then
    usage 2 "LOG, CONTEXT and SERVER_PID are required"
  fi
  local log="$1" context="$2" at tree
  shift 2
  local pids=("$@")
  local -A exited_ms=()

  at=$(date '+%F %T')
  sleep "${threshold_s}"
  note_exits "<="
  any_running || return 0

  tree=$(process_tree)
  while any_running && (($(elapsed_ms) < give_up_ms)); do
    sleep 0.1
    note_exits
  done
  printf '=== %s exit_ms:%s\n%s\n%s\n' "${at}" "$(exit_summary)" "${context}" "${tree}" >>"${log}"
}

main "$@"
