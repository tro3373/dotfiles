-- ファイラ (yazi.nvim)。oil と併用: バッファ編集は oil (sd) / プレビュー・探索は yazi (sy)。
-- setup 設定は conf.d/213_yazi.vim → 213_yazi.lua。キーは lazy 遅延読み込みの
-- トリガを兼ねるため spec 側 (keys) に置く。
return {
  "mikavilpas/yazi.nvim",
  keys = {
    { "sy", "<cmd>Yazi<cr>", desc = "Open yazi at current file" },
    -- sY: nvim 外 (tmux 新規窓) で yazi を開く。:terminal を挟まないため
    -- 画像プレビューが Ghostty へ素通しで表示される (関数は 213_yazi.lua)。
    {
      "sY",
      function()
        ---@diagnostic disable-next-line: undefined-field
        _G.yazi_open_in_tmux()
      end,
      desc = "Open yazi in a new tmux window (画像プレビュー可)",
    },
  },
  config = function()
    _G.src("213_yazi.vim")
  end,
}
