#!/usr/bin/env bash

# bin/tmuxs のユニットテスト (実 tmux 不要)。2 グループを 1 ファイルに統合。
#   * 管理サブコマンド系: __kill / __list / __preview / __cleanup / __switch
#   * イベント/フック系  : tmuxs waiting|running|done|idle|remove
#
# PATH 先頭の偽 tmux が mutating 呼び出しをログ + 一時ファイルに記録し、query
# (display-message / capture-pane / list-sessions / list-panes / show) を
# 一時ファイル・env で答えるので実 tmux server を触らない。
# 実 tmux での動作確認は `tmux -L <socket>` の隔離サーバで行い、
# 終わったら kill-server する。fzf の x:kill-session で作業中のセッションを消し得る。
# 偽 tmux の状態 (@tmuxs_* option 等) は FAKE_STATE_DIR 配下に永続化し、
# hook の複数回起動 (別プロセス) 間でも tmux server のように状態を共有する。

# tmpdir 配下に偽 tmux を生成し、$PATH 先頭に差し込む。
# FAKE_TMUX_LOG / FAKE_STATE_DIR を偽 tmux が参照できるよう export する。
#
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
tmuxs_bin=$(cd "${script_dir}/.." && pwd)/tmuxs

setup_fake_tmux() {
  fakebin="${tmpdir}/bin"
  mkdir -p "${fakebin}"
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_TMUX_LOG="${tmpdir}/calls.log"
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_STATE_DIR="${tmpdir}/tmuxstate"
  mkdir -p "${FAKE_STATE_DIR}"
  write_fake_tmux
  write_fake_tasks
  chmod +x "${fakebin}/tmux" "${fakebin}/tasks"
}

# 偽 tasks。`current -C <dir> --mark|--label` だけを受け、<dir>/.tasks-fake の
# 1 行目 (印) / 2 行目 (表示名) を出す。ファイルが無ければタスク無しとして終了コード 1。
write_fake_tasks() {
  cat >"${fakebin}/tasks" <<'EOS'
#!/usr/bin/env bash
dir=. want=
while (($#)); do
  case $1 in
    -C) dir=$2; shift ;;
    --mark) want=1 ;;
    --label) want=2 ;;
  esac
  shift
done
[[ ! -f $dir/.tasks-fake || -z $want ]] && exit 1
sed -n "${want}p" "$dir/.tasks-fake"
EOS
}

# テスト用 git。グローバル設定を無効化してあるので identity を毎回渡す。
tgit() {
  git -c user.email=t@example.com -c user.name=t "$@"
}

# list のリポジトリ判定は実物の git に問い合わせるので、tmpdir 配下に本物の
# リポジトリ・worktree・git 管理外ディレクトリを用意する。
# 開発者の git 環境に左右されないよう、探索の上限とグローバル設定の無効化は
# main が済ませてある (TMPDIR が git 管理下でも管理外ディレクトリが親を拾わない)。
# サブシェル関数 + set -e にして、途中で失敗したら非ゼロで抜ける。
setup_test_repos() (
  set -e
  mkdir -p "${repos}" "${tmpdir}/plain"
  local r
  for r in alpha beta; do
    tgit init -q -b main "${repos}/${r}"
    tgit -C "${repos}/${r}" commit -q --allow-empty -m init
  done
  # bin/git_worktree と同じ '<repo>-worktree/<branch>' 配置。
  tgit -C "${repos}/alpha" worktree add -q "${repos}/alpha-worktree/br1" -b br1
  # common dir が '<repo>/.git' にならない 2 配置。
  #   submodule => '<super>/.git/modules/sub' / bare => '<repo>.git'
  tgit init -q -b main "${repos}/super"
  tgit -C "${repos}/super" commit -q --allow-empty -m init
  tgit -C "${repos}/super" -c protocol.file.allow=always \
    submodule add -q ../alpha sub
  tgit init -q --bare "${repos}/bare.git"
  # list のマーク列用。tasks の印で出し分ける worktree と、タスクを持たない親リポ (= 印を出さない側)。
  tgit -C "${repos}/alpha" worktree add -q "${repos}/alpha-worktree/done" -b brdone
  tgit -C "${repos}/alpha" worktree add -q "${repos}/alpha-worktree/undone" -b brundone
  tgit -C "${repos}/alpha" worktree add -q "${repos}/alpha-worktree/pr" -b brpr
  tgit -C "${repos}/alpha" worktree add -q "${repos}/alpha-worktree/both" -b brboth
  printf '\u2705\ufe0f\n\n' >"${repos}/alpha-worktree/done/.tasks-fake"
  printf '\n\n' >"${repos}/alpha-worktree/undone/.tasks-fake"
  printf '\U0001F680\n\n' >"${repos}/alpha-worktree/pr/.tasks-fake"
  printf '\u2705\ufe0f\U0001F680\n\n' >"${repos}/alpha-worktree/both/.tasks-fake"
  # tasks が書かない値 (単語) が来ても列幅を超えないことの検証用
  tgit -C "${repos}/alpha" worktree add -q "${repos}/alpha-worktree/odd" -b brodd
  printf 'in progress\n\n' >"${repos}/alpha-worktree/odd/.tasks-fake"
  # tasks の表示名を持つ worktree。
  # t2abbr は表示名あり、t2none は表示名が空 (ブランチ名へ落ちる)
  tgit -C "${repos}/alpha" worktree add -q "${repos}/alpha-worktree/t2abbr" -b brt2abbr
  tgit -C "${repos}/alpha" worktree add -q "${repos}/alpha-worktree/t2none" -b brt2none
  printf '\u2705 \U0001F680\n短い名前\n' >"${repos}/alpha-worktree/t2abbr/.tasks-fake"
  printf '\U0001F6A7\n\n' >"${repos}/alpha-worktree/t2none/.tasks-fake"
  tgit -C "${repos}/alpha" worktree add -q "${repos}/alpha-worktree/t2nomark" -b brt2nomark
  printf '\n印なしの名前\n' >"${repos}/alpha-worktree/t2nomark/.tasks-fake"
  # ↑↓ 列用。remote は立てず origin/HEAD の参照だけ作る (fetch 済みと同じ状態)。
  # origin/main = c2。各 worktree の自動命名は delta-<ディレクトリ名>
  tgit init -q -b main "${repos}/delta"
  tgit -C "${repos}/delta" commit -q --allow-empty -m c0
  local base i
  base=$(git -C "${repos}/delta" rev-parse HEAD)
  tgit -C "${repos}/delta" commit -q --allow-empty -m c1
  tgit -C "${repos}/delta" commit -q --allow-empty -m c2
  tgit -C "${repos}/delta" update-ref refs/remotes/origin/main HEAD
  tgit -C "${repos}/delta" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  # main: ↑1
  tgit -C "${repos}/delta" commit -q --allow-empty -m local
  # feature/feat: c0 から 1 つ積む => ↑1↓2。ディレクトリ名は '/' を '-' にしたもの
  tgit -C "${repos}/delta" worktree add -q "${repos}/delta-worktree/feature-feat" \
    -b feature/feat "${base}"
  tgit -C "${repos}/delta-worktree/feature-feat" commit -q --allow-empty -m f1
  # big: origin/main から 12 個 => ↑12 (2 桁で右寄せを見る)
  tgit -C "${repos}/delta" worktree add -q "${repos}/delta-worktree/big" \
    -b big refs/remotes/origin/main
  for i in $(seq 12); do
    tgit -C "${repos}/delta-worktree/big" commit -q --allow-empty -m "b${i}"
  done
  # det: detached HEAD で c0 => ↓2 / even: origin/main と同じ => 差なし
  tgit -C "${repos}/delta" worktree add -q --detach "${repos}/delta-worktree/det" "${base}"
  tgit -C "${repos}/delta" worktree add -q "${repos}/delta-worktree/even" \
    -b even refs/remotes/origin/main
  # up: origin/main (c2) から作り upstream を c0 のブランチにする => upstream と比べて ↑2
  #     (origin/HEAD と比べると差なし)
  tgit -C "${repos}/delta" branch upbase "${base}"
  tgit -C "${repos}/delta" worktree add -q "${repos}/delta-worktree/up" \
    -b up refs/remotes/origin/main
  tgit -C "${repos}/delta-worktree/up" branch -q --set-upstream-to=upbase
  # 取り込み済みの印用。fin は親リポジトリへ merge 済み、wip は未取り込み、new はコミット無し。
  # remote も upstream も無いので ↑↓ は出ない
  tgit init -q -b main "${repos}/eps"
  tgit -C "${repos}/eps" commit -q --allow-empty -m e0
  for i in fin wip new; do
    tgit -C "${repos}/eps" worktree add -q "${repos}/eps-worktree/${i}" -b "${i}"
  done
  tgit -C "${repos}/eps-worktree/fin" commit -q --allow-empty -m f1
  tgit -C "${repos}/eps-worktree/wip" commit -q --allow-empty -m w1
  tgit -C "${repos}/eps" merge -q fin
)

