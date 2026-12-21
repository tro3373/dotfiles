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

# repo を作り、age 日前に読み込んだ nix-direnv の GC root を置く
make_repo() {
  local name="$1" age="$2" layout="${tmp}/repos/$1/.direnv" file
  mkdir -p "${layout}/flake-inputs" "${layout}/bin"
  touch "${layout}/bin/nix-direnv-reload" "${layout}/flake-profile-abc.rc"
  ln -s /nix/store/env "${layout}/flake-profile-abc"
  ln -s /nix/store/src "${layout}/flake-inputs/src-source"
  for file in "${layout}/flake-profile-abc" "${layout}/flake-profile-abc.rc" "${layout}/flake-inputs/src-source"; do
    touch -h -d "${age} days ago" "${file}"
  done
  ln -s "${layout}/flake-profile-abc" "${gcroots}/${name}-profile"
  ln -s "${layout}/flake-inputs/src-source" "${gcroots}/${name}-input"
}

write_fixture() {
  rm -rf "${tmp}/repos" "${gcroots}"
  mkdir -p "${gcroots}" "${tmp}/repos"
  make_repo old 20
  make_repo mid 10
  make_repo new 1
  ln -s "${tmp}/repos/gone/.direnv/flake-profile-abc" "${gcroots}/gone-profile"
  ln -s "${tmp}/home/profile-1-link" "${gcroots}/home-profile"
  : >"${tmp}/gc.log"
}

install_fake_gc() {
  mkdir -p "${tmp}/bin"
  cat >"${tmp}/bin/nix-collect-garbage" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"${GC_LOG}"
EOF
  chmod +x "${tmp}/bin/nix-collect-garbage"
}

# 残っている GC root の元を、repo ごとに出す
remaining() {
  (cd "${tmp}/repos" && find . -mindepth 3 \( -type l -o -name '*.rc' \) | sort | paste -sd ' ')
}

test_default() {
  write_fixture
  local out
  out=$("${bin}")
  check "既定: 14 日読み込んでいない repo の profile と flake-inputs だけ消す" \
    "./mid/.direnv/flake-inputs/src-source ./mid/.direnv/flake-profile-abc ./mid/.direnv/flake-profile-abc.rc ./new/.direnv/flake-inputs/src-source ./new/.direnv/flake-profile-abc ./new/.direnv/flake-profile-abc.rc" \
    "$(remaining)"
  check "消した repo を出す" "==> prune ${tmp}/repos/old" "${out}"
  check "nix-direnv の他の file は残す" "nix-direnv-reload" "$(ls "${tmp}/repos/old/.direnv/bin")"
  check "消した後に nix-collect-garbage -d を 1 回呼ぶ" "-d" "$(cat "${tmp}/gc.log")"
}

test_days() {
  write_fixture
  "${bin}" 5 >/dev/null
  check "days 指定: その日数で切る" \
    "./new/.direnv/flake-inputs/src-source ./new/.direnv/flake-profile-abc ./new/.direnv/flake-profile-abc.rc" \
    "$(remaining)"
}

test_no_roots() {
  write_fixture
  rm -rf "${gcroots}"
  check "GC root の directory が無くても GC は走る" "0:-d" "$(
    "${bin}" >/dev/null
    echo "$?:$(cat "${tmp}/gc.log")"
  )"
}

test_bad_arg() {
  write_fixture
  check "数でない引数は rc 2 で、何も消さず GC もしない" "2::9" "$(
    "${bin}" abc >/dev/null 2>&1
    echo "$?:$(cat "${tmp}/gc.log"):$(remaining | wc -w)"
  )"
}

test_find_fails() {
  write_fixture
  mkdir -p "${tmp}/badbin"
  printf '#!/usr/bin/env bash\nexit 1\n' >"${tmp}/badbin/find"
  chmod +x "${tmp}/badbin/find"
  local rc=0
  PATH="${tmp}/badbin:${PATH}" "${bin}" >/dev/null 2>&1 || rc=$?
  check "find が失敗したら rc 1 で、何も消さず GC もしない" "1::9" "${rc}:$(cat "${tmp}/gc.log"):$(remaining | wc -w)"
}

main() {
  set -euo pipefail
  local pass=0 fail=0 tmp bin gcroots
  bin="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/nix-clean"
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # local 変数なので定義時に展開する
  trap "rm -rf '${tmp}'" EXIT
  gcroots="${tmp}/state/gcroots/auto"
  install_fake_gc
  # lint-ignore: uppercase nix と偽の nix-collect-garbage が読む環境変数
  export NIX_STATE_DIR="${tmp}/state" GC_LOG="${tmp}/gc.log"
  # lint-ignore: uppercase PATH は環境変数
  PATH="${tmp}/bin:${PATH}"
  test_default
  test_days
  test_no_roots
  test_bad_arg
  test_find_fails
  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
