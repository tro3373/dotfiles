#!/usr/bin/env bash

# bin/pr のユニットテスト (実 git 使用)。
# bare の origin を持つ隔離 repo を作り、gh / open は偽物に差し替える。
#
# 検証対象:
#   * --base       : 引数 > $PR_TARGET_BRANCH > origin/develop (あり、かつ develop・main・master 上でない)
#                    > origin の default branch。分岐点は見ない
#   * from         : 省略は今のブランチ。<name> は local を push する。origin/<name> は push しない
#   * 同名         : local が進んでいれば rename し、元のブランチを origin の位置に作り直して PR を出す
#                    push に失敗したら名前を戻す
#   * 確認         : Enter で実行。rename のときは名前を受ける。tty が無ければ -y が要る
#   * title        : -t > commit が 1 件ならその件名 > "Merge <from> to <to>"
#   * body         : -b > "<from> => <to>" の 1 行。-i は空行を挟んで関連 Issue の節を末尾に足す
#   * 末尾改行     : -t・-b の末尾改行は落とす。gh へ渡す body は改行 1 つで終える
#   * 中断         : commit 無し・local が origin より古い・無いブランチ・未知のオプション・PR 作成失敗

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
bin_dir=$(cd "${script_dir}/.." && pwd)

# desc / expected / actual を比較し、main の pass・fail カウンタを更新する。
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

# ${repo} に $1 を書いて件名 $2・本文 $3 で commit する。
commit() {
  echo "$2" >"${repo}/$1"
  git -C "${repo}" add -A
  git -C "${repo}" commit -qm "$2" -m "${3:-}"
}

