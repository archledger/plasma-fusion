#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Unit and integration tests for Stage 1 luxury Plasma style surfaces."""
import hashlib
import os
from pathlib import Path
import re
import sys
import tempfile
import unittest
from xml.etree import ElementTree as ET

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from PySide6.QtCore import QByteArray, QRectF  # noqa: E402
from PySide6.QtGui import QColor, QGuiApplication, QImage, QPainter  # noqa: E402
from PySide6.QtSvg import QSvgRenderer  # noqa: E402

import gen_plasma_style as generator  # noqa: E402
from svgkit import (  # noqa: E402
    Doc,
    Fill,
    Frame,
    LinearFill,
    RGBA,
    Ring,
    Scheme,
    TopRim,
    add_frame,
    shadow_tiles,
)

APP = QGuiApplication.instance() or QGuiApplication([])
SVG_NS = "{http://www.w3.org/2000/svg}"


def _tree_sha256(root_dir):
    hashes = {}
    for base, _, files in os.walk(root_dir):
        for fname in sorted(files):
            path = os.path.join(base, fname)
            rel = os.path.relpath(path, root_dir)
            with open(path, "rb") as f:
                hashes[rel] = hashlib.sha256(f.read()).hexdigest()
    return dict(sorted(hashes.items()))


def _cell_paths(svg_text, cell_id):
    root = ET.fromstring(svg_text)
    for elem in root.iter(f"{SVG_NS}g"):
        if elem.attrib.get("id") == cell_id:
            return [ET.tostring(child, encoding="unicode") for child in elem if child.tag == f"{SVG_NS}path"]
    raise AssertionError(f"missing cell {cell_id}")


def _srgb_lum(rgb):
    def lin(v):
        v /= 255.0
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4

    return 0.2126 * lin(rgb[0]) + 0.7152 * lin(rgb[1]) + 0.0722 * lin(rgb[2])


def _contrast(fg, bg):
    la, lb = _srgb_lum(fg), _srgb_lum(bg)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)


def _render_element(svg_text, element_id, bg_rgba=None):
    renderer = QSvgRenderer(QByteArray(svg_text.encode()))
    if not renderer.isValid():
        raise AssertionError(f"invalid SVG when rendering {element_id}")
    bounds = renderer.boundsOnElement(element_id)
    w = max(1, int(round(bounds.width())))
    h = max(1, int(round(bounds.height())))
    img = QImage(w, h, QImage.Format.Format_ARGB32_Premultiplied)
    if bg_rgba is None:
        img.fill(0)
    else:
        img.fill(QColor(*bg_rgba))
    painter = QPainter(img)
    renderer.render(painter, element_id, QRectF(0, 0, bounds.width(), bounds.height()))
    painter.end()
    return img


def _gradient_stops_for_cell(svg_text, cell_id):
    root = ET.fromstring(svg_text)
    target = None
    for elem in root.iter(f"{SVG_NS}g"):
        if elem.attrib.get("id") == cell_id:
            target = elem
            break
    if target is None:
        raise AssertionError(f"missing cell {cell_id}")
    gid = None
    for child in target:
        m = re.search(r"url\(#([^)]+)\)", child.attrib.get("style", ""))
        if m:
            gid = m.group(1)
            break
    if gid is None:
        raise AssertionError(f"no gradient fill in {cell_id}")
    for grad in root.iter(f"{SVG_NS}linearGradient"):
        if grad.attrib.get("id") == gid:
            stops = []
            for stop in grad.findall(f"{SVG_NS}stop"):
                style = stop.attrib.get("style", "")
                cls = stop.attrib.get("class", "")
                op_m = re.search(r"stop-opacity:\s*([0-9.]+)", style)
                col_m = re.search(r"stop-color:\s*(#[0-9a-fA-F]{6}|currentColor)", style)
                stops.append((cls, col_m.group(1).lower() if col_m else "", float(op_m.group(1)) if op_m else 1.0))
            return stops
    raise AssertionError(f"missing linearGradient #{gid}")


