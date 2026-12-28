-- luacheck: globals vim
-- 独立 TUI ファイラ yazi を開く (sd)。
-- yazi 本体の設定は ~/.config/yazi (= apps/yazi/yazi) が SSoT。

local switch_to_oil = false

require("yazi").setup({
  -- ディレクトリ buffer の hijack は oil.nvim に残す
  open_for_directories = false,
  floating_window_scaling_factor = 1,
  yazi_floating_window_border = "none",
  hooks = {
    yazi_opened = function()
      switch_to_oil = false
    end,
    yazi_closed_successfully = function(_, _, state)
      if switch_to_oil then
        require("oil").open(state.last_directory.filename)
      end
    end,
  },
})

-- yazi の keymap.toml の sd から呼ばれる。yazi はこの後に自分で終了する
function _G.yazi_switch_to_oil()
  switch_to_oil = true
  return ""
end

-- 現在バッファから yazi に渡すパスを決める (Guard Clause: 該当したら即 return)。
local function yazi_target()
  local name = vim.api.nvim_buf_get_name(0)
  if name:match("^oil://") then
    return (name:gsub("^oil://", "")) -- oil:///abs/path -> /abs/path (ディレクトリ)
  end
  if name ~= "" and vim.uv.fs_stat(name) then
    return name -- 実在するファイル/ディレクトリ: yazi は親を開き当該を hover
  end
  return vim.fn.getcwd() -- 無名/仮想バッファ(term://, fugitive:// 等) は cwd へ
end

-- nvim の :terminal は画像プロトコル (kitty graphics) を外側の端末へ通さず、画像が文字のモザイクになる。
-- 本物の画像を出すため、:terminal を挟まない tmux の pane で yazi を動かす。
-- 裏に作った window の pane を nvim の pane と入れ替え、同じ位置と大きさで出す。その間 nvim は裏の window に居る。
local tmux_yazi = nil -- { pane, win, chosen, cwd }

-- yazi を終えると、選んだファイルを nvim に渡す
local tmux_command = [[
yazi --chooser-file "$1" --cwd-file "$2" "$3"
nvim --server "$NVIM" --remote-expr "v:lua.yazi_tmux_closed()" >/dev/null
]]

local function select_pane(pane)
  local selected = vim.system({ "tmux", "select-window", "-t", pane, ";", "select-pane", "-t", pane }):wait()
  return selected.code == 0
end

-- pane の位置を入れ替え、shown を表に出す。-Z は zoom を保つ
local function swap_pane(shown, hidden)
  return vim.system({ "tmux", "swap-pane", "-Z", "-s", shown, "-t", hidden }, { text = true }):wait()
end

local function open_in_tmux(target)
  if tmux_yazi and select_pane(tmux_yazi.pane) then
    return
  end
  switch_to_oil = false
  local chosen, cwd = vim.fn.tempname(), vim.fn.tempname()
  -- NVIM と NVIM_CWD は、yazi.nvim の :terminal で動く yazi と同じ物を渡す
  -- tmux は window のコマンドを .zshrc を読まずに流すので、zsh -ic で .zshrc の環境変数を載せる
  local result = vim
    .system({
      "tmux",
      "new-window",
      "-d",
      "-P",
      "-F",
      "#{pane_id}",
      "-e",
      "NVIM=" .. vim.v.servername,
      "-e",
      "NVIM_CWD=" .. vim.fn.getcwd(),
      "zsh",
      "-ic",
      tmux_command,
      "zsh",
      chosen,
      cwd,
      target,
    }, { text = true })
    :wait()
  if result.code ~= 0 then
    vim.notify("tmux new-window failed: " .. vim.trim(result.stderr or ""), vim.log.levels.ERROR)
    return
  end
  local pane = vim.trim(result.stdout)
  local swapped = swap_pane(pane, vim.env.TMUX_PANE)
  if swapped.code ~= 0 then
    vim.system({ "tmux", "kill-pane", "-t", pane }):wait()
    vim.notify("tmux swap-pane failed: " .. vim.trim(swapped.stderr or ""), vim.log.levels.ERROR)
    return
  end
  tmux_yazi = {
    pane = pane,
    win = vim.api.nvim_get_current_win(),
    chosen = chosen,
    cwd = cwd,
  }
end

-- yazi が書き出したパスを読む。検索結果のパスは URL の形なので、普通のパスに直す
local function read_paths(file)
  if vim.fn.filereadable(file) == 0 then
    return {}
  end
  local paths = vim.tbl_map(require("yazi.utils").url_to_path, vim.fn.readfile(file))
  vim.fn.delete(file)
  return paths
end

local function finish_tmux_yazi(closed)
  -- 画像は nvim の window が表に出ていないと描かれないので、開く前に戻る
  select_pane(vim.env.TMUX_PANE)
  vim.system({ "tmux", "kill-pane", "-t", closed.pane }):wait()
  if vim.api.nvim_win_is_valid(closed.win) then
    vim.api.nvim_set_current_win(closed.win)
  end
  local files, dirs = read_paths(closed.chosen), read_paths(closed.cwd)
  if switch_to_oil and dirs[1] then
    require("oil").open(dirs[1])
    return
  end
  if #files == 0 then
    return
  end
  if #files == 1 then
    require("yazi.openers").open_file(files[1])
    return
  end
  require("yazi.openers").open_multiple_files(files)
end

function _G.yazi_tmux_closed()
  local closed = tmux_yazi
  tmux_yazi = nil
  if closed then
    -- 返事をすると yazi の pane が終わり、入れ替える相手が消えるので、返す前に戻す
    swap_pane(vim.env.TMUX_PANE, closed.pane)
    vim.schedule(function()
      finish_tmux_yazi(closed)
    end)
  end
  return ""
end

function _G.yazi_open()
  local target = yazi_target()
  if vim.fn.executable("yazi") == 0 then
    require("oil").open(vim.fn.isdirectory(target) == 1 and target or vim.fn.fnamemodify(target, ":h"))
    return
  end
  if (vim.env.TMUX or "") == "" or (vim.env.TMUX_PANE or "") == "" then
    require("yazi").yazi(nil, target)
    return
  end
  open_in_tmux(target)
end
