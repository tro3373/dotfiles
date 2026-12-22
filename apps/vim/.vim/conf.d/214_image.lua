-- luacheck: globals vim
-- image.nvim: nvim 自身が Kitty graphics protocol で画像を描画する。
-- yazi の :terminal 内プレビューと違い nvim 直描画なので Ghostty へ素通しできる。
-- 用途: oil で画像ファイルを開く (hijack_file_patterns)。
-- 依存: ImageMagick CLI (magick/convert/identify) のみ。magick luarock は不要。
require("image").setup({
  backend = "kitty", -- Ghostty は kitty graphics protocol 対応
  processor = "magick_cli", -- magick luarock 不要。ImageMagick CLI を使う
  -- 開いた時に描画する拡張子。デフォルト6種 + ico/svg を追加。
  -- ({ ... } は index マージのため既定分も明記が必要。svg は rsvg-convert delegate 依存)
  hijack_file_patterns = {
    "*.png",
    "*.jpg",
    "*.jpeg",
    "*.gif",
    "*.webp",
    "*.avif",
    "*.ico",
    "*.svg",
  },
  -- markdown の `![alt](path-or-url)` を、その行の下に描画する
  integrations = {
    markdown = {
      enabled = true,
      only_render_image_at_cursor = false,
      download_remote_images = true,
      clear_in_insert_mode = false,
    },
  },
  window_overlap_clear_enabled = true, -- 補完 popup 等と重なったら画像を一時退避
  tmux_show_only_in_active_window = true, -- 非アクティブ tmux 窓には画像を残さない
})

local tmux = require("image/utils/tmux")
if tmux.is_tmux then
  -- tmux へ format を問い合わせる。1 回の描画で何度も呼ばれるので、同じ tick の間は答えを使い回す
  local answers = {}
  local function ask(format)
    if answers[format] then
      return answers[format]
    end
    if not next(answers) then
      vim.schedule(function()
        answers = {}
      end)
    end
    answers[format] = vim.fn.system({ "tmux", "display-message", "-p", format })
    return answers[format]
  end

  -- image.nvim は画像の位置を、tmux の pane_top から端末の行へ直す。pane_top は status line の行を含まない。
  -- status line が上にあると、その行数だけ画像が上へずれて文字に重なる。status line の行数を足す。
  local get_pane_position = tmux.get_pane_position
  tmux.get_pane_position = function()
    local position = get_pane_position()
    local lines, where = ask("#{status} #{status-position}"):match("(%S+)%s+(%S+)")
    local rows = where == "top" and (lines == "on" and 1 or tonumber(lines) or 0) or 0
    return { left = position.left, top = position.top + rows }
  end

  -- image.nvim は cell の pixel 寸法を pane の pty から読み、画像をその寸法で作る。
  -- tmux は pane の pty に既定の寸法を入れることがあり、端末の実際の cell より大きいと、
  -- 画像が空けた行からはみ出して下の文字に重なる。tmux が端末から得た cell の寸法を使う。
  local term = require("image/utils/term")
  local get_size = term.get_size
  term.get_size = function()
    local size = get_size()
    local width, height = ask("#{client_cell_width} #{client_cell_height}"):match("(%d+)%s+(%d+)")
    width, height = tonumber(width), tonumber(height)
    if not size or not width or width == 0 or height == 0 then
      return size
    end
    return vim.tbl_extend("force", size, {
      cell_width = width,
      cell_height = height,
      screen_x = width * size.screen_cols,
      screen_y = height * size.screen_rows,
    })
  end
end

-- image.nvim は画像を、記法がある画面行のすぐ下に描く。行が折り返すと、折り返した続きの行に重なる。
-- 続きの行数だけ描画位置を下げ、行の末尾の下に描かせる。
-- 空ける行数は画像の高さだけにする。image.nvim は下げた行数も足すので、画像の下に空行が残る。
local virtual_padding = require("image/utils").virtual_padding
local get_reserved_lines = virtual_padding.get_reserved_lines
virtual_padding.get_reserved_lines = function(height, _, overlap)
  return get_reserved_lines(height, 0, overlap)
end
local renderer = require("image/renderer")
local render = renderer.render
renderer.render = function(image)
  local win, y, x = image.window, image.geometry.y, image.geometry.x
  if image.with_virtual_padding and win and y and vim.api.nvim_win_is_valid(win) and vim.wo[win].wrap then
    local line = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), y, y + 1, false)[1] or ""
    local first = vim.fn.screenpos(win, y + 1, (x or 0) + 1).row
    local last = vim.fn.screenpos(win, y + 1, math.max(1, #line)).row
    image.render_offset_top = (first > 0 and last > first) and (last - first) or 0
  end
  return render(image)
end

-- svg の buffer を、画像とコードの間で切り替える。
-- image.nvim は hijack_file_patterns の buffer を空にして編集不可にするので、コードにするときは読み直す。
local image = require("image")
local hijack_buffer = image.hijack_buffer
image.hijack_buffer = function(path, win, buf, options)
  if vim.b[buf or 0].image_show_code then
    return nil
  end
  return hijack_buffer(path, win, buf, options)
end

local function each_window(buf, fn)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    vim.api.nvim_win_call(win, function()
      fn(win)
    end)
  end
end

local function show_code(buf)
  vim.b[buf].image_show_code = true
  for _, img in ipairs(image.get_images({ buffer = buf })) do
    img:clear()
  end
  vim.bo[buf].buftype = ""
  vim.bo[buf].modifiable = true
  -- 空にされた状態を undo の履歴に残さない。u で空に戻り、そのまま保存できてしまう
  local undoreload = vim.o.undoreload
  vim.o.undoreload = 0
  local ok, err = pcall(vim.cmd, "edit!")
  vim.o.undoreload = undoreload
  if not ok then
    vim.notify(tostring(err), vim.log.levels.ERROR)
  end
  each_window(buf, function()
    vim.cmd("setlocal colorcolumn< cursorline< number< signcolumn<")
  end)
end

local function show_image(buf)
  if vim.bo[buf].modified then
    vim.notify("Save the changes before switching to the image", vim.log.levels.WARN)
    return
  end
  vim.b[buf].image_show_code = nil
  local path = vim.api.nvim_buf_get_name(buf)
  each_window(buf, function(win)
    image.hijack_buffer(path, win, buf)
  end)
end

vim.keymap.set("n", "<Leader>iv", function()
  local buf = vim.api.nvim_get_current_buf()
  if vim.fn.expand("%:e"):lower() ~= "svg" then
    vim.notify("Not an svg file", vim.log.levels.WARN)
    return
  end
  if vim.bo[buf].filetype == "image_nvim" then
    show_code(buf)
    return
  end
  show_image(buf)
end, { desc = "Toggle svg between image and code" })
