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


def ids(nodes):
    for node in nodes:
        yield int(node.get("id", 0))
        yield from ids(node.get("children", []))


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
            assign(roots, [max([100, *ids(roots)])])
            tree.write_text(json.dumps(roots))
        if request["method"] == "open" and mode == "invalid":
            self.reply({"error": {"code": mode, "message": f"fake {mode}"}})
            return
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
vim.cmd("syntax on")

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
local BAR, WORK, OTHER, EMPTY = "1", "12", "2", "40"
local function name(folder)
  return "chrome-bookmarks://" .. alice .. (folder and "/" .. folder or "")
end
local function go(folder)
  vim.cmd("edit " .. name(folder))
end
local function close_all()
  vim.cmd("enew!")
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.startswith(vim.api.nvim_buf_get_name(buf), "chrome-bookmarks://") then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end
end
local function restore()
  mode("")
  vim.fn.writefile(vim.fn.readfile(tmp .. "/tree.orig", "b"), tmp .. "/tree-" .. alice .. ".json", "b")
end
local function fresh(folder)
  close_all()
  restore()
  go(folder)
end
local function press(keys)
  vim.cmd("normal " .. vim.keycode(keys))
end
local function at(part)
  vim.api.nvim_win_set_cursor(0, { lnum(part), 0 })
end
local function take(part)
  local line = lines()[lnum(part)]
  delete(part)
  return line
end
local function put_lines(new)
  vim.api.nvim_buf_set_lines(0, 0, 0, false, new)
end
local function buf_name()
  return vim.api.nvim_buf_get_name(0)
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

vim.env.CHROME_USER_DATA_DIR = nil
vim.env.XDG_CONFIG_HOME = nil
local copied
local function copy(new)
  copied = table.concat(new, "\n")
end
local function paste()
  return { copied or "" }
end
vim.g.clipboard = { name = "fake", copy = { ["+"] = copy, ["*"] = copy }, paste = { ["+"] = paste, ["*"] = paste } }
local extension = vim.uv.fs_realpath(vim.env.cb_conf .. "/../../../extension/bookmark-edit")
local function manifest_of(dir)
  local path = dir .. "/NativeMessagingHosts/dot.bookmark_edit.json"
  return vim.uv.fs_stat(path) and vim.json.decode(table.concat(vim.fn.readfile(path), "\n")).path
end
local chrome_dir = vim.fn.has("mac") == 1 and "/Library/Application Support/Google/Chrome" or "/.config/google-chrome"
local nobody = tmp .. "/nobody"

