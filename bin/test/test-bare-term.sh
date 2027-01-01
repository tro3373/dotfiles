#!/usr/bin/env bash

# bin/bare-term のテスト。osascript と ghostty を、受け取った引数と環境を書き出す偽物に差し替える。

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

write_stubs() {
  mkdir -p "${tmp}/bin"
  cat >"${tmp}/bin/ghostty" <<'EOS'
#!/usr/bin/env bash
{ echo "NO_TMUX=${NO_TMUX:-} TMUX=${TMUX:-}"; printf '%s\n' "$@"; } >"${OUT}.part"
mv "${OUT}.part" "${OUT}"
EOS
  cat >"${tmp}/bin/osascript" <<'EOS'
#!/usr/bin/env bash
{ printf '%s\n' "$@"; grep -o 'NO_TMUX=1'; } >"${OUT}"
EOS
  chmod +x "${tmp}/bin/ghostty" "${tmp}/bin/osascript"
}

run() {
  local os="$1" deadline=$((SECONDS + 10))
  shift
  mv -f "${tmp}/out" "${tmp}/out.prev" 2>/dev/null || true
  (cd "${tmp}/work" && PATH="${tmp}/bin:${PATH}" OUT="${tmp}/out" OSTYPE="${os}" TMUX=dummy "${target}" "$@")
  until [[ -e ${tmp}/out ]] || ((SECONDS >= deadline)); do command sleep 0.1; done
  cat "${tmp}/out"
}

# 00.tmux.zsh を、tmux を呼ばれたら印を出す偽物と一緒に読む
zsh_starts_tmux() {
  env -u TMUX -u HERDR_ENV -u VSCODE_INJECTION HOME="${tmp}/home" "$@" zsh -fc '
    PS1=x
    has() { true; }
    log() { :; }
    tmux() { [[ $1 == new-session ]] && echo started; return 1; }
    source "$0"
  ' "${tmux_zsh}"
}

main() {
  set -euo pipefail
  local root target tmux_zsh rc=0 work
  root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
  target=${root}/bin/bare-term
  tmux_zsh=${root}/apps/zsh/.zsh/00.tmux.zsh
  pass=0
  fail=0
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "trash '${tmp}'" EXIT
  mkdir -p "${tmp}/work" "${tmp}/home"
  touch "${tmp}/home/.tmux_enabled"
  work=$(cd "${tmp}/work" && pwd)
  write_stubs

  check "linux: NO_TMUX を渡し TMUX を外して今のディレクトリで開く" \
    $'NO_TMUX=1 TMUX=\n--gtk-single-instance=false\n--working-directory='"${work}" "$(run linux-gnu)"
  check "linux: コマンドの後に shell へ残る" \
    $'NO_TMUX=1 TMUX=\n--gtk-single-instance=false\n--working-directory='"${work}"$'\n-e\nzsh\n-lic\nssh host ; exec zsh -l' \
    "$(run linux-gnu ssh host)"
  check "mac: 引数なしは command を空で渡す" "-|${work}||NO_TMUX=1|" "$(run darwin25 | tr '\n' '|')"
  check "mac: 空白を含む引数を 1 語のまま渡す" "a b" \
    "$(
      eval "set -- $(run darwin25 echo 'a b' | sed -n 3p)"
      eval "set -- ${3%;*}"
      echo "$2"
    )"
  check "NO_TMUX があれば zsh は tmux を起動しない" "" "$(zsh_starts_tmux NO_TMUX=1)"
  check "NO_TMUX が無ければ zsh は tmux を起動する" "started" "$(zsh_starts_tmux)"
  "${target}" --unknown >/dev/null 2>&1 || rc=$?
  check "未知のオプションは exit 2" 2 "${rc}"

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
