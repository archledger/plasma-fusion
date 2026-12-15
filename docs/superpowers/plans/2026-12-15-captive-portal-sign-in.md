<!--
SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Implementation plan: captive-portal sign-in from Quick Settings

Reference design: [`2026-12-15-captive-portal-sign-in-design.md`](../specs/2026-12-15-captive-portal-sign-in-design.md).

## Task 1: Captive-portal resolver helper (`packages/portal-login/`)

1. Write `packages/portal-login/tests/portal_login_test.py` first (TDD) covering:
   - URL validation (valid `https://` and `http://`, scheme allowlist, control chars/CRLF,
     credentials-in-URL, length > 2048, loopback/IPv4-mapped/numeric-shorthand/unspecified
     refusal, HSTS-preloaded probe host refusal over HTTP, probe host refusal over HTTPS).
   - Synthetic local `http.server` scenarios:
     - `302` -> `https://na.network-auth.com/splash/...` (Meraki-style).
     - `302` -> `http://192.168.180.1/login`.
     - `302` relative `/login` on non-HSTS probe and on HSTS probe (triggers non-HSTS fallback).
     - `200 OK` `<meta http-equiv="refresh">` (quoted, unquoted, HTML entities, malicious scheme
       rejected).
     - `200 OK` static JS `window.location` / `location.replace` redirect.
     - `200 OK` inline HTML with no redirect -> non-HSTS fallback trigger URL.
     - `200 OK` with expected online bodies (`OK`, `NetworkManager is online`, `X-NetworkManager-Status:
       online`) and `204 No Content` -> `status: "online"`.
     - `511 Network Authentication Required` with redirect and inline HTML.
     - RFC 8910 / 8908 CAPPORT JSON (`captive: true` + HTTPS `user-portal-url`, `captive: false`,
       non-HTTPS API/portal URL rejection, `urn:ietf:params:capport:unrestricted` sentinel, bad
       JSON fallback, strict TLS verification against self-signed HTTPS server).
     - Oversized payload (> 64 KiB) truncated safely, timeout bounded, zero `Cookie` header sent.
     - D-Bus reader option extraction (`default_url`, `v4_captive_portal`, `captive_portal`,
       `ConnectivityCheckUri`) via mock `busctl`.
2. Confirm tests fail before implementation.
3. Implement `packages/portal-login/plasma-fusion-portal-login` (Python 3 stdlib, GPL-2.0-or-later,
   `0755`).
4. Confirm all helper tests pass.

## Task 2: Quick Settings URL validator (`contents/code/portal.js`)

1. Write `packages/plasmoids/org.plasmafusion.quicksettings/tests/portal.test.js` first (TDD)
   covering URL validation parity with Python plus helper JSON response parsing and error mapping.
2. Confirm tests fail before implementation.
3. Implement `packages/plasmoids/org.plasmafusion.quicksettings/contents/code/portal.js`.
4. Confirm `node .../tests/portal.test.js` passes.

## Task 3: Passive D-Bus extension (`PortalStatus.qml`) and login service (`PortalLogin.qml`)

1. Add tests to `portal_status_test.py` for optional `primaryConnection` tracking and explicit
   user-triggered `requestConnectivityCheck()` (verifying zero passive probes remain unchanged).
2. Write `packages/plasmoids/org.plasmafusion.quicksettings/tests/portal_login_qml_test.py` testing
   real `PortalLogin.qml` + `Exec.qml` with a synthetic helper script (single-flight busy state,
   validated launch handoff, cancellation on `PORTAL -> FULL` / page close / connection switch /
   destruction, `online` -> recheck without browser launch, error codes, malicious URL refusal,
   missing helper).
3. Confirm new tests fail before implementation.
4. Update `PortalStatus.qml` and implement `services/PortalLogin.qml`.
5. Confirm `portal_status_test.py` and `portal_login_qml_test.py` pass.

## Task 4: Quick Settings integration (`Network.qml`, `Backend.qml`, `WifiPage.qml`)

1. Update `pages_test.py` (TDD) to assert:
   - Portal card hidden without `captivePortal`, shown when `captivePortal` is true, separate from
     `wifi-row` items.
   - Heading, static status text, **Sign in** button (`Checking…` and disabled while busy),
     **Recheck** button, inline alert on `portalError`, and focus return to Back when card clears
     while a card button holds focus.
   - Narrow width wrapping, >= 44 x 44 px touch targets in touch mode, and zero regressions on
     existing Wi-Fi connect/password/hotspot/Disconnect flows.
2. Keep edits to `services/Network.qml` and `Backend.qml` minimal and cleanly isolated around the
   existing portal wiring.
3. Implement the Fusion-styled captive-portal card in `WifiPage.qml`.
4. Confirm `pages_test.py`, `tiles_edit_test.py`, `topbar_test.py`, `exec_test.py` and
   `network_ap_test.py` pass.

## Task 5: Build, packaging, CI and documentation

1. Add `tools/build.d/68-portal-login.sh` and wire `portal.test.js` into
   `tools/build.d/71-quicksettings.sh`.
2. Update `packaging/fedora/plasma-fusion.spec`, `packaging/nix/plasma-fusion.nix`, `ruff.toml`,
   and `.github/workflows/build.yml`.
3. Add `docs/parts/portal-login.md` (including the Fedora HSTS root cause and optional
   `/etc/NetworkManager/conf.d/99-connectivity-non-hsts.conf` user drop-in).
4. Update `docs/parts/shell-quicksettings.md`, `SPEC-captive-portal-status.md`,
   `docs/parts/system.md` and `docs/parts/ci.md`.

## Task 6: Verification, visual inspection and pull request

1. Run `STAGE=/tmp/pf-stage-portal tools/build.sh portal-login quicksettings` (and full checks),
   clean `/tmp/pf-stage-portal`.
2. Run all local checks (`tools/checks/tests/run.sh`, `tools/checks/shellcheck.sh`, `git diff --check`)
   and container checks (`ruff check`, `reuse lint`, `actionlint`, `network_ap_test.py`,
   `packaging/check-owned-dirs.py`, `packaging/check-version.sh`, `tools/tests/packages/fedora.sh --spec-only`).
3. Render and visually inspect offscreen Dark & Light desktop/touch screenshots of `WifiPage.qml`
   showing the captive-portal sign-in card.
4. Commit with GPG signature and single DCO trailer (`git commit -S -s`), verify zero AI
   attribution across diffs/commits/PR, push `feat/captive-portal-sign-in`, open PR against `main`,
   monitor CI and address any confirmed review findings.
