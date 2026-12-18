#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Reference palette kits from the shipped colour schemes.

  packages/color-schemes/export-kits.py

Writes packages/color-schemes/reference-kits/ from PlasmaFusion{Dark,Light}.colors: CSS custom
properties (fusion-{dark,light}.css), Dear ImGui colour assignments (imgui_fusion.cpp), Flutter
ColorScheme constants (flutter_fusion.dart) and wxWidgets colour roles (wx_fusion.md). The values
are the schemes' own; tests/check-kits.py catches a kit that stops matching them.

A scheme's accent is its Colors:Selection BackgroundNormal (the value the XDG settings portal
reports as accent-color); the schemes carry no separate AccentColor key.
"""
import argparse
import configparser
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent
OUT = ROOT / "reference-kits"
MIN_CONTRAST = 4.5
SCHEMES = (("PlasmaFusionDark.colors", "dark", "Brightness.dark", "ApplyFusionDark"),
           ("PlasmaFusionLight.colors", "light", "Brightness.light", "ApplyFusionLight"))

# Split so reuse lint does not read the literals as tags on top of the file's own header.
COPYRIGHT = "SPDX-File" + "CopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>"
LICENSE = "SPDX-License-" + "Identifier: GPL-2.0-or-later"


def load(name):
    """The scheme as (rgb(group, key), files own name)."""
    parser = configparser.ConfigParser()
    parser.optionxform = lambda optionstr: optionstr  # keep the keys' case (BackgroundNormal)
    parser.read(ROOT / name, encoding="utf-8")

    def rgb(group, key):
        value = parser[group][key].strip()
        r, g, b = (int(v) for v in value.split(","))
        return r, g, b

    return rgb


def hexv(color):
    return "#%02x%02x%02x" % color


def imvec(color, alpha=1.0):
    return "ImVec4(%.3ff, %.3ff, %.3ff, %.3ff)" % (color[0] / 255, color[1] / 255, color[2] / 255, alpha)


def dart(color):
    return "Color(0xFF%02X%02X%02X)" % color


def _linear(channel):
    v = channel / 255.0
    return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4


def contrast_ratio(a, b):
    la = 0.2126 * _linear(a[0]) + 0.7152 * _linear(a[1]) + 0.0722 * _linear(a[2])
    lb = 0.2126 * _linear(b[0]) + 0.7152 * _linear(b[1]) + 0.0722 * _linear(b[2])
    hi, lo = max(la, lb), min(la, lb)
    return (hi + 0.05) / (lo + 0.05)


def on_color(rgb, bg, minimum=MIN_CONTRAST):
    """Pick a WCAG-accessible scheme foreground for a filled surface.

    Prefers Colors:Selection ForegroundNormal when it meets WCAG AA; for light fills in the dark
    scheme (secondary #8ab8ff, error #ff8a8f), falls back to the scheme's highest-contrast ink
    (Colors:Window BackgroundNormal #1b2031, >= 7:1).
    """
    default = rgb("Colors:Selection", "ForegroundNormal")
    if contrast_ratio(default, bg) >= minimum:
        return default
    candidates = (
        rgb("Colors:Window", "BackgroundNormal"),
        rgb("Colors:View", "ForegroundNormal"),
        default,
    )
    best = max(candidates, key=lambda fg: contrast_ratio(fg, bg))
    if contrast_ratio(best, bg) < minimum:
        raise ValueError(f"no scheme ink reaches {minimum:.1f}:1 on {hexv(bg)}")
    return best


# CSS custom properties, group.key of the scheme.
CSS_MAP = (
    ("--fusion-accent", "Colors:Selection", "BackgroundNormal"),
    ("--fusion-on-accent", "Colors:Selection", "ForegroundNormal"),
    ("--fusion-bg", "Colors:View", "BackgroundNormal"),
    ("--fusion-bg-alt", "Colors:View", "BackgroundAlternate"),
    ("--fusion-surface", "Colors:Window", "BackgroundNormal"),
    ("--fusion-surface-alt", "Colors:Window", "BackgroundAlternate"),
    ("--fusion-elevated", "Colors:Button", "BackgroundNormal"),
    ("--fusion-fg", "Colors:View", "ForegroundNormal"),
    ("--fusion-fg-muted", "Colors:View", "ForegroundInactive"),
    ("--fusion-link", "Colors:View", "ForegroundLink"),
    ("--fusion-positive", "Colors:View", "ForegroundPositive"),
    ("--fusion-negative", "Colors:View", "ForegroundNegative"),
    ("--fusion-neutral", "Colors:View", "ForegroundNeutral"),
)

# Dear ImGui colours, name -> (group, key, alpha).
IMGUI_MAP = (
    ("Text", "Colors:View", "ForegroundNormal", 1.0),
    ("TextDisabled", "Colors:View", "ForegroundInactive", 1.0),
    ("WindowBg", "Colors:Window", "BackgroundNormal", 1.0),
    ("ChildBg", "Colors:View", "BackgroundNormal", 1.0),
    ("PopupBg", "Colors:Window", "BackgroundAlternate", 1.0),
    ("Border", "Colors:View", "BackgroundAlternate", 1.0),
    ("FrameBg", "Colors:Button", "BackgroundNormal", 1.0),
    ("FrameBgHovered", "Colors:Button", "DecorationHover", 1.0),
    ("FrameBgActive", "Colors:Button", "DecorationFocus", 1.0),
    ("TitleBg", "Colors:Window", "BackgroundAlternate", 1.0),
    ("TitleBgActive", "Colors:Window", "BackgroundNormal", 1.0),
    ("Button", "Colors:Button", "BackgroundNormal", 1.0),
    ("ButtonHovered", "Colors:Button", "DecorationHover", 1.0),
    ("ButtonActive", "Colors:Button", "DecorationFocus", 1.0),
    ("Header", "Colors:Selection", "BackgroundNormal", 1.0),
    ("HeaderHovered", "Colors:Selection", "DecorationHover", 1.0),
    ("HeaderActive", "Colors:Selection", "DecorationFocus", 1.0),
    ("CheckMark", "Colors:Selection", "BackgroundNormal", 1.0),
    ("SliderGrab", "Colors:Selection", "BackgroundNormal", 1.0),
    ("SliderGrabHovered", "Colors:Selection", "DecorationHover", 1.0),
    ("SliderGrabActive", "Colors:Selection", "DecorationFocus", 1.0),
    ("TextSelectedBg", "Colors:Selection", "BackgroundNormal", 0.35),
)

# Flutter ColorScheme, constructor name -> (group, key) or ("on", target_role) for WCAG-checked ink.
DART_MAP = (
    ("primary", "Colors:Selection", "BackgroundNormal"),
    ("onPrimary", "on", "primary"),
    ("secondary", "Colors:View", "ForegroundLink"),
    ("onSecondary", "on", "secondary"),
    ("surface", "Colors:Window", "BackgroundNormal"),
    ("onSurface", "Colors:View", "ForegroundNormal"),
    ("error", "Colors:View", "ForegroundNegative"),
    ("onError", "on", "error"),
    ("outline", "Colors:View", "ForegroundInactive"),
)

# wxWidgets colour roles, name -> (group, key, description).
WX_MAP = (
    ("wxSYS_COLOUR_WINDOW", "Colors:View", "BackgroundNormal", "text areas"),
    ("wxSYS_COLOUR_WINDOWTEXT", "Colors:View", "ForegroundNormal", "text on window"),
    ("wxSYS_COLOUR_BACKGROUND", "Colors:Window", "BackgroundNormal", "desktop background"),
    ("wxSYS_COLOUR_BTNFACE", "Colors:Button", "BackgroundNormal", "button faces"),
    ("wxSYS_COLOUR_BTNTEXT", "Colors:Button", "ForegroundNormal", "button labels"),
    ("wxSYS_COLOUR_HIGHLIGHT", "Colors:Selection", "BackgroundNormal", "selection and the accent"),
    ("wxSYS_COLOUR_HIGHLIGHTTEXT", "Colors:Selection", "ForegroundNormal", "text on selection"),
    ("wxSYS_COLOUR_GRAYTEXT", "Colors:View", "ForegroundInactive", "disabled text"),
)


def css_kit(rgb, variant, scheme_name):
    lines = [f"/* {COPYRIGHT} */", f"/* {LICENSE} */",
             f"/* Generated by packages/color-schemes/export-kits.py from {scheme_name}. Do not edit. */",
             ":root {"]
    for name, group, key in CSS_MAP:
        lines.append(f"  {name}: {hexv(rgb(group, key))};")
    lines.append("}")
    return "\n".join(lines) + "\n"


def imgui_kit(dark, light):
    lines = [f"// {COPYRIGHT}", f"// {LICENSE}",
             "// Generated by packages/color-schemes/export-kits.py from the Plasma Fusion colour",
             "// schemes. Do not edit; run the generator and packages/color-schemes/tests/check-kits.py.",
             "#include <imgui.h>",
             ""]
    for rgb, variant, scheme_name, func in ((dark, "dark", "PlasmaFusionDark.colors", "ApplyFusionDark"),
                                            (light, "light", "PlasmaFusionLight.colors", "ApplyFusionLight")):
        accent = rgb("Colors:Selection", "BackgroundNormal")
        lines.append(f"// {scheme_name}: the accent is its Colors:Selection BackgroundNormal ({hexv(accent)}).")
        lines.append(f"void {func}(ImGuiStyle &style)")
        lines.append("{")
        for name, group, key, alpha in IMGUI_MAP:
            lines.append(f"    style.Colors[ImGuiCol_{name}] = {imvec(rgb(group, key), alpha)};")
        lines.append("}")
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def dart_kit(dark, light):
    lines = [f"// {COPYRIGHT}", f"// {LICENSE}",
             "// Generated by packages/color-schemes/export-kits.py from the Plasma Fusion colour",
             "// schemes. Do not edit; run the generator and packages/color-schemes/tests/check-kits.py.",
             "import 'package:flutter/material.dart';",
             ""]
    for rgb, variant, brightness, unused in ((dark, "dark", "Brightness.dark", None),
                                             (light, "light", "Brightness.light", None)):
        lines.append(f"const ColorScheme fusion{variant.capitalize()} = ColorScheme(")
        lines.append(f"  brightness: {brightness},")
        resolved = {}
        for name, group, key in DART_MAP:
            color = on_color(rgb, resolved[key]) if group == "on" else rgb(group, key)
            resolved[name] = color
            lines.append(f"  {name}: {dart(color)},")
        lines.append(");")
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def wx_kit(dark, light):
    lines = ["<!--", COPYRIGHT, LICENSE, "-->", "",
             "# wxWidgets colour roles from the Plasma Fusion schemes", "",
             "Generated by `packages/color-schemes/export-kits.py`; do not edit. Apply with",
             "`wxSystemSettings::GetColour` values overridden in the app, or draw from these tables",
             "in a custom style. A scheme's accent is its Colors:Selection BackgroundNormal.", "",
             "| wxSystemColour | Plasma Fusion Dark | Plasma Fusion Light | Use | Source |",
             "|---|---|---|---|---|"]
    for name, group, key, use in WX_MAP:
        lines.append(f"| `{name}` | `{hexv(dark(group, key))}` | `{hexv(light(group, key))}` | {use} | "
                     f"{group} {key} |")
    lines.append("")
    return "\n".join(lines)


def render_kits():
    rgbs = {variant: load(name) for name, variant, _, _ in SCHEMES}
    return {
        "fusion-dark.css": css_kit(rgbs["dark"], "dark", "PlasmaFusionDark.colors"),
        "fusion-light.css": css_kit(rgbs["light"], "light", "PlasmaFusionLight.colors"),
        "imgui_fusion.cpp": imgui_kit(rgbs["dark"], rgbs["light"]),
        "flutter_fusion.dart": dart_kit(rgbs["dark"], rgbs["light"]),
        "wx_fusion.md": wx_kit(rgbs["dark"], rgbs["light"]),
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description="Generate or verify reference palette kits.")
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify committed reference-kits/ files match generated output without writing.",
    )
    args = parser.parse_args(argv)
    rendered = render_kits()
    if args.check:
        stale = []
        for name, content in rendered.items():
            path = OUT / name
            if not path.is_file() or path.read_text(encoding="utf-8") != content:
                stale.append(name)
        if stale:
            print(f"export-kits: stale or missing files: {', '.join(stale)}", file=sys.stderr)
            return 1
        print(f"export-kits: {len(rendered)} files up to date")
        return 0
    OUT.mkdir(exist_ok=True)
    for name, content in rendered.items():
        (OUT / name).write_text(content, encoding="utf-8")
    print(f"export-kits: wrote {len(rendered)} files to {OUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
