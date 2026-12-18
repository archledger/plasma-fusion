#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Regression tests for cross-toolkit integration dependencies across all four channels.

Verifies that Fedora (plasma-fusion.spec), Arch (PKGBUILD), Debian/Ubuntu/neon (debian/control),
and NixOS (module.nix) advertise GTK 3/4 colour sync, the Breeze GTK 3/4 base theme (without
pulling EOL GTK 2 via Fedora's breeze-gtk metapackage), the xdg-desktop-portal-gtk backend for
org.freedesktop.appearance contrast, and Qt 5 fallback packages where applicable.

Uses the Python standard library only so it runs anywhere; additionally exercises rpmspec and
nix-instantiate when available on PATH. Set PF_ROOT to test another checkout or unpacked archive.
"""

import email
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import unittest

DEFAULT_ROOT = Path(__file__).resolve().parents[2]


def repo_root() -> Path:
    return Path(os.environ.get("PF_ROOT", str(DEFAULT_ROOT))).resolve()


def strip_nix_comments(text: str) -> str:
    """Drop `# ...` line comments outside Nix indented strings."""
    lines = []
    in_indented = False
    for line in text.splitlines():
        if not in_indented and line.lstrip().startswith("#"):
            continue
        if "''" in line and len(re.findall(r"(?<!')''(?!')", line)) % 2 == 1:
            in_indented = not in_indented
        lines.append(line)
    return "\n".join(lines)


def nix_path_expr(path: Path) -> str:
    """Return a Nix path expression that handles spaces and special characters."""
    absolute = os.path.abspath(str(path))
    escaped = absolute.replace("\\", "\\\\").replace('"', '\\"').replace("${", "\\${")
    return f'(/. + "{escaped}")'


def parse_spec_main_tags(spec_text: str) -> tuple[set[str], set[str]]:
    """Return (recommends, suggests) from the main plasma-fusion RPM header."""
    recommends: set[str] = set()
    suggests: set[str] = set()
    for line in spec_text.splitlines():
        stripped = line.strip()
        if stripped.startswith(("%description", "%package")):
            break
        if stripped.startswith("#") or not stripped:
            continue
        m_rec = re.match(r"^Recommends:\s+(\S+)", stripped)
        if m_rec:
            recommends.add(m_rec.group(1))
        m_sug = re.match(r"^Suggests:\s+(\S+)", stripped)
        if m_sug:
            suggests.add(m_sug.group(1))
    return recommends, suggests


def parse_arch_main_optdepends(pkgbuild_text: str) -> dict[str, str]:
    """Return {pkgname: description} from package_plasma-fusion()'s optdepends array."""
    fn_match = re.search(r"package_plasma-fusion\(\)\s*\{(.*?)^\}", pkgbuild_text, re.S | re.M)
    if not fn_match:
        raise AssertionError("package_plasma-fusion() not found in packaging/arch/PKGBUILD")
    body = fn_match.group(1)
    start_match = re.search(r"optdepends=\(", body)
    if not start_match:
        raise AssertionError("optdepends=(...) not found in package_plasma-fusion()")
    # Scan past single/double quotes so ')' inside descriptions does not terminate the array.
    i = start_match.end()
    in_single = False
    in_double = False
    end_idx = None
    while i < len(body):
        ch = body[i]
        if in_single:
            if ch == "'":
                in_single = False
        elif in_double:
            if ch == "\\" and i + 1 < len(body):
                i += 2
                continue
            if ch == '"':
                in_double = False
        else:
            if ch == "'":
                in_single = True
            elif ch == '"':
                in_double = True
            elif ch == "\\" and i + 1 < len(body):
                i += 2
                continue
            elif ch == ")":
                end_idx = i
                break
        i += 1
    if end_idx is None:
        raise AssertionError("unterminated optdepends=(...) in package_plasma-fusion()")
    entries: dict[str, str] = {}
    for entry in shlex.split(body[start_match.end():end_idx], comments=True, posix=True):
        pkg, sep, desc = entry.partition(":")
        if sep:
            entries[pkg.strip()] = desc.strip()
    return entries


def parse_debian_main_weak_deps(control_text: str) -> tuple[list[str], list[str]]:
    """Return (recommends, suggests) lists for Package: plasma-fusion."""
    for stanza in control_text.strip().split("\n\n"):
        if not stanza.strip():
            continue
        msg = email.message_from_string(stanza)
        if msg.get("Package") == "plasma-fusion":
            rec_raw = msg.get("Recommends", "")
            sug_raw = msg.get("Suggests", "")
            recs = [item.strip() for item in rec_raw.replace("\n", " ").split(",") if item.strip()]
            sugs = [item.strip() for item in sug_raw.replace("\n", " ").split(",") if item.strip()]
            return recs, sugs
    raise AssertionError("Package: plasma-fusion stanza not found in packaging/debian/control")


class ToolkitDepsTest(unittest.TestCase):
    def setUp(self):
        self.root = repo_root()

    def test_fedora_spec_toolkit_deps(self):
        spec_path = self.root / "packaging" / "fedora" / "plasma-fusion.spec"
        recommends, suggests = parse_spec_main_tags(spec_path.read_text(encoding="utf-8"))

        for pkg in ("kde-gtk-config", "breeze-gtk-gtk3", "breeze-gtk-gtk4", "xdg-desktop-portal-gtk"):
            self.assertIn(pkg, recommends, f"Fedora spec plasma-fusion must recommend {pkg}")
        self.assertNotIn(
            "breeze-gtk",
            recommends,
            "Fedora spec must not recommend the breeze-gtk metapackage (pulls EOL GTK 2)",
        )
        for pkg in ("plasma-integration-qt5", "plasma-breeze-qt5"):
            self.assertIn(pkg, suggests, f"Fedora spec plasma-fusion must suggest {pkg}")

        rpmspec = shutil.which("rpmspec")
        if rpmspec:
            res = subprocess.run(
                [
                    rpmspec,
                    "--define",
                    "fedora 44",
                    "-q",
                    "--qf",
                    "[%{=NAME} RECOMMENDS %{RECOMMENDNAME}\n][%{=NAME} SUGGESTS %{SUGGESTNAME}\n]",
                    str(spec_path),
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            lines = set(res.stdout.splitlines())
            for pkg in ("kde-gtk-config", "breeze-gtk-gtk3", "breeze-gtk-gtk4", "xdg-desktop-portal-gtk"):
                self.assertIn(f"plasma-fusion RECOMMENDS {pkg}", lines)
            self.assertNotIn("plasma-fusion RECOMMENDS breeze-gtk", lines)
            for pkg in ("plasma-integration-qt5", "plasma-breeze-qt5"):
                self.assertIn(f"plasma-fusion SUGGESTS {pkg}", lines)

    def test_arch_pkgbuild_toolkit_deps(self):
        pkgbuild_path = self.root / "packaging" / "arch" / "PKGBUILD"
        optdepends = parse_arch_main_optdepends(pkgbuild_path.read_text(encoding="utf-8"))
        for pkg in ("kde-gtk-config", "breeze-gtk", "xdg-desktop-portal-gtk", "plasma5-integration", "breeze5"):
            self.assertIn(pkg, optdepends, f"Arch PKGBUILD package_plasma-fusion must list {pkg} in optdepends")
            self.assertTrue(optdepends[pkg], f"Arch PKGBUILD optdepends entry for {pkg} needs a description")

    def test_debian_control_toolkit_deps(self):
        control_path = self.root / "packaging" / "debian" / "control"
        recommends, suggests = parse_debian_main_weak_deps(control_path.read_text(encoding="utf-8"))
        for pkg in ("kde-config-gtk-style", "breeze-gtk-theme", "xdg-desktop-portal-gtk"):
            self.assertIn(pkg, recommends, f"Debian control plasma-fusion must recommend {pkg}")
        for pkg in ("plasma-integration5", "kde-style-breeze5 | kde-style-breeze-qt5"):
            self.assertIn(pkg, suggests, f"Debian control plasma-fusion must suggest {pkg}")

    def test_nixos_module_toolkit_deps(self):
        module_path = self.root / "packaging" / "nix" / "module.nix"
        code = strip_nix_comments(module_path.read_text(encoding="utf-8"))

        sys_pkgs = re.search(r"environment\.systemPackages\s*=\s*\[(.*?)\]", code, re.S)
        self.assertIsNotNone(sys_pkgs, "environment.systemPackages list not found in packaging/nix/module.nix")
        for attr in ("pkgs.kdePackages.kde-gtk-config", "pkgs.kdePackages.breeze-gtk"):
            self.assertIn(attr, sys_pkgs.group(1), f"module.nix environment.systemPackages must include {attr}")

        portals = re.search(r"xdg\.portal\.extraPortals\s*=\s*\[(.*?)\]", code, re.S)
        self.assertIsNotNone(portals, "xdg.portal.extraPortals list not found in packaging/nix/module.nix")
        self.assertIn(
            "pkgs.xdg-desktop-portal-gtk",
            portals.group(1),
            "module.nix xdg.portal.extraPortals must include pkgs.xdg-desktop-portal-gtk",
        )

        nix_instantiate = shutil.which("nix-instantiate")
        if nix_instantiate:
            subprocess.run([nix_instantiate, "--parse", str(module_path)], check=True, stdout=subprocess.DEVNULL)
            expr = f"""
            let
              lib = {{
                versionAtLeast = a: b: true;
                mkEnableOption = d: {{ inherit d; }};
                mkOption = x: x;
                mkIf = c: v: v;
                mkMerge = xs: xs;
                optionals = c: xs: if c then xs else [];
                literalExpression = s: s;
                types.path = "path";
                types.bool = "bool";
              }};
              pkgs = {{
                libnotify = "libnotify";
                glib.bin = "glib-bin";
                xdg-desktop-portal-gtk = "xdg-desktop-portal-gtk";
                kdePackages = {{
                  kwin.version = "6.8.4";
                  kde-gtk-config = "kde-gtk-config";
                  breeze-gtk = "breeze-gtk";
                }};
              }};
              mod = import {nix_path_expr(module_path)};
              res = mod {{
                inherit lib pkgs;
                config = {{
                  programs.plasma-fusion = {{
                    enable = true;
                    src = {nix_path_expr(self.root)};
                    compiledParts = false;
                    plymouth = false;
                    sddm = false;
                  }};
                  services.desktopManager.plasma6.enable = true;
                  services.displayManager.sddm.enable = false;
                }};
              }};
              cfg0 = builtins.elemAt res.config 0;
            in {{
              extraSystemPkgs = builtins.tail cfg0.environment.systemPackages;
              extraPortals = cfg0.xdg.portal.extraPortals;
            }}
            """
            ev = subprocess.run(
                [nix_instantiate, "--eval", "--strict", "--json", "-E", expr],
                capture_output=True,
                text=True,
                check=True,
            )
            data = json.loads(ev.stdout)
            self.assertIn("kde-gtk-config", data["extraSystemPkgs"])
            self.assertIn("breeze-gtk", data["extraSystemPkgs"])
            self.assertIn("xdg-desktop-portal-gtk", data["extraPortals"])

    def test_nix_path_expr_escapes_spaces_and_interpolations(self):
        path = Path('/work/pf checkout "a"\\b/${x}/module.nix')
        self.assertEqual(
            nix_path_expr(path),
            '(/. + "/work/pf checkout \\"a\\"\\\\b/\\${x}/module.nix")',
        )


if __name__ == "__main__":
    unittest.main(verbosity=2)
