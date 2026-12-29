---
name: add-setup
description: bin/setup 出来る app を追加する
disable-model-invocation: true
user-invocable: true
model: opus
effort: xhigh # 努力レベル
---

# .dot に新しい app を追加する

`.dot` のアプリ導入は `apps/{name}/config` が単位。
ここに関数を書くと `bin/setup` が拾って実行する。
コードを読み直さずに新規追加できるようにまとめる。

## 最短手順

```sh
bin/newapp {name}      # apps/{name}/config の雛形を生成（生成後にvimで開くか聞かれる）
# → config の関数を埋める（下記）
bin/setup {name}       # デフォルトは dry-run。何が起きるか表示するだけ
bin/setup -e {name}    # -e/--exec で実際に実行
```

`bin/newapp` を使わず、config を手で作ってもよい。
雛形の中身は、OS 標準の pkg manager で入れる `install_common` の 1 行だけ。
一部の OS にだけ対応する app では、この行を消して `install_{os}` を書く。

## config の仕組み

- `apps/{name}/config` は `bin/setup` が **source して関数を呼ぶライブラリ**。
  - 単体実行スクリプトではない。
- 中身は `#!/usr/bin/env bash` + 関数定義のみ。**`main()` は書かない**。
  - editor/lint hook が「main が無い」と警告することがあるが、この形式では無視する（既存の全 config が同じ形）。
- **対応する OS の関数だけ書く**。`install_{os}` も `install_common` も無い OS は、未対応になる。

## 定義する関数

| 関数 | 役割 |
|---|---|
| `install_common` | `install_{os}` を書いていない OS のインストール。OS 標準の pkg manager に app 名と同じ名前のパッケージがあるなら `install_common() { install_via_os_default; }`。名前が違うなら `def_install {pkg}` |
| `install_arch` / `install_mac` / `install_ubuntu` / `install_wsl` / `install_msys` / `install_cygwin` / `install_redhat` | その OS だけのインストール。1 つの OS にだけ対応する app は、`install_common` を書かずにこれだけ書く |
| `setting_common` / `setting_{os}` | インストール後の設定（configファイル配置など） |
| `install_depends` | 導入の前に要る app の名前を `echo` する。この config の app が導入済みなら、依存先を入れない |
| `setting_depends` | 設定と実行時に要る app の名前を `echo` する。この config の app が導入済みでも、依存先を入れる |
| `is_installed` | スキップ判定（default: `has_or_local_package "$app"`）。**install名 ≠ 実行コマンド名なら上書き**（後述） |

対応しない OS を関数で書くのは、書かないと別の関数が走る OS だけ:

- `install_common` があるのに、対応しない OS: `install_msys() { not_supported; }`
  - `not_supported` は、未対応と表示し、その app の設定も飛ばす
- `setting_common` があるのに、設定しない OS: `setting_msys() { no_settings; }`
  - `no_settings` は、設定が無いと表示するだけ
- `install_arch` などがあるのに、その OS の WSL では対応しないとき: `install_wsl() { not_supported; }`

### dispatch の挙動（重要）

`bin/setup` は、次の順で最初に見つかった関数を 1 つだけ呼ぶ:

1. `install_{os}`
   - WSL では `install_wsl`、無ければディストリビューションの関数 (`install_arch` など)
2. `install_common`
3. どちらも無ければ、未対応として何も入れず、設定もしない

導入済みの app では、`-f` を付けない限り `install_*` を探さず、設定だけを行う。

`setting_*` も同じ順で探す。どちらも無ければ何もしない。

つまり **arch/mac だけ `install_*` を書き、共通の設定配置は `setting_common` に置く**のが定番（`setting_arch` を書かなくても `setting_common` が走る）。

### 依存と失敗の扱い

- 依存は、依存の依存まで先に入れる。1 回の実行で各 app は 1 回だけ処理する
  - 依存先と同じ名前のコマンドが PATH にあれば、依存先は入っているとみなして処理しない
    - `install_depends` と `setting_depends` のどちらでも同じ。依存先の `is_installed` は見ない
  - OS で変わる依存は、関数の中で分岐する（例: `apps/neovide/config`）
  - 依存が循環すると、何も入れずに終わる
