#!/usr/bin/env bash

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) && readonly script_dir
target="${TARGET:-$(dirname "${script_dir}")/aws_ssm_session_tunnel}" && readonly target
readonly key_opts=(-oUserKnownHostsFile=/dev/null -oStrictHostKeyChecking=no -oServerAliveInterval=30)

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

write_fake() {
  cat >"${tmp}/bin/$1"
  chmod +x "${tmp}/bin/$1"
}

install_fakes() {
  local cmd
  mkdir -p "${tmp}/bin" "${tmp}/home/.ssh"
  for cmd in bash env basename dirname realpath cat cut date awk grep head tail timeout touch tty; do
    ln -s "$(command -v "${cmd}")" "${tmp}/bin/${cmd}"
  done
  ln -s "$(command -v sleep)" "${tmp}/bin/real-sleep"
  write_fake sleep <<<$'#!/usr/bin/env bash\nreal-sleep 0.05'
  write_fake ink <<<$'#!/usr/bin/env bash\ncat >&2'
  write_fake session-manager-plugin <<<$'#!/usr/bin/env bash'
  write_fake ssh <<<$'#!/usr/bin/env bash\nprintf -v line "<%s>" "$@"\necho "${line}" >>"${CALLS}/ssh"'
  write_fake aws <<<$'#!/usr/bin/env bash\nprintf "<%s>" "$@" >"${CALLS}/aws"\n((${AWS_RC:-0})) && exit "${AWS_RC}"\ntouch "${CALLS}/session"'
  write_fake netstat <<'FAKE'
#!/usr/bin/env bash
[[ -n ${USED_PORT:-} ]] && echo "tcp 0 0 0.0.0.0:${USED_PORT} 0.0.0.0:* LISTEN"
[[ -e ${CALLS}/session ]] && echo "tcp 0 0 127.0.0.1:${SSM_PORT} 0.0.0.0:* LISTEN"
exit 0
FAKE
  cat >"${tmp}/home/.ssh/config" <<'CONF'
Host noport
  HostName localhost
Host bastion
  User user_name
  HostName localhost
  Port 10022
CONF
  touch "${tmp}/my key.pem"
}

install_fake_aws_vault() {
  write_fake aws-vault <<<$'#!/usr/bin/env bash\necho "$1 $2 $3" >"${CALLS}/aws-vault"\nshift 3\nexec "$@"'
}

install_fake_gost() {
  write_fake gost <<<$'#!/usr/bin/env bash'
  write_fake sudo <<<$'#!/usr/bin/env bash\nreal-sleep 0.3'
}

run_target() {
  rm -rf "${tmp}/calls"
  mkdir -p "${tmp}/calls"
  rc=0
  env -i HOME="${tmp}/home" PATH="${tmp}/bin" CALLS="${tmp}/calls" \
    SSM_PORT="${ssm_port}" USED_PORT="${used_port}" AWS_RC="${aws_rc:-0}" \
    timeout 10 bash "${target}" "$@" >"${tmp}/out" 2>&1 </dev/null || rc=$?
}

called() { cat "${tmp}/calls/$1" 2>/dev/null || true; }
args_of() { printf '<%s>' "$@"; }
aws_args() {
  args_of "$@" --region ap-northeast-1 ssm start-session --target i-1 \
    --document-name AWS-StartPortForwardingSession \
    --parameters "{\"portNumber\":[\"22\"],\"localPortNumber\":[\"${ssm_port}\"]}"
}

test_ssh_config() {
  local ssm_port=10022 used_port=
  run_target -p prof -i i-1 -r bastion -m mysql -d db.example
  check 'ssh config: DB へ remote の名前で転送する' \
    "$(args_of -g -N -L 3306:db.example:3306 bastion)" "$(called ssh)"
  check 'ssh config: --profile と値を別の引数で渡す' "$(aws_args --profile prof)" "$(called aws)"

  run_target -i i-1 -r bastion -m mongo
  check 'ssh config: -d を省くと踏み台の localhost へ転送する' \
    "$(args_of -g -N -L 27017:localhost:27017 bastion)" "$(called ssh)"
  check 'ssh config: -p を省くと --profile を渡さない' "$(aws_args)" "$(called aws)"

  used_port=3306
  run_target -i i-1 -r bastion -m mysql
  check '手元の port が使用中なら次の番号を使う' \
    "$(args_of -g -N -L 3307:localhost:3306 bastion)" "$(called ssh)"

  used_port=33060
  run_target -i i-1 -r bastion -m mysql
  check '前方が同じだけの番号は使用中とみなさない' \
    "$(args_of -g -N -L 3306:localhost:3306 bastion)" "$(called ssh)"

  used_port=
  run_target -i i-1 -r bastion
  check '-m を省くと session だけ張る' '' "$(called ssh)"
  check '-m を省いても session は始まる' "$(aws_args)" "$(called aws)"
}

