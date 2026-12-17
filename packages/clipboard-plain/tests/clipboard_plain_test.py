#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Unit and protocol tests for plasma-fusion-clipboard-plain.

    python3 packages/clipboard-plain/tests/clipboard_plain_test.py

Runs an in-process synthetic Wayland compositor on a private Unix socket speaking
ext_data_control_manager_v1 and zwlr_data_control_manager_v1 with real SCM_RIGHTS
pipe transfers, verifying plain-text extraction, image/file/empty/secret rejection,
size limits, timeouts, and CLI JSON output without touching the host session.
"""

from __future__ import annotations

from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
import json
import os
from pathlib import Path
import select
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest

HELPER_PATH = Path(__file__).resolve().parent.parent / "plasma-fusion-clipboard-plain"


def load_helper():
    loader = SourceFileLoader("plasma_fusion_clipboard_plain", str(HELPER_PATH))
    spec = spec_from_loader(loader.name, loader)
    assert spec is not None
    mod = module_from_spec(spec)
    loader.exec_module(mod)
    return mod


MOD = load_helper()


def _pack_str(value: str) -> bytes:
    raw = value.encode("utf-8") + b"\x00"
    pad = (-len(raw)) & 3
    return struct.pack("<I", len(raw)) + raw + (b"\x00" * pad)


def _unpack_str(body: bytes, offset: int = 0) -> tuple[str, int]:
    (slen,) = struct.unpack_from("<I", body, offset)
    padded = (slen + 3) & ~3
    raw = body[offset + 4 : offset + 4 + slen]
    if raw.endswith(b"\x00"):
        raw = raw[:-1]
    return raw.decode("utf-8", errors="replace"), offset + 4 + padded


def _send(conn: socket.socket, oid: int, op: int, payload: bytes = b"") -> None:
    conn.sendall(struct.pack("<IHH", oid, op, 8 + len(payload)) + payload)


class FakeWaylandClipboardServer:
    """Minimal Wayland compositor implementing ext/zwlr data-control protocols."""

    def __init__(
        self,
        sock_path: Path,
        *,
        manager_ifaces: tuple[str, ...] = ("ext_data_control_manager_v1",),
        selection_payloads: dict[str, bytes] | None = None,
        primary_payloads: dict[str, bytes] | None = None,
        stall_receive: bool = False,
        protocol_error: bool = False,
    ) -> None:
        self.sock_path = sock_path
        self.manager_ifaces = manager_ifaces
        self.selection_payloads = selection_payloads
        self.primary_payloads = primary_payloads
        self.stall_receive = stall_receive
        self.protocol_error = protocol_error
        self.bound_managers: list[str] = []
        self.received_mimes: list[str] = []
        self._stop = threading.Event()
        self._srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self._srv.bind(str(sock_path))
        self._srv.listen(4)
        self._srv.setblocking(False)
        self._thread = threading.Thread(target=self._serve, daemon=True)

    def start(self) -> None:
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        self._thread.join(timeout=3.0)
        try:
            self._srv.close()
        except OSError:
            pass
        try:
            self.sock_path.unlink(missing_ok=True)
        except OSError:
            pass

    def _serve(self) -> None:
        while not self._stop.is_set():
            readable, _, _ = select.select([self._srv], [], [], 0.05)
            if not readable:
                continue
            try:
                conn, _ = self._srv.accept()
            except OSError:
                continue
            t = threading.Thread(target=self._handle_client, args=(conn,), daemon=True)
            t.start()

    def _handle_client(self, conn: socket.socket) -> None:
        conn.setblocking(True)
        buf = bytearray()
        fds: list[int] = []
        registry_id = 0
        manager_id = 0
        device_id = 0
        offer_map: dict[int, dict[str, bytes]] = {}
        next_server_id = 0xFF000001
        try:
            while not self._stop.is_set():
                readable, _, _ = select.select([conn], [], [], 0.05)
                if not readable:
                    continue
                data, ancdata, _, _ = conn.recvmsg(65536, socket.CMSG_SPACE(16 * struct.calcsize("i")))
                if not data:
                    break
                buf.extend(data)
                for cmsg_level, cmsg_type, cmsg_data in ancdata:
                    if cmsg_level == socket.SOL_SOCKET and cmsg_type == socket.SCM_RIGHTS:
                        count = len(cmsg_data) // struct.calcsize("i")
                        fds.extend(struct.unpack(f"{count}i", cmsg_data[: count * struct.calcsize("i")]))
                while len(buf) >= 8:
                    oid, op, size = struct.unpack_from("<IHH", buf, 0)
                    if len(buf) < size:
                        break
                    body = bytes(buf[8:size])
                    del buf[:size]
                    if oid == 1 and op == 1:  # wl_display.get_registry
                        (registry_id,) = struct.unpack_from("<I", body, 0)
                        _send(conn, registry_id, 0, struct.pack("<I", 1) + _pack_str("wl_seat") + struct.pack("<I", 7))
                        for idx, iface in enumerate(self.manager_ifaces, start=2):
                            _send(conn, registry_id, 0, struct.pack("<I", idx) + _pack_str(iface) + struct.pack("<I", 1))
                    elif oid == 1 and op == 0:  # wl_display.sync
                        (cb_id,) = struct.unpack_from("<I", body, 0)
                        if self.protocol_error:
                            _send(conn, 1, 0, struct.pack("<II", 1, 1) + _pack_str("synthetic error"))
                        else:
                            _send(conn, cb_id, 0, struct.pack("<I", 1))
                    elif oid == registry_id and op == 0:  # wl_registry.bind
                        _, pos = _unpack_str(body, 4)
                        iface, _ = _unpack_str(body, 4)
                        _, new_id = struct.unpack_from("<II", body, pos)
                        if iface in ("ext_data_control_manager_v1", "zwlr_data_control_manager_v1"):
                            manager_id = new_id
                            self.bound_managers.append(iface)
                    elif oid == manager_id and op == 1:  # get_data_device
                        (device_id,) = struct.unpack_from("<I", body, 0)
                        if self.primary_payloads is not None:
                            prim_id = next_server_id
                            next_server_id += 1
                            offer_map[prim_id] = dict(self.primary_payloads)
                            _send(conn, device_id, 0, struct.pack("<I", prim_id))
                            for mime in self.primary_payloads:
                                _send(conn, prim_id, 0, _pack_str(mime))
                            _send(conn, device_id, 3, struct.pack("<I", prim_id))
                        if self.selection_payloads is None:
                            _send(conn, device_id, 1, struct.pack("<I", 0))
                        else:
                            sel_id = next_server_id
                            next_server_id += 1
                            offer_map[sel_id] = dict(self.selection_payloads)
                            _send(conn, device_id, 0, struct.pack("<I", sel_id))
                            for mime in self.selection_payloads:
                                _send(conn, sel_id, 0, _pack_str(mime))
                            _send(conn, device_id, 1, struct.pack("<I", sel_id))
                    elif oid in offer_map and op == 0:  # offer.receive
                        mime, _ = _unpack_str(body, 0)
                        self.received_mimes.append(mime)
                        wfd = fds.pop(0)
                        payload = offer_map[oid].get(mime, b"")
                        if self.stall_receive:
                            def _stall(fd: int) -> None:
                                time.sleep(1.0)
                                try:
                                    os.close(fd)
                                except OSError:
                                    pass
                            threading.Thread(target=_stall, args=(wfd,), daemon=True).start()
                        else:
                            def _write(fd: int, data_bytes: bytes) -> None:
                                try:
                                    view = memoryview(data_bytes)
                                    pos = 0
                                    while pos < len(view):
                                        pos += os.write(fd, view[pos:])
                                except OSError:
                                    pass
                                finally:
                                    try:
                                        os.close(fd)
                                    except OSError:
                                        pass
                            threading.Thread(target=_write, args=(wfd, payload), daemon=True).start()
                    elif oid in offer_map and op == 1:  # offer.destroy
                        offer_map.pop(oid, None)
        except OSError:
            pass
        finally:
            for fd in fds:
                try:
                    os.close(fd)
                except OSError:
                    pass
            try:
                conn.close()
            except OSError:
                pass


class MimeSelectionTest(unittest.TestCase):
    def test_prefers_utf8_text_plain_over_plain_and_legacy(self) -> None:
        self.assertEqual(
            MOD.pick_text_mime(["text/html", "STRING", "text/plain", "text/plain;charset=utf-8"]),
            ("text/plain;charset=utf-8", "utf-8"),
        )
        self.assertEqual(
            MOD.pick_text_mime(["text/html", "text/plain; charset=UTF-8"]),
            ("text/plain; charset=UTF-8", "utf-8"),
        )

    def test_accepts_plain_utf8_string_and_string_fallbacks(self) -> None:
        self.assertEqual(MOD.pick_text_mime(["text/html", "text/plain"]), ("text/plain", "utf-8"))
        self.assertEqual(MOD.pick_text_mime(["UTF8_STRING"]), ("UTF8_STRING", "utf-8"))
        self.assertEqual(MOD.pick_text_mime(["STRING"]), ("STRING", "latin-1"))
        self.assertEqual(MOD.pick_text_mime(["TEXT"]), ("TEXT", "utf-8"))

    def test_rejects_images_html_only_and_file_lists(self) -> None:
        self.assertIsNone(MOD.pick_text_mime(["image/png", "image/jpeg"]))
        self.assertIsNone(MOD.pick_text_mime(["image/png", "text/html"]))
        self.assertIsNone(MOD.pick_text_mime(["text/uri-list", "application/x-kde-cutselection"]))
        self.assertIsNone(MOD.pick_text_mime([]))


class WaylandProtocolTest(unittest.TestCase):
    def test_reads_plain_text_from_rich_html_clipboard(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-test"
            srv = FakeWaylandClipboardServer(
                sock_path,
                selection_payloads={
                    "text/html": b"<b>Caf\xc3\xa9</b>",
                    "text/plain;charset=utf-8": "Café crème\nline 2".encode("utf-8"),
                },
            )
            srv.start()
            try:
                res = MOD.read_wayland_clipboard(wayland_display="wayland-test", runtime_dir=tmp)
            finally:
                srv.stop()
        self.assertEqual(res, {"status": "text", "text": "Café crème\nline 2"})
        self.assertEqual(srv.bound_managers, ["ext_data_control_manager_v1"])
        self.assertEqual(srv.received_mimes, ["text/plain;charset=utf-8"])

    def test_rejects_image_only_clipboard(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-test"
            srv = FakeWaylandClipboardServer(
                sock_path,
                selection_payloads={"image/png": b"\x89PNG\r\n\x1a\n"},
            )
            srv.start()
            try:
                res = MOD.read_wayland_clipboard(wayland_display="wayland-test", runtime_dir=tmp)
            finally:
                srv.stop()
        self.assertEqual(res, {"status": "no_text"})
        self.assertEqual(srv.received_mimes, [])

    def test_rejects_image_plus_html_without_plain_text(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-test"
            srv = FakeWaylandClipboardServer(
                sock_path,
                selection_payloads={"image/png": b"\x89PNG", "text/html": b'<img src="x">'},
            )
            srv.start()
            try:
                res = MOD.read_wayland_clipboard(wayland_display="wayland-test", runtime_dir=tmp)
            finally:
                srv.stop()
        self.assertEqual(res, {"status": "no_text"})
        self.assertEqual(srv.received_mimes, [])

    def test_rejects_uri_list_only_clipboard(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-test"
            srv = FakeWaylandClipboardServer(
                sock_path,
                selection_payloads={"text/uri-list": b"file:///tmp/shot.png\r\n"},
            )
            srv.start()
            try:
                res = MOD.read_wayland_clipboard(wayland_display="wayland-test", runtime_dir=tmp)
            finally:
                srv.stop()
        self.assertEqual(res, {"status": "no_text"})

    def test_ignores_primary_selection_when_clipboard_has_image(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-test"
            srv = FakeWaylandClipboardServer(
                sock_path,
                primary_payloads={"text/plain;charset=utf-8": b"highlighted primary text"},
                selection_payloads={"image/png": b"\x89PNG"},
            )
            srv.start()
            try:
                res = MOD.read_wayland_clipboard(wayland_display="wayland-test", runtime_dir=tmp)
            finally:
                srv.stop()
        self.assertEqual(res, {"status": "no_text"})

    def test_empty_selection_and_empty_text(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-test"
            srv = FakeWaylandClipboardServer(sock_path, selection_payloads=None)
            srv.start()
            try:
                res = MOD.read_wayland_clipboard(wayland_display="wayland-test", runtime_dir=tmp)
            finally:
                srv.stop()
        self.assertEqual(res, {"status": "empty"})

        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-test"
            srv = FakeWaylandClipboardServer(sock_path, selection_payloads={"text/plain": b""})
            srv.start()
            try:
                res = MOD.read_wayland_clipboard(wayland_display="wayland-test", runtime_dir=tmp)
            finally:
                srv.stop()
        self.assertEqual(res, {"status": "empty"})

    def test_respects_password_manager_secret_hint(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-test"
            srv = FakeWaylandClipboardServer(
                sock_path,
                selection_payloads={
                    "text/plain;charset=utf-8": b"super-secret-password",
                    "x-kde-passwordManagerHint": b"secret",
                },
            )
            srv.start()
            try:
                res = MOD.read_wayland_clipboard(wayland_display="wayland-test", runtime_dir=tmp)
            finally:
                srv.stop()
        self.assertEqual(res, {"status": "secret"})
        self.assertEqual(srv.received_mimes, ["x-kde-passwordManagerHint"])

    def test_falls_back_to_zwlr_data_control_manager(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-test"
            srv = FakeWaylandClipboardServer(
                sock_path,
                manager_ifaces=("zwlr_data_control_manager_v1",),
                selection_payloads={"text/plain": b"Plasma 6.7 wlr text"},
            )
            srv.start()
            try:
                res = MOD.read_wayland_clipboard(wayland_display="wayland-test", runtime_dir=tmp)
            finally:
                srv.stop()
        self.assertEqual(res, {"status": "text", "text": "Plasma 6.7 wlr text"})
        self.assertEqual(srv.bound_managers, ["zwlr_data_control_manager_v1"])

    def test_string_trailing_nul_stripped_and_embedded_nul_rejected(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-test"
            srv = FakeWaylandClipboardServer(sock_path, selection_payloads={"STRING": b"hello\x00"})
            srv.start()
            try:
                res = MOD.read_wayland_clipboard(wayland_display="wayland-test", runtime_dir=tmp)
            finally:
                srv.stop()
        self.assertEqual(res, {"status": "text", "text": "hello"})

        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-test"
            srv = FakeWaylandClipboardServer(sock_path, selection_payloads={"text/plain": b"bad\x00binary"})
            srv.start()
            try:
                res = MOD.read_wayland_clipboard(wayland_display="wayland-test", runtime_dir=tmp)
            finally:
                srv.stop()
        self.assertEqual(res, {"status": "no_text"})

    def test_enforces_size_limit_and_timeout(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-test"
            srv = FakeWaylandClipboardServer(sock_path, selection_payloads={"text/plain": b"A" * 2048})
            srv.start()
            try:
                res = MOD.read_wayland_clipboard(wayland_display="wayland-test", runtime_dir=tmp, max_bytes=1024)
            finally:
                srv.stop()
        self.assertEqual(res, {"status": "error", "code": "too_large"})

        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-test"
            srv = FakeWaylandClipboardServer(sock_path, selection_payloads={"text/plain": b"late"}, stall_receive=True)
            srv.start()
            try:
                res = MOD.read_wayland_clipboard(wayland_display="wayland-test", runtime_dir=tmp, timeout_s=0.15)
            finally:
                srv.stop()
        self.assertEqual(res, {"status": "error", "code": "timeout"})

    def test_unavailable_without_socket_or_manager(self) -> None:
        self.assertEqual(
            MOD.read_wayland_clipboard(wayland_display="", runtime_dir=""),
            {"status": "error", "code": "unavailable"},
        )
        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-test"
            srv = FakeWaylandClipboardServer(sock_path, manager_ifaces=())
            srv.start()
            try:
                res = MOD.read_wayland_clipboard(wayland_display="wayland-test", runtime_dir=tmp)
            finally:
                srv.stop()
        self.assertEqual(res, {"status": "error", "code": "unavailable"})

    def test_cli_outputs_pure_ascii_json_for_unicode(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pf-clip-plain-") as tmp:
            sock_path = Path(tmp) / "wayland-cli"
            srv = FakeWaylandClipboardServer(
                sock_path,
                selection_payloads={
                    "text/html": b"<p>Caf\xc3\xa9</p>",
                    "text/plain;charset=utf-8": "Café — plain".encode("utf-8"),
                },
            )
            srv.start()
            try:
                env = dict(os.environ, XDG_RUNTIME_DIR=tmp, WAYLAND_DISPLAY="wayland-cli", LC_ALL="C")
                proc = subprocess.run(
                    [sys.executable, str(HELPER_PATH), "read"],
                    capture_output=True,
                    text=True,
                    timeout=10,
                    env=env,
                    check=True,
                )
            finally:
                srv.stop()
        self.assertTrue(proc.stdout.isascii())
        self.assertEqual(json.loads(proc.stdout), {"status": "text", "text": "Café — plain"})


if __name__ == "__main__":
    unittest.main()
