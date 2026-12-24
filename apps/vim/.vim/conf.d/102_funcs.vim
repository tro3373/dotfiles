" .vimrcを再読み込みする
" nvim の vim.loader は起動後に足した lua module を見つけないので、先に cache を捨てる
command! Reloadvimrc if has('nvim') | execute 'lua vim.loader.reset()' | endif | source $MYVIMRC

" private関数

" Ubuntu 判定
function! IsUbuntu() abort
  if filereadable("/etc/debian_version") || filereadable("/etc/debian_release")
    if filereadable("/etc/lsb-release")
      return 1
    endif
  endif
  return 0
endfun

" dotpath を応答する
function! GetDotDir()
  let tmp = $DOTPATH
  if tmp == ""
    let tmp = expand('~/.dot')
    if !isdirectory(tmp)
      echo "No DOTPATH variable and No ~/.dot directory exist."
      throw "error"
    endif
  endif
  return tmp
endfunction

" GitRoot取得
function! GetGitRoot() abort
  try
    let l:result = system("cd '" . expand('%:p:h') . "' && git rev-parse --is-inside-work-tree")
    let l:result = substitute(l:result, '\(\r\|\n\)\+', '', 'g')
    let l:isgitrepo = matchstr(l:result, "true")
    if l:isgitrepo != "true"
      return "."
    endif
    let l:gitroot = system("cd '" . expand('%:p:h') . "' && git rev-parse --show-toplevel")
    return substitute(l:gitroot, '\(\r\|\n\)\+', '', 'g')
  catch
  endtry
endfunction

function! GitRoot() abort
  echo GetGitRoot()
endfunction
command! GitRoot call GitRoot()

" Clipboadの値取得
function! GetClipboad() abort
  let l:result = ""
  try
    let l:result = IsUbuntu() ? @" : @+
  catch
  endtry
  return l:result
endfunction

