-- カラーコードのインライン着色。
-- norcalli 版は unmaintained で vim.tbl_flatten deprecation を出すため、
-- メンテ継続中の catgoose fork (API 互換) へ置換。
return {
  "catgoose/nvim-colorizer.lua",
  name = "nvim-colorizer.lua",
  event = { "BufReadPost", "BufNewFile" },
  config = function()
    _G.src("204_nvim-colorizer.vim")
  end,
}
