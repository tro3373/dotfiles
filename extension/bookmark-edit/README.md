# Bookmark Edit

起動中の Chrome のブックマークを、ディレクトリのように nvim の buffer で編集する仕組み。
`:w` で、変えた所だけを Chrome に反映。

- パスの基準
  - `./install.sh`: この README のあるディレクトリ (`extension/bookmark-edit`)
  - `apps/` か `extension/` で始まるパスと、`make`: repo の最上位
- nvim は Chrome の拡張と直接は話せないので、`host.py` が間に入る
  - nvim <=> `host.py`: unix socket
  - `host.py` <=> 拡張: Chrome の native messaging
- Chrome の画面の中でも編集できる。拡張のページに端末を出し、`host.py` が起動した手元の nvim をつなぐ

## 入れ方

1. nvim で `:ChromeBookmarks` を実行し、登録の確認に Yes
   - `install.sh` が動き、native messaging host (Chrome が起動する中継のプログラム) を登録
   - このディレクトリのパスがクリップボードに入る
2. 使うプロファイルごとに `chrome://extensions` を開く
3. 右上の「デベロッパーモード」を ON
4. 「パッケージ化されていない拡張機能を読み込む」で、このディレクトリを選択

- 登録は PC に 1 回で、全プロファイルに効く。拡張の読み込みはプロファイルごと
- 2 つ目以降のプロファイルを足すとき: `:ChromeBookmarks <メールアドレス>` で、パスのコピーと手順の表示
- `chrome_bookmarks.lua` を別の nvim の設定に写して使うときは、登録の確認が出ない。`./install.sh` を実行して登録

- 前提:
  - `python3`
  - この repo の nvim の設定 (`apps/nvim/nvim`)。`:ChromeBookmarks` は起動時に読み込み済みで、追加の設定は不要
    - 別の設定の nvim では、`apps/nvim/nvim/lua/features/chrome_bookmarks.lua` を、その設定の `lua/features/` に写して `init.lua` から `require`
      - プロファイルの選択に fzf を使うには、nvim の plugin `junegunn/fzf` と `fzf` コマンドも要る。plugin が無ければ番号で選ぶ画面になる
- 登録されるのは、このディレクトリの `host.py` の絶対パス
  - repo を移したら、`:ChromeBookmarks` の確認に Yes で再登録し、拡張も新しい場所から読み込み直す
    - 確認が出るのは、接続できないときだけ。移す前からの接続が残っていれば、Chrome を再起動してから実行
  - 消す予定の checkout (worktree) からは登録しない
- `git pull` や編集でこのディレクトリのファイルが変わったら、プロファイルごとに `chrome://extensions` で拡張を再読み込み (Chrome は自動で読み直さない)

## 使い方

- プロファイルの名前は、Chrome にログイン中のアカウントのメールアドレス
  - ログインしていなければ、拡張が作る `local-` で始まる値。`:ChromeBookmarks` の選択肢と、開いた画面の一番上に出る
- 既定とは別の user data dir で動く Chrome は対象外 (`install.sh` が登録するのは既定の場所だけ)
- 開くと最上位のフォルダが並ぶ。フォルダごとに 1 つの buffer
  - 画面の一番上に、プロファイルの名前と今いるフォルダの場所

### Chrome の中で開く

| 開き方 | 画面 | `Ctrl-W` |
| --- | --- | --- |
| `chrome://bookmarks` を開く (`Ctrl-Shift-O` も同じ) | タブ | Chrome がタブを閉じる |
| 拡張のアイコンを押す | 専用ウィンドウ | nvim に届く |

- タブでは `Ctrl-T`・`Ctrl-N`・`Ctrl-Tab`・`Ctrl-PageUp` も Chrome が先に取る。画面の分割など `Ctrl-W` を使う編集は専用ウィンドウで行う
- nvim を終えると、タブかウィンドウも閉じる
- 未保存の編集があると、題名の先頭に `●` が付き、閉じる前に Chrome が確認を出す
- `Ctrl-Shift-V` で貼り付け
- Chrome 標準のブックマークの画面は、拡張を入れている間は開けない
- 動くのは普段の設定の nvim。`:!` などで PC のコマンドも打てるので、Chrome を触れる人は端末も触れる

### nvim で開く

| 操作 | 内容 |
| --- | --- |
| `:ChromeBookmarks` | 接続中のプロファイルから fzf で選んで開く。1 つだけならそのまま開く |
| `:ChromeBookmarks <名前の前方>` | 前方が一致するプロファイルを開く。接続していなければ、拡張の読み込み方を表示 |
| `<CR>` | フォルダの行: 中に入る。ブックマークの行: そのプロファイルの Chrome で開く |
| `-` | 上のフォルダに戻る |
| `:w` | 変更の一覧を確認してから、全フォルダの編集をまとめて反映 |
| `:w <ファイル名>` | 反映せず、開いているフォルダの行をファイルに退避 |
| `:e!` | 開いているフォルダの編集を捨てて読み直し |

