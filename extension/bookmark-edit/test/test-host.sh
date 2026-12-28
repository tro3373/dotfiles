#!/usr/bin/env bash

# extension/bookmark-edit/host.py のテスト。Chrome 側は、native messaging の枠を pipe で話す偽物。

main() {
  set -euo pipefail
  local here
  here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
  tmproot=$(mktemp -d)
  trap 'rm -rf "${tmproot}"' EXIT
  HOME="${tmproot}" timeout 60 python3 -B - "${here}/host.py" <<'PY'
import json, os, socket, stat, struct, subprocess, sys
from pathlib import Path

HOST = sys.argv[1]
directory = Path.home() / ".cache" / "chrome-bookmark-edit"
failures = []


def check(desc, ok):
    print(("ok   - " if ok else "FAIL - ") + desc)
    if not ok:
        failures.append(desc)


def send(proc, message):
    body = json.dumps(message).encode()
    proc.stdin.write(struct.pack("=I", len(body)) + body)
    proc.stdin.flush()


def receive(proc):
    (size,) = struct.unpack("=I", proc.stdout.read(4))
    return json.loads(proc.stdout.read(size))


def start(profile):
    proc = subprocess.Popen([HOST], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    send(proc, {"type": "hello", "profile": profile})
    return proc


def connect(path):
    for _ in range(100):
        client = socket.socket(socket.AF_UNIX)
        client.settimeout(10)
        try:
            client.connect(str(path))
            return client
        except OSError:
            client.close()
            try:
                proc.wait(0.05)
            except subprocess.TimeoutExpired:
                pass
    raise RuntimeError(f"cannot connect: {path}")


def ask(client, request):
    client.sendall(json.dumps(request).encode() + b"\n")


def reply(client):
    with client, client.makefile("rb") as reader:
        return json.loads(reader.readline())


path = directory / "a@example.com.sock"
proc = start("a@example.com")
client = connect(path)
check("socket の dir は本人だけが読める", stat.S_IMODE(directory.stat().st_mode) == 0o700)

first, second = client, connect(path)
ask(first, {"method": "tree"})
one = receive(proc)
ask(second, {"method": "apply", "params": {"rev": "r"}})
two = receive(proc)
send(proc, {"id": two["id"], "result": "second"})
send(proc, {"id": one["id"], "result": "first"})
check("要求は Chrome に渡り、id で返事が対応する", reply(first)["result"] == "first" and reply(second)["result"] == "second")

gone = connect(path)
ask(gone, {"method": "tree"})
lost = receive(proc)
gone.close()
send(proc, {"id": lost["id"], "result": "nobody"})
connect(path).close()
client = connect(path)
ask(client, {"method": "tree"})
again = receive(proc)
send(proc, {"id": again["id"], "result": "alive"})
check("途中で切れた client があっても、次の要求に答える", reply(client)["result"] == "alive")

client = connect(path)
ask(client, {"method": "apply", "params": "x" * (1024 * 1024)})
check("1 MB を超える要求は、送らずにエラーを返す", reply(client)["error"]["code"] == "invalid")

for name, title in [("日本語の題名は、膨らませずに送る", "あ" * 300_000), ("対の無い surrogate を含む題名も送る", "\ud800")]:
    client = connect(path)
    ask(client, {"method": "apply", "params": title})
    forwarded = receive(proc)
    send(proc, {"id": forwarded["id"], "result": "ok"})
    check(name, forwarded["params"] == title and reply(client)["result"] == "ok")

rival = start("a@example.com")
check("同じ profile の host が動いていれば、後から来た方は失敗する", rival.wait(10) != 0)
check("後から来た host は、socket を消さない", path.exists())

ino = path.stat().st_ino
path.unlink()
replacement = socket.socket(socket.AF_UNIX)
replacement.bind(str(path))
proc.stdin.close()
check("stdin が閉じたら終わる", proc.wait(10) == 0)
check("差し替えられた socket は消さない", path.exists() and path.stat().st_ino != ino)
replacement.close()

proc = start("a@example.com")
client = connect(path)
ask(client, {"method": "tree"})
again = receive(proc)
send(proc, {"id": again["id"], "result": "new"})
check("誰も答えない socket は置き換える", reply(client)["result"] == "new")
proc.stdin.close()
proc.wait(10)
check("終わるときに、自分の socket を消す", not path.exists())

for bad in ["../x", ".hidden", ""]:
    proc = start(bad)
    check(f"使えない profile 名は拒む: {bad!r}", proc.wait(10) != 0)

sys.exit(1 if failures else 0)
PY
}

main "$@"
