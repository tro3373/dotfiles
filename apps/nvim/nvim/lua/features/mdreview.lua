-- 編集中の文書を LLM にレビューさせ、指摘を diagnostic と右 pane に出す。
-- :MdReviewToggle (<leader>ar) で buffer ごとに on/off する。on の間は buffer の全文を M.config.url へ送る。
local M = {}
local api = vim.api

M.config = {
  url = "https://api.groq.com/openai/v1/chat/completions",
  key_env = "GROQ_API_KEY",
  model = "openai/gpt-oss-20b",
  -- model 固有の request パラメータ。model を変えるときは、その model が受け付ける物に直す
  extra = { reasoning_effort = "low" },
  debounce_ms = 1000,
  max_items = 8,
  max_bytes = 60000,
  timeout_sec = 30,
  pane_width = 60,
}

local SEVERITY = {
  error = vim.diagnostic.severity.WARN,
  suggest = vim.diagnostic.severity.HINT,
  question = vim.diagnostic.severity.INFO,
}

local SCHEMA = {
  type = "json_schema",
  json_schema = {
    name = "review",
    strict = true,
    schema = {
      type = "object",
      additionalProperties = false,
      required = { "items" },
      properties = {
        items = {
          type = "array",
          items = {
            type = "object",
            additionalProperties = false,
            required = { "line", "kind", "msg" },
            properties = {
              line = { type = "integer" },
              kind = { type = "string", enum = { "error", "suggest", "question" } },
              msg = { type = "string" },
            },
          },
        },
      },
    },
  },
}

local PROMPT =
  [[あなたは文書のレビュワー。各行の先頭の「N: 」は行番号で、本文ではない。
この文書だけを根拠に、著者が直すべき点を最大 %d 件、重要な順に返す。
- error: 文書内の矛盾、明らかな事実誤り、誤字、壊れた記法
- suggest: 伝わらない文、抜けている前提や手順への具体的な直し方
- question: 読んで分からず、著者に聞かないと決まらない点
一般論、好みの言い換え、文書に書いていない実装への憶測は返さない。指摘が無ければ items を空にする。
line は該当する行番号。msg は日本語で 1 文、該当箇所の語を引用して具体的に書く。]]

local ns = api.nvim_create_namespace("mdreview")
local aug = api.nvim_create_augroup("mdreview", { clear = true })
vim.diagnostic.config({ virtual_text = true }, ns)

local state = {} -- bufnr => { timer, job, seq, tick, items, status }
local pane = {} -- { buf, win, src }

function M.build_body(lines)
  local numbered = {}
  for i, line in ipairs(lines) do
    numbered[i] = i .. ": " .. line
  end
  return vim.tbl_extend("force", {
    model = M.config.model,
    temperature = 0.2,
    max_completion_tokens = 1500,
    response_format = SCHEMA,
    messages = {
      { role = "system", content = PROMPT:format(M.config.max_items) },
      { role = "user", content = table.concat(numbered, "\n") },
    },
  }, M.config.extra)
end

