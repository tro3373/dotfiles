-- :TasksAdd - index.md に書いたブロック (`- [ ]` の行と、その下の字下げした行) を tasks index add で tasks のタスクにする。
--   範囲あり (:'<,'>TasksAdd): 保存してから、選んだ行範囲にかかるブロックを add する
--   範囲なし (:TasksAdd): 保存してから、カーソル行にかかるブロックを add する
-- tasks index add は LLM を呼んで数秒かかるので、バックグラウンドの job で走らせて :TasksAdd はすぐ返る。
--   走っている間は index.md の buffer を modifiable=false にする (tasks が index.md を書き換えるため)。
--   job は 1 つだけ。走っている間の :TasksAdd は何も始めず、警告を出す。
--   fidget.nvim があれば、走っている間スピナーを出す。
-- 終わったら index.md の buffer を戻して読み直し (tasks index add が add したブロックを消し、一覧を作り直す)、結果を通知する。
--   成功: 積んだタスクの ID を通知する
--   失敗: エラーを通知する
-- エラーは通知に加えて stdpath("log")/tasks.log に、cwd・buffer・index・範囲・job の出力と一緒に追記する。

local M = {}

-- cwd の repo の index.md のパス。引けなければ nil と理由
local function where_index()
  local r = vim.system({ "tasks", "where" }, { text = true }):wait()
  if r.code ~= 0 then
    return nil, vim.trim(r.stderr or "")
  end
  local ok, where = pcall(vim.json.decode, r.stdout)
  if not ok or type(where) ~= "table" or type(where.index) ~= "string" then
    return nil, "tasks where の JSON に index が無い"
  end
  return where.index
end

local function real_path(path)
  return vim.fn.resolve(vim.fn.fnamemodify(path, ":p"))
end

-- path を開いている読み込み済みの buffer ごとに fn(buf) を呼ぶ
local function each_buf_of(path, fn)
  local want = real_path(path)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(buf)
    if vim.api.nvim_buf_is_loaded(buf) and name ~= "" and real_path(name) == want then
      fn(buf)
    end
  end
end

-- path を開いている buffer を読み直す。編集中の buffer は checktime が確かめる
local function reload(path)
  each_buf_of(path, function(buf)
    vim.cmd.checktime(buf)
  end)
end

-- tasks index add はディスクの index.md を読むので、編集中の中身を先に書き出す。
-- 書き出さないと、取り込んで消したブロックが buffer の保存で戻る
local function save(path)
  each_buf_of(path, function(buf)
    vim.api.nvim_buf_call(buf, function()
      vim.cmd("silent update")
    end)
  end)
end

local log_path = vim.fs.joinpath(vim.fn.stdpath("log"), "tasks.log")

-- 赤文字の通知は消えるので、原因を後から追えるよう同じ内容と ctx をログにも残す
local function notify_error(msg, ctx)
  local entry = { os.date("%Y-%m-%d %H:%M:%S") .. " [TasksAdd] " .. msg }
  for _, k in ipairs({ "cwd", "buffer", "buffer_real", "index", "range", "argv", "stale" }) do
    if ctx[k] then
      table.insert(entry, "  " .. k .. ": " .. ctx[k])
    end
  end
  if ctx.output and #ctx.output > 0 then
    table.insert(entry, "  output:")
    for _, line in ipairs(ctx.output) do
      table.insert(entry, "    " .. line)
    end
  end
  vim.fn.mkdir(vim.fs.dirname(log_path), "p")
  vim.fn.writefile(entry, log_path, "a")
  vim.notify("[TasksAdd] " .. msg .. " (詳細: " .. log_path .. ")", vim.log.levels.ERROR)
end

-- buffer とディスクの食い違いの要約。行数と、最初に違う行
local function stale_summary(buf_lines, disk_lines)
  local first = 0
  for i = 1, math.max(#buf_lines, #disk_lines) do
    if buf_lines[i] ~= disk_lines[i] then
      first = i
      break
    end
  end
  return ("buffer %d 行 / disk %d 行 / 最初に違う行 %d"):format(#buf_lines, #disk_lines, first)
end

local running = false

local hung_job_timeout_ms = 10 * 60 * 1000

local function set_modifiable(path, value)
  each_buf_of(path, function(buf)
    vim.bo[buf].modifiable = value
  end)
end

local function start_spinner(range)
  local ok, progress = pcall(require, "fidget.progress")
  if not ok then
    return nil
  end
  return progress.handle.create({
    title = "TasksAdd",
    message = "tasks index add --lines " .. range,
    lsp_client = { name = "tasks" },
  })
end

local function trimmed_lines(text)
  local lines = {}
  for _, line in ipairs(vim.split(text or "", "\n", { trimempty = true })) do
    local t = vim.trim(line)
    if t ~= "" then
      table.insert(lines, t)
    end
  end
  return lines
end

local function finish(index, ctx, r)
  running = false
  set_modifiable(index, true)
  reload(index)
  local ids = trimmed_lines(r.stdout)
  if r.code ~= 0 then
    ctx.output = vim.list_extend(vim.list_slice(ids), trimmed_lines(r.stderr))
    local added = #ids > 0 and "。積んだ: " .. table.concat(ids, ", ") or ""
    notify_error("tasks index add が終了コード " .. r.code .. " で終わった" .. added, ctx)
    return
  end
  if #ids == 0 then
    vim.notify("[TasksAdd] 積んだタスクは無かった", vim.log.levels.INFO)
    return
  end
  vim.notify("[TasksAdd] 積んだ: " .. table.concat(ids, ", "), vim.log.levels.INFO)
end

function M.add(range)
  if running then
    vim.notify("[TasksAdd] 前の tasks index add が実行中。終わるまで待つ", vim.log.levels.WARN)
    return
  end
  local name = vim.api.nvim_buf_get_name(0)
  local ctx = {
    cwd = vim.fn.getcwd(),
    buffer = name,
    buffer_real = name ~= "" and real_path(name) or nil,
    range = range.line1 .. "," .. range.line2,
  }
  local index, err = where_index()
  if not index then
    notify_error(err, ctx)
    return
  end
  ctx.index = index
  -- tasks index add はディスク上の index.md の行番号で読むので、別のファイルの行を渡さない
  if ctx.buffer_real ~= real_path(index) then
    notify_error("index.md の行で打つ: " .. index, ctx)
    return
  end
  save(index)
  local buf_lines, disk_lines = vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.fn.readfile(index)
  if not vim.deep_equal(buf_lines, disk_lines) then
    ctx.stale = stale_summary(buf_lines, disk_lines)
    vim.cmd.checktime(vim.api.nvim_get_current_buf())
    notify_error("index.md が外で書き換えられていた。読み直したので選び直す", ctx)
    return
  end
  local argv = { "tasks", "index", "add", "--lines", ctx.range }
  ctx.argv = table.concat(argv, " ")
  local spinner
  local ok, spawn_err = pcall(
    vim.system,
    argv,
    { text = true, timeout = hung_job_timeout_ms },
    vim.schedule_wrap(function(r)
      if spinner then
        spinner:finish()
      end
      finish(index, ctx, r)
    end)
  )
  if not ok then
    notify_error("tasks index add を起動できなかった: " .. tostring(spawn_err), ctx)
    return
  end
  running = true
  set_modifiable(index, false)
  spinner = start_spinner(ctx.range)
end

vim.api.nvim_create_user_command(
  "TasksAdd",
  function(o)
    M.add({ line1 = o.line1, line2 = o.line2 })
  end,
  { range = true, desc = "index.md のブロックを tasks のタスクにする (範囲なしはカーソル行)" }
)

return M
