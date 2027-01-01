#!/usr/bin/env bash

# bin/update のユニットテスト (OS の判定と各更新コマンドを fake に差し替え、dry-run で流す)。

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) && readonly script_dir
bin_dir=$(cd "${script_dir}/.." && pwd) && readonly bin_dir

write_fake() {
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"${fakebin}/$1"
  chmod +x "${fakebin}/$1"
}

main() {
  fakebin=$(mktemp -d)
  trap 'rm -rf "${fakebin}"' EXIT
  write_fake os "[[ -z \$1 ]] && echo arch"
  write_fake yay ':'
  write_fake ilog 'echo "$*"'
  write_fake ink 'cat'
  write_fake update-aur 'exit 1'
  local out status=0
  out=$(PATH="${fakebin}:${bin_dir}:/usr/bin" "${bin_dir}/update" 2>&1) || status=$?
  if [[ ${status} -ne 0 || ${out} != *"AUR packages were not updated"* || ${out} != *update_llms* ]]; then
    printf 'FAIL - update-aur が失敗しても残りの更新を続ける (status: %s)\n%s\n' "${status}" "${out}"
    exit 1
  fi
  echo "ok   - update-aur が失敗しても残りの更新を続ける"
}
main "$@"