class TopRimTests(unittest.TestCase):
    def test_top_rim_only_paints_top_cells(self):
        base_doc = Doc("base")
        add_frame(base_doc, Frame("f", 22, [Fill(0, RGBA(22, 27, 46, 0.9)), Ring(0, 1, RGBA(255, 255, 255, 0.12))]))
        base_svg = base_doc.render()

        rim_doc = Doc("rim")
        add_frame(
            rim_doc,
            Frame(
                "f",
                22,
                [
                    Fill(0, RGBA(22, 27, 46, 0.9)),
                    Ring(0, 1, RGBA(255, 255, 255, 0.12)),
                    TopRim(1, 1, RGBA(255, 255, 255, 0.22)),
                ],
            ),
        )
        rim_svg = rim_doc.render()

        for cell in ("f-topleft", "f-top", "f-topright"):
            self.assertEqual(len(_cell_paths(rim_svg, cell)), len(_cell_paths(base_svg, cell)) + 1, cell)

        for cell in ("f-left", "f-center", "f-right", "f-bottomleft", "f-bottom", "f-bottomright"):
            self.assertEqual(_cell_paths(rim_svg, cell), _cell_paths(base_svg, cell), cell)

    def test_top_rim_renders_cleanly_for_clipped_and_inset_frames(self):
        cases = [
            ("fit_exact", Frame("a", 22, [Fill(0, RGBA(14, 18, 34, 1.0)), TopRim(1, 1, RGBA(255, 255, 255, 0.5))]), 1),
            ("fit_small_r", Frame("b", 6, [Fill(0, RGBA(14, 18, 34, 1.0)), TopRim(1, 1, RGBA(255, 255, 255, 0.5))], cells=(10, 10, 10, 10)), 1),
            ("clipped_c8", Frame("c", 10, [Fill(0, RGBA(14, 18, 34, 1.0)), TopRim(0, 1, RGBA(255, 255, 255, 0.5))], cells=(8, 8, 8, 8)), 0),
            ("headroom", Frame("d", 24, [Fill(0, RGBA(14, 18, 34, 1.0)), TopRim(1, 1, RGBA(255, 255, 255, 0.5))], insets=(16, 0, 0, 0)), 1),
        ]
        for label, frame, rim_inset in cases:
            with self.subTest(case=label):
                doc = Doc(label)
                add_frame(doc, frame)
                svg = doc.render()
                renderer = QSvgRenderer(QByteArray(svg.encode()))
                self.assertTrue(renderer.isValid())

                top_id = f"{frame.prefix}-top"
                bounds = renderer.boundsOnElement(top_id)
                img = QImage(int(bounds.width()), int(bounds.height()), QImage.Format.Format_ARGB32_Premultiplied)
                img.fill(0)
                painter = QPainter(img)
                renderer.render(painter, top_id, QRectF(0, 0, bounds.width(), bounds.height()))
                painter.end()

                y_rim = frame.insets[0] + rim_inset
                self.assertGreater(img.pixelColor(img.width() // 2, y_rim).red(), img.pixelColor(img.width() // 2, img.height() - 1).red())
                if frame.insets[0] > 0:
                    self.assertEqual(img.pixelColor(img.width() // 2, 2).alpha(), 0)


class LinearFillTests(unittest.TestCase):
    def test_linear_fill_emits_deduplicated_gradient_defs_and_scheme(self):
        doc = Doc("grad")
        add_frame(doc, Frame("btn", 10, [LinearFill(0, Scheme("ColorScheme-Text", 0.11), Scheme("ColorScheme-Text", 0.07))]))
        svg = doc.render()
        root = ET.fromstring(svg)
        grads = list(root.iter(f"{SVG_NS}linearGradient"))
        self.assertEqual(len(grads), 1)
        self.assertIn("id", grads[0].attrib)
        self.assertIsNotNone(root.find(f".//{SVG_NS}style[@id='current-color-scheme']"))

        renderer = QSvgRenderer(QByteArray(svg.encode()))
        self.assertTrue(renderer.isValid())

    def test_linear_fill_renders_continuous_vertical_ramp(self):
        doc = Doc("ramp")
        add_frame(doc, Frame("g", 10, [LinearFill(0, RGBA(255, 255, 255, 1.0), RGBA(100, 120, 160, 1.0))]))
        svg = doc.render()
        renderer = QSvgRenderer(QByteArray(svg.encode()))
        self.assertTrue(renderer.isValid())

        def sample(cell_id, y_frac):
            b = renderer.boundsOnElement(cell_id)
            img = QImage(int(b.width()), int(b.height()), QImage.Format.Format_ARGB32_Premultiplied)
            img.fill(0)
            p = QPainter(img)
            renderer.render(p, cell_id, QRectF(0, 0, b.width(), b.height()))
            p.end()
            y = min(img.height() - 1, max(0, int(y_frac * (img.height() - 1))))
            return img.pixelColor(img.width() // 2, y).red()

        top_r = sample("g-top", 0.0)
        mid_r = sample("g-center", 0.5)
        bot_r = sample("g-bottom", 1.0)
        self.assertGreater(top_r, mid_r)
        self.assertGreater(mid_r, bot_r)

    def test_linear_fill_renders_scheme_accent_pixels(self):
        doc = Doc("scheme-render")
        add_frame(doc, Frame("f", 10, [LinearFill(0, Scheme("ColorScheme-Highlight", 1.0), Scheme("ColorScheme-Highlight", 0.8))]))
        svg = doc.render()
        img = _render_element(svg, "f-center")
        c = img.pixelColor(img.width() // 2, img.height() // 2)
        self.assertGreater(c.alpha(), 200)
        self.assertGreater(c.blue(), c.red() + 100)

        # Verify dynamic stylesheet substitution propagates onto <stop> currentColor
        custom_svg = svg.replace(".ColorScheme-Highlight { color:#2f6fdf; }", ".ColorScheme-Highlight { color:#22aa66; }")
        c_custom = _render_element(custom_svg, "f-center").pixelColor(img.width() // 2, img.height() // 2)
        self.assertGreater(c_custom.green(), c_custom.red() + 100)

        # Verify generated Dark widgets/button.svg pressed-center resolves scheme accent (#2f6fdf)
        btn_svg = generator.button(generator.VARIANTS["dark"])
        btn_img = _render_element(btn_svg, "pressed-center")
        bc = btn_img.pixelColor(btn_img.width() // 2, btn_img.height() // 2)
        self.assertGreater(bc.alpha(), 50)
        self.assertGreater(bc.blue(), bc.red() + 100)


class ShadowTilesTests(unittest.TestCase):
    def test_dual_layer_shadow_stronger_contact_row_than_ambient_only(self):
        for label, color, ambient, dual in (
            ("dark", (0, 0, 0), [(18, 44, 0, 0.48)], [(18, 44, 0, 0.48), (3, 10, 0, 0.34)]),
            ("light", (20, 24, 39), [(18, 44, 0, 0.15)], [(18, 44, 0, 0.15), (3, 10, 0, 0.09)]),
        ):
            with self.subTest(theme=label):
                _, amb_tiles = shadow_tiles(22, color=color, layers=ambient)
                _, dual_tiles = shadow_tiles(22, color=color, layers=dual)

                amb_bottom = amb_tiles["shadow-bottom"]
                dual_bottom = dual_tiles["shadow-bottom"]

                # Row 0..2 directly beneath the frame bezel has the tight contact shadow anchor.
                amb_contact_alpha = sum(amb_bottom.getpixel((0, y))[3] for y in range(4))
                dual_contact_alpha = sum(dual_bottom.getpixel((0, y))[3] for y in range(4))
                self.assertGreater(dual_contact_alpha, amb_contact_alpha)

                # Equivalent attenuation against a white backdrop: dual contact row is measurably darker.
                amb_lum = _srgb_lum(tuple(int(255 * (1 - amb_bottom.getpixel((0, 1))[3] / 255.0)) for _ in range(3)))
                dual_lum = _srgb_lum(tuple(int(255 * (1 - dual_bottom.getpixel((0, 1))[3] / 255.0)) for _ in range(3)))
                self.assertLess(dual_lum, amb_lum)


class GeneratorLuxuryIntegrationTests(unittest.TestCase):
    def test_deterministic_builds_across_both_variants_and_opts(self):
        for opts in ({"south": "plain", "north_side": 0}, {"south": "headroom", "north_side": 6}):
            with self.subTest(opts=opts):
                with tempfile.TemporaryDirectory() as d1, tempfile.TemporaryDirectory() as d2:
                    for key in ("dark", "light"):
                        p1 = generator.build(d1, key, opts)
                        p2 = generator.build(d2, key, opts)
                        self.assertEqual(_tree_sha256(p1), _tree_sha256(p2))

    def test_glass_selectors_rims_and_contrast_tokens(self):
        with tempfile.TemporaryDirectory() as out:
            opts = {"south": "plain", "north_side": 0}
            dark_dir = Path(generator.build(out, "dark", opts))
            light_dir = Path(generator.build(out, "light", opts))

            # Translucent, root no-blur fallback, and solid selectors all exist
            for base_dir in (dark_dir, light_dir):
                for sel in ("translucent", "", "solid"):
                    sub = base_dir / sel if sel else base_dir
                    for rel in ("dialogs/background.svg", "widgets/panel-background.svg", "widgets/tooltip.svg", "widgets/background.svg"):
                        self.assertTrue((sub / rel).is_file(), f"missing {sub / rel}")

            # Top bar (north) keeps Fill + bottom/edge Ring only (2 paths, zero TopRim), while south gets Fill + Ring + TopRim (3 paths)
            for base_dir in (dark_dir, light_dir):
                pb = (base_dir / "translucent/widgets/panel-background.svg").read_text(encoding="utf-8")
                self.assertEqual(len(_cell_paths(pb, "north-top")), 2)
                self.assertEqual(len(_cell_paths(pb, "south-top")), 3)

            # Controls use LinearFill gradients and keep scheme-based accent colors
            for base_dir in (dark_dir, light_dir):
                for rel in ("widgets/button.svg", "widgets/tasks.svg", "widgets/switch.svg", "widgets/bar_meter_horizontal.svg"):
                    txt = (base_dir / rel).read_text(encoding="utf-8")
                    self.assertIn("<linearGradient", txt, f"{base_dir.name}/{rel}")
                    stripped = re.sub(r'<style[^>]*id="current-color-scheme"[^>]*>.*?</style>', "", txt, flags=re.S)
                    for hexcol in ("#2f6fdf", "#8ab8ff", "#3271df", "#2864cc"):
                        self.assertNotIn(hexcol, stripped.lower(), f"hardcoded {hexcol} in {base_dir.name}/{rel}")

            # Light button normal uses luminous white-glass stops from generated gradient and meets AA contrast
            light_btn = (light_dir / "widgets/button.svg").read_text(encoding="utf-8")
            light_stops = _gradient_stops_for_cell(light_btn, "normal-center")
            self.assertEqual([s[1] for s in light_stops], ["#ffffff", "#f1f4f9"])
            light_img = _render_element(light_btn, "normal-bottom", bg_rgba=(255, 255, 255, 255))
            lc = light_img.pixelColor(light_img.width() // 2, light_img.height() - 2)
            light_bg = (lc.red(), lc.green(), lc.blue())
            self.assertGreaterEqual(_contrast((20, 24, 39), light_bg), 4.5)
            self.assertGreaterEqual(_contrast((69, 77, 99), light_bg), 4.5)

            # High-contrast dark button normal read from generated widgets/button.svg maintains >= 7.0:1 AAA over black
            dark_btn = (dark_dir / "widgets/button.svg").read_text(encoding="utf-8")
            dark_stops = _gradient_stops_for_cell(dark_btn, "normal-center")
            self.assertTrue(all(cls == "ColorScheme-Text" and col == "currentcolor" for cls, col, _ in dark_stops))
            for _, _, stop_alpha in dark_stops:
                hc_bg = tuple(int(round(255 * stop_alpha)) for _ in range(3))
                self.assertGreaterEqual(_contrast((255, 255, 255), hc_bg), 7.0)
            hc_btn_svg = dark_btn.replace(".ColorScheme-Text { color:#e8ebf4; }", ".ColorScheme-Text { color:#ffffff; }")
            for cell_id in ("normal-top", "normal-center", "normal-bottom"):
                hc_img = _render_element(hc_btn_svg, cell_id, bg_rgba=(0, 0, 0, 255))
                hc_px = hc_img.pixelColor(hc_img.width() // 2, hc_img.height() // 2)
                self.assertGreaterEqual(_contrast((255, 255, 255), (hc_px.red(), hc_px.green(), hc_px.blue())), 7.0, cell_id)

            # widgets/background carries dual-layer shadow tiles and solid/ is opaque (fill-opacity:1)
            for base_dir in (dark_dir, light_dir):
                wb_trans = (base_dir / "translucent/widgets/background.svg").read_text(encoding="utf-8")
                wb_solid = (base_dir / "solid/widgets/background.svg").read_text(encoding="utf-8")
                self.assertIn('id="shadow-bottom"', wb_trans)
                self.assertIn('id="shadow-top"', wb_trans)
                self.assertIn("fill-opacity:1", wb_solid)
                self.assertIn('id="shadow-bottom"', wb_solid)

                # widgets/button shadow frame carries contact shadow PNG tiles (not empty 0-alpha rect)
                btn_txt = (base_dir / "widgets/button.svg").read_text(encoding="utf-8")
                self.assertIn('id="shadow-bottom"', btn_txt)
                self.assertIn('id="shadow-center"', btn_txt)
                self.assertIn("data:image/png;base64,", btn_txt)

                # Every generated SVG loads cleanly in QSvgRenderer
                for svg_path in base_dir.rglob("*.svg"):
                    renderer = QSvgRenderer(QByteArray(svg_path.read_bytes()))
                    self.assertTrue(renderer.isValid(), str(svg_path))


if __name__ == "__main__":
    unittest.main()
