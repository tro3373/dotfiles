#!/usr/bin/env bash

# native messaging host を Chrome に登録する。
#   CHROME_USER_DATA_DIR を指定すると、その user data dir に登録する。

user_data_dir() {
  case "$OSTYPE" in
    darwin*) echo "$HOME/Library/Application Support/Google/Chrome" ;;
    *) echo "${XDG_CONFIG_HOME:-$HOME/.config}/google-chrome" ;;
  esac
}

main() {
  set -euo pipefail
  local dir here target
  here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  dir="${CHROME_USER_DATA_DIR:-$(user_data_dir)}/NativeMessagingHosts"
  target="${dir}/dot.bookmark_edit.json"
  mkdir -p "${dir}"
  python3 - "${here}" "${target}" <<'PY'
import base64, hashlib, json, sys
from pathlib import Path

here, target = Path(sys.argv[1]), Path(sys.argv[2])
key = json.loads((here / "manifest.json").read_text())["key"]
digest = hashlib.sha256(base64.b64decode(key)).hexdigest()[:32]
extension_id = digest.translate(str.maketrans("0123456789abcdef", "abcdefghijklmnop"))
host = {
    "name": "dot.bookmark_edit",
    "description": "Edit Chrome bookmarks in nvim",
    "path": str(here / "host.py"),
    "type": "stdio",
    "allowed_origins": [f"chrome-extension://{extension_id}/"],
}
target.write_text(json.dumps(host, indent=2) + "\n")
PY
  echo "==> Installed: ${target}"
  echo "==> 残りの手順: 使うプロファイルごとに chrome://extensions でデベロッパーモードを ON にし、"
  echo "    「パッケージ化されていない拡張機能を読み込む」で ${here} を選んでください"
}
main "$@"
