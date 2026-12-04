#!/usr/bin/env bash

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

# shellcheck disable=SC2016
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
  make_fake powershell.exe 'printf "%s\n" "${@: -1}" >>"${calls_log}"; printf "%s\n" "$@" >"${calls_log}.argv"'
}

created_dsts() {
  : >"${calls_log}"
  (cd "${work}" && WINHOME="${work}/win" PATH="${fakebin}:${PATH}" "${winln_bin}" "$@" >/dev/null 2>&1)
  cat "${calls_log}"
}

passed_argv() {
  : >"${calls_log}.argv"
  created_dsts "$@" >/dev/null
  cat "${calls_log}.argv"
}

main() {
  pass=0
  fail=0
  setup
  trap 'rm -rf "${tmproot}"' EXIT
  local startup="${work}/win/AppData/Roaming/Microsoft/Windows/Start Menu/Programs/Startup"
  local quicklaunch="${work}/win/AppData/Roaming/Microsoft/Internet Explorer/Quick Launch"

  check "dst 無し: カレントに <src>.lnk" "W:${work}\\src.exe.lnk" "$(created_dsts src.exe)"
  check "dst がファイル名: そのパス" "W:${work}\\a.lnk" "$(created_dsts src.exe a.lnk)"
  check "dst がディレクトリ: <dst>/<src>.lnk" "W:${work}/dir\\src.exe.lnk" "$(created_dsts src.exe dir)"
  check "空白を含む src と dst" "W:${work}\\my app.lnk" "$(created_dsts 'my app.exe' 'my app.lnk')"
  check "dst が既にある: 作らない" "" "$(created_dsts src.exe exists.lnk)"
  check "-s: startup に <src>.lnk" "W:${startup}\\src.exe.lnk" "$(created_dsts -s src.exe)"
  check "-s と dst: 両方に作る" "W:${startup}\\src.exe.lnk
W:${work}\\a.lnk" "$(created_dsts -s src.exe a.lnk)"
  check "-q: quick launch に <src>.lnk" "W:${quicklaunch}\\src.exe.lnk" "$(created_dsts -q src.exe)"
  mkdir -p "${quicklaunch}"
  touch "${quicklaunch}/src.exe.lnk"
  check "-q の先が既にある: カレントにも作らない" "" "$(created_dsts -q src.exe)"
  check "空白を含む src で dst 無し: カレントに <src>.lnk" "W:${work}\\my app.exe.lnk" "$(created_dsts 'my app.exe')"
  check "dst が .lnk で終わらない: .lnk を補う" "W:${work}\\foo.lnk" "$(created_dsts src.exe foo)"
  check "dst が / で終わる無いディレクトリ: <dst>/<src>.lnk" "W:${work}/newdir\\src.exe.lnk" "$(created_dsts src.exe newdir/)"
  check "ps1・src・dst を 1 引数ずつ渡す" "-ExecutionPolicy
RemoteSigned
-File
W:${winln_bin%/*}\\winln.ps1
W:${work}\\my app.exe
W:${work}\\my app.lnk" "$(passed_argv 'my app.exe' 'my app.lnk')"

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  ((fail == 0))
}
main "$@"
