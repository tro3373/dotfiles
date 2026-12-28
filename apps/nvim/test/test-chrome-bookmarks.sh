#!/usr/bin/env bash

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
conf=$(cd "${script_dir}/../nvim" && pwd)

tmproot=$(mktemp -d)
server_pid=
cleanup() {
  [[ -n ${server_pid} ]] && kill "${server_pid}" 2>/dev/null
  rm -rf "${tmproot}"
}
trap cleanup EXIT
probe="${tmproot}/probe.txt"

pass=0
fail=0

check() {
  local desc="$1" expected="$2" actual
  actual=$(sed -n "s/^$3=//p" "${probe}")
  if [[ ${expected} != "${actual}" ]]; then
    fail=$((fail + 1))
    printf 'FAIL - %s\n  expected: %q\n  actual:   %q\n' "${desc}" "${expected}" "${actual}"
    return
  fi
  pass=$((pass + 1))
  printf 'ok   - %s\n' "${desc}"
}

cat >"${tmproot}/server.py" <<'PY'
import hashlib, json, socket, socketserver, sys, threading, time
from pathlib import Path

root = Path(sys.argv[1])


def mark(i, title, url):
    return {"id": i, "title": title, "url": url, "dateAdded": 1700000000123}


def folder(i, title, *children):
    return {"id": i, "title": title, "dateAdded": 1700000000123, "children": list(children)}


TREE = [
    folder("1", "Bookmarks bar",
           folder("12", "Work",
                  mark("34", "Wiki", "https://wiki.example.com/"),
                  mark("35", "", "https://no-title.example/")),
           mark("36", "two  spaces ", "https://odd.example/"),
           mark("37", "let", "javascript:void 0; alert(1)"),
           mark("38", '<a & "b">', "https://esc.example/?a=1&b=2"),
           mark("39", "vim: set tw=33 :", "https://modeline.example/")),
    folder("2", "Other bookmarks", folder("40", "Empty")),
]


def rev(roots):
    return hashlib.sha256(json.dumps(roots).encode()).hexdigest()


def assign(nodes, serial):
    for node in nodes:
        if "id" not in node:
            serial[0] += 1
            node["id"] = str(serial[0])
        node.setdefault("dateAdded", 1700000000123)
        assign(node.get("children", []), serial)


class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        line = self.rfile.readline()
        if not line:
            return
        request = json.loads(line)
        profile = self.server.profile
        tree = root / f"tree-{profile}.json"
        roots = json.loads(tree.read_text())
        with open(root / "requests.jsonl", "a") as log:
            log.write(json.dumps({"profile": profile, **request}) + "\n")
        mode = (root / "mode").read_text() if (root / "mode").exists() else ""
        if request["method"] == "apply":
            if mode == "hang":
                time.sleep(3)
                return
            if mode in ("partial", "invalid", "conflict"):
                self.reply({"error": {"code": mode, "message": f"fake {mode}"}})
                return
            if request["params"]["rev"] != rev(roots):
                self.reply({"error": {"code": "conflict", "message": "changed"}})
                return
            roots = request["params"]["roots"]
            assign(roots, [100])
            tree.write_text(json.dumps(roots))
        self.reply({"result": {"rev": rev(roots), "roots": roots}})

    def reply(self, data):
        self.wfile.write(json.dumps({"id": 1, **data}).encode() + b"\n")


def serve(home, profile):
    directory = root / home / ".cache" / "chrome-bookmark-edit"
    directory.mkdir(parents=True, exist_ok=True)
    server = socketserver.ThreadingUnixStreamServer(str(directory / f"{profile}.sock"), Handler)
    server.daemon_threads = True
    server.profile = profile
    (root / f"tree-{profile}.json").write_text(json.dumps(TREE))
    threading.Thread(target=server.serve_forever, daemon=True).start()


serve("home", "alice@example.com")
serve("home", "alan@example.com")
serve("solo", "solo@example.com")
serve("partly", "alan@example.com")
state = root / "partly" / ("Library/Application Support/Google/Chrome" if sys.platform == "darwin" else ".config/google-chrome")
state.mkdir(parents=True)
profiles = {"Default": {"user_name": "alan@example.com"}, "Profile 1": {"user_name": "alice@example.com"}}
(state / "Local State").write_text(json.dumps({"profile": {"info_cache": profiles}}))
serve("exact", "bob@example.co")
serve("exact", "bob@example.com")
dead = socket.socket(socket.AF_UNIX)
dead.bind(str(root / "home" / ".cache" / "chrome-bookmark-edit" / "dead@example.com.sock"))
dead.close()
(root / "ready").write_text("ok")
threading.Event().wait()
PY

