#!/usr/bin/env bash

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

trashed_under() {
  find "$1" -name "$2" | wc -l
}

test_inside_repo() {
  mkdir -p "${repo}/sub"
  git -C "${repo}" init -q
  echo a >"${repo}/a.txt"
  echo b >"${repo}/sub/b.txt"
  (cd "${repo}" && "${bin}" a.txt)
  (cd "${repo}/sub" && "${bin}" b.txt)
  check "repo の中: root の .trash に移す。subdirectory から捨てても root の .trash" \
    "0:0:1:1" \
    "$([[ -e ${repo}/a.txt ]] && echo 1 || echo 0):$([[ -e ${repo}/sub/.trash ]] && echo 1 || echo 0):$(trashed_under "${repo}/.trash" 'a.txt.*'):$(trashed_under "${repo}/.trash" 'b.txt.*')"
  check "repo の中: .trash に置き場を向けた gomi の config を書く" \
    "    strategy: legacy
    gomi_dir: ${repo}/.trash" \
    "$(grep -E '^ +(strategy|gomi_dir):' "${repo}/.trash/.gomi.conf")"
}

test_inside_linked_worktree() {
  local linked="${HOME}/src/app-linked"
  git -C "${repo}" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
  git -C "${repo}" worktree add -q "${linked}" -b linked
  mkdir -p "${linked}/sub"
  echo c >"${linked}/sub/c.txt"
  (cd "${linked}/sub" && "${bin}" c.txt)
  check "linked worktree の中: main worktree の .trash に移し、linked worktree に .trash は作らない" \
    "0:0:1" \
    "$([[ -e ${linked}/sub/c.txt ]] && echo 1 || echo 0):$([[ -e ${linked}/.trash ]] && echo 1 || echo 0):$(trashed_under "${repo}/.trash" 'c.txt.*')"
}

test_restore_option() {
  check "引数はそのまま gomi に渡す" "config" "$(
    cd "${repo}" && "${bin}" --version >/dev/null && echo config
  )"
}

test_outside_repo() {
  mkdir -p "${HOME}/docs"
  echo x >"${HOME}/docs/x.txt"
  (cd "${HOME}/docs" && "${bin}" x.txt)
  check "repo の外: gomi の既定の置き場に移し、.trash は作らない" \
    "0:1:0" \
    "$([[ -e ${HOME}/docs/x.txt ]] && echo 1 || echo 0):$(trashed_under "${XDG_DATA_HOME}/Trash/files" x.txt):$([[ -e ${HOME}/docs/.trash ]] && echo 1 || echo 0)"
}

test_no_gomi() {
  mkdir -p "${tmp}/no-gomi"
  ln -s "$(command -v bash)" "$(command -v env)" "$(command -v git)" "${tmp}/no-gomi/"
  echo keep >"${repo}/keep.txt"
  check "gomi が無ければ何も捨てず終了コード 1" "1:1" "$(
    cd "${repo}"
    PATH="${tmp}/no-gomi" "${bin}" keep.txt 2>/dev/null || echo -n "$?"
    echo ":$([[ -e keep.txt ]] && echo 1 || echo 0)"
  )"
}

main() {
  set -euo pipefail
  local pass=0 fail=0 tmp bin repo
  bin="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/trash"
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # local 変数なので定義時に展開する
  trap "rm -rf '${tmp}'" EXIT
  # lint-ignore: uppercase gomi と git が読む環境変数
  export HOME="${tmp}/home"
  # lint-ignore: uppercase gomi が読む環境変数
  export XDG_DATA_HOME="${HOME}/.local/share" XDG_CONFIG_HOME="${HOME}/.config" XDG_CACHE_HOME="${HOME}/.cache"
  repo="${HOME}/src/app"
  test_inside_repo
  test_inside_linked_worktree
  test_restore_option
  test_outside_repo
  test_no_gomi
  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
