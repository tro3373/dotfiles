--- @sync entry
-- luacheck: globals cx ya
---@diagnostic disable: undefined-global

-- ディレクトリなら中に入り、それ以外は開く。
-- 既定の open はディレクトリも nvim に渡すので、oil で開いてしまう。
return {
  entry = function()
    local hovered = cx.active.current.hovered
    ya.emit(hovered and hovered.cha.is_dir and "enter" or "open", {})
  end,
}
