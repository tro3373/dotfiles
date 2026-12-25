-- Notion のページを Markdown の buffer で編集し、:w で変えた所だけを書き戻す。
--   :Notion             NOTION_DATABASE_ID の DB のページを fzf で選んで開く (更新の新しい順)
--   :Notion <URL か ID>  そのページを開く
--   :w                  変えた行の範囲を Notion に送る。開いた後に Notion 側で更新されていれば送らない
--   :e                  読み直す
-- token は NOTION_TOKEN から読む。題名と DB の列は書き換えない。
local M = {}
local api = vim.api

M.config = {
  url = "https://api.notion.com/v1",
  version = "2026-12-01",
  timeout_sec = 30,
}

local function notify(msg, level)
  vim.notify("Notion: " .. msg, vim.log.levels[level or "INFO"])
end

-- 応答の table を返す。失敗したら nil とエラー文を返す。
-- token を argv (ps で見える) に載せないよう、curl の設定を stdin で渡す
local function request(method, path, body)
  local token = vim.env.NOTION_TOKEN
  if not token or token == "" then
    return nil, "環境変数 NOTION_TOKEN がありません"
  end
  local function q(s)
    return '"' .. s:gsub('[\\"]', "\\%0") .. '"'
  end
  local conf = {
    "url = " .. q(M.config.url .. path),
    "request = " .. method,
    "header = " .. q("Authorization: Bearer " .. token),
    "header = " .. q("Notion-Version: " .. M.config.version),
  }
  if body then
    vim.list_extend(conf, {
      "header = " .. q("Content-Type: application/json"),
      "data-raw = " .. q(vim.json.encode(body)),
    })
  end
  local cmd = { "curl", "-sS", "-m", tostring(M.config.timeout_sec), "-K", "-" }
  local res = vim.system(cmd, { stdin = table.concat(conf, "\n"), text = true }):wait()
  if res.code ~= 0 then
    return nil, vim.trim(res.stderr)
  end
  local ok, data = pcall(vim.json.decode, res.stdout, { luanil = { object = true, array = true } })
  if not ok or type(data) ~= "table" then
    return nil, "応答を JSON として読めません"
  end
  if data.object == "error" then
    return nil, ("%s (%s)"):format(data.message, data.code)
  end
  return data
end

-- URL か ID の文字列から、32 桁の ID を取り出す。取れなければ nil
local function parse_id(s)
  local peeked = s:match("[?&]p=(%x+)")
  local path = (peeked or s:gsub("[?#].*", "")):gsub("-", "")
  local hex = path:match("%x+$") or ""
  return #hex >= 32 and hex:sub(-32) or nil
end

local function page_title(page)
  for _, prop in pairs(page.properties) do
    if prop.type == "title" then
      local texts = vim.tbl_map(function(t)
        return t.plain_text
      end, prop.title)
      return (table.concat(texts):gsub("[/%c]", " "))
    end
  end
  return ""
end