- 消える物がある `:w` の確認は、既定が No
- 開いた後に Chrome 側で変更があると、`:w` は何も反映しない
  - 残したい行を `:w <ファイル名>` で退避し、`:e!` で読み直してから編集し直し
  - このときの `:e!` は、他のフォルダの編集も捨てる。捨てる前に確認が出る

## 編集のしかた

```
Docs/
社内 Wiki    https://wiki.example.com/
https://no-title.example/
```

| したいこと | 操作 |
| --- | --- |
| 並べ替え | `dd` して `p`。上からの行の順番が、Chrome の並び順になる |
| 別のフォルダへ移動 | `dd` して、移動先のフォルダを開いて `p`。フォルダは中身ごと移る |
| 改名・URL の変更 | 行を書き換える |
| ブックマークの追加 | `題名    URL` の行を足す。題名が無ければ URL だけ |
| フォルダの追加 | `名前/` の行を足す。中に入れるのは `:w` の後 |
| 削除 | `dd`。フォルダは中身ごと消える |
| 複製 | `yy` して `p`。フォルダは中身ごと複製。複製したフォルダに入れるのは `:w` の後 |

- 移動の途中 (`dd` してから `p` する前) に `:w` すると、削除として扱う。確認の一覧に「削除」と出る
- 行頭には `/34@ab12 ` のような目印が非表示で付く。行を移すと一緒に移動
  - `34`: Chrome がブックマークとフォルダに付ける id
  - `ab12`: プロファイルの名前から作る 4 文字。別のプロファイルの同じ id と区別する
  - 付いている行は、改名や移動をしても同じブックマークのまま (追加日は維持)
  - 付いていない行は新規
  - 同じ id の行が複数あれば、元のフォルダにある行が本体で、他は新規
    - 元のフォルダに 2 行以上あるか、1 行も無ければ、題名と URL を変えていない行が本体。それも決まらなければ、最上位のフォルダから順に見て最初の行
- フォルダを、そのフォルダ自身の中へは移せない (`:w` がエラーになる)
- 消すフォルダの中に、足した行か移してきた行があると、`:w` はエラーになる。消すなら、先にその行を消す
- `:w` より前へは undo できない。`:w` の前の内容は backup に残る
- 最上位のフォルダは変更・追加・削除・並べ替えが不可
- 別のプロファイルへは、ブックマークの行だけを貼り付けられる (新規として追加)。フォルダは不可
- URL は Chrome が正規化した形で読み直し (例: ホスト名の小文字化)

## backup からの復元

- `:w` は反映の前に、直前の内容を HTML に保存
  - 置き場: nvim の `:echo stdpath('state')` の下の `chrome-bookmarks/<プロファイル>/`
  - 古い物から自動で削除。残す数は `chrome_bookmarks.lua` の `keep_backups`
- 戻し方: `chrome://settings/importData` の読み込み元で、ブックマークの HTML ファイルを選択
  - 追加の読み込みであり、置き換えではない。必要な物を移して使用

## うまくいかないとき

| 症状 | 確認すること |
| --- | --- |
| 接続できる Chrome が無い | そのプロファイルの Chrome の起動と、`:ChromeBookmarks` が出す手順。拡張は定期的に接続し直すので、直後なら 1 分待つ |
| 上を満たしても接続できない | `chrome://extensions` の「Service Worker」の console のエラー |
| Chrome の画面に「nvim が見つかりません」 | `nvim` の場所が Chrome の `PATH` にあるか。端末と Chrome で `PATH` が違うことがある |
| 「保存の結果が分かりません」 | `:e!` で現在の内容を確認し、足りなければ backup から復元 |
| 「request is ... over the ... byte limit」 | `:w` は変更の量によらずブックマーク全件を送る。全件の量が Chrome の message の上限を超えていて、編集を何回かの `:w` に分けても反映不可。`chrome://extensions` で拡張を無効にし、`chrome://bookmarks` で減らしてから有効に戻す |

## 開発

- 自動テスト: repo の `make test`
- 実 Chrome を通す確認: `node extension/bookmark-edit/test/live.mjs`
  - 使い捨ての user data dir と HOME で Chrome を起動。普段の Chrome には触れない
  - 別の Chrome を使うときは `CHROME_BIN` で指定
- このディレクトリに `_` で始まるファイル (`__pycache__` など) があると、Chrome が読み込みを拒否

| ファイル | 役割 |
| --- | --- |
| `plan.js` | 現在の木と編集後の木から、操作列を作る |
| `background.js` | `chrome.bookmarks` の読み書き、ページを開く処理、host との接続 |
| `terminal.html` `terminal.css` `terminal.js` | Chrome の中の端末のページ |
| `vendor/` | 端末を描く xterm.js の写し |
| `host.py` | 拡張と nvim の中継。端末のページには nvim を起動してつなぐ |
| `install.sh` | host の登録 |
| `apps/nvim/nvim/lua/features/chrome_bookmarks.lua` | buffer の表示・解析・backup |
