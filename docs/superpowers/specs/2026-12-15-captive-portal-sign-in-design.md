<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Captive-portal sign-in from Quick Settings

## Problem

On public Wi-Fi networks with captive portals (observed live on Fedora 44 with Cisco Meraki
`EnterpriseGuest`, 2026-12-15), three independent layers collide:

1. NetworkManager detects the captive portal (`Connectivity == 2`, `NM_CONNECTIVITY_PORTAL`) by
   probing its configured plain-HTTP `ConnectivityCheckUri` (`http://fedoraproject.org/static/hotspot.txt`
   on Fedora, `http://ping.archlinux.org/nm-check.txt` on Arch,
   `http://nmcheck.gnome.org/check_network_status.txt` on GNOME) with `libcurl`, which does not
   apply browser HSTS preload lists (`src/core/nm-connectivity.c`).
2. Clicking KDE's native `Network Management -> Log in` notification opens
   `NetworkManager::connectivityCheckUri()` directly in the default browser (`plasma-nm`
   `kded/connectivitymonitor.cpp`). Verified against Chromium `HEAD`
   `net/http/transport_security_state_static.json` and live HTTPS headers on 2026-12-15:
   `fedoraproject.org`, `archlinux.org` and `gnome.org` are all HSTS-preloaded with
   `mode: "force-https"` and `include_subdomains: true`. Chrome and Firefox upgrade the plain-HTTP
   probe URI to HTTPS before any port-80 packet leaves the host, failing with
   `ERR_ADDRESS_UNREACHABLE` or a TLS error without ever hitting the portal's HTTP interceptor.
3. Even when a user manually enters a plain-HTTP gateway address, Chrome's HTTPS-First Mode
   interposes a warning before sending plain HTTP; once allowed, modern cloud portals such as
   Cisco Meraki redirect immediately to a real HTTPS splash page (`https://na.network-auth.com/...`).

Plasma Fusion's Quick Settings Wi-Fi page currently displays only a passive text note
(`PortalStatus.qml`, `SPEC-captive-portal-status.md`) with no sign-in action, so a user who
dismissed or hit the broken native notification has no way to reach the sign-in page from Quick
Settings.

## Research findings and rejected alternatives

Upstream primary sources verified on 2026-12-15:

- **RFC 8910 / RFC 8908 (CAPPORT):** DHCPv4 option 114, DHCPv6 option 103 and IPv6 RA option 37
  advertise an HTTPS Captive Portal API URI (or the sentinel
  `urn:ietf:params:capport:unrestricted`). Querying that HTTPS API with
  `Accept: application/captive+json` returns JSON containing `captive` (boolean) and an HTTPS
  `user-portal-url`. Upstream NetworkManager (`src/core/dhcp/nm-dhcp-options.h` and
  `nm-dhcp-options.c`) defines `NM_DHCP_OPTION_DHCP4_DEFAULT_URL = 114` (`default_url`) and legacy
  option 160 (`v4_captive_portal`), both currently unrequested (`FALSE`) in the internal DHCPv4
  client (`nm-dhcp-nettools.c`), though external DHCP clients or future NetworkManager releases
  can export them on `DHCP4Config.Options` / `DHCP6Config.Options`.
- **Non-HSTS probe endpoint:** Live HTTP/HTTPS probes and Chromium's static preload list confirm
  that `kde.org` and `networkcheck.kde.org` are not HSTS-preloaded, send no
  `Strict-Transport-Security` header on HTTPS, and return `HTTP/1.1 200 OK`,
  `X-NetworkManager-Status: online` and body `OK` when genuinely online.
- **GNOME `gnome-shell-portal-helper` (`js/portalHelper/main.js`):** Uses an ephemeral WebKitGTK
  window, which requires a dedicated browser engine dependency and silently accepts invalid TLS
  certificates (`_onLoadFailedWithTlsErrors` -> `allow_tls_certificate_for_host`). Shipping a
  `QtWebEngine` or WebKitGTK portal browser inside `plasma-fusion` was rejected because it would
  pull a ~150-250 MB browser runtime into the shared `noarch`/`any` package, widen the security
  maintenance surface, violate strict TLS verification, and lose the user's password manager,
  passkeys and enterprise SSO session in their normal browser.

## Chosen architecture: smart portal resolver + default browser

Keep the passive NetworkManager status boundary completely unchanged on page open, and add an
explicit, user-triggered sign-in resolver helper paired with the user's normal browser:

1. **Zero probes on page open:** `PortalStatus.qml` continues to read only cached NetworkManager
   D-Bus properties (`GetAll` + `PropertiesChanged`) while the Wi-Fi page is open, making zero
   `CheckConnectivity` calls and zero HTTP requests until the user explicitly clicks an action.
   `PortalStatus.qml` optionally records `PrimaryConnection` from the same `GetAll` /
   `PropertiesChanged` stream (never required for `complete`, adding zero D-Bus calls) so
   network switches and same-SSID reassociations invalidate in-flight launch attempts.
