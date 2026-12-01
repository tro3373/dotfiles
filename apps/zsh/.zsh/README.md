Z shell Configurations
===

## Startup Files

There are five startup files that zsh will read commands from:

```
$ZDOTDIR/.zshenv
$ZDOTDIR/.zprofile
$ZDOTDIR/.zshrc
$ZDOTDIR/.zlogin
$ZDOTDIR/.zlogout
```

If `ZDOTDIR` is not set, then the value of `HOME` is used; this is the usual case.

`.zshenv` is sourced on all invocations of the shell, unless the `-f` option is set.
It should contain commands to set the command search path, plus other important environment variables.
`.zshenv` should not contain commands that produce output or assume the shell is attached to a tty.

`.zshrc` is sourced in interactive shells. It should contain commands to set up aliases, functions, options, key bindings, etc.

`.zlogin` is sourced in login shells. It should contain commands that should be executed only in login shells.
`.zlogout` is sourced when login shells exit.
`.zprofile` is similar to `.zlogin`, except that it is sourced before `.zshrc`.
`.zprofile` is meant as an alternative to `.zlogin` for ksh fans;
the two are not intended to be used together, although this could certainly be done if desired.
`.zlogin` is not the place for alias definitions, options, environment variable settings, etc.;
as a general rule, it should not change the shell environment at all.
Rather, it should be used to set the terminal type and run a series of external commands (`fortune`, `msgs`, etc).

## Completion

新しい tool の補完は、tool が持つ方式で置き場を決める。
次の順に当てはめ、最初に当たった方式を使う。file はこの README と同じ directory にある。

- 補完関数の file `_<tool>` が `fpath` の directory に既にある: 何もしない
  - 確かめ方: 新しい shell で `echo $_comps[<tool>]` が空でない
  - nix (home-manager) で入れた tool は `~/.nix-profile/share/zsh/site-functions/_<tool>` に置かれ、ここは `fpath` に入っている
- `<tool> completion zsh` のように、補完 script を標準出力に出す subcommand がある: `20.dynamic.zsh` に書く
  - その subcommand を呼ぶだけの関数を `_cat_<tool>` の名前で足す。この名前で呼ばれる
  - 同じ file の `_cache_loads sheldon ...` の行の引数に、tool 名を足す
  - 出力は初回だけ `$CACHE_D/<tool>` に保存され、以後の起動はそれを source する
  - tool を更新して補完が古くなったら、`rm_cache` で保存した file を消す。次の起動で作り直す
- binary が環境変数 `COMP_LINE` (入力中の行) を読み、候補を標準出力に返す: `30.alias.zsh` に書く
  - 確かめ方: `COMP_LINE="<tool> " <tool>` を実行して、候補が出るか
  - 書く行: `autoload -U +X bashcompinit && bashcompinit` と `complete -C <tool> <tool>`
- どれにも当たらない: 補完関数の file `_<tool>` を `Completion/` に置く

## 

See also [An Introduction to the Z Shell](http://zsh.sourceforge.net/Intro/intro_toc.html).