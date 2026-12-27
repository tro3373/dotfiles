#!/usr/bin/env bash

# bin/x のユニットテスト (twty / go / nvim を fake に差し替え、実際には投稿しない)。
#
# 担保したいのは、自分のキーが設定されるまで twty を呼ばないこと、
# 選んでいないアカウントで投稿しないこと、
# 設定の編集やアカウントの選択を挟んでも stdin の本文が twty に届くこと。

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
x_bin=$(cd "${script_dir}/.." && pwd)/x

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

make_fakes() {
  cat >"${case_dir}/twty" <<'EOF'
#!/usr/bin/env bash
echo "twty [$2] $3 $4 <$(cat)" >>"${case_dir}/calls.log"
EOF
  cat >"${case_dir}/bin/go" <<'EOF'
#!/usr/bin/env bash
echo "go $*" >>"${case_dir}/calls.log"
cp "${case_dir}/twty" "${case_dir}/bin/twty"
EOF
  cat >"${case_dir}/bin/nvim" <<'EOF'
#!/usr/bin/env bash
echo "nvim" >>"${case_dir}/calls.log"
cp "$1" "${case_dir}/opened.json"
[[ -z ${edit:-} ]] && exit 0
echo '{"client_id":"id","client_secret":"sec"}' >"$1"
EOF
  cat >"${case_dir}/bin/fzf" <<'EOF'
#!/usr/bin/env bash
echo "fzf <$(tr '\n' ' ')" >>"${case_dir}/calls.log"
[[ -z ${pick:-} ]] && exit 130
echo "${pick}"
EOF
  chmod +x "${case_dir}/twty" "${case_dir}"/bin/{go,nvim,fzf}
}

# twty は未インストール、設定ファイルは無しの環境を作る
new_case() {
  local name
  case_dir=$(mktemp -d "${tmproot}/case.XXXXXX")
  export case_dir
  settings="${case_dir}/home/.config/twty/settings.json"
  mkdir -p "${case_dir}/bin" "${case_dir}/sys" "${case_dir}/home"
  for name in bash env basename dirname realpath cat cp grep mkdir jq tr; do
    ln -s "$(type -P "${name}")" "${case_dir}/sys/${name}"
  done
  make_fakes
}

install_fake_twty() { cp "${case_dir}/twty" "${case_dir}/bin/twty"; }

write_settings() {
  mkdir -p "$(dirname "${settings}")"
  echo "$1" >"${settings}"
}

add_account() {
  echo '{"client_id":"id","client_secret":"sec","token":{"access_token":"t"}}' \
    >"${settings%.json}-$1.json"
}

# $1: 確認への答え。残り: x の引数。呼ばれたコマンドと終了コードを返す
run() {
  local rc=0 answer="$1"
  shift
  : >"${case_dir}/calls.log"
  echo "${answer}" >"${case_dir}/tty"
  echo hogehoge | env -u TWTY_ACCOUNT "${run_env[@]}" HOME="${case_dir}/home" X_TTY="${case_dir}/tty" \
    PATH="${case_dir}/bin:${case_dir}/sys" "${x_bin}" "$@" >&/dev/null || rc=$?
  cat "${case_dir}/calls.log"
  echo "rc=${rc}"
}

main() {
  pass=0
  fail=0
  tmproot=$(mktemp -d)
  local posted="twty [] -ff - <hogehoge" exists=no run_env=()
  local posted_work="twty [work] -ff - <hogehoge" ok_settings='{"client_id":"id","client_secret":"sec","token":{"access_token":"t"}}'

  new_case
  install_fake_twty
  write_settings '{"client_id":"id","client_secret":"sec"}'
  check "設定済み: stdin を投稿する" "${posted}"$'\nrc=0' "$(run n)"

  new_case
  write_settings '{"client_id":"id","client_secret":"sec"}'
  check "twty が無い: go install してから投稿する" \
    $'go install github.com/mattn/twty@latest\n'"${posted}"$'\nrc=0' "$(run n)"

  new_case
  install_fake_twty
  check "設定が無い + n: 投稿しない" "rc=1" "$(run n)"
  if [[ -e ${settings} ]]; then exists=yes; fi
  check "設定が無い + n: 設定ファイルを作らない" "no" "${exists}"

  new_case
  install_fake_twty
  check "設定が無い + y + 編集: 本文を保ったまま投稿する" \
    $'nvim\n'"${posted}"$'\nrc=0' "$(edit=1 && export edit && run y)"
  check "nvim で開いた時の既定値" \
    $'{\n  "client_id": "自分の Client ID",\n  "client_secret": "自分の Client Secret"\n}' \
    "$(cat "${case_dir}/opened.json")"

  new_case
  install_fake_twty
  check "設定が無い + y + 編集せず閉じる: 投稿しない" $'nvim\nrc=1' "$(run y)"
  check "作った設定ファイルは本人だけが読める" "" "$(find "${settings}" -perm /077)"
  check "既定値が残っている: 次の実行でも投稿しない" "rc=1" "$(run n)"

  new_case
  install_fake_twty
  write_settings '{"client_id":"id","client_secret":"自分の Client Secret"}'
  check "片方だけ既定値: 投稿しない" "rc=1" "$(run n)"

  new_case
  install_fake_twty
  write_settings "${ok_settings}"
  check "未登録の -a + n: 投稿しない" "rc=1" "$(run n -a work)"
  check "未登録の -a + y: default のキーで登録して投稿する" "${posted_work}"$'\nrc=0' "$(run y -a work)"
  check "登録で写すのはキーだけ (token は写さない)" '{"client_id":"id","client_secret":"sec"}' \
    "$(jq -c . "${settings%.json}-work.json")"
  check "登録したファイルは本人だけが読める" "" "$(find "${settings%.json}-work.json" -perm /077)"

  new_case
  install_fake_twty
  write_settings "${ok_settings}"
  add_account work
  check "2 つ以上: fzf で選んだアカウントで投稿する" \
    $'fzf <default work \n'"${posted_work}"$'\nrc=0' "$(export pick=work && run n)"
  check "2 つ以上: default を選ぶ" \
    $'fzf <default work \n'"${posted}"$'\nrc=0' "$(export pick=default && run n)"
  check "2 つ以上: 選ばずに抜けたら投稿しない" $'fzf <default work \nrc=1' "$(run n)"
  check "-a: fzf を出さない" "${posted_work}"$'\nrc=0' "$(run n -a work)"
  check "-a default" "${posted}"$'\nrc=0' "$(run n -a default)"
  run_env=(TWTY_ACCOUNT=work)
  check "TWTY_ACCOUNT: fzf を出さない" "${posted_work}"$'\nrc=0' "$(run n)"
  check "-a は TWTY_ACCOUNT より優先" "${posted}"$'\nrc=0' "$(run n -a default)"
  run_env=()
  check "使えない名前" "rc=2" "$(run n -a '../x')"
  check "-a の値が無い" "rc=2" "$(run n -a)"

  new_case
  install_fake_twty
  mkdir -p "$(dirname "${settings}")"
  add_account work
  check "default が無く 1 つだけ: それで投稿する" "${posted_work}"$'\nrc=0' "$(run n)"

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
