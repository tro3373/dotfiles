-- Notion のページを Markdown の buffer で編集し、:w で変えた所だけを書き戻す。
--   :Notion             NOTION_DATABASE_ID の DB のページを fzf で選んで開く (更新の新しい順)
--   :Notion <URL か ID>  そのページを開く
--   :w                  変えた行の範囲を Notion に送る。開いた後に Notion 側で更新されていれば送らない
--   :e                  読み直す
-- token は NOTION_TOKEN から読む。題名と DB の列は書き換えない。
local M = {}
local api = vim.api
local curl = require("features.curl")

M.config = {
  url = "https://api.notion.com/v1",
  version = "2026-12-01",
  timeout_sec = 30,
}

local function notify(msg, level)
  vim.notify("Notion: " .. msg, vim.log.levels[level or "INFO"])
end

local function parse_reply(text)
  local ok, data = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  if not ok or type(data) ~= "table" then
    return nil, "応答を JSON として読めません"
  end
  if data.object == "error" then
    return nil, ("%s (%s)"):format(data.message, data.code)
  end
  return data
end

-- cb(data, err) を job の終了時に呼ぶ。送れなければ、その場で cb を呼んで nil を返す
local function send(method, path, body, cb)
  local token = vim.env.NOTION_TOKEN
  if not token or token == "" then
    cb(nil, "環境変数 NOTION_TOKEN がありません")
    return nil
  end
  return curl.request({
    url = M.config.url .. path,
    token = token,
    timeout_sec = M.config.timeout_sec,
    method = method,
    headers = { "Notion-Version: " .. M.config.version },
    body = body and vim.json.encode(body),
  }, function(err, text)
    if err then
      cb(nil, err)
      return
    end
    cb(parse_reply(text))
  end)
end

local function request(method, path, body)
  local data, err
  local job = send(method, path, body, function(d, e)
    data, err = d, e
  end)
  if job then
    job:wait()
  end
  return data, err
end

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
      return (table.concat(texts):gsub("%c", " "))
    end
  end
  return ""
end

local function count_common_ends(a, b)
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

-- file の URL は、取り直すたびに署名の query が変わる
local function without_url_query(text)
  return (text:gsub('(https?://[^%s?()"<>]+)%?[^%s()"<>]*', "%1"))
end

-- 編集していない行を、取り直した本文の行 (新しい署名の URL を持つ) に置き換える
local function refresh_unedited(lines, base_lines, current_lines)
  local current = {}
  for i, line in ipairs(base_lines) do
    current[line] = current_lines[i]
  end
  return vim.tbl_map(function(line)
    return current[line] or line
  end, lines)
end

-- API は old_str が 1 箇所だけに当たることを求めるので、当たるまで前後の行を足す
local function build_update(old, new)
  local old_text = table.concat(old, "\n")
  if not old_text:find("%S") then
    return {
      markdown_version = "v2",
      type = "insert_content",
      insert_content = { content = table.concat(new, "\n"), position = { type = "end" } },
    }
  end
  local head, tail = count_common_ends(old, new)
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

local function read_only_reason(doc)
  if doc.truncated then
    return "ページが大きく、全文を取れませんでした"
  end
  if #doc.unknown_block_ids > 0 or doc.markdown:find("<unknown", 1, true) then
    return "Markdown に直せないブロックがあります"
  end
end

