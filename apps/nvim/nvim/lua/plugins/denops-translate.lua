-- denops + 翻訳 (deno 必須)
return {
  {
    "skanehira/denops-translate.vim",
    cond = vim.fn.executable("deno") == 1,
    dependencies = { "vim-denops/denops.vim" },
    -- gtr の既定 client=gtx は全ユーザ共有の枠で、Google が 429 と HTML の
    -- "Sorry..." ページを返す。gtr は status を見ずに JSON.parse するため
    -- SyntaxError: Unexpected token '<' になる。client を変えれば同じ
    -- エンドポイントが 200 を返すので、gtr が送る Android アプリ UA と
    -- 整合する at に差し替える。
    -- main.ts を書き換えると lazy の update が local changes で止まるため、
    -- git 管理外の import map で ./deps.ts を GTR だけ差し替えた shim に向ける。
    -- denops は main.ts と同じディレクトリの import_map.json を読み、
    -- lazy の変更検知 (git ls-files -d -m) は未追跡ファイルを見ない。
    build = function(plugin)
      local dir = plugin.dir .. "/denops/translate/"
      local files = {
        ["deps_at.ts"] = [[
import { GTR as Base } from "translate-orig/deps.ts";
import type { TranslateOptions, TranslateResult } from "translate-orig/deps.ts";
export * from "translate-orig/deps.ts";

export class GTR extends Base {
  translate(text: string, opts?: TranslateOptions): Promise<TranslateResult> {
    return super.translate(text, { client: "at", ...opts });
  }
}
]],
        -- denops の import map は specifier を文字列のまま照合するので、
        -- shim から本物の deps.ts を引く別名を置いて ./deps.ts の置換を避ける。
        ["import_map.json"] = vim.json.encode({
          imports = { ["./deps.ts"] = "./deps_at.ts", ["translate-orig"] = "." },
        }),
      }
      for name, content in pairs(files) do
        local fd = assert(io.open(dir .. name, "w"))
        fd:write(content)
        fd:close()
      end
    end,
    -- 初回 <Leader>tr を速くするため keys ではなく VeryLazy で起動時にロードし、
    -- アイドル時に translate プラグインを登録しておく(キー押下時はネットワークのみ)。
    -- denops サーバは元々 VeryLazy で毎セッション起動するため追加コストは登録分のみ。
    event = "VeryLazy",
    config = function()
      _G.src("310_denops-translate.vim")
      -- denops 本体が先に起動し plugin discovery を終えていると、後からロードされる
      -- 本プラグインは discovery 対象外で登録されず :Translate(denops#request) が
      -- 永久に待つ。server 稼働中なら rtp を再 discover して translate を登録する。
      if vim.fn.exists("*denops#server#status") == 1 and vim.fn["denops#server#status"]() == "running" then
        vim.fn["denops#plugin#discover"]()
      end
    end,
  },
  {
    "vim-denops/denops.vim",
    cond = vim.fn.executable("deno") == 1,
    event = "VeryLazy",
    config = function()
      _G.src("224_denops.vim")
    end,
  },
}
