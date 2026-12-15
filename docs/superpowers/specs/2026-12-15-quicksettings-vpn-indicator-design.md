<!-- SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com> -->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# Show an active VPN indicator in the Quick Settings status pill

When a NetworkManager VPN (a plugin VPN such as OpenVPN/IPsec or a WireGuard tunnel, including
full-tunnel `0.0.0.0/0`) is active, the Quick Settings top-bar status pill currently looks
identical to an unencrypted connection. `services/Network.qml` strips `ConnectionIcon`'s `-locked`
suffix and exposes no VPN state to `Backend.qml` or `TopBar.qml`. Users need a clear at-a-glance
cue in the top bar that traffic is routed through a VPN.

## Approaches

- **Option A — Separate accent shield glyph in the status pill (chosen):** Place a 16 px (18 px in
  tablet posture) `LineIcon` using Plasma Fusion's existing `shield` (`network-vpn` in
  `generators/icons/art_symbolic.py`) immediately after `NetworkGlyph` in `TopBar.qml`, tinted with
  `pal.focus` (`#8ab8ff` dark / `#2f6fdf` light, following custom user accents; switching to
  `pal.text` while `popupOpen` keeps contrast over the blue open-pill tint). Follows the pill's
  existing status-indicator pattern (`devices-indicator`, `keep-awake-indicator`). Trades +26 px
  pill width (+30 px tablet) while a VPN is active for crisp 1×-DPI legibility, no overlap with
  `Icons.wired`, and visibility even when `ConnectionIcon` has no base icon.
- **Option B — Small padlock overlay on `NetworkGlyph` (not chosen):** Keeps pill width unchanged,
  but directly collides with `Icons.wired`'s lower-right node box (`x=16..20, y=17..21`), shrinks
  to ~3 × 2.4 px at 16 px (1× DPI), and disappears when `kind === "none"`.

## Behaviour

- **VPN state (`services/Network.qml`, `Backend.qml`):** Expose `vpnActive` (`bool`) and `vpnName`
  (`string`, active VPN connection names joined with `, `, or empty when unnamed) on `backend.net`.
  Mark `vpnActive` true when either an active VPN row exists in `vpnConnections`
  (`ConnectionState === PlasmaNM.Enums.Activated`, covering both plugin VPNs and WireGuard) or
  `connectionIcon.connectionIcon` ends with `-locked`. Keep `vpnActive` false while a plugin VPN
  is only activating or after deactivation.
- **Full-tunnel WireGuard startup recovery (`services/Network.qml`, `contents/code/network.js`):**
  Upstream `plasma-nm` `ConnectionIcon::setIcons()` is a no-op for WireGuard devices (`type == 29`).
  If `plasmashell` starts while full-tunnel WireGuard is already `PrimaryConnection`,
  `connectionIcon.connectionIcon` is bare `"-locked"`. When `iconName` carries no base network
  icon (`""` or `"-locked"`), recover `kind` (and `level` from `Signal` for Wi-Fi) from active
  non-VPN rows in `appletModel` (wired, wireless excluding an active hotspot, or mobile) before
  falling back to `wifi-off` / `wifi-idle` / `none`. Preserve `kind`'s existing values and
  `limited`.
- **Status pill (`Icons.js`, `TopBar.qml`):** Add `shield` to `Icons.js` using `art_symbolic.py`'s
  exact `network-vpn` path. Render `LineIcon` (`objectName: "vpn-indicator"`) right after
  `NetworkGlyph` while `backend.net.available && backend.net.vpnActive`, tinted with
  `bar.popupOpen ? bar.pal.text : bar.pal.focus`, visible in both desktop and tablet postures
  (matching `devices-indicator` and `keep-awake-indicator`). Keep the fallback gear icon hidden
  while `vpnActive` is true. Give the shield an accessible status name (`VPN connected: %1` or
  `VPN connected`), and add a `VPN: %1` (or `VPN: Connected`) line to `pillToolTip.subText` (which
  also feeds the pill's `Accessible.description`).
- **Scope boundaries:** Leave `NetworkGlyph.qml` unchanged (Wi-Fi drill-down rows stay plain), do
  not add a configuration toggle (`main.xml` unchanged), do not change width-budget shedding
  (`budgetSaving`), and do not touch icon generation or the lock screen.

## Verification

- Pure helper unit tests (`contents/code/network.js`, `tests/network.test.js`, run by
  `tools/build.d/71-quicksettings.sh` via `node`): `-locked` / `-limited` parsing, signal levels,
  and full-tunnel WireGuard empty-base recovery.
- Real `plasma-nm` + `python-dbusmock` + staged `Backend.qml` / `TopBar.qml` offscreen suite
  (`tests/vpn_indicator_test.py`, wired into `.github/workflows/build.yml`) plus `topbar_test.py`
  pill checks: plugin VPN lifecycle (activating -> activated -> deactivated), WireGuard over Wi-Fi
  and wired, full-tunnel WireGuard already active at startup, multiple active VPNs, shield
  visibility/color (resting accent vs `popupOpen` text), tablet size, tooltip/a11y text, and
  fallback gear suppression.
- Full quicksettings build, QML lints (`motion`, `a11y`, `id-scope`, `qml-compile`,
  `config-notify`), `reuse lint`, `ruff check`, existing quicksettings suites, and
  `docs/parts/shell-quicksettings.md` update in the same change.