local function show(buf, id, doc)
  vim.bo[buf].modifiable = true
  local old, new = api.nvim_buf_get_lines(buf, 0, -1, false), vim.split(doc.markdown, "\n")
  local head, tail = count_common_ends(old, new)
  api.nvim_buf_set_lines(buf, head, #old - tail, false, vim.list_slice(new, head + 1, #new - tail))
  vim.bo[buf].modified = false
  local reason = read_only_reason(doc)
  if reason then
    vim.b[buf].notion_writable_base = nil
    vim.bo[buf].modifiable = false
    notify(reason .. "。読み取り専用で開きます", "WARN")
    return
  end
  vim.b[buf].notion_writable_base = { id = id, text = doc.markdown }
end

local function read(buf, name)
  vim.b[buf].notion_writable_base = nil
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modeline = false
  vim.bo[buf].modifiable = false
  local id = parse_id(name:match("^notion://([^/]*)"))
  if not id then
    notify("ページを開けません: ID が正しくありません", "ERROR")
    return
  end
  local doc, err = request("GET", "/pages/" .. id .. "/markdown")
  if not doc then
    notify("ページを開けません: " .. err, "ERROR")
    return
  end
  -- 読み込みを undo できると、空の buffer に戻して :w で全文を消せてしまう
  local undolevels = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1
  show(buf, id, doc)
  vim.bo[buf].undolevels = undolevels
  vim.bo[buf].filetype = "markdown"
end

local function write(buf)
  local base = vim.b[buf].notion_writable_base
  if not base then
    notify("このページは書き戻せません。:e! で読み直してください", "ERROR")
    return
  end
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  if table.concat(lines, "\n") == base.text then
    vim.bo[buf].modified = false
    return
  end
  local path = "/pages/" .. base.id .. "/markdown"
  local current, current_err = request("GET", path)
  if not current then
    notify("保存できません: " .. current_err, "ERROR")
    return
  end
  if read_only_reason(current) or without_url_query(current.markdown) ~= without_url_query(base.text) then
    notify(
      "保存しませんでした。Notion 側の内容が、開いたときから変わっています。:w <ファイル名> で編集を退避し、:e! で読み直してください",
      "ERROR"
    )
    return
  end
  local current_lines = vim.split(current.markdown, "\n")
  local new_lines = refresh_unedited(lines, vim.split(base.text, "\n"), current_lines)
  local doc, err = request("PATCH", path, build_update(current_lines, new_lines))
  if not doc then
    notify("保存できません: " .. err, "ERROR")
    return
  end
  if doc.warnings and #doc.warnings > 0 then
    vim.b[buf].notion_writable_base = { id = base.id, text = doc.markdown }
    for _, warning in ipairs(doc.warnings) do
      notify(warning.message, "WARN")
    end
    notify(
      "保存しましたが、反映されなかった行があるかもしれません。編集は buffer に残しています。:e! で Notion の内容を読み直せます",
      "WARN"
    )
    return
  end
  show(buf, base.id, doc)
  notify("保存しました")
end

local function open(id, title)
  local name = "notion://" .. id
  if title and title ~= "" then
    name = name .. "/" .. title:gsub("[^%w\128-\255._-]", "_")
  end
  vim.cmd.edit({ args = { name }, magic = { file = false, bar = false } })
end

-- ページを取れた分から "<題名>\t<ID>" の行で fifo に書く。読む側が閉じたら、続きを取らない
local function stream_pages(sources, fifo)
  vim.uv.fs_open(fifo, "w", tonumber("600", 8), function(open_err, fd)
    vim.uv.fs_unlink(fifo)
    if open_err then
      return
    end
    local function fetch(index, cursor)
      local source = sources[index]
      if not source then
        vim.uv.fs_close(fd)
        return
      end
      local body = {
        sorts = { { timestamp = "last_edited_time", direction = "descending" } },
        page_size = 100,
        start_cursor = cursor,
      }
      send("POST", "/data_sources/" .. source.id .. "/query", body, function(res, err)
        if not res then
          vim.uv.fs_close(fd)
          vim.schedule(function()
            notify("ページの一覧を最後まで取れません: " .. err, "ERROR")
          end)
          return
        end
        local lines = vim.tbl_map(function(page)
          return page_title(page) .. "\t" .. page.id .. "\n"
        end, res.results)
        vim.uv.fs_write(fd, table.concat(lines), nil, function(write_err)
          if write_err then
            vim.uv.fs_close(fd)
            return
          end
          vim.schedule(function()
            if res.has_more then
              fetch(index, res.next_cursor)
              return
            end
            fetch(index + 1)
          end)
        end)
      end)
    end
    vim.schedule(function()
      fetch(1)
    end)
  end)
end

local function pick()
  local id = parse_id(vim.env.NOTION_DATABASE_ID or "")
  if not id then
    notify("環境変数 NOTION_DATABASE_ID に DB の ID がありません", "ERROR")
    return
  end
  local db, err = request("GET", "/databases/" .. id)
  if not db then
    notify("ページの一覧を取れません: " .. err, "ERROR")
    return
  end
  local fifo = vim.fn.tempname()
  vim.system({ "mkfifo", "-m", "600", fifo }):wait()
  vim.fn["fzf#run"](vim.fn["fzf#wrap"]({
    source = "cat " .. vim.fn.shellescape(fifo),
    options = { "--delimiter", "\t", "--with-nth", "1", "--no-multi", "--preview", "", "--prompt", "Notion> " },
    sink = function(line)
      local title, page_id = line:match("^(.*)\t(.-)$")
      open(page_id, title)
    end,
  }))
  stream_pages(db.data_sources, fifo)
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
