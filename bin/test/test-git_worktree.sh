#!/usr/bin/env bash

# git_worktree のユニットテスト (実 git 使用・NW/fzf 不要)。
# 末尾の `main "$@"` を除いて source し、関数を直接呼ぶ。
#
# 検証対象:
#   * get_org_git_root: git 管理外では cwd を repo root と誤認せず失敗する
#       (誤認すると main が <cwd>-worktree の空 dir を掘る)。worktree の
#       サブディレクトリからでも親リポの root を返す。
#
#   * _merged_label: 親リポジトリの HEAD への取り込み状況を 印 / +N / 空欄 で返す。
#       作ってからコミットの無いブランチは取り込み済みに見せない。
#
#   * -a: <org>-worktree/<branch の / を - にした名前> に作り、そのパスだけを stdout に出す。

script_dir=$(cd "$(dirname "${BASH_SOURCE:-$0}")" && pwd)
bin_dir=$(cd "${script_dir}/.." && pwd)
gwt_bin="${bin_dir}/git_worktree"

# shellcheck disable=SC1090
source "$gwt_bin"

# desc / expected / actual を比較し、呼び出し元 main の pass・fail カウンタを更新する。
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

# 隔離 org repo と org-worktree/ を作る。グローバル org/org_wt/git_org_root_dir を設定。
new_repo() {
  local sub="$1"
  org="${tmproot}/${sub}/org"
  org_wt="${tmproot}/${sub}/org-worktree"
  mkdir -p "${org}"
  git -C "${org}" init -q
  git -C "${org}" config user.email t@t
  git -C "${org}" config user.name t
  echo init >"${org}/f"
  git -C "${org}" add -A
  git -C "${org}" commit -qm init
  git_org_root_dir=$(realpath "${org}")
}

# org-worktree/<name> に新規ブランチの worktree を追加し、その realpath を返す。
add_wt() {
  local name="$1"
  git -C "${org}" worktree add -q -b "${name}" "${org_wt}/${name}" >/dev/null 2>&1
  realpath "${org_wt}/${name}"
}

# branch を設定して _fzf_worktrees を呼び、fzf へ渡った引数列を返す。
# fzf は引数記録スタブに差し替える (stdin の一覧は捨て、受け取った引数を 1 行 1 個で
# 返す)。スタブも branch 代入もサブシェル body に閉じるので他テストへ漏れない。
capture_fzf_args() (
  # shellcheck disable=SC2329  # source した _fzf_worktrees が呼ぶ
  fzf() {
    cat >/dev/null
    printf '%s\n' "$@"
  }
  # shellcheck disable=SC2034  # source した _fzf_worktrees が参照する
  branch="$1"
  shift
  echo dummy | _fzf_worktrees "$@"
)

# 引数列に flag が含まれるか (1/0)
has_arg() { grep -qFx -- "$2" <<<"$1" && echo 1 || echo 0; }

# 引数列から flag の次の行 (= その値) を取り出す。未指定なら空。
arg_value() { grep -A1 -Fx -- "$2" <<<"$1" | tail -n1; }

# ブランチ名を渡す => 絞り込みクエリと 1 件自動確定が付く。
# クエリは worktree ディレクトリ名に合わせスラッシュをハイフンへ変換する。
test_fzf_args_with_branch() {
  local args
  args=$(capture_fzf_args 'feature/foo' --no-multi '--prompt=test: ')
  check 'with-branch: --query はハイフン化した名前' 'feature-foo' "$(arg_value "${args}" --query)"
  check 'with-branch: --select-1 を渡す' '1' "$(has_arg "${args}" --select-1)"
  check 'with-branch: --exact を渡す (曖昧一致で誤確定させない)' '1' "$(has_arg "${args}" --exact)"
  check 'with-branch: --no-extended を渡す (! ^ $ を演算子にしない)' '1' "$(has_arg "${args}" --no-extended)"
  check 'with-branch: --nth=-1 を渡す (パス列だけを match に使う)' '1' "$(has_arg "${args}" --nth=-1)"
  check 'with-branch: --exit-0 は渡さない' '0' "$(has_arg "${args}" --exit-0)"
  check 'with-branch: 呼び出し側の --no-multi が届く' '1' "$(has_arg "${args}" --no-multi)"
  check 'with-branch: 呼び出し側の --prompt が届く' '1' "$(has_arg "${args}" '--prompt=test: ')"
}

