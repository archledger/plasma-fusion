# Captive-portal sign-in resolver (`plasma-fusion-portal-login`)

Last edited 2026-12-16.

Quick Settings' Wi-Fi drill-down (`org.plasmafusion.quicksettings`) shows a captive-portal sign-in
card whenever NetworkManager's cached connectivity state reports `NM_CONNECTIVITY_PORTAL` (2).
Clicking **Sign in** runs `plasma-fusion-portal-login resolve` to discover the network's real
sign-in URL over plain HTTP (or RFC 8910 / RFC 8908 CAPPORT) before handing the validated URL to
the user's default browser.

## Why stock browser launches fail on Fedora, Arch and GNOME

NetworkManager detects captive portals by issuing a plain-HTTP request to its configured
`ConnectivityCheckUri` (`http://fedoraproject.org/static/hotspot.txt` on Fedora,
`http://ping.archlinux.org/nm-check.txt` on Arch,
`http://nmcheck.gnome.org/check_network_status.txt` on GNOME) using `libcurl`
(`src/core/nm-connectivity.c`), which does not enforce browser HSTS preload lists.

KDE's native `Network Management -> Log in` notification (`plasma-nm`,
`kded/connectivitymonitor.cpp`) passes `NetworkManager::connectivityCheckUri()` straight to the
default browser. Verified against Chromium's `net/http/transport_security_state_static.json` and
live HTTPS response headers on 2026-12-15:

| Distribution endpoint | HSTS preloaded (`includeSubDomains`) | Result when opened in Chrome / Firefox behind a portal |
|---|---|---|
| `http://fedoraproject.org/static/hotspot.txt` | Yes (`fedoraproject.org`) | Upgraded to `https://` before port-80 traffic leaves the host (`ERR_ADDRESS_UNREACHABLE`) |
| `http://ping.archlinux.org/nm-check.txt` | Yes (`archlinux.org`) | Upgraded to `https://` before port-80 traffic leaves the host |
| `http://nmcheck.gnome.org/check_network_status.txt` | Yes (`gnome.org`) | Upgraded to `https://` before port-80 traffic leaves the host |
| `http://networkcheck.kde.org/` | No (`kde.org` not preloaded; no HTTPS HSTS header) | Reaches port 80 cleanly; returns `200 OK`, `X-NetworkManager-Status: online` and body `OK` when online |

Even on a non-HSTS plain-HTTP IP such as `http://192.168.180.1/`, browsers with HTTPS-First Mode
enabled interpose a warning before sending plain HTTP, whereas cloud portals (Cisco Meraki, Aruba,
UniFi, Cisco ISE) redirect port-80 requests directly to a real HTTPS splash page such as
`https://na.network-auth.com/splash/...`.

## How `plasma-fusion-portal-login` works

```
plasma-fusion-portal-login resolve [--probe-uri URI] [--fallback-uri URI] [--capport-uri URI]
                                   [--no-dbus] [--timeout SECONDS]
```

The helper runs **only** when the user explicitly clicks **Sign in** in Quick Settings. Opening
the Wi-Fi page makes zero network probes (`services/PortalStatus.qml`).

1. **RFC 8910 / RFC 8908 CAPPORT (when exposed):** Reads NetworkManager's `PrimaryConnection` and
   its `Dhcp4Config.Options` / `Dhcp6Config.Options` over D-Bus via
   `busctl --system --json=short -- get-property` (checking `default_url`, `captive_portal`,
   `captive_portal_uri`, `v4_captive_portal`, `v6_captive_portal` in DHCPv4-then-DHCPv6 order).
   Skips `urn:ietf:params:capport:unrestricted` and non-HTTPS or invalid values so an unusable
   option on one address family does not mask a valid HTTPS CAPPORT endpoint on the other.
   Requires an `https://` API URI with strict TLS verification (`ssl.create_default_context()`,
   TLS 1.2 minimum), no redirects, no cookies, bounded budget (at most half the remaining timeout,
   capped at 2 s when HTTP fallback probes are configured), 64 KiB body cap and
   `Accept: application/captive+json`. Returns `{"status":"online"}` when `captive` is `false`, or
   `{"status":"open","url":"..."}` when `captive` is `true` and `user-portal-url` is a valid HTTPS
   URL. Any failure, malformed or deeply nested JSON, or timeout falls through to step 2 per RFC
   8908 section 4.1 with the reserved HTTP budget intact.
2. **Plain-HTTP interception probe:** Probes NetworkManager's `ConnectivityCheckUri` (when
   `http://`) directly with Python's `http.client.HTTPConnection` (no HSTS preload, no proxy, no
   cookies, no automatic redirect following, absolute 4 s wall-clock deadline enforced across
   connect, request, response headers and chunked `read1` body reads, 64 KiB read cap and bounded
   gzip decompression).
   - `204 No Content`, `X-NetworkManager-Status: online`, or expected online bodies (`OK`,
     `NetworkManager is online`, Apple `Success`, Firefox `success`) -> returns
     `{"status":"online"}`. Quick Settings opens no browser and calls NetworkManager's
     `CheckConnectivity()` once to refresh its stale cached state.
   - `301`/`302`/`303`/`307`/`308` with `Location` -> resolves relative URLs, validates strictly,
     and returns `{"status":"open","url":"..."}`. If `Location` targets an HSTS-preloaded probe
     host (for example a relative `/login` on `fedoraproject.org`) or an HTTPS probe endpoint,
     retries once against `http://networkcheck.kde.org/`.
   - `200 OK` or `511 Network Authentication Required` HTML -> parses `<meta http-equiv="refresh">`
     via `html.parser.HTMLParser` and static literal `location` assignments inside `<script>`
     blocks without executing scripts. If inline HTML has no redirect URL, returns the probed URI
     itself when it already passes non-HSTS plain-HTTP validation, and falls back to
     `http://networkcheck.kde.org/` when the primary probe is on an HSTS-preloaded host.
