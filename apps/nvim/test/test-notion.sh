#!/usr/bin/env bash

# apps/nvim/nvim/lua/features/notion.lua の :Notion のテスト (実 nvim headless)。
# 偽の Notion API を手元に立て、本物の curl で叩かせる。
# driver が 1 回の起動で全場面を通し、結果を "名前=値" の行で probe に書く。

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
import json, re, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

pages, writes, reads = {}, [], [0]
race, lose = {}, []

def add(n, title, markdown, **extra):
    pid = "%032x" % n
    pages[pid] = {"title": title, "markdown": markdown, "extra": extra}

def page_object(pid):
    title = {"type": "title", "title": [{"plain_text": t} for t in pages[pid]["title"]]}
    return {"object": "page", "id": pid, "properties": {"状態": {"type": "status"}, "名前": title}}

def doc(pid):
    p = pages[pid]
    reads[0] += 1
    markdown = p["markdown"].replace("SIGNATURE", "sig=%d" % reads[0])
    return {"object": "page_markdown", "id": pid, "markdown": markdown, "truncated": False,
            "unknown_block_ids": [], **p["extra"]}

def error(status, code, message):
    return status, {"object": "error", "status": status, "code": code, "message": message}

def update(pid, body):
    p = pages[pid]
    warnings = []
    unsigned = lambda text: re.sub(r"sig=%d\b" % reads[0], "SIGNATURE", text)
    if body["type"] == "insert_content":
        assert body["insert_content"]["position"] == {"type": "end"}
        p["markdown"] = "\n".join(filter(None, [p["markdown"], body["insert_content"]["content"]]))
    if body["type"] == "update_content":
        for u in body["update_content"]["content_updates"]:
            u = {k: unsigned(v) for k, v in u.items()}
            if p["markdown"].count(u["old_str"]) != 1:
                return error(400, "validation_error", "old_str must match once")
            if "<page" in u["old_str"] and "<page" not in u["new_str"]:
                return error(400, "validation_error", "would delete child page")
            p["markdown"] = p["markdown"].replace(u["old_str"], u["new_str"])
    if "DROPPED" in p["markdown"]:
        p["markdown"] = "\n".join(l for l in p["markdown"].split("\n") if "DROPPED" not in l)
        warnings = [{"code": "indentation_mismatch", "message": "dropped"}]
    return 200, {**doc(pid), **({"warnings": warnings} if warnings else {})}

def handle(method, path, body, headers):
    if path == "/_writes":
        return 200, writes
    if path == "/_edit":
        pages[body["id"]].update(markdown=body["markdown"])
        return 200, {}
    if path == "/_edit_before_patch":
        race[body["id"]] = body["markdown"]
        return 200, {}
    if path == "/_lose_next_reply":
        lose.append(True)
        return 200, {}
    if headers["Authorization"] != 'Bearer to"k\\en' or headers["Notion-Version"] != "2026-12-01":
        return error(401, "unauthorized", "API token is invalid.")
    if path == "/databases/" + "d" * 32:
        return 200, {"object": "database", "data_sources": [{"id": "src", "name": "s"}]}
    if path == "/data_sources/src/query":
        ids = list(pages)
        start = int(body.get("start_cursor", 0))
        more = start + 2 < len(ids)
        return 200, {"object": "list", "results": [page_object(i) for i in ids[start:start + 2]],
                     "has_more": more, "next_cursor": str(start + 2) if more else None}
    m = re.fullmatch(r"/pages/(\w{32})(/markdown)?", path)
    if not m or m[1] not in pages:
        return error(404, "object_not_found", "Could not find page.")
    if method == "PATCH":
        writes.append(body)
        if m[1] in race:
            pages[m[1]]["markdown"] = race.pop(m[1])
        return update(m[1], body)
    return 200, doc(m[1]) if m[2] else page_object(m[1])

class Handler(BaseHTTPRequestHandler):
    def reply(self):
        size = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(size)) if size else None
        status, data = handle(self.command, self.path, body, self.headers)
        if self.command == "PATCH" and lose:
            lose.pop()
            self.close_connection = True
            return
        out = json.dumps(data).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    do_GET = do_POST = do_PATCH = reply

    def log_message(self, *args):
        pass

