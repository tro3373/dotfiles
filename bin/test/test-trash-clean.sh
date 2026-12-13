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

install_fake_fzf() {
  mkdir -p "${tmp}/bin"
  cat >"${tmp}/bin/fzf" <<'EOF'
#!/usr/bin/env bash
header_lines=0
while [[ $# -gt 0 ]]; do
  [[ $1 == --header-lines ]] && header_lines="$2"
  shift
done
input=$(tail -n "+$((header_lines + 1))")
[[ -n ${FZF_LOG:-} ]] && printf '%s\n' "${input}" >"${FZF_LOG}"
selected=$(printf '%s\n' "${input}" | grep -E "${FZF_PICK}")
[[ -z ${selected} ]] && exit 1
printf '%s\n' "${selected}"
EOF
  chmod +x "${tmp}/bin/fzf"
}

backdate_in_repo() {
  local history="${repo}/.trash/history.json" dated
  dated=$(jq --arg name "$1" --arg at "${long_ago}" \
    '.files |= map(if .name == $name then .timestamp = $at else . end)' "${history}")
  printf '%s\n' "${dated}" >"${history}"
}

backdate_outside_repo() {
  sed -i "s/^DeletionDate=.*/DeletionDate=${long_ago%%+*}/" "${XDG_DATA_HOME}/Trash/info/$1.trashinfo"
}

# repo の中と外に、古い物・新しい物・大きい物・gomi の管理外の物・捨てた repo を置く。
# 別の repo には、置き場を .trash に向けていない (strategy が legacy でない) config を置く
build_fixture() {
  rm -rf "${HOME}"
  mkdir -p "${repo}" "${HOME}/docs/gone/.trash"
  git -C "${repo}" init -q
  : >"${HOME}/docs/gone/.trash/.gomi.conf"
  (
    cd "${repo}"
    echo old >old.txt
    echo new >new.txt
    fallocate -l 101M big.bin
    "${trash}" old.txt new.txt big.bin
    mkdir -p .trash/md
    echo note >.trash/md/note.md
  )
  (
    cd "${HOME}/docs"
    echo old >xold.txt
    echo new >xnew.txt
    "${trash}" xold.txt xnew.txt gone
  )
  mkdir -p "${HOME}/src/stale/.trash"
  cp "${HOME}/.config/gomi/config.yaml" "${HOME}/src/stale/.trash/.gomi.conf"
  backdate_in_repo old.txt
  backdate_outside_repo xold.txt
}

clean() {
  "${bin}" "$@" 2>/dev/null
}

offered() {
  FZF_PICK='^$' FZF_LOG="${tmp}/fzf.in" clean "$@" >/dev/null
  cut -f1-3 "${tmp}/fzf.in" | sed "s,${HOME},~,g; s,[0-9a-f-]\{36\},UUID,g; s,/[0-9]\{4\}/[0-9]\{2\}/[0-9]\{2\}/,/DATE/," | tr '\t' ' '
}

displayed() {
  cut -f4 "${tmp}/fzf.in" | sed 's/\x1b\[[0-9]*m//g; s/[0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}/DATE/; s/ [0-9.]*K / nK /' | tr -s ' '
}

# repo の中と外の trash に残っている、捨てた物の名前
remaining() {
  {
    find "${repo}/.trash" -mindepth 5 -maxdepth 5 -printf '%f\n' | sed 's/\.[0-9a-f-]\{36\}$//'
    find "${repo}/.trash" -mindepth 1 -maxdepth 1 -name md -printf '%f\n'
    find "${XDG_DATA_HOME}/Trash/files" -mindepth 1 -maxdepth 1 -printf '%f\n'
  } | sort | paste -sd ' '
}

pick() {
  printf '%s\t%s\t' "$@"
}

test_safe_view() {
  build_fixture
  check "既定: 🟢 だけ。置き場ごとに、古い物をまとめた 1 行を出す。trash の中にある捨てた repo と、.trash に向いていない config は置き場に数えない" \
    "safe old ~/.config/gomi/config.yaml
safe old ~/src/app/.trash/.gomi.conf" "$(offered | sort)"
}

test_all_view() {
  build_fixture
  check "-a: 🟢 の後ろに、新しくて大きい物と gomi の管理外の物を ⚠️ で出す。新しくて小さい物は出ない" \
    "safe old ~/.config/gomi/config.yaml
safe old ~/src/app/.trash/.gomi.conf
risky item ~/src/app/.trash/DATE/UUID/big.bin.UUID
risky stray ~/src/app/.trash/md" "$(offered -a | sort -s -k1,1r)"
  check "表示: 置き場・size・件数か元の path" \
    "⚠️ ❓ ~/src/app nK md (gomi の管理外)
⚠️ 📦 ~/src/app 101.0M ~/src/app/big.bin (DATE に捨てた)
🟢 🗑️ repo の外 nK 1 件・14 日より古い
🟢 🗑️ ~/src/app nK 1 件・14 日より古い" "$(displayed | sed "s,${HOME},~,g" | LC_ALL=C sort)"
}

test_nothing_picked() {
  build_fixture
  check "何も選ばなければ何も消さず正常終了" "0:big.bin gone md new.txt old.txt xnew.txt xold.txt" "$(
    FZF_PICK='^$' clean >/dev/null
    echo "$?:$(remaining)"
  )"
}

test_apply() {
  build_fixture
  check "--apply: 🟢 (古い物) だけを消し、消すものを表示する。空になった directory も消す" \
    "0:2:big.bin gone md new.txt xnew.txt:2" "$(
      local out status=0
      out=$("${bin}" --apply 2>/dev/null </dev/null) || status=$?
      echo "${status}:$(grep -c '🟢' <<<"${out}"):$(remaining):$(find "${repo}/.trash" -mindepth 4 -maxdepth 4 | wc -l)"
    )"
  check "--apply: 🟢 が無ければ消さずに知らせて終了コード 0" "0:1" "$(
    local out status=0
    out=$("${bin}" --apply 2>/dev/null </dev/null) || status=$?
    echo "${status}:$(grep -c '消してよいものは無い' <<<"${out}")"
  )"
}