# 偽コマンド。gh は受けた引数と body を記録し、FAKE_GH_FAIL=1 なら失敗する。
make_fakebin() {
  fakebin="${tmproot}/fakebin"
  mkdir -p "${fakebin}"
  cat >"${fakebin}/gh" <<'EOF'
#!/usr/bin/env bash
if [[ $1 == pr && $2 == create ]]; then
  [[ ${FAKE_GH_FAIL:-0} -eq 1 ]] && exit 1
  printf '%s\n' "$@" >"${FAKE_LOG}/gh_args"
  cat >"${FAKE_LOG}/gh_body"
  exit 0
fi
[[ $1 == pr && $2 == view ]] && echo "https://example.invalid/pr/1"
EOF
  printf '#!/usr/bin/env bash\n' >"${fakebin}/open"
  chmod +x "${fakebin}"/*
}

# ${repo} に origin を付けて A を push する。origin の HEAD は default branch $1。
init_repo() {
  local default_branch="$1"
  origin="${tmproot}/origin.git"
  repo="${tmproot}/repo"
  trash "${origin}" "${repo}" >/dev/null 2>&1
  trash "${tmproot}/gh_args" "${tmproot}/gh_body" >/dev/null 2>&1
  git init -q --bare -b "${default_branch}" "${origin}"
  git init -q -b "${default_branch}" "${repo}"
  git -C "${repo}" config user.email t@t
  git -C "${repo}" config user.name t
  git -C "${repo}" remote add origin "${origin}"
  commit f 'commit A'
  git -C "${repo}" push -q origin "${default_branch}"
}

# origin: main (A) => develop (B C) => origin/feature-a (D)。
# ローカルの作業ブランチは引数で作る。
new_repo() {
  init_repo main
  git -C "${repo}" checkout -q -b develop
  commit f 'commit B'
  commit f 'commit C'
  git -C "${repo}" push -q origin develop
  git -C "${repo}" checkout -q -b feature-a
  commit g 'commit D'
  git -C "${repo}" push -q origin feature-a
  git -C "${repo}" checkout -q develop
}

# develop の無い origin。default branch は $1。
new_repo_without_develop() {
  init_repo "$1"
  git -C "${repo}" checkout -q -b feature-a
  commit g 'commit D'
  git -C "${repo}" push -q origin feature-a
}

# ${repo} で pr を実行する (stdin は tty でない)。stdout だけ返す。
run_pr() {
  (cd "${repo}" && PATH="${fakebin}:${bin_dir}:${PATH}" FAKE_LOG="${tmproot}" \
    "${bin_dir}/pr" "$@" </dev/null 2>/dev/null)
}

# ${repo} で pr を pty 上で実行し、$1 を入力する。画面の出力を返す。
run_pr_tty() {
  local input="$1"
  shift
  (cd "${repo}" && printf '%b' "${input}" | PATH="${fakebin}:${bin_dir}:${PATH}" FAKE_LOG="${tmproot}" \
    script -qec "${bin_dir}/pr $*" /dev/null)
}

# origin / local のブランチ $1 の先頭の件名。
origin_subject() { git -C "${origin}" log -1 --format=%s "$1" 2>/dev/null; }
local_subject() { git -C "${repo}" log -1 --format=%s "refs/heads/$1" 2>/dev/null; }
current_branch() { git -C "${repo}" branch --show-current; }
pr_count() { find "${tmproot}" -maxdepth 1 -name gh_args | wc -l; }
# gh へ渡した option $1 の値。
gh_arg() { grep -A1 -x -- "$1" "${tmproot}/gh_args" | sed -n 2p; }

test_base_feature_from_develop() {
  new_repo
  git -C "${repo}" checkout -q -b feature-b develop
  commit h 'commit E'
  check "develop から切った feature は origin/develop" "origin/develop" "$(run_pr --base)"
}

test_base_stacked_feature() {
  new_repo
  git -C "${repo}" checkout -q -b feature-c feature-a
  commit h 'commit E'
  check "feature-a から切った feature も origin/develop" "origin/develop" "$(run_pr --base)"
}

test_base_on_develop_is_main() {
  new_repo
  commit h 'commit E'
  check "develop 上では origin/main" "origin/main" "$(run_pr --base)"
}

test_base_without_develop() {
  new_repo_without_develop main
  check "origin/develop が無ければ origin/main" "origin/main" "$(run_pr --base)"
}

test_base_default_branch_is_trunk() {
  new_repo_without_develop trunk
  check "default branch が trunk なら origin/trunk" "origin/trunk" "$(run_pr --base)"
}

test_base_env_and_arg() {
  new_repo
  git -C "${repo}" checkout -q -b feature-b develop
  commit h 'commit E'
  check "PR_TARGET_BRANCH を優先" "origin/main" "$(PR_TARGET_BRANCH=origin/main run_pr --base)"
  check "引数を最優先" "origin/feature-a" "$(PR_TARGET_BRANCH=origin/main run_pr --base origin/feature-a)"
}

test_base_on_main_is_default() {
  new_repo
  git -C "${repo}" checkout -q main
  check "main 上では origin/develop があっても default branch" "origin/main" "$(run_pr --base)"
}

test_guard_unknown_option() {
  new_repo
  git -C "${repo}" checkout -q -b feature-b develop
  commit h 'commit E'
  run_pr -c origin/develop >/dev/null
  check "未知のオプションは使い方の誤りで中断" "2" "$?"
  check "未知のオプションは usage を標準エラーに出す" "1" "$(cd "${repo}" && PATH="${fakebin}:${bin_dir}:${PATH}" FAKE_LOG="${tmproot}" "${bin_dir}/pr" -c origin/develop </dev/null 2>&1 >/dev/null | grep -c '^  Usage:')"
  check "未知のオプションでは PR を作らない" "0" "$(find "${tmproot}" -maxdepth 1 -name gh_args | wc -l)"
}

test_rename_default_name() {
  new_repo_without_develop trunk
  git -C "${repo}" checkout -q trunk
  commit h 'commit E'
  run_pr -y >/dev/null
  check "default branch 上で -y なら PR を出す" "0" "$?"
  check "名前の既定は feature/<日時>" "1" "$(current_branch | grep -cE '^feature/[0-9]{8}-[0-9]{6}$')"
  check "rename した名前を head にする" "$(current_branch)" "$(gh_arg --head)"
  check "base は元の名前" "trunk" "$(gh_arg --base)"
  check "origin の元のブランチには push しない" "commit A" "$(origin_subject trunk)"
  check "rename した名前で push する" "commit E" "$(origin_subject "$(current_branch)")"
  check "local の元のブランチは origin の位置に戻る" "commit A" "$(local_subject trunk)"
}

test_rename_typed_name() {
  new_repo
  commit h 'commit E'
  commit h 'commit F'
  local out
  out=$(run_pr_tty 'feature-a\nbad..name\n-x\nfeature/typed\n' develop develop)
  check "打った名前に rename する" "feature/typed" "$(current_branch)"
  check "打った名前が title に入る" "Merge feature/typed to develop" "$(gh_arg --title)"
  check "打った名前が body に入る" "feature/typed => develop" "$(cat "${tmproot}/gh_body")"
  check "既にある名前は聞き直す" "1" "$(grep -c 'Branch already exists: feature-a' <<<"${out}")"
  check "使えない名前は聞き直す" "2" "$(grep -c 'Invalid branch name' <<<"${out}")"
  check "Plan では名前を <branch> で示す" "1" "$(grep -c 'Rename   develop => <branch>' <<<"${out}")"
}

test_rename_empty_name() {
  new_repo
  commit h 'commit E'
  run_pr_tty '\n' develop origin/develop >/dev/null
  check "空なら日時の名前にする" "1" "$(current_branch | grep -cE '^feature/[0-9]{8}-[0-9]{6}$')"
}

test_rename_not_checked_out() {
  new_repo
  commit h 'commit E'
  git -C "${repo}" checkout -q feature-a
  run_pr -y develop develop >/dev/null
  check "今のブランチでない from も rename して PR を出す" "commit E" "$(origin_subject "$(gh_arg --head)")"
  check "今のブランチは変わらない" "feature-a" "$(current_branch)"
}

test_rename_push_failure() {
  new_repo
  commit h 'commit E'
  printf '#!/bin/sh\nexit 1\n' >"${origin}/hooks/pre-receive"
  chmod +x "${origin}/hooks/pre-receive"
  run_pr -y develop develop >/dev/null
  check "push に失敗したら中断" "1" "$?"
  check "push に失敗したら名前を戻す" "develop" "$(current_branch)"
  check "名前を戻しても commit は残る" "commit E" "$(local_subject develop)"
  check "日時の名前のブランチは残らない" "" "$(git -C "${repo}" branch --list 'feature/*')"
  check "upstream も戻る" "origin/develop" "$(git -C "${repo}" rev-parse --abbrev-ref 'develop@{upstream}')"
  check "push に失敗したら PR を作らない" "0" "$(pr_count)"
}

test_same_name_without_commits() {
  new_repo
  run_pr -y develop develop >/dev/null
  check "同名で差が無ければ中断" "1" "$?"
  git -C "${repo}" reset -q --hard HEAD~1
  run_pr -y develop develop >/dev/null
  check "同名で local が古いだけでも中断" "1" "$?"
  check "中断したら rename しない" "develop" "$(current_branch)"
  run_pr -y origin/develop origin/develop >/dev/null
  check "origin どうしの同名も中断" "1" "$?"
}

test_local_from_is_pushed() {
  new_repo
  commit h 'commit E'
  git -C "${repo}" checkout -q feature-a
  run_pr -y develop main >/dev/null
  check "local の from は push する" "commit E" "$(origin_subject develop)"
  check "別名なら rename しない" "develop" "$(gh_arg --head)"
}

test_local_from_behind() {
  new_repo
  git -C "${repo}" reset -q --hard HEAD~1
  run_pr -y develop main >/dev/null
  check "local が origin より古ければ中断" "1" "$?"
  check "古い local では PR を作らない" "0" "$(pr_count)"
}

test_from_not_found() {
  new_repo
  git -C "${repo}" branch -qD feature-a
  run_pr -y feature-a develop >/dev/null
  check "local に無い from は中断" "1" "$?"
  run_pr -y origin/feature-a develop >/dev/null
  check "origin/ を付ければ local に無くても出せる" "0" "$?"
  run_pr -y develop no-such >/dev/null
  check "origin に無い to は中断" "1" "$?"
}

test_confirm_without_tty() {
  new_repo
  commit h 'commit E'
  run_pr develop main >/dev/null
  check "tty も -y も無ければ中断" "1" "$?"
  check "確認で止めたら push しない" "commit C" "$(origin_subject develop)"
}

test_confirm_enter_and_eof() {
  new_repo
  commit h 'commit E'
  run_pr_tty '\004' develop main >/dev/null
  check "入力が閉じたら push しない" "commit C" "$(origin_subject develop)"
  run_pr_tty '\n' develop main >/dev/null
  check "Enter で実行する" "commit E" "$(origin_subject develop)"
  check "Enter で PR を作る" "1" "$(pr_count)"
}

test_generate_remote_from() {
  new_repo
  git -C "${repo}" checkout -q feature-a
  commit g 'commit E'
  git -C "${repo}" checkout -q develop
  run_pr -y origin/feature-a origin/develop >/dev/null
  check "origin/ 付きの from は origin の件名が title" "commit D" "$(gh_arg --title)"
  check "origin/ 付きの from は origin/ を外して head にする" "feature-a" "$(gh_arg --head)"
  check "body に origin/ は付かない" "feature-a => develop" "$(cat "${tmproot}/gh_body")"
  check "origin/ 付きの from は push しない" "commit D" "$(origin_subject feature-a)"
}

# feature-b を develop から切り、commit E (body 付き) を 1 件積む。
setup_one_commit() {
  new_repo
  git -C "${repo}" checkout -q -b feature-b develop
  commit h 'commit E' 'because of reason E'
}

test_generate_one_commit() {
  setup_one_commit
  run_pr -y origin/develop >/dev/null
  check "commit が 1 件なら件名が title" "1" "$(grep -cx 'commit E' "${tmproot}/gh_args")"
  check "body は head => base の 1 行" "feature-b => develop" "$(cat "${tmproot}/gh_body")"
  check "Issue 指定が無ければ関連 Issue は付かない" "0" "$(grep -c '関連Issue' "${tmproot}/gh_body")"
}

test_generate_several_commits() {
  setup_one_commit
  commit i 'commit F'
  run_pr -y origin/develop >/dev/null
  check "commit が複数なら Merge title" "1" "$(grep -cx 'Merge feature-b to develop' "${tmproot}/gh_args")"
  check "commit が複数でも body は head => base の 1 行" "feature-b => develop" "$(cat "${tmproot}/gh_body")"
}

test_generate_issue() {
  setup_one_commit
  run_pr -y -i 12 origin/develop >/dev/null
  check "-i で関連 Issue が付く" "1" "$(grep -cx -- '- #12' "${tmproot}/gh_body")"
  check "-i でも body の 1 行目は head => base" "feature-b => develop" "$(head -n 1 "${tmproot}/gh_body")"
  check "-i は 1 行目の後に空行を挟んで関連 Issue の節を足す" \
    "$(printf 'feature-b => develop\n\n## 関連Issue\n\n- #12')" "$(cat "${tmproot}/gh_body")"
}

test_generate_trailing_newlines() {
  setup_one_commit
  run_pr -y -t $'my title\n\n' -b $'my body\n\n' -i 12 origin/develop >/dev/null
  check "-t の末尾改行は落とす" "--body-file" "$(grep -A1 -x 'my title' "${tmproot}/gh_args" | sed -n 2p)"
  check "-b の末尾改行は落とし、空行 1 つで関連 Issue を足す" \
    "$(printf 'my body\n\n## 関連Issue\n\n- #12')" "$(cat "${tmproot}/gh_body")"
  check "gh へ渡す body は改行 1 つで終える" "5" "$(wc -l <"${tmproot}/gh_body")"
}

test_generate_override() {
  setup_one_commit
  run_pr -y -t 'my title' -b 'my body' -i 12 origin/develop >/dev/null
  check "-t が title になる" "1" "$(grep -cx 'my title' "${tmproot}/gh_args")"
  check "-b が body になる" "1" "$(grep -cx 'my body' "${tmproot}/gh_body")"
  check "-b なら既定の 1 行は付かない" "0" "$(grep -c 'feature-b => develop' "${tmproot}/gh_body")"
  check "-b でも -i は付く" "1" "$(grep -cx -- '- #12' "${tmproot}/gh_body")"
}

test_generate_no_commits() {
  new_repo
  git -C "${repo}" checkout -q -b feature-b develop
  run_pr -y origin/develop >/dev/null
  check "commit が無ければ中断" "1" "$?"
  check "commit が無ければ PR を作らない" "0" "$(find "${tmproot}" -maxdepth 1 -name gh_args | wc -l)"
}

test_create_failure() {
  setup_one_commit
  FAKE_GH_FAIL=1 run_pr -y origin/develop >/dev/null
  check "PR 作成に失敗したら中断" "1" "$?"
}

main() {
  pass=0 fail=0
  tmproot=$(mktemp -d)
  trap 'trash "${tmproot}" >/dev/null 2>&1' EXIT
  make_fakebin
  test_base_feature_from_develop
  test_base_stacked_feature
  test_base_on_develop_is_main
  test_base_without_develop
  test_base_default_branch_is_trunk
  test_base_env_and_arg
  test_base_on_main_is_default
  test_guard_unknown_option
  test_rename_default_name
  test_rename_typed_name
  test_rename_empty_name
  test_rename_not_checked_out
  test_rename_push_failure
  test_same_name_without_commits
  test_local_from_is_pushed
  test_local_from_behind
  test_from_not_found
  test_confirm_without_tty
  test_confirm_enter_and_eof
  test_generate_remote_from
  test_generate_one_commit
  test_generate_several_commits
  test_generate_issue
  test_generate_override
  test_generate_trailing_newlines
  test_generate_no_commits
  test_create_failure
  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}
main "$@"