add(1, ["日本語", " /;#(題名)|&"], '# 見出し\n\n- a\n- a\n\n<callout>\n\t"囲み" \\*\n</callout>\n\n末尾')
add(2, ["空"], "")
add(3, ["部品"], "本文\n\n<unknown url=\"u\" alt=\"breadcrumb\" />", unknown_block_ids=["x"])
add(4, ["長い"], "本文", truncated=True)
add(5, ["子ページ"], '本文\n\n<page url="u">子</page>\n\n末尾')
add(7, ["modeline"], "本文\n\nvim: set tw=33 :")
add(6, ["画像"], "a\n![x](https://files.example/x.png?SIGNATURE)\nb")

server = HTTPServer(("127.0.0.1", 0), Handler)
with open(sys.argv[1], "w") as f:
    f.write(str(server.server_port))
server.serve_forever()
PY

driver="${tmproot}/driver.lua"
cat >"${driver}" <<'LUA'
vim.opt.rtp:prepend(vim.env.nt_conf)
local notes = {}
vim.notify = function(msg, level)
  notes[#notes + 1] = { msg = msg, level = level }
end
local M = require("features.notion")
M.config.url = vim.env.nt_url

local out = {}
local function put(k, v)
  out[#out + 1] = k .. "=" .. tostring(v):gsub("\n", "\\n"):gsub("\t", "\\t")
end
local function text()
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
end
local function server(path, body)
  local cmd = { "curl", "-sS", vim.env.nt_url .. path }
  if body then
    vim.list_extend(cmd, { "-d", vim.json.encode(body) })
  end
  return vim.json.decode(vim.system(cmd):wait().stdout)
end
local function writes()
  return server("/_writes")
end
local function last_update()
  local w = writes()
  return w[#w].update_content.content_updates[1]
end
local function errored()
  local note = notes[#notes]
  return note ~= nil and note.level == vim.log.levels.ERROR
end
local function id(n)
  return ("%032x"):format(n)
end

vim.env.NOTION_TOKEN = nil
vim.cmd("Notion " .. id(1))
put("no_token", errored() and not vim.bo.modifiable)

vim.env.NOTION_TOKEN = "wrong"
vim.cmd("edit!")
put("bad_token", errored() and not vim.bo.modifiable)
vim.cmd("silent! write!")
put("bad_token_writes", #writes())

vim.env.NOTION_TOKEN = 'to"k\\en'
vim.cmd("edit!")
put("open_text", text())
put("open_ft", vim.bo.filetype)
put("open_modified", vim.bo.modified)
vim.cmd("silent! undo")
put("open_undo", text() ~= "")

vim.cmd("write")
put("same_writes", #writes())

vim.fn.setline(1, "# 見出し2")
vim.cmd("write")
put("edit_old", last_update().old_str)
put("edit_new", last_update().new_str)
put("edit_modified", vim.bo.modified)

vim.fn.append(3, "- b")
vim.cmd("write")
put("insert_text", text())
put("insert_modified", vim.bo.modified)

vim.fn.setline(5, "- c")
vim.cmd("write")
put("repeat_old", last_update().old_str)
vim.fn.setline(5, "- a")
vim.cmd("write")

vim.cmd("4delete")
vim.cmd("write")
put("delete_error", errored())
vim.cmd("edit")
put("reload_text", text())

server("/_edit", { id = id(1), markdown = "他の人の編集" })
vim.fn.setline(1, "# 自分の編集")
local before = #writes()
vim.cmd("write")
put("conflict", errored() and vim.bo.modified and #writes() == before)
vim.cmd("edit!")
put("conflict_reload", text())

vim.cmd("Notion https://www.notion.so/ws/Title-" .. id(2) .. "?v=" .. id(9))
vim.fn.setline(1, "最初の行")
vim.cmd("write")
put("empty_type", writes()[#writes()].type)
vim.cmd("edit")
put("empty_text", text())

server("/_edit", { id = id(2), markdown = "" })
vim.cmd("edit")
vim.fn.setline(1, "自分")
server("/_edit_before_patch", { id = id(2), markdown = "他の人" })
vim.cmd("write")
put("empty_race", text())

vim.fn.append(vim.fn.line("$"), "追記")
server("/_lose_next_reply", {})
vim.cmd("write")
put("lost_modified", errored() and vim.bo.modified)
before = #writes()
vim.cmd("write")
put("lost_retry", errored() and #writes() == before)
vim.cmd("edit!")
put("lost_text", text())

vim.fn.append(vim.fn.line("$"), "DROPPED")
vim.cmd("write")
put("dropped", text():match("DROPPED$") ~= nil and vim.bo.modified and notes[#notes].level == vim.log.levels.WARN)
vim.cmd("silent! wq")
put("dropped_wq", text():match("DROPPED$") ~= nil)
vim.cmd("edit!")

vim.cmd("Notion " .. id(6))
vim.fn.setline(1, "A")
vim.cmd("write")
put("signed_sent", vim.split(last_update().new_str, "\n")[2] == vim.split(last_update().old_str, "\n")[2])
vim.fn.append(2, "c")
vim.cmd("write")
put("signed", (text():gsub("sig=%d+", "sig")))
put("signed_modified", vim.bo.modified)

vim.cmd("Notion https://www.notion.so/ws/" .. id(9) .. "?v=" .. id(8) .. "&p=" .. id(3) .. "&pm=s")
put("unknown", text():match("^本文") ~= nil and not vim.bo.modifiable)
vim.cmd("Notion " .. id(4))
put("truncated", not vim.bo.modifiable)

vim.cmd("Notion 00000000-0000-0000-0000-000000000005")
vim.cmd("3delete")
vim.cmd("write")
put("child", errored() and vim.bo.modified)
put("child_flag", writes()[#writes()].update_content.allow_deleting_content)

vim.cmd("enew!")
vim.o.modeline = true
vim.cmd("Notion " .. id(7))
put("modeline", vim.bo.textwidth)

vim.cmd("enew!")
vim.cmd("Notion foo")
put("bad_id", errored() and vim.api.nvim_buf_get_name(0) == "")

local spec
vim.cmd([[
function! FzfWrap(spec) abort
  return a:spec
endfunction
]])
rawset(vim.fn, "fzf#wrap", vim.fn.FzfWrap)
rawset(vim.fn, "fzf#run", function(s)
  spec = s
end)
vim.env.NOTION_DATABASE_ID = nil
vim.cmd("Notion")
put("no_db", errored() and spec == nil)
vim.env.NOTION_DATABASE_ID = "https://www.notion.so/ws/" .. ("d"):rep(32) .. "?v=" .. id(9)
vim.cmd("Notion")
local listing
vim.system({ "sh", "-c", spec.source }, {}, function(res)
  listing = res.stdout
end)
vim.wait(10000, function()
  return listing ~= nil
end, 5)
local listed = vim.split(listing or "", "\n", { trimempty = true })
put("list", #listed)
put("list_first", ((listed[1] or ""):gsub("\t", "|")))
spec.sink(listed[1])
put("pick_name", vim.api.nvim_buf_get_name(0))
put("pick_text", text())

vim.fn.writefile(out, vim.env.nt_out)
vim.cmd("qa!")
LUA

main() {
  set -euo pipefail

  python3 "${tmproot}/server.py" "${tmproot}/port" &
  server_pid=$!
  local i
  for ((i = 0; i < 100; i++)); do
    [[ -s ${tmproot}/port ]] && break
    sleep 0.05
  done

  mkdir "${tmproot}/bin"
  printf '#!/bin/sh\necho "$*" >>"%s"\nexec "%s" "$@"\n' "${tmproot}/argv" "$(command -v curl)" >"${tmproot}/bin/curl"
  chmod +x "${tmproot}/bin/curl"

  PATH="${tmproot}/bin:${PATH}" nt_conf="${conf}" nt_out="${probe}" nt_url="http://127.0.0.1:$(<"${tmproot}/port")" \
    timeout 60 nvim --headless --clean -l "${driver}" >"${tmproot}/nvim.log" 2>&1 || cat "${tmproot}/nvim.log"

  [[ -s ${tmproot}/argv ]] && echo "argv_token=$(grep -c 'Bearer\|to"k' "${tmproot}/argv")" >>"${probe}"

  check 'token が無ければ、エラーを出して編集させない' 'true' no_token
  check 'token が違えば、エラーを出して編集させない' 'true' bad_token
  check '開けなかった buffer は、:w! でも送らない' '0' bad_token_writes
  check '開くと、Markdown を buffer に出す' \
    '# 見出し\n\n- a\n- a\n\n<callout>\n\t"囲み" \*\n</callout>\n\n末尾' open_text
  check '開いた buffer の filetype は markdown' 'markdown' open_ft
  check '開いた直後は、未変更' 'false' open_modified
  check '開いた直後の undo で、中身は消えない' 'true' open_undo
  check '変えずに :w しても、送らない' '0' same_writes
  check '変えた行だけを送る (前)' '# 見出し' edit_old
  check '変えた行だけを送る (後)' '# 見出し2' edit_new
  check '保存すると、未変更になる' 'false' edit_modified
  check '同じ行が並ぶ所に足しても、保存できる' \
    '# 見出し2\n\n- a\n- b\n- a\n\n<callout>\n\t"囲み" \*\n</callout>\n\n末尾' insert_text
  check '同じ中身の行は、1 箇所に決まるまで前後の行を足して送る' '- b\n- a\n' repeat_old
  check '足した行の保存で、未変更になる' 'false' insert_modified
  check '行を消して保存できる' 'false' delete_error
  check '消した行だけが、Notion からも消える' \
    '# 見出し2\n\n- a\n- a\n\n<callout>\n\t"囲み" \*\n</callout>\n\n末尾' reload_text
  check 'Notion 側で更新されていれば、送らずにエラーを出す' 'true' conflict
  check ':e! で、Notion 側の中身を読み直す' '他の人の編集' conflict_reload
  check '空のページには、足すだけの要求を送る' 'insert_content' empty_type
  check '空のページに書いた中身が残る' '最初の行' empty_text
  check '空のページに送る直前に他の人が書いても、消さない' '他の人\n自分' empty_race
  check '応答が届かなければ、エラーを出して編集を残す' 'true' lost_modified
  check '応答が届かなかった保存をやり直しても、二重に送らない' 'true' lost_retry
  check '応答が届かなかった保存も、Notion には 1 回だけ入る' '他の人\n自分\n追記' lost_text
  check 'Notion が捨てた行は、警告を出して buffer に残す' 'true' dropped
  check 'Notion が捨てた行があれば、:wq で閉じない' 'true' dropped_wq
  check 'file の署名が変わっても、続けて保存できる' \
    'A\n![x](https://files.example/x.png?sig)\nc\nb' signed
  check 'file の署名が変わっても、未変更になる' 'false' signed_modified
  check '編集していない file の行は、取り直した署名で送る' 'true' signed_sent
  check 'token を curl の引数に載せない' '0' argv_token
  check '直せないブロックがあるページは、編集させない' 'true' unknown
  check '全文が取れないページは、編集させない' 'true' truncated
  check '子ページを消す保存は、API のエラーを出して編集を残す' 'true' child
  check '子ページの削除を許さない指定で送る' 'false' child_flag
  check '本文の modeline は、option を変えない' '0' modeline
  check 'ID でない引数は、エラーを出す' 'true' bad_id
  check 'DB の ID が無ければ、エラーを出す' 'true' no_db
  check '一覧は、続きの分も取る' '7' list
  check '一覧の行は、題名と ID' '日本語 /;#(題名)|&|00000000000000000000000000000001' list_first
  check '選ぶと、記号を除いた題名の付いた buffer で開く' \
    'notion://00000000000000000000000000000001/日本語_____題名___' pick_name
  check '選んだページの中身を出す' '他の人の編集' pick_text

  echo
  echo "pass=${pass} fail=${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
