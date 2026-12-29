#!/usr/bin/env python3
from __future__ import annotations

import base64
import contextlib
import fcntl
import itertools
import json
import os
import pty
import queue
import shutil
import signal
import socket
import struct
import subprocess
import sys
import termios
import threading
import time
from pathlib import Path
from typing import Any

# Chrome drops the connection when a host sends a message larger than 1 MB
MAX_TO_CHROME = 1024 * 1024
OLD_HOST_WAIT_SEC = 2.0
BRIDGE_WAIT_SEC = 5.0
# Chrome kills the host about 2 seconds after its page has gone
NVIM_EXIT_WAIT_SEC = 1.0
LAST_OUTPUT_WAIT_SEC = 0.5
# Chrome started from the macOS Dock does not inherit the shell's PATH
EXTRA_PATH = ("/opt/homebrew/bin", "/usr/local/bin", "~/.nix-profile/bin")
OUTPUT_CHUNK = 64 * 1024
UNSAVED_TITLE = (
    "let &titlestring = \"%{%empty(filter(getbufinfo({'bufmodified': 1}), "
    "{_, b -> getbufvar(b.bufnr, '&modified')})) ? '' : '● '%}ブックマーク\" | set title"
)

stdout_lock = threading.Lock()


class Bridge:
    def __init__(self) -> None:
        self._ids = itertools.count(1)
        self._pending: dict[int, queue.Queue[dict[str, Any]]] = {}

    def deliver(self, reply: dict[str, Any]) -> None:
        waiter = self._pending.pop(reply.get("id", 0), None)
        if waiter is not None:
            waiter.put(reply)

    def serve(self, client: socket.socket) -> None:
        try:
            with client, client.makefile("rb") as reader:
                line = reader.readline()
                if not line:
                    return
                client.sendall(json.dumps(self._request(line)).encode() + b"\n")
        except OSError as err:
            print(f"client: {err}", file=sys.stderr)

    def _request(self, line: bytes) -> dict[str, Any]:
        try:
            request = json.loads(line)
        except ValueError:
            return error("invalid", "request is not JSON")
        if not isinstance(request, dict):
            return error("invalid", "request is not a JSON object")
        request_id = next(self._ids)
        body = encode({**request, "id": request_id})
        if len(body) > MAX_TO_CHROME:
            return error(
                "invalid",
                f"request is {len(body)} bytes, over the {MAX_TO_CHROME} byte limit",
            )
        waiter: queue.Queue[dict[str, Any]] = queue.Queue()
        self._pending[request_id] = waiter
        write_frame(body)
        return waiter.get()


def write_frame(body: bytes) -> None:
    with stdout_lock:
        sys.stdout.buffer.write(struct.pack("=I", len(body)) + body)
        sys.stdout.buffer.flush()


def encode(message: dict[str, Any]) -> bytes:
    try:
        return json.dumps(message, ensure_ascii=False, separators=(",", ":")).encode()
    except UnicodeEncodeError:
        return json.dumps(message).encode()


def error(code: str, message: str) -> dict[str, Any]:
    return {"error": {"code": code, "message": message}}


def read_message() -> dict[str, Any] | None:
    header = sys.stdin.buffer.read(4)
    if len(header) < 4:
        return None
    (size,) = struct.unpack("=I", header)
    return json.loads(sys.stdin.buffer.read(size))


def accepts(path: Path) -> bool:
    with socket.socket(socket.AF_UNIX) as probe:
        try:
            probe.connect(str(path))
        except OSError:
            return False
    return True


def socket_path(profile: str) -> Path:
    if (
        not profile.isprintable()
        or not profile
        or "/" in profile
        or profile.startswith(".")
    ):
        raise ValueError(f"unusable profile name: {profile!r}")
    return Path.home() / ".cache" / "chrome-bookmark-edit" / f"{profile}.sock"


def listen(path: Path) -> socket.socket:
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    path.parent.chmod(0o700)
    deadline = time.monotonic() + OLD_HOST_WAIT_SEC
    while accepts(path):
        if time.monotonic() > deadline:
            raise RuntimeError(f"another host is serving {path}")
        time.sleep(0.05)
    path.unlink(missing_ok=True)
    server = socket.socket(socket.AF_UNIX)
    server.bind(str(path))
    server.listen()
    return server


def accept_loop(server: socket.socket, bridge: Bridge) -> None:
    while True:
        client, _ = server.accept()
        threading.Thread(target=bridge.serve, args=(client,), daemon=True).start()


