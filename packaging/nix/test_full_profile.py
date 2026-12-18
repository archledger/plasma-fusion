#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Regression tests for packaging/nix/plasma-fusion-full.nix.

Exercises the Nix full-profile derivation's parameter signature, default and overridden kwinTag
handling, postBuild record generation ($out/share/plasma-fusion/full-profile), metadata, and
end-to-end discovery by tools/plasma-fusion status without requiring Nix in CI (and additionally
evaluates the file with nix-instantiate when available on PATH).
"""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

NIX_DIR = Path(__file__).resolve().parent
ROOT = NIX_DIR.parent.parent
NIX_FILE = NIX_DIR / "plasma-fusion-full.nix"
CLI = ROOT / "tools" / "plasma-fusion"

EXPECTED_PACKAGES = (
    "plasmaFusion.plasma-fusion",
    "plasmaFusion.plasma-fusion-decoration",
    "plasmaFusion.plasma-fusion-settings",
    "plasmaFusion.plasma-fusion-navigation",
    "plasmaFusion.plasma-fusion-quicklook",
    "plasmaFusion.plasma-fusion-copytext",
    "plasmaFusion.plasma-fusion-style",
    "plasmaFusion.plasma-fusion-launcherentry",
    "kdePackages.breeze",
    "kwinFusion",
)

LEGACY_PRE_FIX_NIX = """\
{ pkgs, plasmaFusion, kwinFusion }:
let
  inherit (pkgs) lib kdePackages;
  packages = [
    plasmaFusion.plasma-fusion
    plasmaFusion.plasma-fusion-decoration
    plasmaFusion.plasma-fusion-settings
    plasmaFusion.plasma-fusion-navigation
    plasmaFusion.plasma-fusion-quicklook
    plasmaFusion.plasma-fusion-copytext
    plasmaFusion.plasma-fusion-style
    kdePackages.breeze
    kwinFusion
  ];
  plasma-fusion-full = pkgs.symlinkJoin {
    name = "plasma-fusion-full-${plasmaFusion.plasma-fusion.version}";
    paths = packages;
    postBuild = ''
      mkdir -p "$out/share/doc/plasma-fusion-full"
      cat > "$out/share/doc/plasma-fusion-full/PROFILE" <<EOF
      profile=full
      kwin=${kwinFusion.version}
      plasma-fusion=${plasmaFusion.plasma-fusion.version}
      EOF
    '';
    meta = {
      description = "The Plasma Fusion full profile";
      homepage = "https://github.com/archledger/plasma-fusion";
    };
  };