vim.env.HOME = nobody
answer = 2
vim.cmd("ChromeBookmarks")
put("setup_no", errored("登録していない") and manifest_of(nobody .. chrome_dir) == nil and copied == nil)
answer = 1
vim.cmd("ChromeBookmarks")
put("setup_yes", confirms[#confirms].msg:find(extension .. "/host.py", 1, true) ~= nil and manifest_of(nobody .. chrome_dir) == extension .. "/host.py")
put("none_live", errored("接続できる Chrome がありません") and errored("chrome://extensions") and errored(extension) and copied == extension)
local asked_setup = #confirms
vim.cmd("ChromeBookmarks")
put("setup_once", #confirms == asked_setup and errored("chrome://extensions"))
vim.fn.writefile({ '{"path": "/moved/host.py"}' }, nobody .. chrome_dir .. "/NativeMessagingHosts/dot.bookmark_edit.json")
vim.cmd("ChromeBookmarks")
put("setup_moved", #confirms == asked_setup + 1 and manifest_of(nobody .. chrome_dir) == extension .. "/host.py")
vim.env.XDG_CONFIG_HOME = tmp .. "/xdg"
vim.cmd("ChromeBookmarks")
vim.cmd("ChromeBookmarks")
put("setup_xdg", #confirms == asked_setup + (vim.fn.has("mac") == 1 and 1 or 2))
vim.env.XDG_CONFIG_HOME = nil
vim.fn.writefile({}, tmp .. "/blocked")
vim.env.CHROME_USER_DATA_DIR = tmp .. "/blocked"
vim.cmd("ChromeBookmarks")
put("setup_failed", errored("登録に失敗しました: "))
vim.env.CHROME_USER_DATA_DIR = nil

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
vim.fn.writefile({
  "function! fzf#wrap(spec)",
  "  return a:spec",
  "endfunction",
  "function! fzf#run(spec)",
  "  let g:fzf_source = a:spec.source",
  "  call a:spec.sink(a:spec.source[1])",
  "endfunction",
}, tmp .. "/fzf.vim")
vim.cmd("source " .. tmp .. "/fzf.vim")
vim.cmd("ChromeBookmarks")
put("fzf", table.concat(vim.g.fzf_source, ",") .. " " .. vim.api.nvim_buf_get_name(0))
vim.cmd("delfunction fzf#run")
vim.cmd("enew!")

copied = nil
vim.cmd("ChromeBookmarks zed")
put("prefix_none", errored("alan@example.com, alice@example.com") and errored("chrome://extensions") and copied == extension and vim.api.nvim_buf_get_name(0) == "")
vim.cmd("ChromeBookmarks al")
put("prefix_many", errored("alan@example.com, alice@example.com") and vim.api.nvim_buf_get_name(0) == "")
vim.o.modeline = true
vim.o.cindent, vim.o.smartindent, vim.o.autoindent = true, true, true
vim.o.formatoptions = "tcroqlj"
vim.o.textwidth = 40
vim.cmd("ChromeBookmarks ali")
put("arg_name", buf_name())
vim.fn.writefile(vim.fn.readfile(tmp .. "/tree-" .. alice .. ".json", "b"), tmp .. "/tree.orig", "b")
local mark = lines()[1]:match("@%x+ ")
local function plain()
  return (text():gsub(mark, " "))
end
local function row(id, body)
  return "/" .. id .. mark .. body
end

put("top_text", plain())
put("top_locked", vim.bo.modifiable)
put("top_state", table.concat({ vim.bo.buftype, vim.bo.filetype, tostring(vim.bo.swapfile), tostring(vim.bo.modified) }, " "))
press("-")
put("top_up", buf_name() == name())
press("<CR>")
put("enter_name", buf_name() == name(BAR))
put("bar_text", plain())
put("bar_modeline", vim.bo.textwidth)
local function winbar()
  return vim.api.nvim_eval_statusline(vim.wo.winbar, { winid = 0, use_winbar = true }).str
end
at("Work/")
press("<CR>")
put("winbar", winbar())
put("work_text", plain())
put("window", table.concat({ vim.wo.conceallevel, vim.wo.concealcursor, tostring(vim.wo.foldenable) }, " "))
put("conceal", vim.fn.synconcealed(1, #mark)[1] == 1 and vim.fn.synconcealed(1, #("/34" .. mark) + 1)[1] == 0)
local function syn(line, part)
  local i = lnum(line)
  return vim.fn.synIDattr(vim.fn.synID(i, lines()[i]:find(part, 1, true), 1), "name")
end
put("url_syntax", syn("Wiki", "https") .. "," .. syn("no-title", "https") .. "," .. syn("Wiki", "Wiki"))
at("no-title")
press("-")
put("up_name", buf_name() == name(BAR))
put("up_cursor", vim.api.nvim_get_current_line():sub(vim.fn.col(".")))
put("folder_syntax", syn("Work/", "Work") .. "," .. syn("two  spaces", "two") .. "," .. syn("let", "javascript"))
vim.cmd("enew")
put("window_other", table.concat({ vim.wo.conceallevel, vim.wo.concealcursor, tostring(vim.wo.foldenable), "[" .. vim.wo.winbar .. "]" }, " "))
go(BAR)
put("window_back", vim.wo.conceallevel)
vim.cmd("silent! undo")
put("open_undo", lines()[1] == row("12", "Work/"))

at("esc.example")
press("<CR>")
local opened = requests("open")
put("open_page", opened[#opened].params.url)
add_after("two  spaces", { "New    https://unsaved.example/" })
at("unsaved")
press("<CR>")
opened = requests("open")
put("open_unsaved", opened[#opened].params.url)
mode("invalid")
press("<CR>")
put("open_failed", errored("fake invalid"))
mode("")
set("unsaved", "New folder/")
press("<CR>")
put("enter_unsaved", last().msg:find(":w で保存すると開けます", 1, true) ~= nil and buf_name() == name(BAR))

fresh(BAR)
at("modeline.example")
press("oa long title that passes the text width    https://a.example/")
put("open_line", vim.api.nvim_get_current_line())

fresh(BAR)
vim.cmd("write")
put("same", #requests("apply") .. " " .. tostring(vim.bo.modified))
add_after("Work/", { "", "   " })
vim.cmd("write")
put("blank", #requests("apply") .. " " .. tostring(vim.bo.modified))

fresh(WORK)
set("Wiki", row("34", "Wiki renamed    https://wiki.example.com/"))
go(BAR)
set("two  spaces", row("36", "two  spaces     https://odd.example/new"))
set("esc.example", row("38", "esc https://esc.example/changed"))
go(OTHER)
put_lines({
  "New/",
  "spaced title    https://a.example/",
  "single https://b.example/",
  "https://bare.example/",
  "tabbed\tmailto:a@b.example",
  "let    javascript:void 0; alert(2)",
  "  javascript:alert( 3 )",
  "two  words    data:text/plain,x",
  "Data: Science/",
  "2024 plans/",
  "/2025 plans/",
  "unknown    about:blank",
})
at("single ")
local count_before = #requests("apply")
vim.cmd("write")
put("edit_once", #requests("apply") - count_before)
put("edit_renamed", by_id("34").title .. "|" .. by_id("34").url)
put("edit_url_odd", "[" .. by_id("36").title .. "]" .. by_id("36").url)
put("edit_single", by_id("38").title .. "|" .. by_id("38").url)
put("edit_untouched", "[" .. by_id("37").url .. "][" .. by_id("35").title .. "]")
put("edit_new", shape(sent()[2].children))
put("edit_saved", #vim.fn.getbufinfo({ bufmodified = 1 }) == 0 and last().msg:find("保存しました") ~= nil)
put("edit_ids", lines()[1]:match("^/%d+@%x+ New/$") ~= nil)
put("edit_cursor", vim.api.nvim_get_current_line():gsub("^/%d+@%x+ ", ""))
at("New/")
press("<CR>")
put_lines({ "Inner    https://inner.example/" })
vim.cmd("write")
put("new_folder_content", shape(sent()[2].children[1].children))

fresh(WORK)
at("Wiki")
press("dd")
press("p")
vim.cmd("write")
put("reorder", shape(by_id(WORK).children))
put("reorder_msg", confirms[#confirms].msg)
put("reorder_default", confirms[#confirms].default)

fresh(WORK)
at("Wiki")
press("dd")
go(EMPTY)
press("P")
vim.cmd("write")
put("move", shape(by_id(EMPTY).children) .. " " .. shape(by_id(WORK).children) .. " " .. by_id(EMPTY).children[1].id)
put("move_msg", confirms[#confirms].msg)
put("move_other_view", vim.api.nvim_buf_line_count(vim.fn.bufnr(name(WORK))))

fresh(BAR)
at("Work/")
press("dd")
go(EMPTY)
press("P")
vim.cmd("write")
put("move_folder", shape(sent()[2].children) .. " " .. by_id(EMPTY).children[1].id .. " " .. by_id(WORK).children[1].id)
put("move_folder_msg", confirms[#confirms].msg)
at("Work/")
press("<CR>")
press("-")
put("move_folder_up", buf_name() == name(EMPTY))

fresh(WORK)
set("Wiki", row("34", "Edited    https://wiki.example.com/"))
go(BAR)
local work = take("Work/")
go(EMPTY)
put_lines({ work })
vim.cmd("write")
put("move_edited_folder", shape(by_id(EMPTY).children))

fresh(WORK)
local wiki = lines()[lnum("Wiki")]
go(EMPTY)
put_lines({ wiki })
vim.cmd("write")
put("copy", by_id(WORK).children[1].id .. " " .. tostring(by_id(EMPTY).children[1].id) .. " " .. by_id(EMPTY).children[1].title)

local before
fresh(WORK)
wiki = lines()[lnum("Wiki")]
go(BAR)
put_lines({ wiki })
vim.cmd("write")
put("copy_first", tostring(sent()[1].children[1].id) .. " " .. by_id(WORK).children[1].id)

fresh(BAR)
work = lines()[lnum("Work/")]
put_lines({ work })
at("Work/")
press("<CR>")
put("enter_original", buf_name() == name(WORK))
go(BAR)
vim.fn.cursor(2, 1)
press("<CR>")
put("enter_copied", last().msg:find("複製したフォルダ", 1, true) ~= nil and buf_name() == name(BAR))

fresh(OTHER)
local empty = lines()[1]
go(BAR)
odd = take("two  spaces")
put_lines({ empty })
go(EMPTY)
put_lines({ odd })
vim.cmd("write")
put("copy_folder_with_moved", tostring(sent()[1].children[1].children[1].id) .. " " .. by_id(EMPTY).children[1].id)

fresh(BAR)
work = lines()[lnum("Work/")]
add_after("Work/", { work })
vim.cmd("write")
put("copy_folder_twice", shape(sent()[1].children):match("^Work/%b(),%+Work/%b(),") ~= nil)

fresh()
local root = lines()[2]
go(WORK)
put_lines({ root })
go(EMPTY)
put_lines({ row("12", "Work/") })
before = #requests("apply")
vim.cmd("write")
put("copy_root", errored("自身の中") and #requests("apply") == before)

fresh(WORK)
add_after("Wiki", { row("34", "Wiki copy    https://wiki.example.com/") })
vim.cmd("write")
put("copy_same_folder", shape(by_id(WORK).children):gsub("https://", ""))

fresh(WORK)
put_lines({ row("34", "Copy    https://copy.example/") })
vim.cmd("write")
put("copy_edited_above", by_id("34").title .. "|" .. by_id("34").url)

fresh(BAR)
local copied = lines()[lnum("Work/")]
go(EMPTY)
put_lines({ copied })
vim.cmd("write")
put("copy_folder", shape(by_id(EMPTY).children) .. " " .. by_id(WORK).children[1].id)

fresh(BAR)
local odd = take("two  spaces")
go(EMPTY)
put_lines({ odd })
vim.cmd("write")
put("move_odd", "[" .. by_id(EMPTY).children[1].title .. "]")

local function seed(from, to, folder)
  fresh()
  close_all()
  local tree = table.concat(vim.fn.readfile(tmp .. "/tree.orig"), "")
  local start, stop = tree:find(from, 1, true)
  vim.fn.writefile({ tree:sub(1, start - 1) .. to .. tree:sub(stop + 1) }, tmp .. "/tree-" .. alice .. ".json", "b")
  go(folder)
end
seed("https://wiki.example.com/", "tel:0312345678", WORK)
set("Wiki", row("34", "Office    tel:0312345678"))
vim.cmd("write")
put("rename_tel", by_id("34").title .. "|" .. by_id("34").url)
seed("https://wiki.example.com/", "foo:bar/", WORK)
set("Wiki", row("34", "Custom    foo:bar/"))
vim.cmd("write")
put("rename_unknown_scheme", by_id("34").title .. "|" .. by_id("34").url)
seed('"Wiki"', '"Bank    https://other.example/?"', WORK)
set("Bank", row("34", "MyBank    https://other.example/?    https://wiki.example.com/"))
vim.cmd("write")
put("rename_url_in_title", by_id("34").title .. "|" .. by_id("34").url)
seed('"Empty"', '""', OTHER)
delete("/40@")
vim.cmd("write")
put("delete_untitled_folder", by_id("40") == nil and confirms[#confirms].msg:find("無題のフォルダ", 1, true) ~= nil)
seed('"Work"', '"100% a/b"', WORK)
put("winbar_odd", winbar())
go(BAR)
at("100%")
press("<CR>")
put("slash_title", buf_name() == name(WORK))

fresh(EMPTY)
put_lines({ "First    https://first.example/" })
vim.cmd("write")
vim.cmd("silent! undo")
put("save_undo", text():match("^/%d+@%x+ First") ~= nil)
set("First", (lines()[lnum("First")]:gsub("First", "Second")))
vim.cmd("write")
put("save_twice", shape(by_id("40").children) .. " " .. tostring(vim.bo.modified))

fresh(WORK)
at("Wiki")
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
put("cursor_after_id", vim.api.nvim_get_current_line():sub(vim.fn.col(".")))
press("Inew ")
put("insert_after_id", vim.api.nvim_get_current_line() == row("34", "new Wiki    https://wiki.example.com/"))
press("ccX    https://x.example/")
put("change_keeps_id", vim.api.nvim_get_current_line() == row("34", "X    https://x.example/"))
press("3ccY    https://y.example/")
put("change_with_count", vim.api.nvim_get_current_line() == row("34", "Y    https://y.example/"))
press("2Iz")
put("insert_with_count", vim.api.nvim_get_current_line() == row("34", "zY    https://y.example/"))
vim.cmd("normal! Ox")
press("Iy")
put("insert_without_id", vim.api.nvim_get_current_line())
press("SZ")
put("change_without_id", vim.api.nvim_get_current_line())

local function rejects(key, folder, edit, at_line, message)
  fresh(folder)
  before = #requests("apply")
  edit()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local want = lnum(at_line)
  vim.cmd("write")
  local row_now = vim.api.nvim_win_get_cursor(0)[1]
  local ok = errored(want .. " 行目: ") and errored(message) and row_now == want
  ok = ok and vim.bo.modified and #requests("apply") == before
  put(key, ok or (last().msg .. " row=" .. row_now .. " want=" .. want))
end
rejects("err_unreadable", BAR, function()
  add_after("two  spaces", { "just words" })
end, "just words", "読めない行")
rejects("err_joined", WORK, function()
  press("J")
end, "Wiki", "つながっています")
rejects("err_to_bookmark", OTHER, function()
  put_lines({ "https://a.example/" })
  set("Empty/", row("40", "Empty    https://e.example/"))
end, "Empty", "入れ替えられません")
rejects("err_to_folder", BAR, function()
  set("two  spaces", row("36", "now folder/"))
end, "now folder", "入れ替えられません")
rejects("err_inside_itself", WORK, function()
  add_after("Wiki", { row("12", "Work/") })
end, "Work/", "自身の中")
rejects("err_unknown_folder", WORK, function()
  add_after("Wiki", { row("999", "Gone/") })
end, "Gone/", "中身が分かりません")
rejects("err_other_profile_folder", WORK, function()
  add_after("Wiki", { "/12@0000 Work/" })
end, "@0000", "中身が分かりません")

local function change_in_chrome()
  vim.fn.writefile({ (table.concat(vim.fn.readfile(tmp .. "/tree.orig"), ""):gsub("Wiki", "theirs")) }, tmp .. "/tree-" .. alice .. ".json", "b")
end
local function rejects_lost(key, edit)
  local before_edit, asked_before = #requests("apply"), #confirms
  edit()
  vim.cmd("write")
  put(key, errored("消えるフォルダの中") and #requests("apply") == before_edit and #confirms == asked_before)
end
fresh(BAR)
rejects_lost("lost_moved_into_itself", function()
  local line = take("Work/")
  go(WORK)
  put_lines({ line })
end)
fresh(BAR)
rejects_lost("lost_added_line", function()
  go(WORK)
  put_lines({ "https://added.example/" })
  go(BAR)
  delete("Work/")
end)
fresh(WORK)
local all = lines()
vim.api.nvim_buf_set_lines(0, 0, -1, false, {})
go(BAR)
delete("Work/")
add_after("two  spaces", all)
vim.cmd("write")
put("empty_then_delete", by_id("12") == nil and by_id("34") ~= nil and by_id("35") ~= nil)

fresh(WORK)
put_lines({ "https://discarded.example/" })
go(BAR)
vim.cmd("bdelete! " .. vim.fn.bufnr(name(WORK)))
set("two  spaces", row("36", "kept    https://odd.example/"))
vim.cmd("write")
put("bdelete", shape(by_id(WORK).children) .. " " .. by_id("36").title)
set("kept", row("36", "again    https://odd.example/"))
change_in_chrome()
local asked_count = #confirms
go(WORK)
put("bdelete_reopen", #confirms == asked_count and vim.api.nvim_buf_line_count(0) == 2)

fresh(WORK)
go(BAR)
vim.cmd("bunload! " .. vim.fn.bufnr(name(WORK)))
set("two  spaces", row("36", "kept    https://odd.example/"))
vim.cmd("write")
put("bunload", shape(by_id(WORK).children))

fresh(WORK)
put_lines({ "/34@0000 Theirs    https://theirs.example/" })
vim.cmd("write")
put("other_profile_bookmark", shape(by_id(WORK).children):gsub("https://", ""))

fresh(WORK)
add_after("Wiki", { "just words" })
go(EMPTY)
before = #requests("apply")
vim.cmd("write")
local reported = errored("Bookmarks bar/Work の 2 行目: ")
vim.wait(1000, function()
  return buf_name() == name(WORK)
end)
put("err_other_view", reported and buf_name() == name(WORK) and vim.fn.line(".") == 2 and #requests("apply") == before)

fresh(BAR)
local kept = #backups()
before = #requests("apply")
answer = 2
delete("Work/")
vim.cmd("write")
put("confirm_no", vim.bo.modified and #requests("apply") == before and #backups() == kept)
put("confirm_default", confirms[#confirms].default)
put("confirm_msg", confirms[#confirms].msg)
answer = 1
vim.cmd("write")
put("confirm_yes", not vim.bo.modified and #requests("apply") == before + 1 and by_id("12") == nil)

fresh(WORK)
go(BAR)
delete("Work/")
vim.cmd("vsplit " .. name(WORK))
vim.cmd("write")
vim.wait(1000, function()
  return vim.fn.bufexists(name(WORK)) == 0
end)
put("deleted_view", vim.fn.bufexists(name(WORK)) .. " " .. tostring(buf_name() == name()) .. " " .. vim.fn.winnr("$"))
vim.cmd("only")

fresh(BAR)
set("Work/", row("12", "Job/"))
set("esc.example", row("38", "esc    https://esc.example/changed"))
add_after("Job/", { "Added    https://added.example/" })
vim.cmd("write")
put("confirm_edits", confirms[#confirms].msg)

fresh(EMPTY)
put_lines({ "1/", "2/", "3/", "4/", "5/", "6/", "7/", "8/", "9/", "10/", "11/" })
vim.cmd("write")
answer = 2
vim.api.nvim_buf_set_lines(0, 0, -1, false, {})
vim.cmd("write")
local msg = confirms[#confirms].msg
put("confirm_many", msg:find("11 件", 1, true) ~= nil and msg:find("/10/\n  ...", 1, true) ~= nil and not msg:find("/11/", 1, true))
answer = 1

fresh(WORK)
local dir = vim.fn.stdpath("state") .. "/chrome-bookmarks/" .. alice
for _, path in ipairs(backups()) do
  vim.fn.delete(path)
end
for i = 1, 60 do
  vim.fn.writefile({}, ("%s/20000101-0000%02d.html"):format(dir, i))
end
set("Wiki", row("34", "W    https://wiki.example.com/"))
vim.cmd("write")
local files = backups()
table.sort(files)
put("backup_count", #files)
put("backup_oldest", vim.fs.basename(files[1]))
put("backup_name", vim.fs.basename(files[#files]):match("^%d%d%d%d%d%d%d%d%-%d%d%d%d%d%d[%-%d]*%.html$") ~= nil)
put("backup_body", table.concat(vim.fn.readfile(files[#files]), "\n"))

fresh(WORK)
local state = vim.env.XDG_STATE_HOME
vim.fn.writefile({}, tmp .. "/not-a-dir")
vim.env.XDG_STATE_HOME = tmp .. "/not-a-dir"
before = #requests("apply")
set("Wiki", row("34", "W    https://wiki.example.com/"))
vim.cmd("write")
put("backup_fail", errored("backup を書けない") and vim.bo.modified and #requests("apply") == before)
vim.env.XDG_STATE_HOME = state

fresh(EMPTY)
put_lines({ "https://pending.example/" })
go(WORK)
set("Wiki", row("34", "mine    https://wiki.example.com/"))
change_in_chrome()
vim.cmd("write")
put("conflict", errored(":w <ファイル名>") and errored(":e!") and vim.bo.modified and text():find("mine") ~= nil)
answer = 2
vim.cmd("edit!")
put("reload_kept", text():find("Wiki", 1, true) ~= nil and vim.bo[vim.fn.bufnr(name(EMPTY))].modified and confirms[#confirms].default == 2)
answer = 1
vim.cmd("edit!")
put("conflict_reload", text():find("theirs") ~= nil and #vim.fn.getbufinfo({ bufmodified = 1 }) == 0)
vim.cmd("silent! undo")
put("reload_undo", text():find("theirs") ~= nil)

fresh(EMPTY)
put_lines({ "https://pending.example/" })
go(WORK)
set("Wiki", row("34", "mine    https://wiki.example.com/"))
local asked = #confirms
vim.cmd("edit!")
put("reload_one", text():find("Wiki", 1, true) ~= nil and vim.bo[vim.fn.bufnr(name(EMPTY))].modified and #confirms == asked)

fresh(WORK)
change_in_chrome()
vim.cmd("ChromeBookmarks ali")
go(WORK)
put("reopen_fresh", text():find("theirs") ~= nil)
set("theirs", row("34", "mine    https://wiki.example.com/"))
restore()
vim.cmd("ChromeBookmarks ali")
go(WORK)
put("reopen_keeps_edits", text():find("mine") ~= nil and vim.bo.modified)

fresh(WORK)
mode("invalid")
set("Wiki", row("34", "x    https://wiki.example.com/"))
vim.cmd("write")
put("invalid", errored("fake invalid") and vim.bo.modified)
mode("")
vim.cmd("write")
put("invalid_retry", not vim.bo.modified)

local function uncertain(key, value)
  fresh(WORK)
  mode(value)
  set("Wiki", row("34", "x    https://wiki.example.com/"))
  vim.cmd("write")
  local first = errored("結果が分かりません") and errored(":e!") and vim.bo.modified
  mode("")
  local sent_before = #requests("apply")
  vim.cmd("write")
  put(key, first and errored(":e!") and vim.bo.modified and #requests("apply") == sent_before)
  vim.cmd("edit!")
  set("Wiki", row("34", "y    https://wiki.example.com/"))
  vim.cmd("write")
  put(key .. "_reload", not vim.bo.modified)
end
uncertain("partial", "partial")
M.config.timeout_ms = 500
uncertain("timeout", "hang")
M.config.timeout_ms = 30000

fresh(WORK)
set("Wiki", row("34", "aside    https://wiki.example.com/"))
before = #requests("apply")
vim.cmd("write " .. tmp .. "/aside.txt")
put("write_other", tostring(vim.fn.readfile(tmp .. "/aside.txt")[1] == lines()[1]) .. " " .. tostring(vim.bo.modified) .. " " .. #requests("apply") - before)
vim.cmd("silent! write! chrome-bookmarks://carol@example.com")
put("write_alias", errored("別のプロファイル") and #requests("apply") == before)
vim.cmd("file chrome-bookmarks://carol@example.com")
vim.cmd("silent! write!")
put("rename_profile", errored(":e!") and vim.bo.modified and #requests("apply") == before)
fresh(WORK)
vim.cmd("saveas " .. tmp .. "/saved.txt")
put_lines({ "plain" })
vim.cmd("write")
put("saveas", vim.fn.readfile(tmp .. "/saved.txt")[1] .. " " .. tostring(vim.bo.modified) .. " " .. #requests("apply") - before)

fresh()
vim.cmd("silent! edit chrome-bookmarks://" .. alice .. "/999")
put("missing_folder", errored("フォルダがありません") and not vim.bo.modifiable)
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

  check '登録を断ると、登録もコピーもしない' 'true' setup_no
  check '登録を認めると、この repo の host.py を登録する' 'true' setup_yes
  check '接続できる Chrome が無ければ、拡張の読み込み方を出してパスをコピーする' 'true' none_live
  check '登録済みなら、もう聞かない' 'true' setup_once
  check '別の場所の host.py が登録されていれば、登録し直す' 'true' setup_moved
  check '登録の有無を、install.sh が書く場所で調べる' 'true' setup_xdg
  check '登録に失敗したら、理由を出す' 'true' setup_failed
  check '接続中が 1 つなら、そのまま開く' 'chrome-bookmarks://solo@example.com' solo_name
  check '完全に一致する名前は、他の名前の前方でもそのまま開く' 'chrome-bookmarks://bob@example.co' exact_name
  check '複数なら、接続中だけを選ばせる' 'alan@example.com,alice@example.com' select_items
  check '選んだプロファイルを開く' 'chrome-bookmarks://alan@example.com' select_name
  check '前方一致が 0 件なら、接続中と拡張の読み込み方を出す' 'true' prefix_none
  check '前方一致が複数なら、接続中を並べてエラー' 'true' prefix_many
  check '起動していないプロファイルとも前方が重なれば、開かずにエラー' 'true' prefix_not_running
  check '前方が 1 つに決まれば開く' 'chrome-bookmarks://alan@example.com' prefix_running
  check '引数の前方が一致するプロファイルを開く' 'chrome-bookmarks://alice@example.com' arg_name
  check 'fzf があれば、fzf で選ばせる' 'alan@example.com,alice@example.com chrome-bookmarks://alice@example.com' fzf
  check '最初に、最上位のフォルダを出す' '/1 Bookmarks bar/\n/2 Other bookmarks/' top_text
  check '最上位は編集させない' 'false' top_locked
  check 'acwrite で swapfile 無し、未変更で開く' 'acwrite chromebookmarks false false' top_state
  check '最上位より上には行かない' 'true' top_up
  check 'フォルダの行の Enter で、中に入る' 'true' enter_name
  check 'フォルダの中身だけを、Chrome の順に出す' \
    '/12 Work/\n/36 two  spaces     https://odd.example/\n/37 let    javascript:void 0; alert(1)\n/38 <a & "b">    https://esc.example/?a=1&b=2\n/39 vim: set tw=33 :    https://modeline.example/' \
    bar_text
  check '題名の modeline は、option を変えない' '0' bar_modeline
  check '上に、開いている場所を出す' 'alice@example.com: Bookmarks bar/Work/' winbar
  check '入れ子のフォルダに入る' '/34 Wiki    https://wiki.example.com/\n/35 https://no-title.example/' work_text
  check 'id を隠して出す' '2 nvic false' window
  check '隠すのは id だけ' 'true' conceal
  check 'URL を薄く出す' 'chromeBookmarksUrl,chromeBookmarksUrl,' url_syntax
  check 'フォルダを色分けし、/ で終わる URL とは混ぜない' 'chromeBookmarksFolder,,chromeBookmarksUrl' folder_syntax
  check '- で上のフォルダに戻る' 'true' up_name
  check '戻ると、出てきたフォルダの行に cursor がある' 'Work/' up_cursor
  check '別の buffer を出すと、window の設定を戻す' '0  true []' window_other
  check '戻ると、また id を隠す' '2' window_back
  check '読み込みは undo できない' 'true' open_undo
  check 'ブックマークの行の Enter で、Chrome に開かせる' 'https://esc.example/?a=1&b=2' open_page
  check '保存していない行も、Chrome で開ける' 'https://unsaved.example/' open_unsaved
  check 'Chrome で開けなければ、理由を出す' 'true' open_failed
  check '保存していないフォルダに入ろうとすると、:w を案内する' 'true' enter_unsaved
  check 'o で足した行に、字下げ・コメント記号・改行を入れない' 'a long title that passes the text width    https://a.example/' open_line
  check '変えずに :w しても、送らない' '0 false' same
  check '空行を足しただけでは、送らない' '0 false' blank
  check '複数のフォルダの編集を、1 回で送る' '1' edit_once
  check '別のフォルダで変えた題名も送る' 'Wiki renamed|https://wiki.example.com/' edit_renamed
  check '空白を含む題名の行は、URL の前で分ける' '[two  spaces]https://odd.example/new' edit_url_odd
  check '空白 1 個で区切った行も読む' 'esc|https://esc.example/changed' edit_single
  check '変えていない行は、元の値のまま' '[javascript:void 0; alert(1)][]' edit_untouched
  check '新しい行の各形式を読む' \
    '+New/(),+spaced title|https://a.example/,+single|https://b.example/,+|https://bare.example/,+tabbed|mailto:a@b.example,+let|javascript:void 0; alert(2),+|javascript:alert( 3 ),+two  words|data:text/plain,x,+Data: Science/(),+2024 plans/(),+/2025 plans/(),+unknown|about:blank,Empty/()' \
    edit_new
  check '成功すると、全部のフォルダが未変更になる' 'true' edit_saved
  check '成功すると、新しい id で描き直す' 'true' edit_ids
  check '描き直しても、cursor の行は変わらない' 'single    https://b.example/' edit_cursor
  check '保存した新しいフォルダに入って、中身を足せる' '+Inner|https://inner.example/' new_folder_content
  check '行の順番が、並び順になる' '|https://no-title.example/,Wiki|https://wiki.example.com/' reorder
  check '並べ替えの確認' \
    'alice@example.com のブックマークを変更します\n並べ替え 1 件\n  Bookmarks bar/Work/\n保存しますか?' reorder_msg
  check '消す物が無い確認は、既定が Yes' '1' reorder_default
  check 'dd と p で、別のフォルダへ移す。id は変わらない' 'Wiki|https://wiki.example.com/ |https://no-title.example/ 34' move
  check '移動の確認' \
    'alice@example.com のブックマークを変更します\n移動 1 件\n  Bookmarks bar/Work/Wiki => Other bookmarks/Empty/\n保存しますか?' move_msg
  check '保存すると、元のフォルダの buffer も描き直す' '1' move_other_view
  check 'フォルダは、中身ごと移る' \
    'Empty/(Work/(Wiki|https://wiki.example.com/,|https://no-title.example/)) 12 34' move_folder
  check 'フォルダの移動は、中身を数えない' \
    'alice@example.com のブックマークを変更します\n移動 1 件\n  Bookmarks bar/Work/ => Other bookmarks/Empty/\n保存しますか?' move_folder_msg
  check '移したフォルダの - は、移した先に戻る' 'true' move_folder_up
  check '中を編集したフォルダも、編集ごと移る' 'Work/(Edited|https://wiki.example.com/,|https://no-title.example/)' move_edited_folder
  check '複製は新規で、元の id は残る' '34 nil Wiki' copy
  check '複製が先に並んでいても、元のフォルダの行を元の物にする' 'nil 34' copy_first
  check '複製したフォルダに入って、元のフォルダを編集させない' 'true' enter_copied
  check '複製があっても、元のフォルダには入れる' 'true' enter_original
  check '移した行を含むフォルダを複製しても、複製は id を取らない' 'nil 36' copy_folder_with_moved
  check '同じ場所に複製したフォルダを保存できる' 'true' copy_folder_twice
  check '最上位のフォルダも、自分の中へは複製できない' 'true' copy_root
  check '同じフォルダでの複製は、変えていない行を元の物にする' 'Wiki|wiki.example.com/,+Wiki copy|wiki.example.com/,|no-title.example/' \
    copy_same_folder
  check '複製した上の行を変えても、変えていない行を元の物にする' 'Wiki|https://wiki.example.com/' copy_edited_above
  check '複製したフォルダは、中身ごと新規' \
    '+Work/(+Wiki|https://wiki.example.com/,+|https://no-title.example/) 34' copy_folder
  check '行を移しても、元の題名を保つ' '[two  spaces ]' move_odd
  check '一覧に無い scheme の bookmark も改名できる' 'Office|tel:0312345678' rename_tel
  check '知らない scheme で / で終わる URL でも改名できる' 'Custom|foo:bar/' rename_unknown_scheme
  check '題名の中の URL を、リンク先と取り違えない' \
    'MyBank    https://other.example/?|https://wiki.example.com/' rename_url_in_title
  check '題名の無いフォルダを消せる' 'true' delete_untitled_folder
  check '題名の % と / を、そのまま出す' 'alice@example.com: Bookmarks bar/100% a/b/' winbar_odd
  check '題名に / があるフォルダにも入れる' 'true' slash_title
  check '保存した後の undo で、振られた id は消えない' 'true' save_undo
  check '続けて 2 回保存できる' 'Second|https://first.example/ false' save_twice
  check 'cursor は、隠れた id の後ろへ移る' 'Wiki    https://wiki.example.com/' cursor_after_id
  check 'I は、隠れた id の後ろに入れる' 'true' insert_after_id
  check 'cc は、隠れた id を残す' 'true' change_keeps_id
  check '回数を付けた cc でも、URL の末尾を壊さない' 'true' change_with_count
  check '回数を付けた I でも、id の後ろに 1 回だけ入れる' 'true' insert_with_count
  check 'id の無い行の I は、行頭に入れる' 'yx' insert_without_id
  check 'id の無い行の S は、行を書き直す' 'Z' change_without_id
  check '読めない行' 'true' err_unreadable
  check 'J でつないだ行は、隠れた目印ごと保存しない' 'true' err_joined
  check 'フォルダをブックマークに' 'true' err_to_bookmark
  check 'ブックマークをフォルダに' 'true' err_to_folder
  check 'フォルダを自分の中に' 'true' err_inside_itself
  check '中身の分からないフォルダは、空で作らない' 'true' err_unknown_folder
  check '別のプロファイルのフォルダは、同じ id のフォルダと取り違えない' 'true' err_other_profile_folder
  check 'フォルダを自分の中へ移すと、削除にせずエラーにする' 'true' lost_moved_into_itself
  check '消すフォルダに足した行があれば、捨てずにエラーにする' 'true' lost_added_line
  check '中身を移してから、空のフォルダを消せる' 'true' empty_then_delete
  check ':bdelete! したフォルダの編集は捨て、中身は残す' 'Wiki|https://wiki.example.com/,|https://no-title.example/ kept' bdelete
  check ':bdelete したフォルダを開き直しても、他の編集を捨てるか聞かない' 'true' bdelete_reopen
  check ':bunload したフォルダも、中身を残す' 'Wiki|https://wiki.example.com/,|https://no-title.example/' bunload
  check '別のプロファイルのブックマークは、同じ id でも新規' \
    '+Theirs|theirs.example/,Wiki|wiki.example.com/,|no-title.example/' other_profile_bookmark
  check '別のフォルダの誤りは、場所を出してそこへ移る' 'true' err_other_view
  check '確認を断ると、送らず backup も書かない' 'true' confirm_no
  check '消す物がある確認は、既定が No' '2' confirm_default
  check '削除の確認は、中身も並べる' \
    'alice@example.com のブックマークを変更します\n削除 3 件\n  Bookmarks bar/Work/\n  Bookmarks bar/Work/Wiki\n  Bookmarks bar/Work/https://no-title.example/\n保存しますか?' confirm_msg
  check '確認を認めると送る' 'true' confirm_yes
  check '消したフォルダの buffer は閉じ、最上位を出す' '0 true 2' deleted_view
  check '追加と変更の確認' \
    'alice@example.com のブックマークを変更します\n追加 1 件\n  Bookmarks bar/Added\n変更 3 件\n  Bookmarks bar/Work/ => Job/\n  Bookmarks bar/<a & "b"> => esc\n  Bookmarks bar/esc: https://esc.example/?a=1&b=2 => https://esc.example/changed\n保存しますか?' \
    confirm_edits
  check '確認の一覧は、種類ごとに打ち切って総数を出す' 'true' confirm_many
  check 'backup は新しい 50 件を残す' '50' backup_count
  check 'backup は古い物から消す' '20000101-000012.html' backup_oldest
  check 'backup の名前は日時' 'true' backup_name
  check 'backup は、反映前の内容の Netscape 形式' \
    '<!DOCTYPE NETSCAPE-Bookmark-file-1>\n<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">\n<TITLE>Bookmarks</TITLE>\n<H1>Bookmarks</H1>\n<DL><p>\n    <DT><H3 ADD_DATE="1700000000" PERSONAL_TOOLBAR_FOLDER="true">Bookmarks bar</H3>\n    <DL><p>\n        <DT><H3 ADD_DATE="1700000000">Work</H3>\n        <DL><p>\n            <DT><A HREF="https://wiki.example.com/" ADD_DATE="1700000000">Wiki</A>\n            <DT><A HREF="https://no-title.example/" ADD_DATE="1700000000"></A>\n        </DL><p>\n        <DT><A HREF="https://odd.example/" ADD_DATE="1700000000">two  spaces </A>\n        <DT><A HREF="javascript:void 0; alert(1)" ADD_DATE="1700000000">let</A>\n        <DT><A HREF="https://esc.example/?a=1&amp;b=2" ADD_DATE="1700000000">&lt;a &amp; &quot;b&quot;&gt;</A>\n        <DT><A HREF="https://modeline.example/" ADD_DATE="1700000000">vim: set tw=33 :</A>\n    </DL><p>\n    <DT><H3 ADD_DATE="1700000000">Other bookmarks</H3>\n    <DL><p>\n        <DT><H3 ADD_DATE="1700000000">Empty</H3>\n        <DL><p>\n        </DL><p>\n    </DL><p>\n</DL><p>' \
    backup_body
  check 'backup を書けなければ、送らない' 'true' backup_fail
  check 'Chrome 側が変わっていれば、退避と読み直しを案内する' 'true' conflict
  check '読み直しで他のフォルダの編集を捨てる前に、確認する' 'true' reload_kept
  check ':e! で Chrome の内容を読み直す' 'true' conflict_reload
  check ':e! の読み直しは undo できない' 'true' reload_undo
  check 'Chrome 側が同じなら、:e! は開いているフォルダだけを戻す' 'true' reload_one
  check '編集が無ければ、:ChromeBookmarks で最新を読む' 'true' reopen_fresh
  check '編集があれば、:ChromeBookmarks で捨てない' 'true' reopen_keeps_edits
  check '適用前のエラーは、出して編集を残す' 'true' invalid
  check '適用前のエラーの後は、そのまま保存し直せる' 'true' invalid_retry
  check '一部だけ適用されたら、:e! まで保存を断る' 'true' partial
  check '一部適用の後も、:e! で保存できる' 'true' partial_reload
  check '応答が無ければ、:e! まで保存を断る' 'true' timeout
  check '応答が無かった後も、:e! で保存できる' 'true' timeout_reload
  check ':w <別のファイル> は、ただのファイルを書く' 'true true 0' write_other
  check '別のプロファイルの名前には書かない' 'true' write_alias
  check '別のプロファイルの名前に変えた buffer は、反映しない' 'true' rename_profile
  check ':saveas した後の :w は、ただのファイルを書く' 'plain false 0' saveas
  check '無いフォルダは、編集させない' 'true' missing_folder
  check '接続できないプロファイルは、編集させない' 'true' dead
  check '開けなかった buffer は、:w! でも送らない' 'true' dead_write

  echo
  echo "pass=${pass} fail=${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
