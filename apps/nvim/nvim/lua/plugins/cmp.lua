-- 補完エンジン
return {
  "hrsh7th/nvim-cmp",
  event = { "InsertEnter", "CmdlineEnter" },
  dependencies = {
    "hrsh7th/cmp-nvim-lsp",
    "hrsh7th/cmp-buffer",
    "hrsh7th/cmp-path",
    "saadparwaiz1/cmp_luasnip",
    {
      "L3MON4D3/LuaSnip",
      dependencies = { "rafamadriz/friendly-snippets" },
      build = "make install_jsregexp",
      config = function()
        require("luasnip.loaders.from_vscode").lazy_load()
      end,
    },
    -- neosnippet: vim 時代の ~/.vim/snippets/*.snip (neosnippet 形式) を nvim でも使う。
    -- 設定 (snippets_directory / snipmate 互換 / <C-k> 展開) は 252_neosnippet.vim を SSoT で source。
    -- name="neosnippet" は 252 の gate g:plug.is_installed("neosnippet") に合わせる。
    {
      "Shougo/neosnippet.vim",
      name = "neosnippet",
      dependencies = { "Shougo/neosnippet-snippets" },
      init = function()
        _G.src("252_neosnippet.vim")
      end,
    },
    -- 補完メニューに .snip トリガーを出すだけのソース。展開は neosnippet 本体 (<C-k>) が担う。
    "notomo/cmp-neosnippet",
    -- 補完候補に kind アイコンを付与 (Nerd Font 前提。devicons と同じ字形環境)。
    "onsails/lspkind.nvim",
  },
  config = function()
    local cmp = require("cmp")
    local luasnip = require("luasnip")
    local lspkind = require("lspkind")
    local function accept_copilot()
      local ok, suggestion = pcall(vim.fn["copilot#GetDisplayedSuggestion"])
      if not ok or type(suggestion) ~= "table" or suggestion.text == "" then
        return false
      end

      local keys
      ok, keys = pcall(vim.fn["copilot#Accept"], "")
      if not ok or keys == "" then
        return false
      end
      vim.api.nvim_feedkeys(keys, "n", true)
      return true
    end

    cmp.setup({
      snippet = {
        expand = function(args)
          luasnip.lsp_expand(args.body)
        end,
      },
      completion = { completeopt = "menu,menuone,noinsert,noselect" },
      -- 補完メニュー窓とドキュメント(プレビュー)窓の両方に rounded 枠を付けて視認性を上げる。
      -- scrollbar=false 必須: bordered() は scrollbar 既定 true で、cmp が sbar/thumb を別
      -- フローティング窓として開く。特に docs 窓 (既定はスクロールバー無し) で残留窓の原因になる。
      window = {
        completion = cmp.config.window.bordered({ border = "rounded", scrollbar = false }),
        documentation = cmp.config.window.bordered({ border = "rounded", scrollbar = false }),
      },
      -- 候補行の見た目: [kind アイコン] [候補名] [ソース名ラベル] の順で表示
      formatting = {
        fields = { "kind", "abbr", "menu" },
        format = lspkind.cmp_format({
          -- source 由来のラベルを menu 列に出す ([LSP] 等)
          menu = {
            nvim_lsp = "[LSP]",
            luasnip = "[Snippet]",
            neosnippet = "[Snippet]",
            buffer = "[Buffer]",
            path = "[Path]",
          },
          -- cmp_format 自体は kind をアイコン化しないため、before で kind 名 -> アイコンに置換する
          before = function(_, item)
            local sym = lspkind.symbolic(item.kind)
            if sym ~= "" then
              item.kind = sym
            end
            return item
          end,
        }),
      },
      mapping = cmp.mapping.preset.insert({
        ["<Tab>"] = cmp.mapping(function(fallback)
          if accept_copilot() then
            return
          end
          if cmp.visible() then
            cmp.select_next_item()
            return
          end
          if luasnip.expand_or_jumpable() then
            luasnip.expand_or_jump()
            return
          end
          fallback()
        end, { "i", "s" }),
        ["<S-Tab>"] = cmp.mapping(function(fallback)
          if cmp.visible() then
            cmp.select_prev_item()
            return
          end
          if luasnip.jumpable(-1) then
            luasnip.jump(-1)
            return
          end
          fallback()
        end, { "i", "s" }),
        ["<C-Space>"] = cmp.mapping.complete(),
        -- 改行は補完確定せず素直に改行 (asyncomplete の挙動踏襲)
        ["<CR>"] = cmp.mapping.confirm({ select = false }),
      }),
      sources = cmp.config.sources({
        { name = "nvim_lsp" },
        { name = "luasnip" },
        { name = "neosnippet" },
      }, {
        { name = "buffer" },
        { name = "path" },
      }),
    })
  end,
}
