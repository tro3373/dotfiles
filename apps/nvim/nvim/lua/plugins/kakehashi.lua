-- kakehashi: Tree-sitter ベースの汎用 LS。markdown のコードブロック内を
-- 既存 LSP へブリッジする (md内 Lua/Python 等で definition/hover/補完)。
-- attach は filetypes=markdown に限定 (host ハイライトは nvim-treesitter 任せ)。
-- VeryLazy で起動直後に一度だけロードし vim.lsp.enable する (ft/event の遅延
-- ロードは `nvim file.md` 起動引数だと発火しないため)。enable 済みサーバが
-- 揃った後に config が走るので bridge も正しく生成。バイナリ未導入なら no-op。
return {
  "atusy/kakehashi.nvim",
  event = "VeryLazy",
  config = function()
    if vim.fn.executable("kakehashi") ~= 1 then
      return
    end
    -- バンドルされた commentstring/endwise クエリ用にプラグイン dir を searchPaths へ
    local src = vim.api.nvim_get_runtime_file("lua/kakehashi.lua", false)[1]
    local plugin_dir = src and vim.fn.fnamemodify(src, ":h:h") or nil

    -- md コードブロックのブリッジ対象 (言語名)。サーバが無い言語を有効化しても
    -- 無害なため、よく使う言語を静的に列挙する。実際の転送先 LS は LspAttach の
    -- inherit_nvim_lsp_config が enable 済みサーバから動的に解決する。
    local bridge = {}
    local langs = "go lua python yaml json typescript javascript rust bash c cpp html css sql"
    for _, lang in ipairs(vim.split(langs, " ")) do
      bridge[lang] = { enabled = true }
    end

    vim.lsp.config("kakehashi", {
      cmd = { "kakehashi" },
      filetypes = { "markdown" },
      init_options = {
        searchPaths = plugin_dir and { plugin_dir } or nil,
        languages = { markdown = { bridge = bridge } },
      },
      on_init = function(client)
        -- semanticTokens/full/delta を使う (range 要求は無効化)
        local stp = client.server_capabilities.semanticTokensProvider
        if stp then
          stp.range = false
        end
      end,
    })
    vim.lsp.enable("kakehashi")

    -- kakehashi.nvim の inherit_nvim_lsp_config は effectiveConfiguration 応答の
    -- languageServers が JSON null (vim.NIL) で返ると configured_servers を index して
    -- 落ちる (kakehashi.lua:37 attempt to index 'configured_servers')。複数 md を
    -- 同時に開くと発火しやすい。プラグイン本体は lazy 管理で編集が上書きされるため、
    -- nil/vim.NIL を握る安全版へ差し替える (上流修正されたら撤去可)。
    local function denil(v)
      if v == nil or v == vim.NIL then
        return nil
      end
      return v
    end
    local kh = require("kakehashi")
    kh.inherit_nvim_lsp_config = function(client, servers, behavior)
      behavior = behavior or "keep"
      client:request("kakehashi/internal/effectiveConfiguration", vim.empty_dict(), function(err, result)
        if err then
          return
        end
        result = denil(result) or {}
        local settings = denil(result.settings) or {}
        local configured_servers = denil(settings.languageServers) or {}
        local ignored_servers = { copilot = true, kakehashi = true, denols = true }
        for _, name in pairs(servers) do
          local ok, config = pcall(function()
            return vim.lsp._enabled_configs[name].resolved_config
          end)
          if not ok then
            config = (vim.lsp.config and vim.lsp.config[name]) or (vim.lsp.configs and vim.lsp.configs[name])
          end
          if config and not ignored_servers[name] then
            local new_config = vim.tbl_extend(behavior, configured_servers[name] or {}, {
              cmd = type(config.cmd) == "table" and config.cmd or nil,
              languages = config.filetypes,
            })
            if new_config.cmd then
              configured_servers[name] = new_config
            end
          end
        end
        client:notify("workspace/didChangeConfiguration", {
          settings = { languageServers = configured_servers },
        })
      end)
    end

    -- 既存 vim.lsp.config 定義を継承してブリッジ先 LS に流用 (二重設定回避)。
    -- inherit は client へ didChangeConfiguration を送るだけなので 1 クライアント 1 回で十分。
    local inherited = {}
    vim.api.nvim_create_autocmd("LspAttach", {
      group = vim.api.nvim_create_augroup("my-kakehashi-attach", {}),
      callback = function(ev)
        local client = vim.lsp.get_client_by_id(ev.data.client_id)
        if client and client.name == "kakehashi" and not inherited[client.id] then
          inherited[client.id] = true
          kh.inherit_nvim_lsp_config(client, vim.tbl_keys(vim.lsp._enabled_configs), "keep")
        end
      end,
    })

    -- extra 機能トグル (conceal: backtick 等を隠す / context: sticky header)
    vim.api.nvim_create_user_command("KakehashiConceal", function()
      require("kakehashi.extra.conceal").toggle()
    end, {})
    vim.api.nvim_create_user_command("KakehashiContext", function()
      require("kakehashi.extra.context").toggle()
    end, {})
  end,
}