test_key() {
  local ssm_port=2222 used_port=
  run_target -i i-1 -k "${tmp}/my key.pem" -m mysql -d db.example
  check 'key: ssh config を使わずに DB へ転送する' \
    "$(args_of -g -N -L 3306:db.example:3306 ssm-user@localhost -p 2222 -i "${tmp}/my key.pem" "${key_opts[@]}")" \
    "$(called ssh)"
  check 'key: session は 2222 へ転送する' "$(aws_args)" "$(called aws)"
}

test_http() {
  local ssm_port=2222 used_port=
  local dest=(ssm-user@localhost -p 2222 -i "${tmp}/my key.pem" "${key_opts[@]}")
  run_target -i i-1 -k "${tmp}/my key.pem" -m http
  check 'http: gost が無ければ session を始めない' '1:' "${rc}:$(called aws)"

  install_fake_gost
  run_target -i i-1 -k "${tmp}/my key.pem" -m http
  check 'http: key でも 80 と 443 を転送する' \
    "$(
      args_of -g -N -C -L 1443:localhost:443 "${dest[@]}"
      echo
      args_of -g -N -C -L 18080:localhost:80 "${dest[@]}"
    )" "$(called ssh | sort)"
}

test_session_failure() {
  local ssm_port=2222 used_port='' aws_rc=254 mode
  for mode in mysql http; do
    run_target -i i-1 -k "${tmp}/my key.pem" -m "${mode}"
    check "session の失敗: ${mode} の転送を待たずに同じ終了コードで終わる" '254:' "${rc}:$(called ssh)"
  done
  run_target -i i-1 -k "${tmp}/my key.pem"
  check 'session の失敗: -m が無くても終了コードを返す' '254' "${rc}"
}

test_aws_vault() {
  local ssm_port=2222 used_port=
  install_fake_aws_vault
  run_target -p prof -i i-1 -k "${tmp}/my key.pem"
  check 'aws-vault: profile は aws-vault に渡す' 'exec prof --' "$(called aws-vault)"
  check 'aws-vault: aws に空の引数を渡さない' "$(aws_args)" "$(called aws)"
  run_target -i i-1 -k "${tmp}/my key.pem"
  check 'aws-vault: -p が無ければ使わない' ":$(aws_args)" "$(called aws-vault):$(called aws)"
}

check_rejected() {
  local desc="$1" expected_rc="$2"
  shift 2
  run_target "$@"
  check "${desc}" "${expected_rc}:" "${rc}:$(called aws)"
}

test_rejects() {
  local ssm_port=2222 used_port=
  check_rejected 'ec2 id が無い' 2 -k "${tmp}/my key.pem" -m mysql
  check_rejected '-r も -k も無い' 2 -i i-1 -m mysql
  check_rejected '-r と -k の両方' 2 -i i-1 -r bastion -k "${tmp}/my key.pem"
  check_rejected '未知の mode' 2 -i i-1 -k "${tmp}/my key.pem" -m redis
  check_rejected '未知の option' 2 -i i-1 -k "${tmp}/my key.pem" --typo
  check_rejected '空の引数' 2 -i i-1 -k "${tmp}/my key.pem" '' -m mysql
  check_rejected '値が空の -d' 2 -i i-1 -k "${tmp}/my key.pem" -m mysql -d ''
  check_rejected '値が無い末尾の -d' 2 -i i-1 -k "${tmp}/my key.pem" -m mysql -d
  check_rejected '値が空の -p' 2 -i i-1 -k "${tmp}/my key.pem" -p ''
  check_rejected '-m の無い -d' 2 -i i-1 -k "${tmp}/my key.pem" -d db.example
  check_rejected 'http での -d' 2 -i i-1 -k "${tmp}/my key.pem" -m http -d db.example
  check_rejected 'key の file が無い' 1 -i i-1 -k "${tmp}/none.pem"
  check_rejected 'ssh config に無い remote' 1 -i i-1 -r unknown
  check_rejected 'ssh config の host に Port が無い' 1 -i i-1 -r noport
  used_port=2222
  check_rejected 'session の port が使用中' 1 -i i-1 -k "${tmp}/my key.pem"
}

main() {
  set -euo pipefail
  local pass=0 fail=0 rc=0
  tmp=$(mktemp -d)
  trap 'rm -rf "${tmp}"' EXIT
  install_fakes
  test_ssh_config
  test_key
  test_http
  test_session_failure
  test_aws_vault
  test_rejects
  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