driver="${tmproot}/driver.lua"
cat >"${driver}" <<'LUA'
vim.opt.rtp:prepend(vim.env.cb_conf)
vim.cmd("syntax on")
local notes = {}
vim.notify = function(msg, level)
  notes[#notes + 1] = { msg = msg, level = level }
end
local confirms, answer = {}, 1
vim.fn.confirm = function(msg, _, default)
  confirms[#confirms + 1] = { msg = msg, default = default }
  return answer
end
local M = require("features.chrome_bookmarks")

local tmp = vim.env.cb_tmp
local alice = "alice@example.com"
local out = {}
local function put(k, v)
  out[#out + 1] = k .. "=" .. tostring(v):gsub("\n", "\\n"):gsub("\t", "\\t")
  vim.fn.writefile(out, vim.env.cb_out)
end
local function lines()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end
local function text()
  return table.concat(lines(), "\n")
end
local function lnum(part)
  for i, line in ipairs(lines()) do
    if line:find(part, 1, true) then
      return i
    end
  end
  error("no line: " .. part)
end
local function set(part, new)
  local i = lnum(part)
  vim.api.nvim_buf_set_lines(0, i - 1, i, false, type(new) == "table" and new or { new })
end
local function delete(part)
  set(part, {})
end
local function add_after(part, new)
  local i = lnum(part)
  vim.api.nvim_buf_set_lines(0, i, i, false, new)
end
local function last()
  return notes[#notes] or { msg = "" }
end
local function errored(part)
  return last().level == vim.log.levels.ERROR and last().msg:find(part or "", 1, true) ~= nil
end
local function requests(method)
  local path = tmp .. "/requests.jsonl"
  if not vim.uv.fs_stat(path) then
    return {}
  end
  local all = vim.tbl_map(vim.json.decode, vim.fn.readfile(path))
  return vim.tbl_filter(function(r)
    return r.method == method
  end, all)
end
local function sent()
  local all = requests("apply")
  return all[#all].params.roots
end
local function mode(value)
  vim.fn.writefile({ value }, tmp .. "/mode", "b")
end
local function reload()
  mode("")
  vim.fn.writefile(vim.fn.readfile(tmp .. "/tree.orig", "b"), tmp .. "/tree-" .. alice .. ".json", "b")
  vim.cmd("edit!")
end
local function backups()
  return vim.fn.glob(vim.fn.stdpath("state") .. "/chrome-bookmarks/" .. alice .. "/*.html", false, true)
end
local function shape(nodes)
  return table.concat(
    vim.tbl_map(function(n)
      local head = (n.id and "" or "+") .. n.title
      if n.children then
        return head .. "/(" .. shape(n.children) .. ")"
      end
      return head .. "|" .. n.url
    end, nodes),
    ","
  )
end
local function find(nodes, pred)
  for _, n in ipairs(nodes) do
    if pred(n) then
      return n
    end
    local found = n.children and find(n.children, pred)
    if found then
      return found
    end
  end
end
local function by_id(id)
  return find(sent(), function(n)
    return n.id == id
  end)
end
local function count(pred)
  local found = 0
  find(sent(), function(n)
    found = found + (pred(n) and 1 or 0)
  end)
  return found
end

local home, solo = tmp .. "/home", tmp .. "/solo"
vim.env.CHROME_PROFILE = nil

vim.env.HOME = tmp .. "/nobody"
vim.cmd("ChromeBookmarks")
put("none_live", errored("接続できる Chrome がありません") and errored("install.sh"))

vim.env.HOME = solo
vim.cmd("ChromeBookmarks")
put("solo_name", vim.api.nvim_buf_get_name(0))
vim.cmd("enew!")

vim.env.HOME = tmp .. "/exact"
vim.cmd("ChromeBookmarks bob@example.co")
put("exact_name", vim.api.nvim_buf_get_name(0))
vim.cmd("enew!")

vim.env.HOME = tmp .. "/partly"
vim.cmd("ChromeBookmarks al")
put("prefix_not_running", errored("alan@example.com") and vim.api.nvim_buf_get_name(0) == "")
vim.cmd("ChromeBookmarks ala")
put("prefix_running", vim.api.nvim_buf_get_name(0))
vim.cmd("enew!")

vim.env.HOME = home
local offered
local select = vim.ui.select
vim.ui.select = function(items, _, on_choice)
  offered = table.concat(items, ",")
  on_choice(items[1])
end
vim.cmd("ChromeBookmarks")
put("select_items", offered)
put("select_name", vim.api.nvim_buf_get_name(0))
vim.ui.select = select
vim.cmd("enew!")

vim.cmd("ChromeBookmarks zed")
put("prefix_none", errored("alan@example.com, alice@example.com") and vim.api.nvim_buf_get_name(0) == "")
vim.cmd("ChromeBookmarks al")
put("prefix_many", errored("alan@example.com, alice@example.com") and vim.api.nvim_buf_get_name(0) == "")
vim.env.CHROME_PROFILE = "alan"
vim.cmd("ChromeBookmarks")
put("env_name", vim.api.nvim_buf_get_name(0))
vim.cmd("enew!")
vim.o.modeline = true
vim.o.cindent, vim.o.smartindent, vim.o.autoindent = true, true, false
vim.cmd("ChromeBookmarks ali")
put("arg_name", vim.api.nvim_buf_get_name(0))
vim.fn.writefile(vim.fn.readfile(tmp .. "/tree-" .. alice .. ".json", "b"), tmp .. "/tree.orig", "b")
local alice_buf = vim.api.nvim_get_current_buf()

put("open_text", text())
put("open_state", table.concat({ vim.bo.buftype, vim.bo.filetype, tostring(vim.bo.swapfile), tostring(vim.bo.modified) }, " "))
put("modeline", vim.bo.textwidth)
vim.cmd("normal! 3Go# new")
put("indent", "[" .. lines()[4] .. "]")
vim.cmd("normal! 2Go# new")
put("indent_folder", "[" .. lines()[3] .. "]")
vim.cmd("normal! GOhttps://a.example/")
put("indent_above", "[" .. lines()[#lines() - 1] .. "]")
vim.cmd("edit!")
put("window", table.concat({ vim.wo.conceallevel, vim.wo.concealcursor, vim.wo.foldmethod, vim.fn.foldclosed(2) }, " "))
put("conceal", vim.fn.synconcealed(2, 3)[1] == 1 and vim.fn.synconcealed(2, 7)[1] == 0)
local function syn(line, part)
  local i = lnum(line)
  return vim.fn.synIDattr(vim.fn.synID(i, lines()[i]:find(part, 1, true), 1), "name")
end
put("url_syntax", syn("/34 ", "https") .. "," .. syn("/35 ", "https") .. "," .. syn("/37 ", "javascript") .. "," .. syn("/34 ", "Wiki"))
vim.cmd("enew")
put("window_other", table.concat({ vim.wo.conceallevel, vim.wo.concealcursor, vim.wo.foldmethod }, " "))
vim.cmd("buffer " .. alice_buf)
put("window_back", vim.wo.conceallevel)
vim.cmd("silent! undo")
put("open_undo", lines()[1])

vim.cmd("write")
put("same", #requests("apply") .. " " .. tostring(vim.bo.modified))
add_after("/1 ", { "", "   " })
vim.cmd("write")
put("blank", #requests("apply") .. " " .. tostring(vim.bo.modified))

reload()
set("/34 ", "    /34 Wiki renamed    https://wiki.example.com/")
set("/36 ", "  /36 two  spaces     https://odd.example/new")
set("/38 ", "  /38 esc https://esc.example/changed")
add_after("/2 ", {
  "  New/",
  "    spaced title    https://a.example/",
  "    single https://b.example/",
  "    https://bare.example/",
  "    tabbed\tmailto:a@b.example",
  "    let    javascript:void 0; alert(2)",
  "    javascript:alert( 3 )",
  "    two  words    data:text/plain,x",
  "    Sub/",
  "  /999 unknown    about:blank",
})
vim.api.nvim_win_set_cursor(0, { lnum("    single "), 4 })
vim.cmd("write")
put("edit_renamed", by_id("34").title .. "|" .. by_id("34").url)
put("edit_url_odd", "[" .. by_id("36").title .. "]" .. by_id("36").url)
put("edit_single", by_id("38").title .. "|" .. by_id("38").url)
put("edit_untouched", "[" .. by_id("37").url .. "][" .. by_id("35").title .. "]")
put("edit_new", shape(sent()[2].children))
put("edit_saved", not vim.bo.modified and last().msg:find("保存しました") ~= nil)
put("edit_ids", text():match("\n  /%d+ New/\n    /%d+ spaced title    https://a%.example/") ~= nil)
put("edit_cursor", vim.trim(vim.api.nvim_get_current_line()):gsub("^/%d+ ", ""))

reload()
put("odd_base", text():find("/36 two  spaces     https://odd.example/", 1, true) ~= nil)
add_after("/40 ", { "    moved below", "" })
delete("moved below")
local moved = lines()[lnum("/36 ")]
delete("/36 ")
add_after("/40 ", { "  " .. moved })
local wiki = lines()[lnum("/34 ")]
delete("/34 ")
add_after("/35 ", { wiki })
vim.cmd("write")
put("move_odd", "[" .. sent()[2].children[1].children[1].title .. "]")
put("reorder", shape(sent()[1].children[1].children))

reload()
add_after("/40 ", { lines()[lnum("/34 ")] })
vim.cmd("write")
put("copy_other", by_id("12").children[1].id .. " " .. count(function(n)
  return n.title == "Wiki"
end) .. " " .. tostring(sent()[2].children[1].children[1].id))

reload()
add_after("/1 ", { lines()[lnum("/34 ")]:sub(3) })
vim.cmd("write")
put("copy_first", tostring(sent()[1].children[1].id) .. " " .. sent()[1].children[2].children[1].id)

reload()
add_after("/34 ", { "    /34 Wiki copy    https://wiki.example.com/" })
vim.cmd("write")
put("copy_same_parent", shape(by_id("12").children):gsub("https://", ""))
put("copy_same_parent_id", by_id("34").title)

reload()
local work = vim.api.nvim_buf_get_lines(0, lnum("/12 ") - 1, lnum("/35 "), false)
add_after("/40 ", work)
vim.cmd("write")
put("copy_folder", shape(sent()[2].children))
put("copy_folder_original", by_id("12") ~= nil and by_id("34") ~= nil and by_id("12").children[1].id)

reload()
add_after("/12 ", { "    /34 Copy    https://copy.example/" })
vim.cmd("write")
put("copy_edited_above", by_id("34").title .. "|" .. by_id("34").url)

local function seed(from, to)
  reload()
  local tree = table.concat(vim.fn.readfile(tmp .. "/tree.orig"), "")
  local at, stop = tree:find(from, 1, true)
  vim.fn.writefile({ tree:sub(1, at - 1) .. to .. tree:sub(stop + 1) }, tmp .. "/tree-" .. alice .. ".json", "b")
  vim.cmd("edit!")
end
seed("https://wiki.example.com/", "tel:0312345678")
set("/34 ", "    /34 Office    tel:0312345678")
vim.cmd("write")
put("rename_tel", by_id("34").title .. "|" .. by_id("34").url)
seed("https://wiki.example.com/", "foo:bar/")
set("/34 ", "    /34 Custom    foo:bar/")
vim.cmd("write")
put("rename_unknown_scheme", by_id("34").title .. "|" .. by_id("34").url)
seed('"Wiki"', '"Bank    https://other.example/?"')
set("/34 ", "    /34 MyBank    https://other.example/?    https://wiki.example.com/")
vim.cmd("write")
put("rename_url_in_title", by_id("34").title .. "|" .. by_id("34").url)
seed('"Empty"', '""')
delete("/40 ")
vim.cmd("write")
put("delete_untitled_folder", by_id("40") == nil and confirms[#confirms].msg:find("無題のフォルダ", 1, true) ~= nil)

reload()
add_after("/40 ", { "    Data: Science/" })
vim.cmd("write")
put("folder_like_scheme", shape(by_id("40").children))

reload()
add_after("/40 ", { "    First    https://first.example/" })
vim.cmd("write")
vim.cmd("silent! undo")
put("save_undo", text():match("/%d+ First") ~= nil)
set(" First ", (lines()[lnum(" First ")]:gsub("First", "Second")))
vim.cmd("write")
put("save_twice", shape(by_id("40").children) .. " " .. tostring(vim.bo.modified))

reload()
vim.api.nvim_win_set_cursor(0, { lnum("/34 "), 0 })
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
put("cursor_after_id", vim.api.nvim_get_current_line():sub(vim.fn.col(".")))
vim.cmd("normal Inew ")
put("insert_after_id", vim.api.nvim_get_current_line())
vim.api.nvim_win_set_cursor(0, { lnum("/34 "), 0 })
vim.cmd("normal! Ox")
vim.cmd("normal Iy")
put("insert_without_id", vim.api.nvim_get_current_line())

local function rejects(key, edit, at, message)
  reload()
  local before = #requests("apply")
  edit()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local want = type(at) == "function" and at() or lnum(at)
  vim.cmd("write")
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local ok = errored(want .. " 行目: ") and errored(message) and row == want
  ok = ok and vim.bo.modified and #requests("apply") == before
  put(key, ok or (last().msg .. " row=" .. row .. " want=" .. want))
end
rejects("err_odd", function()
  set("/34 ", "   /34 Wiki    https://wiki.example.com/")
end, "/34 ", "字下げは半角空白 2 個単位")
rejects("err_tab", function()
  set("/34 ", "\t\t/34 Wiki    https://wiki.example.com/")
end, "/34 ", "字下げは半角空白 2 個単位")
rejects("err_jump", function()
  set("/34 ", "      /34 Wiki    https://wiki.example.com/")
end, "/34 ", "2 段以上")
rejects("err_child", function()
  add_after("/36 ", { "    x    https://x.example/" })
end, "x.example", "ブックマークの下")
rejects("err_unreadable", function()
  add_after("/36 ", { "  just words" })
end, "just words", "読めない行")
rejects("err_to_bookmark", function()
  set("/40 ", "  /40 Empty    https://e.example/")
end, "/40 ", "入れ替えられません")
rejects("err_to_folder", function()
  set("/36 ", "  /36 now folder/")
end, "/36 ", "入れ替えられません")
rejects("err_root_renamed", function()
  set("/2 ", "/2 Renamed/")
end, "/2 ", "最上位")
rejects("err_root_added", function()
  add_after("/40 ", { "New root/" })
end, "New root", "最上位")
rejects("err_root_removed", function()
  delete("/2 ")
end, function()
  return #lines()
end, "最上位")
rejects("err_root_reordered", function()
  local other = vim.api.nvim_buf_get_lines(0, lnum("/2 ") - 1, -1, false)
  vim.api.nvim_buf_set_lines(0, lnum("/2 ") - 1, -1, false, {})
  vim.api.nvim_buf_set_lines(0, 0, 0, false, other)
end, "/2 ", "最上位")

reload()
local before, kept = #requests("apply"), #backups()
answer = 2
delete("/34 ")
delete("/35 ")
delete("/12 ")
vim.cmd("write")
put("confirm_no", vim.bo.modified and #requests("apply") == before and #backups() == kept)
put("confirm_default", confirms[#confirms].default)
put("confirm_msg", confirms[#confirms].msg)
answer = 1
vim.cmd("write")
put("confirm_yes", not vim.bo.modified and #requests("apply") == before + 1 and by_id("12") == nil)

reload()
vim.api.nvim_buf_set_lines(0, lnum("/40 "), -1, false, {
  "    1/", "    2/", "    3/", "    4/", "    5/", "    6/", "    7/", "    8/", "    9/", "    10/", "    11/",
})
vim.cmd("write")
answer = 2
local from = lnum("/40 ")
vim.api.nvim_buf_set_lines(0, from, -1, false, {})
vim.cmd("write")
local msg = confirms[#confirms].msg
put("confirm_many", msg:find("11 件", 1, true) ~= nil and msg:find("\n  10\n  ...", 1, true) ~= nil and not msg:find("\n  11\n", 1, true))
answer = 1

reload()
local dir = vim.fn.stdpath("state") .. "/chrome-bookmarks/" .. alice
for _, path in ipairs(backups()) do
  vim.fn.delete(path)
end
for i = 1, 60 do
  vim.fn.writefile({}, ("%s/20000101-0000%02d.html"):format(dir, i))
end
set("/34 ", "    /34 W    https://wiki.example.com/")
vim.cmd("write")
local files = backups()
table.sort(files)
put("backup_count", #files)
put("backup_oldest", vim.fs.basename(files[1]))
put("backup_name", vim.fs.basename(files[#files]):match("^%d%d%d%d%d%d%d%d%-%d%d%d%d%d%d[%-%d]*%.html$") ~= nil)
put("backup_body", table.concat(vim.fn.readfile(files[#files]), "\n"))

reload()
local state = vim.env.XDG_STATE_HOME
vim.fn.writefile({}, tmp .. "/not-a-dir")
vim.env.XDG_STATE_HOME = tmp .. "/not-a-dir"
before = #requests("apply")
set("/34 ", "    /34 W    https://wiki.example.com/")
vim.cmd("write")
put("backup_fail", errored("backup を書けない") and vim.bo.modified and #requests("apply") == before)
vim.env.XDG_STATE_HOME = state

reload()
set("/34 ", "    /34 mine    https://wiki.example.com/")
vim.fn.writefile({ (table.concat(vim.fn.readfile(tmp .. "/tree.orig"), ""):gsub("Wiki", "theirs")) }, tmp .. "/tree-" .. alice .. ".json", "b")
vim.cmd("write")
put("conflict", errored(":w <ファイル名>") and errored(":e!") and vim.bo.modified and text():find("mine") ~= nil)
vim.cmd("edit!")
put("conflict_reload", text():find("theirs") ~= nil and not vim.bo.modified)
vim.cmd("silent! undo")
put("reload_undo", text():find("theirs") ~= nil)

reload()
mode("invalid")
set("/34 ", "    /34 x    https://wiki.example.com/")
vim.cmd("write")
put("invalid", errored("fake invalid") and vim.bo.modified)
mode("")
vim.cmd("write")
put("invalid_retry", not vim.bo.modified)

local function uncertain(key, value)
  reload()
  mode(value)
  set("/34 ", "    /34 x    https://wiki.example.com/")
  vim.cmd("write")
  local first = errored("結果が分かりません") and errored(":e!") and vim.bo.modified
  mode("")
  local sent_before = #requests("apply")
  vim.cmd("write")
  put(key, first and errored(":e!") and vim.bo.modified and #requests("apply") == sent_before)
  vim.cmd("edit!")
  set("/34 ", "    /34 y    https://wiki.example.com/")
  vim.cmd("write")
  put(key .. "_reload", not vim.bo.modified)
end
uncertain("partial", "partial")
M.config.timeout_ms = 500
uncertain("timeout", "hang")
M.config.timeout_ms = 30000

reload()
set("/34 ", "    /34 aside    https://wiki.example.com/")
before = #requests("apply")
vim.cmd("write " .. tmp .. "/aside.txt")
put("write_other", vim.fn.readfile(tmp .. "/aside.txt")[3] .. " " .. tostring(vim.bo.modified) .. " " .. #requests("apply") - before)
vim.cmd("silent! write! chrome-bookmarks://carol@example.com")
put("write_alias", errored("別のプロファイル") and #requests("apply") == before)
vim.cmd("file chrome-bookmarks://carol@example.com")
vim.cmd("silent! write!")
put("rename_profile", errored(":e!") and vim.bo.modified and #requests("apply") == before)
vim.cmd("silent file chrome-bookmarks://" .. alice)
reload()
vim.cmd("saveas " .. tmp .. "/saved.txt")
add_after("/1 ", { "plain" })
vim.cmd("write")
put("saveas", vim.fn.readfile(tmp .. "/saved.txt")[2] .. " " .. tostring(vim.bo.modified) .. " " .. #requests("apply") - before)

vim.cmd("enew!")
vim.cmd("edit chrome-bookmarks://dead@example.com")
put("dead", errored("接続できません") and not vim.bo.modifiable)
before = #requests("apply")
vim.cmd("silent! write!")
put("dead_write", errored(":e!") and #requests("apply") == before)

vim.cmd("qa!")
LUA

main() {
  set -euo pipefail

  python3 "${tmproot}/server.py" "${tmproot}" &
  server_pid=$!
  local i
  for ((i = 0; i < 100; i++)); do
    [[ -s ${tmproot}/ready ]] && break
    sleep 0.05
  done

  PATH="${conf}/../../../bin:${PATH}" HOME="${tmproot}/home" XDG_STATE_HOME="${tmproot}/state" cb_conf="${conf}" cb_tmp="${tmproot}" cb_out="${probe}" \
    timeout 60 nvim --headless --clean -l "${driver}" >"${tmproot}/nvim.log" 2>&1 || cat "${tmproot}/nvim.log"

  check '接続できる Chrome が無ければ、確認先を出す' 'true' none_live
  check '接続中が 1 つなら、そのまま開く' 'chrome-bookmarks://solo@example.com' solo_name
  check '完全に一致する名前は、他の名前の前方でもそのまま開く' 'chrome-bookmarks://bob@example.co' exact_name
  check '複数なら、接続中だけを選ばせる' 'alan@example.com,alice@example.com' select_items
  check '選んだプロファイルを開く' 'chrome-bookmarks://alan@example.com' select_name
  check '前方一致が 0 件なら、接続中を並べてエラー' 'true' prefix_none
  check '前方一致が複数なら、接続中を並べてエラー' 'true' prefix_many
  check '起動していないプロファイルとも前方が重なれば、開かずにエラー' 'true' prefix_not_running
  check '前方が 1 つに決まれば開く' 'chrome-bookmarks://alan@example.com' prefix_running
  check '引数が無ければ CHROME_PROFILE を使う' 'chrome-bookmarks://alan@example.com' env_name
  check '引数は CHROME_PROFILE より優先する' 'chrome-bookmarks://alice@example.com' arg_name
  check '開くと、木を字下げで出す' \
    '/1 Bookmarks bar/\n  /12 Work/\n    /34 Wiki    https://wiki.example.com/\n    /35 https://no-title.example/\n  /36 two  spaces     https://odd.example/\n  /37 let    javascript:void 0; alert(1)\n  /38 <a & "b">    https://esc.example/?a=1&b=2\n  /39 vim: set tw=33 :    https://modeline.example/\n/2 Other bookmarks/\n  /40 Empty/' \
    open_text
  check 'acwrite で swapfile 無し、未変更で開く' 'acwrite chromebookmarks false false' open_state
  check '題名の modeline は、option を変えない' '0' modeline
  check '行を足すと、前の行と同じ字下げになる' '[    # new]' indent
  check 'フォルダの下に行を足すと、1 段深い字下げになる' '[    # new]' indent_folder
  check 'フォルダの直下の行の上に足すと、1 段深い字下げになる' '[  https://a.example/]' indent_above
  check 'id を隠し、indent の fold を開いて出す' '2 nvic indent -1' window
  check '隠すのは id だけ' 'true' conceal
  check 'URL だけを薄く出す' 'chromeBookmarksUrl,chromeBookmarksUrl,chromeBookmarksUrl,' url_syntax
  check '別の buffer を出すと、window の設定を戻す' '0  manual' window_other
  check '戻ると、また id を隠す' '2' window_back
  check '読み込みは undo できない' '/1 Bookmarks bar/' open_undo
  check '変えずに :w しても、送らない' '0 false' same
  check '空行を足しただけでは、送らない' '0 false' blank
  check '題名を変えて送る' 'Wiki renamed|https://wiki.example.com/' edit_renamed
  check '空白を含む題名の行は、URL の前で分ける' '[two  spaces]https://odd.example/new' edit_url_odd
  check '空白 1 個で区切った行も読む' 'esc|https://esc.example/changed' edit_single
  check '変えていない行は、元の値のまま' '[javascript:void 0; alert(1)][]' edit_untouched
  check '新しい行の各形式を読む' \
    '+New/(+spaced title|https://a.example/,+single|https://b.example/,+|https://bare.example/,+tabbed|mailto:a@b.example,+let|javascript:void 0; alert(2),+|javascript:alert( 3 ),+two  words|data:text/plain,x,+Sub/()),+unknown|about:blank,Empty/()' \
    edit_new
  check '成功すると、未変更になる' 'true' edit_saved
  check '成功すると、新しい id で描き直す' 'true' edit_ids
  check '描き直しても、cursor の行は変わらない' 'single    https://b.example/' edit_cursor
  check '末尾に空白のある題名を描く' 'true' odd_base
  check '行を移しても、元の題名を保つ' '[two  spaces ]' move_odd
  check 'フォルダ内の並べ替えを送る' '|https://no-title.example/,Wiki|https://wiki.example.com/' reorder
  check '貼り付けた行は、元の親にある方を本人にする' '34 2 nil' copy_other
  check '貼り付けが先にあっても、元の親にある方を本人にする' 'nil 34' copy_first
  check '同じ親に 2 行あれば、先の行を本人にする' 'Wiki|wiki.example.com/,+Wiki copy|wiki.example.com/,|no-title.example/' \
    copy_same_parent
  check '同じ親の本人は、先の行' 'Wiki' copy_same_parent_id
  check '複製したフォルダは、中身ごと新規' \
    'Empty/(),+Work/(+Wiki|https://wiki.example.com/,+|https://no-title.example/)' copy_folder
  check '複製した上の行を変えても、変えていない行を本人にする' 'Wiki|https://wiki.example.com/' copy_edited_above
  check '一覧に無い scheme の bookmark も改名できる' 'Office|tel:0312345678' rename_tel
  check '知らない scheme で / で終わる URL でも改名できる' 'Custom|foo:bar/' rename_unknown_scheme
  check '題名の中の URL を、リンク先と取り違えない' \
    'MyBank    https://other.example/?|https://wiki.example.com/' rename_url_in_title
  check '題名の無いフォルダを消せる' 'true' delete_untitled_folder
  check 'scheme に似た名前のフォルダは、フォルダのまま送る' '+Data: Science/()' folder_like_scheme
  check '保存した後の undo で、振られた id は消えない' 'true' save_undo
  check '続けて 2 回保存できる' 'Second|https://first.example/ false' save_twice
  check 'cursor は、隠れた id の後ろへ移る' 'Wiki    https://wiki.example.com/' cursor_after_id
  check 'I は、隠れた id の後ろに入れる' '    /34 new Wiki    https://wiki.example.com/' insert_after_id
  check 'id の無い行の I は、字下げの後ろに入れる' '    yx' insert_without_id
  check '複製しても、元の中身は本人のまま' '34' copy_folder_original
  check '字下げが奇数' 'true' err_odd
  check '字下げが tab' 'true' err_tab
  check '字下げの飛び' 'true' err_jump
  check 'ブックマークの下の行' 'true' err_child
  check '読めない行' 'true' err_unreadable
  check 'フォルダをブックマークに' 'true' err_to_bookmark
  check 'ブックマークをフォルダに' 'true' err_to_folder
  check '最上位の題名の変更' 'true' err_root_renamed
  check '最上位の追加' 'true' err_root_added
  check '最上位の削除' 'true' err_root_removed
  check '最上位の並べ替え' 'true' err_root_reordered
  check '削除を断ると、送らず backup も書かない' 'true' confirm_no
  check '削除の確認は、既定が No' '2' confirm_default
  check '削除の確認は、中身も数えて題名を並べる' \
    '次を含む 3 件を削除します\n  Work\n  Wiki\n  https://no-title.example/\n保存しますか?' confirm_msg
  check '削除を認めると送る' 'true' confirm_yes
  check '削除の一覧は、10 件で打ち切って総数を出す' 'true' confirm_many
  check 'backup は新しい 50 件を残す' '50' backup_count
  check 'backup は古い物から消す' '20000101-000012.html' backup_oldest
  check 'backup の名前は日時' 'true' backup_name
  check 'backup は、反映前の内容の Netscape 形式' \
    '<!DOCTYPE NETSCAPE-Bookmark-file-1>\n<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">\n<TITLE>Bookmarks</TITLE>\n<H1>Bookmarks</H1>\n<DL><p>\n    <DT><H3 ADD_DATE="1700000000" PERSONAL_TOOLBAR_FOLDER="true">Bookmarks bar</H3>\n    <DL><p>\n        <DT><H3 ADD_DATE="1700000000">Work</H3>\n        <DL><p>\n            <DT><A HREF="https://wiki.example.com/" ADD_DATE="1700000000">Wiki</A>\n            <DT><A HREF="https://no-title.example/" ADD_DATE="1700000000"></A>\n        </DL><p>\n        <DT><A HREF="https://odd.example/" ADD_DATE="1700000000">two  spaces </A>\n        <DT><A HREF="javascript:void 0; alert(1)" ADD_DATE="1700000000">let</A>\n        <DT><A HREF="https://esc.example/?a=1&amp;b=2" ADD_DATE="1700000000">&lt;a &amp; &quot;b&quot;&gt;</A>\n        <DT><A HREF="https://modeline.example/" ADD_DATE="1700000000">vim: set tw=33 :</A>\n    </DL><p>\n    <DT><H3 ADD_DATE="1700000000">Other bookmarks</H3>\n    <DL><p>\n        <DT><H3 ADD_DATE="1700000000">Empty</H3>\n        <DL><p>\n        </DL><p>\n    </DL><p>\n</DL><p>' \
    backup_body
  check 'backup を書けなければ、送らない' 'true' backup_fail
  check 'Chrome 側が変わっていれば、退避と読み直しを案内する' 'true' conflict
  check ':e! で Chrome の内容を読み直す' 'true' conflict_reload
  check ':e! の読み直しは undo できない' 'true' reload_undo
  check '適用前のエラーは、出して編集を残す' 'true' invalid
  check '適用前のエラーの後は、そのまま保存し直せる' 'true' invalid_retry
  check '一部だけ適用されたら、:e! まで保存を断る' 'true' partial
  check '一部適用の後も、:e! で保存できる' 'true' partial_reload
  check '応答が無ければ、:e! まで保存を断る' 'true' timeout
  check '応答が無かった後も、:e! で保存できる' 'true' timeout_reload
  check ':w <別のファイル> は、ただのファイルを書く' '    /34 aside    https://wiki.example.com/ true 0' write_other
  check '別のプロファイルの名前には書かない' 'true' write_alias
  check '別のプロファイルの名前に変えた buffer は、反映しない' 'true' rename_profile
  check ':saveas した後の :w は、ただのファイルを書く' 'plain false 0' saveas
  check '接続できないプロファイルは、編集させない' 'true' dead
  check '開けなかった buffer は、:w! でも送らない' 'true' dead_write

  echo
  echo "pass=${pass} fail=${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
