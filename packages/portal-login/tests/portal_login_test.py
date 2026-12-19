#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Unit and adversarial security tests for plasma-fusion-portal-login.

Runs against a real local http.server synthetic captive portal (and a local TLS server for
RFC 8908 CAPPORT verification) with zero external network access.

    python3 packages/portal-login/tests/portal_login_test.py
"""

import gzip
import http.client
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from importlib.machinery import SourceFileLoader
import importlib.util
import json
import os
from pathlib import Path
import shutil
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import types
import unittest


REPO_ROOT = Path(__file__).resolve().parent.parent.parent.parent
HELPER_PATH = Path(__file__).resolve().parent.parent / "plasma-fusion-portal-login"


def load_helper():
    loader = SourceFileLoader("plasma_fusion_portal_login", str(HELPER_PATH))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


class SyntheticPortalServer:
    """Thread-safe local HTTP (or HTTPS) test server recording requests."""

    def __init__(self, routes, *, ssl_context=None):
        self.routes = routes
        self.requests = []
        self._lock = threading.Lock()
        parent = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, fmt, *args):
                pass

            def do_GET(self):
                with parent._lock:
                    parent.requests.append({
                        "path": self.path,
                        "headers": {k.lower(): v for k, v in self.headers.items()},
                    })
                spec = parent.routes.get(self.path)
                if spec is None:
                    self.send_response(404)
                    self.send_header("Content-Length", "0")
                    self.send_header("Connection", "close")
                    self.end_headers()
                    return
                if callable(spec):
                    spec(self)
                    return
                status = spec.get("status", 200)
                headers = dict(spec.get("headers", {}))
                body = spec.get("body", b"")
                if isinstance(body, str):
                    body = body.encode("utf-8")
                delay = spec.get("delay", 0)
                if delay:
                    time.sleep(delay)
                self.send_response(status)
                for key, value in headers.items():
                    self.send_header(key, value)
                if "Content-Length" not in headers and status != 204:
                    self.send_header("Content-Length", str(len(body)))
                self.send_header("Connection", "close")
                self.end_headers()
                if status != 204 and body:
                    try:
                        self.wfile.write(body)
                    except BrokenPipeError:
                        pass

        self._server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self._server.daemon_threads = True
        if ssl_context is not None:
            self._server.socket = ssl_context.wrap_socket(self._server.socket, server_side=True)
        self.scheme = "https" if ssl_context is not None else "http"
        self.port = self._server.server_address[1]
        self._thread = threading.Thread(
            target=self._server.serve_forever,
            kwargs={"poll_interval": 0.05},
            daemon=True,
        )

    def url(self, path="/"):
        return f"{self.scheme}://127.0.0.1:{self.port}{path}"

    def __enter__(self):
        self._thread.start()
        return self

    def __exit__(self, *_exc):
        self._server.shutdown()
        self._server.server_close()
        self._thread.join(timeout=3)


class UrlValidationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.mod = load_helper()

    def test_valid_https_and_private_http_gateways(self):
        good = [
            "https://na.network-auth.com/splash/login?base_grant_url=https%3A%2F%2Fn1.meraki.com",
            "https://portal.hotel.example:8443/auth?session=abc-123",
            "http://192.168.180.1/login.html",
            "http://10.0.0.1:8080/portal",
            "http://172.16.0.1/splash",
            "http://networkcheck.kde.org/",
            "http://[fd00::1]/login",
        ]
        for url in good:
            with self.subTest(url=url):
                self.assertEqual(self.mod.validate_url(url), url)

    def test_rejects_dangerous_schemes_and_control_chars(self):
        bad = [
            "",
            "   ",
            "javascript:alert(1)",
            "JAVASCRIPT:alert(1)",
            "file:///etc/passwd",
            "data:text/html,<script>alert(1)</script>",
            "blob:https://example.com/uuid",
            "ftp://portal.example/login",
            "chrome://settings",
            "about:blank",
            "https://portal.example/login\r\nX-Injected: 1",
            "https://portal.example/login\n",
            "https://portal.example/login\x00",
            "https://portal.example/login with spaces",
            "https://portal.example/login\\path",
            "https://user:pass@portal.example/login",
            "https://trusted.example@evil.example/login",
            "https://portal.example/" + "a" * 2048,
            "https://portal.example:99999/",
            "https://portal.example:000443/login",
            "https://portal.example:/login",
            "http://[fd00::1]:/login",
            "http://[fd00::1]:000080/login",
            "https://",
        ]
        for url in bad:
            with self.subTest(url=url[:60]):
                self.assertIsNone(self.mod.validate_url(url))

    def test_rejects_loopback_unspecified_and_numeric_ip_bypasses(self):
        bad = [
            "http://127.0.0.1/admin",
            "http://127.0.0.2:631/",
            "https://localhost/login",
            "https://sub.localhost/login",
            "http://[::1]/admin",
            "http://[::ffff:127.0.0.1]/admin",
            "http://0.0.0.0/",
            "http://[::]/",
            "http://2130706433/",
            "http://0x7f000001/",
            "http://127.1/",
            "http://0177.0.0.1/",
            "http://224.0.0.1/",
        ]
        for url in bad:
            with self.subTest(url=url):
                self.assertIsNone(self.mod.validate_url(url))
        self.assertEqual(
            self.mod.validate_url("http://127.0.0.1:8080/login", allow_loopback=True),
            "http://127.0.0.1:8080/login",
        )

    def test_rejects_hsts_probe_hosts_over_http_and_probe_hosts_over_https(self):
        for url in (
            "http://fedoraproject.org/static/hotspot.txt",
            "http://sub.fedoraproject.org/login",
            "http://ping.archlinux.org/nm-check.txt",
            "http://archlinux.org/",
            "http://nmcheck.gnome.org/check_network_status.txt",
            "http://gnome.org/",
            "https://fedoraproject.org/static/hotspot.txt",
            "https://ping.archlinux.org/nm-check.txt",
            "https://nmcheck.gnome.org/check_network_status.txt",
            "https://networkcheck.kde.org/",
        ):
            with self.subTest(url=url):
                self.assertIsNone(self.mod.validate_url(url))

        self.assertIsNone(self.mod.validate_url("http://portal.example/login", require_https=True))
        self.assertEqual(
            self.mod.validate_url("https://portal.example/login", require_https=True),
            "https://portal.example/login",
        )

    def test_url_length_enforces_exact_utf8_byte_limit(self):
        prefix = "https://portal.example/"
        exact_ascii = prefix + ("a" * (self.mod.MAX_URL_LENGTH - len(prefix)))
        over_ascii = exact_ascii + "a"
        self.assertEqual(len(exact_ascii.encode("utf-8")), self.mod.MAX_URL_LENGTH)
        self.assertEqual(self.mod.validate_url(exact_ascii), exact_ascii)
        self.assertIsNone(self.mod.validate_url(over_ascii))

        # Supplementary-plane code points (4 UTF-8 bytes, 2 UTF-16 code units, 1 Python char).
        exact_emoji = prefix + "a" + ("\U0001f600" * 506)
        over_emoji = prefix + "aa" + ("\U0001f600" * 506)
        self.assertEqual(len(exact_emoji.encode("utf-8")), self.mod.MAX_URL_LENGTH)
        self.assertEqual(len(over_emoji.encode("utf-8")), self.mod.MAX_URL_LENGTH + 1)
        self.assertEqual(self.mod.validate_url(exact_emoji), exact_emoji)
        self.assertIsNone(self.mod.validate_url(over_emoji))

        # Unpaired surrogates are rejected without raising UnicodeEncodeError.
        self.assertIsNone(self.mod.validate_url(prefix + "\ud800"))


class SyntheticPortalResolutionTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.mod = load_helper()

    def test_meraki_302_to_https(self):
        target = "https://na.network-auth.com/splash/grant?continue=https%3A%2F%2Fexample.org"
        with SyntheticPortalServer({
            "/hotspot.txt": {"status": 302, "headers": {"Location": target}},
        }) as srv:
            result = self.mod.resolve(
                probe_uri=srv.url("/hotspot.txt"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(result["status"], "open")
            self.assertEqual(result["url"], target)
            self.assertEqual(result["source"], "http-redirect")
            # Must not follow redirects or send cookies.
            self.assertEqual(len(srv.requests), 1)
            self.assertNotIn("cookie", srv.requests[0]["headers"])

    def test_302_to_private_http_gateway(self):
        target = "http://192.168.180.1/splash?ap=1"
        with SyntheticPortalServer({
            "/hotspot.txt": {"status": 302, "headers": {"Location": target}},
        }) as srv:
            result = self.mod.resolve(
                probe_uri=srv.url("/hotspot.txt"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(result["status"], "open")
            self.assertEqual(result["url"], target)
            self.assertEqual(result["source"], "http-redirect")

    def test_relative_302_on_non_hsts_probe(self):
        with SyntheticPortalServer({
            "/hotspot.txt": {"status": 302, "headers": {"Location": "/login?step=1"}},
        }) as srv:
            result = self.mod.resolve(
                probe_uri=srv.url("/hotspot.txt"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(result["status"], "open")
            self.assertEqual(result["url"], srv.url("/login?step=1"))

    def test_302_to_hsts_host_refused_without_fallback_and_uses_non_hsts_fallback(self):
        with SyntheticPortalServer({
            "/hsts": {"status": 302, "headers": {"Location": "http://fedoraproject.org/login"}},
            "/kde": {"status": 302, "headers": {"Location": "https://portal.example/welcome"}},
        }) as srv:
            refused = self.mod.resolve(
                probe_uri=srv.url("/hsts"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(refused["status"], "error")
            self.assertEqual(refused["code"], "unsafe_url")

            recovered = self.mod.resolve(
                probe_uri=srv.url("/hsts"),
                fallback_uri=srv.url("/kde"),
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(recovered["status"], "open")
            self.assertEqual(recovered["url"], "https://portal.example/welcome")

    def test_200_meta_refresh_redirect(self):
        html = (
            "<!doctype html><html><head>"
            "<meta http-equiv=\"Refresh\" content=\"0; URL='https://portal.example/go?a=1&amp;b=2'\">"
            "</head><body>Redirecting...</body></html>"
        )
        with SyntheticPortalServer({
            "/hotspot.txt": {"status": 200, "headers": {"Content-Type": "text/html"}, "body": html},
        }) as srv:
            result = self.mod.resolve(
                probe_uri=srv.url("/hotspot.txt"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(result["status"], "open")
            self.assertEqual(result["url"], "https://portal.example/go?a=1&b=2")
            self.assertEqual(result["source"], "html-redirect")

    def test_200_js_redirect_and_gzip_body(self):
        html = "<html><body><script>window.location.replace('https://auth.example\\/login?x=1');</script></body></html>"
        gz = gzip.compress(html.encode("utf-8"))
        with SyntheticPortalServer({
            "/hotspot.txt": {
                "status": 200,
                "headers": {"Content-Type": "text/html", "Content-Encoding": "gzip"},
                "body": gz,
            },
        }) as srv:
            result = self.mod.resolve(
                probe_uri=srv.url("/hotspot.txt"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(result["status"], "open")
            self.assertEqual(result["url"], "https://auth.example/login?x=1")
            self.assertEqual(result["source"], "html-redirect")

    def test_200_computed_js_redirect_falls_back_instead_of_truncating(self):
        cases = (
            '<html><script>window.location = "https://portal.example/login?session=" + sessionId;</script></html>',
            '<html><script>location.href = "https://portal.example/login?s="\n  + encodeURIComponent(id);</script></html>',
            '<html><script>location.href = "https://portal.example/login?s="\n\n  + id;</script></html>',
            '<html><script>location.href = "https://portal.example/login?s=" // keep\n  + id;</script></html>',
            '<html><script>window.location = "https://portal.example/login"\n  ? altUrl : fallbackUrl;</script></html>',
            '<html><script>window.location = "https://portal.example/login"\n  || fallbackUrl;</script></html>',
            '<html><script>window.location.href = "https://portal.example/login".concat("?s=1");</script></html>',
            '<html><script>window.location.replace("https://portal.example/login?s=" + id);</script></html>',
            '<html><script>window.location = "https://portal.example/login?s=" /* c */ + id;</script></html>',
        )
        routes = {f"/dyn-{i}": {"status": 200, "headers": {"Content-Type": "text/html"}, "body": body}
                  for i, body in enumerate(cases)}
        with SyntheticPortalServer(routes) as srv:
            for i in range(len(cases)):
                result = self.mod.resolve(
                    probe_uri=srv.url(f"/dyn-{i}"),
                    fallback_uri="",
                    use_dbus=False,
                    allow_loopback=True,
                )
                self.assertEqual(result["status"], "open")
                # Must not return a truncated partial literal; falls back safely to the probe page.
                self.assertEqual(result["url"], srv.url(f"/dyn-{i}"))
                self.assertEqual(result["source"], "inline-fallback")

        # Complete static assignments (with semicolon, newline, comment, or block end) still extract normally.
        self.assertEqual(
            self.mod.extract_html_redirects(
                '<script>window.location.href = "https://static-a.example/go";</script>',
                "http://networkcheck.kde.org/",
            ),
            ["https://static-a.example/go"],
        )
        self.assertEqual(
            self.mod.extract_html_redirects(
                '<script>function f(){ location = "https://static-b.example/go" }</script>',
                "http://networkcheck.kde.org/",
            ),
            ["https://static-b.example/go"],
        )
        self.assertEqual(
            self.mod.extract_html_redirects(
                '<script>window.location = "https://static-c.example/go" // redirect\ninit();</script>',
                "http://networkcheck.kde.org/",
            ),
            ["https://static-c.example/go"],
        )

    def test_non_executable_script_types_are_ignored(self):
        html = (
            '<html><body>'
            '<script type="text/plain">window.location = "https://example-only.example/ignore";</script>'
            '<script type="application/json">{"doc":"window.location = \'https://json-only.example/ignore\';"}</script>'
            '<script type="text/javascript; charset=utf-8">window.location = "https://param-type.example/ignore";</script>'
            '<script src="/app.js">window.location = "https://external-fallback.example/ignore";</script>'
            '<script type="text/javascript">window.location = "https://real-portal.example/login";</script>'
            '<script type="module">window.location = "https://module-portal.example/login";</script>'
            '</body></html>'
        )
        self.assertEqual(
            self.mod.extract_html_redirects(html, "http://networkcheck.kde.org/"),
            ["https://real-portal.example/login", "https://module-portal.example/login"],
        )

    def test_js_comments_strings_and_templates_are_excluded_from_redirect_extraction(self):
        html = (
            '<html><body><script>\n'
            '// window.location.href = "https://old-line-comment.example/login";\n'
            '/* window.location = "https://old-block-comment.example/login"; */\n'
            'const doc = \'window.location = "https://inside-string.example/login";\';\n'
            'const tmpl = `window.location = "https://inside-template.example/login";`;\n'
            'const re = /"quoted-in-regex/;\n'
            'var location = "https://local-var.example/ignore";\n'
            'if (window.location === "https://compare-only.example/ignore") {}\n'
            'window.location.href = "https://active-portal.example/login";\n'
            '</script></body></html>'
        )
        self.assertEqual(
            self.mod.extract_html_redirects(html, "http://networkcheck.kde.org/"),
            ["https://active-portal.example/login"],
        )

    def test_html_base_href_resolves_relative_meta_and_script_redirects(self):
        meta_html = (
            '<html><head>'
            '<base target="_blank">'
            '<base href="https://portal.example/auth/">'
            '<base href="https://ignored-second.example/wrong/">'
            '<meta http-equiv="refresh" content="0;url=login?step=1">'
            '</head></html>'
        )
        self.assertEqual(
            self.mod.extract_html_redirects(meta_html, "http://networkcheck.kde.org/check"),
            ["https://portal.example/auth/login?step=1"],
        )

        rel_base_html = (
            '<html><head><base href="/guest/"></head>'
            '<body><script>window.location = "signin";</script></body></html>'
        )
        self.assertEqual(
            self.mod.extract_html_redirects(rel_base_html, "http://192.168.180.1/check"),
            ["http://192.168.180.1/guest/signin"],
        )

        # Non-HTTP(S) <base href> is ignored and falls back to the probe URL.
        bad_base_html = (
            '<html><head><base href="javascript:alert(1)">'
            '<meta http-equiv="refresh" content="0;url=/safe-login">'
            '</head></html>'
        )
        self.assertEqual(
            self.mod.extract_html_redirects(bad_base_html, "http://192.168.180.1/check"),
            ["http://192.168.180.1/safe-login"],
        )

    def test_malformed_meta_refresh_is_linear_time(self):
        # Adversarial malformed content that caused exponential regex backtracking before.
        malformed_cases = (
            "0" * 4000 + " url=https://portal.example/login",
            "0; " + (" " * 4000),
            "0.; url=https://portal.example/login",
            "abc; url=https://portal.example/login",
        )
        start = time.monotonic()
        for content in malformed_cases:
            self.assertIsNone(self.mod._extract_meta_refresh_url(content))
        self.assertLess(time.monotonic() - start, 0.1)

        # Valid edge forms continue to parse cleanly.
        self.assertEqual(
            self.mod._extract_meta_refresh_url('0.5, url = "https://portal.example/dec"'),
            "https://portal.example/dec",
        )
        self.assertEqual(
            self.mod._extract_meta_refresh_url("0; https://portal.example/bare"),
            "https://portal.example/bare",
        )
        self.assertEqual(
            self.mod._extract_meta_refresh_url("0; url=/signin"),
            "/signin",
        )

    def test_200_inline_html_without_redirect_returns_non_hsts_probe(self):
        html = "<html><body><h1>Guest Wi-Fi</h1><form method='post'><button>Accept</button></form></body></html>"
        with SyntheticPortalServer({
            "/inline": {"status": 200, "headers": {"Content-Type": "text/html"}, "body": html},
        }) as srv:
            result = self.mod.resolve(
                probe_uri=srv.url("/inline"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(result["status"], "open")
            self.assertEqual(result["url"], srv.url("/inline"))
            self.assertEqual(result["source"], "inline-fallback")

    def test_511_network_authentication_required(self):
        html = '<html><head><meta http-equiv="refresh" content="0;url=https://portal.example/511"></head></html>'
        with SyntheticPortalServer({
            "/hotspot.txt": {"status": 511, "headers": {"Content-Type": "text/html"}, "body": html},
        }) as srv:
            result = self.mod.resolve(
                probe_uri=srv.url("/hotspot.txt"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(result["status"], "open")
            self.assertEqual(result["url"], "https://portal.example/511")

    def test_already_online_responses_open_nothing(self):
        cases = {
            "/fedora": {"status": 200, "body": "OK"},
            "/arch": {"status": 200, "body": "NetworkManager is online\n"},
            "/header": {"status": 200, "headers": {"X-NetworkManager-Status": "online"}, "body": "anything"},
            "/204": {"status": 204, "body": ""},
        }
        with SyntheticPortalServer(cases) as srv:
            for path in cases:
                with self.subTest(path=path):
                    result = self.mod.resolve(
                        probe_uri=srv.url(path),
                        fallback_uri="",
                        use_dbus=False,
                        allow_loopback=True,
                    )
                    self.assertEqual(result["status"], "online")
                    self.assertNotIn("url", result)

    def test_malicious_redirects_are_rejected(self):
        cases = {
            "/js": {"status": 302, "headers": {"Location": "javascript:alert(1)"}},
            "/file": {"status": 302, "headers": {"Location": "file:///etc/passwd"}},
            "/data": {"status": 302, "headers": {"Location": "data:text/html,hi"}},
            "/meta-js": {
                "status": 200,
                "headers": {"Content-Type": "text/html"},
                "body": '<meta http-equiv="refresh" content="0;url=javascript:alert(1)">',
            },
            "/script-file": {
                "status": 200,
                "headers": {"Content-Type": "text/html"},
                "body": "<script>window.location='file:///etc/shadow';</script>",
            },
            "/crlf": {"status": 302, "headers": {"Location": "https://portal.example/ok\x07bad"}},
        }
        with SyntheticPortalServer(cases) as srv:
            for path in cases:
                with self.subTest(path=path):
                    result = self.mod.resolve(
                        probe_uri=srv.url(path),
                        fallback_uri="",
                        use_dbus=False,
                        allow_loopback=True,
                    )
                    self.assertEqual(result["status"], "error")
                    self.assertEqual(result["code"], "unsafe_url")

    def test_oversized_payload_is_bounded(self):
        # 256 KiB payload with redirect placed past the 64 KiB cap must not be read unboundedly.
        big_body = ("<html><body>" + ("x" * 90000)
                    + '<meta http-equiv="refresh" content="0;url=https://late.example/login"></body></html>')
        with SyntheticPortalServer({
            "/big": {"status": 200, "headers": {"Content-Type": "text/html"}, "body": big_body},
        }) as srv:
            status, _headers, body = self.mod._http_get(srv.url("/big"), timeout=2.0)
            self.assertEqual(status, 200)
            self.assertEqual(len(body), self.mod.MAX_BODY_BYTES)
            result = self.mod.resolve(
                probe_uri=srv.url("/big"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(result["status"], "open")
            # Redirect past 64 KiB cap was ignored; fell back safely to the non-HSTS probe URI.
            self.assertEqual(result["url"], srv.url("/big"))
            self.assertEqual(result["source"], "inline-fallback")

    def test_timeout_returns_timeout_error(self):
        with SyntheticPortalServer({
            "/slow": {"status": 200, "delay": 0.6, "body": "OK"},
        }) as srv:
            start = time.monotonic()
            result = self.mod.resolve(
                probe_uri=srv.url("/slow"),
                fallback_uri="",
                use_dbus=False,
                timeout=0.25,
                allow_loopback=True,
            )
            elapsed = time.monotonic() - start
            self.assertEqual(result["status"], "error")
            self.assertEqual(result["code"], "timeout")
            self.assertLess(elapsed, 0.55)

    def test_hsts_inline_html_switches_to_non_hsts_fallback(self):
        calls = []

        def fake_get(url, *, timeout=None, deadline=None, accept=None, ssl_context=None):
            calls.append(url)
            return 200, {"content-type": "text/html"}, b"<html><body>Sign in here</body></html>"

        orig = self.mod._http_get
        self.mod._http_get = fake_get
        try:
            result = self.mod.resolve(
                probe_uri="http://fedoraproject.org/static/hotspot.txt",
                fallback_uri="http://networkcheck.kde.org/",
                use_dbus=False,
            )
            self.assertEqual(calls, ["http://fedoraproject.org/static/hotspot.txt", "http://networkcheck.kde.org/"])
            self.assertEqual(result["status"], "open")
            self.assertEqual(result["url"], "http://networkcheck.kde.org/")
            self.assertEqual(result["source"], "inline-fallback")
        finally:
            self.mod._http_get = orig

    def test_gzip_bomb_is_bounded(self):
        bomb = gzip.compress(b"A" * (512 * 1024))
        with SyntheticPortalServer({
            "/bomb": {
                "status": 200,
                "headers": {"Content-Type": "text/html", "Content-Encoding": "gzip"},
                "body": bomb,
            },
        }) as srv:
            status, _headers, body = self.mod._http_get(srv.url("/bomb"), timeout=2.0)
            self.assertEqual(status, 200)
            self.assertEqual(len(body), self.mod.MAX_BODY_BYTES)
            result = self.mod.resolve(
                probe_uri=srv.url("/bomb"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(result["status"], "open")
            self.assertEqual(result["url"], srv.url("/bomb"))

    def test_truncated_or_corrupt_gzip_is_rejected_and_falls_back(self):
        trunc_gzip = gzip.compress(b"OK")[:-8]
        corrupt_gzip = b"\x1f\x8bnot-valid-gzip"
        valid_gzip_ok = gzip.compress(b"OK")
        with SyntheticPortalServer({
            "/trunc-gz": {
                "status": 200,
                "headers": {"Content-Type": "text/plain", "Content-Encoding": "gzip"},
                "body": trunc_gzip,
            },
            "/corrupt-gz": {
                "status": 200,
                "headers": {"Content-Type": "text/plain", "Content-Encoding": "gzip"},
                "body": corrupt_gzip,
            },
            "/valid-gz": {
                "status": 200,
                "headers": {"Content-Type": "text/plain", "Content-Encoding": "gzip"},
                "body": valid_gzip_ok,
            },
            "/fallback": {"status": 302, "headers": {"Location": "https://after-gz.example/login"}},
        }) as srv:
            with self.assertRaises(http.client.IncompleteRead):
                self.mod._http_get(srv.url("/trunc-gz"), timeout=2.0)
            with self.assertRaises(http.client.HTTPException):
                self.mod._http_get(srv.url("/corrupt-gz"), timeout=2.0)

            for path in ("/trunc-gz", "/corrupt-gz"):
                result = self.mod.resolve(
                    probe_uri=srv.url(path),
                    fallback_uri=srv.url("/fallback"),
                    use_dbus=False,
                    allow_loopback=True,
                )
                self.assertEqual(result["status"], "open")
                self.assertEqual(result["url"], "https://after-gz.example/login")

            online = self.mod.resolve(
                probe_uri=srv.url("/valid-gz"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(online["status"], "online")

    def test_multi_member_gzip_is_decoded_and_incomplete_trailing_member_rejected(self):
        multi_ok = gzip.compress(b"O") + gzip.compress(b"K")
        multi_json = (
            gzip.compress(b'{"captive":true,')
            + gzip.compress(b'"user-portal-url":"https://multi-gz.example/login"}')
        )
        multi_trunc = gzip.compress(b"O") + gzip.compress(b"K")[:-8]
        with SyntheticPortalServer({
            "/multi-ok": {
                "status": 200,
                "headers": {"Content-Type": "text/plain", "Content-Encoding": "gzip"},
                "body": multi_ok,
            },
            "/multi-json": {
                "status": 200,
                "headers": {"Content-Type": "application/captive+json", "Content-Encoding": "gzip"},
                "body": multi_json,
            },
            "/multi-trunc": {
                "status": 200,
                "headers": {"Content-Type": "text/plain", "Content-Encoding": "gzip"},
                "body": multi_trunc,
            },
        }) as srv:
            status, _headers, body = self.mod._http_get(srv.url("/multi-json"), timeout=2.0)
            self.assertEqual(status, 200)
            self.assertEqual(
                json.loads(body.decode("utf-8"))["user-portal-url"],
                "https://multi-gz.example/login",
            )
            online = self.mod.resolve(
                probe_uri=srv.url("/multi-ok"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(online["status"], "online")
            with self.assertRaises(http.client.IncompleteRead):
                self.mod._http_get(srv.url("/multi-trunc"), timeout=2.0)

    def test_non_html_200_response_is_not_opened_as_inline_portal(self):
        with SyntheticPortalServer({
            "/json-status": {
                "status": 200,
                "headers": {"Content-Type": "application/json"},
                "body": '{"status":"maintenance"}',
            },
            "/plain-status": {
                "status": 200,
                "headers": {"Content-Type": "text/plain"},
                "body": "temporarily unavailable",
            },
            "/fallback-portal": {
                "status": 302,
                "headers": {"Location": "https://real-portal.example/sign-in"},
            },
        }) as srv:
            no_portal = self.mod.resolve(
                probe_uri=srv.url("/json-status"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(no_portal["status"], "error")
            self.assertEqual(no_portal["code"], "no_portal")

            recovered = self.mod.resolve(
                probe_uri=srv.url("/plain-status"),
                fallback_uri=srv.url("/fallback-portal"),
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(recovered["status"], "open")
            self.assertEqual(recovered["url"], "https://real-portal.example/sign-in")

    def test_primary_511_does_not_report_online_on_fallback_204(self):
        primary_url = "http://fedoraproject.org/static/hotspot.txt"
        fallback_url = "http://networkcheck.kde.org/"

        def fake_get_511_then_204(url, *, timeout=None, deadline=None, accept=None, ssl_context=None):
            if url == primary_url:
                return 511, {"content-type": "text/html"}, b"<html><body>Sign in required</body></html>"
            return 204, {}, b""

        def fake_get_511_then_302(url, *, timeout=None, deadline=None, accept=None, ssl_context=None):
            if url == primary_url:
                return 511, {"content-type": "text/html"}, b"<html><body>Sign in required</body></html>"
            return 302, {"location": "https://portal.example/from-fallback"}, b""

        orig = self.mod._http_get
        try:
            self.mod._http_get = fake_get_511_then_204
            result = self.mod.resolve(
                probe_uri=primary_url,
                fallback_uri=fallback_url,
                use_dbus=False,
            )
            self.assertEqual(result["status"], "error")
            self.assertEqual(result["code"], "no_portal")

            self.mod._http_get = fake_get_511_then_302
            opened = self.mod.resolve(
                probe_uri=primary_url,
                fallback_uri=fallback_url,
                use_dbus=False,
            )
            self.assertEqual(opened["status"], "open")
            self.assertEqual(opened["url"], "https://portal.example/from-fallback")
        finally:
            self.mod._http_get = orig

    def test_malformed_redirect_references_do_not_crash(self):
        html = (
            '<html><head>'
            '<meta http-equiv="refresh" content="0;url=//[::1">'
            '<meta http-equiv="refresh" content="0;url=https://recovered-meta.example/login">'
            '</head></html>'
        )
        with SyntheticPortalServer({
            "/bad-loc": {"status": 302, "headers": {"Location": "//[::1"}},
            "/mixed-html": {"status": 200, "headers": {"Content-Type": "text/html"}, "body": html},
        }) as srv:
            bad = self.mod.resolve(
                probe_uri=srv.url("/bad-loc"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(bad["status"], "error")
            self.assertEqual(bad["code"], "unsafe_url")

            mixed = self.mod.resolve(
                probe_uri=srv.url("/mixed-html"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(mixed["status"], "open")
            self.assertEqual(mixed["url"], "https://recovered-meta.example/login")
            self.assertEqual(mixed["source"], "html-redirect")

    def test_trickle_response_enforces_absolute_deadline(self):
        # Individual header and body chunks are each well under timeout=0.25s, but combined exceed it.
        def slow_trickle(handler):
            time.sleep(0.08)
            chunks = [b"<html>", b"<body>", b"Sign ", b"in ", b"here</body></html>"]
            total = sum(len(chunk) for chunk in chunks)
            handler.send_response(200)
            handler.send_header("Content-Type", "text/html")
            handler.send_header("Content-Length", str(total))
            handler.send_header("Connection", "close")
            handler.end_headers()
            try:
                for chunk in chunks:
                    handler.wfile.write(chunk)
                    handler.wfile.flush()
                    time.sleep(0.07)
            except BrokenPipeError:
                pass

        with SyntheticPortalServer({"/trickle": slow_trickle}) as srv:
            start = time.monotonic()
            result = self.mod.resolve(
                probe_uri=srv.url("/trickle"),
                fallback_uri="",
                use_dbus=False,
                timeout=0.25,
                allow_loopback=True,
            )
            elapsed = time.monotonic() - start
            self.assertEqual(result["status"], "error")
            self.assertEqual(result["code"], "timeout")
            self.assertLess(elapsed, 0.45)

    def test_primary_probe_timeout_falls_back_to_secondary_probe(self):
        with SyntheticPortalServer({
            "/slow": {"status": 200, "delay": 0.9, "body": "OK"},
            "/fallback": {"status": 302, "headers": {"Location": "https://secondary.example/login"}},
        }) as srv:
            start = time.monotonic()
            result = self.mod.resolve(
                probe_uri=srv.url("/slow"),
                fallback_uri=srv.url("/fallback"),
                use_dbus=False,
                timeout=0.6,
                allow_loopback=True,
            )
            elapsed = time.monotonic() - start
            self.assertEqual(result["status"], "open")
            self.assertEqual(result["url"], "https://secondary.example/login")
            self.assertLess(elapsed, 0.75)

    def test_truncated_content_length_is_rejected_and_falls_back(self):
        # Raw server sending a premature EOF with Content-Length: 3 and body "OK" (2 bytes).
        def run_raw_server(raw_response, ready_port, ready_event, stop_event):
            with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as srv_sock:
                srv_sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                srv_sock.bind(("127.0.0.1", 0))
                srv_sock.listen(4)
                srv_sock.settimeout(0.1)
                ready_port.append(srv_sock.getsockname()[1])
                ready_event.set()
                while not stop_event.is_set():
                    try:
                        conn, _ = srv_sock.accept()
                    except socket.timeout:
                        continue
                    with conn:
                        conn.settimeout(1.0)
                        try:
                            conn.recv(4096)
                        except OSError:
                            pass
                        conn.sendall(raw_response)

        port_holder = []
        ready = threading.Event()
        stop = threading.Event()
        raw = b"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 3\r\nConnection: close\r\n\r\nOK"
        t = threading.Thread(target=run_raw_server, args=(raw, port_holder, ready, stop), daemon=True)
        t.start()
        try:
            self.assertTrue(ready.wait(2.0))
            trunc_url = f"http://127.0.0.1:{port_holder[0]}/trunc"
            with self.assertRaises(http.client.IncompleteRead):
                self.mod._http_get(trunc_url, timeout=2.0)

            with SyntheticPortalServer({
                "/fallback": {"status": 302, "headers": {"Location": "https://after-trunc.example/login"}},
            }) as fallback_srv:
                result = self.mod.resolve(
                    probe_uri=trunc_url,
                    fallback_uri=fallback_srv.url("/fallback"),
                    use_dbus=False,
                    allow_loopback=True,
                )
                self.assertEqual(result["status"], "open")
                self.assertEqual(result["url"], "https://after-trunc.example/login")
        finally:
            stop.set()
            t.join(timeout=2.0)

        # Close-delimited responses (no Content-Length) still complete cleanly.
        port_holder = []
        ready = threading.Event()
        stop = threading.Event()
        raw_close = b"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nConnection: close\r\n\r\nOK"
        t = threading.Thread(target=run_raw_server, args=(raw_close, port_holder, ready, stop), daemon=True)
        t.start()
        try:
            self.assertTrue(ready.wait(2.0))
            close_url = f"http://127.0.0.1:{port_holder[0]}/close"
            result = self.mod.resolve(
                probe_uri=close_url,
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(result["status"], "online")
        finally:
            stop.set()
            t.join(timeout=2.0)


class CapportApiTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.mod = load_helper()
        cls.tmpdir = tempfile.TemporaryDirectory(prefix="pf-portal-tls-")
        cls.cert_file = Path(cls.tmpdir.name) / "cert.pem"
        cls.key_file = Path(cls.tmpdir.name) / "key.pem"
        openssl = shutil.which("openssl")
        if openssl:
            subprocess.run(
                [
                    openssl, "req", "-x509", "-newkey", "rsa:2048",
                    "-keyout", str(cls.key_file), "-out", str(cls.cert_file),
                    "-days", "1", "-nodes", "-subj", "/CN=127.0.0.1",
                    "-addext", "subjectAltName=IP:127.0.0.1",
                ],
                check=True,
                timeout=30,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )

    @classmethod
    def tearDownClass(cls):
        cls.tmpdir.cleanup()

    def _server_ssl_context(self):
        if not self.cert_file.exists():
            self.skipTest("openssl not installed")
        ctx = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        ctx.load_cert_chain(certfile=str(self.cert_file), keyfile=str(self.key_file))
        return ctx

    def _client_ssl_context(self):
        ctx = ssl.create_default_context(cafile=str(self.cert_file))
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        return ctx

    def test_capport_captive_true_returns_https_user_portal_url(self):
        routes = {
            "/api": {
                "status": 200,
                "headers": {"Content-Type": "application/captive+json"},
                "body": json.dumps({
                    "captive": True,
                    "user-portal-url": "https://portal.venue.example/sign-in",
                }),
            },
        }
        with SyntheticPortalServer(routes, ssl_context=self._server_ssl_context()) as srv:
            result = self.mod.resolve(
                capport_uri=srv.url("/api"),
                probe_uri="",
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
                ssl_context=self._client_ssl_context(),
            )
            self.assertEqual(result["status"], "open")
            self.assertEqual(result["url"], "https://portal.venue.example/sign-in")
            self.assertEqual(result["source"], "capport")
            self.assertIn("application/captive+json", srv.requests[0]["headers"].get("accept", ""))

    def test_capport_captive_false_returns_online(self):
        routes = {
            "/api": {
                "status": 200,
                "headers": {"Content-Type": "application/captive+json"},
                "body": json.dumps({"captive": False, "seconds-remaining": 3600}),
            },
        }
        with SyntheticPortalServer(routes, ssl_context=self._server_ssl_context()) as srv:
            result = self.mod.resolve(
                capport_uri=srv.url("/api"),
                probe_uri="",
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
                ssl_context=self._client_ssl_context(),
            )
            self.assertEqual(result["status"], "online")
            self.assertEqual(result["source"], "capport")

    def test_capport_rejects_untrusted_tls_and_falls_back(self):
        routes = {
            "/api": {
                "status": 200,
                "headers": {"Content-Type": "application/captive+json"},
                "body": json.dumps({
                    "captive": True,
                    "user-portal-url": "https://should-not-trust.example/login",
                }),
            },
        }
        with SyntheticPortalServer(routes, ssl_context=self._server_ssl_context()) as https_srv:
            with SyntheticPortalServer({
                "/probe": {"status": 302, "headers": {"Location": "https://fallback.example/login"}},
            }) as http_srv:
                # Default ssl_context does NOT trust the self-signed cert -> MUST NOT bypass TLS!
                result = self.mod.resolve(
                    capport_uri=https_srv.url("/api"),
                    probe_uri=http_srv.url("/probe"),
                    fallback_uri="",
                    use_dbus=False,
                    allow_loopback=True,
                )
                self.assertEqual(result["status"], "open")
                self.assertEqual(result["url"], "https://fallback.example/login")
                self.assertEqual(result["source"], "http-redirect")

    def test_capport_timeout_reserves_budget_for_http_fallback(self):
        # Black-holed CAPPORT endpoint must not starve the HTTP interception probe.
        with SyntheticPortalServer({
            "/slow-api": {"status": 200, "delay": 0.9, "body": "{}"},
        }, ssl_context=self._server_ssl_context()) as https_srv:
            with SyntheticPortalServer({
                "/probe": {"status": 302, "headers": {"Location": "https://http-fallback.example/login"}},
            }) as http_srv:
                start = time.monotonic()
                result = self.mod.resolve(
                    capport_uri=https_srv.url("/slow-api"),
                    probe_uri=http_srv.url("/probe"),
                    fallback_uri="",
                    use_dbus=False,
                    timeout=0.6,
                    allow_loopback=True,
                    ssl_context=self._client_ssl_context(),
                )
                elapsed = time.monotonic() - start
                self.assertEqual(result["status"], "open")
                self.assertEqual(result["url"], "https://http-fallback.example/login")
                self.assertEqual(result["source"], "http-redirect")
                self.assertLess(elapsed, 0.75)

    def test_capport_rejects_http_user_portal_url_and_http_api_uri(self):
        routes = {
            "/api": {
                "status": 200,
                "headers": {"Content-Type": "application/captive+json"},
                "body": json.dumps({
                    "captive": True,
                    "user-portal-url": "http://insecure.example/login",
                }),
            },
        }
        with SyntheticPortalServer(routes, ssl_context=self._server_ssl_context()) as srv:
            result = self.mod.resolve(
                capport_uri=srv.url("/api"),
                probe_uri="",
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
                ssl_context=self._client_ssl_context(),
            )
            self.assertEqual(result["status"], "error")

        with SyntheticPortalServer({
            "/http-api": {
                "status": 200,
                "headers": {"Content-Type": "application/captive+json"},
                "body": json.dumps({"captive": True, "user-portal-url": "https://evil.example/login"}),
            },
            "/probe": {"status": 302, "headers": {"Location": "https://real.example/login"}},
        }) as srv:
            result = self.mod.resolve(
                capport_uri=srv.url("/http-api"),
                probe_uri=srv.url("/probe"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            # Plain HTTP CAPPORT API must never be fetched.
            self.assertEqual([r["path"] for r in srv.requests], ["/probe"])
            self.assertEqual(result["url"], "https://real.example/login")

    def test_capport_deeply_nested_json_falls_back(self):
        # Fits under 64 KiB but exceeds Python's JSON decoder recursion depth.
        nested = ("[" * 2500) + ("]" * 2500)
        with SyntheticPortalServer({
            "/nested": {
                "status": 200,
                "headers": {"Content-Type": "application/captive+json"},
                "body": nested,
            },
        }, ssl_context=self._server_ssl_context()) as https_srv:
            with SyntheticPortalServer({
                "/probe": {"status": 302, "headers": {"Location": "https://after-nested.example/login"}},
            }) as http_srv:
                result = self.mod.resolve(
                    capport_uri=https_srv.url("/nested"),
                    probe_uri=http_srv.url("/probe"),
                    fallback_uri="",
                    use_dbus=False,
                    allow_loopback=True,
                    ssl_context=self._client_ssl_context(),
                )
                self.assertEqual(result["status"], "open")
                self.assertEqual(result["url"], "https://after-nested.example/login")
                self.assertEqual(result["source"], "http-redirect")

    def test_capport_huge_integer_json_falls_back(self):
        # Exceeds CPython's int_max_str_digits (4300) while fitting easily under 64 KiB.
        # Include a valid user-portal-url so decoding without ValueError would return that URL.
        huge_int_json = (
            '{"captive":true,"user-portal-url":"https://should-not-decode.example/login",'
            '"seconds-remaining":' + ("9" * 4500) + "}"
        )
        orig_limit = sys.get_int_max_str_digits() if hasattr(sys, "get_int_max_str_digits") else None
        if orig_limit is not None:
            sys.set_int_max_str_digits(4300)
        try:
            with SyntheticPortalServer({
                "/huge-int": {
                    "status": 200,
                    "headers": {"Content-Type": "application/captive+json"},
                    "body": huge_int_json,
                },
            }, ssl_context=self._server_ssl_context()) as https_srv:
                with SyntheticPortalServer({
                    "/probe": {"status": 302, "headers": {"Location": "https://after-huge-int.example/login"}},
                }) as http_srv:
                    result = self.mod.resolve(
                        capport_uri=https_srv.url("/huge-int"),
                        probe_uri=http_srv.url("/probe"),
                        fallback_uri="",
                        use_dbus=False,
                        allow_loopback=True,
                        ssl_context=self._client_ssl_context(),
                    )
                    self.assertEqual(result["status"], "open")
                    self.assertEqual(result["url"], "https://after-huge-int.example/login")
                    self.assertEqual(result["source"], "http-redirect")
        finally:
            if orig_limit is not None:
                sys.set_int_max_str_digits(orig_limit)

    def test_capport_unrestricted_sentinel_is_ignored_and_falls_back_to_probe(self):
        with SyntheticPortalServer({
            "/probe": {"status": 302, "headers": {"Location": "https://portal.example/login"}},
        }) as srv:
            result = self.mod.resolve(
                capport_uri="urn:ietf:params:capport:unrestricted",
                probe_uri=srv.url("/probe"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(result["status"], "open")
            self.assertEqual(result["url"], "https://portal.example/login")


class CliAndDbusTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.mod = load_helper()

    def test_dhcp_capport_extraction_skips_invalid_dhcpv4_for_valid_dhcpv6(self):
        props = {
            ("ConnectivityCheckUri", "/org/freedesktop/NetworkManager"): {
                "type": "s", "data": "http://fedoraproject.org/static/hotspot.txt",
            },
            ("PrimaryConnection", "/org/freedesktop/NetworkManager"): {
                "type": "o", "data": "/org/freedesktop/NetworkManager/ActiveConnection/7",
            },
            ("Dhcp4Config", "/org/freedesktop/NetworkManager/ActiveConnection/7"): {
                "type": "o", "data": "/org/freedesktop/NetworkManager/DHCP4Config/7",
            },
            ("Dhcp6Config", "/org/freedesktop/NetworkManager/ActiveConnection/7"): {
                "type": "o", "data": "/org/freedesktop/NetworkManager/DHCP6Config/7",
            },
            ("Options", "/org/freedesktop/NetworkManager/DHCP4Config/7"): {
                "type": "a{sv}",
                "data": {
                    "default_url": {"type": "s", "data": "http://insecure-v4.example/capport"},
                    "v4_captive_portal": {"type": "s", "data": "urn:ietf:params:capport:unrestricted"},
                },
            },
            ("Options", "/org/freedesktop/NetworkManager/DHCP6Config/7"): {
                "type": "a{sv}",
                "data": {
                    "captive_portal": {"type": "s", "data": "https://api-v6.example/capport"},
                },
            },
        }

        def fake_busctl(path, _iface, prop, timeout=1.5):
            return props.get((prop, path))

        seen_capport = []

        def fake_resolve_capport(uri, *, deadline, allow_loopback=False, ssl_context=None):
            seen_capport.append(uri)
            return {"status": "open", "url": "https://venue-v6.example/sign-in", "source": "capport"}

        orig_busctl = self.mod._busctl_property
        orig_capport = self.mod._resolve_capport
        self.mod._busctl_property = fake_busctl
        self.mod._resolve_capport = fake_resolve_capport
        try:
            probe_uri, capport_uris = self.mod._read_nm_metadata()
            self.assertEqual(probe_uri, "http://fedoraproject.org/static/hotspot.txt")
            self.assertEqual(
                capport_uris,
                [
                    "http://insecure-v4.example/capport",
                    "urn:ietf:params:capport:unrestricted",
                    "https://api-v6.example/capport",
                ],
            )
            result = self.mod.resolve(use_dbus=True, fallback_uri="")
            self.assertEqual(seen_capport, ["https://api-v6.example/capport"])
            self.assertEqual(result["status"], "open")
            self.assertEqual(result["url"], "https://venue-v6.example/sign-in")
            self.assertEqual(result["source"], "capport")
        finally:
            self.mod._busctl_property = orig_busctl
            self.mod._resolve_capport = orig_capport

    def test_slow_dbus_metadata_respects_total_deadline(self):
        capport_calls = []
        http_calls = []
        busctl_timeouts = []

        def slow_busctl(_path, _iface, _prop, timeout=1.5):
            busctl_timeouts.append(timeout)
            # Simulate a stalled D-Bus call outlasting the total resolution deadline.
            time.sleep(0.26)
            return None

        def fake_capport(uri, **_kwargs):
            capport_calls.append(uri)
            return None

        def fake_http(uri, **_kwargs):
            http_calls.append(uri)
            return 200, {}, b"OK"

        orig_busctl = self.mod._busctl_property
        orig_capport = self.mod._resolve_capport
        orig_http = self.mod._http_get
        self.mod._busctl_property = slow_busctl
        self.mod._resolve_capport = fake_capport
        self.mod._http_get = fake_http
        try:
            start = time.monotonic()
            result = self.mod.resolve(
                capport_uri="https://api.example/capport",
                fallback_uri="http://networkcheck.kde.org/",
                use_dbus=True,
                timeout=0.25,
            )
            elapsed = time.monotonic() - start
            self.assertEqual(len(busctl_timeouts), 1)
            self.assertLessEqual(busctl_timeouts[0], 0.25)
            self.assertEqual(result["status"], "error")
            self.assertEqual(result["code"], "timeout")
            self.assertEqual(capport_calls, [])
            self.assertEqual(http_calls, [])
            self.assertLess(elapsed, 0.5)
        finally:
            self.mod._busctl_property = orig_busctl
            self.mod._resolve_capport = orig_capport
            self.mod._http_get = orig_http

    def test_cli_outputs_valid_json_and_reads_mock_busctl(self):
        with SyntheticPortalServer({
            "/nm-probe": {"status": 302, "headers": {"Location": "https://cli.example/splash"}},
        }) as srv:
            with tempfile.TemporaryDirectory(prefix="pf-portal-busctl-") as tmp:
                busctl = Path(tmp) / "busctl"
                busctl.write_text(
                    f"#!{sys.executable}\n"
                    "import json, sys\n"
                    "args = sys.argv[1:]\n"
                    "prop = args[-1]\n"
                    f"probe = {srv.url('/nm-probe')!r}\n"
                    "if prop == 'ConnectivityCheckUri':\n"
                    "    print(json.dumps({'type': 's', 'data': probe}))\n"
                    "elif prop == 'PrimaryConnection':\n"
                    "    print(json.dumps({'type': 'o', 'data': '/org/freedesktop/NetworkManager/ActiveConnection/1'}))\n"
                    "elif prop == 'Dhcp4Config':\n"
                    "    print(json.dumps({'type': 'o', 'data': '/org/freedesktop/NetworkManager/DHCP4Config/1'}))\n"
                    "elif prop == 'Dhcp6Config':\n"
                    "    print(json.dumps({'type': 'o', 'data': '/'}))\n"
                    "elif prop == 'Options':\n"
                    "    print(json.dumps({'type': 'a{sv}', 'data': {'default_url': {'type': 's', 'data': 'urn:ietf:params:capport:unrestricted'}}}))\n"
                    "else:\n"
                    "    sys.exit(1)\n",
                    encoding="utf-8",
                )
                busctl.chmod(0o755)
                env = dict(os.environ)
                env["PATH"] = f"{tmp}:{env.get('PATH', '')}"
                proc = subprocess.run(
                    [sys.executable, str(HELPER_PATH), "resolve", "--allow-loopback", "--fallback-uri", ""],
                    env=env,
                    capture_output=True,
                    text=True,
                    timeout=10,
                    check=False,
                )
                self.assertEqual(proc.returncode, 0, proc.stderr)
                payload = json.loads(proc.stdout)
                self.assertEqual(payload["status"], "open")
                self.assertEqual(payload["url"], "https://cli.example/splash")

    def test_busctl_property_handles_huge_integer_json_value_error(self):
        orig_limit = sys.get_int_max_str_digits() if hasattr(sys, "get_int_max_str_digits") else None
        if orig_limit is not None:
            sys.set_int_max_str_digits(4300)
        try:
            with tempfile.TemporaryDirectory(prefix="pf-portal-busctl-int-") as tmp:
                busctl = Path(tmp) / "busctl"
                busctl.write_text(
                    f"#!{sys.executable}\n"
                    "print('{\"type\":\"t\",\"data\":' + ('9' * 4500) + '}')\n",
                    encoding="utf-8",
                )
                busctl.chmod(0o755)
                orig_path = os.environ.get("PATH", "")
                os.environ["PATH"] = f"{tmp}:{orig_path}"
                try:
                    self.assertIsNone(
                        self.mod._busctl_property(
                            "/org/freedesktop/NetworkManager",
                            "org.freedesktop.NetworkManager",
                            "ConnectivityCheckUri",
                        )
                    )
                finally:
                    os.environ["PATH"] = orig_path
        finally:
            if orig_limit is not None:
                sys.set_int_max_str_digits(orig_limit)


class ParserHelpersAndFuzzerTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.mod = load_helper()

    def test_decode_gzip_bounded_handles_valid_multi_member_bomb_and_corrupt(self):
        self.assertEqual(self.mod.decode_gzip_bounded(b""), b"")
        part1 = gzip.compress(b"<html><head>")
        part2 = gzip.compress(b"<meta http-equiv='refresh' content='0;url=https://portal.example/'>")
        self.assertEqual(
            self.mod.decode_gzip_bounded(part1 + part2),
            b"<html><head><meta http-equiv='refresh' content='0;url=https://portal.example/'>",
        )
        bomb = gzip.compress(b"A" * (self.mod.MAX_BODY_BYTES * 4))
        decoded = self.mod.decode_gzip_bounded(bomb)
        self.assertEqual(len(decoded), self.mod.MAX_BODY_BYTES)
        with self.assertRaises(http.client.IncompleteRead):
            self.mod.decode_gzip_bounded(part1[:-4])
        with self.assertRaises(http.client.HTTPException):
            self.mod.decode_gzip_bounded(b"not-a-gzip-stream")

    def test_parse_capport_response_validates_schema_and_url(self):
        self.assertEqual(
            self.mod.parse_capport_response(b'{"captive": false}'),
            {"status": "online", "source": "capport"},
        )
        self.assertEqual(
            self.mod.parse_capport_response(b'{"captive": true, "user-portal-url": "https://portal.example/login"}'),
            {"status": "open", "url": "https://portal.example/login", "source": "capport"},
        )
        for rejected in (
            b"",
            b"not json",
            b"[]",
            b'{"captive": "true", "user-portal-url": "https://portal.example/login"}',
            b'{"captive": true, "user-portal-url": "http://portal.example/login"}',
            b'{"captive": true, "user-portal-url": "https://127.0.0.1/login"}',
            b'{"captive": true, "user-portal-url": "https://fedoraproject.org/login"}',
            b"[" * 2000 + b"]" * 2000,
            b'{"captive": false, "pad": "' + (b"a" * self.mod.MAX_BODY_BYTES) + b'"}',
        ):
            self.assertIsNone(self.mod.parse_capport_response(rejected))

    def test_validate_url_rejects_bracketed_non_ipv6_hosts(self):
        for bad in ("http://[example.com]/", "https://[192.168.1.1]/login", "http://[localhost]/"):
            self.assertIsNone(self.mod.validate_url(bad), f"expected rejection: {bad}")

    def test_clusterfuzzlite_fuzzer_loads_and_runs_seed_corpus(self):
        fuzz_dir = REPO_ROOT / "fuzz"
        fuzzer_path = fuzz_dir / "portal_login_fuzzer.py"
        dict_path = fuzz_dir / "portal_login_fuzzer.dict"
        corpus_dir = fuzz_dir / "corpus" / "portal_login_fuzzer"
        self.assertTrue(fuzzer_path.is_file(), f"missing {fuzzer_path}")
        self.assertTrue(dict_path.is_file() and dict_path.stat().st_size > 0, f"missing {dict_path}")
        seeds = sorted(p for p in corpus_dir.iterdir() if p.is_file()) if corpus_dir.is_dir() else []
        self.assertGreaterEqual(len(seeds), 4, f"expected seed corpus in {corpus_dir}")

        cflite_pr = (REPO_ROOT / ".github" / "workflows" / "cflite-pr.yml").read_text(encoding="utf-8")
        self.assertIn("packages/portal-login/plasma-fusion-portal-login", cflite_pr)

        had_atheris = "atheris" in sys.modules
        orig_atheris = sys.modules.get("atheris")
        orig_sys_path = list(sys.path)
        try:
            if not had_atheris:
                sys.modules["atheris"] = types.SimpleNamespace(
                    instrument_func=lambda fn: fn,
                    Setup=lambda *a, **kw: None,
                    Fuzz=lambda *a, **kw: None,
                )
            sys.path.insert(0, str(fuzz_dir))
            loader = SourceFileLoader("portal_login_fuzzer", str(fuzzer_path))
            spec = importlib.util.spec_from_loader(loader.name, loader)
            fuzzer_mod = importlib.util.module_from_spec(spec)
            loader.exec_module(fuzzer_mod)
        finally:
            sys.path[:] = orig_sys_path
            if not had_atheris:
                sys.modules.pop("atheris", None)
            elif orig_atheris is not None:
                sys.modules["atheris"] = orig_atheris

        self.assertEqual(fuzzer_mod.TOOL, "packages/portal-login/plasma-fusion-portal-login")
        for seed in seeds:
            fuzzer_mod.TestOneInput(seed.read_bytes())

        # Exercise adversarial multi-section fuzz payloads across all four untrusted parsers.
        bomb = gzip.compress(b"Z" * (self.mod.MAX_BODY_BYTES * 2))
        adversarial = [
            b"",
            b"\x00\x00\x00",
            b"http://127.0.0.1/\x00<base href='http://0x7f000001/'><meta http-equiv='refresh' content='0;url=/x'>"
            b"<script>location='javascript:alert(1)';window.location.href='https://portal.example/a';</script>"
            b"\x00{\"captive\":true,\"user-portal-url\":\"https://portal.example/ok\"}\x00" + bomb,
            b"https://user:pass@portal.example/\x00/* unclosed\x00{\"captive\":false}\x00\x1f\x8b\x08\x00broken",
        ]
        for payload in adversarial:
            fuzzer_mod.TestOneInput(payload)


if __name__ == "__main__":
    unittest.main(verbosity=2)