-- API の応答本文を { line, kind, msg } の配列にする。読めなければ nil とエラー文を返す
function M.parse(text, line_count)
  local ok, res = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  if not ok or type(res) ~= "table" then
    return nil, "invalid response"
  end
  if res.error then
    return nil, tostring(type(res.error) == "table" and res.error.message or res.error)
  end
  local content = vim.tbl_get(res, "choices", 1, "message", "content")
  local ok2, body = pcall(vim.json.decode, content or "", { luanil = { object = true, array = true } })
  if not ok2 or type(body) ~= "table" or type(body.items) ~= "table" then
    return nil, "invalid review JSON"
  end
  local items = {}
  for _, it in ipairs(body.items) do
    if type(it) == "table" and SEVERITY[it.kind] and type(it.line) == "number" and type(it.msg) == "string" then
      local line = math.min(math.max(math.floor(it.line), 1), line_count)
      items[#items + 1] = { line = line, kind = it.kind, msg = (it.msg:gsub("%s+", " ")) }
    end
  end
  return items
end

-- body (JSON 文字列) を送り、cb(err, 応答本文) を呼ぶ。中断用の job を返す。
-- API key を argv (ps で見える) に載せないよう、curl の設定を stdin で渡す
function M.transport(body, cb)
  local key = os.getenv(M.config.key_env)
  if not key or key == "" then
    cb(M.config.key_env .. " is not set")
    return nil
  end
  local function q(s)
    return '"' .. (s:gsub('[\\"]', "\\%0")) .. '"'
  end
  local conf = table.concat({
    "url = " .. q(M.config.url),
    "header = " .. q("Authorization: Bearer " .. key),
    "header = " .. q("Content-Type: application/json"),
    "data = " .. q(body),
  }, "\n")
  local cmd = { "curl", "-sS", "-m", tostring(M.config.timeout_sec), "-K", "-" }
  return vim.system(cmd, { stdin = conf, text = true }, function(res)
    if res.code ~= 0 then
      cb(vim.trim(res.stderr or "") ~= "" and vim.trim(res.stderr) or ("curl exit " .. res.code))
      return
    end
    cb(nil, res.stdout)
  end)
end

local function render(buf)
  local st = state[buf]
  if not st or pane.src ~= buf or not (pane.buf and api.nvim_buf_is_valid(pane.buf)) then
    return
  end
  local name = vim.fn.fnamemodify(api.nvim_buf_get_name(buf), ":t")
  local lines = { ("%s [%s] %s"):format(name, M.config.model, st.status), "" }
  for _, it in ipairs(st.items) do
    lines[#lines + 1] = ("L%d [%s] %s"):format(it.line, it.kind, it.msg)
  end
  vim.bo[pane.buf].modifiable = true
  api.nvim_buf_set_lines(pane.buf, 0, -1, false, lines)
  vim.bo[pane.buf].modifiable = false
end

local function jump()
  local line = tonumber(api.nvim_get_current_line():match("^L(%d+) "))
  local win = pane.src and vim.fn.bufwinid(pane.src) or -1
  if not line or win == -1 then
    return
  end
  api.nvim_set_current_win(win)
  api.nvim_win_set_cursor(win, { math.min(line, api.nvim_buf_line_count(pane.src)), 0 })
end

local function open_pane(buf)
  pane.src = buf
  if pane.win and api.nvim_win_is_valid(pane.win) then
    return
  end
  pane.buf = api.nvim_create_buf(false, true)
  vim.bo[pane.buf].bufhidden = "wipe"
  vim.bo[pane.buf].modifiable = false
  vim.keymap.set("n", "<CR>", jump, { buffer = pane.buf, desc = "mdreview: 指摘の行へ移る" })
  pane.win = api.nvim_open_win(pane.buf, false, { split = "right", win = 0, width = M.config.pane_width })
  vim.wo[pane.win].wrap = true
  vim.wo[pane.win].linebreak = true
  vim.wo[pane.win].number = false
  vim.wo[pane.win].winfixwidth = true
end

local function close_pane()
  if pane.win and api.nvim_win_is_valid(pane.win) then
    pcall(api.nvim_win_close, pane.win, true)
  end
  pane = {}
end

local function review(buf)
  local st = state[buf]
  if not st or not api.nvim_buf_is_valid(buf) then
    return
  end
  local tick = api.nvim_buf_get_changedtick(buf)
  if tick == st.tick then
    return
  end
  if st.job then
    st.job:kill("sigterm")
    st.job = nil
  end
  st.seq = st.seq + 1
  local seq = st.seq
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local text = table.concat(lines, "\n")
  if not text:find("%S") or #text > M.config.max_bytes then
    st.tick = tick
    st.items = {}
    st.status = text:find("%S") and ("skipped: over %d bytes"):format(M.config.max_bytes) or "empty"
    vim.diagnostic.reset(ns, buf)
    render(buf)
    return
  end
  st.status = "reviewing..."
  render(buf)
  local started = vim.uv.hrtime()
  st.job = M.transport(vim.json.encode(M.build_body(lines)), function(err, body)
    vim.schedule(function()
      -- 後から出した request がある、または off にされた応答は捨てる
      if state[buf] ~= st or st.seq ~= seq or not api.nvim_buf_is_valid(buf) then
        return
      end
      st.job = nil
      local items
      if not err then
        items, err = M.parse(body, api.nvim_buf_line_count(buf))
      end
      if not items then
        st.status = "error: " .. err
        render(buf)
        return
      end
      st.tick = tick
      st.items = items
      st.status = ("%d items, %.1fs"):format(#items, (vim.uv.hrtime() - started) / 1e9)
      local diags = {}
      for i, it in ipairs(items) do
        diags[i] = { lnum = it.line - 1, col = 0, message = it.msg, severity = SEVERITY[it.kind], source = "mdreview" }
      end
      vim.diagnostic.set(ns, buf, diags)
      render(buf)
    end)
  end)
end

local function detach(buf)
  local st = state[buf]
  if not st then
    return
  end
  st.timer:stop()
  st.timer:close()
  if st.job then
    st.job:kill("sigterm")
  end
  state[buf] = nil
  api.nvim_clear_autocmds({ group = aug, buffer = buf })
  if api.nvim_buf_is_valid(buf) then
    vim.diagnostic.reset(ns, buf)
  end
  if pane.src ~= buf then
    return
  end
  pane.src = next(state)
  if not pane.src then
    close_pane()
    return
  end
  render(pane.src)
end

local function attach(buf)
  local st = { timer = vim.uv.new_timer(), seq = 0, items = {}, status = "" }
  state[buf] = st
  api.nvim_create_autocmd({ "TextChanged", "InsertLeave" }, {
    group = aug,
    buffer = buf,
    callback = function()
      st.timer:stop()
      st.timer:start(
        M.config.debounce_ms,
        0,
        vim.schedule_wrap(function()
          review(buf)
        end)
      )
    end,
  })
  api.nvim_create_autocmd("BufEnter", {
    group = aug,
    buffer = buf,
    callback = function()
      pane.src = buf
      render(buf)
    end,
  })
  api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = aug,
    buffer = buf,
    callback = function()
      detach(buf)
    end,
  })
  open_pane(buf)
  review(buf)
end

function M.toggle()
  local buf = api.nvim_get_current_buf()
  if buf == pane.buf then
    buf = pane.src
  end
  if state[buf] then
    detach(buf)
    vim.notify("MdReview: off")
    return
  end
  if vim.bo[buf].buftype ~= "" then
    vim.notify("MdReview: not a file buffer", vim.log.levels.WARN)
    return
  end
  attach(buf)
  vim.notify("MdReview: on")
end

api.nvim_create_user_command(
  "MdReviewToggle",
  M.toggle,
  { desc = "今の buffer の LLM レビュー (diagnostic と右 pane) を on/off" }
)
vim.keymap.set("n", "<leader>ar", M.toggle, { desc = "MdReview: toggle" })

return M
