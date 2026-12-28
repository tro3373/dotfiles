-- ファイラ (yazi.nvim)。oil と併用: 探索は yazi (sd) / バッファ編集は oil (sD)。
-- yazi と oil は、どちらの中でも sd でもう片方に切り替わる。
-- 設定は conf.d/213_yazi.vim → 213_yazi.lua。
return {
  "mikavilpas/yazi.nvim",
  lazy = true,
  -- 101_mapping.vim の sd は plugin の読み込みより後に source されるので、VimEnter で上書きする
  init = function()
    vim.api.nvim_create_autocmd("VimEnter", {
      once = true,
      callback = function()
        vim.keymap.set("n", "sd", function()
          vim.cmd("Lazy load yazi.nvim")
          ---@diagnostic disable-next-line: undefined-field
          _G.yazi_open()
        end, { desc = "Open yazi at current file" })
      end,
    })
  end,
  config = function()
    _G.src("213_yazi.vim")
  end,
}