- app ごとに別の subshell で動く
  - 変数・関数・cwd は次の app に残らない
  - `export` した環境変数だけは、その app が成功したら `bin/setup` が次の app へ引き継ぐ
- 途中の手順が失敗すると、その app の残りの手順を止める
  - その app に依存する app は飛ばし、ほかの app は続ける
  - 最後に、失敗した app と飛ばした app の一覧を出し、終了コード 1 で終わる
  - 導入の手順が成功しても `is_installed` が偽のままなら、失敗に数える
  - 失敗してよい手順には `|| :` を付ける
  - `install_*` や `setting_*` の中で自作の関数を呼ぶとき、`|| return 1` を付けない
    - 付けると、bash はその関数の途中の失敗で止まらず、次の行へ進む

### `is_installed`（スキップ判定）— install名 ≠ 実行コマンド名 に注意

`bin/setup` は **ディレクトリ名 = app名 = 実行コマンド名** を暗黙の前提にしている。
default の `is_installed` は `has_or_local_package "$app"`、つまり **app名を実行コマンドとみなして** 導入済みかを判定する。

インストールするパッケージ名と実行コマンド名がズレる app は、default では判定を外す。
その場合は config で `is_installed` を上書きし、実行コマンド名で判定する:

```bash
# apps/hunkdiff/config — install=hunkdiff / 実行コマンド=hunk のケース
is_installed()   { has hunk; }
install_common() { npm_install hunkdiff; }
```

- `is_installed` は config の先頭（shebang の直後）に書く。
- 実行コマンド名 = ディレクトリ名 のとき（例: `apps/hunk` で実行コマンドも `hunk`）は default のままでよい。上書き不要。
- 実行コマンドを持たない GUI アプリ等はパスの存在で判定する（例: `is_installed() { [[ -e /Applications/Foo.app ]]; }`）。
- mac の cask で .app 名が分からないときは `brew list --cask {cask} >/dev/null 2>&1` で判定する（例: `apps/grok-bot/config`）。

既存の上書き例:

| app（=ディレクトリ名） | 実行コマンド | is_installed |
|---|---|---|
| `aria2` | `aria2c` | `is_installed() { has aria2c; }` |
| `fcitx5-mozc` | `fcitx5` | `is_installed() { has fcitx5; }` |
| `postgres` | `psql` | `is_installed() { has psql; }` |

## べき等化の定番

```bash
install_common() {
  if has {cmd}; then
    return
  fi
  exe ...
}
```

## ヘルパー早見表

定義は `bin/lib/setup/funcs_{役割}` にある（例: symlink とバックアップは `funcs_file`、ダウンロードは `funcs_download`）。`funcs` がまとめて読み込むので、config で source しない。

| ヘルパー | 用途 |
|---|---|
| `exe 'cmd'` | 実行ラッパー。中身は `eval "$*"`。dry-run 時はログ表示のみで実行しない。パイプ可。`exe export FOO=1` も可（eval なので現在シェルに残る） |
| `exe_argv cmd args...` | 引数を渡されたまま実行する。dry-run 時はログ表示のみ。パスや URL など、空白や記号を含みうる値を渡すときに使う。パイプ・リダイレクト・`&&` は使えない |
| `has {cmd}` | `command -v`。べき等判定に使う |
| `is_dry` `is_arch` `is_mac` `is_wsl` `is_ubuntu` `is_redhat` `is_win` `is_arm` | 環境判定 |
| `def_install {pkg}` / `install_via_os_default` | OS標準の pkg manager で入れる（pacman/yay / brew / apt…） |
| `go_install pkg@ver` / `npm_install` | 言語別インストール |
| `github` `github_user_local` `dl` `dl_untar` `dl_unzip` `dl_gh_release` | ダウンロード / GitHub リリース取得 |
| `make_link_dot2home` `make_lnk_with_bkup` `make_link_to_bin` | symlink 作成（バックアップ付き） |
| `add_path {dir}` `tee_to_works_zsh` `sudo_tee` `cat_you_need_to {file}` | 設定・PATH の書き込み |
| `log` `dlog`(debug) `elog`(error) `ilog` | ログ出力 |

