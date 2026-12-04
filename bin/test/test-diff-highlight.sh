#!/usr/bin/env bash

# bin/diff-highlight のユニットテスト。
#
# 担保したいのは、置き場の選び方と、見つからないときに入力をそのまま返すこと。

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

make_fake() {
  local dir="$1/share/git-core/contrib/diff-highlight"
  mkdir -p "${dir}"
  cat >"${dir}/diff-highlight" <<'EOS'
#!/usr/bin/env bash
echo "fake $* <$(cat)"
EOS
  chmod +x "${dir}/diff-highlight"
}

system_has_diff_highlight() {
  local f
  for f in \
    /opt/homebrew/share/git-core/contrib/diff-highlight/diff-highlight \
    /usr/local/share/git-core/contrib/diff-highlight/diff-highlight \
    /usr/share/git/diff-highlight/diff-highlight; do
    if [[ -x ${f} ]]; then
      return 0
    fi
  done
  return 1
}

test_passthrough() {
  if system_has_diff_highlight; then
    printf 'skip - 見つからないときの素通し (この環境には diff-highlight がある)\n'
    return
  fi
  check "見つからなければ入力をそのまま返す" \
    "hello" \
    "$(echo hello | HOMEBREW_PREFIX="${tmproot}/none" "${target}")"
}

main() {
  set -uo pipefail
  local script_dir
  script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  target=$(cd "${script_dir}/.." && pwd)/diff-highlight
  pass=0
  fail=0
  tmproot=$(mktemp -d)
  trap 'rm -rf "${tmproot}"' EXIT

  make_fake "${tmproot}/brew"
  check "HOMEBREW_PREFIX 配下の diff-highlight を引数と stdin ごと実行する" \
    "fake -x <hello" \
    "$(echo hello | HOMEBREW_PREFIX="${tmproot}/brew" "${target}" -x)"
  test_passthrough

  printf '%d passed, %d failed\n' "${pass}" "${fail}"
  ((fail == 0))
}
main "$@"
