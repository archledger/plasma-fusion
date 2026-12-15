#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Unit and adversarial security tests for plasma-fusion-portal-login.

Runs against a real local http.server synthetic captive portal (and a local TLS server for
RFC 8908 CAPPORT verification) with zero external network access.

    python3 packages/portal-login/tests/portal_login_test.py
"""

import gzip
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from importlib.machinery import SourceFileLoader
import importlib.util
import json
import os
from pathlib import Path
import shutil
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import unittest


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

        def fake_get(url, *, timeout, accept=None, ssl_context=None):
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
            result = self.mod.resolve(
                probe_uri=srv.url("/bomb"),
                fallback_uri="",
                use_dbus=False,
                allow_loopback=True,
            )
            self.assertEqual(result["status"], "open")
            self.assertEqual(result["url"], srv.url("/bomb"))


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
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )

    @classmethod
    def tearDownClass(cls):
        cls.tmpdir.cleanup()

    def _server_ssl_context(self):
        if not self.cert_file.exists():
            self.skipTest("openssl not installed")
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(certfile=str(self.cert_file), keyfile=str(self.key_file))
        return ctx

    def _client_ssl_context(self):
        return ssl.create_default_context(cafile=str(self.cert_file))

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
    def test_cli_outputs_valid_json_and_reads_mock_busctl(self):
        with SyntheticPortalServer({
            "/nm-probe": {"status": 302, "headers": {"Location": "https://cli.example/splash"}},
        }) as srv:
            with tempfile.TemporaryDirectory(prefix="pf-portal-busctl-") as tmp:
                busctl = Path(tmp) / "busctl"
                busctl.write_text(
                    "#!/usr/bin/python3\n"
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


if __name__ == "__main__":
    unittest.main(verbosity=2)