in
{ inherit plasma-fusion-full; systemPackages = [ plasma-fusion-full ]; }
"""


def strip_nix_comments(text: str) -> str:
    """Drop `# ...` line comments outside quoted Nix strings."""
    lines = []
    in_indented = False
    for line in text.splitlines():
        if not in_indented:
            stripped = line.lstrip()
            if stripped.startswith("#"):
                continue
        if "''" in line:
            count = len(re.findall(r"(?<!')''(?!')", line))
            if count % 2 == 1:
                in_indented = not in_indented
        lines.append(line)
    return "\n".join(lines)


def parse_lambda_params(nix_text: str) -> dict[str, str | None]:
    """Return {param_name: default_expr_or_None} for the top-level Nix attribute-set lambda."""
    code = strip_nix_comments(nix_text).lstrip()
    if not code.startswith("{"):
        raise ValueError("top-level Nix attribute-set lambda '{ ... }:' not found")

    # Scan to the matching '}' while respecting Nix strings and nested ${...} blocks.
    parts: list[str] = []
    buf: list[str] = []
    brace_depth = 1
    str_stack: list[int] = []  # brace_depth at which each open "..." string started
    i = 1
    end_idx = None
    while i < len(code):
        ch = code[i]
        in_str = bool(str_stack) and str_stack[-1] == brace_depth
        if in_str:
            if ch == "\\" and i + 1 < len(code):
                buf.append(ch)
                buf.append(code[i + 1])
                i += 2
                continue
            if ch == "$" and i + 1 < len(code) and code[i + 1] == "{":
                brace_depth += 1
                buf.append("${")
                i += 2
                continue
            if ch == '"':
                str_stack.pop()
            buf.append(ch)
            i += 1
            continue

        if ch == '"':
            str_stack.append(brace_depth)
            buf.append(ch)
            i += 1
            continue
        if ch == "{":
            brace_depth += 1
            buf.append(ch)
            i += 1
            continue
        if ch == "}":
            brace_depth -= 1
            if brace_depth == 0:
                end_idx = i
                break
            buf.append(ch)
            i += 1
            continue
        if ch == "," and brace_depth == 1:
            parts.append("".join(buf).strip())
            buf = []
            i += 1
            continue
        buf.append(ch)
        i += 1

    if end_idx is None or not code[end_idx + 1:].lstrip().startswith(":"):
        raise ValueError("top-level Nix attribute-set lambda '{ ... }:' not found")

    tail = "".join(buf).strip()
    if tail:
        parts.append(tail)

    params: dict[str, str | None] = {}
    for entry in parts:
        if "?" in entry:
            name, default = entry.split("?", 1)
            params[name.strip()] = default.strip()
        else:
            params[entry.strip()] = None
    return params


def eval_nix_string_expr(expr: str, env: dict[str, str]) -> str:
    """Evaluate a Nix double-quoted string expression supporting removePrefix interpolations."""
    expr = expr.strip()
    if not (len(expr) >= 2 and expr[0] == '"' and expr[-1] == '"'):
        raise ValueError(f"unsupported Nix expression (expected double-quoted string): {expr!r}")
    inner = expr[1:-1]

    def eval_interp(match: re.Match[str]) -> str:
        sub = match.group(1).strip()
        if sub in env:
            return env[sub]
        rm = re.fullmatch(
            r'(?:pkgs\.)?lib\.removePrefix\s+"([^"]*)"\s+([A-Za-z0-9_.-]+)',
            sub,
        )
        if rm:
            prefix, var = rm.group(1), rm.group(2)
            if var not in env:
                raise ValueError(f"unknown Nix variable in removePrefix: {var!r}")
            val = env[var]
            return val[len(prefix):] if val.startswith(prefix) else val
        raise ValueError(f"unsupported Nix interpolation in default expression: {sub!r}")

    return re.sub(r"\$\{([^}]+)\}", eval_interp, inner)


def extract_indented_post_build(nix_text: str) -> str:
    """Extract and dedent `postBuild = '' ... '';` per Nix indented-string rules."""
    match = re.search(r"postBuild\s*=\s*''(.*?)''\s*;", nix_text, re.DOTALL)
    if not match:
        raise ValueError("postBuild = '' ... ''; block not found")
    raw = match.group(1)
    # Nix strips the first line if it contains only spaces before the first newline.
    if "\n" in raw:
        first, rest = raw.split("\n", 1)
        if first.strip() == "":
            raw = rest
    lines = raw.splitlines(keepends=True)
    indents = [len(ln) - len(ln.lstrip(" ")) for ln in lines if ln.strip()]
    min_indent = min(indents) if indents else 0
    dedented = "".join(ln[min_indent:] if ln.strip() else ln.lstrip(" ") for ln in lines)
    # Nix indented-string escapes.
    dedented = dedented.replace("''$", "$").replace("'''", "''")
    return dedented


def render_and_run_post_build(
    nix_text: str,
    out_dir: Path,
    kwin_version: str,
    kwin_tag: str | None = None,
    pf_version: str = "0.10.0",
) -> Path:
    """Evaluate kwinTag + postBuild from nix_text and run postBuild with bash."""
    params = parse_lambda_params(nix_text)
    for required in ("pkgs", "plasmaFusion", "kwinFusion"):
        if required not in params:
            raise AssertionError(f"missing required Nix parameter: {required}")

    env = {
        "kwinFusion.version": kwin_version,
        "plasmaFusion.plasma-fusion.version": pf_version,
    }
    if kwin_tag is not None:
        if "kwinTag" not in params:
            raise AssertionError("kwinTag override requested, but derivation has no kwinTag parameter")
        env["kwinTag"] = kwin_tag
    elif "kwinTag" in params:
        default_expr = params["kwinTag"]
        if default_expr is None:
            raise AssertionError("kwinTag parameter has no default value")
        env["kwinTag"] = eval_nix_string_expr(default_expr, env)

    script = extract_indented_post_build(nix_text)

    def subst(match: re.Match[str]) -> str:
        key = match.group(1).strip()
        if key not in env:
            raise AssertionError(f"unexpected Nix interpolation in postBuild: ${{{key}}}")
        return env[key]

    rendered = re.sub(r"\$\{([^}]+)\}", subst, script)
    proc_env = {
        "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
        "out": str(out_dir),
    }
    res = subprocess.run(
        ["bash", "-euo", "pipefail", "-c", rendered],
        env=proc_env,
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        raise AssertionError(f"postBuild failed ({res.returncode}): {res.stderr}")
    return out_dir


def verify_full_profile_nix(nix_text: str) -> None:
    """Assert every contract of plasma-fusion-full.nix against nix_text."""
    params = parse_lambda_params(nix_text)
    if "kwinTag" not in params or params["kwinTag"] is None:
        raise AssertionError("plasma-fusion-full.nix must accept an optional kwinTag parameter with a default")

    cases = [
        ("6.8.4-pf1", None, "v6.8.4-pf1"),
        ("v6.8.4-pf1", None, "v6.8.4-pf1"),
        ("6.8.4-pf1", "v6.8.4-pf1-custom", "v6.8.4-pf1-custom"),
    ]
    for kwin_ver, tag_override, expected_tag in cases:
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "out"
            out.mkdir()
            render_and_run_post_build(nix_text, out, kwin_ver, tag_override)
            record = out / "share" / "plasma-fusion" / "full-profile"
            legacy = out / "share" / "doc" / "plasma-fusion-full" / "PROFILE"
            if legacy.exists():
                raise AssertionError(f"legacy record path must not be written: {legacy}")
            if not record.is_file():
                raise AssertionError(f"missing profile record: {record}")
            got = record.read_text(encoding="utf-8")
            want = f"kwin={kwin_ver}\ntag={expected_tag}\n"
            if got != want:
                raise AssertionError(f"record mismatch for kwin={kwin_ver} tag={tag_override}: got {got!r}, want {want!r}")

    code = strip_nix_comments(nix_text)
    for pkg in EXPECTED_PACKAGES:
        if not re.search(rf"\b{re.escape(pkg)}\b", code):
            raise AssertionError(f"missing package in full-profile closure: {pkg}")
    if not re.search(r"license\s*=\s*lib\.licenses\.gpl2Plus\s*;", code):
        raise AssertionError("meta.license must be set to lib.licenses.gpl2Plus")
    if not re.search(r"platforms\s*=\s*lib\.platforms\.linux\s*;", code):
        raise AssertionError("meta.platforms must be set to lib.platforms.linux")


class NixFullProfileTest(unittest.TestCase):
    def setUp(self):
        target = Path(os.environ.get("PF_NIX_FULL_PROFILE", str(NIX_FILE)))
        self.nix_path = target
        self.nix_text = target.read_text(encoding="utf-8")

    def test_contract_default_prefixed_and_overridden_kwin_tag(self):
        verify_full_profile_nix(self.nix_text)

    def test_legacy_pre_fix_derivation_fails(self):
        with self.assertRaises(AssertionError):
            verify_full_profile_nix(LEGACY_PRE_FIX_NIX)

    def test_plasma_fusion_status_reads_generated_record(self):
        cases = [
            ("6.8.4-pf1", None, "v6.8.4-pf1"),
            ("6.8.4-pf1", "v6.8.4-pf1-custom", "v6.8.4-pf1-custom"),
        ]
        for kwin_ver, tag_override, expected_tag in cases:
            with tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                out = root / "out"
                pf_share = out / "share" / "plasma-fusion"
                pf_share.mkdir(parents=True)
                (pf_share / "version").write_text("0.10.0\n", encoding="utf-8")
                (pf_share / "tested-plasma.txt").write_text("6.7 6.8\n", encoding="utf-8")

                render_and_run_post_build(self.nix_text, out, kwin_ver, tag_override)

                home = root / "home"
                home.mkdir()
                env = {
                    "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
                    "HOME": str(home),
                    "XDG_DATA_HOME": str(home / ".local" / "share"),
                    "XDG_STATE_HOME": str(home / ".local" / "state"),
                    "XDG_DATA_DIRS": str(out / "share"),
                }
                res = subprocess.run(
                    ["bash", str(CLI), "status"],
                    env=env,
                    capture_output=True,
                    text=True,
                    check=False,
                )
                self.assertEqual(res.returncode, 0, f"plasma-fusion status failed: {res.stderr}")
                expected_line = (
                    f"  profile: full (the maintained KWin fork, pinned at {kwin_ver}, fork tag {expected_tag})"
                )
                self.assertIn(expected_line, res.stdout.splitlines())

    def test_real_nix_eval_if_installed(self):
        nix_instantiate = shutil.which("nix-instantiate")
        if not nix_instantiate:
            return
        for kwin_ver, tag_override, expected_tag in (
            ("6.8.4-pf1", None, "v6.8.4-pf1"),
            ("v6.8.4-pf1", None, "v6.8.4-pf1"),
            ("6.8.4-pf1", "v6.8.4-pf1-custom", "v6.8.4-pf1-custom"),
        ):
            extra = f'kwinTag = "{tag_override}";' if tag_override is not None else ""
            expr = f"""
            let
              pkgs = {{
                lib = {{
                  removePrefix = p: s:
                    let
                      pl = builtins.stringLength p;
                      sl = builtins.stringLength s;
                    in if sl >= pl && builtins.substring 0 pl s == p
                       then builtins.substring pl (sl - pl) s
                       else s;
                  licenses.gpl2Plus = "gpl2Plus";
                  platforms.linux = [ "x86_64-linux" ];
                }};
                kdePackages.breeze = "breeze";
                symlinkJoin = args: args;
              }};
              pfPkg = name: {{ inherit name; version = "0.10.0"; }};
              plasmaFusion = {{
                plasma-fusion = pfPkg "plasma-fusion";
                plasma-fusion-decoration = pfPkg "plasma-fusion-decoration";
                plasma-fusion-settings = pfPkg "plasma-fusion-settings";
                plasma-fusion-navigation = pfPkg "plasma-fusion-navigation";
                plasma-fusion-quicklook = pfPkg "plasma-fusion-quicklook";
                plasma-fusion-copytext = pfPkg "plasma-fusion-copytext";
                plasma-fusion-style = pfPkg "plasma-fusion-style";
                plasma-fusion-launcherentry = pfPkg "plasma-fusion-launcherentry";
              }};
              res = import {self.nix_path} {{
                inherit pkgs plasmaFusion;
                kwinFusion = {{ version = "{kwin_ver}"; }};
                {extra}
              }};
            in {{
              postBuild = res.plasma-fusion-full.postBuild;
              license = res.plasma-fusion-full.meta.license;
              platforms = res.plasma-fusion-full.meta.platforms;
            }}
            """
            ev = subprocess.run(
                [nix_instantiate, "--eval", "--strict", "--json", "-E", expr],
                capture_output=True,
                text=True,
                check=True,
            )
            data = json.loads(ev.stdout)
            self.assertEqual(data["license"], "gpl2Plus")
            self.assertEqual(data["platforms"], ["x86_64-linux"])
            with tempfile.TemporaryDirectory() as tmp:
                out = Path(tmp) / "out"
                out.mkdir()
                subprocess.run(
                    ["bash", "-euo", "pipefail", "-c", data["postBuild"]],
                    env={"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "out": str(out)},
                    check=True,
                )
                record = out / "share" / "plasma-fusion" / "full-profile"
                self.assertEqual(record.read_text(encoding="utf-8"), f"kwin={kwin_ver}\ntag={expected_tag}\n")


if __name__ == "__main__":
    unittest.main(verbosity=2)
