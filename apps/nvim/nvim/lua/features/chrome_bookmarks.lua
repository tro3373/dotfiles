local M = {}
local api = vim.api

M.config = {
  timeout_ms = 30000,
  probe_timeout_ms = 1000,
  keep_backups = 50,
}

local SCHEME = "chrome-bookmarks://"
local FILETYPE = "chromebookmarks"
local URL_SCHEMES = {
  javascript = true,
  data = true,
  mailto = true,
  about = true,
  chrome = true,
  tel = true,
  magnet = true,
  blob = true,
  ["view-source"] = true,
}
local states = {}

local function notify(msg, level)
  vim.notify("ChromeBookmarks: " .. msg, vim.log.levels[level or "INFO"])
end

local function socket_dir()
  return vim.env.HOME .. "/.cache/chrome-bookmark-edit"
end

local function exchange(path, request, timeout_ms)
  local pipe = assert(vim.uv.new_pipe(false))
  local chunks, connected, done = {}, false, false
  local function finish()
    done = true
  end
  pipe:connect(path, function(connect_err)
    if connect_err then
      return finish()
    end
    connected = true
    if not request then
      return finish()
    end
    pipe:write(vim.json.encode(request) .. "\n")
    pipe:read_start(function(err, data)
      if err or not data then
        return finish()
      end
      chunks[#chunks + 1] = data
      if data:find("\n", 1, true) then
        finish()
      end
    end)
  end)
  vim.wait(timeout_ms, function()
    return done
  end, 10)
  pipe:close()
  return connected, table.concat(chunks)
end

local function call(profile, method, params)
  local path = socket_dir() .. "/" .. profile .. ".sock"
  local connected, text = exchange(path, { method = method, params = params }, M.config.timeout_ms)
  if not connected then
    return nil,
      {
        code = "unreachable",
        message = "接続できません。そのプロファイルの Chrome を開き、拡張と install.sh を確認してください",
      }
  end
  local ok, reply = pcall(vim.json.decode, text, { luanil = { object = true } })
  if not ok or type(reply) ~= "table" or not (reply.result or reply.error) then
    return nil, { code = "no_reply", message = "応答がありません" }
  end
  return reply.result, reply.error
end

local function live_profiles()
  local live = {}
  for name in vim.fs.dir(socket_dir()) do
    local profile = name:match("^(.+)%.sock$")
    if profile and exchange(socket_dir() .. "/" .. name, nil, M.config.probe_timeout_ms) then
      live[#live + 1] = profile
    end
  end
  table.sort(live)
  return live
end

local function oneline(s)
  return (s:gsub("[\r\n]", " "))
end

local function body_of(node)
  local title = oneline(node.title)
  if node.children then
    return title .. "/"
  end
  local url = oneline(node.url)
  if title == "" then
    return url
  end
  return title .. "    " .. url
end

local function index_base(roots)
  local base = { roots = roots, order = {}, by_id = {} }
  local lines = {}
  local function add(node, parent_id, depth)
    local entry = { node = node, id = node.id, parent_id = parent_id, body = body_of(node) }
    base.order[#base.order + 1] = entry
    base.by_id[node.id] = entry
    lines[#lines + 1] = ("  "):rep(depth) .. "/" .. node.id .. " " .. entry.body
    for _, child in ipairs(node.children or {}) do
      add(child, node.id, depth + 1)
    end
  end
  for _, root in ipairs(roots) do
    add(root, nil, 0)
  end
  return base, lines
end

local function is_url(s)
  if s:match("^%a[%w+.-]*://") then
    return true
  end
  return URL_SCHEMES[(s:match("^(%a[%w+.-]*):%S") or ""):lower()] == true
end

local function parse_body(body)
  local text = vim.trim(body)
  for from, run, after in text:gmatch("()([ \t]+)()") do
    local rest = text:sub(after)
    if (#run >= 2 or run:find("\t")) and is_url(rest) then
      return { title = text:sub(1, from - 1), url = rest }
    end
  end
  local title, url = text:match("^(.*) (%S+)$")
  if url and is_url(url) then
    return { title = vim.trim(title), url = url }
  end
  if is_url(text) then
    return { title = "", url = text }
  end
  if text:sub(-1) == "/" then
    return { title = vim.trim(text:sub(1, -2)), children = {} }
  end
end

function M.indent(lnum)
  local above = vim.fn.prevnonblank(lnum - 1)
  local indent, body = vim.fn.getline(above):match("^(%s*)(.*)$")
  local node = parse_body((body:gsub("^/%d+ ", "")))
  return #indent + (node and node.children and 2 or 0)
end

local function parse_with_known_url(body, url)
  local text, tail = vim.trim(body), vim.trim(oneline(url))
  local title = text:sub(1, -#tail - 1)
  if text:sub(#title + 1) == tail and (title == "" or title:find("%s$")) then
    return { title = vim.trim(title), url = url }
  end
end

local function fail(lnum, message)
  error({ lnum = lnum, message = message }, 0)
end

local function read_line(line, lnum, base)
  local indent, rest = line:match("^(%s*)(.*)$")
  if indent:find("[^ ]") or #indent % 2 == 1 then
    fail(lnum, "字下げは半角空白 2 個単位です")
  end
  local id, body = rest:match("^/(%d+) (.*)$")
  local entry = id and base.by_id[id]
  local node
  local unchanged = entry ~= nil and body == entry.body
  if unchanged then
    node = { title = entry.node.title, url = entry.node.url, children = entry.node.children and {} }
  end
  if not node and entry and entry.node.url then
    node = parse_with_known_url(body, entry.node.url)
  end
  node = node or parse_body(body or rest)
  if not node then
    fail(lnum, "読めない行です。フォルダは末尾に /、ブックマークは URL が要ります")
  end
  node.base_id = entry and id
  node.unchanged = unchanged
  node.lnum = lnum
  return node, #indent / 2
end

local function read_tree(lines, base)
  local top, stack, copies = {}, {}, {}
  for lnum, line in ipairs(lines) do
    if line:find("%S") then
      local node, depth = read_line(line, lnum, base)
      if depth > #stack then
        fail(lnum, "字下げが 2 段以上深くなっています")
      end
      local parent = stack[depth]
      if parent and not parent.children then
        fail(lnum, "ブックマークの下には行を置けません")
      end
      node.parent = parent
      table.insert(parent and parent.children or top, node)
      for i = #stack, depth + 1, -1 do
        stack[i] = nil
      end
      stack[depth + 1] = node
      if node.base_id then
        copies[node.base_id] = copies[node.base_id] or {}
        table.insert(copies[node.base_id], node)
      end
    end
  end
  return top, copies
end

local function assign_ids(base, copies)
  local missing = {}
  for _, entry in ipairs(base.order) do
    local candidates = copies[entry.id]
    if not candidates then
      missing[#missing + 1] = entry
    end
    if candidates then
      local in_place = vim.tbl_filter(function(node)
        return (node.parent and node.parent.id) == entry.parent_id
      end, candidates)
      local pool = #in_place > 0 and in_place or candidates
      local original = vim.iter(pool):find(function(node)
        return node.unchanged
      end) or pool[1]
      if (original.children ~= nil) ~= (entry.node.children ~= nil) then
        fail(original.lnum, "フォルダとブックマークは入れ替えられません")
      end
      original.id = entry.id
    end
  end
  return missing
end

local function check_roots(top, roots, last_lnum)
  for i = 1, math.max(#top, #roots) do
    local node, root = top[i], roots[i]
    if not node or not root or node.id ~= root.id or node.title ~= root.title then
      fail(
        node and node.lnum or last_lnum,
        "最上位のフォルダは変更・追加・削除・並べ替えできません"
      )
    end
  end
end

local function to_payload(nodes)
  return vim.tbl_map(function(node)
    return { id = node.id, title = node.title, url = node.url, children = node.children and to_payload(node.children) }
  end, nodes)
end

local function parse(lines, base)
  local top, copies = read_tree(lines, base)
  local missing = assign_ids(base, copies)
  check_roots(top, base.roots, #lines)
  return to_payload(top), missing
end

local function confirm_removal(missing)
  if #missing == 0 then
    return true
  end
  local names = {}
  for i = 1, math.min(#missing, 10) do
    local node = missing[i].node
    names[i] = "  " .. (node.title ~= "" and node.title or node.url or "(無題のフォルダ)")
  end
  if #missing > #names then
    names[#names + 1] = "  ..."
  end
  local message = ("次を含む %d 件を削除します\n%s\n保存しますか?"):format(
    #missing,
    table.concat(names, "\n")
  )
  return vim.fn.confirm(message, "&Yes\n&No", 2) == 1
end

local function escape_html(s)
  return (s:gsub('[&<>"]', { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }))
end

local function netscape(roots)
  local out = {
    "<!DOCTYPE NETSCAPE-Bookmark-file-1>",
    '<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">',
    "<TITLE>Bookmarks</TITLE>",
    "<H1>Bookmarks</H1>",
    "<DL><p>",
  }
  local function add(node, depth, attribute)
    local pad = ("    "):rep(depth)
    local date = math.floor((node.dateAdded or 0) / 1000)
    local title = escape_html(oneline(node.title))
    if not node.children then
      out[#out + 1] = ('%s<DT><A HREF="%s" ADD_DATE="%d">%s</A>'):format(
        pad,
        escape_html(oneline(node.url)),
        date,
        title
      )
      return
    end
    out[#out + 1] = ('%s<DT><H3 ADD_DATE="%d"%s>%s</H3>'):format(pad, date, attribute or "", title)
    out[#out + 1] = pad .. "<DL><p>"
    for _, child in ipairs(node.children) do
      add(child, depth + 1)
    end
    out[#out + 1] = pad .. "</DL><p>"
  end
  -- Chrome の import は、この属性のフォルダをブックマークバーとして読む
  for i, root in ipairs(roots) do
    add(root, 1, i == 1 and ' PERSONAL_TOOLBAR_FOLDER="true"' or nil)
  end
  out[#out + 1] = "</DL><p>"
  return out
end

local function prune_backups(dir)
  local stems = {}
  for name in vim.fs.dir(dir) do
    stems[#stems + 1] = name:match("^(%d+%-%d+.*)%.html$")
  end
  table.sort(stems)
  for i = 1, #stems - M.config.keep_backups do
    vim.fn.delete(dir .. "/" .. stems[i] .. ".html")
  end
end

local function write_backup(profile, roots)
  local dir = vim.fn.stdpath("state") .. "/chrome-bookmarks/" .. profile
  local ok, result = pcall(function()
    vim.fn.mkdir(dir, "p", 448)
    local stamp = os.date("%Y%m%d-%H%M%S")
    local path = dir .. "/" .. stamp .. ".html"
    local serial = 1
    while vim.uv.fs_stat(path) do
      serial = serial + 1
      path = ("%s/%s-%03d.html"):format(dir, stamp, serial)
    end
    assert(vim.fn.writefile(netscape(roots), path) == 0, "書き込めません: " .. path)
    prune_backups(dir)
    return path
  end)
  if ok then
    return result
  end
  return nil, tostring(result)
end

local function show(buf, roots)
  local base, lines = index_base(roots)
  local cursors = {}
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    cursors[win] = api.nvim_win_get_cursor(win)
  end
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modified = false
  for win, cursor in pairs(cursors) do
    api.nvim_win_set_cursor(win, { math.max(1, math.min(cursor[1], #lines)), cursor[2] })
  end
  return base
end

local function show_without_undo(buf, roots)
  local undolevels = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1
  local base = show(buf, roots)
  vim.bo[buf].undolevels = undolevels
  return base
end

local function id_end()
  return #(api.nvim_get_current_line():match("^%s*/%d+ ") or "")
end

local function read(buf, name)
  states[buf] = nil
  vim.b[buf].chrome_bookmarks = true
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modeline = false
  vim.bo[buf].modifiable = false
  local profile = name:sub(#SCHEME + 1)
  if profile == "" or profile:find("/") or profile:sub(1, 1) == "." then
    notify("プロファイル名が正しくありません: " .. profile, "ERROR")
    return
  end
  local result, err = call(profile, "tree")
  if not result then
    notify("開けません: " .. err.message, "ERROR")
    return
  end
  local base = show_without_undo(buf, result.roots)
  vim.bo[buf].expandtab = true
  vim.bo[buf].shiftwidth = 2
  vim.bo[buf].filetype = FILETYPE
  vim.keymap.set("n", "I", function()
    return "0" .. (id_end() > 0 and id_end() .. "li" or "I")
  end, { buffer = buf, expr = true, desc = "隠れた id の後ろに挿入する" })
  vim.bo[buf].indentexpr = "v:lua.require'features.chrome_bookmarks'.indent(v:lnum)"
  vim.bo[buf].indentkeys = "o,O"
  states[buf] = { profile = profile, rev = result.rev, base = base }
end

local function write(buf)
  local state = states[buf]
  if not state then
    notify("この buffer は保存できません。:e! で読み直してください", "ERROR")
    return
  end
  if api.nvim_buf_get_name(buf) ~= SCHEME .. state.profile then
    notify(
      "buffer の名前が、開いたプロファイルと違います。:e! で読み直してください",
      "ERROR"
    )
    return
  end
  if state.uncertain then
    notify("前の保存の結果が分かりません。:e! で読み直してください", "ERROR")
    return
  end
  local ok, desired, missing = pcall(parse, api.nvim_buf_get_lines(buf, 0, -1, false), state.base)
  if not ok then
    local bad = desired
    if type(bad) ~= "table" then
      error(bad, 0)
    end
    if api.nvim_get_current_buf() == buf then
      api.nvim_win_set_cursor(0, { bad.lnum, 0 })
    end
    notify(("%d 行目: %s"):format(bad.lnum, bad.message), "ERROR")
    return
  end
  if vim.deep_equal(desired, to_payload(state.base.roots)) then
    vim.bo[buf].modified = false
    return
  end
  if not confirm_removal(missing) then
    notify("保存を中止しました")
    return
  end
  local backup, backup_err = write_backup(state.profile, state.base.roots)
  if not backup then
    notify("backup を書けないので、保存しません: " .. backup_err, "ERROR")
    return
  end
  local result, err = call(state.profile, "apply", { rev = state.rev, roots = desired })
  if result then
    state.base = show_without_undo(buf, result.roots)
    state.rev = result.rev
    notify("保存しました")
    return
  end
  if err.code == "conflict" then
    notify(
      "保存しませんでした。Chrome 側のブックマークが、開いたときから変わっています。:w <ファイル名> で編集を退避し、:e! で読み直してください",
      "ERROR"
    )
    return
  end
  if err.code == "partial" or err.code == "no_reply" then
    state.uncertain = true
    notify(
      ("保存の結果が分かりません (%s)。:e! で読み直して確認してください。backup: %s"):format(
        err.message,
        backup
      ),
      "ERROR"
    )
    return
  end
  notify("保存できません: " .. err.message, "ERROR")
end

local function open(profile)
  vim.cmd.edit({ args = { SCHEME .. profile }, magic = { file = false, bar = false } })
end

local function matches_several_accounts(prefix)
  if prefix == "" or vim.fn.executable("chrome-profile") == 0 then
    return false
  end
  local found = vim.system({ "chrome-profile", prefix }, { text = true }):wait()
  return #vim.split(vim.trim(found.stdout), "\n") > 1
end

local function pick(prefix)
  local live = live_profiles()
  if #live == 0 then
    notify(
      "接続できる Chrome がありません。そのプロファイルの Chrome を開き、拡張と install.sh を確認してください",
      "ERROR"
    )
    return
  end
  if vim.list_contains(live, prefix) then
    open(prefix)
    return
  end
  local matches = vim.tbl_filter(function(profile)
    return vim.startswith(profile, prefix)
  end, live)
  if #matches == 1 and not matches_several_accounts(prefix) then
    open(matches[1])
    return
  end
  if prefix ~= "" then
    notify(
      ("%s に一致するプロファイルが 1 つに決まりません。接続中: %s"):format(
        prefix,
        table.concat(live, ", ")
      ),
      "ERROR"
    )
    return
  end
  vim.ui.select(live, { prompt = "Chrome のプロファイル" }, function(profile)
    if profile then
      open(profile)
    end
  end)
end

api.nvim_create_user_command("ChromeBookmarks", function(args)
  pick(args.args ~= "" and args.args or vim.env.CHROME_PROFILE or "")
end, { nargs = "?", desc = "起動中の Chrome のブックマークを編集する" })

local group = api.nvim_create_augroup("chrome_bookmarks", { clear = true })
api.nvim_create_autocmd("BufReadCmd", {
  group = group,
  pattern = SCHEME .. "*",
  callback = function(ev)
    read(ev.buf, ev.match)
  end,
})
api.nvim_create_autocmd("BufWriteCmd", {
  group = group,
  pattern = SCHEME .. "*",
  callback = function(ev)
    if ev.match ~= api.nvim_buf_get_name(ev.buf) then
      notify("別のプロファイルの名前には保存できません", "ERROR")
      return
    end
    write(ev.buf)
  end,
})
api.nvim_create_autocmd("BufFilePost", {
  group = group,
  callback = function(ev)
    if not vim.b[ev.buf].chrome_bookmarks or vim.startswith(api.nvim_buf_get_name(ev.buf), SCHEME) then
      return
    end
    states[ev.buf] = nil
    vim.bo[ev.buf].buftype = ""
  end,
})
api.nvim_create_autocmd({ "BufWinEnter", "BufEnter" }, {
  group = group,
  pattern = SCHEME .. "*",
  callback = function()
    local wo = vim.wo[api.nvim_get_current_win()][0]
    wo.conceallevel = 2
    wo.concealcursor = "nvic"
    wo.foldmethod = "indent"
    wo.foldlevel = 99
  end,
})
api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
  group = group,
  pattern = SCHEME .. "*",
  callback = function()
    local cursor = api.nvim_win_get_cursor(0)
    if cursor[2] < id_end() then
      api.nvim_win_set_cursor(0, { cursor[1], id_end() })
    end
  end,
})
api.nvim_create_autocmd("Syntax", {
  group = group,
  pattern = FILETYPE,
  callback = function()
    local schemes = table.concat(vim.tbl_keys(URL_SCHEMES), "|")
    local url = [[%(\a[[:alnum:]+.-]*://|%(]] .. schemes .. [[):).*$]]
    vim.cmd([[syntax match chromeBookmarksId "^\s*\zs/\d\+ " conceal]])
    vim.cmd([[syntax match chromeBookmarksUrl "\v%(^\s*%(/\d+ )?|    )@<=]] .. url .. [["]])
    vim.cmd("highlight default link chromeBookmarksUrl Comment")
  end,
})

return M