# ブランチ名なし => 従来どおり必ず一覧を出す (自動確定させない)。
test_fzf_args_without_branch() {
  local args
  args=$(capture_fzf_args '' --multi)
  check 'no-branch: --query は渡さない' '0' "$(has_arg "${args}" --query)"
  check 'no-branch: --select-1 は渡さない' '0' "$(has_arg "${args}" --select-1)"
  check 'no-branch: --exit-0 は渡さない' '0' "$(has_arg "${args}" --exit-0)"
  check 'no-branch: --exact は渡さない (対話時は fuzzy のまま)' '0' "$(has_arg "${args}" --exact)"
  check 'no-branch: --nth=-1 は渡さない' '0' "$(has_arg "${args}" --nth=-1)"
  check 'no-branch: 呼び出し側の --multi が届く' '1' "$(has_arg "${args}" --multi)"
}

# git 管理外で get_org_git_root => 失敗し、cwd を repo root として返さない。
# elog スタブは return だけ (exit しない)。本体が自前で exit することを検証する。
test_org_root_outside_repo_fails() {
  local outside="${tmproot}/outside/dir"
  mkdir -p "${outside}"
  local out status=0
  out=$(
    # shellcheck disable=SC2329  # source した get_org_git_root が呼ぶ
    elog() { return 1; }
    cd "${outside}" && get_org_git_root
  ) || status=1
  check 'outside-repo: get_org_git_root が失敗する' '1' "${status}"
  check 'outside-repo: cwd を repo root として返さない' '' "${out}"
}

# worktree のサブディレクトリからでも親リポの root を返す (掘り下げ回帰)
test_org_root_from_worktree_subdir() {
  new_repo orgroot
  local wt
  wt=$(add_wt feat-E)
  mkdir -p "${wt}/deep/sub"
  local out
  out=$(cd "${wt}/deep/sub" && get_org_git_root)
  check 'worktree-subdir: 親リポの root を返す' "${git_org_root_dir}" "${out}"
}

# 取り込み済み => 印 / 未取り込み => +N / 親リポ自身・コミット無し・detached => 空欄 (NBSP)
test_merged_label() {
  new_repo merged
  local fin open fresh det
  fin=$(add_wt feat-done)
  open=$(add_wt feat-open)
  fresh=$(add_wt feat-fresh)
  git -C "${fin}" commit -q --allow-empty -m d1
  git -C "${open}" commit -q --allow-empty -m o1
  git -C "${open}" commit -q --allow-empty -m o2
  git -C "${org}" merge -q feat-done
  git -C "${org}" commit -q --allow-empty -m after
  git -C "${org}" worktree add -q --detach "${org_wt}/det" >/dev/null 2>&1
  det=$(realpath "${org_wt}/det")
  check 'merged-label: 取り込み済みは印' $'\uf419' "$(_merged_label "${fin}")"
  check 'merged-label: 未取り込みはコミット数' '+2' "$(_merged_label "${open}")"
  check 'merged-label: コミット無しは取り込み済みに見せない' $'\u00a0' "$(_merged_label "${fresh}")"
  check 'merged-label: detached HEAD は対象外' $'\u00a0' "$(_merged_label "${det}")"
  check 'merged-label: 親リポジトリ自身は対象外' $'\u00a0' "$(_merged_label "${org}")"
}

