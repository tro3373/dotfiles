#!/usr/bin/env bash

is_target() {
  local file="$1" first_line=''
  [[ ! -f ${file} || -L ${file} ]] && return 1
  [[ ${file} == "${upstream_copy}" ]] && return 1
  [[ /${file} =~ /(\.?nouse|\.todo)/ || ${file} == docs/* ]] && return 1
  IFS= read -r first_line <"${file}" 2>/dev/null || true
  [[ ${first_line} =~ ^\#!.*[/\ ](sh|bash|dash|ksh)([[:space:]]|$) ]]
}

list_targets() {
  local file
  while IFS= read -r -d '' file; do
    is_target "${file}" || continue
    printf '%s\0' "${file}"
  done < <(git ls-files --cached --others --exclude-standard -z)
}

main() {
  set -euo pipefail
  local upstream_copy=apps/ranger/.config/ranger/scope.sh
  cd "$(git rev-parse --show-toplevel)"
  list_targets | xargs -0 -r -n 20 -P "$(getconf _NPROCESSORS_ONLN)" shellcheck -x -S warning -f gcc
}

main "$@"
