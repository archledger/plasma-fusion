#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Render the blurred wallpaper behind the Plasma Fusion splash screen.

Reproduces the background layer of design/boards/Splash.dc.html:

    <div style="background:#0b0e1b">
      <svg viewBox="0 0 1440 900" style="opacity:0.28; filter:blur(26px); transform:scale(1.08)">
        (Dusk Ridge wallpaper: #141a2e sky, sun and four ridges)

The element is blurred in its own coordinates with transparent surroundings (so the edges
soften the way the browser draws them), scaled by 1.08 about the centre, faded to 28 % and
laid over #0b0e1b. The result is written as an opaque PNG at the requested size; the splash
crops it to the screen with PreserveAspectCrop. For a portrait size (height > width) the crop puts
the sun at 68 % of the width, as on the board, instead of cropping the board's middle, so the whole
sun stays in the picture (ADAPTIVE 5.11: the centre crop cut it off); the splash uses that image
on portrait screens.

Usage: splash_background.py OUTPUT.png [WIDTHxHEIGHT]   (default 3840x2400, 16:10)
"""
import sys

import numpy as np
from PIL import Image, ImageDraw

BOARD_W, BOARD_H = 1440, 900
BASE = (0x0B, 0x0E, 0x1B)
OPACITY = 0.28
BLUR = 26.0
SCALE = 1.08

SKY = "#141a2e"
SUN = ("#f2a65a", (1010, 360), 150)
RIDGES = [
    ("#253058", "M0 560 L180 430 L330 505 L520 350 L700 485 L860 405 L1060 520 L1240 385 L1440 470 L1440 900 L0 900 Z"),
    ("#2e3d73", "M0 650 L220 545 L420 620 L640 505 L880 612 L1100 540 L1300 622 L1440 580 L1440 900 L0 900 Z"),
    ("#3b56a0", "M0 760 L260 662 L520 732 L780 642 L1040 722 L1280 662 L1440 702 L1440 900 L0 900 Z"),
    ("#5a7fd6", "M0 846 L300 786 L600 834 L900 774 L1200 824 L1440 792 L1440 900 L0 900 Z"),
]


def path_points(d, k, pad):
    """Points of an absolute M/L/Z polygon path, scaled by k and shifted by pad."""
    pts = []
    tokens = d.replace("M", " ").replace("L", " ").replace("Z", " ").split()
    for i in range(0, len(tokens), 2):
        pts.append((float(tokens[i]) * k + pad, float(tokens[i + 1]) * k + pad))
    return pts


def _gaussian_blur_1d_f32(arr, sigma, axis):
    radius = int(np.ceil(3.5 * sigma))
    x = np.arange(-radius, radius + 1, dtype=np.float32)
    kernel = np.exp(-0.5 * (x / sigma) ** 2)
    kernel /= kernel.sum()
    n = arr.shape[axis]
    m = len(kernel)
    fsize = 1 << (n + m - 1).bit_length()
    F = np.fft.rfft(arr, n=fsize, axis=axis)
    K = np.fft.rfft(kernel, n=fsize)
    shape = [1] * arr.ndim
    shape[axis] = len(K)
    out = np.fft.irfft(F * K.reshape(shape), n=fsize, axis=axis)
    sl = [slice(None)] * arr.ndim
    sl[axis] = slice(radius, radius + n)
    return out[tuple(sl)].astype(np.float32)


def _bayer8():
    """8x8 ordered Bayer threshold matrix in (-0.5, +0.5) LSB for banding-free compact PNGs."""
    b = np.array([[0]], dtype=np.float32)
    for _ in range(3):
        b = np.block([[4 * b, 4 * b + 2], [4 * b + 3, 4 * b + 1]])
    return (b + np.float32(0.5)) / np.float32(64.0) - np.float32(0.5)


_BAYER8 = _bayer8()


def render(width, height):
    # Blur at board resolution (1440x900) in float32, then bicubic-transform directly to the
    # cropped output size: a 26-unit Gaussian blur has negligible energy above board Nyquist, so
    # this avoids huge 4K/portrait intermediate buffers while keeping continuous float precision
    # for subtle ordered dithering before 8-bit quantization.
    pad = int(round(4 * BLUR))
    ss = 2
    layer = Image.new("RGBA", ((BOARD_W + 2 * pad) * ss, (BOARD_H + 2 * pad) * ss), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    draw.rectangle([pad * ss, pad * ss, (pad + BOARD_W) * ss - 1, (pad + BOARD_H) * ss - 1], fill=SKY)
    colour, (cx, cy), r = SUN
    draw.ellipse([(pad + cx - r) * ss, (pad + cy - r) * ss,
                  (pad + cx + r) * ss, (pad + cy + r) * ss], fill=colour)
    for colour, d in RIDGES:
        draw.polygon(path_points(d, ss, pad * ss), fill=colour)
    layer = layer.resize((BOARD_W + 2 * pad, BOARD_H + 2 * pad), Image.LANCZOS)

    # Blur with premultiplied alpha in float32, as a browser does.
    arr = np.asarray(layer, dtype=np.float32)
    a = arr[..., 3:4] / np.float32(255.0)
    prem = np.concatenate([arr[..., :3] * a, a], axis=-1)
    prem = _gaussian_blur_1d_f32(prem, BLUR, axis=1)
    prem = _gaussian_blur_1d_f32(prem, BLUR, axis=0)

    # Map cropped output pixels (x, y) directly into the scaled board coordinates.
    k = max(width / float(BOARD_W), height / float(BOARD_H))
    lw, lh = int(round(BOARD_W * k)), int(round(BOARD_H * k))
    left, top = (lw - width) // 2, (lh - height) // 2
    if height > width:
        # The sun at 68 % of the width, as on the landscape board (1010 of 1440, after the
        # 1.08 scale about the board's centre): right of the emblem, and all of it in view.
        sun_x = (lw / 2.0) + (SUN[1][0] * k - lw / 2.0) * SCALE
        left = int(round(min(max(sun_x - 0.68 * width, 0), lw - width)))
    ox, oy = pad + BOARD_W / 2.0, pad + BOARD_H / 2.0
    inv = 1.0 / (SCALE * k)
    aff = (inv, 0, ox + (left - lw / 2.0) * inv, 0, inv, oy + (top - lh / 2.0) * inv)
    out_prem = np.stack([
        np.asarray(Image.fromarray(prem[..., c], mode="F").transform(
            (width, height), Image.AFFINE, aff, resample=Image.BICUBIC))
        for c in range(4)
    ], axis=-1)

    alpha = np.clip(out_prem[..., 3:4], 0.0, 1.0) * np.float32(OPACITY)
    base = np.array(BASE, dtype=np.float32)[None, None, :]
    rgb_f = out_prem[..., :3] * np.float32(OPACITY) + base * (np.float32(1.0) - alpha)

    dither = np.tile(_BAYER8, (height // 8 + 1, width // 8 + 1))[:height, :width, None]
    out = np.clip(np.rint(rgb_f + dither), 0, 255).astype(np.uint8)
    return Image.fromarray(out, "RGB")


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    size = sys.argv[2] if len(sys.argv) > 2 else "3840x2400"
    width, height = (int(v) for v in size.lower().split("x"))
    render(width, height).save(sys.argv[1], compress_level=6)


if __name__ == "__main__":
    main()