3. **Structured JSON handoff:** Prints one JSON object on stdout. Quick Settings
   (`services/PortalLogin.qml` and `contents/code/portal.js`) invokes the helper through a fixed
   constant lookup command with zero interpolated arguments, fences every attempt with a monotonic
   generation counter, a 12 s non-repeating safety watchdog timer and live connection context
   (`kind`, `ssid`, `wifiEnabled`, `PrimaryConnection`), re-validates any returned URL in
   JavaScript (defense in depth), and opens it with `Qt.openUrlExternally(url)` (no shell).

## Security boundaries

- **Zero passive network I/O:** Opening or viewing the Wi-Fi page triggers zero HTTP probes and
  zero `CheckConnectivity()` calls.
- **No command injection (CWE-78):** No network-supplied string ever enters a shell command.
- **Strict URL allowlist (CWE-20 / SSRF):** Allows only `https://` and `http://` (HTTPS only for
  CAPPORT). Rejects control characters, whitespace, backslashes, credentials (`user@host`),
  length > 2048 UTF-8 bytes, non-HTTP schemes (`javascript:`, `file:`, `data:`, `blob:`, `ftp:`,
  `chrome:`, `about:`), loopback/unspecified/multicast/IPv4-mapped loopback/numeric-shorthand IP
  bypasses (`127.0.0.1`, `::1`, `localhost`, `::ffff:127.0.0.1`, `0x7f000001`, `2130706433`,
  `127.1`), HSTS-preloaded probe domains over `http://` and connectivity-check domains over
  `https://`.
- **Strict TLS and zero persistence:** Never weakens TLS verification, never stores or sends
  cookies or credentials, and never modifies `/etc/NetworkManager/`, VPN, DNS or browser security
  settings.

## Optional Fedora / Arch / GNOME drop-in for KDE's stock notification

Plasma Fusion never edits `/etc/NetworkManager/`. Users on Fedora, Arch or GNOME-configured
systems who also want KDE's stock **Network Management -> Log in** notification to avoid
HSTS-preloaded probe hosts can optionally add a local NetworkManager drop-in:

```ini
# /etc/NetworkManager/conf.d/99-connectivity-non-hsts.conf
[connectivity]
uri=http://networkcheck.kde.org/
response=OK
```

Then reload NetworkManager (`sudo systemctl reload NetworkManager`). To restore the distribution
default, remove the file and run `sudo systemctl reload NetworkManager` again.

## Packaging

- Staged by `tools/build.d/68-portal-login.sh` to
  `$STAGE/.local/libexec/plasma-fusion/plasma-fusion-portal-login`.
- Installed by `packaging/install-tree.sh` into `/usr/libexec/plasma-fusion/` (Fedora, Debian,
  Ubuntu, KDE neon), `/usr/lib/plasma-fusion/` (Arch) and `$out/libexec/plasma-fusion/` (NixOS,
  wrapped with `pkgs.systemd` on `PATH`).
- Zero new runtime or build dependencies: uses Python 3 standard library and `busctl` (already
  required on every channel).

## Tests

```sh
python3 packages/portal-login/tests/portal_login_test.py
node packages/plasmoids/org.plasmafusion.quicksettings/tests/portal.test.js
QT_QPA_PLATFORM=offscreen dbus-run-session \
  --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
  python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/portal_status_test.py
QT_QPA_PLATFORM=offscreen dbus-run-session \
  --config-file=packages/kwin/tests/offscreen/session-bus.conf -- \
  python3 packages/plasmoids/org.plasmafusion.quicksettings/tests/portal_login_qml_test.py
```

ClusterFuzzLite fuzzing (`fuzz/portal_login_fuzzer.py`, dictionary `fuzz/portal_login_fuzzer.dict`,
seed corpus `fuzz/corpus/portal_login_fuzzer/`, triggered on pull requests by
`.github/workflows/cflite-pr.yml` and built by `.clusterfuzzlite/build.sh`) exercises
`validate_url`, HTML/JS redirect extraction (`extract_html_redirects`, `_extract_meta_refresh_url`,
`_tokenize_js`, `_extract_js_redirects`), `parse_capport_response` and `decode_gzip_bounded` on
arbitrary bytes, asserting all URL allowlist, CAPPORT schema and `MAX_BODY_BYTES` invariants.
`packages/portal-login/tests/portal_login_test.py` also replays the seed corpus and adversarial
payloads through `TestOneInput` offline.
