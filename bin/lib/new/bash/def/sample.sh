#!/usr/bin/env bash

usage() {
  local rc="${1:-0}" name
  name=$(basename "$0")
  ((rc)) && exec >&2
  [[ -n ${2:-} ]] && printf '==> Error: %s\n' "$2"
  cat <<EOF
Description for this command.

Usage:
  ${name} [option]

Options:
  -h, --help  Show this usage
EOF
  exit "${rc}"
}

main() {
  set -eo pipefail
  local arg
  for arg in "$@"; do
    case "${arg}" in
      -h | --help) usage 0 ;;
      *) usage 2 "unknown option: ${arg}" ;;
    esac
  done
  :
}
main "$@"