test_moved_repo() {
  build_fixture
  local moved="${HOME}/src/moved"
  mv "${repo}" "${moved}"
  repo="${moved}"
  check "repo を動かした後も、動かす前に捨てた古い物を数えて消す" \
    "0:safe old ~/src/moved/.trash/.gomi.conf:big.bin gone md new.txt xnew.txt xold.txt" "$(
      local listed status=0
      listed=$(offered | grep moved)
      FZF_PICK="$(pick safe old).*moved" clean >/dev/null || status=$?
      echo "${status}:${listed}:$(remaining)"
    )"
  repo="${HOME}/src/app"
}

test_history_kept() {
  build_fixture
  local history="${repo}/.trash/history.json"
  echo '{"version":1,"files":null}' >"${history}"
  offered >/dev/null
  check "全部消した後の history.json (files が null) を壊さない" '{"version":1,"files":null}' "$(jq -c . "${history}")"
  echo 'broken' >"${history}"
  offered >/dev/null
  check "読めない history.json は上書きしない" "broken" "$(cat "${history}")"
}

test_pick_risky() {
  build_fixture
  check "📦 は y 以外では消さない。gomi の管理外の物は、gomi で同じ .trash に捨て直す" \
    "0:big.bin gone md new.txt old.txt xnew.txt xold.txt:md" "$(
      local status=0
      FZF_PICK="$(pick risky item)|$(pick risky stray)" clean -a </dev/null >/dev/null || status=$?
      echo "${status}:$(remaining):$(jq -r '.files[] | select(.name == "md") | .name' "${repo}/.trash/history.json")"
    )"
  check "捨て直した物は gomi の管理外の候補から消える" \
    "safe old ~/.config/gomi/config.yaml
safe old ~/src/app/.trash/.gomi.conf
risky item ~/src/app/.trash/DATE/UUID/big.bin.UUID" "$(offered -a | sort -s -k1,1r)"
}

test_delete_item() {
  build_fixture
  check "📦 は y で消す。空になった directory と history.json の記録も消す" \
    "0:gone md new.txt old.txt xnew.txt xold.txt:0:new.txt old.txt" "$(
      local status=0
      FZF_PICK="$(pick risky item)" clean -a <<<y >/dev/null || status=$?
      echo "${status}:$(remaining):$(find "${repo}/.trash" -type d -empty | wc -l):$(jq -r '.files[].name' "${repo}/.trash/history.json" | sort | paste -sd ' ')"
    )"
  build_fixture
  (
    cd "${HOME}/docs"
    fallocate -l 101M xbig.bin
    "${trash}" xbig.bin
  )
  check "repo の外の 📦 は、trashinfo ごと消す" \
    "0:big.bin gone md new.txt old.txt xnew.txt xold.txt:0" "$(
      local status=0
      FZF_PICK="$(pick risky item).*Trash/files" clean -a <<<y >/dev/null || status=$?
      echo "${status}:$(remaining):$(find "${XDG_DATA_HOME}/Trash/info" -name 'xbig.bin*' | wc -l)"
    )"
  build_fixture
  local history="${repo}/.trash/history.json" misplaced="${repo}/.trash/md/big.bin" moved
  mv "$(jq -r '.files[] | select(.name == "big.bin") | .to' "${history}")" "${misplaced}"
  moved=$(jq --arg to "${misplaced}" '.files |= map(if .name == "big.bin" then .to = $to else . end)' "${history}")
  printf '%s\n' "${moved}" >"${history}"
  check "gomi の置き方と違う path は、y でも消さずに終了コード 1" "1:1:101M" "$(
    local out status=0
    out=$(FZF_PICK="$(pick risky item)" "${bin}" -a <<<y 2>&1 >/dev/null) || status=$?
    echo "${status}:$(grep -c '置き方と違う' <<<"${out}"):$(du -BM --apparent-size "${misplaced}" | cut -f1)"
  )"
}

test_unknown_option() {
  check "未知のオプションは終了コード 2" "2" "$(
    clean -x >/dev/null || echo "$?"
  )"
}

main() {
  set -euo pipefail
  local pass=0 fail=0 tmp bin trash repo long_ago
  local bin_dir
  bin_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  bin="${bin_dir}/trash-clean"
  trash="${bin_dir}/trash"
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064 # local 変数なので定義時に展開する
  trap "rm -rf '${tmp}'" EXIT
  install_fake_fzf
  # lint-ignore: uppercase gomi と git が読む環境変数
  export HOME="${tmp}/home"
  # lint-ignore: uppercase gomi が読む環境変数
  export XDG_DATA_HOME="${HOME}/.local/share" XDG_CONFIG_HOME="${HOME}/.config" XDG_CACHE_HOME="${HOME}/.cache"
  # lint-ignore: uppercase PATH は環境変数
  PATH="${tmp}/bin:${PATH}"
  repo="${HOME}/src/app"
  long_ago=$(date -d '30 days ago' +%Y-%m-%dT%H:%M:%S+09:00)
  test_safe_view
  test_all_view
  test_nothing_picked
  test_apply
  test_moved_repo
  test_history_kept
  test_pick_risky
  test_delete_item
  test_unknown_option
  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
