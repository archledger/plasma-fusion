#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Unit tests for 4K startup backgrounds, deterministic OLED dithering, and 4K splash renders.

    python3 generators/wallpapers/tests/backgrounds_test.py
"""
import io
import os
import sys
import tempfile
import time

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "generators", "wallpapers"))
sys.path.insert(0, os.path.join(ROOT, "generators", "look-and-feel"))

import gen_wallpapers as gw  # noqa: E402
import splash_background  # noqa: E402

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


def main():
    # 1. Default dimensions of write_backgrounds are 3840x2400.
    defaults = gw.write_backgrounds.__defaults__
    check(defaults == (3840, 2400), f"write_backgrounds default size is 3840x2400 (got {defaults})")

    # 2. Deterministic TPDF dither helper exists, stays within +/-0.5 LSB, and is reproducible.
    has_dither = hasattr(gw, "dither_tpdf")
    check(has_dither, "gen_wallpapers exposes deterministic dither_tpdf helper")
    if has_dither:
        ramp = np.linspace(14.0, 22.0, 256, dtype=np.float32)[None, :, None]
        ramp = np.broadcast_to(ramp, (64, 256, 3)).copy()
        a = gw.dither_tpdf(ramp, seed=42)
        b = gw.dither_tpdf(ramp, seed=42)
        check(a.dtype == np.uint8 and np.array_equal(a, b), "dither_tpdf is deterministic uint8")
        diff = a.astype(np.float32) - ramp
        check(np.abs(diff).max() <= 1.0, f"dither_tpdf stays within +/-1 LSB of float input (max {np.abs(diff).max():.3f})")
        # At a half-integer plateau (15.5), dithering produces a smooth ~50/50 split instead of a hard step.
        mid = np.full((64, 64, 3), 15.5, dtype=np.float32)
        dmid = gw.dither_tpdf(mid, seed=7)
        vals = set(np.unique(dmid).tolist())
        check(vals == {15, 16}, f"dither_tpdf splits 15.5 across 15 and 16 (got {vals})")
        frac16 = float(np.mean(dmid == 16))
        check(0.35 <= frac16 <= 0.65, f"dither_tpdf is balanced around 0.5 at 15.5 (got {frac16:.3f})")

    # 3. Reproducible write_backgrounds at small size + gradient dithering on blurred outputs.
    with tempfile.TemporaryDirectory(prefix="pf-bg-test-", dir="/var/tmp") as tmp:
        d1 = os.path.join(tmp, "r1")
        d2 = os.path.join(tmp, "r2")
        gw.write_backgrounds(d1, width=320, height=200)
        gw.write_backgrounds(d2, width=320, height=200)
        expected = [
            "dusk-ridge-dark-dimmed.png",
            "dusk-ridge-dark-blurred.png",
            "dusk-ridge-dark-login.png",
            "dusk-ridge-dark-splash.png",
        ]
        for fname in expected:
            b1 = open(os.path.join(d1, fname), "rb").read()
            b2 = open(os.path.join(d2, fname), "rb").read()
            check(b1 == b2, f"write_backgrounds {fname} is byte-identical across runs")
            with Image.open(io.BytesIO(b1)) as im:
                check(im.size == (320, 200) and im.mode == "RGB", f"{fname} renders RGB at requested size")

        # Verify blurred login/splash gradients show fine pixel interleaving (non-zero sign reversals
        # across smooth monotonic slopes), proving dithering is active before 8-bit quantization.
        for fname in ("dusk-ridge-dark-login.png", "dusk-ridge-dark-splash.png"):
            arr = np.asarray(Image.open(os.path.join(d1, fname)), dtype=np.int16)
            dx = np.diff(arr[:, :, 2], axis=1)
            reversals = int(np.sum((dx[:, :-1] * dx[:, 1:]) < 0))
            check(reversals > 50, f"{fname} dark-blue gradient is dithered ({reversals} micro-transitions)")

    # 4. Full 3840x2400 write_backgrounds smoke check (dimensions + speed).
    with tempfile.TemporaryDirectory(prefix="pf-bg-4k-", dir="/var/tmp") as tmp:
        t0 = time.monotonic()
        gw.write_backgrounds(tmp)
        elapsed = time.monotonic() - t0
        for fname in (
            "dusk-ridge-dark-dimmed.png",
            "dusk-ridge-dark-blurred.png",
            "dusk-ridge-dark-login.png",
            "dusk-ridge-dark-splash.png",
        ):
            p = os.path.join(tmp, fname)
            with Image.open(p) as im:
                check(im.size == (3840, 2400), f"4K {fname} is 3840x2400 (got {im.size})")
        check(elapsed < 30.0, f"4K write_backgrounds completes promptly ({elapsed:.2f}s < 30s)")

    # 5. splash_background at 3840x2400 (landscape) and 2400x3840 (portrait): exact sizes,
    #    reproducible, sun preserved in portrait crop, fast & compact.
    t0 = time.monotonic()
    land = splash_background.render(3840, 2400)
    port = splash_background.render(2400, 3840)
    elapsed_sp = time.monotonic() - t0
    check(land.size == (3840, 2400) and land.mode == "RGB", f"splash landscape is 3840x2400 RGB (got {land.size} {land.mode})")
    check(port.size == (2400, 3840) and port.mode == "RGB", f"splash portrait is 2400x3840 RGB (got {port.size} {port.mode})")
    check(elapsed_sp < 20.0, f"splash 4K landscape+portrait render fast ({elapsed_sp:.2f}s < 20s)")

    # Portrait keeps the sun's warm glow near 68 % of the width (redder than the left sky).
    parr = np.asarray(port, dtype=np.float32)
    sun_patch = parr[1350:1750, 1450:1850, 0].mean()
    left_sky = parr[200:600, 100:500, 0].mean()
    check(sun_patch > left_sky + 15.0, f"portrait 2400x3840 keeps warm sun in view (sun R={sun_patch:.1f} vs sky R={left_sky:.1f})")

    # Reproducibility check on splash_background.
    small1 = np.asarray(splash_background.render(320, 200))
    small2 = np.asarray(splash_background.render(320, 200))
    check(np.array_equal(small1, small2), "splash_background.render is deterministic")

    # 60-lookandfeel.sh requests 3840x2400 and 2400x3840.
    laf_sh = open(os.path.join(ROOT, "tools", "build.d", "60-lookandfeel.sh"), encoding="utf-8").read()
    check("3840x2400" in laf_sh and "2400x3840" in laf_sh, "60-lookandfeel.sh renders 3840x2400 and 2400x3840 splash backgrounds")

    print(f"backgrounds_test: {PASS} passed, {FAIL} failed")
    return 0 if FAIL == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