" c_CTRL-X
" Input current buffer's directory on command line.
" Kaoriya flavor
cnoremap <C-X> <C-R>=<SID>GetBufferDirectory()<CR>
function! s:GetBufferDirectory()
  let path = expand('%:p:h')
  let cwd = getcwd()
  let sep = exists('+shellslash') && !&shellslash ? '\' : '/'
  if match(path, escape(cwd, '\')) != 0
    return path . sep
  endif
  if strlen(path) > strlen(cwd)
    return strpart(path, strlen(cwd) + 1) . sep
  endif
  return '.' . sep
endfunction

" public 関数

" クリップボードレジスタの違い
" http://maijou2501.hateblo.jp/entry/20121016/1350403062
"
" 通常 * レジスタはクリップボードとなっている(macなど)
" が、ubuntu では + レジスタがクリップボードとなってる(ミソ)
" じゃあ両方にコピーすべし
function! ClipComm()
  let @+=@*
  if g:is_wsl && executable(g:winclip)
    call system(g:winclip, @*)
  endif
  if has('nvim')
    call luaeval('require("features.terminal_clipboard").copy(_A)', split(@*, '\n', 1))
    echo "Clip!=> ".@*
    return
  endif
  if g:is_orb
    call PassThroughClip(split(getreg('*'), '\n', 1))
  endif
  if (!empty($TMUX) || !empty($REMOTEHOST) || !empty($SSH_CONNECTION)) && executable('clip')
    call system('clip', @*)
  endif
  echo "Clip!=> ".@*
endfunction
function! ClipDir()
  let @*=expand('%:h')
  call ClipComm()
endfunction
function! ClipPath()
  let @*=GetGitRelativePath()
  call ClipComm()
endfunction
function! ClipPathWithLine()
  let @*=GetGitRelativePath() . ':' . line('.')
  call ClipComm()
endfunction
function! GetGitRelativePath()
  let l:gitroot = GetGitRoot()
  if l:gitroot == "."
    return expand('%:p')
  endif
  let l:fullpath = expand('%:p')
  let l:gitroot_with_slash = l:gitroot . '/'
  return substitute(l:fullpath, escape(l:gitroot_with_slash, '/\'), '', '')
endfunction
function! ClipFullPath()
  let @*=expand('%:p')
  call ClipComm()
endfunction
function! ClipFileName()
  let @*=expand('%:t')
  call ClipComm()
endfunction
function! ClipFileNameNoExt()
  let @*=expand('%:t:r')
  call ClipComm()
endfunction
function! ClipTimestamp()
  let @*=strftime('%Y-%m-%d %H:%M:%S')
  call ClipComm()
endfunction
function! ClipDate()
  let @*=strftime('%Y-%m-%d')
  call ClipComm()
endfunction
function! ClipTime()
  let @*=strftime('%H:%M:%S')
  call ClipComm()
endfunction
function! ShowPath()
  echo expand('%:p')
endfunction
command! ClipDir        call ClipDir()
command! ClipPath       call ClipPath()
command! Clip           call ClipFullPath()
command! ClipFilePath   call ClipPath()
command! ClipFullPath   call ClipFullPath()
command! ClipFileName   call ClipFileName()
command! ClipTimestamp  call ClipTimestamp()
command! ClipDate       call ClipDate()
command! ClipTime       call ClipTime()
command! ShowPath       call ShowPath()
command! CopyDir        call ClipDir()
command! CopyPath       call ClipPath()
command! ClipPathLine   call ClipPathWithLine()
nnoremap <silent> <C-K> :call ClipPath()<CR>
nnoremap <silent> g<C-K> :call ClipPathWithLine()<CR>
command! CopyFilePath   call ClipPath()
" command! Copy           call ClipFullPath()
command! CopyFullPath   call ClipFullPath()
nnoremap <silent> <C-H> :call ClipFullPath()<CR>
command! CopyFileName   call ClipFileName()
command! CopyTimestamp  call ClipTimestamp()
command! CopyDate       call ClipDate()
command! CopyTime       call ClipTime()



function! SetTabs(...)
  let num = 4
  if a:0 >= 1
    let num = a:1
  end
  let &tabstop=num
  let &softtabstop=num
  let &shiftwidth=num
endfunction
command! -nargs=? SetTab call SetTabs(<f-args>)

function! Ctags() abort
  " set encoding=cp932
  " set encoding=utf-8
  if !executable('git')
    echo "No git"
    return
  endif
  if !executable('ctags')
    echo "No ctags"
    return
  endif
  let l:gitroot = GetGitRoot()
  let l:ctags = g:is_windows ? "ctags" : substitute(system("which ctags"), '\(\r\|\n\)\+', '', 'g')
  let l:tags = l:gitroot . "/.git/tags"
  let l:execmd = l:ctags . " --tag-relative --recurse --sort=yes --append=no -f " . l:gitroot . "/.git/tags " . l:gitroot
  " `execute system` は同期的に実行される
  " `call system` は非同期的に実行される
  execute system(l:execmd)
  echo "Tags file Created to " . l:gitroot . "/.git/tags"
endfunction
command! Ctags call Ctags()

" function! HugoHelperFrontMatterReorder()
"   exe 'g/^draft/m 1'
"   exe 'g/^date/m 2'
"   exe 'g/^lastmod/m 3'
"   exe 'g/^title/m 4'
"   exe 'g/^slug/m 5'
"   exe 'g/^description/m 6'
"   exe 'g/^tags/m 6'
"   exe 'g/^categories/m 7'
"   " " create date taxonomy
"   " exe 'g/^date/co 8'
"   " exe ':9'
"   " exe ':s/.*\(\d\{4\}\)-\(\d\{2\}\).*/\1 = ["\2"]'
" endfun
" command! HugoHelperFrontMatterReorder call HugoHelperFrontMatterReorder()

function! HugoHelperHighlight(language)
  normal! I{{< highlight language_placeholder >}}
  exe 's/language_placeholder/' . a:language . '/'
  normal! o{{< /highlight }}
endfun
command! -nargs=? HugoHelperHighlight call HugoHelperHighlight(<f-args>)


function! HugoHelperDraft()
  exe 'g/^draft/s/false/true|norm!``'
endfun
command! HugoHelperDraft call HugoHelperDraft()

function! HugoHelperUndraft()
  exe 'g/^draft/s/true/false|norm!``'
endfun
command! HugoHelperUndraft call HugoHelperUndraft()


function! GetHugoNowDate()
  let now = localtime()
  let strnow = strftime("%Y-%m-%dT%H:%M:%S", now)
  let strnow .= "+09:00"
  return strnow
endfun

function! HugoHelperDateIsNow()
  " exe 'g/^date/s/".*"/\=strftime("%FT%T%z")/'
  let strnow = GetHugoNowDate()
  exe 'g/^date: /s/.*/date: '.strnow.'/|norm!``'
endfun
command! HugoHelperDateIsNow call HugoHelperDateIsNow()

function! HugoHelperLastModIsNow()
  " MEMO no move cursor
  " [macvim - How to run a search and replace command without cursor moving in Vim? - Stack Overflow](https://stackoverflow.com/questions/10468324/how-to-run-a-search-and-replace-command-without-cursor-moving-in-vim)
  let strnow = GetHugoNowDate()
  let pos = getpos(".")
  let v = winsaveview()
  exe 'g/^lastmod: /s/.*/lastmod: '.strnow.'/|norm!``'
  call winrestview(v)
  call setpos(".", pos)
endfun
command! HugoHelperLastModIsNow call HugoHelperLastModIsNow()
" Update `lastmod` date for markdown for hugo
autocmd BufWritePost index*.md call HugoHelperLastModIsNow()

function! Hugolize() abort
  let strnow = GetHugoNowDate()
  " slug form dirname with remove `yyyy-mm-dd-`
  " TODO Support not in target md directory case
  let slug = expand('%:h:t')[11:]
  " Move cursor to top for search
  norm! gg
  let title = getline(search("^#"))[2:]

  let list = [
  \ '---',
  \ 'draft: true',
  \ 'date: '.strnow,
  \ 'lastmod: '.strnow,
  \ 'cover:',
  \ '    image: img.webp',
  \ 'title: "'.title.'"',
  \ 'categories:',
  \ '  - tech',
  \ 'tags:',
  \ '  - golang',
  \ '---',
  \ '## 問題',
  \ '## 原因',
  \ '## 解決方法',
  \ '## Refs',
  \ ]

  " '## はじめに',
  " '## 問題 疑問',
  " '## まとめ 結果 解決方法',
  " '## 以下詳細',
  " '## Refs',

  let i = 0
  for row in list
    call append(i, row)
    let i += 1
  endfor
endfun
command! Hugolize call Hugolize()

function! Chomp(string)
  " return substitute(a:string, '\n\+$', '', '')
  return trim(a:string)
endfunction

" function! _SaveMemoInner(outdir, defaultTitle, createDirectory, withHugolize) abort
"   let dir = a:outdir
"   if !isdirectory(expand(dir))
"     " pオプション: 親ディレクトリが存在しない場合は作成する (parents)
"     call mkdir(expand(dir), "p")
"   endif
"   let now = localtime()
"   let stryyyy = strftime("%Y", now)
"   let strymd = strftime("%Y-%m-%d", now)
"   let title = input("Title: ", a:defaultTitle,  "file")
"   redraw
"   if title != ""
"     let title = "-" . title
"   endif
"   let name = strymd . title
"   let dir = dir . "/" . stryyyy
"   call mkdir(expand(dir), "p")
"   if a:createDirectory == 1
"     " Save to {outdir}/{yyyy}/{yyyy-mm-dd}-{title}/
"     let dir = dir . "/" . name
"     call mkdir(expand(dir), "p")
"   elseif a:createDirectory == 2
"     " Save to {outdir}/{yyyy}
"     call mkdir(expand(dir), "p")
"   endif
"   if a:withHugolize == 1
"     let name = "index"
"   endif
"   exe ":w " . dir . "/" . name . ".md"
"   exe ":e " . dir . "/" . name . ".md"
"   if a:withHugolize == 1
"     call Hugolize()
"     exe ":w"
"   endif
"   return 0
" endfun

" function! SaveKnowledge() abort
"   let tmpfile = WriteToTemp()
"   let title = GenerateViaLLM("gen-knowledge-filename-ja.md", tmpfile)
"   call SaveMemoInner("~/.mo/knowledge", title, 0, 0)
" endfun
" command! SaveKnowledge call SaveKnowledge()
" nnoremap sT :<C-u>SaveKnowledge<CR>

function! SaveMemoPrv() abort
  call SaveMemoLog("prv")
endfun
command! SaveMemoPrv call SaveMemoPrv()

function! SaveMemoJob() abort
  call SaveMemoLog("job")
endfun
command! SaveMemoJob call SaveMemoJob()

function! SaveMemoLog(category) abort
  let now = localtime()
  let dir = "~/.mo/" .. a:category .. "/" .. strftime("%Y", now)
  let title = strftime("%Y-%m-%d", now) .. "-log"
  let title = input("Title: ", title,  "file")
  redraw
  call SaveMemoInner(dir, title)
endfunction

function! SaveMdPost() abort
  call SaveMdCommon("~/.md/content/posts")
endfun
command! SaveMdPost call SaveMdPost()

" function! SaveMdDraftCh() abort
"   call SaveMdCommon("~/.ch/.draft")
" endfun
" command! SaveMdDraftCh call SaveMdDraftCh()

function! SaveMdDraft() abort
  call SaveMdCommon("~/.md/.draft")
endfun
command! SaveMdDraft call SaveMdDraft()

function! SaveTemp() abort
  " let tmpfile = tempname() . '.md'
  " execute 'write! ' . tmpfile
  " exe ":e " . tmpfile
  " call SetTabs(2)
  let mdpath = Chomp(system('md -ne'))
  execute 'write! ' . mdpath
  exe ":e " . mdpath
endfun
command! SaveTemp call SaveTemp()
command! Md call SaveTemp()
nnoremap <silent> <Leader>m :<C-u>call SaveTemp()<CR>

function! SaveMdCommon(dir) abort
  let tmpfile = WriteToTemp()
  let title = GenerateViaLLM("gen-content-title.md", tmpfile)
  let now = localtime()
  let title = strftime("%Y-%m-%d", now) .. "-" .. title
  let title = input("Title: ", title,  "file")
  let dir = a:dir .. "/" .. strftime("%Y", now) .. "/" .. title
  call Hugolize()
  call SaveMemoInner(dir, "index")
endfun

function! SaveMemoInner(dir, title) abort
  let dir = a:dir
  let name = a:title
  if !isdirectory(expand(dir))
    " pオプション: 親ディレクトリが存在しない場合は作成する (parents)
    call mkdir(expand(dir), "p")
  endif
  exe ":w " . dir . "/" . name . ".md"
  exe ":e " . dir . "/" . name . ".md"
  return 0
endfun

function! WriteToTemp() abort
  let tmpfile = tempname()
  execute 'write! ' . tmpfile
  return tmpfile
endfunction

function! WriteSelectionToTemp() abort
  let tmpfile = tempname()

  " 選択範囲の取得
  " 1. 現在の無名レジスタの内容を保存
  let save_reg = @"
  " 2. 選択範囲をヤンク
  normal! gvy
  " 3. ヤンクした内容を変数に格納
  let selected_text = @"
  " 4. 無名レジスタの内容を元に戻す
  let @" = save_reg

  " 一時ファイルへの書き込み
  call writefile(split(selected_text, '\n'), tmpfile)

  return tmpfile
endfunction

" MEMO: prpName は一意に決まること
function! GenerateViaLLM(prpName, tmpfile) abort
  " システムコマンドへ渡す
  " MEMO: tmp内容が反映されないケースがるので、0.2秒待機
  let title = Chomp(system('sleep 0.2 && cat '..a:tmpfile..' | prp -ne '..a:prpName..' | llm -c tgpt -p groq'))
  " 一時ファイルを削除
  call delete(a:tmpfile)
  return title
endfun

function! CorrectEnglish() abort
  " 選択範囲を一時ファイルに保存
  let tmpfile = WriteSelectionToTemp()
  " LLMで修正
  let content = GenerateViaLLM("correct-english.md", tmpfile)

  " 選択範囲を修正された内容で置き換え
  let save_reg = @"
  let @" = content
  normal! gvp
  let @" = save_reg
endfun
" コマンドとして登録（範囲指定可能）
command! -range CorrectEnglish call CorrectEnglish()
" キーマッピング
vnoremap <Leader>m :<C-u>call CorrectEnglish()<CR>

" 全選択コピー
function! CopyAll() abort
  normal! ggVGy
endfun
command! CopyAll call CopyAll()
command! SellAll call CopyAll()

" silent command
function! SilentFExec(...) abort
  try
    silent exe a:1
  catch
  endtry
endfun
" 空白削除(末尾)
function! Trim() abort
  " ! はマップを展開しない
  call SilentFExec(':%s/[ \t]\+$//g')
endfun
command! Trim call Trim()
" 空白削除(先頭)
function! TrimHead() abort
  call SilentFExec(':%s/^[ \t]\+//g')
endfun
command! TrimHead call TrimHead()
" 空行削除
function! TrimLine() abort
  call SilentFExec(':%g/^$/d')
endfun
command! TrimLine call TrimLine()
command! TrimEmpty call TrimLine()
" 空白削除(両端)/カラム取得
function! PickUp(column) abort
  let i = 0
  let num = a:column - 1
  while i < num
    call TrimHead()
    call SilentFExec(':%s/^\S\+ \{-}//g')
    call TrimHead()
    let i += 1
  endwhile
  " Delete after target
  call SilentFExec(':%s/ .\+$//g')
  call Trim()
endfun
function! Strip(...) abort
  if a:0 >= 1
    call PickUp(a:1)
    call TrimLine()
    return
  endif
  call TrimHead()
  call Trim()
  call TrimLine()
endfunction
command! -nargs=? Strip call Strip(<f-args>)
function! TrimWord(...) abort
  let w = "'"
  if a:0 == 1
    w = a:1
  end
  call SilentFExec(':%s/^.\{-}\'.w.'//g')
  " call SilentFExec(':%s/\'.w.'.\+//g')
  call SilentFExec(':%s/\'.w.'.\{-}$//g')
  call TrimHead()
  call Trim()
  call TrimLine()
endfunction
command! -nargs=? TrimWord call TrimWord(<f-args>)
" 改行削除
function! OneLine() abort
  let dst = input("Replace LF to: ")
  call TrimHead()
  call Trim()
  call TrimLine()
  call SilentFExec(':%s/\n/'.dst.'/g')
  call Trim()
endfun
command! OneLine call OneLine()

" 改行付与
function! OneLineReverse() abort
  let dst = input("Input char to replace LF: ")
  call SilentFExec(':%s/'.dst.'/

/g')
endfun
command! OneLineReverse call OneLineReverse()
command! MultiLine call OneLineReverse()

" タブ空白変換
function! ToSpace(...) abort
  let recoveryNum = &tabstop
  let num = 4
  if a:0 >= 1
    let num = a:1
  end
  call SilentFExec(':set expandtab')
  call SetTabs(num)
  call SilentFExec(':retab! '.num)
  call SetTabs(recoveryNum)
endfun
command! -nargs=? ToSpace call ToSpace(<f-args>)
" 空白タブ変換
function! ToTab(...) abort
  let recoveryNum = &tabstop
  let num = 4
  if a:0 >= 1
    let num = a:1
  end
  call SilentFExec(':set noexpandtab')
  call SetTabs(num)
  call SilentFExec(':retab! '.num)
  call SetTabs(recoveryNum)
endfun
command! -nargs=? ToTab call ToTab(<f-args>)

function! ToSpace2() abort
  " Not work
  " %s/^\( \{4}\)\+/\=repeat('  ', len(submatch(0)) / 4)/
  call ToTab(4)
  call ToSpace(2)
endfun
command! ToSpace2 call ToSpace2()
function! ToSpace4() abort
  call ToTab(2)
  call ToSpace(4)
endfun
command! ToSpace4 call ToSpace4()

" 選択削除
function! DeleteSelected() abort
  call SilentFExec(':%s///g')
endfun
command! DeleteSelected call DeleteSelected()
" 選択部分以外を削除
function! DeleteUnSelected() abort
  if empty(@/)
    echo "検索パターンが空"
    return
  endif

  " 現在のバッファ内容を保存
  let l:lines = getline(1, '$')
  let l:all_content = join(l:lines, "\n")

  " マッチする部分を収集
  let l:matches = []
  let l:pattern = @/

  " すべてのマッチを検索
  let l:start = 0
  while 1
    let l:match_start = match(l:all_content, l:pattern, l:start)
    if l:match_start == -1
      break
    endif
    let l:match_end = matchend(l:all_content, l:pattern, l:start)
    let l:match_text = strpart(l:all_content, l:match_start, l:match_end - l:match_start)
    call add(l:matches, l:match_text)
    let l:start = l:match_end
  endwhile

  if len(l:matches) == 0
    echo "No matches found"
    return
  endif
  " バッファをクリアして、マッチした部分のみを挿入
  normal! ggdG
  call setline(1, l:matches)
  echo "Extracted " . len(l:matches) . " matches"
endfun
command! DeleteUnSelected call DeleteUnSelected()

" 検索結果の存在する行を削除
function! DeleteSelectedLine() abort
  " call SilentFExec(':%g//d')
  " NOTE: @/ は vim の正規表現になる(以下など)ので、grepとは一致しないことに注意
  " \v:  very magic: no need escape area e.g. /\v(foo|bar)
  " \zs: zoom start: e.g. /foo\zsbar => match `bar` after `foo`
  " \ze: zoom end  : e.g. /foo\zebar => match `foo` before `bar`
  let search = @/
  call ReplaceAllWithSystemCmdResult('grep -v -- '.shellescape(search))
endfun
command! DeleteSelectedLine call DeleteSelectedLine()
" 検索結果の存在しない行を削除
function! DeleteSelectedLineInvert() abort
  " call SilentFExec(':%v//d')
  " let search = histget('/', -1)
  let search = @/
  call ReplaceAllWithSystemCmdResult('grep -- '.shellescape(search))
endfun
command! DeleteSelectedLineInvert call DeleteSelectedLineInvert()

function! TrimSelectedLine() abort
  call SilentFExec(':%s/^.*'.histget('/',-1).'.*//g')
endfun
command! TrimSelectedLine call TrimSelectedLine()

function! TrimSelectedLineInvert() abort
  call SilentFExec(':%s/^\%(.*'.histget('/',-1).'.*\)\@!.*//g')
endfun
command! TrimSelectedLineInvert call TrimSelectedLineInvert()

" 指定文字より後ろを削除
function! DeleteAfter(...) abort
  let val = a:0 >= 1 ? a:1 : input("Input char to delete start: ")
  if val == ""
    echo "\nSpecify something.."
    return
  endif
  call SilentFExec(':%s/'.val.'.*//g')
endfun
command! -nargs=? DeleteAfter call DeleteAfter(<f-args>)

" 選択置換
function! ReplaceSelected() abort
  let dst = input("Replace to: ")
  call SilentFExec(':%s//'.dst.'/g')
endfun
command! ReplaceSelected call ReplaceSelected()

" 選択置換byClipboad
function! ReplacePaste() abort
  let dst = GetClipboad()
  call SilentFExec(':%s//'.dst.'/g')
endfun
command! ReplacePaste call ReplacePaste()

" Encode/LineEnd
function! Encode(type) abort
  if a:type == 0
    exe ':set ff=dos'
    exe ':set fileencoding=cp932'
    return
  endif
  exe ':set ff=unix'
  exe ':set fileencoding=utf-8'
endfun
command! Doslize call Encode(0)
command! ToWin call Encode(0)
command! ToDos call Encode(0)
command! Unixlize call Encode(1)
command! ToUnix call Encode(1)

function! ToCamelOrSnake(camel) range
  " 選択範囲またはファイル全体の各行に対して処理
  let lines = getline(a:firstline, a:lastline)
  let convertedLines = []
  for line in lines
    if a:camel
      " 最初の文字を小文字に変換（camelCaseでは最初の文字は小文字であるべき）
      let line = substitute(line, '^\(\u\)', '\l\1', '')
      " アンダースコアに続く文字を大文字に変換
      call add(convertedLines, substitute(line, '_\(\w\)', '\u\1', 'g'))
      continue
    endif
    " 大文字をアンダースコアに変換し、大文字を小文字にする
    let convertedLine = substitute(line, '\(\u\)', '_\l\1', 'g')
    " 文字列の先頭がアンダースコアの場合は削除
    let convertedLine = substitute(convertedLine, '^_', '', '')
    call add(convertedLines, convertedLine)
  endfor
  " 変換したテキストを元の位置に置換
  call setline(a:firstline, convertedLines)
endfunction
command! -range=% ToCamel <line1>,<line2>call ToCamelOrSnake(1)
command! -range=% ToSnake <line1>,<line2>call ToCamelOrSnake(0)

" コマンドを実行し、バッファに書き込み
function! s:cmd_capture(q_args) "{{{
  redir => output
  silent execute a:q_args
  redir END
  let output = substitute(output, '^\n\+', '', '')

  belowright new

  silent file `=printf('[Capture: %s]', a:q_args)`
  setlocal buftype=nofile bufhidden=unload noswapfile nobuflisted
  call setline(1, split(output, '\n'))
endfunction "}}}

" Capture コマンド定義
command!
\ -nargs=+ -complete=command
\ Capture
\ call s:cmd_capture(<q-args>)

"" 全てのマッピングを表示
"  :AllMaps
"" どのスクリプトで定義されたかの情報も含め表示
"  :verbose AllMaps <buffer>
command!
\ -nargs=* -complete=mapping
\ AllMaps
\ call s:cmd_capture("map <args> | map! <args> | lmap <args>")


" テスト用関数
function! TestScript() abort
  Debug hoge
  echo "pwd:".getcwd()
  echo "uname:".system("uname")
  echo "OSTYPE:".system("echo $OSTYPE")
  echo "IsUbuntu: ".IsUbuntu()
  echo "Clipboad: ".GetClipboad()
endfun
command! TestScript call TestScript()

function! ReplaceAllWithSystemCmdResult(command) abort
  " 全行格納
  let lines = getline(1,"$")
  " システムコマンドへ渡す
  let output = system(a:command, lines)
  " 結果がそのままだとNULL文字で張り付く為、配列へ格納
  let output_lines = split(output, "\n")
  " '%'        => すべての行を指定
  " 'delete _' => `_`(ブラックホールレジスタ("_))を指定して、削除を行う
  silent execute ':%delete _'
  " 1行目から貼り付け
  call setline(1, output_lines)
endfun

" JavaBean クラス定義項目リスト化
function! JavaBeanToList() abort
  call CloneBufferToNewTab()
  if executable('sed')
    call ReplaceAllWithSystemCmdResult("grep -E '(private|public|protected).*;' |sed -e 's,^.*\\(private\\|public\\|protected\\).*[ \\t]\\+\\(\\w\\+\\);,\\2,g'")
    return
  endif
  call SilentFExec(':%v/private/d')
  call SilentFExec(':%s/;//g')
  call Strip(3)
endfun

command! JavaBeanToList call JavaBeanToList()

function! CloneBufferToNewTab()
  normal! ggVGy
  tabnew
  normal! ggP
endfunction
command! CloneBufferToNewTab call CloneBufferToNewTab()

" Table
function! Table() abort
  call SilentFExec(':%s/[\/\*;\(\),]/ /g')
  call Strip()
  call SilentFExec(':%s/ \+/\t/g')
endfun
command! Table call Table()

" Generate Diffarable table
function! DiffTable() abort
  let divideLineNumber = line(".") + 1
  let tab = "\t"
  let aLines = getline(0, divideLineNumber)
  let bLines = getline(divideLineNumber, line("$"))
  call SilentFExec('sort u')
  call Strip()

  let lineNumber = 0
  let allLines = getline(0, line("$"))
  for line in allLines
    let lineNumber += 1
    let outputLine = ""
    " echo lineNumber.":for => ".line
    let outputLine = line . tab
    for aLine in aLines
      if line == aLine
        " echo lineNumber.":a: much! ".aLine
        " let outputLine .= aLine
        let outputLine .= "X"
        break
      endif
    endfor

    let outputLine .= tab
    for bLine in bLines
      if line == bLine
        " let outputLine .= bLine
        let outputLine .= "X"
        break
      endif
    endfor
    call setline(lineNumber, outputLine)
  endfor
endfun
command! DiffTable call DiffTable()

" noremap <F5> <ESC>:call RUN()<ENTER>
" function! RUN()
"   :w|!./%;read
" endfunction

function! ToCsv() abort
  call TrimLine()
  call SilentFExec(":%s/\t\/','/g")
  call SilentFExec(":%s/^/'/g")
  call SilentFExec(":%s/$/'/g")
endfun
command! ToCsv call ToCsv()


" ファイルコピー作成
function! Buckup() abort
  " :t はファイル名のみ取得、:r は拡張子を除外
  let base_name = expand('%:t:r')
  " .bk1などを除外
  " substitute
  "   base_name: 対象文字列
  "   \.bk\d\+$: .bkに続く1つ以上の数字が末尾にマッチ
  "   '': 空文字列に置換
  "   4th arg: フラグ指定なし (g:グローバル置換、i:大文字小文字無視などのフラグを指定しない)
  let base_name = substitute(base_name, '\.bk\d\+$', '', '')
  " .bkを除外
  let base_name = substitute(base_name, '\.bk$', '', '')
  let ext = expand('%:e')
  let count = 1
  let def_fname = base_name . '.bk.' . ext
  while filereadable(expand("%:p:h") . "/" . def_fname)
    let count += 1
    let def_fname = base_name . '.bk' . count . '.' . ext
  endwhile
  let fname = input("Input FileName: ", def_fname)
  let fpath = expand("%:p:h") . "/" . fname
  redraw
  call SilentFExec(':w '.fpath)
  echo "==> " . fpath . " created."
endfun
command! Buckup call Buckup()
command! Bk call Buckup()
command! Copy call Buckup()

" yank to remote
let g:y2r_config = {
  \   'tmp_file': '/tmp/exchange_file',
  \   'key_file': expand('$HOME') . '/.exchange.key',
  \   'host': 'localhost',
  \   'port': 52224,
  \ }
function! Yank2Remote()
  call writefile(split(@", '\n'), g:y2r_config.tmp_file, 'b')
  let s:params = ['cat %s %s | nc -w1 %s %s']
  for s:item in ['key_file', 'tmp_file', 'host', 'port']
      let s:params += [shellescape(g:y2r_config[s:item])]
  endfor
  let s:ret = system(call(function('printf'), s:params))
endfunction
nnoremap <silent> ,y :call Yank2Remote()<CR>

command! -nargs=*
\   Debug
\   try
\|      echom <q-args> ":" string(<args>)
\|  catch
\|      echom <q-args>
\|  endtry

" C2A0問題修正
function! ReplaceC2A0() abort
  " %s/\%ua0//
  call SilentFExec(":%s/\\%ua0/ /g")
endfun
command! ReplaceC2A0 call ReplaceC2A0()
command! FixC2A0 call ReplaceC2A0()
function! FindC2A0() abort
  " https://stackoverflow.com/questions/1803539/how-do-i-turn-on-search-highlighting-from-a-vim-script
  call feedkeys("/\\%ua0\<CR>")
endfun
command! FindC2A0 call FindC2A0()

" 開いているファイルのディレクトリをエクスプローラで開く
function! Open()
  " " SSH 越しではリモートで `open` を実行しても意味がないのでスキップ
  " if !empty($SSH_CONNECTION) || !empty($REMOTEHOST)
  "   echo "Skip Open: SSH session detected (would open on remote)"
  "   return
  " endif
  " let modifiers = '%:p:h'
  " if expand('%:e') ==? 'html'
  "   let modifiers = '%:p'
  " endif
  " call system('open ' . expand(modifiers))
  call system('open ' . expand('%:p'))
endfunction
command! Open call Open()
map <silent> qn :!open %:h>&/dev/null<ENTER>

" function! OpenTerm()
"   let l:current_file_d = expand('%:p:h')
"   call system('tmux split-window -v cd ' . l:current_file_d)
" endfunction
" command! OpenTerm call OpenTerm()

function! OpenChangePath()
  " 現在のファイルパスを取得
  let current_path = expand('%:p')
  " プロンプトを表示し、ユーザーにパスを入力してもらう
  let user_path = input('Enter file path: ', current_path, 'file')
  " ユーザーがEnterを押したら、新しいタブを開いてそのパスのファイルを開く
  if !empty(user_path)
      execute 'tabnew ' . user_path
  endif
endfunction

" OpenChangePathコマンドを定義
command! OpenChangePath call OpenChangePath()

function! Code(opts)
let l:path = expand('%:p')
  if a:opts =~# 'r'
    let l:path = GetGitRoot()
  endif
call system('code ' . l:path)
endfunction
command! -nargs=* Code call Code(<q-args>)

function! Cursor(opts)
let l:path = expand('%:p')
  if a:opts =~# 'r'
    let l:path = GetGitRoot()
  endif
call system('cursor ' . l:path)
endfunction
command! -nargs=* Cursor call Cursor(<q-args>)
command! -nargs=* R call Cursor(<q-args>)

function! ReOpenUtf8()
  exe "e ++enc=utf-8"
endfunction
function! ReOpenShiftJis()
  exe "e ++enc=shift-jis"
endfunction
command! -nargs=0 ReOpenUtf8 call ReOpenUtf8()
command! -nargs=0 ReOpenShiftJis call ReOpenShiftJis()

" Strip column list from mysql ddl sql
"   ex) src: ^___`target_col_name`___
"       dst: target_col_name
function! MysqlDdlStripCols() abort
  %s/\(^.\{-}`\|`.*\)//g
endfunction
command! MysqlDdlStripCols call MysqlDdlStripCols()

function! FormatXml()
  %s/></>\r</g | filetype indent on | setf xml | normal gg=G
endfunction
command! FormatXml call FormatXml()

function! ToMdTable() range
  " Get the selected text
  let lines = getline(a:firstline, a:lastline)

  " Get the number of columns
  let num_cols = len(split(lines[0], '\t'))

  " Set the header row
  let header = '| ' . join(map(range(1, num_cols), 'printf("Column %d", v:val)'), ' | ') . ' |'
  let separator = '|:-' . repeat('-:|:', num_cols - 1) . '-:|'

  " Convert each row to a table row
  let rows = []
  for line in lines
    let cells = split(line, '\t')
    let row = '| ' . join(cells, ' | ') . ' |'
    call add(rows, row)
  endfor

  " Combine the header, separator, and rows into a table
  let table = [header, separator] + rows

  " Replace the selected lines with the table
  execute a:firstline . ',' . a:lastline . 'delete'
  call append(a:firstline - 1, table)
endfunction
" https://www.xmisao.com/2014/03/19/how-to-define-range-specific-command-in-vim.html
command! -range ToMdTable <line1>,<line2>call ToMdTable()
vnoremap <silent> <leader>md :ToMdTable<cr>

" ALT+P で paste_img 外部コマンドを実行
function! PasteImage() abort
  if ! executable("paste_img")
    echo "paste_img not found."
    return
  endif
  let dstf = Chomp(system('paste_img -w -d ' . expand('%:p:h')))
  let filename = fnamemodify(dstf, ":t") " :t 指定でファイル名のみを取得
  call append('.', '!['..filename..']('..filename..')')
  echo "==> " . dstf . " generated."
endfunction
command! PasteImage call PasteImage()
nnoremap <silent> <M-p> :call PasteImage()<CR>

function! FixShellCheckError() abort
  execute system('shellcheck -f diff '.expand('%:p').' | (cd / && patch -p1 >&/dev/null)')
  execute 'checktime'
endfunction
command! FixShellCheckError call FixShellCheckError()

function! ReplaceMdList2Csv(arr) range
  let lines = getline(a:firstline, a:lastline)
  let csv = join(map(lines, {key, val-> substitute(val, '^\s*-\s*', '', '')}), ", ")
  if a:arr == "array"
    let csv = "["..csv.."]"
  endif
  " Replace the selected lines with the table
  execute a:firstline . ',' . a:lastline . 'delete'
  call append(a:firstline - 1, csv)
endfunction
command! -range ReplaceMdList2Csv <line1>,<line2>call ReplaceMdList2Csv('csv')
command! -range ReplaceMdList2Array <line1>,<line2>call ReplaceMdList2Csv('array')

function! ReplaceTsvNewlines()
  "================================ gpt say sample1
  " " 各行をダブルクォーテーションで囲む
  " %s/^\v(.+)$/\"\1\"/
  " " ダブルクォーテーション内の改行をスペースに置換
  " " \v: very magic: (非常に多くのメタ文字を有効にする)
  " " \zs: 検索パターンの開始位置を指定
  " " \ze: 検索パターンの終了位置を指定
  " %s/\v"\zs\n\ze"/ /g
  " " 各レコードの終端のダブルクォーテーションをタブに置換
  " %s/\v"\n"/\t/g
  " " 末端に余計なタブが残る場合があるので削除
  " %s/\t$//g
  "================================ gpt say sample2
  " :%g/[^"]$/: ファイル内のすべての行に対して正規表現[^"]$を満たす行を検索します。
  " これは、行末がダブルクォーテーションではない行を選択します。
  " normal! J : 選択された各行に対して、VimノーマルモードのJコマンドを適用します。
  " :%g/[^"]$/normal! J
  "================================
  " ユーザーから置換文字を入力
  let l:replace_char = input('Enter replacement character: ', '')
  if l:replace_char == ''
    " デフォルトは ' '
    let l:replace_char = ' '
  endif
  " 置換処理、行末がダブルクォーテーションでない行に対して改行を入力した文字に置換
  " \=l:replace_char: `\=`: 右側の置換部分でevalを行う
  :%s/\([^"]\)$\n/\=submatch(1)..l:replace_char/g
endfunction
command! ReplaceTsvNewlines call ReplaceTsvNewlines()

function! DisableLinting() abort
  ALEDisable
  " LspStopServer => Not Such command Exist
  let g:ale_enabled = 0
  let g:lsp_diagnostics_enabled = 0
  let g:lsp_diagnostics_echo_cursor = 0
  " let g:lsp_diagnostics_highlights_enabled = 0
  " editorconfig-vim (Vim) 用
  if g:plug.is_installed('editorconfig-vim')
    let b:EditorConfig_disable = 1
  endif
  " Neovim 組み込み editorconfig 用: 登録済み BufWritePre を解除
  " グループ名は Neovim 0.11+ で 'nvim.editorconfig' (ドット入り) なので Lua API を使う
  if has('nvim')
    let g:editorconfig = v:false
    lua vim.api.nvim_clear_autocmds({event='BufWritePre', group='nvim.editorconfig'})
  endif
  echo "==> ALE/LSP/EditorConfig disabled."
endfunction
command! DisableLinting call DisableLinting()

function! EnableLinting() abort
  ALEEnable
  " LspStartServer => Not Such command Exist
  let g:ale_enabled = 1
  let g:lsp_diagnostics_enabled = 1
  let g:lsp_diagnostics_echo_cursor = 1
  " let g:lsp_diagnostics_highlights_enabled = 1
  if g:plug.is_installed('editorconfig-vim')
    let g:EditorConfig_disable = 0
  endif
  if has('nvim')
    let b:editorconfig = v:true
    " 再適用したいなら :edit でバッファ再読込
  endif
  echo "==> ALE/LSP/EditorConfig enabled."
endfunction
command! EnableLinting call EnableLinting()

function! ToggleLinting() abort
  if !exists('g:ale_enabled')
    return
  endif
  if g:ale_enabled
    call DisableLinting()
    return
  endif
  call EnableLinting()
endfunction
command! ToggleLinting call ToggleLinting()
nnoremap <silent> <Space>v :call ToggleLinting()<CR>

" [Markdownでサクッと選択した文字列にリンクを追加する方法](https://zenn.dev/skanehira/articles/2021-11-29-vim-paste-clipboard-link)
let s:clipboard_register = has('linux') || has('unix') ? '+' : '*'
function! InsertMarkdownLink() abort
  " use register `9`
  let old = getreg('9')
  let link = trim(getreg(s:clipboard_register))
  if link !~# '^http.*'
    normal! gvp
    return
  endif
  " replace `[text](link)` to selected text
  normal! gv"9y
  let word = getreg(9)
  let newtext = printf('[%s](%s)', word, link)
  call setreg(9, newtext)
  normal! gv"9p
  " restore old data
  call setreg(9, old)
endfunction
augroup markdown-insert-link
  au!
  au FileType markdown vnoremap <buffer> <silent> p :<C-u>call InsertMarkdownLink()<CR>
augroup END

" function! SendBufferToCommandAndClose()
"   " 現在のバッファの内容を一時ファイルに保存
"   execute 'write! /tmp/buff_prp.tmp'
"   " terminal を開いてコマンドを実行し、実行後に閉じる
"   " execute 'terminal cat<'..tmpfile..' | prp -ne>'..tmpfile2..' && sleep 0.5 && exit'
"   " execute 'terminal cat< /tmp/buff_prp.tmp | prp -ne >/tmp/buff_prp.md && nvim /tmp/buff_prp.md'
"   " system('cat< /tmp/buff_prp.tmp | prp -ne >/tmp/buff_prp.md')
"   "
"   "
"   "  " prpコマンドを実行して結果を一時ファイルに保存
"   call system('cat /tmp/buff_prp.tmp | prp -ne > /tmp/buff_prp.md')
"   " 現在のバッファで一時ファイルを開く
"   execute 'edit /tmp/buff_prp.md'
"   "
"   " 一時ファイルを削除
"   " call delete(tmpfile)
"   " exe "e /tmp/buff_prp.md"
"   " normal ggVGd
"   " normal "+p
" endfunction

function! SendBufferToCommandAndClose()
  " 現在のバッファの内容を一時ファイルに保存
  execute 'write! /tmp/buff_prp.tmp'
  " 先に開いておく
  " system('touch /tmp/buff_prp.md')
  execute 'edit /tmp/buff_prp.md'

  " 新しいタブでターミナルを開き、prpコマンドを実行
  execute 'tabnew | terminal cat /tmp/buff_prp.tmp | prp -ne >/tmp/buff_prp.md'
  " ターミナルバッファが閉じられたときに実行されるオートコマンドを設定
  augroup prp_terminal
    autocmd!
    autocmd TermClose <buffer> call PostPrpProcess()
  augroup END
  " 結果を処理する関数
  function! PostPrpProcess()
    " 再描画の為に実施
    execute 'edit /tmp/buff_prp.md'
    " 一時的なオートコマンドグループを削除
    augroup prp_terminal
      autocmd!
    augroup END
  endfunction
endfunction

nnoremap <M-m> :call SendBufferToCommandAndClose()<CR>

function! ConvertMdNumberToOne()
  " 行頭の数字を1に変換
  %s/^\d\. /1. /g
  " 行頭以外の数字を1に変換
  %s/  \d\. /  1. /g
endfunction
command! ConvertMdNumberToOne call ConvertMdNumberToOne()


" 半角全角変換
function! ZenkakuHankakuRange(mode, ...)
  let z = '０１２３４５６７８９ＡＢＣＤＥＦＧＨＩＪＫＬＭＮＯＰＱＲＳＴＵＶＷＸＹＺａｂｃｄｅｆｇｈｉｊｋｌｍｎｏｐｑｒｓｔｕｖｗｘｙｚ'
  let h = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
  let s = a:mode ==# 'zen' ? h : z
  let d = a:mode ==# 'zen' ? z : h
  let s_list = split(s, '\zs')
  let d_list = split(d, '\zs')

  " ビジュアルモードで選択されている場合はその範囲を使用
  let range = visualmode() != '' ? "'<,'>" : '%'

  for i in range(len(s_list))
    try
      let cmd = range . 's/' . escape(s_list[i], '/\') . '/' . escape(d_list[i], '/\') . '/g'
      silent execute cmd
    catch /^Vim\%((\a\+)\)\=:E486/
      " パターンが見つからない場合は無視
    endtry
  endfor
endfunction
command! -range Zen call ZenkakuHankakuRange('zen')
command! -range Han call ZenkakuHankakuRange('han')
command! -range ToZen call ZenkakuHankakuRange('zen')
command! -range ToHan call ZenkakuHankakuRange('han')

function! ShowTabs() abort
  :set shiftwidth?
  :set tabstop?
  :set softtabstop?
  :set expandtab?
endfun
command! ShowTabs call ShowTabs()

function! Issue(args) abort
  let tmpfile = WriteToTemp()
  if !exists('*jobstart')
    echo "jobstart not found. Please update Neovim to use this command."
    return
  endif
  let cmd = ['issue']
  call add(cmd, '-f')
  call add(cmd, tmpfile)
  if !empty(a:args)
    call add(cmd, '-t')
    call add(cmd, a:args)
  endif
  call jobstart(cmd)
endfunction
command! -nargs=* Issue call Issue(expand('<args>'))

function! Bom()
  set bomb
  write
endfunction
command! Bom call Bom()

function! BomRemove()
  set nobomb
  write
endfunction
command! BomRemove call BomRemove()

" NOTE: check syntax group
"   `:echo synIDattr(synID(line('.'), col('.'), 1), 'name')`
function! s:show_syntax_info() abort
  let synid = synID(line('.'), col('.'), 1)
  let transid = synIDtrans(synid)
  echo 'Syntax Group:'
  echo '  Name:      ' . synIDattr(synid, 'name')
  echo '  Highlight: ' . synIDattr(transid, 'name')
  echo '  FG:        ' . synIDattr(transid, 'fg')
  echo '  BG:        ' . synIDattr(transid, 'bg')
endfunction

command! SyntaxInfo call s:show_syntax_info()

" Close special buffers if only
" https://zenn.dev/vim_jp/articles/ff6cd224fab0c7
function! s:close_special_windows() abort
  " 現在のウィンドウ番号を取得
  let current_win = winnr()
  " すべてのウィンドウをループして調べる
  for winnr in range(1, winnr('$'))
    " カレント以外を調査
    if winnr != current_win
      let buftype = getbufvar(winbufnr(winnr), '&buftype')
      " buftypeが空文字（通常のバッファ）があればループ終了
      if buftype ==# ''
        return
      endif
    endif
  endfor
  " ここまで来たらカレント以外がすべて特殊ウィンドウということなので
  " カレント以外をすべて閉じる
  only!
  " この後、ウィンドウ1つの状態でquitが実行されるので、Vimが終了する
endfunction
autocmd QuitPre * call s:close_special_windows()

" Markdownバッファをリッチテキストとしてクリップボードにコピー
function! CopyAsRichText() abort
  if !executable('pandoc')
    echo "pandoc not found."
    return
  endif
  if !executable('clip')
    echo "clip not found."
    return
  endif
  let tmpfile = tempname() . '.md'
  execute 'write! ' . tmpfile
  call system('pandoc -f markdown -t html ' . shellescape(tmpfile) . ' | clip')
  call delete(tmpfile)
  echo "Copied as rich text!"
endfunction
command! CopyAsRichText call CopyAsRichText()
nnoremap <silent> <M-Y> :call CopyAsRichText()<CR>


" Goto file under cursor
" - `gf`: カーソル下のファイル名を開く
" - `gF`: カーソル下のファイル名＋行番号を開く（例: `foo.txt:42` なら 42 行目で開く）
" noremap gf <C-W>gF
" noremap gF <C-W>gf
" カーソル下の word からパス文字列を抽出 (クォート / @ を除去)
function! s:extract_path_from_word(word) abort
  let l:w = substitute(a:word, '^@', '', '')
  return substitute(l:w, '[`''"<>()[\]]', '', 'g')
endfunction

" token (空白区切りの 1 語) をファイルパスと行番号に解決する
" 戻り値: [resolved_path, lnum]。解決できなければ ['', 0]
function! s:resolve_token_as_path(token, bases) abort
  " Markdown link `[text](path)` の括弧内 path を優先的に拾う
  let l:cand = a:token
  let l:md = matchstr(a:token, '\v\(\zs[^)]+\ze\)')
  if !empty(l:md)
    let l:cand = l:md
  endif
  let [l:cand, l:lnum] = s:split_lnum(s:extract_path_from_word(l:cand))
  return [s:resolve_path(l:cand, a:bases), l:lnum]
endfunction

" 末尾の行番号指定を外す。戻り値: [path, lnum]。指定が無ければ lnum は 0
"   `path:42`, `path:+42`, `path#L42` を受ける
"   範囲指定 (`path:42-99`, `path#L42-L99`) は開始行だけ使う (終了行は捨てる)
"   grep -n / compiler の `path:42:` `path:42:7:` も受ける (桁と末尾 `:` は捨てる)
function! s:split_lnum(cand) abort
  let l:m = matchlist(a:cand, '\v^(.{-1,})(:\+?|#L)(\d+)(-L?\d+)?(:\d+)?:?$')
  return empty(l:m) ? [a:cand, 0] : [l:m[1], str2nr(l:m[3])]
endfunction

" percent-encode (`%28` など) を元のバイト列に戻す。日本語の UTF-8 も連続したバイトとして戻る
function! s:percent_decode(s) abort
  return substitute(a:s, '%\(\x\x\)', '\=eval(printf(''"\x%s"'', submatch(1)))', 'g')
endfunction

" Markdownリンクのリンク先 `[text](dest)` の dest をファイルパスと行番号に解決する
" 戻り値: [resolved_path, lnum]。解決できなければ ['', 0]
"   行番号は decode の前に外す。decode 後だと名前の `#` (`%23`) を行番号指定と読む
"   s:resolve_token_as_path には通さない。decode で戻した名前の `(` `)` を削ってしまう
function! s:resolve_link_dest(dest, bases) abort
  let l:dest = substitute(a:dest, '^<\(.*\)>$', '\1', '')
  let [l:cand, l:lnum] = s:split_lnum(l:dest)
  return [s:resolve_path(s:percent_decode(l:cand), a:bases), l:lnum]
endfunction

" 指定ディレクトリの git root を返す (非 git / 失敗時は '')
function! s:git_root_of(dir) abort
  if empty(a:dir)
    return ''
  endif
  let l:out = system('git -C ' . shellescape(a:dir) . ' rev-parse --show-toplevel')
  return v:shell_error == 0 ? substitute(l:out, '\n\+$', '', '') : ''
endfunction

" 空でなく未登録のディレクトリだけ追加
function! s:add_base(bases, dir) abort
  if !empty(a:dir) && index(a:bases, a:dir) < 0
    call add(a:bases, a:dir)
  endif
endfunction

" 現在ファイルから相対パス探索のベースディレクトリ一覧を構築する
" (token 非依存なので OpenUrlOrFilePathOnCursor で 1 回だけ呼ぶ)
"   1. 見かけのファイルのディレクトリとその git root
"   2. symlink を辿った実体のディレクトリとその git root (別 repo 参照対応)
function! s:search_bases() abort
  let l:bases = []
  let l:file = expand('%:p')
  if empty(l:file)
    return l:bases
  endif
  let l:dir = fnamemodify(l:file, ':h')
  call s:add_base(l:bases, l:dir)
  call s:add_base(l:bases, s:git_root_of(l:dir))
  let l:real = resolve(l:file)
  if l:real !=# l:file
    let l:rdir = fnamemodify(l:real, ':h')
    call s:add_base(l:bases, l:rdir)
    call s:add_base(l:bases, s:git_root_of(l:rdir))
  endif
  return l:bases
endfunction

" path の実体を解決。見つからなければ '' を返す
" a:bases は s:search_bases() が作る相対パス探索のベースディレクトリ一覧
function! s:resolve_path(path, bases) abort
  if empty(a:path)
    return ''
  endif
  " ~ はホーム展開してから判定
  if a:path =~# '^\~'
    let l:p = fnamemodify(a:path, ':p')
    return (filereadable(l:p) || isdirectory(l:p)) ? l:p : ''
  endif
  " cwd 相対も絶対パスもこの 1 回で判定できる
  if filereadable(a:path) || isdirectory(a:path)
    return a:path
  endif
  " 絶対パスは相対フォールバックに流さず打ち切り
  if a:path =~# '^/'
    return ''
  endif
  " 相対パスはベースディレクトリ群を順に探索 (最初に当たったものを返す)
  for l:base in a:bases
    let l:resolved = l:base . '/' . a:path
    if filereadable(l:resolved) || isdirectory(l:resolved)
      return l:resolved
    endif
  endfor
  return s:resolve_path_suffix(a:path, a:bases)
endfunction

" 末尾一致が複数あって開けなかったパスの一覧。要素は [書かれたパス, 候補のリスト]
let s:ambiguous_paths = []

" 書かれたパスが末尾と一致する git 追跡ファイルを返す (`internal/x.go` => `api/app/internal/x.go`)
"   repo は編集中のファイル側、cwd 側の順に探し、一致があった repo で決める
"   複数に一致したら '' を返し、候補を s:ambiguous_paths に残す
"   名前だけの語は、文中の単語が無関係なファイルに当たるので対象にしない
function! s:resolve_path_suffix(path, bases) abort
  let l:path = substitute(a:path, '^\%(\./\)\+', '', '')
  if l:path !~# '[^/]/[^/]'
    return ''
  endif
  let l:roots = []
  for l:dir in a:bases + [getcwd()]
    call s:add_base(l:roots, s:git_root_of(l:dir))
  endfor
  let l:spec = shellescape(':(glob)**/' . escape(l:path, '\*?['))
  for l:root in l:roots
    let l:files = systemlist('git -C ' . shellescape(l:root) . ' -c core.quotePath=false ls-files -- ' . l:spec)
    if v:shell_error != 0
      continue
    endif
    call filter(map(l:files, 'l:root . "/" . v:val'), 'filereadable(v:val)')
    if len(l:files) == 1
      return l:files[0]
    endif
    if !empty(l:files)
      call add(s:ambiguous_paths, [a:path, l:files])
      return ''
    endif
  endfor
  return ''
endfunction

function! s:report_ambiguous_paths() abort
  echohl WarningMsg
  for [l:path, l:files] in s:ambiguous_paths
    echomsg printf('%s: multiple files match.', l:path)
    for l:file in l:files
      echomsg '  ' . l:file
    endfor
  endfor
  echohl None
endfunction

" 現在行 (ビジュアル選択時は選択範囲の各行) を空白区切りで走査し、
" 見つかった URL/ファイルパスを「全件」処理する (カーソル位置には依存しない)
"   - URL (bare / Markdownリンク [text](url) の url) → ブラウザで開く
"   - ファイルパス → 新しいタブで開く (gf と同じ動き)
" URL を含む行はその行のパス判定をしない (URL 優先)
function! s:collect_urls(line) abort
  let l:urls = []
  let l:start = 0
  while 1
    let [l:m, l:s, l:e] = matchstrpos(a:line, 'https\?://[^ \t)\]>]\+', l:start)
    if l:s == -1
      break
    endif
    call add(l:urls, l:m)
    let l:start = l:e
  endwhile
  return l:urls
endfunction

" 解決結果 [path, lnum] がファイルパスなら paths に追加する
function! s:add_resolved_path(paths, resolved) abort
  if !empty(a:resolved[0])
    call add(a:paths, a:resolved)
  endif
endfunction

function! s:split_wikilink(inner) abort
  let l:parts = matchlist(a:inner, '\v^([^#|]*)%(#([^|]*))?')
  return [trim(l:parts[1]), trim(l:parts[2])]
endfunction

function! s:find_heading_lnum(path, heading) abort
  let l:pat = '\C^#\+\s\+\V' . escape(a:heading, '\') . '\m\s*$'
  return max([1, match(readfile(a:path), l:pat) + 1])
endfunction

let s:wikilink_pat = '\v\[\[([^\]]+)\]\]'

function! s:collect_wikilinks(line) abort
  let l:inners = []
  call substitute(a:line, s:wikilink_pat, '\=add(l:inners, submatch(1))', 'g')
  return l:inners
endfunction

function! s:wikilink_bases(bases) abort
  let l:out = []
  for l:base in a:bases
    call s:add_base(l:out, l:base)
    let l:root = s:git_root_of(l:base)
    if empty(l:root) || stridx(l:base, l:root . '/') != 0
      continue
    endif
    let l:cur = l:base
    while l:cur !=# l:root
      let l:cur = fnamemodify(l:cur, ':h')
      call s:add_base(l:out, l:cur)
    endwhile
  endfor
  return l:out
endfunction

function! s:resolve_wikilink(inner, bases) abort
  let [l:name, l:heading] = s:split_wikilink(a:inner)
  let l:cands = []
  for l:base in a:bases
    call extend(l:cands, [l:base . '/' . l:name . '.md', l:base . '/' . l:name])
  endfor
  let l:found = empty(l:name) ? [] : filter(l:cands, 'filereadable(v:val)')
  if empty(l:found)
    return ['', 0]
  endif
  return [l:found[0], empty(l:heading) ? 0 : s:find_heading_lnum(l:found[0], l:heading)]
endfunction

function! s:collect_paths(line, bases) abort
  let l:paths = []
  " 1. Markdownリンク [text](path) の () 内を行全体から抽出 (空白を含むパス対応)
  "    () で境界が一意に決まるので token split より先に拾う
  let l:start = 0
  while 1
    let [l:m, l:s, l:e] = matchstrpos(a:line, '\v\[[^\]]*\]\(\zs[^)]+\ze\)', l:start)
    if l:s == -1
      break
    endif
    call s:add_resolved_path(l:paths, s:resolve_link_dest(l:m, a:bases))
    let l:start = l:e
  endwhile
  " 2. Markdownリンクを除去した残りを空白区切り token として走査 (bare パス)
  let l:rest = substitute(a:line, '\v\[[^\]]*\]\([^)]+\)', ' ', 'g')
  "    バッククォートも区切りにする (【7】`path` のように、空白なしで文字が隣接する行がある)
  "    `path`:42 は行番号が離れないように、閉じ側だけ先に外す
  let l:rest = substitute(l:rest, '\v`\ze(:\+?|#L)\d', '', 'g')
  for l:token in split(l:rest, '[[:space:]`]\+')
    call s:add_resolved_path(l:paths, s:resolve_token_as_path(l:token, a:bases))
  endfor
  return l:paths
endfunction

" 行中の `ADR-<番号>` 参照を集める (大小無視)。戻り値: 番号 (数値) のリスト
"   実データに `ADR-007` と `ADR-0007` が混在するため番号は数値化して返す
"   Markdownリンク [text](path) は path 側 (s:collect_paths) で解決されるため
"   除去してから走査し、リンク内 ADR とパスの二重オープンを防ぐ
function! s:collect_adrs(line) abort
  let l:nums = []
  let l:rest = substitute(a:line, '\v\[[^\]]*\]\([^)]+\)', ' ', 'g')
  let l:start = 0
  while 1
    let [l:m, l:s, l:e] = matchstrpos(l:rest, '\c\<ADR-\zs\d\+', l:start)
    if l:s == -1
      break
    endif
    call add(l:nums, str2nr(l:m))
    let l:start = l:e
  endwhile
  return l:nums
endfunction

" 行中の tasks の ID (YYYYMMDD-HHMMSS) を集める。戻り値: ID のリスト
"   パス・ファイル名・長い数字列の一部は ID として拾わない。
"   Markdownリンクは s:collect_paths が解決するので除去してから走査する
function! s:collect_tasks_ids(line) abort
  let l:ids = []
  let l:rest = substitute(a:line, '\v\[[^\]]*\]\([^)]+\)', ' ', 'g')
  let l:start = 0
  while 1
    let [l:m, l:s, l:e] = matchstrpos(l:rest, '\v(^|[^0-9A-Za-z_/.-])\zs\d{8}-\d{6}\ze\.?([^0-9A-Za-z_/.-]|$)', l:start)
    if l:s == -1
      break
    endif
    call add(l:ids, l:m)
    let l:start = l:e
  endwhile
  return l:ids
endfunction

" tasks の ID ごとに task.md をタブで開く (同じ ID は 1 回)。引けない ID はエラーを出して飛ばす
function! s:open_tasks_ids(ids) abort
  for l:id in uniq(sort(copy(a:ids)))
    let l:out = trim(system('tasks show ' . shellescape(l:id) . ' --path'))
    if v:shell_error != 0
      echohl ErrorMsg
      echomsg l:out
      echohl None
      continue
    endif
    execute 'tabedit ' . fnameescape(l:out)
  endfor
endfunction

" ADR 番号を開く対象に解決する。戻り値: ['file'|'dir'|'error', path]
"   a:bases は s:search_bases() の探索ベース (先頭から docs/adr を持つ repo を採用)
"   1. {repo_root}/docs/adr/NNNN-*.md を番号の数値一致で探索
"   2. 無ければ index (0000-index.md / index.md)
"   3. 無ければ docs/adr ディレクトリ
"   4. docs/adr 自体が無ければ error
function! s:resolve_adr(num, bases) abort
  let l:adr_dir = ''
  for l:base in a:bases
    let l:d = l:base . '/docs/adr'
    if isdirectory(l:d)
      let l:adr_dir = l:d
      break
    endif
  endfor
  if empty(l:adr_dir)
    return ['error', '']
  endif
  " 1. 専用ファイル NNNN-*.md (先頭数字を数値化して一致判定)
  for l:f in glob(l:adr_dir . '/*.md', 0, 1)
    let l:lead = matchstr(fnamemodify(l:f, ':t'), '^\d\+')
    if !empty(l:lead) && str2nr(l:lead) == a:num
      return ['file', l:f]
    endif
  endfor
  " 2. index (mo は 0000-index.md、/adr skill 規約は index.md。両対応)
  for l:idx in ['0000-index.md', 'index.md']
    let l:p = l:adr_dir . '/' . l:idx
    if filereadable(l:p)
      return ['file', l:p]
    endif
  endfor
  " 3. docs/adr ディレクトリ
  return ['dir', l:adr_dir]
endfunction

function! OpenUrlOrFilePathOnCursor() range abort
  " HTML は行内の URL/パスではなくファイル自体をブラウザで開く
  if &filetype ==# 'html'
    call system('open ' . shellescape(expand('%:p')))
    return
  endif
  " tabedit でカレントバッファが変わるので、対象行と探索ベースは先に集める
  let s:ambiguous_paths = []
  let l:bases = s:search_bases()
  let l:lines = getline(a:firstline, a:lastline)
  let l:urls = []
  let l:paths = []
  let l:wikilinks = []
  let l:adrs = []
  let l:tasks_ids = []
  for l:line in l:lines
    " URL を優先。行内に複数あっても全 URL を拾う
    " (Markdownリンクの url も同パターンで `)` 手前まで拾える)
    let l:line_urls = s:collect_urls(l:line)
    if !empty(l:line_urls)
      call extend(l:urls, l:line_urls)
      continue
    endif
    " URL が無い行だけ token を走査してファイルパス / ADR 参照判定
    call extend(l:wikilinks, s:collect_wikilinks(l:line))
    let l:line = substitute(l:line, s:wikilink_pat, ' ', 'g')
    call extend(l:paths, s:collect_paths(l:line, l:bases))
    call extend(l:adrs, s:collect_adrs(l:line))
    call extend(l:tasks_ids, s:collect_tasks_ids(l:line))
  endfor
  if empty(l:urls) && empty(l:paths) && empty(l:wikilinks) && empty(l:adrs) && empty(l:tasks_ids)
    if !empty(s:ambiguous_paths)
      call s:report_ambiguous_paths()
      return
    endif
    echo "No URL, file path, wikilink, ADR or tasks ID found."
    return
  endif
  " URL はブラウザで全部開く
  for l:url in l:urls
    " call openbrowser#open(l:url)
    call system('open ' . shellescape(l:url))
  endfor
  let l:wiki_bases = empty(l:wikilinks) ? [] : s:wikilink_bases(l:bases)
  for l:inner in l:wikilinks
    let l:resolved = s:resolve_wikilink(l:inner, l:wiki_bases)
    if empty(l:resolved[0])
      echohl ErrorMsg
      echomsg printf('[[%s]]: note not found.', l:inner)
      echohl None
      continue
    endif
    call add(l:paths, l:resolved)
  endfor
  " ファイルパスは全部タブで開く
  for [l:path, l:lnum] in l:paths
    execute 'tabedit ' . fnameescape(l:path)
    if l:lnum > 0
      execute l:lnum
    endif
  endfor
  " ADR 参照は {repo_root}/docs/adr 配下へ解決してタブで開く (同一番号は 1 回)
  if !empty(l:adrs)
    let l:seen = []
    for l:num in l:adrs
      if index(l:seen, l:num) >= 0
        continue
      endif
      call add(l:seen, l:num)
      let [l:kind, l:target] = s:resolve_adr(l:num, l:bases)
      if l:kind ==# 'error'
        echohl ErrorMsg
        echomsg printf('ADR-%d: docs/adr directory not found.', l:num)
        echohl None
        continue
      endif
      execute 'tabedit ' . fnameescape(l:target)
    endfor
  endif
  call s:open_tasks_ids(l:tasks_ids)
  call s:report_ambiguous_paths()
endfunction
nnoremap <silent> <Leader>j :call OpenUrlOrFilePathOnCursor()<CR>
nnoremap <silent> gf :call OpenUrlOrFilePathOnCursor()<CR>
xnoremap <silent> <Leader>j :call OpenUrlOrFilePathOnCursor()<CR>
xnoremap <silent> gf :call OpenUrlOrFilePathOnCursor()<CR>

function! LspInfo() abort
  checkhealth vim.lsp
endfunction
command! LspInfo call LspInfo()