# ANSI エスケープだけを落とす (タブ区切りは残す)。
strip_ansi() {
  sed -e $'s/\033\\[[0-9;]*m//g'
}

# __list の生出力。色そのものを検証するテストはこちらを使う。
run_list() {
  PATH="${fakebin}:${PATH}" "${tmuxs_bin}" __list "$@"
}

# __list の生出力から ANSI エスケープを落としたもの。
list_plain() {
  run_list | strip_ansi
}

# マーカーを全消しする。list 系テストの前処理 (reset は hook 系専用)。
clear_markers() {
  rm -f "${TMUXS_MARKER_DIR}"/* 2>/dev/null || true
}

# list 用 FAKE_PANES を組む。引数は (session pane_id path) の 3 つ組の繰り返し。
# 二重引用符の中では \t が展開されないため printf で組む。
set_fake_panes() {
  FAKE_PANES=$(printf '%s\t%s\t%s\n' "$@")
  export FAKE_PANES
}

# 偽 tmux 本体を書き出す。mutating 呼び出しはログ/状態へ記録し、query は env で答える。
write_fake_tmux() {
  cat >"${fakebin}/tmux" <<'FAKE'
#!/usr/bin/env bash
log=${FAKE_TMUX_LOG:?}
state=${FAKE_STATE_DIR:?}
case "$1" in
  display-message) printf '%s\n' "${FAKE_CURRENT:-}" ;;
  capture-pane)    printf '%s\n' "${FAKE_CAPTURE:-}" ;;
  list-sessions)   printf '%s\n' "${FAKE_SESSIONS:-}" | grep -v '^$' || true ;;
  list-panes)      printf '%s\n' "$*" >>"$log"
                   printf '%s\n' "${FAKE_PANES:-}" | grep -v '^$' || true ;;
  show)
    cat "${state}/${3#@}" 2>/dev/null || true
    ;;
  set)
    if [[ $2 == -gu ]]; then
      rm -f "${state}/${3#@}"
      printf 'set %s %s\n' "$2" "$3" >>"${log}"
    else
      printf '%s' "$4" >"${state}/${3#@}"
      printf 'set %s %s %s\n' "$2" "$3" "$4" >>"${log}"
    fi
    ;;
  switch-client | kill-session | select-window | select-pane) printf '%s\n' "$*" >>"$log" ;;
  *) printf 'UNHANDLED %s\n' "$*" >>"$log" ;;
esac
FAKE
}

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

# 偽 tmux のログをクリアし、tmuxs __kill を fakebin 経由で実行する。
run_kill() {
  local target="$1"
  : >"${FAKE_TMUX_LOG}"
  PATH="${fakebin}:${PATH}" "${tmuxs_bin}" __kill "${target}"
}

# イベントエントリ (`tmuxs <state>`) を fakebin 経由で別プロセス起動する。
run_hook() {
  PATH="${fakebin}:${PATH}" "${tmuxs_bin}" "$@"
}

# 各 hook テスト前の共通リセット。マーカー・偽 tmux 状態・ログ・pane env を初期化する。
reset() {
  clear_markers
  rm -f "${FAKE_STATE_DIR}"/* 2>/dev/null || true
  # tmux.conf 相当: 通常 status-style を seed (band_on がこれを退避し band_off で復元)。
  printf 'bg=colour234,fg=blue,default' >"${FAKE_STATE_DIR}/status-style"
  : >"${FAKE_TMUX_LOG}"
  # lint-ignore: uppercase tmuxs / tmux が読む env 名は呼ばれる側が決める
  export TMUX_PANE='%5' TMUX='fake' FAKE_PANES='%5 claude'
}

marker_content() {
  cat "${TMUXS_MARKER_DIR}/$1" 2>/dev/null || printf '__NONE__'
}

# tmux user option (@tmuxs_*) の現在値。未設定は __NONE__。
opt() {
  cat "${FAKE_STATE_DIR}/${1#@}" 2>/dev/null || printf '__NONE__'
}

# ============================================================================
# 管理サブコマンド系 (__kill / __list / __preview / __cleanup / __switch)
# ============================================================================

# 1. kill 対象が現在セッション以外: そのまま kill (switch しない)
test_kill_other_session() {
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_CURRENT=A FAKE_SESSIONS=$'A\nB'
  run_kill 'B:0'
  check 'kill 対象が現在セッション以外: kill-session のみ' \
    'kill-session -t B' "$(cat "${FAKE_TMUX_LOG}")"
}

# 2. kill 対象が現在セッション かつ 他セッション有: switch 後に kill (順序込み)
test_kill_current_session_with_other() {
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_CURRENT=A FAKE_SESSIONS=$'A\nB'
  run_kill 'A:1'
  check 'kill 対象が現在セッション: switch-client 後に kill-session' \
    $'switch-client -t B\nkill-session -t A' "$(cat "${FAKE_TMUX_LOG}")"
}

# 3. kill 対象が現在セッション かつ 唯一: switch せず kill
test_kill_only_session() {
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_CURRENT=A FAKE_SESSIONS=$'A'
  run_kill 'A:0'
  check 'kill 対象が唯一セッション: switch せず kill-session' \
    'kill-session -t A' "$(cat "${FAKE_TMUX_LOG}")"
}

# 4. list は session を列挙し、名前幅で左寄せ、Nwin/Mpane、attach 中のみ "*"。
#    マーカー無し時は色を付けない。行頭は fzf 用の隠しフィールド (素のセッション名)。
#    (FAKE_SESSIONS: name nwin attached(1 or 空) / FAKE_PANES: session pane_id path)
test_list_pads_and_marks_attached() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'0\t3\t\n13\t1\t1\n4\t3\t'
  set_fake_panes \
    0 '%1' "${repos}/alpha" \
    0 '%2' "${repos}/alpha" \
    13 '%3' "${repos}/alpha" \
    4 '%4' "${repos}/alpha" \
    4 '%5' "${repos}/alpha" \
    4 '%6' "${repos}/alpha"

  check 'list 出力: 左寄せ + Nwin Mpane + attach の * (色なし)' \
    $'\talpha\n0\t    0   3w2p\n13\t    13  1w1p *\n4\t    4   3w3p' "$(list_plain)"
}

# 5. __preview は session の全 window×pane をヘッダ付きで縦積みキャプチャする
#    (FAKE_PANES はタブ区切り: active widx pidx wname cmd pid、active pane に *)
test_preview_stacks_panes() {
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_PANES=$'1\t1\t1\tzsh\tclaude\t%0\n0\t1\t2\tzsh\tzsh\t%72\n1\t2\t1\tbash\tbash\t%15'
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_CAPTURE='SCREENDUMP'

  # ANSI(青背景含む)と横幅パディングの末尾空白を除去してテキストだけ検証する。
  local out
  out=$(PATH="${fakebin}:${PATH}" "${tmuxs_bin}" __preview '4' |
    strip_ansi | sed -e 's/[[:space:]]*$//')
  check '__preview: 全 pane をヘッダ付きで縦積み (active pane に *)' \
    $'4: win=zsh / 1.1 claude [/] *\nSCREENDUMP\n\n4: win=zsh / 1.2 zsh [/]\nSCREENDUMP\n\n4: win=bash / 2.1 bash [/] *\nSCREENDUMP' \
    "${out}"
}

# 6. cleanup は現存しない pane_id のマーカーのみ削除する。
test_cleanup_removes_dead_markers() {
  clear_markers
  printf 'idle' >"${TMUXS_MARKER_DIR}/%1"
  printf 'running' >"${TMUXS_MARKER_DIR}/%2"
  printf 'waiting' >"${TMUXS_MARKER_DIR}/%3"
  printf 'waiting' >"${TMUXS_MARKER_DIR}/%99"
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_PANES=$'%1 claude\n%2 claude\n%3 zsh'

  # テストを走らせた端末の TMUX_PANE は偽の一覧に無く、cleanup が止まるので外す。
  env -u TMUX_PANE PATH="${fakebin}:${PATH}" "${tmuxs_bin}" __cleanup

  local remain
  remain=$(cd "${TMUXS_MARKER_DIR}" && printf '%s ' * | sort)
  check 'cleanup: 死んだ pane (%99) と Claude の居ない pane (%3) のマーカーを削除' \
    '%1 %2 ' "${remain}"
}

# 消したマーカーは、消した理由 (見えた command・pane 数・claude 数・tmux の終了コード) と残す。
test_cleanup_logged() {
  clear_markers
  local log="${TMUXS_MARKER_DIR}.log"
  rm -f "${log}"
  printf 'idle' >"${TMUXS_MARKER_DIR}/%1"
  printf 'waiting' >"${TMUXS_MARKER_DIR}/%3"
  printf 'waiting' >"${TMUXS_MARKER_DIR}/%99"
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_PANES=$'%1 claude\n%3 zsh'

  # 呼び出し元の pane 欄を固定するため、テストを走らせた端末の TMUX_PANE を外す。
  env -u TMUX_PANE PATH="${fakebin}:${PATH}" "${tmuxs_bin}" __cleanup

  check 'cleanup ログ: 消したマーカーだけ残す' 2 "$(wc -l <"${log}")"
  check 'cleanup ログ: Claude の居ない pane は見えた command を残す' yes \
    "$(grep -q ' - cleanup %3=waiting cmd=zsh panes=2 claude=1 rc=0$' "${log}" && echo yes || echo no)"
  check 'cleanup ログ: 消えた pane は command を (none) で残す' yes \
    "$(grep -q ' - cleanup %99=waiting cmd=(none) panes=2 claude=1 rc=0$' "${log}" && echo yes || echo no)"
}

# 呼んだ pane が見えない pane 一覧 (別の tmux server・偽の tmux) では、マーカーを 1 つも消さない。
test_cleanup_skips_foreign_pane_list() {
  clear_markers
  printf 'waiting' >"${TMUXS_MARKER_DIR}/%1"
  printf 'waiting' >"${TMUXS_MARKER_DIR}/%2"

  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  FAKE_PANES='' TMUX_PANE='%1' PATH="${fakebin}:${PATH}" "${tmuxs_bin}" __cleanup
  check 'cleanup: pane 一覧が空なら消さない' '%1 %2 ' \
    "$(cd "${TMUXS_MARKER_DIR}" && printf '%s ' * | sort)"

  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  FAKE_PANES='%9 claude' TMUX_PANE='%1' PATH="${fakebin}:${PATH}" "${tmuxs_bin}" __cleanup
  check 'cleanup: 呼んだ pane が一覧に無ければ消さない' '%1 %2 ' \
    "$(cd "${TMUXS_MARKER_DIR}" && printf '%s ' * | sort)"

  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  FAKE_PANES='' env -u TMUX_PANE PATH="${fakebin}:${PATH}" "${tmuxs_bin}" __cleanup
  check 'cleanup: tmux 外から呼んでも、pane 一覧が空なら消さない' '%1 %2 ' \
    "$(cd "${TMUXS_MARKER_DIR}" && printf '%s ' * | sort)"
}

# 7. list は状態で並べ替えず、状態色で背景強調する。
#    C は running(%3) と idle(%4) を持つが優先度で running に集約される。
#    D は idle のみ。E は done と idle を持ち done に集約される。A はマーカー無し(色なし)。
test_list_state_color_and_sort() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'A\t1\t\nB\t1\t\nC\t1\t\nD\t1\t\nE\t1\t'
  set_fake_panes \
    A '%1' "${repos}/alpha" \
    B '%2' "${repos}/alpha" \
    C '%3' "${repos}/alpha" \
    C '%4' "${repos}/alpha" \
    D '%5' "${repos}/alpha" \
    E '%6' "${repos}/alpha" \
    E '%7' "${repos}/alpha"
  printf 'waiting' >"${TMUXS_MARKER_DIR}/%2"
  printf 'running' >"${TMUXS_MARKER_DIR}/%3"
  printf 'idle' >"${TMUXS_MARKER_DIR}/%4"
  printf 'idle' >"${TMUXS_MARKER_DIR}/%5"
  printf 'idle' >"${TMUXS_MARKER_DIR}/%6"
  printf 'done' >"${TMUXS_MARKER_DIR}/%7"

  local raw stripped
  raw=$(run_list)
  stripped=$(printf '%s' "${raw}" | strip_ansi)

  check 'list: waiting(B) でも列挙順のまま + 状態集約 (C=running)' \
    $'\talpha\nA\t    A  1w1p\nB\t    B  1w1p\nC\t    C  1w2p\nD\t    D  1w1p\nE\t    E  1w2p' "${stripped}"
  check 'list: B 行に waiting 背景色 (#E5AF1E)' yes \
    "$(printf '%s' "${raw}" | grep -q '48;2;229;175;30' && echo yes || echo no)"
  check 'list: C 行に running 背景色 (#799478)' yes \
    "$(printf '%s' "${raw}" | grep -q '48;2;121;148;120' && echo yes || echo no)"
  check 'list: D 行に idle 背景色 (#4E4E4E)' yes \
    "$(printf '%s' "${raw}" | grep -q '48;2;78;78;78' && echo yes || echo no)"
  check 'list: E 行に done 背景色 (#3E7A8C)' yes \
    "$(printf '%s' "${raw}" | grep -q '48;2;62;122;140' && echo yes || echo no)"
}

# 8. __preview はマーカー保持 pane のヘッダ帯を状態色に塗る。
test_preview_state_band() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_PANES=$'1\t1\t1\tzsh\tclaude\t%0\n1\t2\t1\tbash\tbash\t%15'
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_CAPTURE='SCREENDUMP'
  printf 'waiting' >"${TMUXS_MARKER_DIR}/%0"

  local raw
  raw=$(PATH="${fakebin}:${PATH}" "${tmuxs_bin}" __preview '4')

  check '__preview: waiting pane(%0) のヘッダ帯に waiting 色' yes \
    "$(printf '%s' "${raw}" | grep -q '48;2;229;175;30' && echo yes || echo no)"
  check '__preview: マーカー無し pane(%15) は従来の青背景帯 (44)' yes \
    "$(printf '%s' "${raw}" | grep -q '1;30;44' && echo yes || echo no)"
}

# 9. __switch は選択セッションへ switch 後、waiting pane があればそこへ focus を移す。
#    running(%2) は無視し waiting(%3) へ attach (switch-client => select-window => select-pane)。
#    (FAKE_PANES タブ区切り: window_index pane_id)
test_switch_focuses_waiting_pane() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_PANES=$'1\t%1\n1\t%2\n2\t%3'
  printf 'running' >"${TMUXS_MARKER_DIR}/%2"
  printf 'waiting' >"${TMUXS_MARKER_DIR}/%3"

  : >"${FAKE_TMUX_LOG}"
  PATH="${fakebin}:${PATH}" "${tmuxs_bin}" __switch 'A'

  local got
  got=$(grep -E '^(switch-client|select-window|select-pane)' "${FAKE_TMUX_LOG}")
  check '__switch: waiting pane(%3) へ focus (switch-client => select-window => select-pane)' \
    $'switch-client -t A\nselect-window -t A:2\nselect-pane -t %3' "${got}"
}

# 10. waiting が無ければ (running/idle のみでも) focus を動かさず switch-client のみ。
#     tmux の last-active pane を維持する。
test_switch_no_waiting_keeps_active() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_PANES=$'1\t%1\n2\t%2'
  printf 'running' >"${TMUXS_MARKER_DIR}/%1"
  printf 'idle' >"${TMUXS_MARKER_DIR}/%2"

  : >"${FAKE_TMUX_LOG}"
  PATH="${fakebin}:${PATH}" "${tmuxs_bin}" __switch 'A'

  local got
  got=$(grep -E '^(switch-client|select-window|select-pane)' "${FAKE_TMUX_LOG}")
  check '__switch: waiting 無し (running/idle のみ) は switch-client のみ (focus 移動なし)' \
    'switch-client -t A' "${got}"
}

# 11. list はセッションをリポジトリ単位でグループ化する。
#     worktree (alpha-worktree/br1) は親 alpha へ畳み、git 管理外は末尾の
#     (no repo) へ集約する。
test_list_groups_by_repository() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'awt\t1\t\nsolo\t1\t\nbeta\t2\t\nalpha\t1\t1'
  set_fake_panes \
    awt '%1' "${repos}/alpha-worktree/br1" \
    solo '%2' "${tmpdir}/plain" \
    beta '%3' "${repos}/beta" \
    beta '%4' "${repos}/beta" \
    alpha '%5' "${repos}/alpha"

  check 'list: repo 見出しでグループ化 (worktree は親へ / 管理外は末尾)' \
    $'\talpha\nawt\t    awt   1w1p\nalpha\t    main  1w1p *\n\tbeta\nbeta\t    main  2w2p\n\t(no repo)\nsolo\t    solo  1w1p' \
    "$(list_plain)"
}

# 12. waiting があっても群の順・群内の順を動かさない。捌くたびに行が動くと追えない。
#     セッション数は同数 (各 2) なので、名前順で alpha が先。
test_list_waiting_keeps_order() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'alpha\t1\t\nawt\t1\t\nbeta\t1\t\nbeta2\t1\t'
  set_fake_panes \
    alpha '%1' "${repos}/alpha" \
    awt '%2' "${repos}/alpha-worktree/br1" \
    beta '%3' "${repos}/beta" \
    beta2 '%4' "${repos}/beta"
  printf 'waiting' >"${TMUXS_MARKER_DIR}/%4"

  local raw
  raw=$(run_list)

  check 'list: waiting を含む beta 群も群内の beta2 も位置を変えない' \
    $'\talpha\nalpha\t    main   1w1p\nawt\t    awt    1w1p\n\tbeta\nbeta\t    main   1w1p\nbeta2\t    beta2  1w1p' \
    "$(printf '%s' "${raw}" | strip_ansi)"
  check 'list: 見出し行には状態色を付けない (waiting 色はセッション行のみ 1 箇所)' \
    1 "$(printf '%s\n' "${raw}" | grep -c '48;2;229;175;30')"
}

# 12b. 最初の waiting 行の位置 (見出し行を数えた 1 始まり) を posfile へ書く。
run_list_pos() {
  local posfile="${tmpdir}/pos"
  run_list "${posfile}" >/dev/null
  cat "${posfile}"
}

test_list_pos_first_waiting_row() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'alpha\t1\t\nbeta\t1\t\nbeta2\t1\t'
  set_fake_panes \
    alpha '%1' "${repos}/alpha" \
    beta '%3' "${repos}/beta" \
    beta2 '%4' "${repos}/beta"
  printf 'running' >"${TMUXS_MARKER_DIR}/%1"
  check 'pos: waiting が無ければ空' '' "$(run_list_pos)"

  # 1 alpha 見出し / 2 alpha / 3 beta 見出し / 4 beta / 5 beta2
  printf 'waiting' >"${TMUXS_MARKER_DIR}/%4"
  check 'pos: 見出し行を数えた waiting 行の位置' 5 "$(run_list_pos)"

  printf 'waiting' >"${TMUXS_MARKER_DIR}/%3"
  check 'pos: waiting が複数なら最も上の行の位置' 4 "$(run_list_pos)"
}

# 12c. 本物の tmux と fzf で tmuxs を開き、カーソルの行を見る。
#      fzf の pointer を '>' にし、'>' で始まる行のセッション名を返す。
#      fzf が描くまで待つので、最大 5 秒まで描き直しを待つ。
pointer_row() {
  local expected=$1 row='' i
  for ((i = 0; i < 50; i++)); do
    row=$(tmux capture-pane -p -t ui | awk '/^>/ { print $2 }')
    [[ ${row} == "${expected}" ]] && break
    sleep 0.1
  done
  printf '%s' "${row}"
}

test_open_cursor_on_waiting_row() {
  clear_markers
  local work="${tmpdir}/open"
  mkdir -p "${work}/s1" "${work}/s2" "${work}/s3"
  # cleanup_markers は command が claude でない pane のマーカーを消すので、
  # s3 で claude という名前のプロセスを動かす
  cp "$(command -v sleep)" "${work}/claude"
  tmux new-session -d -s s1 -c "${work}/s1"
  tmux new-session -d -s s2 -c "${work}/s2"
  tmux new-session -d -s s3 -c "${work}/s3" "${work}/claude 600"
  printf 'waiting' >"${TMUXS_MARKER_DIR}/$(tmux list-panes -t s3 -F '#{pane_id}')"
  tmux new-session -d -s ui -c "${work}" -x 160 -y 30 \
    "TMUXS_MARKER_DIR='${TMUXS_MARKER_DIR}' FZF_DEFAULT_OPTS=\"--pointer='>' --gutter=' '\" '${tmuxs_bin}'; sleep 600"

  check 'open: 開いた直後のカーソルは waiting の s3' s3 "$(pointer_row s3)"

  tmux send-keys -t ui k k
  check 'open: 上へ動かせる' s1 "$(pointer_row s1)"
  # 先頭の見出し行に乗らずに飛ばすので、端の行から反対の端の行へ回る。最後の行は、この一覧を開いた ui
  local key
  for key in Up:Down C-p:C-n C-k:C-j k:j; do
    tmux send-keys -t ui "${key%:*}"
    check "open: ${key%:*} は見出し行を飛ばす" ui "$(pointer_row ui)"
    tmux send-keys -t ui "${key#*:}"
    check "open: ${key#*:} は見出し行を飛ばす" s1 "$(pointer_row s1)"
  done
  tmux send-keys -t ui NPage
  check 'open: PageDown で最後の行へ動く' ui "$(pointer_row ui)"
  tmux send-keys -t ui PPage
  check 'open: PageUp は見出し行に止まらない' s1 "$(pointer_row s1)"

  # s1 を kill した reload で、カーソルは同じ行位置 (詰まった後の s2) に残り、s3 へ戻らない
  tmux send-keys -t ui x
  check 'open: kill の reload でカーソルが waiting 行へ戻らない' s2 "$(pointer_row s2)"

  tmux kill-server
}

# 13. list 幅 (TMUXS_LIST_COLS) を超えるセッション名を切り詰め、Nw Mp * を右端へ収める。
#     幅 20 => インデント 2 + 名前 12 + 区切り 2 + '1w1p' 4。
test_list_truncates_to_width() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'verylongsessionname\t1\t\nab\t1\t'
  set_fake_panes \
    verylongsessionname '%1' "${repos}/alpha" \
    ab '%2' "${repos}/alpha"

  local out
  out=$(TMUXS_LIST_COLS=20 list_plain)
  check 'list: 幅超過のセッション名を切り詰め Nw Mp を右端へ収める' \
    $'\talpha\nverylongsessionname\t    verylong..  1w1p\nab\t    ab          1w1p' \
    "${out}"
  check 'list: 整形後の行が list 幅 (20) に収まる' 20 \
    "$(printf '%s\n' "${out}" | tail -n1 | cut -f2- | awk '{print length($0)}')"
}

# 13b. 群はリポジトリ名の順で、セッション数では動かさない。増減のたびに群が動くと追えない。
#      beta 2 件 vs alpha 1 件でも alpha が先。
test_list_groups_by_name_not_count() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'alpha\t1\t\nbeta\t1\t\nbeta2\t1\t'
  set_fake_panes \
    alpha '%1' "${repos}/alpha" \
    beta '%2' "${repos}/beta" \
    beta2 '%3' "${repos}/beta"

  check 'list: セッション数の多い beta 群より名前順の alpha 群が先' \
    $'\talpha\nalpha\t    main   1w1p\n\tbeta\nbeta\t    main   1w1p\nbeta2\t    beta2  1w1p' \
    "$(list_plain)"
}

# 14. (no repo) はセッション数が最多でも末尾に来る。
#     管理外 3 件 vs alpha 1 件。件数だけで並べると管理外が先頭へ浮く。
test_list_no_repo_group_last() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'a\t1\t\nb\t1\t\nc\t1\t\nz\t1\t'
  set_fake_panes \
    a '%1' "${tmpdir}/plain" \
    b '%2' "${tmpdir}/plain" \
    c '%3' "${tmpdir}/plain" \
    z '%4' "${repos}/alpha"

  check 'list: (no repo) は最多件数でも末尾' \
    $'\talpha\nz\t    z  1w1p\n\t(no repo)\na\t    a  1w1p\nb\t    b  1w1p\nc\t    c  1w1p' \
    "$(list_plain)"
}

# 15. common dir が '<repo>/.git' でない配置でもリポジトリ名を取り違えない。
#     1 段上るのは末尾が .git のときだけ。submodule は modules、
#     bare は親ディレクトリ名になってしまう。
test_list_repo_name_edge_layouts() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'sm\t1\t\nbr\t1\t'
  set_fake_panes \
    sm '%1' "${repos}/super/sub" \
    br '%2' "${repos}/bare.git"

  check 'list: submodule は sub / bare は bare (modules・親ディレクトリ名にしない)' \
    $'\tbare\nbr\t    br  1w1p\n\tsub\nsm\t    sm  1w1p' \
    "$(list_plain)"
}

# 16. 全角を含むセッション名でも表示幅で桁を揃える (bash の ${#s} は文字数のため)。
#     '実施してみる' は 6 文字だが表示幅 12。
test_list_aligns_fullwidth_name() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'ab\t1\t\n実施してみる\t1\t'
  set_fake_panes \
    ab '%1' "${repos}/alpha" \
    実施してみる '%2' "${repos}/alpha"

  check 'list: 全角セッション名を表示幅 12 で数えて桁を揃える' \
    $'\talpha\nab\t    ab            1w1p\n実施してみる\t    実施してみる  1w1p' \
    "$(list_plain)"
}

# 17. 全角名の切り詰め。幅 19 => 名前列 11。'実施してみるテスト' は表示幅 18 なので
#     表示幅 8 まで詰めて '..' を足し、半角 1 個ぶんの余りを空白で埋める。
#     切り詰めを文字数で数えると桁が 1 ずれるため、要件 8 と 9 の交差を固定する。
test_list_truncates_fullwidth_name() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'実施してみるテスト\t1\t\nab\t1\t'
  set_fake_panes \
    実施してみるテスト '%1' "${repos}/alpha" \
    ab '%2' "${repos}/alpha"

  check 'list: 全角名を表示幅で切り詰め、余り 1 桁を空白で埋める' \
    $'\talpha\n実施してみるテスト\t    実施し..   1w1p\nab\t    ab         1w1p' \
    "$(TMUXS_LIST_COLS=19 list_plain)"
}

# 17b. 絵文字は表示 2 桁、VS16 (U+FE0F) は 0 桁で数える。abbr の先頭に絵文字が来る。
test_list_aligns_emoji_name() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'\U0001F517 ab\t1\t\n\U0001F6E0\ufe0f x\t1\t\nabcdef\t1\t'
  set_fake_panes \
    $'\U0001F517 ab' '%1' "${repos}/alpha" \
    $'\U0001F6E0\ufe0f x' '%2' "${repos}/alpha" \
    abcdef '%3' "${repos}/alpha"

  check 'list: 絵文字を 2 桁、VS16 を 0 桁で数えて桁を揃える' \
    $'\talpha\n\U0001F517 ab\t    \U0001F517 ab   1w1p\n\U0001F6E0\ufe0f x\t    \U0001F6E0\ufe0f x    1w1p\nabcdef\t    abcdef  1w1p' \
    "$(list_plain)"
}

# 18. list 幅が極端に狭くても名前列は min_name_cols (8) より下げない。
#     幅 10 だと計算上は 2 桁になるが 8 でクランプし、行は幅を超える。
test_list_clamps_min_name_width() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'verylongname\t1\t'
  set_fake_panes verylongname '%1' "${repos}/alpha"

  check 'list: 極小幅でも名前列を 8 桁で止める' \
    $'\talpha\nverylongname\t    verylo..  1w1p' \
    "$(TMUXS_LIST_COLS=10 list_plain)"
}

# 19. セッション内の pane がリポジトリ違いのパスを持つ場合、列挙順で最初の
#     pane のパスで群を決める (最後の pane を採ると beta 群になる)。
test_list_uses_first_pane_path() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'mix\t1\t'
  set_fake_panes \
    mix '%1' "${repos}/alpha" \
    mix '%2' "${repos}/beta"

  check 'list: 群の判定は最初の pane の作業パス' \
    $'\talpha\nmix\t    mix  1w2p' "$(list_plain)"
}

# 19b. tasks の印をそのまま左端のマーク列へ出す。
#      マーク列は 4 桁固定。印 1 つなら 2 桁分、印なしなら 4 桁分を空白で埋める。
test_list_marks_task_status() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'wtdone\t1\t\nwtundone\t1\t\nwtpr\t1\t\nwtboth\t1\t\nbeta\t1\t'
  set_fake_panes \
    wtdone '%1' "${repos}/alpha-worktree/done" \
    wtundone '%2' "${repos}/alpha-worktree/undone" \
    wtpr '%3' "${repos}/alpha-worktree/pr" \
    wtboth '%4' "${repos}/alpha-worktree/both" \
    beta '%5' "${repos}/beta"

  check 'list: status の印をそのまま出し、マーク列 4 桁で桁が揃う' \
    $'\talpha\nwtdone\t  \u2705\ufe0fwtdone    1w1p\nwtundone\t    wtundone  1w1p\nwtpr\t  \U0001F680wtpr      1w1p\nwtboth\t\u2705\ufe0f\U0001F680wtboth    1w1p\n\tbeta\nbeta\t    main      1w1p' \
    "$(list_plain)"
}

# 19c. tasks のタスクがあれば印と表示名を tasks から取る。
#      印は空白を詰めてマーク列へ置く。
#      表示名は自動命名のセッションだけに出し、空ならブランチ名へ落ちる。手で付けた名前はそのまま。
test_list_tasks_mark_and_label() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'alpha-t2abbr\t1\t\nalpha-t2none\t1\t\nmanual\t1\t'
  set_fake_panes \
    alpha-t2abbr '%1' "${repos}/alpha-worktree/t2abbr" \
    alpha-t2none '%2' "${repos}/alpha-worktree/t2none" \
    manual '%3' "${repos}/alpha-worktree/t2abbr"

  check 'list: tasks の印と表示名を出し、手動名はそのまま' \
    $'\talpha\nalpha-t2abbr\t\u2705\U0001F680短い名前  1w1p\nalpha-t2none\t  \U0001F6A7brt2none  1w1p\nmanual\t\u2705\U0001F680manual    1w1p' \
    "$(list_plain)"
}

# 19d. tasks の印が空でも、表示名は印の列へずれず名前列に出る。
test_list_tasks_label_without_mark() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'alpha-t2nomark\t1\t'
  set_fake_panes alpha-t2nomark '%1' "${repos}/alpha-worktree/t2nomark"

  check 'list: 印が空のタスクは表示名だけを出す' \
    $'\talpha\nalpha-t2nomark\t    印なしの名前  1w1p' \
    "$(list_plain)"
}

# 20. セッションが 1 つも無い場合は空出力で正常終了する。
test_list_empty() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS='' FAKE_PANES=''

  local out rc
  out=$(list_plain)
  rc=$?
  check 'list: セッション 0 件なら空出力' '' "${out}"
  check 'list: セッション 0 件でも exit 0' 0 "${rc}"
}

# ============================================================================
# イベント/フック系 (tmuxs waiting|running|done|idle|remove)
# ============================================================================

# 15. tmux 外 (TMUX_PANE 未設定) では何もしない (no-op)。
test_no_op_outside_tmux() {
  reset
  unset TMUX_PANE
  run_hook waiting
  check 'tmux 外: マーカーを書かない' '__NONE__' "$(marker_content '%5')"
}

# 16. 各状態でマーカー内容が正しく書かれる。
test_marker_states() {
  reset
  run_hook running
  check 'running: マーカー内容 running' 'running' "$(marker_content '%5')"
  run_hook idle
  check 'idle: マーカー内容 idle' 'idle' "$(marker_content '%5')"
  run_hook waiting
  check 'waiting: マーカー内容 waiting' 'waiting' "$(marker_content '%5')"
  run_hook 'done'
  check 'done: マーカー内容 done' 'done' "$(marker_content '%5')"
}

# 終わっただけの pane (done) は待ちに数えない。帯と ⏳N は人の返事が要る pane だけで点く。
test_done_not_counted_as_waiting() {
  reset
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_PANES=$'%5 claude\n%6 claude'
  printf 'done' >"${TMUXS_MARKER_DIR}/%6"
  run_hook waiting
  check 'done は数えない: 自分の waiting だけで ⏳1' yes \
    "$(opt @tmuxs_waiting | grep -q '⏳1' && echo yes || echo no)"
  run_hook 'done'
  check 'waiting => done: @tmuxs_waiting を消灯' '__NONE__' "$(opt @tmuxs_waiting)"
  check 'waiting => done: @tmuxs_band を消灯' '__NONE__' "$(opt @tmuxs_band)"
}

# 17. remove はマーカーを削除する。
test_remove_deletes_marker() {
  reset
  run_hook idle
  run_hook remove
  check 'remove: マーカー削除' '__NONE__' "$(marker_content '%5')"
}

# 18. waiting -> running の遷移で待ち表示枠を点灯後に消灯する。
test_indicator_set_then_cleared() {
  reset

  run_hook waiting
  check 'waiting: @tmuxs_waiting に ⏳1 を点灯' yes \
    "$(opt @tmuxs_waiting | grep -q '⏳1' && echo yes || echo no)"

  run_hook running
  check 'running(waiting 解消): @tmuxs_waiting を消灯 (unset)' \
    '__NONE__' "$(opt @tmuxs_waiting)"
}

# 19. 状態が変わらないイベント (running 連発) では待ち表示枠に触れない (tmux IPC 抑制)。
test_indicator_untouched_without_change() {
  reset
  run_hook running
  : >"${FAKE_TMUX_LOG}"
  run_hook running
  check 'running => running: @tmuxs_waiting への set を発行しない' \
    '' "$(grep '@tmuxs_waiting' "${FAKE_TMUX_LOG}" || true)"
}

# 20. 複数 pane が waiting なら件数 N を点灯する。
test_indicator_counts_multiple() {
  reset
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_PANES=$'%5 claude\n%6 claude'
  printf 'waiting' >"${TMUXS_MARKER_DIR}/%6" # 別 pane が既に waiting
  run_hook waiting                           # 自分 %5 も waiting => 計 2
  check '複数 waiting: @tmuxs_waiting に ⏳2' yes \
    "$(opt @tmuxs_waiting | grep -q '⏳2' && echo yes || echo no)"
}

# 21. 黄色帯モード ON (band_enabled=1): waiting で @tmuxs_band=1 + status-style を黄色帯へ
#     直接上書きし、解消で @tmuxs_band unset + 通常 status-style へ復元する。
test_band_set_then_cleared() {
  reset

  run_hook waiting
  check 'waiting(band ON): @tmuxs_band=1 を設定' '1' "$(opt @tmuxs_band)"
  check 'waiting(band ON): status-style を黄色帯へ直接上書き' \
    'bg=#E5AF1E,fg=#000000' "$(opt status-style)"

  run_hook running
  check 'running(waiting 解消): @tmuxs_band を unset' \
    '__NONE__' "$(opt @tmuxs_band)"
  check 'running(waiting 解消): status-style を通常へ復元' \
    'bg=colour234,fg=blue,default' "$(opt status-style)"
}

# 別の pane の帯の更新が終わるまで待つ。割り込むと後から消した側が勝ち、黄色帯が点かない。
test_band_update_waits_for_lock() {
  reset

  flock "${TMUXS_MARKER_DIR}.lock" sleep 1 &
  local holder=$! started elapsed
  sleep 0.2
  started=${EPOCHREALTIME/./}
  run_hook waiting
  elapsed=$(((${EPOCHREALTIME/./} - started) / 1000))
  wait "${holder}"
  check '帯の更新: lock の解放を待ってから更新する' yes \
    "$( ((elapsed >= 500)) && echo yes || echo no)"
  check '帯の更新: 待った後に帯を点ける' '1' "$(opt @tmuxs_band)"
}

# 状態の遷移だけを、変化の前後と帯の結果つきで残す。黄色にならなかった場面を後から追うため。
test_transition_logged() {
  reset
  rm -f "${TMUXS_MARKER_DIR}.log"

  run_hook waiting
  run_hook waiting
  run_hook running
  local log="${TMUXS_MARKER_DIR}.log"
  check '遷移ログ: 状態が変わった回数だけ残す' 2 "$(wc -l <"${log}")"
  check '遷移ログ: waiting への遷移と帯の点灯を残す' yes \
    "$(grep -q '%5 =>waiting band=1$' "${log}" && echo yes || echo no)"
  check '遷移ログ: running への遷移と帯の消灯を残す' yes \
    "$(grep -q '%5 waiting=>running band=$' "${log}" && echo yes || echo no)"
}

# 22. 退避元 status-style が空文字でも band ON->OFF で黄色が残らない。
test_band_empty_style_restore() {
  reset
  : >"${FAKE_STATE_DIR}/status-style" # 空 style 環境を再現

  run_hook waiting
  check 'band/empty: status-style を黄色帯へ' \
    'bg=#E5AF1E,fg=#000000' "$(opt status-style)"

  run_hook running
  check 'band/empty 解消: 空 style へ復元 (黄色が残らない)' \
    '' "$(opt status-style)"
}

# 23. waiting のまま Claude だけ終了し remove が来なかった pane (%6) の帯を回収する。
#     手動の __cleanup でも、別 pane (%5) の状態変化でも消える。
test_stale_waiting_band_recovered() {
  local via
  for via in cleanup hook; do
    reset
    # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
    export FAKE_PANES=$'%5 claude\n%6 claude'
    TMUX_PANE='%6' run_hook waiting
    check "stale/${via}: 前提 帯が点灯" '1' "$(opt @tmuxs_band)"

    # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
    export FAKE_PANES=$'%5 claude\n%6 zsh'
    local event=running
    [[ $via == cleanup ]] && event=__cleanup
    run_hook "$event"
    check "stale/${via}: %6 のマーカーを削除" '__NONE__' "$(marker_content '%6')"
    check "stale/${via}: @tmuxs_band を unset" '__NONE__' "$(opt @tmuxs_band)"
    check "stale/${via}: status-style を通常へ復元" \
      'bg=colour234,fg=blue,default' "$(opt status-style)"
  done
}

# 19c. 印に想定外の値 (単語) が入っても、マーク列 4 桁を超えて桁を崩さない。
#      %*s は幅が負だと空白を増やす方向に効くため、クランプが無いと右列が押し出される。
test_list_clamps_unexpected_status() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'wtodd\t1\t\nwtdone\t1\t'
  set_fake_panes \
    wtodd '%1' "${repos}/alpha-worktree/odd" \
    wtdone '%2' "${repos}/alpha-worktree/done"

  check 'list: 想定外の印は捨てて 4 桁の空白に収める' \
    $'\talpha\nwtodd\t    wtodd   1w1p\nwtdone\t  \u2705\ufe0fwtdone  1w1p' \
    "$(list_plain)"
}

# 19d. 空白入りセッション名 (手動作成分) でも一覧が壊れない。
#      nameref の添字へ未クォートで渡すと `sstatus[my` になり invalid variable name で
#      set -e が一覧ごと落とす。tmuxs は自分が作っていないセッションも列挙する。
test_list_handles_spaced_session_name() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'my sess\t1\t\nwtdone\t1\t'
  set_fake_panes \
    'my sess' '%1' "${repos}/alpha" \
    wtdone '%2' "${repos}/alpha-worktree/done"

  check 'list: 空白入りセッション名でも一覧が出る' \
    $'\talpha\nmy sess\t    my sess  1w1p\nwtdone\t  \u2705\ufe0fwtdone   1w1p' \
    "$(list_plain)"
}

# 19e. 自動命名のセッションはブランチ名、手で付けた名前と detached HEAD はセッション名。
#      upstream (無ければ origin/HEAD) との差を印の後ろ・名前の前に ↑N↓M で右寄せして揃える。
#      差が無い行 (even) は空白。隠し列は素のセッション名のまま。
test_list_branch_name_and_ahead_behind() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'delta\t1\t\ndelta-feature-feat\t1\t\ndelta-big\t1\t\ndelta-det\t1\t\ndelta-even\t1\t\ndelta-up\t1\t\ncustom\t1\t'
  set_fake_panes \
    delta '%1' "${repos}/delta" \
    delta-feature-feat '%2' "${repos}/delta-worktree/feature-feat" \
    delta-big '%3' "${repos}/delta-worktree/big" \
    delta-det '%4' "${repos}/delta-worktree/det" \
    delta-even '%5' "${repos}/delta-worktree/even" \
    delta-up '%6' "${repos}/delta-worktree/up" \
    custom '%7' "${repos}/delta-worktree/big"

  check 'list: 自動命名はブランチ名 + 印の後ろに ↑↓ を右寄せ' \
    $'\tdelta\ndelta\t      \u21911 main          1w1p\ndelta-feature-feat\t    \u21911\u21932 feature/feat  1w1p\ndelta-big\t     \u219112 big           1w1p\ndelta-det\t      \u21932 delta-det     1w1p\ndelta-even\t         even          1w1p\ndelta-up\t      \u21912 up            1w1p\ncustom\t     \u219112 custom        1w1p' \
    "$(list_plain)"
}

# 19f. ↑ は緑・↓ は赤。状態色の付いた行は緑地に緑で読めなくなるので色を付けない
#      (↑↓ そのものは出す)。待ち・実行中・アイドルの 3 状態とも同じ。
test_list_ahead_behind_colors() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'delta\t1\t\ndelta-feature-feat\t1\t\ndelta-big\t1\t\ndelta-det\t1\t\ncustom\t1\t'
  set_fake_panes \
    delta '%1' "${repos}/delta" \
    delta-feature-feat '%2' "${repos}/delta-worktree/feature-feat" \
    delta-big '%3' "${repos}/delta-worktree/big" \
    delta-det '%4' "${repos}/delta-worktree/det" \
    custom '%5' "${repos}/delta-worktree/big"
  printf 'running' >"${TMUXS_MARKER_DIR}/%3"
  printf 'idle' >"${TMUXS_MARKER_DIR}/%4"
  printf 'waiting' >"${TMUXS_MARKER_DIR}/%5"

  local raw row sess want
  raw=$(run_list)
  check 'list: ↑ を緑で出す' yes \
    "$(grep -q $'^delta\t.*\033\\[32m\u21911\033\\[39m' <<<"${raw}" && echo yes || echo no)"
  check 'list: ↑ 緑に続けて ↓ を赤で出す' yes \
    "$(grep -q $'^delta-feature-feat\t.*\033\\[32m\u21911\033\\[39m\033\\[31m\u21932\033\\[39m' <<<"${raw}" && echo yes || echo no)"
  for sess in delta-big:$'\u219112' delta-det:$'\u21932' custom:$'\u219112'; do
    want=${sess#*:}
    sess=${sess%%:*}
    row=$(grep $'^'"${sess}"$'\t' <<<"${raw}")
    check "list: 状態色の行 (${sess}) には ↑↓ の色を付けない" no \
      "$(grep -q $'\033\\[3[12]m' <<<"${row}" && echo yes || echo no)"
    check "list: 状態色の行 (${sess}) でも ↑↓ は出す" yes \
      "$([[ $(strip_ansi <<<"${row}") == *"${want}"* ]] && echo yes || echo no)"
  done
}

# 19g. list 幅が限られるときは ↑↓ 列の分だけ名前列を詰め、行を list 幅に収める。
#      幅 24 => マーク 4 + ↑↓ 4 + 空白 1 + 名前 9 + 区切り 2 + '1w1p' 4。
test_list_ahead_behind_fits_width() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'delta-feature-feat\t1\t\ndelta-even\t1\t'
  set_fake_panes \
    delta-feature-feat '%1' "${repos}/delta-worktree/feature-feat" \
    delta-even '%2' "${repos}/delta-worktree/even"

  local out
  out=$(TMUXS_LIST_COLS=24 list_plain)
  check 'list: ↑↓ 列の分だけ名前列を詰める' \
    $'\tdelta\ndelta-feature-feat\t    \u21911\u21932 feature..  1w1p\ndelta-even\t         even       1w1p' \
    "${out}"
  check 'list: ↑↓ 列があっても行が list 幅 (24) に収まる' 24 \
    "$(printf '%s\n' "${out}" | tail -n1 | cut -f2- | awk '{print length($0)}')"
}

# 19h. 親リポジトリの HEAD へ取り込み済みの worktree は ↑↓ 列に印を出し、紫にする。
#      未取り込み・コミットの無い worktree・親リポジトリ自身には出さない。
test_list_merged_mark() {
  clear_markers
  # lint-ignore: uppercase 偽 tmux が読む env 名は fake 側と揃える必要があり小文字化できない
  export FAKE_SESSIONS=$'eps\t1\t\neps-fin\t1\t\neps-wip\t1\t\neps-new\t1\t'
  set_fake_panes \
    eps '%1' "${repos}/eps" \
    eps-fin '%2' "${repos}/eps-worktree/fin" \
    eps-wip '%3' "${repos}/eps-worktree/wip" \
    eps-new '%4' "${repos}/eps-worktree/new"

  check 'list: 取り込み済みの worktree だけに印を出す' \
    $'\teps\neps\t      main  1w1p\neps-fin\t    \uf419 fin   1w1p\neps-wip\t      wip   1w1p\neps-new\t      new   1w1p' \
    "$(list_plain)"
  check 'list: 印を紫で出す' yes \
    "$(grep -q $'^eps-fin\t.*\033\\[35m\uf419\033\\[39m' <<<"$(run_list)" && echo yes || echo no)"
}

# __fetch 用。clone 元 (remote) を進めて、clone 側の origin/main が追従するかを見る。
# clone 直後は FETCH_HEAD が無い (= 直近の fetch 扱いにならない)。
setup_fetch_repos() (
  set -e
  tgit init -q -b main "${repos}/remote"
  tgit -C "${repos}/remote" commit -q --allow-empty -m r0
  tgit clone -q "${repos}/remote" "${repos}/clone"
  tgit -C "${repos}/clone" worktree add -q "${repos}/clone-worktree/wt" -b wt
)

# 20b. __fetch はセッションの repo を fetch し、origin の記録を最新にする。
#      worktree は親 repo と同じ記録を使うので、どちらから辿っても 1 回で済む。
#      origin の無い repo (alpha) や git 管理外が混ざっても失敗しない。
test_fetch_updates_origin() {
  clear_markers
  set_fake_panes \
    clone '%1' "${repos}/clone" \
    clwt '%2' "${repos}/clone-worktree/wt" \
    alpha '%3' "${repos}/alpha" \
    solo '%4' "${tmpdir}/plain"
  tgit -C "${repos}/remote" commit -q --allow-empty -m r1

  local rc
  PATH="${fakebin}:${PATH}" "${tmuxs_bin}" __fetch
  rc=$?
  check 'fetch: exit 0 (origin 無し・管理外が混ざっても)' 0 "${rc}"
  check 'fetch: origin/main が remote の先頭へ追従する' \
    "$(git -C "${repos}/remote" rev-parse HEAD)" \
    "$(git -C "${repos}/clone" rev-parse refs/remotes/origin/main)"
}

# 20c. 直近 (5 分以内) に fetch 済みの repo は飛ばす。一覧を開くたびにネットワークへ出ない。
test_fetch_skips_recently_fetched() {
  clear_markers
  set_fake_panes clone '%1' "${repos}/clone"
  local before
  before=$(git -C "${repos}/clone" rev-parse refs/remotes/origin/main)
  tgit -C "${repos}/remote" commit -q --allow-empty -m r2

  PATH="${fakebin}:${PATH}" "${tmuxs_bin}" __fetch
  check 'fetch: 5 分以内に fetch 済みなら fetch しない' \
    "${before}" "$(git -C "${repos}/clone" rev-parse refs/remotes/origin/main)"
}

main() {
  # 各テストを最後まで実行して集計するため、あえて -e は付けない。
  set -uo pipefail
  if ! "${tmuxs_bin%/*}/tmux-sandbox" --inside; then
    exec "${tmuxs_bin%/*}/tmux-sandbox" "${BASH_SOURCE[0]}" "$@"
  fi

  local tmpdir
  tmpdir=$(mktemp -d)
  # shellcheck disable=SC2064 # local 変数を EXIT 時に確実に消すため定義時に展開する
  trap "rm -rf '${tmpdir}'" EXIT

  # 実 marker (XDG_RUNTIME_DIR 配下) を触らないよう一時ディレクトリへ隔離する。
  # lint-ignore: uppercase tmuxs / tmux が読む env 名は呼ばれる側が決める
  export TMUXS_MARKER_DIR="${tmpdir}/markers"
  mkdir -p "${TMUXS_MARKER_DIR}"

  # git 探索が tmpdir より上へ出ないようにし、開発者のグローバル/システム設定
  # (commit.gpgsign, core.hooksPath, init.templateDir 等) も切り離す。
  # lint-ignore: uppercase git が読む env 名は git が決める
  export GIT_CEILING_DIRECTORIES="${tmpdir}"
  # lint-ignore: uppercase git が読む env 名は git が決める
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

  local fakebin
  local repos="${tmpdir}/repos"
  setup_fake_tmux
  setup_test_repos || {
    printf '==> Error: setup_test_repos に失敗した\n' >&2
    exit 1
  }
  setup_fetch_repos || {
    printf '==> Error: setup_fetch_repos に失敗した\n' >&2
    exit 1
  }

  local pass=0 fail=0

  # 管理サブコマンド系は TMUX 未設定の素の環境で動かすため hook 系より先に実行する
  # (hook 系の reset が TMUX='fake' 等を export して環境を汚すのを避ける)。
  test_kill_other_session
  test_kill_current_session_with_other
  test_kill_only_session
  test_list_pads_and_marks_attached
  test_preview_stacks_panes
  test_cleanup_removes_dead_markers
  test_cleanup_logged
  test_cleanup_skips_foreign_pane_list
  test_list_state_color_and_sort
  test_preview_state_band
  test_switch_focuses_waiting_pane
  test_switch_no_waiting_keeps_active
  test_list_groups_by_repository
  test_list_waiting_keeps_order
  test_list_pos_first_waiting_row
  test_open_cursor_on_waiting_row
  test_list_truncates_to_width
  test_list_groups_by_name_not_count
  test_list_no_repo_group_last
  test_list_repo_name_edge_layouts
  test_list_aligns_fullwidth_name
  test_list_truncates_fullwidth_name
  test_list_aligns_emoji_name
  test_list_clamps_min_name_width
  test_list_uses_first_pane_path
  test_list_marks_task_status
  test_list_tasks_mark_and_label
  test_list_tasks_label_without_mark
  test_list_clamps_unexpected_status
  test_list_handles_spaced_session_name
  test_list_branch_name_and_ahead_behind
  test_list_ahead_behind_colors
  test_list_ahead_behind_fits_width
  test_list_merged_mark
  test_list_empty
  test_fetch_updates_origin
  test_fetch_skips_recently_fetched

  # イベント/フック系 (各テストは reset で TMUX='fake' / TMUX_PANE='%5' を export)。
  test_no_op_outside_tmux
  test_marker_states
  test_remove_deletes_marker
  test_indicator_set_then_cleared
  test_indicator_untouched_without_change
  test_indicator_counts_multiple
  test_done_not_counted_as_waiting
  test_band_set_then_cleared
  test_band_update_waits_for_lock
  test_transition_logged
  test_band_empty_style_restore
  test_stale_waiting_band_recovered

  printf '\n%d passed, %d failed\n' "${pass}" "${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