config 内で `$app_dir`（= `apps/{name}`）を参照するときは shellcheck が変数未定義と誤検知するので、その行の前に `# shellcheck disable=SC2154` を付ける。

## bin/setup の実行オプション

| コマンド | 動作 |
|---|---|
| `bin/setup {app}` | **デフォルト dry-run**（`dry_run=1`）。実行せず表示だけ |
| `bin/setup -e {app}` | `--exec`。実際に実行 |
| `bin/setup -f {app}` | `--force`。インストール済みでも強制実行 |
| `bin/setup -v {app}` | `--view`。config を vim で開く |
| `bin/setup -d {app}` | `--debug`。`dlog` を表示 |

**新規追加後は必ず `bin/setup {app}`（dry-run）で、意図した install コマンドと symlink が出るか確認してから `-e` する。**

## 実例（既存 config を見るのが早い）

- `apps/ghq/config` … `go_install` 1行 + gitconfig 追記
- `apps/wezterm/config` … arch=`def_install` / mac=`brew --cask` / `make_lnk_with_bkup` で `~/.config/wezterm` に配置。config を `~/.config` へ symlink する app の手本
- `apps/sops/config` … `install_depends` で go と age を先に入れてから `go_install`
- `apps/debtap/config` … arch 専用（`install_arch` だけを書く）
- `apps/nix/config` … `has` でべき等化 + `exe 'curl … | sh …'`

## 落とし穴

1. **`main()` は書かない** — config はライブラリ。hook の main 警告は無視する。
2. **`~/.works.zsh` を消さない・直接汚さない** — マシン固有のローカル設定（PATH追加・秘密・completion）が入る `chmod 700` のファイル。多数の app config がここに追記する。PATH や env を永続化したいときは `add_path` / `tee_to_works_zsh` でここに足す。
3. **shell profile を直接いじらない** — PATH は `apps/zsh/.zsh/` 側で管理する（例: nix は `NIX_INSTALLER_NO_MODIFY_PROFILE=1` でインストーラに profile を触らせず、`90.additional.zsh` で `~/.nix-profile/etc/profile.d/nix.sh` を source して通す）。
4. **ディレクトリ名 = 実行コマンド名 を暗黙前提にしている** — 違うなら `is_installed` を上書きしないと導入済み判定を外す（「定義する関数」の `is_installed` 節を参照）。
5. **GNOME Wayland では `wl-paste --watch` が使えない** — mutter は data-control protocol 非対応。クリップボード監視は XWayland 側 (clipnotify + xclip) で代替する（例: `apps/cliphist-tui`）。

## よく使う追加パターン

| やりたいこと | 書き方 | 手本 |
|---|---|---|
| systemd user service で常駐 | unit を `apps/{name}/` に置き `~/.config/systemd/user/` へ `make_lnk_with_bkup` → `daemon-reload` → `enable --now`。GUI 環境依存なら `WantedBy=graphical-session.target` | `apps/cliphist-tui/config` |
| 常駐から呼ぶ自作スクリプト | `apps/{name}/` に置き `make_link_to_bin` で `~/bin` へ。unit からは `%h/bin/<script>` で参照 | `apps/cliphist-tui/config` |
| GNOME のショートカット登録 | `gset_ key add "<name>" "<binding>" "<command>"`（name で冪等、dry-run 対応）。既定キーとぶつかるなら先に `gsettings_if_needed` で外す | `apps/cliphist-tui/config` |
| 導入後の使い方・仕組みの説明 | config に、他の関数と並べて `tips() { cat <<'EOF' ... EOF; }` を定義するだけ。`bin/setup` が `setting_*` を実行した後に `tips` を呼び、出力に色を付ける。`install_*` や `setting_*` の中から `tips` を呼ぶと 2 回表示される。``` で囲んだ行はコマンドとして別の色になる。「なぜこの構成か」もここに書く | `apps/sops/config`, `apps/cliphist-tui/config` |