prepare_add() {
  new_repo "$1"
  home="${tmproot}/$1/home"
  fakebin="${tmproot}/$1/fakebin"
  mkdir -p "${home}/.config/tasks" "${fakebin}" "${org_wt}"
  printf 'worktree:\n  link_always: [linked/always]\n' >"${home}/.config/tasks/config.yaml"
  : >"${org_wt}/config"
  printf '#!/bin/sh\n' >"${fakebin}/fzf"
  chmod +x "${fakebin}/fzf"
  printf 'linked/\n' >"${org}/.gitignore"
  git -C "${org}" add .gitignore
  git -C "${org}" commit -qm ignore
  mkdir -p "${org}/linked/always"
}

gwt_in() {
  local dir="$1"
  shift
  (cd "${dir}" && HOME="${home}" PATH="${fakebin}:${PATH}" "${gwt_bin}" "$@" 2>/dev/null)
}

test_add_places_worktree_by_branch() {
  prepare_add addpath
  local out
  out=$(gwt_in "${org}" -a feature/foo)
  check 'add: <org>-worktree/<branch の / を - にした名前> に作る' \
    "$(realpath -m "${org_wt}")/feature-foo" "${out}"
  check 'add: そのパスに worktree の実体がある' \
    '1' "$([[ -e ${org_wt}/feature-foo/.git ]] && echo 1 || echo 0)"
  check 'add: link_always のパスを本体へ張る' \
    "${git_org_root_dir}/linked/always" "$(readlink "${org_wt}/feature-foo/linked/always")"
}

test_add_uses_given_base() {
  prepare_add addbase
  local base out
  base=$(git -C "${org}" rev-parse HEAD~1)
  out=$(gwt_in "${org}" -a feature/base "${base}")
  check 'add-base: 2 つ目の引数を起点にする' "${base}" "$(git -C "${out}" rev-parse HEAD)"
}

test_add_from_worktree_uses_its_branch() {
  prepare_add addcwd
  local wt out
  wt=$(gwt_in "${org}" -a feature/parent)
  if [[ -z ${wt} ]]; then
    check 'add-cwd: 起点にする worktree を作れる' yes no
    return
  fi
  git -C "${wt}" commit -q --allow-empty -m parent
  out=$(gwt_in "${wt}" -a feature/child)
  check 'add-cwd: cwd の worktree のブランチを起点にする' \
    "$(git -C "${wt}" rev-parse HEAD)" "$(git -C "${out}" rev-parse HEAD)"
}

test_edit_calls_tasks_worktree_config() {
  prepare_add edit
  printf '#!/bin/sh\necho "$*" >"%s"\n' "${tmproot}/edit/args" >"${fakebin}/tasks"
  chmod +x "${fakebin}/tasks"
  gwt_in "${org}" -e >/dev/null
  check 'edit: tasks worktree config を呼ぶ' 'worktree config' "$(cat "${tmproot}/edit/args")"
}

test_remove_calls_tasks_worktree_remove() {
  prepare_add remove
  printf '#!/bin/sh\necho "$#:$*" >>"%s"\n' "${tmproot}/remove/args" >"${fakebin}/tasks"
  chmod +x "${fakebin}/tasks"
  gwt_in "${org}" -r >/dev/null
  gwt_in "${org}" -r feature/foo >/dev/null
  gwt_in "${org}" -r feature/foo --force >/dev/null
  check 'remove: 引数をそのまま tasks worktree remove に渡す' \
    $'2:worktree remove\n3:worktree remove feature/foo\n4:worktree remove feature/foo --force' \
    "$(cat "${tmproot}/remove/args")"
}

main() {
  set -uo pipefail
  tmproot=$(mktemp -d)
  trap 'rm -rf "${tmproot}"' EXIT
  # git -C "" は cwd で動く。パスを取り損ねても、この repo に書き込ませない
  cd "${tmproot}" || return 1
  local pass=0 fail=0

  test_fzf_args_with_branch
  test_fzf_args_without_branch
  test_org_root_outside_repo_fails
  test_org_root_from_worktree_subdir
  test_merged_label
  test_add_places_worktree_by_branch
  test_add_uses_given_base
  test_add_from_worktree_uses_its_branch
  test_edit_calls_tasks_worktree_config
  test_remove_calls_tasks_worktree_remove

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