-- 先頭と末尾の一致する行数を返す
local function common_ends(a, b)
  local max = math.min(#a, #b)
  local head, tail = 0, 0
  while head < max and a[head + 1] == b[head + 1] do
    head = head + 1
  end
  while tail < max - head and a[#a - tail] == b[#b - tail] do
    tail = tail + 1
  end
  return head, tail
end

local function appears_once(text, part)
  local first = text:find(part, 1, true)
  return first ~= nil and text:find(part, first + 1, true) == nil
end

-- 変えた行の範囲だけを書き換える request の本文を作る。
-- API は old_str が 1 箇所だけに当たることを求めるので、当たるまで前後の行を足す
local function build_update(old_text, new_text)
  if not old_text:find("%S") then
    return {
      markdown_version = "v2",
      type = "replace_content",
      replace_content = { new_str = new_text, allow_deleting_content = false },
    }
  end
  local old, new = vim.split(old_text, "\n"), vim.split(new_text, "\n")
  local head, tail = common_ends(old, new)
  local old_str, new_str
  while true do
    old_str = table.concat(old, "\n", head + 1, #old - tail)
    new_str = table.concat(new, "\n", head + 1, #new - tail)
    local has_lines = head + tail < math.min(#old, #new)
    if has_lines and old_str:find("%S") and appears_once(old_text, old_str) then
      break
    end
    if head == 0 and tail == 0 then
      break
    end
    head, tail = math.max(head - 1, 0), math.max(tail - 1, 0)
  end
  return {
    markdown_version = "v2",
    type = "update_content",
    update_content = {
      content_updates = { { old_str = old_str, new_str = new_str } },
      allow_deleting_content = false,
    },
  }
end

local function buf_text(buf)
  return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

-- 書き戻すと中身を失い得るページなら、その理由を返す
local function read_only_reason(doc)
  if doc.truncated then
    return "ページが大きく、全文を取れませんでした"
  end
  if #doc.unknown_block_ids > 0 or doc.markdown:find("<unknown", 1, true) then
    return "Markdown に直せないブロックがあります"
  end
end

-- vim.b.notion は、書き戻してよい buffer だけが持つ
local function show(buf, id, edited, doc)
  vim.bo[buf].modifiable = true
  local old, new = api.nvim_buf_get_lines(buf, 0, -1, false), vim.split(doc.markdown, "\n")
  local head, tail = common_ends(old, new)
  api.nvim_buf_set_lines(buf, head, #old - tail, false, vim.list_slice(new, head + 1, #new - tail))
  vim.bo[buf].modified = false
  local reason = read_only_reason(doc)
  if reason then
    vim.b[buf].notion = nil
    vim.bo[buf].modifiable = false
    notify(reason .. "。読み取り専用で開きます", "WARN")
    return
  end
  vim.b[buf].notion = { id = id, edited = edited, text = doc.markdown }
end

local function fetch(id)
  local page, page_err = request("GET", "/pages/" .. id)
  if not page then
    return nil, page_err
  end
  local doc, doc_err = request("GET", "/pages/" .. id .. "/markdown")
  if not doc then
    return nil, doc_err
  end
  return { edited = page.last_edited_time, doc = doc }
end

local function read(buf, name)
  vim.b[buf].notion = nil
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].swapfile = false
  local id = parse_id(name:match("^notion://([^/]*)"))
  local got, err
  if id then
    got, err = fetch(id)
  end
  if not got then
    vim.bo[buf].modifiable = false
    notify("ページを開けません: " .. (err or "ID が正しくありません"), "ERROR")
    return
  end
  -- 読み込みを undo できると、空の buffer に戻して :w で全文を消せてしまう
  local undolevels = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1
  show(buf, id, got.edited, got.doc)
  vim.bo[buf].undolevels = undolevels
  vim.bo[buf].filetype = "markdown"
end

local function write(buf)
  local base = vim.b[buf].notion
  if not base then
    notify("このページは書き戻せません。:e! で読み直してください", "ERROR")
    return
  end
  local text = buf_text(buf)
  if text == base.text then
    vim.bo[buf].modified = false
    return
  end
  local page, page_err = request("GET", "/pages/" .. base.id)
  if not page then
    notify("保存できません: " .. page_err, "ERROR")
    return
  end
  if page.last_edited_time ~= base.edited then
    notify(
      "保存しませんでした。開いた後に Notion 側で更新されています。:w <ファイル名> で編集を退避し、:e! で読み直してください",
      "ERROR"
    )
    return
  end
  local doc, err = request("PATCH", "/pages/" .. base.id .. "/markdown", build_update(base.text, text))
  if not doc then
    notify("保存できません: " .. err, "ERROR")
    return
  end
  for _, w in ipairs(doc.warnings or {}) do
    notify(w.message, "WARN")
  end
  local after, after_err = request("GET", "/pages/" .. base.id)
  if not after then
    vim.bo[buf].modified = false
    vim.b[buf].notion = nil
    notify("保存しました。続けて編集する前に :e で読み直してください: " .. after_err, "WARN")
    return
  end
  show(buf, base.id, after.last_edited_time, doc)
  notify("保存しました")
end

local function open(id, title)
  local name = "notion://" .. id
  if title and title ~= "" then
    name = name .. "/" .. title
  end
  vim.cmd.edit({ args = { name }, magic = { file = false, bar = false } })
end

-- DB の全ページを、更新の新しい順に "<題名>\t<ID>" の行で返す
local function list_pages(database_id)
  local db, db_err = request("GET", "/databases/" .. database_id)
  if not db then
    return nil, db_err
  end
  local lines = {}
  for _, source in ipairs(db.data_sources) do
    local cursor
    repeat
      local res, err = request("POST", "/data_sources/" .. source.id .. "/query", {
        sorts = { { timestamp = "last_edited_time", direction = "descending" } },
        page_size = 100,
        start_cursor = cursor,
      })
      if not res then
        return nil, err
      end
      for _, page in ipairs(res.results) do
        lines[#lines + 1] = page_title(page) .. "\t" .. page.id
      end
      cursor = res.has_more and res.next_cursor or nil
    until not cursor
  end
  return lines
end

local function pick()
  local id = parse_id(vim.env.NOTION_DATABASE_ID or "")
  if not id then
    notify("環境変数 NOTION_DATABASE_ID に DB の ID がありません", "ERROR")
    return
  end
  local lines, err = list_pages(id)
  if not lines then
    notify("ページの一覧を取れません: " .. err, "ERROR")
    return
  end
  vim.fn["fzf#run"](vim.fn["fzf#wrap"]({
    source = lines,
    options = { "--delimiter", "\t", "--with-nth", "1", "--no-multi", "--preview", "", "--prompt", "Notion> " },
    sink = function(line)
      local title, page_id = line:match("^(.*)\t(.-)$")
      open(page_id, title)
    end,
  }))
end

api.nvim_create_user_command("Notion", function(args)
  if args.args == "" then
    pick()
    return
  end
  local id = parse_id(args.args)
  if not id then
    notify("ページの URL か ID を渡してください", "ERROR")
    return
  end
  open(id)
end, { nargs = "?", desc = "Notion のページを選ぶか、URL か ID で開く" })

local group = api.nvim_create_augroup("notion", { clear = true })
api.nvim_create_autocmd("BufReadCmd", {
  group = group,
  pattern = "notion://*",
  callback = function(ev)
    read(ev.buf, ev.match)
  end,
})
api.nvim_create_autocmd("BufWriteCmd", {
  group = group,
  pattern = "notion://*",
  callback = function(ev)
    write(ev.buf)
  end,
})

return M
