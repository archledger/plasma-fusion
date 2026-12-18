#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""The generated reference kits must carry the shipped colour schemes' values and pass WCAG AA.

  packages/color-schemes/tests/check-kits.py

Each kit under packages/color-schemes/reference-kits/ is generated from PlasmaFusion{Dark,Light}
.colors by export-kits.py. A scheme's accent is its Colors:Selection BackgroundNormal (the same
value the XDG settings portal reports as accent-color). Exit 1 when a kit is missing, stale, or
carries a foreground/background pair below 4.5:1 WCAG 2 contrast.
"""
import importlib.util
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
MIN_CONTRAST = 4.5


def load_module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def hex_to_rgb(value):
    h = value.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def linear(channel):
    v = channel / 255.0
    return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4


def contrast_ratio(fg, bg):
    la = 0.2126 * linear(fg[0]) + 0.7152 * linear(fg[1]) + 0.0722 * linear(fg[2])
    lb = 0.2126 * linear(bg[0]) + 0.7152 * linear(bg[1]) + 0.0722 * linear(bg[2])
    hi, lo = max(la, lb), min(la, lb)
    return (hi + 0.05) / (lo + 0.05)


def accent(scheme_name):
    """Colors:Selection BackgroundNormal of a scheme as an (r, g, b) tuple."""
    text = (ROOT / scheme_name).read_text(encoding="utf-8")
    section = text.split("[Colors:Selection]", 1)
    if len(section) != 2:
        print(f"check-kits: no [Colors:Selection] in {scheme_name}")
        sys.exit(1)
    found = re.search(r"^BackgroundNormal=(\d+),(\d+),(\d+)", section[1], re.M)
    if not found:
        print(f"check-kits: no Selection BackgroundNormal in {scheme_name}")
        sys.exit(1)
    return tuple(int(v) for v in found.groups())


def parse_dart_schemes(text):
    """Return {scheme_name: {role: (r, g, b)}} parsed from reference-kits/flutter_fusion.dart."""
    schemes = {}
    for match in re.finditer(r"const ColorScheme (\w+) = ColorScheme\((.*?)\);", text, re.S):
        roles = {}
        for role, hex_rgb in re.findall(r"(\w+):\s*Color\(0xFF([0-9A-Fa-f]{6})\)", match.group(2)):
            roles[role] = hex_to_rgb(hex_rgb)
        schemes[match.group(1)] = roles
    return schemes


def parse_css_vars(text):
    """Return {--var: (r, g, b)} parsed from a generated CSS reference kit."""
    return {
        name: hex_to_rgb(hex_rgb)
        for name, hex_rgb in re.findall(r"(--[\w-]+):\s*(#[0-9A-Fa-f]{6});", text)
    }


def parse_wx_table(text):
    """Return ({role: rgb} dark, {role: rgb} light) from reference-kits/wx_fusion.md."""
    dark, light = {}, {}
    pattern = r"^\|\s*`(wxSYS_COLOUR_\w+)`\s*\|\s*`(#[0-9A-Fa-f]{6})`\s*\|\s*`(#[0-9A-Fa-f]{6})`\s*\|"
    for role, d_hex, l_hex in re.findall(pattern, text, re.M):
        dark[role] = hex_to_rgb(d_hex)
        light[role] = hex_to_rgb(l_hex)
    return dark, light


def check_pair(label, fg, bg):
    ratio = contrast_ratio(fg, bg)
    if ratio < MIN_CONTRAST:
        print(
            f"check-kits: {label} contrast {ratio:.2f}:1 < {MIN_CONTRAST:.1f}:1 "
            f"(#{fg[0]:02x}{fg[1]:02x}{fg[2]:02x} on #{bg[0]:02x}{bg[1]:02x}{bg[2]:02x})"
        )
        return 1
    return 0


fail = 0
checks = []
for scheme_name, kit in (("PlasmaFusionDark.colors", "fusion-dark.css"),
                         ("PlasmaFusionLight.colors", "fusion-light.css")):
    r, g, b = accent(scheme_name)
    checks.append((kit, f"--fusion-accent: #{r:02x}{g:02x}{b:02x};"))

dark = accent("PlasmaFusionDark.colors")
upper = "%02X%02X%02X" % dark
lower = "#%02x%02x%02x" % dark
checks.append(("imgui_fusion.cpp", lower))
checks.append(("flutter_fusion.dart", f"Color(0xFF{upper})"))
checks.append(("wx_fusion.md", lower))

for name, needle in checks:
    path = ROOT / "reference-kits" / name
    if not path.is_file():
        print(f"check-kits: reference-kits/{name} is missing")
        fail += 1
    elif needle not in path.read_text(encoding="utf-8"):
        print(f"check-kits: reference-kits/{name} does not carry {needle}")
        fail += 1

# Every committed kit must match what export-kits.py currently generates.
exporter = load_module("export_kits", ROOT / "export-kits.py")
for name, expected in exporter.render_kits().items():
    path = ROOT / "reference-kits" / name
    if path.is_file() and path.read_text(encoding="utf-8") != expected:
        print(f"check-kits: reference-kits/{name} is stale (run packages/color-schemes/export-kits.py)")
        fail += 1

# WCAG 2 AA (>= 4.5:1) contrast checks on every foreground/background pair in the kits.
dart_path = ROOT / "reference-kits" / "flutter_fusion.dart"
if dart_path.is_file():
    dart_schemes = parse_dart_schemes(dart_path.read_text(encoding="utf-8"))
    for scheme_name in ("fusionDark", "fusionLight"):
        roles = dart_schemes.get(scheme_name)
        if not roles:
            print(f"check-kits: reference-kits/flutter_fusion.dart missing {scheme_name}")
            fail += 1
            continue
        for fg_role, bg_role in (
            ("onPrimary", "primary"),
            ("onSecondary", "secondary"),
            ("onSurface", "surface"),
            ("onError", "error"),
        ):
            if fg_role not in roles or bg_role not in roles:
                print(f"check-kits: flutter_fusion.dart {scheme_name} missing {fg_role}/{bg_role}")
                fail += 1
                continue
            fail += check_pair(f"flutter_fusion.dart {scheme_name} {fg_role}/{bg_role}", roles[fg_role], roles[bg_role])

for css_name in ("fusion-dark.css", "fusion-light.css"):
    css_path = ROOT / "reference-kits" / css_name
    if not css_path.is_file():
        continue
    css_vars = parse_css_vars(css_path.read_text(encoding="utf-8"))
    for fg_var, bg_var in (
        ("--fusion-on-accent", "--fusion-accent"),
        ("--fusion-fg", "--fusion-bg"),
        ("--fusion-fg-muted", "--fusion-bg"),
        ("--fusion-link", "--fusion-bg"),
        ("--fusion-positive", "--fusion-bg"),
        ("--fusion-negative", "--fusion-bg"),
        ("--fusion-neutral", "--fusion-bg"),
        ("--fusion-fg", "--fusion-surface"),
        ("--fusion-fg-muted", "--fusion-surface"),
        ("--fusion-fg", "--fusion-elevated"),
    ):
        if fg_var not in css_vars or bg_var not in css_vars:
            print(f"check-kits: {css_name} missing {fg_var}/{bg_var}")
            fail += 1
            continue
        fail += check_pair(f"{css_name} {fg_var}/{bg_var}", css_vars[fg_var], css_vars[bg_var])

wx_path = ROOT / "reference-kits" / "wx_fusion.md"
if wx_path.is_file():
    wx_dark, wx_light = parse_wx_table(wx_path.read_text(encoding="utf-8"))
    for variant, roles in (("dark", wx_dark), ("light", wx_light)):
        for fg_role, bg_role in (
            ("wxSYS_COLOUR_WINDOWTEXT", "wxSYS_COLOUR_WINDOW"),
            ("wxSYS_COLOUR_GRAYTEXT", "wxSYS_COLOUR_WINDOW"),
            ("wxSYS_COLOUR_WINDOWTEXT", "wxSYS_COLOUR_BACKGROUND"),
            ("wxSYS_COLOUR_BTNTEXT", "wxSYS_COLOUR_BTNFACE"),
            ("wxSYS_COLOUR_HIGHLIGHTTEXT", "wxSYS_COLOUR_HIGHLIGHT"),
        ):
            if fg_role not in roles or bg_role not in roles:
                print(f"check-kits: wx_fusion.md ({variant}) missing {fg_role}/{bg_role}")
                fail += 1
                continue
            fail += check_pair(f"wx_fusion.md ({variant}) {fg_role}/{bg_role}", roles[fg_role], roles[bg_role])

print("check-kits: ok" if not fail else f"check-kits: {fail} problem(s)")
sys.exit(1 if fail else 0)
