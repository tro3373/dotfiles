-- LSP 設定本体 (settings のみ定義。enable は mason-lspconfig 任せ)
return {
  "neovim/nvim-lspconfig",
  event = { "BufReadPre", "BufNewFile" },
  dependencies = {
    "hrsh7th/cmp-nvim-lsp",
    "williamboman/mason.nvim",
    "mason-org/mason-lspconfig.nvim",
  },
  config = function()
    -- 診断表示 (vim-lsp 設定踏襲: virtual_text 無効 / sign 有効 / cursor float)
    vim.diagnostic.config({
      virtual_text = false,
      signs = true,
      underline = true,
      update_in_insert = false,
      severity_sort = true,
    })

    local capabilities = require("cmp_nvim_lsp").default_capabilities()

    -- LspAttach 時のバッファローカルキーマップ (250_vim-lsp.vim 踏襲)
    vim.api.nvim_create_autocmd("LspAttach", {
      group = vim.api.nvim_create_augroup("my-lsp-attach", {}),
      callback = function(ev)
        local opts = { buffer = ev.buf, silent = true }
        vim.keymap.set("n", "gd", vim.lsp.buf.definition, opts)
        -- <C-]> は定義を新規タブで開く (vim版 `:tab LspDefinition` 踏襲)。
        -- on_list は定義が見つかった時のみ呼ばれるので、空振り時はタブを作らない。
        vim.keymap.set("n", "<C-]>", function()
          vim.lsp.buf.definition({
            on_list = function(result)
              vim.cmd.tabnew()
              vim.fn.setqflist({}, " ", result)
              vim.cmd.cfirst()
            end,
          })
        end, opts)
        vim.keymap.set("n", "gr", vim.lsp.buf.references, opts)
        vim.keymap.set("n", "gi", vim.lsp.buf.implementation, opts)
        vim.keymap.set("n", "gt", vim.lsp.buf.type_definition, opts)
        vim.keymap.set("n", "K", vim.lsp.buf.hover, opts)
        vim.keymap.set("n", "<F2>", vim.lsp.buf.rename, opts)
        vim.keymap.set("n", "<F1>", vim.lsp.buf.code_action, opts)
        -- <C-n>/<C-p> (診断ジャンプ / quickfix 移動の振り分け) は base.lua に集約。
        -- 診断を一覧表示。<leader>dl はカレントバッファを location list、
        -- <leader>dq は全バッファを quickfix に集約する。
        vim.keymap.set("n", "<leader>dl", vim.diagnostic.setloclist, opts)
        vim.keymap.set("n", "<leader>dq", vim.diagnostic.setqflist, opts)
      end,
    })

    -- nvim 0.11+ ネイティブ API。nvim-lspconfig の lsp/<name>.lua
    -- (cmd/filetypes/root_markers) に下記設定をマージする。
    vim.lsp.config("*", { capabilities = capabilities })

    -- サーバ固有 settings のみ定義 (g:lsp_settings 相当)。
    -- cmd/filetypes は lspconfig プリセット、enable は mason-lspconfig が担当。
    vim.lsp.config("lua_ls", {
      settings = { Lua = { diagnostics = { globals = { "vim" } } } },
    })
    -- shellcheck は ALE が回す。bashls は shellcheck を nvim の cwd で起動するので、
    -- スクリプトのディレクトリ基準の source 先 (SCRIPTDIR) を開けない。
    vim.lsp.config("bashls", {
      settings = { bashIde = { shellcheckPath = "" } },
    })
    vim.lsp.config("pylsp", {
      settings = {
        pylsp = {
          configurationSources = { "flake8" },
          plugins = {
            flake8 = { enabled = true, ignore = { "W503", "E501", "E203" } },
            pycodestyle = { ignore = { "W503", "E501", "E203" } },
            jedi_definition = { follow_imports = true, follow_builtin_imports = true },
            pylsp_mypy = { enabled = true, strict = true },
          },
        },
      },
    })
    vim.lsp.config("yamlls", {
      settings = {
        yaml = {
          schemaStore = { enable = true },
          schemas = {
            ["https://json.schemastore.org/github-workflow.json"] = ".github/workflows/*.{yml,yaml}",
            ["file://" .. vim.fn.expand("~/.config/yaml-schema-disable.json")] = {
              "**/tasks/*.yml",
              "**/tasks/*.yaml",
              "**/handlers/*.yml",
              "**/handlers/*.yaml",
            },
          },
          customTags = {
            "!Ref",
            "!Sub",
            "!GetAtt",
            "!GetAZs",
            "!ImportValue",
            "!Select",
            "!Split",
            "!Join sequence",
            "!And",
            "!If",
            "!Not",
            "!Equals",
            "!Or",
            "!FindInMap sequence",
            "!Base64",
            "!Cidr",
          },
        },
      },
    })

    -- Copilot LSP (sidekick.nvim の NES 用)。copilot.vim 同梱 language-server を
    -- node 起動し cmd 上書き / 認証は ~/.config/github-copilot 共有。
    local copilot_ls = vim.fn.stdpath("data") .. "/lazy/copilot.vim/copilot-language-server/dist/language-server.js"
    if (vim.uv or vim.loop).fs_stat(copilot_ls) then
      vim.lsp.config("copilot", { cmd = { "node", copilot_ls, "--stdio" } })
      vim.lsp.enable("copilot")
    end

    -- lspconfig の定義は、repo に設定ファイルか package.json の依存を見つけたときだけ root を返し、
    -- node_modules/.bin を優先する。oxlint と oxfmt は workspace_required を持たず、
    -- root が無くても PATH の実行ファイルで起動するので足す。
    vim.lsp.config("oxlint", { workspace_required = true })
    vim.lsp.config("oxfmt", { workspace_required = true })
    vim.lsp.enable({ "oxlint", "oxfmt", "biome" })

    -- mason 導入済みサーバを自動 enable (settings 登録後に実行する)
    require("mason-lspconfig").setup({ automatic_enable = true })

    -- 保存時フォーマット (rs/go/yml: organizeImports + format)
    vim.api.nvim_create_autocmd("BufWritePre", {
      group = vim.api.nvim_create_augroup("my-lsp-format", {}),
      pattern = { "*.rs", "*.go", "*.yml" },
      callback = function()
        vim.lsp.buf.code_action({
          context = { only = { "source.organizeImports" }, diagnostics = {} },
          apply = true,
        })
        -- oxfmt も yaml を整形するが、yml は変更前と同じく yamlls だけに任せる
        vim.lsp.buf.format({
          async = false,
          filter = function(client)
            return client.name ~= "oxfmt"
          end,
        })
      end,
    })

    vim.api.nvim_create_autocmd("BufWritePre", {
      group = vim.api.nvim_create_augroup("my-lsp-format-oxfmt", {}),
      pattern = { "*.ts", "*.tsx", "*.mts", "*.cts", "*.js", "*.jsx", "*.mjs", "*.cjs" },
      callback = function(ev)
        if #vim.lsp.get_clients({ bufnr = ev.buf, name = "oxfmt" }) == 0 then
          return
        end
        vim.lsp.buf.format({ bufnr = ev.buf, name = "oxfmt", async = false })
      end,
    })
  end,
}
