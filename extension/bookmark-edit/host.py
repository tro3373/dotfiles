#!/usr/bin/env python3
"""Bridge between Chrome native messaging (stdio) and a per-profile unix socket."""

import itertools
import json
import queue
import signal
import socket
import struct
import sys
import threading
import time
from pathlib import Path
from typing import Any

# Chrome drops the connection when a host sends a message larger than 1 MB
MAX_TO_CHROME = 1024 * 1024
OLD_HOST_WAIT_SEC = 2.0


class Bridge:
    """Forwards one request per client to Chrome and returns the matching reply."""

    def __init__(self) -> None:
        self._ids = itertools.count(1)
        self._pending: dict[int, queue.Queue[dict[str, Any]]] = {}
        self._write_lock = threading.Lock()

    def deliver(self, reply: dict[str, Any]) -> None:
        waiter = self._pending.pop(reply.get("id", 0), None)
        if waiter is not None:
            waiter.put(reply)

    def serve(self, client: socket.socket) -> None:
        # A client may disconnect at any point; that must only end its own thread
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
        body = json.dumps({**request, "id": request_id}).encode()
        if len(body) > MAX_TO_CHROME:
            return error(
                "invalid",
                f"request is {len(body)} bytes, over the {MAX_TO_CHROME} byte limit",
            )
        waiter: queue.Queue[dict[str, Any]] = queue.Queue()
        self._pending[request_id] = waiter
        with self._write_lock:
            sys.stdout.buffer.write(struct.pack("=I", len(body)) + body)
            sys.stdout.buffer.flush()
        return waiter.get()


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


def listen(profile: str) -> tuple[socket.socket, Path]:
    if not profile or "/" in profile or profile.startswith("."):
        raise ValueError(f"unusable profile name: {profile!r}")
    directory = Path.home() / ".cache" / "chrome-bookmark-edit"
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    directory.chmod(0o700)
    path = directory / f"{profile}.sock"
    deadline = time.monotonic() + OLD_HOST_WAIT_SEC
    while accepts(path):
        if time.monotonic() > deadline:
            raise RuntimeError(f"another host is serving {path}")
        time.sleep(0.05)
    path.unlink(missing_ok=True)
    server = socket.socket(socket.AF_UNIX)
    server.bind(str(path))
    server.listen()
    return server, path


def accept_loop(server: socket.socket, bridge: Bridge) -> None:
    while True:
        client, _ = server.accept()
        threading.Thread(target=bridge.serve, args=(client,), daemon=True).start()


def main() -> None:
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    hello = read_message()
    if hello is None or hello.get("type") != "hello":
        raise RuntimeError("expected a hello message")
    server, path = listen(str(hello.get("profile", "")))
    inode = path.stat().st_ino
    bridge = Bridge()
    try:
        threading.Thread(target=accept_loop, args=(server, bridge), daemon=True).start()
        while (message := read_message()) is not None:
            bridge.deliver(message)
    finally:
        if path.exists() and path.stat().st_ino == inode:
            path.unlink()


if __name__ == "__main__":
    main()
