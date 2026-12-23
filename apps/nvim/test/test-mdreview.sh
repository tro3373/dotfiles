#!/usr/bin/env bash

# apps/nvim/nvim/lua/features/mdreview.lua の :MdReviewToggle のテスト (実 nvim headless)。
# mdreview.lua だけを --clean な nvim に読み込み、M.transport を差し替えて API を呼ばない。
# driver が 1 回の起動で全場面を通し、結果を "名前=値" の行で probe に書く。

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
conf=$(cd "${script_dir}/../nvim" && pwd)

tmproot=$(mktemp -d)
trap 'rm -rf "${tmproot}"' EXIT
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

driver="${tmproot}/driver.lua"
cat >"${driver}" <<'LUA'
vim.opt.rtp:prepend(vim.env.mr_conf)
vim.notify = function() end
local M = require("features.mdreview")
M.config.debounce_ms = 10

local sent, reply = {}, nil
M.transport = function(body, cb)
  sent[#sent + 1] = vim.json.decode(body)
  reply = cb
end

local out = {}
local function put(k, v)
  out[#out + 1] = k .. "=" .. tostring(v):gsub("\n", "\\n")
end
local function wait(cond)
  vim.wait(2000, cond, 5)
end
local function response(items)
  return vim.json.encode({ choices = { { message = { content = vim.json.encode({ items = items }) } } } })
end
local ns = vim.api.nvim_get_namespaces().mdreview
local function diags(buf)
  local t = {}
  for _, d in ipairs(vim.diagnostic.get(buf, { namespace = ns })) do
    t[#t + 1] = ("%d:%s:%s"):format(d.lnum, vim.diagnostic.severity[d.severity], d.message)
  end
  return table.concat(t, ",")
end
local function pane_win(doc_win)
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if w ~= doc_win then
      return w
    end
  end
end
local function pane_lines(win, from)
  return table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), from, -1, false), "|")
end

vim.cmd.edit(vim.env.mr_doc)
local doc, doc_win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()

-- on
vim.cmd("MdReviewToggle")
wait(function()
  return #sent == 1
end)
put("on_sent", #sent)
put("on_model", sent[1] and sent[1].model == M.config.model)
put("on_content", sent[1] and sent[1].messages[2].content)
put("on_wins", #vim.api.nvim_tabpage_list_wins(0))
put("on_focus", vim.api.nvim_get_current_win() == doc_win)
local pwin = pane_win(doc_win)

-- 応答
reply(
  nil,
  response({
    { line = 2, kind = "error", msg = "x" },
    { line = 99, kind = "question", msg = "q" },
    { line = 1, kind = "bogus", msg = "b" },
  })
)
wait(function()
  return #vim.diagnostic.get(doc, { namespace = ns }) > 0
end)
put("reply_diags", diags(doc))
put("reply_pane", pane_lines(pwin, 2))

-- 変更の無い発火
vim.cmd("doautocmd InsertLeave")
vim.wait(100)
put("same_sent", #sent)

-- 変更後の発火とエラー応答
vim.api.nvim_buf_set_lines(doc, 1, 2, false, { "gamma" })
vim.cmd("doautocmd TextChanged")
wait(function()
  return #sent == 2
end)
put("edit_sent", #sent)
put("edit_content", sent[2] and sent[2].messages[2].content)
local stale = reply
reply("boom")
wait(function()
  return pane_lines(pwin, 0):find("boom") ~= nil
end)
put("err_status", pane_lines(pwin, 0):match("error: boom") ~= nil)
put("err_diags", diags(doc))

-- 後の request が出た後に届いた、前の request の応答
vim.api.nvim_buf_set_lines(doc, 1, 2, false, { "delta" })
vim.cmd("doautocmd TextChanged")
wait(function()
  return #sent == 3
end)
stale(nil, response({ { line = 1, kind = "suggest", msg = "stale" } }))
vim.wait(100)
put("stale_diags", diags(doc))

-- pane の <CR>
vim.api.nvim_set_current_win(pwin)
vim.api.nvim_win_set_cursor(pwin, { 4, 0 })
vim.cmd.normal({ args = { vim.keycode("<CR>") } })
put("jump", ("%s:%d"):format(vim.api.nvim_get_current_win() == doc_win, vim.api.nvim_win_get_cursor(0)[1]))

-- off
vim.cmd("MdReviewToggle")
put("off_diags", diags(doc))
put("off_wins", #vim.api.nvim_tabpage_list_wins(0))
vim.api.nvim_buf_set_lines(doc, 1, 2, false, { "epsilon" })
vim.cmd("doautocmd TextChanged")
vim.wait(100)
put("off_sent", #sent)

-- parse
put("parse_html", select(2, M.parse("<html>", 3)))
put("parse_api_error", select(2, M.parse('{"error":{"message":"rate limit"}}', 3)))
put("parse_bad_content", select(2, M.parse('{"choices":[{"message":{"content":"oops"}}]}', 3)))

vim.fn.writefile(out, vim.env.mr_out)
vim.cmd("qa!")
LUA

main() {
  set -euo pipefail

  local doc="${tmproot}/doc.md"
  printf '# title\nalpha\nbeta\n' >"${doc}"
  mr_conf="${conf}" mr_doc="${doc}" mr_out="${probe}" \
    nvim --headless --clean -l "${driver}" >"${tmproot}/nvim.log" 2>&1 || cat "${tmproot}/nvim.log"

  check 'on にすると、すぐに 1 回送る' '1' on_sent
  check '設定した model で送る' 'true' on_model
  check '本文の各行に行番号を付けて送る' '1: # title\n2: alpha\n3: beta' on_content
  check 'on にすると、pane が 1 つ開く' '2' on_wins
  check 'pane を開いても、focus は文書に残る' 'true' on_focus
  check '応答を diagnostic にする (範囲外の行は最終行へ寄せ、未知の kind は捨てる)' \
    '1:WARN:x,2:INFO:q' reply_diags
  check '応答を pane に並べる' 'L2 [error] x|L3 [question] q' reply_pane
  check '本文が変わっていなければ、送らない' '1' same_sent
  check '本文が変わると、送り直す' '2' edit_sent
  check '送り直しは、変更後の本文を送る' '1: # title\n2: gamma\n3: beta' edit_content
  check 'エラー応答は、pane の 1 行目に出す' 'true' err_status
  check 'エラー応答では、前の diagnostic を残す' '1:WARN:x,2:INFO:q' err_diags
  check '後の request を出した後に届いた前の応答は、捨てる' '1:WARN:x,2:INFO:q' stale_diags
  check 'pane の <CR> で、文書の該当行へ移る' 'true:3' jump
  check 'off にすると、diagnostic を消す' '' off_diags
  check 'off にすると、pane を閉じる' '1' off_wins
  check 'off の後は、本文が変わっても送らない' '3' off_sent
  check 'JSON でない応答は、エラーにする' 'invalid response' parse_html
  check 'API のエラー応答は、その message を返す' 'rate limit' parse_api_error
  check 'content が JSON でなければ、エラーにする' 'invalid review JSON' parse_bad_content

  echo
  echo "pass=${pass} fail=${fail}"
  [[ ${fail} -eq 0 ]]
}

main "$@"
