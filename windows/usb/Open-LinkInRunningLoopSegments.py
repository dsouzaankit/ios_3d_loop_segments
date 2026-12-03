#!/usr/bin/env python3
"""Open a Hotspot shortcut link on the USB iPhone through the RUNNING Loop Segments (build 467+).

1. Bring Loop Segments to the front over USB WITHOUT restarting it (DVT launch, kill_existing=False;
   a copy that is not running starts fresh, with no launch arguments).
2. POST /open_url.json {"url": <link>} to the app's own :8765 over the USB cable (usbmux connect to
   the phone's port 8765, so no network is needed: works with the tether down). The app opens the
   link and keeps running, so a running export carries on.

Unlike Open-LinkViaLoopSegments.py (relaunch with -openURL), nothing is killed.

Usage: Open-LinkInRunningLoopSegments.py <shortcuts://run-shortcut?name=Hotspot...> [--then-home]
--then-home (build 470+): the app opens the shortcut with an x-callback back to itself and goes to the
Home Screen when it ends, with no USB step (a Hotspot change drops the phone off usbmux). The reply
says whether it did: OPENED<TAB>then-home.
The LAN login's Authorization header value ("Basic ...") is read from stdin (one line), so the
password is never on a command line.

Prints one result line:
  OPENED [then-home] | OPENED_UNCONFIRMED <why> (sent, the USB link dropped before the reply) | NOT_OPENED <why> | NO_ENDPOINT <http status> | UNREACHABLE <why> | AUTH_FAILED
  | NOT_IN_FRONT | FOREGROUND_FAILED <why> | NOT_INSTALLED | NO_DEVICE <why>
Exit codes: 0 opened; 1 failed (phone locked, login wrong, link refused); 2 no USB device;
3 this route is not available (build older than 467, or :8765 not answering): the caller may fall
back to the relaunch path.
"""

from __future__ import annotations

import asyncio
import json
import socket
import sys
import time

from loopsegments_dvt import is_no_device, launch, resolve_bundle_id

PORT = 8765


class _NoReply(Exception):
    """The request was sent, but no reply came back (the USB link dropped, e.g. a Hotspot change)."""


def _http_post(sock: socket.socket, path: str, body: bytes, auth: str, timeout: float) -> tuple[int, bytes]:
    sock.setblocking(True)
    sock.settimeout(timeout)
    head = (
        f"POST {path} HTTP/1.1\r\n"
        f"Host: localhost:{PORT}\r\n"
        "Content-Type: application/json\r\n"
        f"Content-Length: {len(body)}\r\n"
        + (f"Authorization: {auth}\r\n" if auth else "")
        + "Connection: close\r\n\r\n"
    )
    sock.sendall(head.encode("ascii") + body)
    data = b""
    want = None
    while True:
        try:
            chunk = sock.recv(65536)
        except OSError as exc:
            if not data:
                raise _NoReply(f"{type(exc).__name__}: {exc}") from exc
            break
        if not chunk:
            if not data:
                raise _NoReply("connection closed before a reply")
            break
        data += chunk
        if want is None and b"\r\n\r\n" in data:
            header, _, _ = data.partition(b"\r\n\r\n")
            for line in header.split(b"\r\n")[1:]:
                k, _, v = line.partition(b":")
                if k.strip().lower() == b"content-length":
                    want = len(header) + 4 + int(v.strip())
        if want is not None and len(data) >= want:
            break
    header, _, payload = data.partition(b"\r\n\r\n")
    status_line = header.split(b"\r\n", 1)[0].decode("latin-1", "replace")
    parts = status_line.split()
    status = int(parts[1]) if len(parts) >= 2 and parts[1].isdigit() else 0
    return status, payload


