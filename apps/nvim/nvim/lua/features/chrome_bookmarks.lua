local M = {}
local api = vim.api

M.config = {
  timeout_ms = 30000,
  probe_timeout_ms = 1000,
  keep_backups = 50,
  confirm_items = 10,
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
local TOP = ""
local sessions = {}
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

local function tag_of(profile)
  return vim.fn.sha256(profile):sub(1, 4)
end

local function index_base(profile, roots)
  local base = { roots = roots, order = {}, by_id = {}, tag = tag_of(profile) }
  local function add(node, parent_id)
    local entry = { node = node, id = node.id, parent_id = parent_id, body = body_of(node) }
    base.order[#base.order + 1] = entry
    base.by_id[node.id] = entry
    for _, child in ipairs(node.children or {}) do
      add(child, node.id)
    end
  end
  for _, root in ipairs(roots) do
    add(root)
  end
  return base
end

local function lines_of(base, folder)
  local nodes = folder == TOP and base.roots or base.by_id[folder].node.children
  return vim.tbl_map(function(node)
    return ("/%s@%s %s"):format(node.id, base.tag, body_of(node))
  end, nodes)
end

local function marker_of(line)
  return line:match("^%s*/%d+@%x+ ") or ""
end

local function resolve_line(line, base)
  local marker = marker_of(line)
  local id, tag = marker:match("(%d+)@(%x+)")
  local entry = tag == base.tag and base.by_id[id] or nil
  return entry, line:sub(#marker + 1), marker ~= ""
end

local function name_of(profile, folder)
  return SCHEME .. profile .. (folder == TOP and "" or "/" .. folder)
end

local function views(profile)
  local found = {}
  for buf, state in pairs(states) do
    if state.profile == profile and api.nvim_buf_is_loaded(buf) then
      found[#found + 1] = buf
    end
  end
  table.sort(found)
  return found
end

local function modified_views(profile)
  return vim.tbl_filter(function(buf)
    return vim.bo[buf].modified
  end, views(profile))
end

local function folder_path(base, folder)
  local names = {}
  local entry = base.by_id[folder]
  while entry do
    table.insert(names, 1, oneline(entry.node.title))
    entry = base.by_id[entry.parent_id]
  end
  return table.concat(names, "/")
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

local function parse_with_known_url(body, url)
  local text, tail = vim.trim(body), vim.trim(oneline(url))
  local title = text:sub(1, -#tail - 1)
  if text:sub(#title + 1) == tail and (title == "" or title:find("%s$")) then
    return { title = vim.trim(title), url = url }
  end
end

local function fail(at, message)
  error({ buf = at.buf, lnum = at.lnum, message = message }, 0)
end

local function read_line(line, at, base)
  local entry, body, marked = resolve_line(line, base)
  if body:find("/%d+@" .. base.tag .. " ") then
    fail(at, "2 つの行がつながっています。u で戻すか、行を分けてください")
  end
  local node
  local unchanged = false
  if entry and body == entry.body then
    unchanged = true
    node = { title = entry.node.title, url = entry.node.url, children = entry.node.children and {} }
  end
  if not node and entry and entry.node.url then
    node = parse_with_known_url(body, entry.node.url)
  end
  node = node or parse_body(body)
  if not node then
    fail(at, "読めない行です。フォルダは末尾に /、ブックマークは URL が要ります")
  end
  if marked and not entry and node.children then
    fail(
      at,
      "このフォルダの中身が分かりません。開いているプロファイルのフォルダだけを貼り付けられます"
    )
  end
  node.base_id = entry and entry.id
  node.unchanged = unchanged
  node.at = at
  return node
end

local function each_line(buf, visit)
  for lnum, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
    if line:find("%S") then
      visit(line, { buf = buf, lnum = lnum })
    end
  end
end

local function reject_lost_lines(buf, base)
  each_line(buf, function(line, at)
    local entry = resolve_line(line, base)
    if not entry or entry.parent_id ~= states[buf].folder then
      fail(
        at,
        "消えるフォルダの中に、足した行か移した行があります。フォルダは自分の中へ移せません。消すなら、先にこの行を消してください"
      )
    end
  end)
end

local function build(profile, base)
  local buf_of, copies, used = {}, {}, {}
  for _, buf in ipairs(views(profile)) do
    buf_of[states[buf].folder] = buf
  end

  local function children_of(folder)
    local buf = buf_of[folder]
    if not buf then
      return vim.tbl_map(function(child)
        return {
          title = child.title,
          url = child.url,
          children = child.children and {},
          base_id = child.id,
          unchanged = true,
        }
      end, base.by_id[folder].node.children)
    end
    used[buf] = true
    local nodes = {}
    each_line(buf, function(line, at)
      nodes[#nodes + 1] = read_line(line, at, base)
    end)
    return nodes
  end

  local function expand(node, trail)
    local id = node.base_id
    if id then
      copies[id] = copies[id] or {}
      table.insert(copies[id], node)
    end
    if not (id and node.children and base.by_id[id].node.children) then
      return
    end
    if trail[id] then
      local written = node
      while not written.at do
        written = written.parent
      end
      fail(written.at, "フォルダを、そのフォルダ自身の中には置けません")
    end
    trail[id] = true
    node.children = children_of(id)
    for _, child in ipairs(node.children) do
      child.parent = node
      expand(child, trail)
    end
    trail[id] = nil
  end

  local top = {}
  for i, root in ipairs(base.roots) do
    top[i] = { title = root.title, children = {}, base_id = root.id, unchanged = true }
    expand(top[i], {})
  end
  for folder, buf in pairs(buf_of) do
    if folder ~= TOP and not used[buf] then
      reject_lost_lines(buf, base)
    end
  end
  return top, copies
end

local function assign_ids(base, copies)
  local visited = {}
  local function assign(entry)
    local candidates = copies[entry.id]
    if visited[entry.id] or not candidates then
      return
    end
    visited[entry.id] = true
    for _, node in ipairs(candidates) do
      if node.parent and node.parent.base_id then
        assign(base.by_id[node.parent.base_id])
      end
    end
    local outside_copies = vim.tbl_filter(function(node)
      return not node.parent or node.parent.id ~= nil
    end, candidates)
    local in_place = vim.tbl_filter(function(node)
      return (node.parent and node.parent.id) == entry.parent_id
    end, outside_copies)
    local pool = vim.iter({ in_place, outside_copies, candidates }):find(function(nodes)
      return #nodes > 0
    end)
    local original = vim.iter(pool):find(function(node)
      return node.unchanged
    end) or pool[1]
    if (original.children ~= nil) ~= (entry.node.children ~= nil) then
      fail(original.at, "フォルダとブックマークは入れ替えられません")
    end
    original.id = entry.id
  end
  vim.iter(base.order):each(assign)
  return vim.tbl_filter(function(entry)
    return not copies[entry.id]
  end, base.order)
end

local function to_payload(nodes)
  return vim.tbl_map(function(node)
    return { id = node.id, title = node.title, url = node.url, children = node.children and to_payload(node.children) }
  end, nodes)
end

local function label(node)
  local name = oneline(node.title)
  if name == "" then
    name = node.url and oneline(node.url) or "(無題のフォルダ)"
  end
  return name .. (node.children and "/" or "")
end

local function kept_order(nodes, kept)
  local ids = {}
  for _, node in ipairs(nodes) do
    if kept[node.id] then
      ids[#ids + 1] = node.id
    end
  end
  return ids
end

local function changes_between(base, top, missing)
  local removed, added, moved, edited, sorted = {}, {}, {}, {}, {}
  for _, entry in ipairs(missing) do
    removed[#removed + 1] = folder_path(base, entry.parent_id) .. "/" .. label(entry.node)
  end
  local function walk(node, path)
    local kept = {}
    for _, child in ipairs(node.children) do
      local entry = base.by_id[child.id]
      local where = path .. "/" .. label(child)
      if not entry then
        added[#added + 1] = where
      end
      if entry and entry.parent_id ~= node.id then
        moved[#moved + 1] = folder_path(base, entry.parent_id) .. "/" .. label(entry.node) .. " => " .. path .. "/"
      end
      if entry and entry.parent_id == node.id then
        kept[child.id] = true
      end
      if entry and child.title ~= entry.node.title then
        edited[#edited + 1] = path .. "/" .. label(entry.node) .. " => " .. label(child)
      end
      if entry and child.url ~= entry.node.url then
        edited[#edited + 1] = where .. ": " .. oneline(entry.node.url) .. " => " .. oneline(child.url)
      end
      if child.children then
        walk(child, path .. "/" .. oneline(child.title))
      end
    end
    local before = node.id and base.by_id[node.id].node.children or {}
    if not vim.deep_equal(kept_order(before, kept), kept_order(node.children, kept)) then
      sorted[#sorted + 1] = path .. "/"
    end
  end
  for _, root in ipairs(top) do
    walk(root, oneline(root.title))
  end
  return {
    { name = "削除", items = removed },
    { name = "追加", items = added },
    { name = "移動", items = moved },
    { name = "変更", items = edited },
    { name = "並べ替え", items = sorted },
  }
end

local function confirm_changes(profile, changes)
  local out = { profile .. " のブックマークを変更します" }
  for _, change in ipairs(changes) do
    if #change.items > 0 then
      out[#out + 1] = ("%s %d 件"):format(change.name, #change.items)
    end
    for i = 1, math.min(#change.items, M.config.confirm_items) do
      out[#out + 1] = "  " .. change.items[i]
    end
    if #change.items > M.config.confirm_items then
      out[#out + 1] = "  ..."
    end
  end
  out[#out + 1] = "保存しますか?"
  local removes = #changes[1].items > 0
  return vim.fn.confirm(table.concat(out, "\n"), "&Yes\n&No", removes and 2 or 1) == 1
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

local function show(buf, lines)
  local cursors = {}
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    cursors[win] = api.nvim_win_get_cursor(win)
  end
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modified = false
  vim.bo[buf].modifiable = states[buf].folder ~= TOP
  for win, cursor in pairs(cursors) do
    api.nvim_win_set_cursor(win, { math.max(1, math.min(cursor[1], #lines)), cursor[2] })
  end
end

local function show_without_undo(buf)
  local state = states[buf]
  local undolevels = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1
  show(buf, lines_of(sessions[state.profile].base, state.folder))
  vim.bo[buf].undolevels = undolevels
end

local function edit(profile, folder)
  vim.cmd.edit({ args = { name_of(profile, folder) }, magic = { file = false, bar = false } })
end

local function close_removed(buf)
  local profile = states[buf].profile
  states[buf] = nil
  vim.bo[buf].modified = false
  -- BufWriteCmd の途中では、書き込み中の buffer を消せない
  vim.schedule(function()
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      api.nvim_win_call(win, function()
        edit(profile, TOP)
      end)
    end
    if api.nvim_buf_is_valid(buf) then
      api.nvim_buf_delete(buf, { force = true })
    end
  end)
end

local function adopt(profile, result)
  local base = index_base(profile, result.roots)
  sessions[profile] = { rev = result.rev, base = base }
  for _, buf in ipairs(views(profile)) do
    local folder = states[buf].folder
    local redraw = (folder == TOP or base.by_id[folder]) and show_without_undo or close_removed
    redraw(buf)
  end
end

local function confirm_discard(others)
  return #others == 0
    or vim.fn.confirm(
        ("ほかの %d フォルダの保存していない編集も捨てて、読み直しますか?"):format(#others),
        "&Yes\n&No",
        2
      )
      == 1
end

local function load_session(profile, reloading)
  local session = sessions[profile]
  if session and not reloading and #views(profile) > 0 then
    return true
  end
  local result, err = call(profile, "tree")
  if not result then
    notify("開けません: " .. err.message, "ERROR")
    return false
  end
  local current = session and session.rev == result.rev and not session.uncertain
  if not current and confirm_discard(modified_views(profile)) then
    adopt(profile, result)
  end
  return true
end

local function id_end()
  return #marker_of(api.nvim_get_current_line())
end

local function is_copy(state, id, lnum)
  local buf = api.nvim_get_current_buf()
  local base = sessions[state.profile].base
  local ok, copies = pcall(function()
    local _, copies = build(state.profile, base)
    assign_ids(base, copies)
    return copies
  end)
  if not ok then
    return false
  end
  return vim.iter(copies[id] or {}):any(function(node)
    return node.id == nil and node.at ~= nil and node.at.buf == buf and node.at.lnum == lnum
  end)
end

local function select_line()
  local state = states[api.nvim_get_current_buf()]
  if not state then
    return
  end
  local entry, body = resolve_line(api.nvim_get_current_line(), sessions[state.profile].base)
  if entry and entry.node.children and not is_copy(state, entry.id, vim.fn.line(".")) then
    edit(state.profile, entry.id)
    return
  end
  local node = entry and entry.node.url and parse_with_known_url(body, entry.node.url) or parse_body(body)
  if not node then
    return
  end
  if node.children then
    notify("新しいフォルダと複製したフォルダは、:w で保存すると開けます", "WARN")
    return
  end
  local _, err = call(state.profile, "open", { url = node.url })
  if err then
    notify("Chrome で開けません: " .. err.message, "ERROR")
  end
end

local function go_up()
  local state = states[api.nvim_get_current_buf()]
  if not state or state.folder == TOP then
    return
  end
  local from = state.folder
  local base = sessions[state.profile].base
  edit(state.profile, base.by_id[from].parent_id or TOP)
  for lnum, line in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do
    local entry = resolve_line(line, base)
    if entry and entry.id == from then
      api.nvim_win_set_cursor(0, { lnum, 0 })
      api.nvim_win_set_cursor(0, { lnum, id_end() })
      return
    end
  end
end

local function set_keymaps(buf)
  local function map(lhs, rhs, desc, expr)
    vim.keymap.set("n", lhs, rhs, { buffer = buf, expr = expr, nowait = true, desc = desc })
  end
  map("<CR>", select_line, "フォルダに入るか、ブックマークを Chrome で開く")
  map("-", go_up, "上のフォルダに戻る")
  map("I", function()
    return "<Esc>0" .. (id_end() > 0 and id_end() .. "li" or "I")
  end, "隠れた id の後ろに挿入する", true)
  for _, lhs in ipairs({ "cc", "S" }) do
    map(lhs, function()
      return "<Esc>0" .. (id_end() > 0 and id_end() .. "l" or "") .. "C"
    end, "隠れた id を残して書き直す", true)
  end
end

local function read(buf, name)
  local reloading = states[buf] ~= nil
  states[buf] = nil
  vim.b[buf].chrome_bookmarks = true
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modeline = false
  vim.bo[buf].modifiable = false
  local profile, folder = name:sub(#SCHEME + 1):match("^([^/.][^/]*)/?(%d*)$")
  if not profile then
    notify("buffer の名前が正しくありません: " .. name, "ERROR")
    return
  end
  if not load_session(profile, reloading) then
    return
  end
  if folder ~= TOP and not vim.tbl_get(sessions[profile].base.by_id, folder, "node", "children") then
    notify("フォルダがありません。:ChromeBookmarks で開き直してください", "ERROR")
    return
  end
  states[buf] = { profile = profile, folder = folder }
  show_without_undo(buf)
  vim.bo[buf].filetype = FILETYPE
  -- 既定の comments は、URL の // をコメントの始まりとして次の行に写す
  vim.bo[buf].comments = ""
  vim.bo[buf].textwidth = 0
  vim.bo[buf].autoindent = false
  vim.bo[buf].smartindent = false
  vim.bo[buf].cindent = false
  vim.bo[buf].indentexpr = ""
  set_keymaps(buf)
end

local function report_failure(buf, bad)
  if type(bad) ~= "table" then
    error(bad, 0)
  end
  local where = ("%d 行目: "):format(bad.lnum)
  if bad.buf == buf and api.nvim_get_current_buf() == buf then
    api.nvim_win_set_cursor(0, { bad.lnum, 0 })
  end
  if bad.buf ~= buf then
    local state = states[bad.buf]
    where = folder_path(sessions[state.profile].base, state.folder) .. " の " .. where
    vim.schedule(function()
      if not api.nvim_buf_is_loaded(bad.buf) then
        return
      end
      api.nvim_set_current_buf(bad.buf)
      api.nvim_win_set_cursor(0, { bad.lnum, 0 })
    end)
  end
  notify(where .. bad.message, "ERROR")
end

local function write(buf)
  local state = states[buf]
  if not state then
    notify("この buffer は保存できません。:e! で読み直してください", "ERROR")
    return
  end
  local profile = state.profile
  local session = sessions[profile]
  for _, view in ipairs(views(profile)) do
    if api.nvim_buf_get_name(view) ~= name_of(profile, states[view].folder) then
      notify(
        "buffer の名前が、開いたフォルダと違います。:e! で読み直してください: "
          .. api.nvim_buf_get_name(view),
        "ERROR"
      )
      return
    end
  end
  if session.uncertain then
    notify("前の保存の結果が分かりません。:e! で読み直してください", "ERROR")
    return
  end
  local ok, top, missing = pcall(function()
    local top, copies = build(profile, session.base)
    return top, assign_ids(session.base, copies)
  end)
  if not ok then
    report_failure(buf, top)
    return
  end
  local desired = to_payload(top)
  if vim.deep_equal(desired, to_payload(session.base.roots)) then
    for _, view in ipairs(views(profile)) do
      vim.bo[view].modified = false
    end
    return
  end
  if not confirm_changes(profile, changes_between(session.base, top, missing)) then
    notify("保存を中止しました")
    return
  end
  local backup, backup_err = write_backup(profile, session.base.roots)
  if not backup then
    notify("backup を書けないので、保存しません: " .. backup_err, "ERROR")
    return
  end
  local result, err = call(profile, "apply", { rev = session.rev, roots = desired })
  if result then
    adopt(profile, result)
    notify("保存しました")
    return
  end
  if err.code == "conflict" then
    notify(
      "保存しませんでした。Chrome 側のブックマークが、開いたときから変わっています。残したい行は :w <ファイル名> で退避し、:e! で読み直してください",
      "ERROR"
    )
    return
  end
  if err.code == "partial" or err.code == "no_reply" then
    session.uncertain = true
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

function M.winbar()
  local state = states[api.nvim_win_get_buf(vim.g.statusline_winid)]
  if not state then
    return ""
  end
  local path = folder_path(sessions[state.profile].base, state.folder)
  return ((state.profile .. ": " .. path .. "/"):gsub("%%", "%%%%"))
end

local function open(profile)
  local opened = #views(profile) > 0
  edit(profile, TOP)
  if opened and #modified_views(profile) == 0 then
    load_session(profile, true)
  end
end

local function matches_several_accounts(prefix)
  if prefix == "" or vim.fn.executable("chrome-profile") == 0 then
    return false
  end
  local found = vim.system({ "chrome-profile", prefix }, { text = true }):wait()
  return #vim.split(vim.trim(found.stdout), "\n") > 1
end

local function choose(profiles)
  if vim.fn.exists("*fzf#run") == 0 then
    vim.ui.select(profiles, { prompt = "Chrome のプロファイル" }, function(profile)
      if profile then
        open(profile)
      end
    end)
    return
  end
  vim.fn["fzf#run"](vim.fn["fzf#wrap"]({
    source = profiles,
    options = { "--no-multi", "--preview", "", "--prompt", "Chrome> " },
    sink = open,
  }))
end

local function repo_root()
  local source = vim.uv.fs_realpath(debug.getinfo(1, "S").source:sub(2))
  return source and vim.fs.normalize(vim.fs.dirname(source) .. "/../../../../..")
end

local function env(name)
  local value = vim.env[name]
  return value ~= "" and value or nil
end

local function host_manifest()
  local dir = env("CHROME_USER_DATA_DIR")
  if not dir and vim.fn.has("mac") == 1 then
    dir = vim.env.HOME .. "/Library/Application Support/Google/Chrome"
  end
  dir = dir or (env("XDG_CONFIG_HOME") or vim.env.HOME .. "/.config") .. "/google-chrome"
  return dir .. "/NativeMessagingHosts/dot.bookmark_edit.json"
end

local function registered(host)
  local file = io.open(host_manifest())
  if not file then
    return false
  end
  local ok, manifest = pcall(vim.json.decode, file:read("*a"))
  file:close()
  return ok and type(manifest) == "table" and manifest.path == host
end

local function register(root, extension)
  local msg = "Chrome と nvim をつなぐプログラムを登録しますか?\n  " .. extension .. "/host.py"
  local stat = vim.uv.fs_stat(root .. "/.git")
  local worktree = stat ~= nil and stat.type == "file"
  if worktree then
    msg = msg .. "\nここは worktree です。消すと接続できなくなります"
  end
  if vim.fn.confirm(msg, "&Yes\n&No", worktree and 2 or 1) ~= 1 then
    return false, "登録していないので、接続できません"
  end
  local ok, done = pcall(function()
    return vim.system({ extension .. "/install.sh" }, { text = true }):wait()
  end)
  if not ok or done.code ~= 0 then
    return false, "登録に失敗しました: " .. vim.trim(ok and done.stderr or tostring(done))
  end
  return true
end

local function guide(reason)
  local root = repo_root()
  local extension = root and root .. "/extension/bookmark-edit"
  if not extension or not vim.uv.fs_stat(extension .. "/install.sh") then
    notify(
      reason .. "。そのプロファイルの Chrome を開き、拡張と install.sh を確認してください",
      "ERROR"
    )
    return
  end
  if not registered(extension .. "/host.py") then
    local ok, err = register(root, extension)
    if not ok then
      notify(err, "ERROR")
      return
    end
  end
  vim.fn.setreg("+", extension)
  notify(
    table.concat({
      reason,
      "- 拡張を読み込み済みのプロファイル: Chrome を開き、1 分ほど待ってから、もう一度 :ChromeBookmarks",
      "- まだのプロファイル: その Chrome で次の操作をする",
      "  1. chrome://extensions を開き、「デベロッパーモード」を ON",
      "  2. 「パッケージ化されていない拡張機能を読み込む」で、次のディレクトリを選ぶ (パスはコピー済み)",
      "     " .. extension,
    }, "\n"),
    "ERROR"
  )
end

local function pick(prefix)
  local live = live_profiles()
  if #live == 0 then
    guide("接続できる Chrome がありません")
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
  if #matches == 0 then
    guide(("%s は接続していません。接続中: %s"):format(prefix, table.concat(live, ", ")))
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
  choose(live)
end

api.nvim_create_user_command("ChromeBookmarks", function(args)
  pick(args.args)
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
      notify("別のプロファイルやフォルダの名前には保存できません", "ERROR")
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
api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
  group = group,
  pattern = SCHEME .. "*",
  callback = function(ev)
    states[ev.buf] = nil
  end,
})
api.nvim_create_autocmd({ "BufWinEnter", "BufEnter" }, {
  group = group,
  pattern = SCHEME .. "*",
  callback = function()
    local wo = vim.wo[api.nvim_get_current_win()][0]
    wo.conceallevel = 2
    wo.concealcursor = "nvic"
    wo.foldenable = false
    wo.winbar = "%!v:lua.require'features.chrome_bookmarks'.winbar()"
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
    local url = [[%(\a[[:alnum:]+.-]*://|%(]] .. schemes .. [[):\S).*$]]
    vim.cmd([[syntax match chromeBookmarksId "^\s*\zs/\d\+@\x\+ " conceal]])
    vim.cmd([[syntax match chromeBookmarksFolder "\v^%(.*]] .. url .. [[)@!.*/\s*$" contains=chromeBookmarksId]])
    vim.cmd([[syntax match chromeBookmarksUrl "\v%(^\s*%(/\d+\@\x+ )?|    )@<=]] .. url .. [["]])
    vim.cmd("highlight default link chromeBookmarksFolder Directory")
    vim.cmd("highlight default link chromeBookmarksUrl Comment")
  end,
})

return M
