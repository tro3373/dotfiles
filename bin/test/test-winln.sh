#!/usr/bin/env bash

# bin/winln のユニットテスト (only / os / cygpath / powershell.exe を fake に差し替え)。
#
# 担保したいのは、どの dst に shortcut を作るか。
# powershell.exe の最後の引数 (dst の Windows パス) で見る。

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
winln_bin=$(cd "${script_dir}/.." && pwd)/winln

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
  local name="$1" body="$2"
  printf '#!/usr/bin/env bash\n%s\n' "${body}" >"${fakebin}/${name}"
  chmod +x "${fakebin}/${name}"
}

# shellcheck disable=SC2016 # fake の本体は fake を動かす時に展開する
setup() {
  tmproot=$(mktemp -d)
  fakebin="${tmproot}/bin"
  calls_log="${tmproot}/calls.log"
  work="${tmproot}/work"
  export calls_log
  mkdir -p "${fakebin}" "${work}/dir" "${work}/win"
  touch "${work}/src.exe" "${work}/my app.exe" "${work}/exists.lnk"
  make_fake only 'exit 0'
  make_fake os 'exit 1'
  make_fake cygpath 'printf "W:%s\n" "$(realpath -m "$2")"'
  make_fake powershell.exe 'printf "%s\n" "${@: -1}" >>"${calls_log}"'
}

# winln を work で動かし、作った dst の一覧を返す
run() {
  : >"${calls_log}"
  (cd "${work}" && WINHOME="${work}/win" PATH="${fakebin}:${PATH}" "${winln_bin}" "$@" >/dev/null 2>&1)
  cat "${calls_log}"
}

main() {
  pass=0
  fail=0
  setup
  trap 'rm -rf "${tmproot}"' EXIT
  local startup="${work}/win/AppData/Roaming/Microsoft/Windows/Start Menu/Programs/Startup"

  check "dst 無し: カレントに <src>.lnk" "W:${work}\\src.exe.lnk" "$(run src.exe)"
  check "dst がファイル名: そのパス" "W:${work}\\a.lnk" "$(run src.exe a.lnk)"
  check "dst がディレクトリ: <dst>/<src>.lnk" "W:${work}/dir\\src.exe.lnk" "$(run src.exe dir)"
  check "空白を含む src と dst" "W:${work}\\my app.lnk" "$(run 'my app.exe' 'my app.lnk')"
  check "dst が既にある: 作らない" "" "$(run src.exe exists.lnk)"
  check "-s: startup に <src>.lnk" "W:${startup}\\src.exe.lnk" "$(run -s src.exe)"
  check "-s と dst: 両方に作る" "W:${startup}\\src.exe.lnk
W:${work}\\a.lnk" "$(run -s src.exe a.lnk)"

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  ((fail == 0))
}
main "$@"
