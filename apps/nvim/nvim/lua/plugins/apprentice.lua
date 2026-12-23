-- colorscheme (vim 版と同じ commit pin。最優先で読み込む)
return {
  "romainl/Apprentice",
  commit = "cb051ec",
  lazy = false,
  priority = 1000,
  config = function()
    vim.api.nvim_create_autocmd("ColorScheme", {
      group = vim.api.nvim_create_augroup("my-colors", {}),
      pattern = "*",
      callback = function()
        -- term ansi colors 設定による nocolor バグ回避 (200_colorscheme.vim 由来)
        vim.cmd("unlet! g:terminal_ansi_colors")
        vim.cmd("hi Search ctermfg=238 ctermbg=109 guifg=#646D75 guibg=#87afaf")
        vim.cmd("hi SpecialKey cterm=NONE ctermfg=cyan guifg=cyan")
        -- apprentice は NormalFloat 未定義で nvim 既定 (ほぼ黒 NvimDarkGrey1 #07080d) になる。
        -- Normal (#262626) に揃えてフロート/CLI ウィンドウ(sidekick claude 等)の真っ黒を解消。
        vim.cmd("hi! link NormalFloat Normal")
      end,
    })
    vim.cmd("colorscheme apprentice")
  end,
}
