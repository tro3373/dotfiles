#!/usr/bin/env bash

# bin/tomd のユニットテスト (git と bunx を fake に差し替え)。
#
# bunx は spec ごとに cache を持ち、同じ spec では取り直さない。
# 担保したいのは、mdl の main の commit を spec に付けて bunx を呼ぶこと。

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
  tmproot=$(mktemp -d)
  fakebin="${tmproot}/bin"
  mkdir -p "${fakebin}"
  cat >"${fakebin}/git" <<'EOS'
#!/usr/bin/env bash
[[ ${fake_git_rc} != 0 ]] && exit "${fake_git_rc}"
printf '%s' "${fake_git_out}"
EOS
  cat >"${fakebin}/bunx" <<'EOS'
#!/usr/bin/env bash
echo "bunx $*"
EOS
  chmod +x "${fakebin}/git" "${fakebin}/bunx"
}

# fake の git ls-remote の出力と終了コードを渡し、tomd に URL を 1 つ渡す
run() {
  fake_git_out="$1" fake_git_rc="$2" PATH="${fakebin}:${PATH}" "${tomd_bin}" https://example.com 2>&1
}

main() {
  local script_dir tomd_bin
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  tomd_bin=$(cd "${script_dir}/.." && pwd)/tomd
  pass=0
  fail=0
  setup
  trap 'rm -rf "${tmproot}"' EXIT
  export fake_git_out fake_git_rc

  check "main の commit を spec に付ける" \
    "bunx -y github:tro3373/mdl#529aeaa3d6f53dc72a962adb6cb3065bca7ad59d --fallback playwright https://example.com" \
    "$(run $'529aeaa3d6f53dc72a962adb6cb3065bca7ad59d\trefs/heads/main\n' 0)"
  check "ls-remote が失敗したら commit なしの spec で呼ぶ" \
    "bunx -y github:tro3373/mdl --fallback playwright https://example.com" \
    "$(run '' 128)"
  check "ls-remote の出力が空なら commit なしの spec で呼ぶ" \
    "bunx -y github:tro3373/mdl --fallback playwright https://example.com" \
    "$(run '' 0)"

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  ((fail == 0))
}

main "$@"
