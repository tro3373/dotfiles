#!/usr/bin/env bash

# extension/bookmark-edit/host.py のテスト。Chrome 側は、native messaging の枠を pipe で話す偽物。

main() {
  set -euo pipefail
  local here
  here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
  tmproot=$(mktemp -d)
  trap 'rm -rf "${tmproot}"' EXIT
  HOME="${tmproot}" timeout 60 python3 -B - "${here}/host.py" <<'PY'
import base64, json, os, select, shutil, socket, stat, struct, subprocess, sys, time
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


def launch(first, env=None):
    proc = subprocess.Popen([HOST], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env)
    send(proc, first)
    return proc


def start(profile):
    return launch({"type": "hello", "profile": profile})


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

fake_bin = Path.home() / "bin"
fake_bin.mkdir()
fake = fake_bin / "nvim"
fake.write_text("""#!/usr/bin/env python3
import json, os, signal, subprocess, sys
if os.environ.get("STUBBORN"):
    signal.signal(signal.SIGHUP, signal.SIG_IGN)
    subprocess.Popen(["sleep", "600"], start_new_session=True)
if os.environ.get("LEAVE_CHILD"):
    subprocess.Popen(["sleep", "3"], start_new_session=True)
    sys.exit(0)
signal.signal(signal.SIGWINCH, lambda *_: os.write(1, b"resized\\n"))
print(json.dumps({"argv": sys.argv[1:], "size": list(os.get_terminal_size()), "tmux": "TMUX" in os.environ}), flush=True)
for line in sys.stdin:
    if line == "quit\\n":
        sys.exit(3)
    print(json.dumps({"line": line, "size": list(os.get_terminal_size())}), flush=True)
""")
fake.chmod(0o755)


def start_terminal(environ={}, **extra):
    env = {**os.environ, "PATH": f"{fake_bin}:{os.environ['PATH']}", "TMUX": "x", **environ}
    return launch({"type": "terminal", "profile": "a@example.com", "cols": 91, "rows": 17, **extra}, env)


def output_until(proc, mark):
    text = b""
    while mark not in text:
        message = receive(proc)
        if message["type"] != "output":
            return text.decode(), message
        text += base64.b64decode(message["data"])
    return text.decode(), None


bridge = proc = start("a@example.com")
connect(path).close()
proc = start_terminal(command="sh", argv=["sh"])
launched = json.loads(output_until(proc, b"\n")[0])
check("端末の大きさで nvim を起動する", launched["size"] == [91, 17])
check("起動するのは :ChromeBookmarks を開く nvim で、page の command は使わない",
      launched["argv"][-2:] == ["-c", "ChromeBookmarks a@example.com"] and "sh" not in launched["argv"])
check("親の tmux の環境変数を渡さない", not launched["tmux"])
send(proc, {"type": "resize", "cols": 50, "rows": 9})
check("大きさの変更が、nvim に signal で届く", "resized" in output_until(proc, b"\n")[0])
send(proc, {"type": "input", "data": "日本語\r"})
echoed = output_until(proc, b"}")[0]
check("入力と大きさの変更が nvim に届く", '"size": [50, 9]' in echoed and json.dumps("日本語\n") in echoed)
send(proc, {"type": "input", "data": "quit\r"})
check("nvim の終了コードを page に返す", output_until(proc, b"\0")[1] == {"type": "exit", "code": 3})
proc.stdin.close()
check("page が閉じたら終わる", proc.wait(10) == 0)

proc = start_terminal()
output_until(proc, b"\n")
(nvim_pid,) = subprocess.run(["pgrep", "-P", str(proc.pid)], capture_output=True, text=True).stdout.split()
proc.stdin.close()
proc.wait(10)
check("page が先に閉じたら、nvim も終わらせる", subprocess.run(["kill", "-0", nvim_pid], capture_output=True).returncode != 0)

proc = start_terminal({"STUBBORN": "1"})
output_until(proc, b"\n")
(nvim_pid,) = subprocess.run(["pgrep", "-P", str(proc.pid)], capture_output=True, text=True).stdout.split()
(editor_pid,) = subprocess.run(["pgrep", "-P", nvim_pid], capture_output=True, text=True).stdout.split()
proc.stdin.close()
began = time.monotonic()
proc.wait(10)
check("応答しない nvim は、別 session の子も含めて、Chrome が host を消す前に止める",
      time.monotonic() - began < 2 and all(
          subprocess.run(["ps", "-o", "stat=", "-p", pid], capture_output=True, text=True).stdout.strip()[:1] in ("", "Z")
          for pid in (nvim_pid, editor_pid)))

proc = start_terminal({"LEAVE_CHILD": "1"})
began = time.monotonic()
check("端末を開いたままの子が残っても、nvim が終われば page に返す",
      output_until(proc, b"\0")[1] == {"type": "exit", "code": 0} and time.monotonic() - began < 2.5)
proc.stdin.close()
proc.wait(10)
bridge.stdin.close()
bridge.wait(10)

proc = start_terminal()
time.sleep(0.5)
early = select.select([proc.stdout], [], [], 0)[0]
bridge = start("a@example.com")
launched = output_until(proc, b"\n")[0]
check("ブックマークの中継を待ってから nvim を起動する", not early and "ChromeBookmarks" in launched)
proc.stdin.close()
proc.wait(10)

if not any(shutil.which("nvim", path=d) for d in ("/opt/homebrew/bin", "/usr/local/bin")):
    tools = Path.home() / "tools"
    tools.mkdir()
    (tools / "python3").symlink_to(sys.executable)
    proc = start_terminal({"PATH": str(tools)})
    check("nvim が無ければ、理由を page に返す", receive(proc).get("message") == "nvim が見つかりません")
    proc.stdin.close()
    proc.wait(10)
bridge.stdin.close()
bridge.wait(10)

for bad in ["../x", ".hidden", "", "a\nb"]:
    proc = start(bad)
    check(f"使えない profile 名は拒む: {bad!r}", proc.wait(10) != 0)

sys.exit(1 if failures else 0)
PY
}

main "$@"