async def _post_over_usb(link: str, auth: str, wait_front: float, reach_sec: float, then_home: bool) -> tuple[int, str]:
    from pymobiledevice3.exceptions import ConnectionFailedError
    from pymobiledevice3.usbmux import select_device

    body = json.dumps({"url": link, "waitSeconds": wait_front, "thenHome": then_home}).encode("utf-8")
    deadline = time.monotonic() + reach_sec
    last = ""
    while True:
        try:
            dev = await select_device(connection_type="USB")
            if dev is None:
                return 2, "NO_DEVICE\tno USB iPhone"
            sock = await dev.connect(PORT)
        except ConnectionFailedError as exc:
            # :8765 not listening yet (app just started / resuming), or not at all.
            last = f"{type(exc).__name__}: {exc}"
            if time.monotonic() >= deadline:
                return 3, f"UNREACHABLE\t:{PORT} over USB: {last}"
            await asyncio.sleep(1)
            continue
        try:
            status, payload = await asyncio.to_thread(_http_post, sock, "/open_url.json", body, auth, wait_front + 15)
        except _NoReply as exc:
            # Sent, no reply: the app most likely opened it and the Hotspot change dropped the USB link.
            # Not a fallback case: a relaunch would run the shortcut a second time.
            return 0, f"OPENED_UNCONFIRMED\tno reply after sending ({exc})"
        except Exception as exc:  # noqa: BLE001
            return 3, f"UNREACHABLE\trequest failed: {type(exc).__name__}: {exc}"
        finally:
            try:
                sock.close()
            except Exception:  # noqa: BLE001
                pass
        try:
            obj = json.loads(payload.decode("utf-8", "replace") or "{}")
        except ValueError:
            obj = {}
        if status == 200 and obj.get("opened"):
            return 0, "OPENED\tthen-home" if obj.get("thenHome") else "OPENED"
        if status == 200:
            return 1, "NOT_OPENED\tiOS did not open the link (Shortcuts app missing?)"
        if status in (404, 405):
            return 3, f"NO_ENDPOINT\t{status} (Loop Segments older than build 467)"
        if status == 401:
            return 1, "AUTH_FAILED\tLAN login refused (webdavUser / webdavPassword in loop-segments-windows.json)"
        if status == 409:
            return 1, "NOT_IN_FRONT\tLoop Segments did not come to the front (phone locked?)"
        if status == 403:
            return 1, f"NOT_OPENED\tlink refused: {obj.get('error', '')}"
        return 1, f"NOT_OPENED\tHTTP {status}: {payload[:160]!r}"


async def run(link: str, auth: str, wait_front: float, reach_sec: float, then_home: bool = False) -> int:
    try:
        bundle = await resolve_bundle_id("com.loopsegments.app", "Loop Segments")
    except Exception as exc:  # noqa: BLE001
        msg = f"{type(exc).__name__}: {exc}"
        print(("NO_DEVICE\t" if is_no_device(msg) else "FOREGROUND_FAILED\t") + msg)
        return 2 if is_no_device(msg) else 1
    if not bundle:
        print("NOT_INSTALLED")
        return 1
    try:
        await launch(bundle, kill_existing=False)
    except Exception as exc:  # noqa: BLE001
        msg = f"{type(exc).__name__}: {exc}"
        print(("NO_DEVICE\t" if is_no_device(msg) else "FOREGROUND_FAILED\t") + msg)
        return 2 if is_no_device(msg) else 1
    code, line = await _post_over_usb(link, auth, wait_front, reach_sec, then_home)
    print(line)
    return code


def main() -> int:
    then_home = "--then-home" in sys.argv[1:]
    args = [a for a in sys.argv[1:] if a != "--then-home"]
    if not args:
        print("usage: Open-LinkInRunningLoopSegments.py <shortcuts://run-shortcut?name=Hotspot...> [--then-home]", file=sys.stderr)
        return 1
    auth = ""
    if not sys.stdin.isatty():
        auth = (sys.stdin.readline() or "").strip()
    return asyncio.run(run(args[0], auth, wait_front=10.0, reach_sec=20.0, then_home=then_home))


if __name__ == "__main__":
    raise SystemExit(main())
