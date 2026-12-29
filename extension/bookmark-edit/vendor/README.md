# vendor

npm の配布物の写し。拡張は外の script を読み込めないので、repo に置く。

| ファイル | package |
| --- | --- |
| `xterm.mjs` `xterm.css` `LICENSE` | `@xterm/xterm` 6.0.0 |
| `addon-fit.mjs` | `@xterm/addon-fit` 0.11.0 |
| `addon-unicode11.mjs` | `@xterm/addon-unicode11` 0.9.0 |

- 写した後の変更は、末尾の `sourceMappingURL` の行の削除だけ
- 更新: `npm pack <package>` で取り、`lib/` と `css/` の同名のファイルで上書き