def serve_bookmarks(path: Path) -> None:
    server = listen(path)
    inode = path.stat().st_ino
    bridge = Bridge()
    try:
        threading.Thread(target=accept_loop, args=(server, bridge), daemon=True).start()
        while (message := read_message()) is not None:
            bridge.deliver(message)
    finally:
        if path.exists() and path.stat().st_ino == inode:
            path.unlink()


def resize(terminal: int, message: dict[str, Any]) -> None:
    size = struct.pack("HHHH", int(message["rows"]), int(message["cols"]), 0, 0)
    fcntl.ioctl(terminal, termios.TIOCSWINSZ, size)


def spawn_nvim(
    nvim: str, path: str, profile: str, terminal: int
) -> subprocess.Popen[bytes]:
    env = {
        **os.environ,
        "PATH": path,
        "TERM": "xterm-256color",
        "COLORTERM": "truecolor",
    }
    for name in ("NVIM", "TMUX", "TMUX_PANE"):
        env.pop(name, None)
    return subprocess.Popen(
        [nvim, "-c", UNSAVED_TITLE, "-c", f"ChromeBookmarks {profile}"],
        stdin=terminal,
        stdout=terminal,
        stderr=terminal,
        cwd=Path.home(),
        env=env,
        start_new_session=True,
        preexec_fn=lambda: fcntl.ioctl(0, termios.TIOCSCTTY, 0),  # noqa: PLW1509
    )


def forward_output(master: int) -> None:
    # Reading a pty fails with EIO once the last process on it has gone
    with contextlib.suppress(OSError):
        while chunk := os.read(master, OUTPUT_CHUNK):
            write_frame(
                encode({"type": "output", "data": base64.b64encode(chunk).decode()})
            )


def report_exit(nvim: subprocess.Popen[bytes], output: threading.Thread) -> None:
    code = nvim.wait()
    output.join(LAST_OUTPUT_WAIT_SEC)
    with contextlib.suppress(OSError):
        write_frame(encode({"type": "exit", "code": code}))


def write_all(master: int, data: bytes) -> None:
    while data:
        data = data[os.write(master, data) :]


def forward_input(master: int) -> None:
    while (message := read_message()) is not None:
        if message.get("type") == "resize":
            resize(master, message)
            continue
        if message.get("type") == "input":
            write_all(master, str(message["data"]).encode())


def children(pid: int) -> list[int]:
    listed = subprocess.run(
        ["pgrep", "-P", str(pid)], check=False, capture_output=True, text=True
    )
    return [int(child) for child in listed.stdout.split()]


def alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


def hang_up(nvim: subprocess.Popen[bytes]) -> None:
    if nvim.poll() is not None:
        return
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    # nvim edits in a child process that leads a session of its own
    editors = children(nvim.pid)
    os.killpg(nvim.pid, signal.SIGHUP)
    deadline = time.monotonic() + NVIM_EXIT_WAIT_SEC
    while time.monotonic() < deadline:
        if nvim.poll() is not None and not any(map(alive, editors)):
            return
        time.sleep(0.02)
    nvim.kill()
    for editor in editors:
        with contextlib.suppress(ProcessLookupError):
            os.kill(editor, signal.SIGKILL)


def wait_for_bridge(path: Path) -> None:
    deadline = time.monotonic() + BRIDGE_WAIT_SEC
    while not accepts(path) and time.monotonic() < deadline:
        time.sleep(0.05)


def serve_terminal(profile: str, bridge: Path, hello: dict[str, Any]) -> None:
    extra = [str(Path(entry).expanduser()) for entry in EXTRA_PATH]
    path = os.pathsep.join([os.environ.get("PATH", os.defpath), *extra])
    executable = shutil.which("nvim", path=path)
    if executable is None:
        write_frame(
            encode({"type": "exit", "code": 127, "message": "nvim が見つかりません"})
        )
        return
    wait_for_bridge(bridge)
    master, slave = pty.openpty()
    resize(master, hello)
    nvim = spawn_nvim(executable, path, profile, slave)
    os.close(slave)
    try:
        output = threading.Thread(target=forward_output, args=(master,), daemon=True)
        output.start()
        threading.Thread(target=report_exit, args=(nvim, output), daemon=True).start()
        forward_input(master)
    finally:
        hang_up(nvim)


def main() -> None:
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    hello = read_message() or {}
    profile = str(hello.get("profile", ""))
    path = socket_path(profile)
    if hello.get("type") == "hello":
        serve_bookmarks(path)
        return
    if hello.get("type") == "terminal":
        serve_terminal(profile, path, hello)
        return
    raise RuntimeError("expected a hello or terminal message")


if __name__ == "__main__":
    main()
