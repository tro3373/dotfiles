# Bookmark Edit

起動中の Chrome のブックマークを nvim の buffer で編集する仕組み。
`:w` で、変えた所だけを Chrome に反映。

- 相対パスとコマンドは、この README のあるディレクトリ (`extension/bookmark-edit`) が基準
- nvim は Chrome の拡張と直接は話せないので、`host.py` が間に入る
  - nvim <=> `host.py`: unix socket
  - `host.py` <=> 拡張: Chrome の native messaging

## 入れ方

1. `./install.sh` を実行 (native messaging host の登録)
2. 使うプロファイルごとに `chrome://extensions` を開く
3. 右上の「デベロッパーモード」を ON
4. 「パッケージ化されていない拡張機能を読み込む」で、このディレクトリを選択

- 前提:
  - `python3`
  - この repo の nvim の設定 (`apps/nvim/nvim`)。`:ChromeBookmarks` は起動時に読み込み済みで、追加の設定は不要
    - 別の設定の nvim では、`lua/features/chrome_bookmarks.lua` を写して `init.lua` から `require`
- 登録されるのは、このディレクトリの `host.py` の絶対パス
  - repo を移したら `install.sh` を再実行
  - 消す予定の checkout (worktree) からは登録しない
- 更新したら `chrome://extensions` で拡張を再読み込み

## 使い方

- プロファイルの名前は、Chrome にログイン中のアカウントのメールアドレス
  - ログインしていなければ、拡張が作る `local-` で始まる値。引数なしの `:ChromeBookmarks` で開いた buffer の名前に出る
- 既定とは別の user data dir で動く Chrome は対象外 (`install.sh` が登録するのは既定の場所だけ)
- `$CHROME_PROFILE` に、普段使うプロファイルの名前か、その前方を入れておくと引数を省ける

| 操作 | 内容 |
| --- | --- |
| `:ChromeBookmarks <名前の前方>` | 前方が一致するプロファイルを開く |
| `:ChromeBookmarks` | `$CHROME_PROFILE` のプロファイルを開く。未設定なら、接続中の物を開く (複数なら選択) |
| `:w` | 差分を反映 |
| `:w <ファイル名>` | 反映せず、ファイルに退避 |
| `:e!` | Chrome の内容を読み直し |

- buffer 名は `chrome-bookmarks://<プロファイル>`
- 消える物がある `:w` は、確認が出る (既定は No)
- 開いた後に Chrome 側で変更があると、`:w` は何も反映しない
  - `:w <ファイル名>` で退避し、`:e!` で読み直してから編集し直し

## 書式

```
/1 Bookmarks bar/
  /12 Work/
    /34 Wiki    https://wiki.example.com/
    /35 https://no-title.example/
```

- 字下げは半角空白 2 個で 1 段
  - フォルダの行で `o` を打つと、そのフォルダの中に行が入る
- フォルダは末尾に `/`
- ブックマークは `題名    URL`。題名が無ければ URL だけ
- `/<id> ` は画面では非表示。行を移すと id も一緒に移動
  - id のある行の移動は、移動・改名として反映 (追加日は維持)
  - id の無い行は新規
  - 同じ id の行が複数あれば、元のフォルダにある行が本体で、他は新規
    - 元のフォルダに 2 行以上あるか、1 行も無ければ、中身を変えていない行が本体。それも決まらなければ一番上の行
- `:w` より前へは undo できない。`:w` の前の内容は backup に残る
- 行の削除はブックマークの削除。フォルダの行を消すときは、中の行もまとめて削除
- 最上位のフォルダは変更・追加・削除・並べ替えが不可
- URL は `scheme://...`、または `javascript:` `data:` `mailto:` `about:` `chrome:` `tel:` `magnet:` `blob:` `view-source:` で始まる形
  - 既にあるブックマークは、URL を変えなければどの形でも改名・移動が可能
- URL は Chrome が正規化した形で読み直し (例: ホスト名の小文字化)

## backup からの復元

- `:w` は反映の前に、直前の内容を HTML に保存
  - 置き場: nvim の `:echo stdpath('state')` の下の `chrome-bookmarks/<プロファイル>/`
  - 古い物から自動で削除。残す数は `chrome_bookmarks.lua` の `keep_backups`
- 戻し方: `chrome://bookmarks` の右上のメニューから「ブックマークをインポート」で HTML を選択
  - 追加の読み込みであり、置き換えではない。必要な物を移して使用

## うまくいかないとき

| 症状 | 確認すること |
| --- | --- |
| 接続できる Chrome が無い | そのプロファイルの Chrome の起動、拡張の読み込み、`install.sh` の実行。拡張は定期的に接続し直すので、直後なら 1 分待つ |
| 上を満たしても接続できない | `chrome://extensions` の「Service Worker」の console のエラー |
| 「保存の結果が分かりません」 | `:e!` で現在の内容を確認し、足りなければ backup から復元 |
| 「request is ... over the ... byte limit」 | `:w` は変更の量によらずブックマーク全件を送る。全件の量が Chrome の message の上限を超えていて、小分けにしても反映不可。Chrome の画面で減らしてから開き直す |

## 開発

- 自動テスト: repo の `make test`
- 実 Chrome を通す確認: `node extension/bookmark-edit/test/live.mjs`
  - 使い捨ての user data dir と HOME で Chrome を起動。普段の Chrome には触れない
  - 別の Chrome を使うときは `CHROME_BIN` で指定
- このディレクトリに `_` で始まるファイル (`__pycache__` など) があると、Chrome が読み込みを拒否

| ファイル | 役割 |
| --- | --- |
| `plan.js` | 現在の木と編集後の木から、操作列を作る |
| `background.js` | `chrome.bookmarks` の読み書きと host との接続 |
| `host.py` | 拡張と nvim の中継 |
| `install.sh` | host の登録 |
| `apps/nvim/nvim/lua/features/chrome_bookmarks.lua` | buffer の表示・解析・backup |
