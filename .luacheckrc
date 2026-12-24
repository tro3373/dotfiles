globals = { "vim" }

-- apps/nvim/nvim/lua/config/global.lua が _G に定義し、他の file が修飾なしで呼ぶ名前
read_globals = {
  "au",
  "aug",
  "aumg",
  "dd",
  "getenv",
  "is_cygmsys2",
  "is_linux",
  "is_mac",
  "is_windows",
  "map",
}