2. **Standalone resolver helper (`packages/portal-login/plasma-fusion-portal-login`):** Pure Python
   3 standard library (`http.client`, `ssl`, `json`, `html.parser`, `urllib.parse`, `ipaddress`,
   `subprocess` without `shell=True`) plus `busctl` (already required on every distribution
   channel). Zero new runtime dependencies across Fedora, Arch, Debian, Ubuntu, KDE neon and
   NixOS.
   - **Stage 1 (RFC 8910 / RFC 8908 CAPPORT):** Reads `PrimaryConnection` -> `Dhcp4Config` /
     `Dhcp6Config` `Options` via `busctl --system --json=short -- get-property` (or `--capport-uri`
     in tests). Skips `urn:ietf:params:capport:unrestricted`. Requires an `https://` API URI with
     strict TLS verification (`ssl.create_default_context()`), no redirects, no cookies, 4 s
     timeout, 64 KiB body cap and `Accept: application/captive+json`. If `captive` is `false`,
     returns `status: "online"`. If `captive` is `true` and `user-portal-url` is a valid
     `https://` URL, returns `status: "open"` with that URL. Any failure falls through to Stage 2
     per RFC 8908 section 4.1.
   - **Stage 2 (Plain-HTTP interception probe):** Probes NetworkManager's `ConnectivityCheckUri`
     (if valid `http://`) directly with `http.client.HTTPConnection` (no HSTS preload, no proxy,
     no cookies, no redirect following, 4 s timeout, 64 KiB read cap, bounded gzip decompression
     when needed).
     - `204 No Content`, `X-NetworkManager-Status: online`, or known online probe bodies (`OK`,
       `NetworkManager is online`, Apple `Success`, Firefox `success`) -> returns
       `status: "online"` (do not open a browser).
     - `301`/`302`/`303`/`307`/`308` with `Location` -> resolves relative URL with `urljoin`,
       validates strictly. If it resolves to a valid HTTPS portal URL (e.g. Cisco Meraki's
       `https://na.network-auth.com/splash/...`), returns `status: "open"` immediately so the
       browser skips both HSTS and HTTPS-First Mode interstitials. If `Location` resolves to an
       HSTS-preloaded probe host over plain HTTP (e.g. relative `/login` on `fedoraproject.org`)
       or an HTTPS self-redirect to a probe host, retries once against the verified non-HSTS probe
       `http://networkcheck.kde.org/`.
     - `200 OK` or `511 Network Authentication Required` HTML -> parses with `HTMLParser` for
       `<meta http-equiv="refresh">` and static `<script>` literal `location` assignments (no code
       execution), validates strictly. If inline HTML has no redirect URL, returns a verified
       non-HSTS plain-HTTP trigger URL (`http://networkcheck.kde.org/`, re-probing it first if the
       initial probe host was HSTS-preloaded).
   - Prints one structured JSON object on stdout: `{"status": "open"|"online"|"error", ...}`.
3. **Quick Settings service (`services/PortalLogin.qml` + `contents/code/portal.js`):**
   - Invokes `plasma-fusion-portal-login resolve` via `Exec.qml` using a fixed constant shell
     lookup command with zero network-derived arguments (eliminating CWE-78 command injection).
   - Enforces single-flight execution (`portalBusy`), monotonic attempt generation fencing, and
     automatic cancellation if `captivePortal` clears, the Wi-Fi page closes, `PrimaryConnection` /
     `ssid` / `kind` / `wifiEnabled` changes, or the component is destroyed.
   - Re-validates the returned URL in `contents/code/portal.js` (defense in depth) before opening
     with `Qt.openUrlExternally(url)` (which dispatches via Qt/KIO with no shell).
   - If the helper reports `online`, opens no browser and calls `PortalStatus.requestConnectivityCheck()`
     once so NetworkManager refreshes its cached `Connectivity` state immediately.
4. **Quick Settings UI (`WifiPage.qml`):**
   - Replaces the bare text note with a Fusion-styled captive-portal card (`wifi-portal-card`)
     kept separate from Wi-Fi rows (preserving `SPEC-captive-portal-status.md`'s network-wide
     attribution honesty and working on the `Network` page without a Wi-Fi radio).
   - Displays a clear heading (`Network sign-in required`), wrapped static status text, a primary
     **Sign in** button (`Checking…` while busy), a secondary **Recheck** button (user-triggered
     single `CheckConnectivity()`, never polled on a timer), and an inline alert message on error.
   - Preserves `Disconnect`, **Other networks**, keyboard Tab order, focus restoration to Back when
     a focused card button disappears on clearance, RTL mirroring, narrow-width wrapping and
     >= 44 x 44 px touch targets.
5. **Optional Fedora user workaround (documented only):** Document the optional
   `/etc/NetworkManager/conf.d/99-connectivity-non-hsts.conf` drop-in (`uri=http://networkcheck.kde.org/`,
   `response=OK`) in `docs/parts/portal-login.md` for users who also want KDE's stock
   `Network Management` notification to stop hitting HSTS-preloaded `fedoraproject.org`. Plasma
   Fusion never modifies `/etc/NetworkManager/` automatically.

## Security and threat model

On captive Wi-Fi, the access network controls DNS, TCP port 80 and DHCP options:

