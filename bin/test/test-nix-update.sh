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

# nix と home-manager の代わりに、受けた引数を 1 行で記録する。
write_fake_bins() {
  mkdir -p "${tmproot}/bin"
  local name
  for name in nix home-manager; do
    cat >"${tmproot}/bin/${name}" <<EOF
#!/usr/bin/env bash
echo "${name} \$*" >>"${tmproot}/calls"
EOF
    chmod +x "${tmproot}/bin/${name}"
  done
}

# $1 を cwd にして nix-update を実行し、記録された呼び出しを calls に入れる。
run_nix_update() {
  local cwd="$1"
  shift
  : >"${tmproot}/calls"
  (cd "${cwd}" && PATH="${tmproot}/bin:${PATH}" "${nix_update}" "$@") >/dev/null 2>&1
  status=$?
  calls=$(cat "${tmproot}/calls")
}

# 1. flake.nix の下では、その flake の lock だけを更新する。
test_repo_flake() {
  run_nix_update "${tmproot}/repo/sub/dir"
  check 'repo: updates the nearest flake only' "nix flake update --flake ${tmproot}/repo" "${calls}"
}

# 2. 引数は input 名として渡す。
test_inputs() {
  run_nix_update "${tmproot}/repo" nixpkgs foo
  check 'inputs: passed through' "nix flake update --flake ${tmproot}/repo nixpkgs foo" "${calls}"
}

# 3. flake.nix が上に無ければ、home-manager の flake を更新して switch する。
test_global() {
  run_nix_update "${tmproot}/plain"
  check 'global: updates home-manager flake and switches' "${home_calls}" "${calls}"
}

# 4. -g は、別の flake.nix の下でも home-manager の flake を更新する。
test_global_flag() {
  run_nix_update "${tmproot}/repo" -g
  check '-g: updates home-manager flake under another flake' "${home_calls}" "${calls}"
}

# 5. home-manager の flake の中で打っても switch する。
test_in_home_flake() {
  run_nix_update "${home_flake}"
  check 'home flake dir: switches too' "${home_calls}" "${calls}"
}

# 6. 知らない option は、何も実行せずに失敗する。
test_unknown_option() {
  run_nix_update "${tmproot}/repo" -x
  check 'unknown option: fails' '1' "${status}"
  check 'unknown option: runs nothing' '' "${calls}"
}

# 7. lock の更新が失敗したら switch しない。
test_update_failure() {
  printf '#!/usr/bin/env bash\necho "nix $*" >>"%s"\nexit 1\n' "${tmproot}/calls" >"${tmproot}/bin/nix"
  run_nix_update "${tmproot}/plain"
  check 'update failure: no switch' "nix flake update --flake ${home_flake}" "${calls}"
  check 'update failure: fails' '1' "${status}"
  write_fake_bins
}

main() {
  set -uo pipefail
  local here
  here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  nix_update="${here}/../nix-update"
  home_flake=$(cd "${here}/../../apps/home-manager" && pwd)
  home_calls="nix flake update --flake ${home_flake}
home-manager switch --impure -b bak --flake ${home_flake}#default"
  tmproot=$(mktemp -d)
  trap 'rm -rf "${tmproot}"' EXIT
  local pass=0 fail=0
  mkdir -p "${tmproot}/repo/sub/dir" "${tmproot}/plain"
  : >"${tmproot}/repo/flake.nix"
  write_fake_bins

  test_repo_flake
  test_inputs
  test_global
  test_global_flag
  test_in_home_flake
  test_unknown_option
  test_update_failure

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
