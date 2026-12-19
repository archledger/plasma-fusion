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


def _pick_scale(w, h, scales):
    fit = min(w / 1440.0, h / 900.0)
    k = 0
    for i in range(1, len(scales)):
        if scales[i][1] <= fit + 0.06:
            k = i
    return scales[k]


def eval_plymouth_geometry(displays, scales):
    """Exact model of Plymouth script's pf_geometry() over display sizes [(w, h), ...]."""
    cw = max(w for w, _ in displays)
    ch = max(h for _, h in displays)
    bw, bh = displays[0]
    sw, sh = bw, bh
    best_area = bw * bh
    for w, h in displays[1:]:
        area = w * h
        if area > best_area:
            bw, bh, best_area = w, h, area
        if w < sw:
            sw = w
        if h < sh:
            sh = h
    gx = math.floor((cw - bw) / 2)
    gy = math.floor((ch - bh) / 2)
    sid, s = _pick_scale(bw, bh, scales)
    fx = gx + math.floor((bw - math.floor(1440 * s + 0.5)) / 2)
    fy = gy + math.floor((bh - math.floor(900 * s + 0.5)) / 2)

    sx = math.floor((cw - sw) / 2)
    sy = math.floor((ch - sh) / 2)
    sbottom = sy + sh
    sright = sx + sw
    fsid, fs = _pick_scale(sw, sh, scales)
    ffx = sx + math.floor((sw - math.floor(1440 * fs + 0.5)) / 2)
    ffy = sy + math.floor((sh - math.floor(900 * fs + 0.5)) / 2)
    f_min_y = sy - math.floor(610 * fs)
    f_max_y = sbottom - math.floor(814 * fs + 0.5)
    if f_max_y < f_min_y:
        f_max_y = f_min_y
    if ffy > f_max_y:
        ffy = f_max_y
    if ffy < f_min_y:
        ffy = f_min_y
    return dict(
        w=bw, h=bh, x=gx, y=gy, s=s, sid=sid, fx=fx, fy=fy, bottom=gy + bh, right=gx + bw,
        sw=sw, sh=sh, sx=sx, sy=sy, sbottom=sbottom, sright=sright, fs=fs, fsid=fsid, ffx=ffx, ffy=ffy,
    )