- **No command injection (CWE-78):** No network-derived string ever enters a shell command. QML
  calls a constant command string (`plasma-fusion-portal-login resolve`); the helper uses
  `subprocess.run` with argument lists (`shell=False`); QML launches the validated URL via
  `Qt.openUrlExternally`.
- **Strict URL allowlist (CWE-20 / SSRF):** Only `https://` and `http://` (and `https://` only for
  RFC 8908 CAPPORT endpoints and `user-portal-url`). Rejects control characters, whitespace,
  backslashes, length > 2048, embedded `user:pass@`, non-HTTP schemes (`javascript:`, `file:`,
  `data:`, `blob:`, `ftp:`, `chrome:`, `about:`), loopback/unspecified/multicast/IPv4-mapped
  loopback/numeric-shorthand IP bypasses (`127.0.0.1`, `::1`, `localhost`, `::ffff:127.0.0.1`,
  `0x7f000001`, `2130706433`, `127.1`), HSTS-preloaded probe hosts over `http://`, and probe
  endpoints over `https://`. Validated in both Python and JavaScript (`portal.js`).
- **Strict TLS & zero state:** HTTPS CAPPORT requests use `ssl.create_default_context()` with
  certificate and hostname verification enforced (never weakened). No cookies or credentials are
  stored, read or sent.
- **Resource bounds (CWE-400):** 4 s per-request timeout, 64 KiB read cap, bounded gzip
  decompression cap, and `allow_redirects=False` (no redirect chasing).
- **No silent policy changes:** Never modifies NetworkManager configuration, VPNs, DNS or browser
  security settings.

## Packaging impact

- New helper staged by `tools/build.d/68-portal-login.sh` to
  `$STAGE/.local/libexec/plasma-fusion/plasma-fusion-portal-login`.
- Installed automatically by `packaging/install-tree.sh` into `/usr/libexec/plasma-fusion/` (Fedora,
  Debian, Ubuntu, KDE neon), `/usr/lib/plasma-fusion/` (Arch) and `$out/libexec/plasma-fusion/`
  (NixOS).
- `packaging/fedora/plasma-fusion.spec`: add `portal-login` to `%check` and
  `%{_libexecdir}/plasma-fusion/plasma-fusion-portal-login` to `%files`.
- `packaging/nix/plasma-fusion.nix`: wrap `plasma-fusion-portal-login` with `pkgs.systemd` on
  `PATH` (for `busctl`).
- `ruff.toml`: add `packages/portal-login/plasma-fusion-portal-login` to `extend-include`.
- Zero new runtime or build dependencies on any distribution channel.

## Verification plan

1. **Helper unit & adversarial suite (`packages/portal-login/tests/portal_login_test.py`):** Local
   synthetic `http.server` covering Meraki-style `302 -> https://`, relative `302 -> /login`,
   `302 -> http://<gateway>`, `200 OK` `<meta http-equiv="refresh">`, `200 OK` static JS
   redirect, `200 OK` inline HTML non-HSTS fallback, `200 OK` `OK` / `NetworkManager is online` /
   `204` / `X-NetworkManager-Status: online` (returns `online`, opens nothing), RFC 8910/8908
   CAPPORT JSON (`captive: true` + HTTPS `user-portal-url`, `captive: false`, non-HTTPS rejection,
   `unrestricted` sentinel, invalid JSON fallback), malicious schemes, CRLF/control chars,
   loopback/IPv4-shorthand rejection, oversized payload truncation, timeout, HSTS probe host
   refusal, and zero cookies / strict TLS verification.
2. **JS validator unit suite (`packages/plasmoids/org.plasmafusion.quicksettings/tests/portal.test.js`):**
   Runs under `node` and during `tools/build.d/71-quicksettings.sh`.
3. **QML offscreen suites:**
   - `portal_status_test.py`: all 72 passive assertions intact (zero probes on open) plus new
     assertions for `primaryConnection` tracking and explicit user-triggered
     `requestConnectivityCheck()`.
   - `pages_test.py`: captive-portal card visibility, accessible roles/names, Sign in and Recheck
     buttons, busy single-flight state, error recovery, focus recovery when card clears, narrow
     width wrapping, >= 44 x 44 px touch targets, and existing Wi-Fi/password/hotspot flows.
   - `portal_login_qml_test.py`: real `PortalLogin.qml` + `Exec.qml` against a synthetic helper
     verifying single-flight guard, validated launch handoff, stale-result cancellation on
     `PORTAL -> FULL` / page close / disconnect / network switch, `online` -> recheck without
     opening a browser, malformed JSON / malicious URL rejection, and missing helper error.
   - `tiles_edit_test.py`, `topbar_test.py`, `exec_test.py`, `network_ap_test.py` (Fedora 44
     container).
4. **Visual verification:** Offscreen rendered screenshots of `WifiPage.qml` with the portal card
   in Dark & Light modes (desktop and touch) inspected visually for alignment, contrast and
   clipping.
5. **Repo lints & CI:** `tools/build.sh`, `tools/checks/tests/run.sh`, `tools/checks/shellcheck.sh`,
   `ruff check`, `reuse lint`, `actionlint`, `git diff --check`, and GitHub Actions CI.
