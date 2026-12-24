vim.g.terminal_ansi_colors = nil -- Disable Neovim's automatic handling of ANSI color codes within the terminal.
vim.opt.termguicolors = true -- ターミナル環境用に256色を使えるようにする
-- if vim.opt.term == 'screen-256color' then
-- if vim.fn.getenv("TERM") == "screen-256color" then
--   -- 背景の塗り潰しは行わない(Not Work)
--   vim.opt.t_ut = ''
-- end

-- 全角スペースを分かりやすく表示する
-- vim.api.nvim_set_hl(0, 'ZenkakuSpace', {cterm = 'underline', ctermfg = 'lightmagenta', guibg = 'lightmagenta'})
-- vim.regex_pattern["ZenkakuSpace"] = "/　/"
vim.api.nvim_create_augroup("extra-whitespace", {})
aug({
  events = { "VimEnter", "WinEnter" },
  group = "extra-whitespace",
  cb = [[call matchadd('ExtraWhitespace', '[\u00A0\u2000-\u200B\u3000]')]],
})
-- 半角の濁点・半濁点 (U+FF9E/FF9F) を、前の文字ごと同じ色で出す。
-- nvim は前の文字と 1 セルにまとめ、tmux は 1 セルずつ数える。
-- このため含む行より下で、描画とカーソル位置が 1 列ずれる。
-- matchadd でなく extmark で付ける。
-- 正規表現は、まとめられた文字を [] や . で前の文字ごと吸収し、色を付ける位置に当たらない。
local halfwidth_marks_ns = vim.api.nvim_create_namespace("halfwidth-sound-marks")
local halfwidth_marks = { "\u{FF9E}", "\u{FF9F}" }
local function mark_halfwidth_sound_marks(buf)
  vim.api.nvim_buf_clear_namespace(buf, halfwidth_marks_ns, 0, -1)
  for lnum, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    for _, m in ipairs(halfwidth_marks) do
      local s = line:find(m, 1, true)
      while s do
        local base = s > 1 and s - 1 + vim.str_utf_start(line, s - 1) or s
        vim.api.nvim_buf_set_extmark(buf, halfwidth_marks_ns, lnum - 1, base - 1, {
          end_col = s - 1 + #m,
          hl_group = "ExtraWhitespace",
        })
        s = line:find(m, s + #m, true)
      end
    end
  end
end
aug({
  events = { "BufWinEnter", "TextChanged", "TextChangedI" },
  group = "extra-whitespace",
  cb = function(args)
    mark_halfwidth_sound_marks(args.buf)
  end,
})
aug({
  events = { "ColorScheme" },
  group = "extra-whitespace",
  cb = [[highlight default ExtraWhitespace ctermbg=darkmagenta guibg=darkmagenta]],
})

-- syntax は nvim 既定で有効 (g:syntax_on=1)。明示 `syntax enable` は冗長なだけでなく、
-- 起動時に init 途中で引数ファイルを早期ロードさせ、SwapExists autocmd / directory の
-- 設定前に swap プロンプトを出してしまう (下の swapchoice-readonly が効かなくなる) ため呼ばない。
-- vim.cmd("syntax enable")
-- デフォルトのシンタックスハイライトをshにする
au({
  events = { "BufNewFile", "BufRead" },
  cb = function()
    local syntax = vim.bo[0].syntax
    if syntax ~= "" and syntax ~= "conf" then
      return
    end
    vim.cmd("set syntax=sh")
  end,
})
au({
  events = "FileType",
  pat = { "vue" },
  cb = "syntax sync fromstart",
})

-- TAB文字/行末の半角スペースを表示する
vim.opt.list = true
-- tab: タブの表示. 2文字指定
-- trail: 行末に続くスペース
-- eol: 改行記号
-- extends: ウィンドウの幅が狭くて右に省略された文字がある場合に表示
-- precedes: extends と同じで左に省略された文字がある場合に表示
-- nbsp: 不可視のスペースを表す表示。ただし、この記号の通りに表示されるのは、ノーブレークスペースに限られており、
--    ほかの不可視スペース (​、﻿など)には効果なし
vim.opt.listchars = { tab = "▸ ", trail = "_", extends = " " }

vim.opt.number = true -- 行番号を表示する
vim.opt.relativenumber = false -- 相対行番号を表示しない
vim.opt.ruler = true -- ルーラを表示
vim.opt.colorcolumn = "80,120" -- 80,120 に縦 Line
vim.opt.signcolumn = "yes" -- サイン列を常時表示 (gutter の出し入れ再描画漏れ防止)
vim.opt.updatetime = 100 -- CursorHold 発火を高速化 (gitgutter の編集後更新を即時化)

-- カーソル行・列を常に表示
vim.opt.cursorline = true
vim.opt.cursorcolumn = true

-- ステータスラインの表示変更
vim.opt.laststatus = 2 -- Always display the statusline in all windows
vim.opt.showtabline = 2 -- Always display the tabline, even if there is only one tab
vim.opt.showmode = false -- Hide the default mode text (e.g. -- INSERT --)
vim.opt.cmdheight = 2 -- コマンドラインの高さ
vim.opt.pumheight = 10 -- 補完メニューの高さ
vim.opt.display = "lastline" -- 長い行も表示

-- viminfo、バックアップ、スワップ
vim.opt.viminfo:append("n~/.vim/_nviminfo") -- ~/.vim/_viminfo を viminfo ファイルとして指定
vim.opt.backup = true
vim.opt.backupdir = vim.fn.stdpath("data") .. "/backup"
vim.opt.swapfile = true
vim.opt.directory = vim.fn.stdpath("data") .. "/backup//"
vim.opt.undodir = vim.fn.stdpath("data") .. "/undo"
vim.opt.undofile = true

-- スワップファイルがある場合は常に Read-Only で開く設定
-- nvim 0.11+ 標準の nvim.swapfile autocmd は「実行中 Nvim 所有の swap を編集可(E)で開き
-- W325 を出す」挙動なので無効化し、旧 vim と同様に常に RO で開く (メッセージも出さない)。
vim.api.nvim_create_augroup("nvim.swapfile", { clear = true })
aumg({
  events = "SwapExists",
  group = "swapchoice-readonly",
  cb = function()
    vim.v.swapchoice = "o"
  end,
})

-- ファイルオープン時に元の位置を開く設定
aumg({
  events = "BufRead",
  group = "restore-rownum",
  cb = function()
    local line = vim.fn.line
    -- '\": 最後に編集していた行番号を表す
    if line("'\"") > 0 and line("'\"") <= line("$") then
      vim.cmd('normal g`"')
    end
  end,
})

vim.opt.matchtime = 1 -- カーソルの移動速度を 0.1 秒に設定する
vim.opt.ttyfast = true -- ターミナル接続を高速化する
vim.opt.scrolloff = 5 -- スクロールした際に余白を 5 行分残す
vim.opt.showmatch = true -- 閉じ括弧が入力されたときに対応する括弧を表示する
vim.opt.tabpagemax = 99 -- タブページの最大数を 99 に設定する
vim.opt.wildmenu = true -- コマンド補完機能を有効にする
vim.opt.wildmode = "longest:full,full" -- コマンド補完機能を zsh ライクにする
vim.opt.ignorecase = true -- 大文字と小文字を区別しない(wildmenuにも影響する)
vim.opt.smartcase = true -- 検索時に大文字を含んでいたら大文字と小文字を区別する(wildmenuにも影響する)

-- https://stackoverflow.com/questions/6726783/changing-default-position-of-quickfix-window-in-vim
vim.opt.splitright = true -- For quickfix
-- switchbuf をグローバルに設定すると usetab が quickfix 以外 (:stag, <C-w>f, <C-w>F,
-- :sbuffer 系) にも効き、分割せず別タブへ飛ぶ。さらに lspconfig.lua の <C-]> は
-- tabnew + cfirst で定義へ飛ぶため、定義先が既に開いていると cfirst が元タブへ戻り
-- tabnew した空バッファのタブが残る。quickfix の <CR> だけに閉じるため設定しない。
-- vim.opt.switchbuf = "usetab,newtab" -- quickfix から開く際、既存タブがあれば再利用、無ければ新タブ
-- quickfix から <CR> で選択したときだけ新タブで開く (既存タブがあれば再利用)。
-- location list も filetype=qf のため、:cc (quickfix) と :ll (loclist) を窓の種別で振り分ける。
aumg({
  events = "FileType",
  group = "qf-open-in-tab",
  pat = "qf",
  cb = function(ev)
    vim.keymap.set("n", "<CR>", function()
      local is_loclist = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].loclist == 1
      local sb = vim.o.switchbuf
      vim.o.switchbuf = "usetab,newtab"
      vim.cmd(vim.fn.line(".") .. (is_loclist and "ll" or "cc"))
      vim.o.switchbuf = sb
    end, { buffer = ev.buf, silent = true })
  end,
})
-- <C-n>/<C-p>: quickfix ウィンドウが開いていれば次/前の候補へ移動 (端で wrap)、
-- 開いていなければ LSP 診断の次/前へジャンプ (診断は loclist にも一覧表示)。
-- markdown だけは診断の代わりに区切り (行頭のタスク `- [ ]` / `- [x]`・見出し・`---`・```) の次/前へ移る (端で wrap)。
-- Copilot 等が全バッファに attach するため「LSP 有無」では分岐できず、quickfix 窓の
-- 開閉で振り分ける。診断ジャンプもここに集約し lspconfig.lua 側には buffer-local を持たせない。
-- markdown の診断へは nvim 標準の ]d / [d で飛べる。
local function diag_jump(count)
  local win = vim.api.nvim_get_current_win()
  vim.diagnostic.jump({ count = count })
  vim.diagnostic.setloclist({ open = true }) -- setloclist は loclist 窓へ移るため
  vim.api.nvim_set_current_win(win) -- ジャンプ元の窓へ戻す
end
-- search() は検索レジスタとハイライトを変えない (`/^- [` + n だと直前の検索語が消える)
-- `\[.\]` でチェック欄 1 文字に絞る。`- [text](url)` のリンク行に止まらないため
-- 見出しは `#` の後の空白を必須にする。`#tag` のような行に止まらないため
-- 行単位の正規表現なので、コードブロック内の `# comment` 行にも止まる
local function md_section_jump(dir)
  if dir < 0 then
    -- 行の途中からの後方検索は今の行の先頭に当たり、前の区切りへ進まないため列 0 から探す
    vim.api.nvim_win_set_cursor(0, { vim.fn.line("."), 0 })
  end
  vim.fn.search([=[^\(- \[.\]\|#\{1,6} \|---$\|```\)]=], dir > 0 and "sw" or "bsw")
end
local function cn_cp(qf_cmd, qf_wrap, dir)
  local qf_closed = vim.fn.getqflist({ winid = 0 }).winid == 0
  if qf_closed and vim.bo.filetype == "markdown" then
    return md_section_jump(dir)
  end
  if qf_closed then
    return diag_jump(dir)
  end
  if not pcall(vim.cmd, qf_cmd) then
    pcall(vim.cmd, qf_wrap) -- 末尾/先頭では反対端へ回り込む
  end
end
vim.keymap.set("n", "<C-n>", function()
  cn_cp("cnext", "cfirst", 1)
end, { silent = true, desc = "Quickfix 窓ありは次候補 / markdown は次の区切り / 他は診断次へ" })
vim.keymap.set("n", "<C-p>", function()
  cn_cp("cprevious", "clast", -1)
end, { silent = true, desc = "Quickfix 窓ありは前候補 / markdown は前の区切り / 他は診断前へ" })
vim.opt.diffopt:append("vertical") -- デフォルトのdiffspritは縦分割指定
vim.opt.mouse = "a" -- ターミナル時でもマウスを使えるようにする
-- vim.opt.guioptions:append("a")
vim.opt.vb = false -- ビープ音OFF
vim.opt.eb = false -- エラーベルOFF
vim.opt.virtualedit = "block" -- 矩形選択で行末より後ろもカーソルを置ける
vim.opt.backspace = "indent,eol,start" -- Backspace を有効にする
vim.opt.helpheight = 99999 -- help の高さを 99999 に設定する
vim.opt.helplang = "ja,en" -- help の言語を日本語と英語にする
vim.opt.incsearch = true -- インクリメンタルサーチを有効にする
vim.opt.hlsearch = true -- 検索結果のハイライト表示を有効にする

-- UTF-8 をデフォルトの文字コードセットに設定する
--  encoding(enc)
--    vimの内部で使用されるエンコーディングを指定する。
--    編集するファイル内の全ての文字を表せるエンコーディングを指定するべき。
vim.opt.encoding = "utf-8"
--  fileencoding(fenc)
--    そのバッファのファイルのエンコーディングを指定する。
--    バッファにローカルなオプション。これに encoding と異なる値が設定されていた場合、
--    ファイルの読み書き時に文字コードの変換が行なわれる。
--    fencが空の場合、encodingと同じ値が指定されているものとみなされる。(つまり、変換は行なわれない。)
vim.opt.fileencoding = "utf-8"
--  fileencodings(fencs)
--    既存のファイルを編集する際に想定すべき文字コードのリストをカンマ区切りで列挙したものを指定する。
--    編集するファイルを読み込む際には、「指定された文字コード」→「encodingの文字コード」の変換が試行され、
--    最初にエラー無く変換できたものがそのバッファの fenc に設定される。
--    fencsに列挙された全ての文字コードでエラーが出た場合、fencは空に設定され、その結果、
--    文字コードの変換は行われないことになる。fencsにencodingと同じ文字コードを途中に含めると、
--    その文字コードを試行した時点で、「 encoding と同じ」→「文字コード変換の必要無し」→「常に変換成功」→「fencに採用」となる。
-- set fileencodings=ucs-bom,iso-2022-jp-3,iso-2022-jp,eucjp-ms,euc-jisx0213,euc-jp,cp932,sjis,utf-8
-- © Only File Not working see [.vimrc | 暇人専用](http://himajin-senyo.com/conf/vimrc/)
-- set fileencodings=iso-2022-jp,euc-jp,sjis,utf-8
-- [Vim – 文字コードを自動認識して判定/判別する方法 | Howpon[ハウポン]](https://howpon.com/20630)
-- set fileencodings=iso-2022-jp,ucs-bom,utf-8,euc-jp,cp932,sjis,default,latin1
-- [Vimの文字コードの認識の仕組みと、文字化けを減らすための設定 - Qiita](https://qiita.com/aikige/items/12ffa2574199cc740a44)
vim.opt.fileencodings = "ucs-bom,utf-8,iso-2022-jp,cp932,euc-jp,default,latin"

vim.opt.fileformats = "unix,dos,mac" -- 新規、読み込み時の改行設定(複数で自動判定)
-- vim.opt.ambiwidth = "double" -- Unicodeで行末が変になる問題を解決
-- 旧 .vimrc では double(Unicodeで行末が変になる問題対策)だったが、
-- wezterm/tmux は曖昧幅を半角(1セル)で扱うため single に統一
-- (Osaka-Mono 側は make-halfwidth-ambiguous.py で曖昧幅記号を半角グリフ化済み)
vim.opt.ambiwidth = "single"

-- バッファ自動再読込
-- 元のファイルの変更を Vim が検知し、かつバッファが変更されていなかった場合に自動再読込
vim.opt.autoread = true
-- 以下タイミングで、checktime を実行
aumg({
  events = { "WinEnter", "FocusGained", "BufEnter" },
  group = "auto_checktime",
  cb = "checktime",
})

-- インデント設定
vim.opt.cindent = true -- C言語スタイルのインデントを使用
vim.opt.autoindent = true -- オートインデント
vim.opt.smartindent = true -- 賢いインデント
-- tw  = textwidth
-- ft  = filetype
-- 既定は 2 スペース (100_base.vim と同値)。リスト外の FT (markdown/json 等) もこれに従う
vim.opt.tabstop = 2 -- ts  = tabstop     ファイル中の<TAB>を見た目x文字に展開する(既に存在する<TAB>の見た目の設定)
vim.opt.softtabstop = 2 -- sts = softtabstop TABキーを押した際に挿入される空白の量を設定
vim.opt.shiftwidth = 2 -- sw  = shiftwidth  インデントやシフトオペレータで挿入/削除されるインデントの幅を設定
vim.opt.expandtab = true -- expandtab         <TAB>を空白スペース文字に置き換える
-- 特定 FT のみインデントを 4 にする (100_base.vim の FileType 設定と同値)
au({
  events = "FileType",
  pat = { "python", "java", "go", "make", "Dockerfile", "lua" },
  cb = function()
    vim.opt_local.tabstop = 4
    vim.opt_local.softtabstop = 4
    vim.opt_local.shiftwidth = 4
  end,
})
-- go はタブを空白に変換しない (100_base.vim と同値)
au({
  events = "FileType",
  pat = { "go" },
  cb = function()
    vim.opt_local.expandtab = false
  end,
})
-- 改行時にコメントを続けるか等の自動整形オプション
-- ex) formatoptions-=c
--     - jcroql (in java,vim)
--     - tqj (in python)
-- c: (textwidth の値を超える)長いコメント行を入力した場合に自動で改行
-- t: (textwidth の値を超える)長いテキスト行を入力した場合に自動で改行
-- l: インサートモード時(textwidth の値を超える)長い行入力中に改行しない
-- r: Enter 入力時にコメントリーダーを挿入する。
-- o: o あるいは O で行を挿入した場合にコメントリーダーを挿入する。
-- j: 結合時にコメントリーダーを削除する
-- q: gq コマンドで選択部分をコメント整形する。
-- set formatoptions-=c
-- " setglobal formatoptions+=mb
vim.opt.formatoptions = "jcroql"

-- 挿入モードからノーマルモードに戻る時にペーストモードを自動で解除
au({
  events = "InsertLeave",
  cb = function()
    vim.opt.paste = false
  end,
})

-- Disable the concealing in some file formats
-- The default conceallevel is 3 in LazyVim
au({
  events = "FileType",
  pat = { "json", "jsonc" },
  cb = function()
    vim.opt.conceallevel = 0
  end,
})
-- markdown は treesitter の conceal で ** ` 等の記号を隠す。
-- カーソル行は記号を表示して編集しやすくする (concealcursor 空)。
au({
  events = "FileType",
  pat = { "markdown" },
  cb = function()
    -- conceallevel: conceal 指定 (treesitter の #set! conceal) された記号の見え方。
    --   0: 隠さず全部そのまま表示 (記号も見える)
    --   1: conceal 対象を代替1文字(cchar)に置換。cchar 未定義/空文字なら消える
    --   2: conceal 対象を非表示 (cchar があればそれだけ表示)
    --   3: 常に非表示 (cchar があっても表示しない)
    -- markdown(treesitter)の conceal は空文字指定なので level>=1 で記号が消える:
    --   **bold** => bold, `code` => code, [txt](url) => txt, ![alt](url) => alt
    --   隠れるのは ** ` ! [] () と URL。リンクテキスト/alt(上例の txt,alt)は残る。
    -- ここは 0 = 編集しやすさ優先で記号を常時表示 (下の理由も参照)。
    vim.opt_local.conceallevel = 0
    vim.opt_local.concealcursor = ""
    -- cindent は `## heading` を C プリプロセッサ行 (#...) とみなし、次行をその直前コード
    -- (前の箇条書き) のインデントに復元してしまう。smartindent も同様。見出しを跨いで
    -- バレットのインデントを引き継ぐのを防ぐため markdown では無効化 (autoindent のみ残す)。
    vim.opt_local.cindent = false
    vim.opt_local.smartindent = false
  end,
})

-- 起動時引数で渡したバッファ (startup buffer, 例: `nvim foo.md`) は、lazy が rtp へ
-- ~/.vim を載せ切る前に ftplugin パスが走るため、~/.vim/ftplugin/markdown.vim
-- (キーマップ等) や ~/.vim/after/ftplugin/markdown.lua (treesitter 停止) が適用されず、
-- vim-markdown syntax も読まれない (nvim 標準 markdown syntax/treesitter のままになる)。
-- VimEnter 時点では rtp が揃っているので、開いている markdown バッファの filetype を
-- 再適用して post-startup (`:edit`) と同じ ftplugin/syntax 経路に乗せ直す。
aumg({
  events = "VimEnter",
  group = "markdown-startup-refire",
  cb = function()
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "markdown" then
        vim.bo[buf].filetype = "markdown"
      end
    end
    -- vim-markdown の fenced code 言語別ハイライト (s:MarkdownHighlightSources) は
    -- ftplugin の BufWinEnter autocmd 契機の force refresh でしか走らない。上の filetype
    -- 再適用は ftplugin を読み直すだけで BufWinEnter を再発火しないため、startup buffer の
    -- ```go ``` 等が `mkdCode` 止まり (言語別 syntax が当たらない) になる。表示中の markdown
    -- ウィンドウで BufWinEnter を明示発火し、正しいバッファコンテキストで refresh を走らせる。
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      local buf = vim.api.nvim_win_get_buf(win)
      if vim.bo[buf].filetype == "markdown" then
        vim.fn.win_execute(win, "doautocmd <nomodeline> BufWinEnter")
      end
    end
    -- 起動引数の markdown は read 系イベント (BufRead) が発火せず、shada のカーソル位置が
    -- バッファへ読み込まれない (restore-rownum が動かず常に 1 行目になる)。shada を読み直して
    -- '" マークを回収し、未復元 (カーソルが 1 行目) の markdown ウィンドウで前回位置へ戻す。
    local md_wins = {}
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      local buf = vim.api.nvim_win_get_buf(win)
      if
        vim.bo[buf].filetype == "markdown"
        and vim.bo[buf].buftype == ""
        and vim.api.nvim_win_get_cursor(win)[1] == 1
      then
        table.insert(md_wins, win)
      end
    end
    if #md_wins > 0 then
      vim.cmd("rshada!")
      for _, win in ipairs(md_wins) do
        -- shada の '" マークが今のバッファ行数を超えていると g`" が E19 を投げるため、
        -- マークが範囲内のときだけカーソルを復元する。
        local buf = vim.api.nvim_win_get_buf(win)
        local mark_row = vim.api.nvim_buf_get_mark(buf, '"')[1]
        if mark_row > 0 and mark_row <= vim.api.nvim_buf_line_count(buf) then
          vim.fn.win_execute(win, 'normal! g`"')
        end
      end
    end
  end,
})

-- terminal-normal へ抜けるキー。insert の <C-[> (= 組み込みの Esc 相当) と揃えた。
-- <Esc> 自体はマップしない: yazi/lazygit/claude 等の TUI や zsh vi-mode へそのまま届ける必要がある。
-- 端末上で <C-[> と <Esc> は同一バイト (0x1b)。tmux の extended-keys (CSI-u) が効いている場合のみ
-- 別キーとして受け取れる (apps/tmux/.tmux.conf)。効かない環境でマップすると単発 <Esc> まで
-- 食って TUI へ届かなくなるため、tmux 内に限定する。
-- tmux 外での脱出キーは <C-q> (conf.d/101_mapping.vim の tnoremap) と組み込みの <C-\><C-n>。
-- tmux 内では <C-[> を nvim が消費するため、TUI へ Esc を送るときは <Esc> を打つこと。
if vim.env.TMUX then
  vim.keymap.set("t", "<C-[>", [[<C-\><C-n>]], { desc = "Exit terminal mode" })
end

if vim.fn.exists("##TermOpen") then
  -- tig から開く vim? にTermOpenイベントがないため
  -- エラーが発生するので有効な場合のみ
  local aug_term = "vimrc-terminal"
  vim.api.nvim_create_augroup(aug_term, { clear = true })
  -- terminal開始時にインサートモードを開始する
  aug({
    events = "TermOpen",
    group = aug_term,
    pattern = "term://*",
    cb = "startinsert",
  })
  -- terminal JOBの終了ステータスが成功であれば、バッファを閉じる
  -- exit status は event 引数でなく v:event.status に入る (削除中は -1)。
  -- 既に消えた buffer への bdelete は E516 になるため valid を確認して閉じる。
  aug({
    events = "TermClose",
    group = aug_term,
    cb = function(event)
      if vim.v.event.status == 0 and vim.api.nvim_buf_is_valid(event.buf) then
        vim.api.nvim_buf_delete(event.buf, { force = true })
      end
    end,
  })
end

-- Enable Java Highlight
-- @see https://nanasi.jp/articles/vim/java_vim.html
vim.g.java_highlight_all = true -- 標準クラス名のハイライト
vim.g.java_highlight_debug = true -- デバッグ文のハイライト
-- C++ キーワードのハイライト
-- auto delete enum extern friend inline redeclared register signed sizeof
-- struct template typedef union unsigned operator
vim.g.java_allow_cpp_keywords = true
vim.g.java_space_errors = true -- 余分な空白に対して警告
vim.g.java_highlight_functions = true -- メソッドの宣言文と、ブレースのハイライト

vim.opt.clipboard = is_linux and "unnamedplus" or "unnamed" -- クリップボードを有効にする

local winclip = "/mnt/c/Windows/System32/clip.exe"
local function set_yank_post_for_win()
  if vim.fn.getenv("DISPLAY") == ":0" then
    -- DISPLAY :0 => wslg is running
    -- define only wsl(no define in wslg)
    return
  end
  local function yank_post_for_win()
    vim.fn.system(winclip, vim.fn.getreg("0"))
  end
  aumg({
    events = { "TextYankPost" },
    group = "my-yank-post",
    cb = yank_post_for_win,
  })
end

-- yank を端末のクリップボードへ送る設定
-- tmux 内は bin/clip (tmux が端末へ送る)、tmux 外の ssh 先は nvim から直接 OSC52 を送る
local function set_yank_post_to_terminal()
  -- if vim.fn.getenv("IS_VAGRANT") == "1" or vim.fn.getenv("IS_ORB") == "1" then
  if vim.fn.getenv("IS_VAGRANT") == "1" then
    return
  end
  -- tmux は起動後に別の端末から attach されるので、起動時の環境で ssh 先かを決められない
  local remote_state = getenv("REMOTEHOST", "") .. getenv("SSH_CONNECTION", "")
  if not vim.env.TMUX and remote_state == "" then
    return
  end
  local clip = getenv("HOME", "") .. "/.dot/bin/clip"
  local osc52_copy = require("vim.ui.clipboard.osc52").copy("+")
  local function yank_post_to_terminal()
    local event = vim.v.event
    local is_clipboard_yank = event.operator == "y" and vim.tbl_contains({ "", "+", "*" }, event.regname)
    if not is_clipboard_yank then
      return
    end
    local lines = event.regcontents
    if event.regtype == "V" then
      table.insert(lines, "")
    end
    if vim.env.TMUX and vim.fn.executable(clip) == 1 then
      vim.fn.system({ clip }, lines)
      return
    end
    -- vim.fn.system の子プロセスは /dev/tty を開けず、tmux 外の clip は失敗する。
    -- g:termfeatures.osc52 は、手元の tmux が対応を応答せず立たないことがあるので見ない
    osc52_copy(lines)
  end
  aumg({
    events = { "TextYankPost" },
    group = "my-yank-post",
    cb = yank_post_to_terminal,
  })
end
local set_yank_post = vim.fn.executable(winclip) == 1 and set_yank_post_for_win or set_yank_post_to_terminal
set_yank_post()

-- local rc の置き場は git root 基準 (vim 側 100_base.vim の GetGitRoot() と揃える)。
-- getcwd() 基準だとサブディレクトリで nvim を起動した際に別ファイルを見に行ってしまう。
local function get_git_root()
  local root = vim.fs.root(0, ".git")
  if not root then
    return vim.fn.getcwd()
  end
  return root
end
local function get_local_rc_path()
  return vim.fn.getenv("HOME") .. "/.mo/vim/additional" .. get_git_root() .. "/local.vimrc"
end
local function open_local_rc_tab()
  local rc = get_local_rc_path()
  vim.fn.mkdir(vim.fn.fnamemodify(rc, ":h"), "p")
  vim.cmd("tabe " .. vim.fn.fnameescape(rc))
end
local function load_local_rc()
  local rc = get_local_rc_path()
  if vim.fn.filereadable(rc) == 0 then
    return
  end
  vim.cmd("source " .. rc)
end
aumg({
  events = { "BufNewFile", "BufReadPost" },
  group = "local-rc",
  cb = load_local_rc,
})

-- ファイルが無くても新規作成できるよう、必ず親ディレクトリを掘ってから開く
vim.api.nvim_create_user_command("OpenLocalRc", open_local_rc_tab, {})

-- local.vimrc は vimscript として source されるため、追記する行も vimscript で書く。
-- ALE (lint) と nvim 組み込み診断 (LSP) の両方を落とす。
local function disable_lint_in_this_repository()
  local rc = get_local_rc_path()
  vim.fn.mkdir(vim.fn.fnamemodify(rc, ":h"), "p")
  vim.fn.writefile({
    "let g:ale_enabled = 0",
    "lua vim.diagnostic.enable(false)",
  }, rc, "a")
  vim.notify("==> Added ignore lint settings!! " .. rc)
  open_local_rc_tab()
end
vim.api.nvim_create_user_command("DisableLintInThisRepository", disable_lint_in_this_repository, {})

-- "==============================================================================
-- " SQL auto uppercase
local function sql_abbr_buf_map()
  vim.cmd("iabbrev <buffer> select SELECT")
  vim.cmd("iabbrev <buffer> update UPDATE")
  vim.cmd("iabbrev <buffer> delete DELETE")
  vim.cmd("iabbrev <buffer> from FROM")
  vim.cmd("iabbrev <buffer> where WHERE")
  vim.cmd("iabbrev <buffer> order ORDER")
  vim.cmd("iabbrev <buffer> by BY")
  vim.cmd("iabbrev <buffer> join JOIN")
  vim.cmd("iabbrev <buffer> on ON")
  vim.cmd("iabbrev <buffer> set SET")
end
aumg({
  events = "FileType",
  group = "sql-auto-uppercase",
  pat = "sql",
  cb = sql_abbr_buf_map,
})
