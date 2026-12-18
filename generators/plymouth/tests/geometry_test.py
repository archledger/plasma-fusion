#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Unit tests for Plymouth 4K background, 2.25x scale tier, and multi-monitor scale selection.

    python3 generators/plymouth/tests/geometry_test.py
"""
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "generators", "plymouth"))
sys.path.insert(0, HERE)

import gen_plymouth  # noqa: E402
import preview  # noqa: E402

PASS = 0
FAIL = 0


def check(cond, msg):
    global PASS, FAIL
    if cond:
        PASS += 1
        print(f"PASS {msg}")
    else:
        FAIL += 1
        print(f"FAIL {msg}")


def eval_plymouth_geometry(displays, scales):
    """Exact model of Plymouth script's pf_geometry() over display sizes [(w, h), ...]."""
    cw = max(w for w, _ in displays)
    ch = max(h for _, h in displays)
    # Largest display by pixel area (tie-break by best board fit, then first).
    bw, bh = displays[0]
    best_area = bw * bh
    for w, h in displays[1:]:
        area = w * h
        if area > best_area:
            bw, bh, best_area = w, h, area
    gx = (cw - bw) // 2
    gy = (ch - bh) // 2
    fit = min(bw / 1440.0, bh / 900.0)
    k = 0
    for i in range(1, len(scales)):
        if scales[i][1] <= fit + 0.06:
            k = i
    sid, s = scales[k]
    fx = gx + (bw - math.floor(1440 * s + 0.5)) // 2
    fy = gy + (bh - math.floor(900 * s + 0.5)) // 2
    return dict(w=bw, h=bh, x=gx, y=gy, s=s, sid=sid, fx=fx, fy=fy, bottom=gy + bh, right=gx + bw)


def main():
    # 1. BG_SIZE raised to 3840x2400.
    check(gen_plymouth.BG_SIZE == (3840, 2400), f"gen_plymouth.BG_SIZE is (3840, 2400) (got {gen_plymouth.BG_SIZE})")

    # 2. SCALES includes 2.25 ("225") in order.
    want_scales = [
        ("100", 1.0),
        ("125", 1.25),
        ("133", 4 / 3),
        ("150", 1.5),
        ("175", 1.75),
        ("200", 2.0),
        ("225", 2.25),
        ("250", 2.5),
    ]
    check(gen_plymouth.SCALES == want_scales, f"gen_plymouth.SCALES includes 2.25 tier (got {gen_plymouth.SCALES})")

    # 3. plasma-fusion.script.in pf_geometry() selects the largest display, not Math.Min across displays.
    script_path = os.path.join(ROOT, "packages", "plymouth", "plasma-fusion.script.in")
    src = open(script_path, encoding="utf-8").read()
    m = re.search(r"fun pf_geometry\(\)\s*\{(.*?)\n\}", src, re.S)
    check(m is not None, "pf_geometry() found in plasma-fusion.script.in")
    body = m.group(1) if m else ""
    check(
        "Math.Min(local.w, Window.GetWidth" not in body and "Math.Min(local.h, Window.GetHeight" not in body,
        "pf_geometry() no longer clamps width/height down to the smallest display",
    )
    check(
        "local.area" in body or "* local.ih" in body or "Window.GetWidth()" in body,
        "pf_geometry() computes largest display geometry",
    )

    # 4. Verify preview.select_geometry matches multi-monitor largest-display selection.
    has_helper = hasattr(preview, "select_geometry")
    check(has_helper, "preview.py exposes select_geometry() helper for single and multi-monitor layouts")
    if has_helper:
        cases = [
            ("2880x1800 laptop alone -> 2.0x", [(2880, 1800)], "200", 2.0, 0, 0),
            ("2880x1800 laptop + 1920x1080 external -> keeps 2.0x (not 1.25x)", [(2880, 1800), (1920, 1080)], "200", 2.0, 0, 0),
            ("1920x1080 display 0 + 2880x1800 display 1 -> still picks 2.0x", [(1920, 1080), (2880, 1800)], "200", 2.0, 0, 0),
            ("3200x2000 3.2K panel -> 2.25x", [(3200, 2000)], "225", 2.25, 0, 0),
            ("3840x2400 4K 16:10 panel -> 2.5x", [(3840, 2400)], "250", 2.5, 0, 0),
            ("1920x1200 + 1280x800 -> keeps 4/3", [(1920, 1200), (1280, 800)], "133", 4 / 3, 0, 0),
            ("2880x1800 + portrait 1080x1920 -> picks 2880x1800 centred at y=60", [(2880, 1800), (1080, 1920)], "200", 2.0, 0, 60),
        ]
        for label, displays, want_sid, want_s, want_x, want_y in cases:
            g = preview.select_geometry(displays, gen_plymouth.SCALES)
            ref = eval_plymouth_geometry(displays, gen_plymouth.SCALES)
            check(
                g["sid"] == want_sid
                and math.isclose(g["s"], want_s)
                and g["x"] == want_x
                and g["y"] == want_y
                and g == ref,
                f"{label} (got sid={g['sid']} s={g['s']:.4g} x={g['x']} y={g['y']})",
            )

    print(f"geometry_test: {PASS} passed, {FAIL} failed")
    return 0 if FAIL == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