def unlock_form_boxes(g):
    """Canvas bounding boxes (x0, y0, x1, y1) of every unlock form and feedback element."""
    fs = g["fs"]
    ffx, ffy = g["ffx"], g["ffy"]
    px, py, pw, ph = gen_plymouth.PILL
    prompt_h = gen_plymouth.css_line(14)
    hint_h = gen_plymouth.css_line(gen_plymouth.STATUS_SIZE)
    msg_h = gen_plymouth.css_line(14)
    # Prompt/message dynamic text width matches pf_update_texts() clamp.
    fmargin = math.floor(80 * fs)
    maxw = min(int(gen_plymouth.COLUMN_MAXW * fs), max(200, g["sw"] - fmargin))
    hintw = min(int(520 * fs), max(200, g["sw"] - fmargin))
    cx = ffx + gen_plymouth.CENTRE_X * fs
    pill_x0 = ffx + math.floor(px * fs) - 1
    pill_y0 = ffy + math.floor(py * fs) - 1
    pill_x1 = ffx + math.ceil((px + pw) * fs) + 1
    pill_y1 = ffy + math.ceil((py + ph) * fs) + 1
    bullet_y0 = ffy + math.floor((py + gen_plymouth.PILL_INNER) * fs)
    bullet_y1 = ffy + math.ceil((py + ph - gen_plymouth.PILL_INNER) * fs)
    caret_y0 = ffy + math.floor((py + ph / 2 + gen_plymouth.FIELD_NUDGE - 9) * fs)
    caret_y1 = ffy + math.ceil((py + ph / 2 + gen_plymouth.FIELD_NUDGE + 9) * fs)
    return {
        "prompt": (cx - maxw / 2, ffy + gen_plymouth.PROMPT_TOP * fs, cx + maxw / 2,
                   ffy + (gen_plymouth.PROMPT_TOP + prompt_h) * fs),
        "pill": (pill_x0, pill_y0, pill_x1, pill_y1),
        "bullets": (ffx + (gen_plymouth.LOCK[0] + gen_plymouth.LOCK[2] + 8) * fs, bullet_y0,
                    pill_x1 - (gen_plymouth.BUTTON + 16) * fs, bullet_y1),
        "caret": (ffx + (gen_plymouth.LOCK[0] + gen_plymouth.LOCK[2] + 8) * fs, caret_y0,
                  ffx + (gen_plymouth.LOCK[0] + gen_plymouth.LOCK[2] + 9.5) * fs, caret_y1),
        "feedback_wrong": (cx - hintw / 2, ffy + gen_plymouth.HINT_TOP * fs, cx + hintw / 2,
                           ffy + (gen_plymouth.HINT_TOP + hint_h) * fs),
        "message": (cx - maxw / 2, ffy + gen_plymouth.MESSAGE_TOP * fs, cx + maxw / 2,
                    ffy + (gen_plymouth.MESSAGE_TOP + msg_h) * fs),
        "esc": (g["sx"] + gen_plymouth.MARK_X * fs,
                g["sbottom"] + (gen_plymouth.MARK_BOTTOM - gen_plymouth.MARK_ROW) * fs,
                g["sx"] + (gen_plymouth.MARK_X + 180) * fs,
                g["sbottom"] + gen_plymouth.MARK_BOTTOM * fs),
        "kbd": (g["sright"] - (gen_plymouth.MARK_X + 48) * fs,
                g["sbottom"] + (gen_plymouth.MARK_BOTTOM - gen_plymouth.MARK_ROW) * fs,
                g["sright"] - gen_plymouth.MARK_X * fs,
                g["sbottom"] + gen_plymouth.MARK_BOTTOM * fs),
    }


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
    check(
        "global.G.fsid" in body and "global.G.ffx" in body and "global.G.ffy" in body and "global.G.sbottom" in body,
        "pf_geometry() computes shared-viewport unlock-form geometry (fsid, ffx, ffy, sbottom)",
    )
    check(
        'pf_sprite("pill", fimg.pill, Z_FORM).SetPosition(G.ffx + F.pill.x, G.ffy + F.pill.y' in src
        and "global.bullets[local.i].SetY(G.ffy + F.bullet.base + F.bullet.y)" in src
        and 'pf_sprite("esc", fimg.esc, Z_TEXT).SetPosition(G.sx + F.esc.x, G.sbottom + F.esc.y' in src,
        "plasma-fusion.script.in positions pill, bullets and esc in the shared unlock-form viewport",
    )

    # 4. Verify preview.select_geometry matches multi-monitor largest-display selection.
    has_helper = hasattr(preview, "select_geometry")
    check(has_helper, "preview.py exposes select_geometry() helper for single and multi-monitor layouts")
    if has_helper:
        cases = [
            ("2880x1800 laptop alone -> 2.0x", [(2880, 1800)], "200", 2.0, 0, 0),
            ("2880x1800 laptop + 1920x1080 external -> keeps 2.0x (not 1.25x)", [(2880, 1800), (1920, 1080)], "200", 2.0, 0, 0),
            ("1920x1080 display 0 + 2880x1800 display 1 -> still picks 2.0x", [(1920, 1080), (2880, 1800)], "200", 2.0, 0, 0),
            ("2880x1800 laptop + 1280x720 external -> splash keeps 2.0x", [(2880, 1800), (1280, 720)], "200", 2.0, 0, 0),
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

        # 5. Unlock form & feedback stay strictly inside the shared (minimum) display viewport
        # even when decorative splash graphics use the larger display's HiDPI scale.
        mixed_cases = [
            ("2880x1800 + 1280x720", [(2880, 1800), (1280, 720)], "200", "100"),
            ("2880x1800 + 1920x1080", [(2880, 1800), (1920, 1080)], "200", "125"),
            ("2880x1800 + 800x600", [(2880, 1800), (800, 600)], "200", "100"),
            ("3840x2400 + 1280x720", [(3840, 2400), (1280, 720)], "250", "100"),
            ("2880x1800 + 1080x1920", [(2880, 1800), (1080, 1920)], "200", "100"),
            ("2880x1800 single display", [(2880, 1800)], "200", "200"),
        ]
        for label, displays, want_sid, want_fsid in mixed_cases:
            g = preview.select_geometry(displays, gen_plymouth.SCALES)
            check(
                g["sid"] == want_sid and g["fsid"] == want_fsid,
                f"mixed {label}: splash sid={want_sid}, form fsid={want_fsid} (got {g['sid']}, {g['fsid']})",
            )
            boxes = unlock_form_boxes(g)
            sx, sy, sright, sbottom = g["sx"], g["sy"], g["sright"], g["sbottom"]
            outside = [
                f"{name}=({x0:.1f},{y0:.1f},{x1:.1f},{y1:.1f})"
                for name, (x0, y0, x1, y1) in boxes.items()
                if x0 < sx or x1 > sright or y0 < sy or y1 > sbottom
            ]
            check(
                not outside,
                f"mixed {label}: all unlock form & feedback elements inside shared viewport "
                f"[{sx},{sright}]x[{sy},{sbottom}]"
                + (f" (outside: {', '.join(outside)})" if outside else ""),
            )

    print(f"geometry_test: {PASS} passed, {FAIL} failed")
    return 0 if FAIL == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
