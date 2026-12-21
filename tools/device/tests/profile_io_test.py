#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Unit and integration tests for tools/device/profile-io.py and plasma-fusion
export / import / tiling-shortcuts subcommands.

Runs offline tests in isolated scratch directories and online tests on a private
dbus-run-session bus backed by packages/powerfx/tests/mock-session.py (never touching
the user's live session).
"""
import json
import os
import shutil
import stat
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOP = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
PROFILE_IO = os.path.join(TOP, "tools", "device", "profile-io.py")
CLI = os.path.join(TOP, "tools", "plasma-fusion")
MOCK_SESSION = os.path.join(TOP, "packages", "powerfx", "tests", "mock-session.py")
SESSION_BUS_CONF = os.path.join(TOP, "packages", "kcm-cpp", "tests", "session-bus.conf")
APP_PAIR_HELPER = os.path.join(TOP, "packages", "apppairs", "plasma-fusion-app-pair")
CONFIG_WRITE_HELPER = os.path.join(TOP, "packages", "config-write", "plasma-fusion-config-write")
LAYOUT_DIR = os.path.join(TOP, "packages", "look-and-feel", "common", "contents", "layouts")


def _build_fake_pkg(root):
    pkg = os.path.join(root, "pkg")
    os.makedirs(os.path.join(pkg, "bin"), exist_ok=True)
    os.makedirs(os.path.join(pkg, "share", "plasma-fusion", "tools", "device"), exist_ok=True)
    os.makedirs(os.path.join(pkg, "libexec", "plasma-fusion"), exist_ok=True)
    os.symlink(CLI, os.path.join(pkg, "bin", "plasma-fusion"))
    os.symlink(PROFILE_IO, os.path.join(pkg, "share", "plasma-fusion", "tools", "device", "profile-io.py"))
    os.symlink(APP_PAIR_HELPER, os.path.join(pkg, "libexec", "plasma-fusion", "plasma-fusion-app-pair"))
    os.symlink(CONFIG_WRITE_HELPER, os.path.join(pkg, "libexec", "plasma-fusion", "plasma-fusion-config-write"))
    with open(os.path.join(pkg, "share", "plasma-fusion", "version"), "w", encoding="utf-8") as f:
        f.write("0.11.0-test\n")
    lnf_layouts = os.path.join(pkg, "share", "plasma", "look-and-feel", "org.plasmafusion.dark.desktop", "contents", "layouts")
    os.makedirs(lnf_layouts, exist_ok=True)
    with open(os.path.join(lnf_layouts, "export-layout.js"), "w", encoding="utf-8") as f:
        f.write(
            'print(JSON.stringify({ version: 1, screens: screenCount, left: [], panels: ['
            '{ screen: 0, location: "top", height: 34, floating: false, lengthMode: "fill", '
            'alignment: "center", hiding: "none", opacity: "adaptive", floatingApplets: false, '
            'config: [], widgets: [{ type: "org.plasmafusion.quicksettings", shortcut: "", config: [] }] }] }));\n'
        )
    with open(os.path.join(lnf_layouts, "import-layout.js"), "w", encoding="utf-8") as f:
        f.write(
            'if (PHASE === "remove") { print(JSON.stringify({ removed: panels().length })); }\n'
            'else { print(JSON.stringify({ panels: LAYOUT.panels.length, widgets: 1, screens: screenCount, notInstalled: [], leftOut: 0, keys: [] })); }\n'
        )
    return pkg


def _base_env(root, pkg, bus_addr=None):
    env = {
        "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
        "HOME": os.path.join(root, "home"),
        "XDG_CONFIG_HOME": os.path.join(root, "config"),
        "XDG_DATA_HOME": os.path.join(root, "data"),
        "XDG_STATE_HOME": os.path.join(root, "state"),
        "XDG_CACHE_HOME": os.path.join(root, "cache"),
        "XDG_DATA_DIRS": os.path.join(pkg, "share"),
    }
    for key in ("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME"):
        os.makedirs(env[key], exist_ok=True)
    if bus_addr:
        env["DBUS_SESSION_BUS_ADDRESS"] = bus_addr
        rt = os.path.join(root, "runtime")
        os.makedirs(rt, mode=0o700, exist_ok=True)
        env["XDG_RUNTIME_DIR"] = rt
    return env


def _run_cli(pkg, env, *args, stdin_bytes=None):
    return subprocess.run(
        ["bash", os.path.join(pkg, "bin", "plasma-fusion"), *args],
        env=env,
        input=stdin_bytes,
        capture_output=True,
        timeout=30,
        check=False,
    )


class OfflineProfileIoTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="pf-profile-io-off-")
        self.pkg = _build_fake_pkg(self.tmp)
        self.env = _base_env(self.tmp, self.pkg)

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def _seed_offline_state(self):
        cfg = self.env["XDG_CONFIG_HOME"]
        data = self.env["XDG_DATA_HOME"]
        with open(os.path.join(cfg, "plasmafusionrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Effects]\nGlass=Reduced\n\n"
                "[Icons]\nAppIcons=designs\n\n"
                "[Shortcuts]\nTilingPreset=vim\n"
                "TilingPresetOwned=Plasma Fusion: Tile Workspace\n"
            )
        with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Effect-overview]\nBorderActivate=9\n\n"
                "[Desktops]\nRows=1\n\n"
                "[Script-plasmafusion-snap]\nGestureSwipeUp3=grid\n"
            )
        with open(os.path.join(cfg, "kdeglobals"), "w", encoding="utf-8") as f:
            f.write(
                "[KDE]\nLookAndFeelPackage=org.plasmafusion.light.desktop\n"
                "AnimationDurationFactor=0\n\n"
                "[General]\nAccentColor=47,111,223\n"
            )
        with open(os.path.join(cfg, "kglobalshortcutsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[kwin]\n"
                "Plasma Fusion: Snap Left=Meta+Left,none,Snap Left\n"
                "Plasma Fusion: Tile Workspace=Meta+Shift+Space,none,Tile Workspace\n"
                "Plasma Fusion: Toggle Mic and Camera Kill Switch=Meta+Shift+M,none,Toggle Kill Switch\n"
                "Plasma Fusion: Toggle Presentation Mode=Meta+Shift+P,none,Toggle Presentation Mode\n"
                "Plasma Fusion: Next Favorite Output=Meta+Shift+O,none,Next Favorite Output\n"
                "Plasma Fusion: Tablet Window Mode=Meta+T,none,Tablet Window Mode\n\n"
                "[services][org.plasmafusion.notifications.desktop]\n"
                "_launch=Meta+N\n"
            )
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][2]\nlocation=3\nplugin=org.kde.panel\n\n"
                "[Containments][2][Applets][3]\nplugin=org.plasmafusion.livechips\n\n"
                "[Containments][2][Applets][3][Configuration][General]\n"
                "alwaysShowIsland=true\n\n"
                "[Containments][2][Applets][4]\nplugin=org.plasmafusion.quicksettings\n\n"
                "[Containments][2][Applets][4][Configuration][General]\n"
                "sharedRevision=50\n"
                "tileOrder=wifi,bluetooth,vpn,presentation,precall\n"
                "hiddenTiles=hotspot\n"
                "addedTiles=chargelimit,presentation,precall\n"
                "popupWidth=432\n"
                "lastVpnConnection=secret-corp\n"
                "lockedA2dpDevices=AA:BB:CC\n"
                "airplaneRestore=wifi\n"
                'clipboardSnippets=[{"id":"s-1","title":"Demo","tags":["ops","Ops"],"body":"line1\\u2028line2"}]\n'
            )
        apps = os.path.join(data, "applications")
        os.makedirs(apps, exist_ok=True)
        pair_file = os.path.join(apps, "org.plasmafusion.pair-112233445566.desktop")
        with open(pair_file, "w", encoding="utf-8") as f:
            f.write(
                "[Desktop Entry]\nType=Application\nName=Ignored\n"
                'Exec="/some/old/path" open %k\n'
                "X-PlasmaFusion-PairLeft=org.kde.dolphin.desktop\n"
                "X-PlasmaFusion-PairRight=org.kde.konsole.desktop\n"
                "X-PlasmaFusion-PairShare=0.3333\n"
            )
        # Symlink pair file MUST be ignored on export.
        os.symlink(pair_file, os.path.join(apps, "org.plasmafusion.pair-deadbeef0000.desktop"))

    def test_offline_export_and_import_roundtrip(self):
        self._seed_offline_state()
        out_path = os.path.join(self.tmp, "profile.json")
        res = _run_cli(self.pkg, self.env, "export", out_path, "--no-layout")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        mode = stat.S_IMODE(os.stat(out_path).st_mode)
        self.assertEqual(mode, 0o600)

        with open(out_path, encoding="utf-8") as f:
            doc = json.load(f)
        self.assertEqual(doc["format"], "plasma-fusion-settings")
        self.assertEqual(doc["version"], 2)
        self.assertNotIn("layout", doc)
        self.assertEqual(doc["settings"]["glass"], 1)
        self.assertEqual(doc["settings"]["iconsMode"], 0)
        self.assertEqual(doc["settings"]["tilingShortcutPreset"], 1)
        self.assertEqual(doc["settings"]["style"], 0)
        self.assertEqual(doc["settings"]["accentMode"], 1)
        self.assertEqual(doc["settings"]["accentColor"], "#2f6fdf")
        self.assertEqual(doc["settings"]["gestureSwipeUp"], 3)
        self.assertIs(doc["settings"]["alwaysShowIsland"], True)

        # Allowlisted shortcuts present; internal IPC action excluded.
        sc_map = {(s["component"], s["action"]): s["keys"] for s in doc["shortcuts"]}
        self.assertIn(("kwin", "Plasma Fusion: Snap Left"), sc_map)
        self.assertIn(("kwin", "Plasma Fusion: Toggle Mic and Camera Kill Switch"), sc_map)
        self.assertIn(("kwin", "Plasma Fusion: Toggle Presentation Mode"), sc_map)
        self.assertIn(("kwin", "Plasma Fusion: Next Favorite Output"), sc_map)
        self.assertIn(("org.plasmafusion.notifications.desktop", "_launch"), sc_map)
        self.assertNotIn(("kwin", "Plasma Fusion: Tablet Window Mode"), sc_map)

        # App pairs exported cleanly with preserved desktop id (symlink ignored, no Exec leaked).
        self.assertEqual(
            doc["appPairs"],
            [{
                "id": "org.plasmafusion.pair-112233445566.desktop",
                "left": "org.kde.dolphin.desktop",
                "right": "org.kde.konsole.desktop",
                "share": 0.3333,
            }],
        )

        # Quick Settings exported with sensitive keys excluded.
        self.assertEqual(doc["quickSettings"], {
            "tileOrder": ["wifi", "bluetooth", "vpn", "presentation", "precall"],
            "hiddenTiles": ["hotspot"],
            "addedTiles": ["chargelimit", "presentation", "precall"],
            "popupWidth": 432,
        })

        # Snippets normalized and deduplicated tags.
        self.assertEqual(len(doc["snippets"]), 1)
        self.assertEqual(doc["snippets"][0]["tags"], ["ops"])
        self.assertEqual(doc["snippets"][0]["body"], "line1\u2028line2")

        # Export to stdout works and matches JSON.
        res_stdout = _run_cli(self.pkg, self.env, "export", "--no-layout", "--section", "snippets")
        self.assertEqual(res_stdout.returncode, 0, res_stdout.stderr.decode())
        only_sn = json.loads(res_stdout.stdout.decode("utf-8"))
        self.assertEqual(list(only_sn.keys()), ["format", "version", "snippets"])

        # Import into fresh offline destination HOME: dry-run mutates nothing, real import writes all sections.
        dst_root = os.path.join(self.tmp, "dst")
        dst_env = _base_env(dst_root, self.pkg)
        # Seed minimal appletsrc with 2 Quick Settings widgets, 1 Live Chips widget, and minimal kglobalshortcutsrc.
        with open(os.path.join(dst_env["XDG_CONFIG_HOME"], "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][2][Applets][3]\nplugin=org.plasmafusion.livechips\n"
                "[Containments][2][Applets][3][Configuration][General]\nalwaysShowIsland=false\n"
                "[Containments][2][Applets][4]\nplugin=org.plasmafusion.quicksettings\n"
                "[Containments][2][Applets][4][Configuration][General]\nsharedRevision=5\n"
                "[Containments][9][Applets][11]\nplugin=org.plasmafusion.quicksettings\n"
                "[Containments][9][Applets][11][Configuration][General]\nsharedRevision=3\n"
            )
        with open(os.path.join(dst_env["XDG_CONFIG_HOME"], "kglobalshortcutsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[kwin]\n"
                "Plasma Fusion: Snap Left=none,none,Snap Left\n"
                "Plasma Fusion: Tile Workspace=none,none,Tile Workspace\n"
                "Plasma Fusion: Toggle Mic and Camera Kill Switch=none,none,Toggle Kill Switch\n"
                "Plasma Fusion: Toggle Presentation Mode=none,none,Toggle Presentation Mode\n"
                "Plasma Fusion: Next Favorite Output=none,none,Next Favorite Output\n"
                "[services][org.plasmafusion.notifications.desktop]\n_launch=\n"
            )

        dry = _run_cli(self.pkg, dst_env, "import", out_path, "--dry-run")
        self.assertEqual(dry.returncode, 0, dry.stderr.decode())
        self.assertIn("[dry-run]", dry.stdout.decode())
        self.assertFalse(os.path.exists(os.path.join(dst_env["XDG_CONFIG_HOME"], "plasmafusionrc")))
        self.assertFalse(os.path.exists(os.path.join(dst_env["XDG_DATA_HOME"], "applications")))

        imp = _run_cli(self.pkg, dst_env, "import", out_path)
        self.assertEqual(imp.returncode, 0, imp.stderr.decode())
        with open(os.path.join(dst_env["XDG_CONFIG_HOME"], "plasmafusionrc"), encoding="utf-8") as f:
            pf_rc = f.read()
        self.assertIn("Glass=Reduced", pf_rc)
        self.assertIn("AppIcons=designs", pf_rc)
        self.assertIn("TilingPreset=vim", pf_rc)
        with open(os.path.join(dst_env["XDG_CONFIG_HOME"], "kglobalshortcutsrc"), encoding="utf-8") as f:
            self.assertIn("Plasma Fusion: Next Favorite Output=Meta+Shift+O,", f.read())

        # App pair .desktop preserves source id and pins to installed helper path (never old Exec).
        apps_dst = os.path.join(dst_env["XDG_DATA_HOME"], "applications")
        pair_files = [n for n in os.listdir(apps_dst) if n.startswith("org.plasmafusion.pair-")]
        self.assertEqual(pair_files, ["org.plasmafusion.pair-112233445566.desktop"])
        with open(os.path.join(apps_dst, pair_files[0]), encoding="utf-8") as f:
            desktop_text = f.read()
        expected_helper = os.path.abspath(os.path.join(self.pkg, "libexec", "plasma-fusion", "plasma-fusion-app-pair"))
        self.assertIn(f'Exec="{expected_helper}" open %k', desktop_text)
        self.assertIn("X-PlasmaFusion-PairShare=0.3333", desktop_text)

        # Both Quick Settings widgets updated and given identical monotonic sharedRevision > 5,
        # and the Live Chips widget received alwaysShowIsland=true.
        with open(os.path.join(dst_env["XDG_CONFIG_HOME"], "plasma-org.kde.plasma.desktop-appletsrc"), encoding="utf-8") as f:
            applets_text = f.read()
        self.assertEqual(applets_text.count("tileOrder=wifi,bluetooth,vpn,presentation,precall"), 2)
        self.assertEqual(applets_text.count("popupWidth=432"), 2)
        self.assertEqual(applets_text.count("line1"), 2)
        self.assertIn("alwaysShowIsland=true", applets_text)

    def test_keep_above_border_and_scratchpad_shortcuts_roundtrip(self):
        # Default when KeepAboveBorder is unset: true.
        default_out = os.path.join(self.tmp, "default.json")
        res = _run_cli(self.pkg, self.env, "export", default_out, "--no-layout", "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(default_out, encoding="utf-8") as f:
            default_doc = json.load(f)
        self.assertIs(default_doc["settings"].get("keepAboveBorder"), True)

        cfg = self.env["XDG_CONFIG_HOME"]
        with open(os.path.join(cfg, "plasmafusionrc"), "w", encoding="utf-8") as f:
            f.write("[Decoration]\nKeepAboveBorder=false\n")
        with open(os.path.join(cfg, "kglobalshortcutsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[kwin]\n"
                "Plasma Fusion: Toggle Scratchpad=Meta+Alt+G,none,Toggle Scratchpad\n"
                "Plasma Fusion: Assign Window to Scratchpad=Meta+Alt+H,none,Assign Window to Scratchpad\n"
                "Plasma Fusion: Toggle Sticky Floating Window=Meta+Alt+P,none,Toggle Sticky Floating Window\n"
            )

        out_path = os.path.join(self.tmp, "ergonomics.json")
        res = _run_cli(self.pkg, self.env, "export", out_path, "--no-layout")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(out_path, encoding="utf-8") as f:
            doc = json.load(f)
        self.assertIs(doc["settings"].get("keepAboveBorder"), False)
        sc_map = {(s["component"], s["action"]): s["keys"] for s in doc["shortcuts"]}
        self.assertEqual(sc_map.get(("kwin", "Plasma Fusion: Toggle Scratchpad")), ["Meta+Alt+G"])
        self.assertEqual(sc_map.get(("kwin", "Plasma Fusion: Assign Window to Scratchpad")), ["Meta+Alt+H"])
        self.assertEqual(sc_map.get(("kwin", "Plasma Fusion: Toggle Sticky Floating Window")), ["Meta+Alt+P"])

        # Import into fresh destination HOME.
        dst_root = os.path.join(self.tmp, "dst-ergonomics")
        dst_env = _base_env(dst_root, self.pkg)
        with open(os.path.join(dst_env["XDG_CONFIG_HOME"], "kglobalshortcutsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[kwin]\n"
                "Plasma Fusion: Toggle Scratchpad=none,none,Toggle Scratchpad\n"
                "Plasma Fusion: Assign Window to Scratchpad=none,none,Assign Window to Scratchpad\n"
                "Plasma Fusion: Toggle Sticky Floating Window=none,none,Toggle Sticky Floating Window\n"
            )
        imp = _run_cli(self.pkg, dst_env, "import", out_path)
        self.assertEqual(imp.returncode, 0, imp.stderr.decode())
        with open(os.path.join(dst_env["XDG_CONFIG_HOME"], "plasmafusionrc"), encoding="utf-8") as f:
            self.assertIn("KeepAboveBorder=false", f.read())
        with open(os.path.join(dst_env["XDG_CONFIG_HOME"], "kglobalshortcutsrc"), encoding="utf-8") as f:
            kga_text = f.read()
        self.assertIn("Plasma Fusion: Toggle Scratchpad=Meta+Alt+G,", kga_text)
        self.assertIn("Plasma Fusion: Assign Window to Scratchpad=Meta+Alt+H,", kga_text)
        self.assertIn("Plasma Fusion: Toggle Sticky Floating Window=Meta+Alt+P,", kga_text)

        # Non-bool keepAboveBorder is ignored without altering the existing value.
        bad_path = os.path.join(self.tmp, "bad-keepabove.json")
        with open(bad_path, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"keepAboveBorder": "yes"}}, f)
        bad_res = _run_cli(self.pkg, dst_env, "import", bad_path)
        self.assertEqual(bad_res.returncode, 0, bad_res.stderr.decode())
        self.assertIn("0 value(s) applied (1 ignored)", bad_res.stdout.decode())
        with open(os.path.join(dst_env["XDG_CONFIG_HOME"], "plasmafusionrc"), encoding="utf-8") as f:
            self.assertIn("KeepAboveBorder=false", f.read())

        # Explicit true restores KeepAboveBorder=true.
        true_path = os.path.join(self.tmp, "true-keepabove.json")
        with open(true_path, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"keepAboveBorder": True}}, f)
        true_res = _run_cli(self.pkg, dst_env, "import", true_path)
        self.assertEqual(true_res.returncode, 0, true_res.stderr.decode())
        with open(os.path.join(dst_env["XDG_CONFIG_HOME"], "plasmafusionrc"), encoding="utf-8") as f:
            self.assertIn("KeepAboveBorder=true", f.read())

    def test_v1_backward_compatibility(self):
        v1_path = os.path.join(self.tmp, "v1.json")
        v1 = {
            "format": "plasma-fusion-settings",
            "version": 1,
            "settings": {"glass": 2, "hotCorner": False},
            "layout": {
                "version": 1,
                "panels": [{
                    "screen": 0, "location": "top", "height": 34, "floating": False,
                    "floatingApplets": False, "lengthMode": "fill", "alignment": "center",
                    "hiding": "none", "opacity": "adaptive", "config": [], "widgets": [],
                }],
            },
        }
        with open(v1_path, "w", encoding="utf-8") as f:
            json.dump(v1, f)
        res = _run_cli(self.pkg, self.env, "import", v1_path)
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(self.env["XDG_CONFIG_HOME"], "plasmafusionrc"), encoding="utf-8") as f:
            self.assertIn("Glass=Solid", f.read())

    def test_security_hardening_refusals(self):
        good = {"format": "plasma-fusion-settings", "version": 2, "settings": {"glass": 1}}
        good_path = os.path.join(self.tmp, "good.json")
        with open(good_path, "w", encoding="utf-8") as f:
            json.dump(good, f)

        # 1. Symlink refusal on import & export.
        sym_in = os.path.join(self.tmp, "sym-in.json")
        os.symlink(good_path, sym_in)
        r = _run_cli(self.pkg, self.env, "import", sym_in)
        self.assertEqual(r.returncode, 1)
        self.assertIn("symbolic link", r.stderr.decode().lower())

        target = os.path.join(self.tmp, "target.txt")
        with open(target, "w", encoding="utf-8") as f:
            f.write("untouched")
        sym_out = os.path.join(self.tmp, "sym-out.json")
        os.symlink(target, sym_out)
        r = _run_cli(self.pkg, self.env, "export", sym_out, "--no-layout")
        self.assertEqual(r.returncode, 1)
        self.assertIn("symbolic link", r.stderr.decode().lower())
        with open(target, encoding="utf-8") as f:
            self.assertEqual(f.read(), "untouched")

        # 2. FIFO refusal (must not block!).
        fifo = os.path.join(self.tmp, "pipe.json")
        os.mkfifo(fifo)
        r = _run_cli(self.pkg, self.env, "import", fifo)
        self.assertEqual(r.returncode, 1)
        self.assertIn("not a regular file", r.stderr.decode().lower())

        # 3. Over 8 MiB file refusal.
        huge = os.path.join(self.tmp, "huge.json")
        with open(huge, "wb") as f:
            f.truncate(8 * 1024 * 1024 + 10)
        r = _run_cli(self.pkg, self.env, "import", huge)
        self.assertEqual(r.returncode, 1)
        self.assertIn("8 mib", r.stderr.decode().lower())

        # 4. Malicious / disallowed schema payloads refused before any write.
        bad_cases = [
            ("bad-version", {"format": "plasma-fusion-settings", "version": 99, "settings": {"glass": 1}}),
            ("exec-injection", dict(good, appPairs=[{"left": "a.desktop", "right": "b.desktop", "share": 0.5, "Exec": "id"}])),
            ("path-traversal", dict(good, appPairs=[{"left": "../a.desktop", "right": "b.desktop", "share": 0.5}])),
            ("same-app-pair", dict(good, appPairs=[{"left": "a.desktop", "right": "a.desktop", "share": 0.5}])),
            ("too-many-pairs", dict(good, appPairs=[{"left": f"a{i}.desktop", "right": f"b{i}.desktop", "share": 0.5} for i in range(65)])),
            ("bad-pair-id", dict(good, appPairs=[{"id": "../evil.desktop", "left": "a.desktop", "right": "b.desktop", "share": 0.5}])),
            ("dup-pair-id", dict(good, appPairs=[
                {"id": "org.plasmafusion.pair-dup1.desktop", "left": "a.desktop", "right": "b.desktop", "share": 0.5},
                {"id": "org.plasmafusion.pair-dup1.desktop", "left": "c.desktop", "right": "d.desktop", "share": 0.5},
            ])),
            ("ipc-shortcut", dict(good, shortcuts=[{"component": "kwin", "action": "Plasma Fusion: Tablet Window Mode", "keys": ["Meta+T"]}])),
            ("vpn-key", dict(good, quickSettings={"lastVpnConnection": "corp"})),
            ("airplane-key", dict(good, quickSettings={"airplaneRestore": "wifi"})),
            ("a2dp-key", dict(good, quickSettings={"lockedA2dpDevices": "00:11"})),
            ("bad-tile", dict(good, quickSettings={"tileOrder": ["wifi", "evil"]})),
            ("bad-width", dict(good, quickSettings={"popupWidth": 999})),
            ("transient-presentation-key", dict(good, layout={
                "version": 1,
                "panels": [{
                    "screen": 0, "location": "top", "height": 34, "floating": False,
                    "floatingApplets": False, "lengthMode": "fill", "alignment": "center",
                    "hiding": "none", "opacity": "adaptive",
                    "config": [{"group": ["General"], "keys": {"presentationHideIcons": "true"}}],
                    "widgets": [],
                }],
            })),
            ("huge-snippet", dict(good, snippets=[{"id": "s1", "title": "t", "tags": [], "body": "x" * 16385}])),
            ("too-many-snippets", dict(good, snippets=[{"id": f"s{i}", "title": "t", "tags": [], "body": "ok"} for i in range(201)])),
        ]
        for label, payload in bad_cases:
            p = os.path.join(self.tmp, f"{label}.json")
            with open(p, "w", encoding="utf-8") as f:
                json.dump(payload, f)
            r = _run_cli(self.pkg, self.env, "import", p)
            self.assertEqual(r.returncode, 1, f"{label} unexpectedly succeeded")
            self.assertFalse(os.path.exists(os.path.join(self.env["XDG_CONFIG_HOME"], "plasmafusionrc")), f"{label} mutated config")

    def test_tiling_apply_requires_online_kglobalaccel(self):
        r = _run_cli(self.pkg, self.env, "tiling-shortcuts", "apply", "vim")
        self.assertEqual(r.returncode, 1)
        self.assertIn("kglobalaccel", r.stderr.decode().lower())

    def test_offline_unsupported_shortcut_omitted_and_conflict_preserves_existing(self):
        cfg = self.env["XDG_CONFIG_HOME"]
        with open(os.path.join(cfg, "kglobalshortcutsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[kwin]\n"
                "Overview=Meta+A,none,Overview\n"
                "Plasma Fusion: Snap Left=Meta+Menu,none,Snap Left\n"
                "Plasma Fusion: Snap Right=Hyper+MysteryKey,none,Snap Right\n"
                "ExternalAction=Meta+B,none,ExternalAction\n"
            )
        exp = _run_cli(self.pkg, self.env, "export", "--no-layout", "--section", "shortcuts")
        self.assertEqual(exp.returncode, 0, exp.stderr.decode())
        self.assertIn("omitted kwin / Plasma Fusion: Snap Right", exp.stderr.decode())
        doc = json.loads(exp.stdout.decode("utf-8"))
        sc_map = {(s["component"], s["action"]): s["keys"] for s in doc["shortcuts"]}
        # Menu key is supported and preserved; unparseable binding is omitted (never exported as []).
        self.assertEqual(sc_map[("kwin", "Plasma Fusion: Snap Left")], ["Meta+Menu"])
        self.assertNotIn(("kwin", "Plasma Fusion: Snap Right"), sc_map)

        # Importing a conflicting replacement (Overview: Meta+A -> Meta+B held by ExternalAction)
        # MUST preserve Overview=Meta+A instead of clearing it first.
        conflict_path = os.path.join(self.tmp, "conflict-sc.json")
        with open(conflict_path, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "shortcuts": [
                    {"component": "kwin", "action": "Overview", "keys": ["Meta+B"]},
                ],
            }, f)
        imp = _run_cli(self.pkg, self.env, "import", conflict_path, "--section", "shortcuts")
        self.assertEqual(imp.returncode, 0, imp.stderr.decode())
        self.assertIn("skipped kwin / Overview", imp.stdout.decode())
        with open(os.path.join(cfg, "kglobalshortcutsrc"), encoding="utf-8") as f:
            after = f.read()
        self.assertIn("Overview=Meta+A,", after)

    def test_offline_topbar_widgets_reported_skipped(self):
        p = os.path.join(self.tmp, "topbar.json")
        with open(p, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "settings": {"globalMenu": True, "systemMeters": True},
            }, f)
        res = _run_cli(self.pkg, self.env, "import", p, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        out = res.stdout.decode()
        self.assertIn("settings: 0 value(s) applied", out)
        self.assertIn("globalMenu requires a running Plasma desktop", out)
        self.assertIn("systemMeters requires a running Plasma desktop", out)

    def test_offline_kconfig_escaping_large_snippets_comma_shortcut_and_section_checks(self):
        # 1. Non-string panel choices return a clean validation error instead of TypeError.
        bad_layout = os.path.join(self.tmp, "bad-layout.json")
        with open(bad_layout, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "layout": {
                    "version": 1,
                    "panels": [{
                        "screen": 0, "location": [], "height": 30, "floating": False,
                        "floatingApplets": False, "lengthMode": "fill", "alignment": [],
                        "hiding": "none", "opacity": "translucent", "config": [], "widgets": [],
                    }],
                },
            }, f)
        res = _run_cli(self.pkg, self.env, "import", bad_layout, "--dry-run")
        self.assertEqual(res.returncode, 1)
        self.assertNotIn("Traceback", res.stderr.decode())
        self.assertIn("invalid", res.stderr.decode())

        # 2. Explicitly requesting a section missing from a profile fails without mutating.
        settings_only = os.path.join(self.tmp, "settings-only.json")
        with open(settings_only, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"glass": "Reduced"}}, f)
        res = _run_cli(self.pkg, self.env, "import", settings_only, "--section", "snippets")
        self.assertEqual(res.returncode, 1)
        self.assertIn("requested section(s) not present", res.stderr.decode())

        # 3. Explicitly exporting quick-settings when no widget exists fails with exit 1.
        res = _run_cli(self.pkg, self.env, "export", "--section", "quick-settings")
        self.assertEqual(res.returncode, 1)
        self.assertIn("quick-settings", res.stderr.decode())

        # 4. Seed Quick Settings widget, then import KConfig-escaped + >150 KiB snippets,
        #    modified comma shortcut ("Ctrl+,"), and fusionDecoration: true (Aurorae fallback).
        cfg = self.env["XDG_CONFIG_HOME"]
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][2]\nlocation=3\nplugin=org.kde.panel\n\n"
                "[Containments][2][Applets][4]\nplugin=org.plasmafusion.quicksettings\n\n"
                "[Containments][2][Applets][4][Configuration][General]\n"
                "sharedRevision=5\n"
            )
        with open(os.path.join(cfg, "kglobalshortcutsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[kwin]\n"
                "Plasma Fusion: Snap Left=Meta+Left,none,Snap Left\n"
            )
        for theme_name in ("PlasmaFusionDark", "PlasmaFusionDark-Left"):
            aurorae_dir = os.path.join(self.env["XDG_DATA_HOME"], "aurorae", "themes", theme_name)
            os.makedirs(aurorae_dir, exist_ok=True)
            with open(os.path.join(aurorae_dir, "metadata.desktop"), "w", encoding="utf-8") as f:
                f.write(f"[Desktop Entry]\nName={theme_name}\n")
        big_body = ("line1\\path\nline2\ttab\u2028sep1\u2029sep2\n" + ("x" * 1600))
        snippets = [{"id": f"big-{i}", "title": f"Big {i}", "tags": ["ops"], "body": big_body} for i in range(100)]
        self.assertGreater(len(json.dumps(snippets)), 150 * 1024)
        prof = os.path.join(self.tmp, "big-prof.json")
        with open(prof, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "settings": {"fusionDecoration": True},
                "snippets": snippets,
                "shortcuts": [
                    {"component": "kwin", "action": "Plasma Fusion: Snap Left", "keys": ["Ctrl+,"]},
                ],
            }, f)
        res = _run_cli(self.pkg, self.env, "import", prof)
        self.assertEqual(res.returncode, 0, res.stderr.decode())

        with open(os.path.join(cfg, "kwinrc"), encoding="utf-8") as f:
            kwin_text = f.read()
        self.assertIn("[org.kde.kdecoration2]", kwin_text)
        self.assertTrue(
            "library=org.plasmafusion.decoration" in kwin_text
            or (
                "library=org.kde.kwin.aurorae.v2" in kwin_text
                and "theme=__aurorae__svg__PlasmaFusionDark" in kwin_text
            ),
            f"unexpected kwinrc decoration config:\n{kwin_text}",
        )

        # Export back offline and confirm KConfig escapes (\n, \\, \t) and Ctrl+, survived intact.
        out_path = os.path.join(self.tmp, "big-roundtrip.json")
        res = _run_cli(self.pkg, self.env, "export", out_path, "--no-layout")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(out_path, encoding="utf-8") as f:
            rt = json.load(f)
        self.assertEqual(len(rt["snippets"]), 100)
        self.assertEqual(rt["snippets"][0]["body"], big_body)
        by_act = {(s["component"], s["action"]): s["keys"] for s in rt["shortcuts"]}
        self.assertEqual(by_act[("kwin", "Plasma Fusion: Snap Left")], ["Ctrl+,"])

    def test_offline_aurorae_leftcircles_hotcorner_critical_magnify_and_unparsed_clear(self):
        import importlib.util
        from unittest import mock

        cfg = self.env["XDG_CONFIG_HOME"]
        data = self.env["XDG_DATA_HOME"]
        for theme_name in ("PlasmaFusionDark", "PlasmaFusionDark-Left"):
            adir = os.path.join(data, "aurorae", "themes", theme_name)
            os.makedirs(adir, exist_ok=True)
            with open(os.path.join(adir, "metadata.desktop"), "w", encoding="utf-8") as f:
                f.write(f"[Desktop Entry]\nName={theme_name}\n")

        # 1. Aurorae fallback must select -Left for LeftCircles (1) and standard for ShowOnHover (2).
        spec = importlib.util.spec_from_file_location("pf_profile_io", PROFILE_IO)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        env_patch = dict(self.env, XDG_DATA_DIRS=data)
        with mock.patch.dict(os.environ, env_patch, clear=True), mock.patch.object(mod, "_cpp_decoration_installed", return_value=False):
            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 1}, online=False)
            kwin_lc = mod.read_kconfig_file("kwinrc")
            self.assertEqual(kwin_lc.get((mod.KWIN_DECO_GROUP, "library")), "org.kde.kwin.aurorae.v2")
            self.assertEqual(kwin_lc.get((mod.KWIN_DECO_GROUP, "theme")), "__aurorae__svg__PlasmaFusionDark-Left")
            self.assertEqual(kwin_lc.get((mod.KWIN_DECO_GROUP, "ButtonsOnLeft")), "XIA")
            self.assertEqual(kwin_lc.get((mod.KWIN_DECO_GROUP, "ButtonsOnRight")), "_")

            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 2}, online=False)
            kwin_hover = mod.read_kconfig_file("kwinrc")
            self.assertEqual(kwin_hover.get((mod.KWIN_DECO_GROUP, "theme")), "__aurorae__svg__PlasmaFusionDark")
            self.assertEqual(kwin_hover.get((mod.KWIN_DECO_GROUP, "ButtonsOnLeft")), "M")
            self.assertEqual(kwin_hover.get((mod.KWIN_DECO_GROUP, "ButtonsOnRight")), "IAX")

        # 1b. Compiled decoration installed: LeftCircles MUST still sync ButtonsOnLeft=XIA and
        #     ButtonsOnRight=_ for kde-gtk-config / CSD browsers, saving and restoring any
        #     customized non-default order on switch away.
        with mock.patch.dict(os.environ, env_patch, clear=True), mock.patch.object(mod, "_cpp_decoration_installed", return_value=True):
            # Standard order -> LeftCircles -> RightGlyphs restores M/IAX.
            with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
                f.write("[org.kde.kdecoration2]\nButtonsOnLeft=M\nButtonsOnRight=IAX\n")
            with open(os.path.join(cfg, "plasmafusionrc"), "w", encoding="utf-8") as f:
                f.write("[Decoration]\nButtonStyle=RightGlyphs\n")
            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 1}, online=False)
            kwin_cpp_lc = mod.read_kconfig_file("kwinrc")
            fusion_cpp_lc = mod.read_kconfig_file("plasmafusionrc")
            self.assertEqual(kwin_cpp_lc.get((mod.KWIN_DECO_GROUP, "library")), mod.DECORATION_ID)
            self.assertEqual(kwin_cpp_lc.get((mod.KWIN_DECO_GROUP, "ButtonsOnLeft")), "XIA")
            self.assertEqual(kwin_cpp_lc.get((mod.KWIN_DECO_GROUP, "ButtonsOnRight")), "_")
            self.assertNotIn(("Decoration", "PreviousButtonsOnLeft"), fusion_cpp_lc)

            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 0}, online=False)
            kwin_cpp_rg = mod.read_kconfig_file("kwinrc")
            self.assertEqual(kwin_cpp_rg.get((mod.KWIN_DECO_GROUP, "ButtonsOnLeft")), "M")
            self.assertEqual(kwin_cpp_rg.get((mod.KWIN_DECO_GROUP, "ButtonsOnRight")), "IAX")

            # Custom user order -> LeftCircles saves it -> ShowOnHover restores it.
            with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
                f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\nButtonsOnLeft=MS\nButtonsOnRight=HIAX\n")
            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 1}, online=False)
            kwin_custom_lc = mod.read_kconfig_file("kwinrc")
            fusion_custom_lc = mod.read_kconfig_file("plasmafusionrc")
            self.assertEqual(kwin_custom_lc.get((mod.KWIN_DECO_GROUP, "ButtonsOnLeft")), "XIA")
            self.assertEqual(kwin_custom_lc.get((mod.KWIN_DECO_GROUP, "ButtonsOnRight")), "_")
            self.assertEqual(fusion_custom_lc.get(("Decoration", "PreviousButtonsOnLeft")), "MS")
            self.assertEqual(fusion_custom_lc.get(("Decoration", "PreviousButtonsOnRight")), "HIAX")

            # Partial buttonStyle-only import switching away restores custom order and clears saved keys.
            mod.import_settings_section({"buttonStyle": 2}, online=False)
            kwin_custom_back = mod.read_kconfig_file("kwinrc")
            fusion_custom_back = mod.read_kconfig_file("plasmafusionrc")
            self.assertEqual(kwin_custom_back.get((mod.KWIN_DECO_GROUP, "ButtonsOnLeft")), "MS")
            self.assertEqual(kwin_custom_back.get((mod.KWIN_DECO_GROUP, "ButtonsOnRight")), "HIAX")
            self.assertNotIn(("Decoration", "PreviousButtonsOnLeft"), fusion_custom_back)
            self.assertNotIn(("Decoration", "PreviousButtonsOnRight"), fusion_custom_back)

            # Switching between non-LeftCircles modes keeps the user's custom order untouched.
            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 0}, online=False)
            kwin_keep_custom = mod.read_kconfig_file("kwinrc")
            self.assertEqual(kwin_keep_custom.get((mod.KWIN_DECO_GROUP, "ButtonsOnLeft")), "MS")
            self.assertEqual(kwin_keep_custom.get((mod.KWIN_DECO_GROUP, "ButtonsOnRight")), "HIAX")

            # Partial user override (ButtonsOnLeft=MS, ButtonsOnRight absent/inherited) must not
            # turn the absent key into an explicit empty ButtonsOnRight= on restoration.
            with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
                f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\nButtonsOnLeft=MS\n")
            with open(os.path.join(cfg, "plasmafusionrc"), "w", encoding="utf-8") as f:
                f.write("[Decoration]\nButtonStyle=RightGlyphs\n")
            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 1}, online=False)
            kwin_partial_lc = mod.read_kconfig_file("kwinrc")
            fusion_partial_lc = mod.read_kconfig_file("plasmafusionrc")
            self.assertEqual(kwin_partial_lc.get((mod.KWIN_DECO_GROUP, "ButtonsOnLeft")), "XIA")
            self.assertEqual(kwin_partial_lc.get((mod.KWIN_DECO_GROUP, "ButtonsOnRight")), "_")
            self.assertEqual(fusion_partial_lc.get(("Decoration", "PreviousButtonsOnLeft")), "MS")
            self.assertNotIn(("Decoration", "PreviousButtonsOnRight"), fusion_partial_lc)

            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 0}, online=False)
            kwin_partial_back = mod.read_kconfig_file("kwinrc")
            fusion_partial_back = mod.read_kconfig_file("plasmafusionrc")
            self.assertEqual(kwin_partial_back.get((mod.KWIN_DECO_GROUP, "ButtonsOnLeft")), "MS")
            self.assertNotIn((mod.KWIN_DECO_GROUP, "ButtonsOnRight"), kwin_partial_back)
            self.assertNotIn(("Decoration", "PreviousButtonsOnLeft"), fusion_partial_back)
            self.assertNotIn(("Decoration", "PreviousButtonsOnRight"), fusion_partial_back)

            # Explicit empty ButtonsOnLeft= with absent ButtonsOnRight preserves both exact states.
            with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
                f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\nButtonsOnLeft=\n")
            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 1}, online=False)
            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 0}, online=False)
            kwin_empty_left = mod.read_kconfig_file("kwinrc")
            self.assertIn((mod.KWIN_DECO_GROUP, "ButtonsOnLeft"), kwin_empty_left)
            self.assertEqual(kwin_empty_left[(mod.KWIN_DECO_GROUP, "ButtonsOnLeft")], "")
            self.assertNotIn((mod.KWIN_DECO_GROUP, "ButtonsOnRight"), kwin_empty_left)

            # Inherited system custom order under default system config dir when XDG_CONFIG_DIRS
            # is unset or empty must record PreviousButtonsSaved and revert user overrides on exit.
            sys_xdg = os.path.join(self.tmp, "sys-etc-xdg")
            os.makedirs(sys_xdg, exist_ok=True)
            with open(os.path.join(sys_xdg, "kwinrc"), "w", encoding="utf-8") as f:
                f.write("[org.kde.kdecoration2]\nButtonsOnLeft=MS\nButtonsOnRight=HIAX\n")
            env_empty_xdg = dict(env_patch)
            env_empty_xdg.pop("XDG_CONFIG_DIRS", None)
            with mock.patch.dict(os.environ, env_empty_xdg, clear=True), mock.patch.object(
                mod, "DEFAULT_SYSTEM_CONFIG_DIRS", sys_xdg
            ):
                with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
                    f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\n")
                with open(os.path.join(cfg, "plasmafusionrc"), "w", encoding="utf-8") as f:
                    f.write("[Decoration]\nButtonStyle=RightGlyphs\n")
                mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 1}, online=False)
                fusion_sys = mod.read_kconfig_file("plasmafusionrc")
                self.assertEqual(fusion_sys.get(("Decoration", "PreviousButtonsSaved")), "true")
                self.assertNotIn(("Decoration", "PreviousButtonsOnLeft"), fusion_sys)
                mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 0}, online=False)
                kwin_sys_back = mod.read_kconfig_file("kwinrc")
                self.assertNotIn((mod.KWIN_DECO_GROUP, "ButtonsOnLeft"), kwin_sys_back)
                self.assertNotIn((mod.KWIN_DECO_GROUP, "ButtonsOnRight"), kwin_sys_back)

            # Manual reset to M/IAX while ButtonStyle=LeftCircles must invalidate stale backup.
            with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
                f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\nButtonsOnLeft=MS\nButtonsOnRight=HIAX\n")
            with open(os.path.join(cfg, "plasmafusionrc"), "w", encoding="utf-8") as f:
                f.write("[Decoration]\nButtonStyle=RightGlyphs\n")
            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 1}, online=False)
            with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
                f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\nButtonsOnLeft=M\nButtonsOnRight=IAX\n")
            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 1}, online=False)
            fusion_after_manual = mod.read_kconfig_file("plasmafusionrc")
            self.assertNotIn(("Decoration", "PreviousButtonsOnLeft"), fusion_after_manual)
            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 0}, online=False)
            kwin_after_manual = mod.read_kconfig_file("kwinrc")
            self.assertEqual(kwin_after_manual.get((mod.KWIN_DECO_GROUP, "ButtonsOnLeft")), "M")
            self.assertEqual(kwin_after_manual.get((mod.KWIN_DECO_GROUP, "ButtonsOnRight")), "IAX")

            # Online Global Theme reset of unchanged XIA/_ preserves saved custom-order backup.
            with open(os.path.join(cfg, "kdeglobals"), "w", encoding="utf-8") as f:
                f.write(f"[KDE]\nLookAndFeelPackage={mod.DARK_LNF}\n")
            with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
                f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\nButtonsOnLeft=MS\nButtonsOnRight=HIAX\n")
            with open(os.path.join(cfg, "plasmafusionrc"), "w", encoding="utf-8") as f:
                f.write("[Decoration]\nButtonStyle=RightGlyphs\n")
            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 1}, online=False)

            def _fake_lnf_run(cmd, **_kwargs):
                if cmd and os.path.basename(cmd[0]) == "plasma-apply-lookandfeel":
                    with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as kf:
                        kf.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\nButtonsOnLeft=M\nButtonsOnRight=IAX\n")
                    with open(os.path.join(cfg, "kdeglobals"), "w", encoding="utf-8") as gf:
                        gf.write(f"[KDE]\nLookAndFeelPackage={mod.LIGHT_LNF}\n")
                return subprocess.CompletedProcess(cmd, 0, "", "")

            def _fake_config_write(fn, groups, key, val="", delete=False, val_type=None):
                del val_type
                mod._edit_ini_offline(os.path.join(cfg, fn), groups[0], key, val, delete=delete)

            with (
                mock.patch.object(
                    mod.shutil,
                    "which",
                    side_effect=lambda name: f"/usr/bin/{name}" if name == "plasma-apply-lookandfeel" else None,
                ),
                mock.patch.object(mod.subprocess, "run", side_effect=_fake_lnf_run),
                mock.patch.object(mod, "run_busctl", return_value=(True, None)),
                mock.patch.object(mod, "config_write", side_effect=_fake_config_write),
            ):
                mod.import_settings_section({"style": 0, "fusionDecoration": True, "buttonStyle": 1}, online=True)
            fusion_after_theme = mod.read_kconfig_file("plasmafusionrc")
            self.assertEqual(fusion_after_theme.get(("Decoration", "PreviousButtonsOnLeft")), "MS")
            self.assertEqual(fusion_after_theme.get(("Decoration", "PreviousButtonsOnRight")), "HIAX")

            # Simultaneous Global Theme switch + leaving LeftCircles in one online import must
            # still restore saved MS/HIAX after plasma-apply-lookandfeel resets kwinrc to M/IAX.
            with (
                mock.patch.object(
                    mod.shutil,
                    "which",
                    side_effect=lambda name: f"/usr/bin/{name}" if name == "plasma-apply-lookandfeel" else None,
                ),
                mock.patch.object(mod.subprocess, "run", side_effect=_fake_lnf_run),
                mock.patch.object(mod, "run_busctl", return_value=(True, None)),
                mock.patch.object(mod, "config_write", side_effect=_fake_config_write),
            ):
                mod.import_settings_section({"style": 1, "fusionDecoration": True, "buttonStyle": 0}, online=True)
            kwin_theme_exit = mod.read_kconfig_file("kwinrc")
            fusion_theme_exit = mod.read_kconfig_file("plasmafusionrc")
            self.assertEqual(kwin_theme_exit.get((mod.KWIN_DECO_GROUP, "ButtonsOnLeft")), "MS")
            self.assertEqual(kwin_theme_exit.get((mod.KWIN_DECO_GROUP, "ButtonsOnRight")), "HIAX")
            self.assertNotIn(("Decoration", "PreviousButtonsOnLeft"), fusion_theme_exit)

            # Partial entry (ButtonsOnLeft=XIA succeeded, ButtonsOnRight=_ raised) must keep the
            # original MS/HIAX backup intact across both a retried entry and a direct exit.
            with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
                f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\nButtonsOnLeft=MS\nButtonsOnRight=HIAX\n")
            with open(os.path.join(cfg, "plasmafusionrc"), "w", encoding="utf-8") as f:
                f.write("[Decoration]\nButtonStyle=RightGlyphs\n")
            real_write = mod.config_write

            def _fail_right_write(filename, groups, key, value="", delete=False, val_type=None):
                if filename == "kwinrc" and key == "ButtonsOnRight" and value == "_":
                    raise RuntimeError("simulated kwinrc write failure")
                return real_write(filename, groups, key, value, delete=delete, val_type=val_type)

            with mock.patch.object(mod, "config_write", side_effect=_fail_right_write):
                with self.assertRaises(RuntimeError):
                    mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 1}, online=False)
            # Retry LeftCircles: backup stays MS/HIAX (not overwritten with partial XIA).
            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 1}, online=False)
            fusion_retried = mod.read_kconfig_file("plasmafusionrc")
            self.assertEqual(fusion_retried.get(("Decoration", "PreviousButtonsOnLeft")), "MS")
            self.assertEqual(fusion_retried.get(("Decoration", "PreviousButtonsOnRight")), "HIAX")
            # Simulate partial entry again, then exit directly to RightGlyphs: restores MS/HIAX.
            with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
                f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\nButtonsOnLeft=XIA\nButtonsOnRight=HIAX\n")
            mod.import_settings_section({"fusionDecoration": True, "buttonStyle": 0}, online=False)
            kwin_partial_exit = mod.read_kconfig_file("kwinrc")
            fusion_partial_exit = mod.read_kconfig_file("plasmafusionrc")
            self.assertEqual(kwin_partial_exit.get((mod.KWIN_DECO_GROUP, "ButtonsOnLeft")), "MS")
            self.assertEqual(kwin_partial_exit.get((mod.KWIN_DECO_GROUP, "ButtonsOnRight")), "HIAX")
            self.assertNotIn(("Decoration", "PreviousButtonsOnLeft"), fusion_partial_exit)

        # 2. hotCorner preserves unrelated Overview screen edges (e.g. 7,3 -> 3 -> 7,3).
        with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
            f.write("[Effect-overview]\nBorderActivate=7,3\n")
        hc_off = os.path.join(self.tmp, "hc-off.json")
        with open(hc_off, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"hotCorner": False}}, f)
        res = _run_cli(self.pkg, self.env, "import", hc_off, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(cfg, "kwinrc"), encoding="utf-8") as f:
            self.assertIn("BorderActivate=3", f.read())

        hc_on = os.path.join(self.tmp, "hc-on.json")
        with open(hc_on, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"hotCorner": True}}, f)
        res = _run_cli(self.pkg, self.env, "import", hc_on, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(cfg, "kwinrc"), encoding="utf-8") as f:
            self.assertIn("BorderActivate=7,3", f.read())

        # 3. Critical power: export UserDockMagnify=true even while dock magnify is temporarily false,
        #    and importing magnify=false updates UserDockMagnify + PageDockMagnify without touching dock.
        with open(os.path.join(cfg, "plasmafusionrc"), "w", encoding="utf-8") as f:
            f.write("[Power]\nTier=critical\nLighterOnCritical=true\nUserDockMagnify=true\n")
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][1]\nplugin=org.kde.plasma.folder\n\n"
                "[Containments][1][General]\nfilterMode=1\nfilterPattern=*.desktop\n\n"
                "[Containments][5]\nlocation=4\nplugin=org.kde.panel\n\n"
                "[Containments][5][Applets][6]\nplugin=org.plasmafusion.dock\n\n"
                "[Containments][5][Applets][6][Configuration][General]\n"
                "magnify=false\n"
            )
        crit_out = os.path.join(self.tmp, "crit-export.json")
        res = _run_cli(self.pkg, self.env, "export", crit_out, "--no-layout")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(crit_out, encoding="utf-8") as f:
            crit_doc = json.load(f)
        self.assertIs(crit_doc["settings"]["magnify"], True)
        self.assertIs(crit_doc["settings"]["desktopIcons"], True)

        # Offline import desktopIcons=true must preserve custom filter (filterMode=1, *.desktop),
        # while magnify=false under critical power updates UserDockMagnify & PageDockMagnify.
        crit_imp = os.path.join(self.tmp, "crit-import.json")
        with open(crit_imp, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "settings": {"magnify": False, "glass": 0, "desktopIcons": True},
            }, f)
        res = _run_cli(self.pkg, self.env, "import", crit_imp, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(cfg, "plasmafusionrc"), encoding="utf-8") as f:
            pf_after = f.read()
        self.assertIn("UserDockMagnify=false", pf_after)
        self.assertIn("PageDockMagnify=false", pf_after)
        self.assertIn("PageGlass=Full", pf_after)
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), encoding="utf-8") as f:
            ap_after = f.read()
        self.assertIn("filterMode=1", ap_after)
        self.assertIn("filterPattern=*.desktop", ap_after)

        # Re-exporting under critical power now immediately reports magnify=False.
        crit_out2 = os.path.join(self.tmp, "crit-export2.json")
        res = _run_cli(self.pkg, self.env, "export", crit_out2, "--no-layout")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(crit_out2, encoding="utf-8") as f:
            self.assertIs(json.load(f)["settings"]["magnify"], False)

        # Offline import desktopIcons=true DOES clear Fusion's hide-all sentinel (filterMode=1, /).
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][1]\nplugin=org.kde.plasma.folder\n\n"
                "[Containments][1][General]\nfilterMode=1\nfilterPattern=/\n"
            )
        show_icons = os.path.join(self.tmp, "show-icons.json")
        with open(show_icons, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"desktopIcons": True}}, f)
        res = _run_cli(self.pkg, self.env, "import", show_icons, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), encoding="utf-8") as f:
            ap_cleared = f.read()
        self.assertIn("filterMode=0", ap_cleared)
        self.assertIn("filterPattern=*", ap_cleared)

        # 4. Offline explicit empty shortcut clears an unparsed/multi-chord binding instead of ignoring it.
        with open(os.path.join(cfg, "kglobalshortcutsrc"), "w", encoding="utf-8") as f:
            f.write("[kwin]\nPlasma Fusion: Snap Left=Ctrl+A\\, Ctrl+B,none,Snap Left\n")
        clear_prof = os.path.join(self.tmp, "clear-unparsed.json")
        with open(clear_prof, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "shortcuts": [{"component": "kwin", "action": "Plasma Fusion: Snap Left", "keys": []}],
            }, f)
        res = _run_cli(self.pkg, self.env, "import", clear_prof, "--section", "shortcuts")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(cfg, "kglobalshortcutsrc"), encoding="utf-8") as f:
            self.assertIn("Plasma Fusion: Snap Left=none,none,Snap Left", f.read())

        # 5. desktopsInOneRow preserves a 3-row grid on false roundtrip and across true -> false via PreviousRows.
        with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
            f.write("[Desktops]\nRows=3\n")
        rows_false = os.path.join(self.tmp, "rows-false.json")
        rows_true = os.path.join(self.tmp, "rows-true.json")
        with open(rows_false, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"desktopsInOneRow": False}}, f)
        with open(rows_true, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"desktopsInOneRow": True}}, f)
        res = _run_cli(self.pkg, self.env, "import", rows_false, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(cfg, "kwinrc"), encoding="utf-8") as f:
            self.assertIn("Rows=3", f.read())
        res = _run_cli(self.pkg, self.env, "import", rows_true, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(cfg, "kwinrc"), encoding="utf-8") as f:
            self.assertIn("Rows=1", f.read())
        with open(os.path.join(cfg, "plasmafusionrc"), encoding="utf-8") as f:
            self.assertIn("PreviousRows=3", f.read())
        res = _run_cli(self.pkg, self.env, "import", rows_false, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(cfg, "kwinrc"), encoding="utf-8") as f:
            self.assertIn("Rows=3", f.read())

        # 6. Offline multi-widget Quick Settings import syncs default-valued keys omitted by newest widget.
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][2]\nlocation=3\nplugin=org.kde.panel\n\n"
                "[Containments][2][Applets][4]\nplugin=org.plasmafusion.quicksettings\n\n"
                "[Containments][2][Applets][4][Configuration][General]\n"
                "sharedRevision=20\n\n"
                "[Containments][9]\nlocation=3\nplugin=org.kde.panel\n\n"
                "[Containments][9][Applets][10]\nplugin=org.plasmafusion.quicksettings\n\n"
                "[Containments][9][Applets][10][Configuration][General]\n"
                "sharedRevision=10\n"
                "showBatteryPercent=false\n"
                "hiddenTiles=hotspot\n"
            )
        snips_only = os.path.join(self.tmp, "snips-only.json")
        with open(snips_only, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "snippets": [{"id": "s1", "title": "Hi", "tags": [], "body": "hello"}],
            }, f)
        res = _run_cli(self.pkg, self.env, "import", snips_only, "--section", "snippets")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), encoding="utf-8") as f:
            ap_synced = f.read()
        self.assertNotIn("showBatteryPercent=false", ap_synced)
        self.assertIn("showBatteryPercent=true", ap_synced)
        self.assertNotIn("hiddenTiles=hotspot", ap_synced)

        # 7. fusionDecoration=false with an uninstalled external Aurorae theme or plugin preserves kwinrc.
        with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
            f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\n")
        for bad_deco in (
            {"library": "org.kde.kwin.aurorae.v2", "theme": "__aurorae__svg__NoSuchTheme"},
            {"library": "org.example.nonexistent.decoration", "theme": ""},
        ):
            missing_deco = os.path.join(self.tmp, "missing-deco.json")
            with open(missing_deco, "w", encoding="utf-8") as f:
                json.dump({
                    "format": "plasma-fusion-settings",
                    "version": 2,
                    "settings": {"fusionDecoration": False, "decoration": bad_deco},
                }, f)
            res = _run_cli(self.pkg, self.env, "import", missing_deco, "--section", "settings")
            self.assertEqual(res.returncode, 0, res.stderr.decode())
            self.assertIn("settings: 0 value(s) applied", res.stdout.decode())
            self.assertIn("is not installed", res.stdout.decode())
            with open(os.path.join(cfg, "kwinrc"), encoding="utf-8") as f:
                self.assertIn("library=org.plasmafusion.decoration", f.read())

        # 8. UTF-16 snippet length enforcement rejects supplementary-plane emoji over 16,384 UTF-16 units.
        emoji_over = os.path.join(self.tmp, "emoji-over.json")
        with open(emoji_over, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "snippets": [{"id": "e1", "title": "Emoji", "tags": [], "body": "\U0001f600" * 9000}],
            }, f)
        res = _run_cli(self.pkg, self.env, "import", emoji_over, "--dry-run")
        self.assertEqual(res.returncode, 1)
        self.assertIn("UTF-16", res.stderr.decode())

        # 9. reduceMotion=false preserves custom nonzero AnimationDurationFactor and restores PreviousAnimationDurationFactor.
        with open(os.path.join(cfg, "kdeglobals"), "w", encoding="utf-8") as f:
            f.write("[KDE]\nAnimationDurationFactor=0.5\n")
        rm_false = os.path.join(self.tmp, "rm-false.json")
        rm_true = os.path.join(self.tmp, "rm-true.json")
        with open(rm_false, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"reduceMotion": False}}, f)
        with open(rm_true, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"reduceMotion": True}}, f)
        res = _run_cli(self.pkg, self.env, "import", rm_false, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(cfg, "kdeglobals"), encoding="utf-8") as f:
            self.assertIn("AnimationDurationFactor=0.5", f.read())
        res = _run_cli(self.pkg, self.env, "import", rm_true, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(cfg, "kdeglobals"), encoding="utf-8") as f:
            self.assertIn("AnimationDurationFactor=0", f.read())
        res = _run_cli(self.pkg, self.env, "import", rm_false, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(cfg, "kdeglobals"), encoding="utf-8") as f:
            self.assertIn("AnimationDurationFactor=0.5", f.read())

        # 10. Multi-widget appletsrc exceeding 8 MiB (replicated snippets) still reads & writes cleanly offline.
        big_snips_json = json.dumps([
            {"id": f"m-{i}", "title": f"M {i}", "tags": [], "body": "a" * 16000}
            for i in range(180)
        ], separators=(",", ":"))
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            for idx in (1, 2, 3):
                f.write(
                    f"[Containments][{idx}]\nlocation=3\nplugin=org.kde.panel\n\n"
                    f"[Containments][{idx}][Applets][{idx}]\nplugin=org.plasmafusion.quicksettings\n\n"
                    f"[Containments][{idx}][Applets][{idx}][Configuration][General]\n"
                    f"sharedRevision={10 + idx}\n"
                    f"clipboardSnippets={big_snips_json}\n\n"
                )
        self.assertGreater(os.path.getsize(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc")), 8 * 1024 * 1024)
        big_rc_out = os.path.join(self.tmp, "big-rc-export.json")
        res = _run_cli(self.pkg, self.env, "export", big_rc_out, "--no-layout")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(big_rc_out, encoding="utf-8") as f:
            self.assertEqual(len(json.load(f)["snippets"]), 180)

        # 11. Stored snippet ending with a lone UTF-16 high surrogate exports cleanly as valid UTF-8.
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][1]\nlocation=3\nplugin=org.kde.panel\n\n"
                "[Containments][1][Applets][1]\nplugin=org.plasmafusion.quicksettings\n\n"
                "[Containments][1][Applets][1][Configuration][General]\n"
                "sharedRevision=5\n"
                'clipboardSnippets=[{"id":"sur","title":"Sur","tags":[],"body":"' + ("a" * 16383) + '\\ud83d"}]\n'
            )
        sur_out = os.path.join(self.tmp, "sur-export.json")
        res = _run_cli(self.pkg, self.env, "export", sur_out, "--no-layout")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(sur_out, encoding="utf-8") as f:
            sur_doc = json.load(f)
        self.assertEqual(len(sur_doc["snippets"]), 1)
        self.assertTrue(sur_doc["snippets"][0]["body"].endswith("\uFFFD"))

        # 12. highContrast=false preserves a non-Fusion, non-high-contrast ColorScheme (e.g. BreezeLight).
        with open(os.path.join(cfg, "kdeglobals"), "w", encoding="utf-8") as f:
            f.write("[KDE]\nLookAndFeelPackage=org.kde.breeze.desktop\n\n[General]\nColorScheme=BreezeLight\n")
        hc_false_out = os.path.join(self.tmp, "breeze-export.json")
        res = _run_cli(self.pkg, self.env, "export", hc_false_out, "--no-layout")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        res = _run_cli(self.pkg, self.env, "import", hc_false_out, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(cfg, "kdeglobals"), encoding="utf-8") as f:
            self.assertIn("ColorScheme=BreezeLight", f.read())

        # 13. Offline tablet-posture dockPosition reads/writes [PlasmaFusion] laptopLocation.
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][5]\nlocation=4\nplugin=org.kde.panel\n\n"
                "[Containments][5][PlasmaFusion]\ntabletApplied=true\nlaptopLocation=left\nlaptopHeight=72\n\n"
                "[Containments][5][Applets][6]\nplugin=org.plasmafusion.dock\n\n"
                "[Containments][5][Applets][6][Configuration][General]\ndockSize=1\n"
            )
        tab_out = os.path.join(self.tmp, "tab-dock-export.json")
        res = _run_cli(self.pkg, self.env, "export", tab_out, "--no-layout")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(tab_out, encoding="utf-8") as f:
            self.assertEqual(json.load(f)["settings"]["dockPosition"], 1)
        tab_imp = os.path.join(self.tmp, "tab-dock-import.json")
        with open(tab_imp, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"dockPosition": 2, "dockSize": 2}}, f)
        res = _run_cli(self.pkg, self.env, "import", tab_imp, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), encoding="utf-8") as f:
            ap_tab = f.read()
        self.assertIn("location=4", ap_tab)
        self.assertIn("laptopLocation=right", ap_tab)
        self.assertIn("laptopHeight=78", ap_tab)

        # 14. Default Fusion desktop iconSize exports as 3 (64 px, matching main.xml & KCM).
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write("[Containments][1]\nplugin=org.plasmafusion.desktop\n")
        icon_out = os.path.join(self.tmp, "icon-default-export.json")
        res = _run_cli(self.pkg, self.env, "export", icon_out, "--no-layout")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(icon_out, encoding="utf-8") as f:
            self.assertEqual(json.load(f)["settings"]["iconSize"], 3)

    def test_snapshot_abort_pair_fallback_collision_and_partial_preset_rollback(self):
        import hashlib
        import importlib.util
        from unittest import mock

        spec = importlib.util.spec_from_file_location("pf_profile_io_r3", PROFILE_IO)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)

        cfg = self.env["XDG_CONFIG_HOME"]
        data = self.env["XDG_DATA_HOME"]
        env_patch = dict(self.env, XDG_DATA_DIRS=os.path.join(self.pkg, "share"))

        # 1. import_layout aborts before PHASE="remove" when QS snapshot fails, returns invalid JSON,
        #    or omits a boolean "found" flag; valid {"found": false} proceeds normally.
        lnf_layouts = os.path.join(
            self.pkg, "share", "plasma", "look-and-feel",
            "org.plasmafusion.dark.desktop", "contents", "layouts",
        )
        os.makedirs(lnf_layouts, exist_ok=True)
        with open(os.path.join(lnf_layouts, "import-layout.js"), "w", encoding="utf-8") as f:
            f.write('print(JSON.stringify({panels: 1}));\n')
        sample_layout = {"version": 1, "screens": 1, "panels": []}

        for bad_snap in ((False, "dbus timeout"), (True, "{not-json"), (True, '{"ok": true}'), (True, '{"found": "yes"}')):
            calls = []

            def fake_eval(script, _snap=bad_snap, _calls=calls):
                _calls.append(script)
                if script == mod._WIDGETS_SCRIPT:
                    return True, '{"ids": [], "widgets": {}}'
                if script == mod._QS_READ_SCRIPT:
                    return _snap
                raise AssertionError("panel removal or add must not execute when QS snapshot fails")

            with mock.patch.dict(os.environ, env_patch, clear=True), \
                    mock.patch.object(mod, "plasmashell_eval", side_effect=fake_eval), \
                    mock.patch.object(mod, "find_layout_script", return_value=os.path.join(lnf_layouts, "import-layout.js")):
                ok, notes = mod.import_layout(sample_layout, online=True)
            self.assertFalse(ok)
            self.assertTrue(any("left unchanged" in n for n in notes), notes)
            self.assertEqual(len(calls), 2)

        # Valid {"found": false} proceeds cleanly through remove and add.
        ok_calls = []

        def fake_eval_ok(script):
            ok_calls.append(script)
            if script == mod._WIDGETS_SCRIPT:
                return True, '{"ids": [], "widgets": {}}'
            if script == mod._QS_READ_SCRIPT:
                return True, '{"found": false}'
            if 'PHASE = "remove"' in script:
                return True, '{"removed": 0}'
            if 'PHASE = "add"' in script:
                return True, '{"panels": 1, "notInstalled": [], "leftOut": 0, "keys": []}'
            return True, '{}'

        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "plasmashell_eval", side_effect=fake_eval_ok), \
                mock.patch.object(mod, "find_layout_script", return_value=os.path.join(lnf_layouts, "import-layout.js")), \
                mock.patch.object(mod.time, "sleep"):
            ok, _notes = mod.import_layout(sample_layout, online=True)
        self.assertTrue(ok)
        self.assertTrue(any('PHASE = "remove"' in c for c in ok_calls))
        self.assertTrue(any('PHASE = "add"' in c for c in ok_calls))

        # 2. Fallback app-pair hash filename collision preserves swapped local pair and remaps IDs.
        apps_dir = os.path.join(data, "applications")
        os.makedirs(apps_dir, exist_ok=True)
        digest = hashlib.sha256(b"org.kde.konsole.desktop\0org.kde.dolphin.desktop").hexdigest()[:12]
        colliding_name = f"org.plasmafusion.pair-{digest}.desktop"
        colliding_path = os.path.join(apps_dir, colliding_name)
        swapped_body = (
            "[Desktop Entry]\nType=Application\nName=Dolphin · Konsole\n"
            "X-PlasmaFusion-PairLeft=org.kde.dolphin.desktop\n"
            "X-PlasmaFusion-PairRight=org.kde.konsole.desktop\n"
            "X-PlasmaFusion-PairShare=0.6000\n"
        )
        with open(colliding_path, "w", encoding="utf-8") as f:
            f.write(swapped_body)

        with mock.patch.dict(os.environ, env_patch, clear=True):
            # Case A: import without "id" allocates <digest>2.desktop and preserves swapped pair.
            written, _notes, remap = mod.import_app_pairs([
                {"left": "org.kde.konsole.desktop", "right": "org.kde.dolphin.desktop", "share": 0.4},
            ])
            self.assertEqual(written, 1)
            self.assertEqual(remap, {})
            with open(colliding_path, encoding="utf-8") as f:
                self.assertEqual(f.read(), swapped_body)
            alt_name = f"org.plasmafusion.pair-{digest}2.desktop"
            alt_path = os.path.join(apps_dir, alt_name)
            self.assertTrue(os.path.exists(alt_path))
            with open(alt_path, encoding="utf-8") as f:
                alt_text = f.read()
            self.assertIn("X-PlasmaFusion-PairLeft=org.kde.konsole.desktop", alt_text)
            self.assertIn("X-PlasmaFusion-PairRight=org.kde.dolphin.desktop", alt_text)

            # Case B: import with colliding "id" (and no prior (A, B) file) allocates <digest>2 and remaps.
            os.unlink(alt_path)
            written2, _notes2, remap2 = mod.import_app_pairs([
                {"id": colliding_name, "left": "org.kde.konsole.desktop", "right": "org.kde.dolphin.desktop", "share": 0.4},
            ])
            self.assertEqual(written2, 1)
            self.assertEqual(remap2, {colliding_name: alt_name})
            with open(colliding_path, encoding="utf-8") as f:
                self.assertEqual(f.read(), swapped_body)
            self.assertTrue(os.path.exists(alt_path))

        # 3. Partially failed preset switch rolls back mutated actions and keeps full previous ownership
        #    (including actions that already matched the target key).
        act_tile = "Plasma Fusion: Tile Workspace"
        act_master = "Plasma Fusion: Tile Focus Master"
        act_next = "Plasma Fusion: Tile Focus Next"
        act_dwindle = "Plasma Fusion: Use Dwindle Layout"
        vim_tile = mod.preset_key_for_action("vim", act_tile)
        vim_master = mod.preset_key_for_action("vim", act_master)
        vim_next = mod.preset_key_for_action("vim", act_next)
        vim_dwindle = mod.preset_key_for_action("vim", act_dwindle)
        arr_next = mod.preset_key_for_action("arrows", act_next)
        # Simulate one action sharing the exact same binding across both presets to test unchanged_prev_owned.
        patched_specs = tuple(
            (a, v, v if a == act_dwindle else arr)
            for (a, v, arr) in mod.TILING_PRESET_SPECS
        )

        bindings = {
            act_tile: [vim_tile],
            act_master: [vim_master],
            act_next: [vim_next],
            act_dwindle: [vim_dwindle],
        }
        fail_next_arrows = [True]

        def fake_names(comp):
            return list(bindings.keys()) if comp == "kwin" else []

        def fake_get(comp, act, unsupported=None):
            return list(bindings.get(act, []))

        def fake_by_key(code):
            return [("kwin", a) for a, cs in bindings.items() if code in cs]

        def fake_set(comp, act, codes):
            if fail_next_arrows[0] and act == act_next and codes == [arr_next]:
                return False
            bindings[act] = list(codes)
            return True

        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "TILING_PRESET_SPECS", patched_specs), \
                mock.patch.object(mod, "kga_available", return_value=True), \
                mock.patch.object(mod, "kga_component_shortcut_names", side_effect=fake_names), \
                mock.patch.object(mod, "kga_shortcut_keys", side_effect=fake_get), \
                mock.patch.object(mod, "kga_global_shortcuts_by_key", side_effect=fake_by_key), \
                mock.patch.object(mod, "kga_set_foreign_shortcut_keys", side_effect=fake_set):
            mod.write_recorded_tiling_preset("vim", [act_tile, act_master, act_next, act_dwindle])
            plan = mod.apply_tiling_preset("arrows", require_online=True)
            self.assertTrue(plan["errors"])
            # All mutated actions rolled back to their vim keys; failed action kept its vim key.
            self.assertEqual(bindings[act_tile], [vim_tile])
            self.assertEqual(bindings[act_master], [vim_master])
            self.assertEqual(bindings[act_next], [vim_next])
            self.assertEqual(bindings[act_dwindle], [vim_dwindle])
            rec_preset, rec_owned = mod.read_recorded_tiling_preset()
            self.assertEqual(rec_preset, "vim")
            self.assertEqual(set(rec_owned), {act_tile, act_master, act_next, act_dwindle})

            # Subsequent ordinary clear removes ALL four preset-owned vim keys cleanly.
            fail_next_arrows[0] = False
            clear_plan = mod.apply_tiling_preset("off", require_online=True)
            self.assertEqual(clear_plan["errors"], [])
            for a in (act_tile, act_master, act_next, act_dwindle):
                self.assertEqual(bindings[a], [], f"{a} should be cleared after rollback preserved ownership")
            self.assertEqual(mod.read_recorded_tiling_preset(), ("off", None))

        # 4. Duplicate ordered app-pair files with distinct IDs are all exported, validated, and imported
        #    without clobbering or stealing reserved exact-match IDs.
        dup_data = os.path.join(self.tmp, "dup-pairs-data")
        dup_apps = os.path.join(dup_data, "applications")
        os.makedirs(dup_apps, exist_ok=True)
        for pid, share_s in (("org.plasmafusion.pair-111111111111.desktop", "0.5"), ("org.plasmafusion.pair-222222222222.desktop", "0.6667")):
            with open(os.path.join(dup_apps, pid), "w", encoding="utf-8") as f:
                f.write(
                    "[Desktop Entry]\nType=Application\nName=Konsole · Dolphin\n"
                    "X-PlasmaFusion-PairLeft=org.kde.konsole.desktop\n"
                    "X-PlasmaFusion-PairRight=org.kde.dolphin.desktop\n"
                    f"X-PlasmaFusion-PairShare={share_s}\n"
                )
        dup_env = dict(env_patch, XDG_DATA_HOME=dup_data)
        with mock.patch.dict(os.environ, dup_env, clear=True):
            exported_pairs = mod.export_app_pairs()
        self.assertEqual([p["id"] for p in exported_pairs], [
            "org.plasmafusion.pair-111111111111.desktop",
            "org.plasmafusion.pair-222222222222.desktop",
        ])
        validated_pairs = mod.validate_app_pairs(exported_pairs)
        self.assertEqual(len(validated_pairs), 2)

        # Import both into a directory that already has ONLY the second exact-match ID.
        dst_data = os.path.join(self.tmp, "dup-pairs-dst")
        dst_apps = os.path.join(dst_data, "applications")
        os.makedirs(dst_apps, exist_ok=True)
        with open(os.path.join(dst_apps, "org.plasmafusion.pair-222222222222.desktop"), "w", encoding="utf-8") as f:
            f.write(
                "[Desktop Entry]\nType=Application\nName=Konsole · Dolphin\n"
                "X-PlasmaFusion-PairLeft=org.kde.konsole.desktop\n"
                "X-PlasmaFusion-PairRight=org.kde.dolphin.desktop\n"
                "X-PlasmaFusion-PairShare=0.3333\n"
            )
        dst_env = dict(env_patch, XDG_DATA_HOME=dst_data)
        with mock.patch.dict(os.environ, dst_env, clear=True):
            written_dup, _notes_dup, remap_dup = mod.import_app_pairs(validated_pairs)
        self.assertEqual(written_dup, 2)
        self.assertEqual(remap_dup, {})
        self.assertTrue(os.path.exists(os.path.join(dst_apps, "org.plasmafusion.pair-111111111111.desktop")))
        self.assertTrue(os.path.exists(os.path.join(dst_apps, "org.plasmafusion.pair-222222222222.desktop")))
        with open(os.path.join(dst_apps, "org.plasmafusion.pair-111111111111.desktop"), encoding="utf-8") as f:
            self.assertIn("X-PlasmaFusion-PairShare=0.5", f.read())
        with open(os.path.join(dst_apps, "org.plasmafusion.pair-222222222222.desktop"), encoding="utf-8") as f:
            self.assertIn("X-PlasmaFusion-PairShare=0.6667", f.read())

        # 5. Activity-scoped dock pins ([uuid]\napplications:... and [u1,u2]\napplications:...) are remapped.
        act_layout = {
            "version": 1,
            "panels": [{
                "widgets": [{
                    "type": "org.plasmafusion.dock",
                    "config": [{
                        "group": ["General"],
                        "keys": {
                            "launchers": (
                                "applications:org.kde.dolphin.desktop,"
                                "[act-1]\napplications:org.plasmafusion.pair-old1.desktop,"
                                "[act-1,act-2]\napplications:org.plasmafusion.pair-old1.desktop,"
                                "applications:org.plasmafusion.pair-old1.desktop"
                            ),
                            "keepRequest": "99:[act-1]\napplications:org.plasmafusion.pair-old1.desktop",
                        },
                    }],
                }],
            }],
        }
        remapped_layout = mod.remap_layout_app_pair_ids(
            act_layout,
            {"org.plasmafusion.pair-old1.desktop": "org.plasmafusion.pair-new2.desktop"},
        )
        remapped_keys = remapped_layout["panels"][0]["widgets"][0]["config"][0]["keys"]
        self.assertEqual(
            remapped_keys["launchers"],
            "applications:org.kde.dolphin.desktop,"
            "[act-1]\napplications:org.plasmafusion.pair-new2.desktop,"
            "[act-1,act-2]\napplications:org.plasmafusion.pair-new2.desktop,"
            "applications:org.plasmafusion.pair-new2.desktop",
        )
        self.assertEqual(remapped_keys["keepRequest"], "99:[act-1]\napplications:org.plasmafusion.pair-new2.desktop")

        # 6. Non-ASCII single Unicode shortcuts round-trip across CLI parser/formatter and v2 profiles.
        for raw, canon, cp in (
            ("Meta+Ö", "Meta+Ö", 0x00D6),
            ("Meta+ö", "Meta+Ö", 0x00D6),
            ("Meta+ß", "Meta+ß", 0x00DF),
            ("Meta+€", "Meta+€", 0x20AC),
            ("Meta+ж", "Meta+Ж", 0x0416),
            ("Meta+中", "Meta+中", 0x4E2D),
        ):
            code = mod.parse_key_sequence(raw)
            self.assertEqual(code, mod.QT_MOD_BY_NAME["meta"] | cp, raw)
            self.assertEqual(mod.format_key_sequence(code), canon, raw)
        self.assertIsNone(mod.parse_key_sequence("Meta+😀"))

        with open(os.path.join(cfg, "kglobalshortcutsrc"), "w", encoding="utf-8") as f:
            f.write("[kwin]\nOverview=none,none,Overview\nPlasma Fusion: Snap Left=none,none,Snap Left\n")
        uni_imp = os.path.join(self.tmp, "unicode-shortcut.json")
        with open(uni_imp, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "shortcuts": [
                    {"component": "kwin", "action": "Overview", "keys": ["Meta+Ö"]},
                    {"component": "kwin", "action": "Plasma Fusion: Snap Left", "keys": ["Meta+ß"]},
                ],
            }, f, ensure_ascii=False)
        res = _run_cli(self.pkg, self.env, "import", uni_imp, "--section", "shortcuts")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        uni_exp = os.path.join(self.tmp, "unicode-shortcut-out.json")
        res = _run_cli(self.pkg, self.env, "export", uni_exp, "--no-layout")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(uni_exp, encoding="utf-8") as f:
            sc_by_act = {(s["component"], s["action"]): s["keys"] for s in json.load(f)["shortcuts"]}
        self.assertEqual(sc_by_act[("kwin", "Overview")], ["Meta+Ö"])
        self.assertEqual(sc_by_act[("kwin", "Plasma Fusion: Snap Left")], ["Meta+ß"])

        # 7. Offline non-tablet dockSize import updates persisted panel thickness in plasmashellrc
        #    (preserving +16 headroom), dockPosition updates formfactor, and topBarAutoHide updates panelVisibility.
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][2]\nlocation=3\nformfactor=2\nplugin=org.kde.panel\n\n"
                "[Containments][2][Applets][3]\nplugin=org.plasmafusion.appname\n\n"
                "[Containments][5]\nlocation=4\nformfactor=2\nplugin=org.kde.panel\n\n"
                "[Containments][5][Applets][6]\nplugin=org.plasmafusion.dock\n\n"
                "[Containments][5][Applets][6][Configuration][General]\ndockSize=0\n"
            )
        with open(os.path.join(cfg, "plasmashellrc"), "w", encoding="utf-8") as f:
            f.write(
                "[PlasmaViews][Panel 2]\npanelVisibility=0\n\n"
                "[PlasmaViews][Panel 5][Defaults]\nthickness=60\n\n"
                "[PlasmaViews][Panel 5][Horizontal1920]\nthickness=76\n"
            )
        dock_off = os.path.join(self.tmp, "dock-offline-size.json")
        with open(dock_off, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "settings": {"dockSize": 2, "dockPosition": 1, "topBarAutoHide": True},
            }, f)
        res = _run_cli(self.pkg, self.env, "import", dock_off, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with mock.patch.dict(os.environ, env_patch, clear=True):
            ps_after = mod.read_kconfig_file("plasmashellrc")
            ap_after = mod.read_kconfig_file("plasma-org.kde.plasma.desktop-appletsrc")
        self.assertEqual(ap_after.get(("Containments][5][Applets][6][Configuration][General", "dockSize")), "2")
        self.assertEqual(ap_after.get(("Containments][5", "location")), "5")
        self.assertEqual(ap_after.get(("Containments][5", "formfactor")), "3")
        self.assertEqual(ps_after.get(("PlasmaViews][Panel 5][Defaults", "thickness")), "78")
        self.assertEqual(ps_after.get(("PlasmaViews][Panel 5][Horizontal1920", "thickness")), "94")
        self.assertEqual(ps_after.get(("PlasmaViews][Panel 2", "panelVisibility")), "1")

        # 8. Offline export reads persisted panelVisibility (and laptopHiding in tablet posture) so
        #    round-tripping does not disable auto-hide when [TopBar] AutoHide is absent.
        if os.path.exists(os.path.join(cfg, "plasmafusionrc")):
            os.unlink(os.path.join(cfg, "plasmafusionrc"))
        with open(os.path.join(cfg, "plasmashellrc"), "w", encoding="utf-8") as f:
            f.write("[PlasmaViews][Panel 2]\npanelVisibility=1\npanelOpacity=2\n")
        hide_exp = os.path.join(self.tmp, "offline-autohide-exp.json")
        res = _run_cli(self.pkg, self.env, "export", hide_exp, "--no-layout")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(hide_exp, encoding="utf-8") as f:
            s_hide = json.load(f)["settings"]
        self.assertIs(s_hide["topBarAutoHide"], True)
        self.assertIs(s_hide["solidTopBar"], False)
        res = _run_cli(self.pkg, self.env, "import", hide_exp, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with mock.patch.dict(os.environ, env_patch, clear=True):
            ps_rt = mod.read_kconfig_file("plasmashellrc")
        self.assertEqual(ps_rt.get(("PlasmaViews][Panel 2", "panelVisibility")), "1")
        self.assertEqual(ps_rt.get(("PlasmaViews][Panel 2", "panelOpacity")), "2")

        # Tablet posture reads laptopHiding=autohide even if panelVisibility=0.
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][2]\nlocation=3\nformfactor=2\nplugin=org.kde.panel\n\n"
                "[Containments][2][PlasmaFusion]\ntabletApplied=true\nlaptopHiding=autohide\n\n"
                "[Containments][2][Applets][3]\nplugin=org.plasmafusion.appname\n"
            )
        with open(os.path.join(cfg, "plasmashellrc"), "w", encoding="utf-8") as f:
            f.write("[PlasmaViews][Panel 2]\npanelVisibility=0\n")
        tab_hide_exp = os.path.join(self.tmp, "offline-tab-autohide-exp.json")
        res = _run_cli(self.pkg, self.env, "export", tab_hide_exp, "--no-layout")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with open(tab_hide_exp, encoding="utf-8") as f:
            self.assertIs(json.load(f)["settings"]["topBarAutoHide"], True)

        # 9. Online Quick Settings / snippets snapshot failure raises RuntimeError instead of
        #    writing an incomplete export without snippets; valid {"found": false} returns (None, None).
        for bad_qs in ((False, "timeout"), (True, "{bad-json"), (True, '{"ok": true}')):
            with mock.patch.dict(os.environ, env_patch, clear=True), \
                    mock.patch.object(mod, "plasmashell_eval", return_value=bad_qs):
                with self.assertRaises(RuntimeError):
                    mod.export_quick_settings_and_snippets(online=True)
        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "plasmashell_eval", return_value=(True, '{"found": false}')):
            self.assertEqual(mod.export_quick_settings_and_snippets(online=True), (None, None))

        # 10. Null widget config is normalized in both layout transformations.
        null_cfg_layout = {
            "version": 1,
            "panels": [{"widgets": [
                {"type": "org.plasmafusion.quicksettings", "config": None},
                {"type": "org.plasmafusion.dock", "config": None},
            ]}],
        }
        self.assertEqual(mod.strip_non_portable_qs_from_layout(null_cfg_layout)["panels"][0]["widgets"][0]["config"], [])
        self.assertIsNone(mod.remap_layout_app_pair_ids(null_cfg_layout, {"a.desktop": "b.desktop"})["panels"][0]["widgets"][1]["config"])

        # 11. Fixed-point shortcut conflict loop reconsiders C blocked by A when B fails externally,
        #     and pass-1 subset release counts applied=1 in both live and dry-run.
        code_x = mod.parse_key_sequence("Meta+X")
        code_y = mod.parse_key_sequence("Meta+Y")
        code_z = mod.parse_key_sequence("Meta+Z")
        code_a = mod.parse_key_sequence("Meta+A")
        code_b = mod.parse_key_sequence("Meta+B")
        sc_live = {
            ("kwin", "Plasma Fusion: Snap Left"): [],
            ("kwin", "Plasma Fusion: Snap Right"): [code_y],
            ("kwin", "Plasma Fusion: Snap Up"): [],
            ("kwin", "Overview"): [code_a, code_b],
        }
        ext_holders = {code_z: [("org.example.ext", "HoldZ")]}

        def sc_names(comp):
            return [a for c, a in sc_live if c == comp]

        def sc_get(comp, act, unsupported=None):
            return list(sc_live.get((comp, act), []))

        def sc_holders(code):
            res_h = [(c, a) for (c, a), cs in sc_live.items() if code in cs]
            return res_h + ext_holders.get(code, [])

        def sc_set(comp, act, codes):
            sc_live[(comp, act)] = list(codes)
            return True

        entries_fp = [
            {"component": "kwin", "action": "Plasma Fusion: Snap Left", "keys": ["Meta+X", "Meta+Y"], "codes": [code_x, code_y]},
            {"component": "kwin", "action": "Plasma Fusion: Snap Right", "keys": ["Meta+Z"], "codes": [code_z]},
            {"component": "kwin", "action": "Plasma Fusion: Snap Up", "keys": ["Meta+X"], "codes": [code_x]},
            {"component": "kwin", "action": "Overview", "keys": ["Meta+A"], "codes": [code_a]},
        ]
        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "kga_available", return_value=True), \
                mock.patch.object(mod, "kga_component_shortcut_names", side_effect=sc_names), \
                mock.patch.object(mod, "kga_shortcut_keys", side_effect=sc_get), \
                mock.patch.object(mod, "kga_global_shortcuts_by_key", side_effect=sc_holders), \
                mock.patch.object(mod, "kga_set_foreign_shortcut_keys", side_effect=sc_set):
            dry_cnt, _ = mod.import_shortcuts(entries_fp, dry_run=True, online=True)
            live_cnt, _ = mod.import_shortcuts(entries_fp, dry_run=False, online=True)
        # Snap Up won Meta+X (reconsidered after Snap Left rejected), Overview trimmed to Meta+A -> 2 updates in both!
        self.assertEqual(dry_cnt, 2)
        self.assertEqual(live_cnt, 2)
        self.assertEqual(sc_live[("kwin", "Plasma Fusion: Snap Up")], [code_x])
        self.assertEqual(sc_live[("kwin", "Overview")], [code_a])

        # 12. Imported shortcut transfer records preset ownership without claiming pre-existing custom keys.
        sc_tr = {
            ("kwin", "Overview"): [vim_tile],
            ("kwin", "Plasma Fusion: Tile Workspace"): [],
            ("kwin", "Plasma Fusion: Tile Focus Master"): [vim_master],
        }

        def tr_names(comp):
            return [a for c, a in sc_tr if c == comp]

        def tr_get(comp, act, unsupported=None):
            return list(sc_tr.get((comp, act), []))

        def tr_holders(code):
            return [(c, a) for (c, a), cs in sc_tr.items() if code in cs]

        def tr_set(comp, act, codes):
            sc_tr[(comp, act)] = list(codes)
            return True

        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "kga_available", return_value=True), \
                mock.patch.object(mod, "kga_component_shortcut_names", side_effect=tr_names), \
                mock.patch.object(mod, "kga_shortcut_keys", side_effect=tr_get), \
                mock.patch.object(mod, "kga_global_shortcuts_by_key", side_effect=tr_holders), \
                mock.patch.object(mod, "kga_set_foreign_shortcut_keys", side_effect=tr_set):
            mod.write_recorded_tiling_preset("vim", [])
            mod.import_shortcuts([
                {"component": "kwin", "action": "Overview", "keys": [], "codes": []},
                {"component": "kwin", "action": "Plasma Fusion: Tile Workspace", "keys": ["Meta+Shift+Space"], "codes": [vim_tile]},
                {"component": "kwin", "action": "Plasma Fusion: Tile Focus Master", "keys": ["Meta+Shift+H"], "codes": [vim_master]},
            ], dry_run=False, online=True, adopted_preset="vim")
            self.assertEqual(mod.read_recorded_tiling_preset(), ("vim", [act_tile]))

        # 13. Unconfirmed read-back keeps binding recoverable in TilingPresetOwned; --force rejects multi-chord.
        unc_bindings = {act_tile: [], act_master: []}

        def unc_get(comp, act, unsupported=None):
            if act == act_master and unsupported is not None:
                unsupported.append([0x04000058, 0x04000053, 0, 0])
                return []
            return list(unc_bindings.get(act, []))

        def unc_busctl(args, expect_json=False, timeout=10):
            if "setForeignShortcutKeys" in args:
                unc_bindings[act_tile] = [vim_tile]
                return True, ""
            return False, "bus timeout"

        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "kga_available", return_value=True), \
                mock.patch.object(mod, "kga_component_shortcut_names", side_effect=lambda c: [act_tile, act_master] if c == "kwin" else []), \
                mock.patch.object(mod, "kga_shortcut_keys", side_effect=unc_get), \
                mock.patch.object(mod, "kga_global_shortcuts_by_key", return_value=[]):
            mod.write_recorded_tiling_preset("off", [])
            force_plan = mod.apply_tiling_preset("vim", dry_run=True, force=True, require_online=True)
            master_item = next(i for i in force_plan["items"] if i["action"] == act_master)
            self.assertEqual(master_item["status"], "error")
            self.assertIn("multi-chord", master_item["error"])
        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "kga_available", return_value=True), \
                mock.patch.object(mod, "kga_component_shortcut_names", side_effect=[([act_tile]), None]), \
                mock.patch.object(mod, "kga_shortcut_keys", return_value=[]), \
                mock.patch.object(mod, "kga_global_shortcuts_by_key", return_value=[]), \
                mock.patch.object(mod, "run_busctl", side_effect=unc_busctl):
            mod.write_recorded_tiling_preset("off", [])
            unc_plan = mod.apply_tiling_preset("vim", require_online=True)
            self.assertTrue(unc_plan["errors"])
            self.assertEqual(mod.read_recorded_tiling_preset(), ("vim", [act_tile]))
        # Once read-back recovers, an ordinary clear removes the unconfirmed binding and ownership record.
        def unc_clear_set(comp, act, codes, verify=True):
            unc_bindings[act] = list(codes)
            return True

        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "kga_available", return_value=True), \
                mock.patch.object(mod, "kga_component_shortcut_names", return_value=[act_tile]), \
                mock.patch.object(mod, "kga_shortcut_keys", side_effect=lambda c, a, unsupported=None: list(unc_bindings.get(a, []))), \
                mock.patch.object(mod, "kga_set_foreign_shortcut_keys", side_effect=unc_clear_set):
            clr_plan = mod.apply_tiling_preset("off", require_online=True)
            self.assertFalse(clr_plan["errors"])
            self.assertEqual(unc_bindings[act_tile], [])
            self.assertEqual(mod.read_recorded_tiling_preset(), ("off", None))

        # 14. _set_widget_shortcut rejects mismatched returned key; _apply_widget_shortcuts reports failure;
        #     _plasmashell_eval_dbus_socket catches EOFError cleanly; offline glass=1 (Reduced) writes panelOpacity=1.
        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "plasmashell_eval", return_value=(True, '{"found": true, "key": ""}')), \
                mock.patch.object(mod, "kga_available", return_value=True), \
                mock.patch.object(mod, "kga_global_shortcuts_by_key", return_value=[]):
            self.assertFalse(mod._set_widget_shortcut(42, "Meta+W"))
            wnotes = mod._apply_widget_shortcuts([{"id": 42, "type": "org.plasmafusion.quicksettings", "key": "Meta+W"}])
            self.assertTrue(any("could not be assigned" in n for n in wnotes), wnotes)

        with mock.patch.dict(os.environ, dict(env_patch, DBUS_SESSION_BUS_ADDRESS="unix:path=/nonexistent.sock"), clear=True), \
                mock.patch.object(mod.socket, "socket") as mock_sock_cls:
            sock_inst = mock_sock_cls.return_value.__enter__.return_value
            sock_inst.recv.side_effect = [b"O", b"K", b" ", b"1", b"\r", b"\n"]
            with mock.patch.object(mod, "_dbus_read_reply", side_effect=EOFError("bus closed")):
                ok_eof, msg_eof = mod._plasmashell_eval_dbus_socket("print(1);")
            self.assertFalse(ok_eof)
            self.assertIn("bus closed", msg_eof)

        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][2]\nlocation=3\nplugin=org.kde.panel\n\n"
                "[Containments][2][Applets][3]\nplugin=org.plasmafusion.appname\n\n"
                "[Containments][5]\nlocation=4\nplugin=org.kde.panel\n\n"
                "[Containments][5][Applets][6]\nplugin=org.plasmafusion.dock\n"
            )
        if os.path.exists(os.path.join(cfg, "plasmashellrc")):
            os.unlink(os.path.join(cfg, "plasmashellrc"))
        red_imp = os.path.join(self.tmp, "reduced-glass.json")
        with open(red_imp, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"glass": 1}}, f)
        res = _run_cli(self.pkg, self.env, "import", red_imp, "--section", "settings")
        self.assertEqual(res.returncode, 0, res.stderr.decode())
        with mock.patch.dict(os.environ, env_patch, clear=True):
            ps_red = mod.read_kconfig_file("plasmashellrc")
        self.assertEqual(ps_red.get(("PlasmaViews][Panel 2", "panelOpacity")), "1")
        self.assertEqual(ps_red.get(("PlasmaViews][Panel 5", "panelOpacity")), "1")

        # 15. Legacy v1 layout snippet extraction, QS backup file kept on 0-widget restore,
        #     and shortcut multi-chord replacement skip + empty-original Pass 2 rollback.
        v1_layout = {
            "version": 1,
            "panels": [{"widgets": [{
                "type": "org.plasmafusion.quicksettings",
                "config": [{"group": ["General"], "keys": {
                    "sharedRevision": "5",
                    "lastVpnConnection": "corp-vpn",
                    "clipboardSnippets": json.dumps([{"id": "s1", "title": "V1", "tags": ["work"], "body": "hello"}]),
                }}],
            }]}],
        }
        v1_sn = mod.extract_legacy_snippets_from_layout(v1_layout)
        self.assertEqual(len(v1_sn), 1)
        self.assertEqual(v1_sn[0]["body"], "hello")

        def fake_eval_zero_restore(script):
            if script == mod._WIDGETS_SCRIPT:
                return True, '{"ids": [], "widgets": {}}'
            if script == mod._QS_READ_SCRIPT:
                return True, '{"found": true, "clipboardSnippets": "[{\\"id\\":\\"k1\\",\\"body\\":\\"keep\\"}]"}'
            if 'PHASE = "remove"' in script:
                return True, '{"removed": 1}'
            if 'PHASE = "add"' in script:
                return True, '{"panels": 1, "notInstalled": [], "leftOut": 0, "keys": []}'
            return True, "0"

        state_home = os.path.join(self.tmp, "state-home")
        with mock.patch.dict(os.environ, dict(env_patch, XDG_STATE_HOME=state_home), clear=True), \
                mock.patch.object(mod, "plasmashell_eval", side_effect=fake_eval_zero_restore), \
                mock.patch.object(mod, "find_layout_script", return_value=os.path.join(lnf_layouts, "import-layout.js")), \
                mock.patch.object(mod.time, "sleep"):
            ok_zr, notes_zr = mod.import_layout(sample_layout, online=True)
        self.assertTrue(ok_zr)
        state_pf = os.path.join(state_home, "plasma-fusion")
        backups1 = sorted(f for f in os.listdir(state_pf) if f.startswith("quicksettings-backup-") and f.endswith(".json"))
        self.assertEqual(len(backups1), 1)
        backup_file1 = os.path.join(state_pf, backups1[0])
        self.assertEqual(os.stat(backup_file1).st_mode & 0o777, 0o600)
        self.assertTrue(any("backup kept" in n for n in notes_zr), notes_zr)
        # A second import creates a distinct backup without overwriting the first, and retains it after restore.
        def fake_eval_ok_restore(script):
            if script == mod._WIDGETS_SCRIPT:
                return True, '{"ids": [], "widgets": {}}'
            if script == mod._QS_READ_SCRIPT:
                return True, '{"found": true, "clipboardSnippets": "[{\\"id\\":\\"k2\\",\\"body\\":\\"keep2\\"}]"}'
            if 'PHASE = "remove"' in script:
                return True, '{"removed": 1}'
            if 'PHASE = "add"' in script:
                return True, '{"panels": 1, "notInstalled": [], "leftOut": 0, "keys": []}'
            return True, "1"

        with mock.patch.dict(os.environ, dict(env_patch, XDG_STATE_HOME=state_home), clear=True), \
                mock.patch.object(mod, "plasmashell_eval", side_effect=fake_eval_ok_restore), \
                mock.patch.object(mod, "find_layout_script", return_value=os.path.join(lnf_layouts, "import-layout.js")), \
                mock.patch.object(mod.time, "sleep"):
            ok_r2, notes_r2 = mod.import_layout(sample_layout, online=True)
        self.assertTrue(ok_r2)
        backups2 = sorted(f for f in os.listdir(state_pf) if f.startswith("quicksettings-backup-") and f.endswith(".json"))
        self.assertEqual(len(backups2), 2)
        self.assertTrue(os.path.exists(backup_file1))
        self.assertTrue(any("recovery backup" in n for n in notes_r2), notes_r2)

        rb_calls = []
        rb_fail_once = [True]

        def rb_get(comp, act, unsupported=None):
            if act == "Plasma Fusion: Snap Up" and unsupported is not None:
                unsupported.append([0x04000058, 0x04000053, 0, 0])
                return []
            return []

        def rb_set(comp, act, codes):
            rb_calls.append((act, list(codes)))
            if act == "Overview" and codes == [code_b] and rb_fail_once[0]:
                rb_fail_once[0] = False
                return False
            return True

        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "kga_available", return_value=True), \
                mock.patch.object(mod, "kga_component_shortcut_names", return_value=["Overview", "Plasma Fusion: Snap Up"]), \
                mock.patch.object(mod, "kga_shortcut_keys", side_effect=rb_get), \
                mock.patch.object(mod, "kga_global_shortcuts_by_key", return_value=[]), \
                mock.patch.object(mod, "kga_set_foreign_shortcut_keys", side_effect=rb_set):
            _cnt, rb_notes = mod.import_shortcuts([
                {"component": "kwin", "action": "Plasma Fusion: Snap Up", "keys": ["Meta+X"], "codes": [code_x]},
                {"component": "kwin", "action": "Overview", "keys": ["Meta+B"], "codes": [code_b]},
            ], dry_run=False, online=True)
        self.assertTrue(any("multi-chord binding kept" in n for n in rb_notes), rb_notes)
        self.assertEqual(rb_calls, [("Overview", [code_b]), ("Overview", [])])

        # 16. Exporting more than APP_PAIRS_MAX (64) valid app pairs fails explicitly instead of truncating.
        many_data = os.path.join(self.tmp, "many-pairs-data")
        many_apps = os.path.join(many_data, "applications")
        os.makedirs(many_apps, exist_ok=True)
        for i in range(64):
            with open(os.path.join(many_apps, f"org.plasmafusion.pair-{i:012d}.desktop"), "w", encoding="utf-8") as f:
                f.write(
                    "[Desktop Entry]\nType=Application\nName=Pair\n"
                    f"X-PlasmaFusion-PairLeft=org.kde.app{i}.desktop\n"
                    "X-PlasmaFusion-PairRight=org.kde.dolphin.desktop\n"
                    "X-PlasmaFusion-PairShare=0.5\n"
                )
        # 64 valid + 1 invalid/non-pair file succeeds cleanly.
        with open(os.path.join(many_apps, "org.plasmafusion.pair-invalid00001.desktop"), "w", encoding="utf-8") as f:
            f.write("[Desktop Entry]\nType=Application\nName=Incomplete\n")
        many_env = dict(env_patch, XDG_DATA_HOME=many_data)
        with mock.patch.dict(os.environ, many_env, clear=True):
            self.assertEqual(len(mod.export_app_pairs()), 64)
        # Adding a 65th valid pair triggers an explicit export error.
        with open(os.path.join(many_apps, "org.plasmafusion.pair-000000000064.desktop"), "w", encoding="utf-8") as f:
            f.write(
                "[Desktop Entry]\nType=Application\nName=Pair65\n"
                "X-PlasmaFusion-PairLeft=org.kde.app64.desktop\n"
                "X-PlasmaFusion-PairRight=org.kde.dolphin.desktop\n"
                "X-PlasmaFusion-PairShare=0.5\n"
            )
        with mock.patch.dict(os.environ, many_env, clear=True):
            with self.assertRaises(ValueError):
                mod.export_app_pairs()
        res = _run_cli(self.pkg, many_env, "export", os.path.join(self.tmp, "too-many.json"), "--no-layout")
        self.assertEqual(res.returncode, 1)
        self.assertIn("more than 64 saved app pairs", res.stderr.decode())

        # 17. Online layout snapshot failure aborts ordinary export without overwriting existing backup,
        #     while offline omission and explicit --no-layout continue to work as intended.
        import contextlib
        import io

        existing_backup = os.path.join(self.tmp, "existing-backup.json")
        sentinel = '{"sentinel": "preserve-existing-backup"}\n'
        with open(existing_backup, "w", encoding="utf-8") as f:
            f.write(sentinel)
        err_buf = io.StringIO()
        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "plasmashell_available", return_value=True), \
                mock.patch.object(mod, "kga_available", return_value=False), \
                mock.patch.object(mod, "export_settings", return_value={"style": 1}), \
                mock.patch.object(mod, "export_layout", return_value=(None, "panels could not be read: dbus timeout")), \
                mock.patch.object(mod, "export_quick_settings_and_snippets", return_value=(None, None)), \
                contextlib.redirect_stdout(io.StringIO()), \
                contextlib.redirect_stderr(err_buf):
            rc_fail = mod.cmd_export([existing_backup])
        self.assertEqual(rc_fail, 1)
        self.assertIn("cannot export layout: panels could not be read: dbus timeout", err_buf.getvalue())
        with open(existing_backup, encoding="utf-8") as f:
            self.assertEqual(f.read(), sentinel)

        no_layout_out = os.path.join(self.tmp, "online-no-layout.json")
        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "plasmashell_available", return_value=True), \
                mock.patch.object(mod, "kga_available", return_value=False), \
                mock.patch.object(mod, "export_settings", return_value={"style": 1}), \
                mock.patch.object(mod, "export_layout", side_effect=AssertionError("should not be called")), \
                mock.patch.object(mod, "export_quick_settings_and_snippets", return_value=(None, None)), \
                contextlib.redirect_stdout(io.StringIO()), \
                contextlib.redirect_stderr(io.StringIO()):
            rc_nl = mod.cmd_export([no_layout_out, "--no-layout"])
        self.assertEqual(rc_nl, 0)
        with open(no_layout_out, encoding="utf-8") as f:
            nl_doc = json.load(f)
        self.assertNotIn("layout", nl_doc)

        offline_out = os.path.join(self.tmp, "offline-default.json")
        offline_err = io.StringIO()
        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "plasmashell_available", return_value=False), \
                mock.patch.object(mod, "kga_available", return_value=False), \
                contextlib.redirect_stdout(io.StringIO()), \
                contextlib.redirect_stderr(offline_err):
            rc_off = mod.cmd_export([offline_out])
        self.assertEqual(rc_off, 0)
        self.assertIn("panel layout omitted", offline_err.getvalue())
        with open(offline_out, encoding="utf-8") as f:
            off_doc = json.load(f)
        self.assertNotIn("layout", off_doc)
        self.assertIn("settings", off_doc)

        offline_lay_out = os.path.join(self.tmp, "offline-layout-explicit.json")
        offline_lay_err = io.StringIO()
        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "plasmashell_available", return_value=False), \
                mock.patch.object(mod, "kga_available", return_value=False), \
                contextlib.redirect_stderr(offline_lay_err):
            rc_off_lay = mod.cmd_export([offline_lay_out, "--section", "layout"])
        self.assertEqual(rc_off_lay, 1)
        self.assertFalse(os.path.exists(offline_lay_out))

        # 18. Regression coverage for: individual shortcut read warning, forced multi-chord abort,
        #     Off->Vim & mismatch preset rollback, Phase-B claimant reconsideration, Pass-2 dependent
        #     transfer group rollback, Pass-1 subset preset ownership, explicit empty v1 snippet list,
        #     and offline v1 skipped layout not mutating local snippets.
        exp_warn = []
        with mock.patch.object(mod, "kga_component_shortcut_names", side_effect=lambda c: ["Overview", "Plasma Fusion: Snap Left"] if c == "kwin" else []), \
                mock.patch.object(mod, "kga_shortcut_keys", side_effect=lambda c, a, unsupported=None: None if a == "Overview" else []):
            sc_out = mod.export_shortcuts(online=True, warnings=exp_warn)
        self.assertEqual([e["action"] for e in sc_out], ["Plasma Fusion: Snap Left"])
        self.assertEqual(sc_out[0]["keys"], [])
        self.assertTrue(any("Overview" in w for w in exp_warn), exp_warn)

        # Forced preset switch aborts before writing any binding when preflight sees a multi-chord shortcut.
        force_writes = []
        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "kga_available", return_value=True), \
                mock.patch.object(mod, "kga_component_shortcut_names", return_value=[act_tile, act_master]), \
                mock.patch.object(mod, "kga_shortcut_keys", side_effect=lambda c, a, unsupported=None: (
                    (unsupported.append([0x04000058, 0x04000053, 0, 0]) or []) if (a == act_tile and unsupported is not None) else [vim_master]
                )), \
                mock.patch.object(mod, "kga_global_shortcuts_by_key", return_value=[]), \
                mock.patch.object(mod, "kga_set_foreign_shortcut_keys", side_effect=lambda c, a, k, verify=True: force_writes.append((a, k)) or True):
            mod.write_recorded_tiling_preset("vim", [act_master])
            fplan = mod.apply_tiling_preset("arrows", force=True, require_online=True)
            self.assertTrue(fplan["errors"])
            self.assertEqual(force_writes, [])
            self.assertEqual(mod.read_recorded_tiling_preset(), ("vim", [act_master]))

        # Off -> Vim: refused bind on second action rolls back first action to [] and keeps preset=off.
        off_state = {act_tile: [], act_master: []}

        def off_busctl(args, expect_json=False, timeout=10):
            if "setForeignShortcutKeys" in args:
                act = args[args.index("kwin") + 1]
                cnt = int(args[args.index("kwin") + 4])
                codes = [int(args[args.index("kwin") + 6 + 5 * k]) for k in range(cnt)]
                if act == act_master and codes:
                    return False, "refused"
                off_state[act] = codes
                return True, ""
            return False, "unexpected"

        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "kga_available", return_value=True), \
                mock.patch.object(mod, "kga_component_shortcut_names", return_value=[act_tile, act_master]), \
                mock.patch.object(mod, "kga_shortcut_keys", side_effect=lambda c, a, unsupported=None: list(off_state[a])), \
                mock.patch.object(mod, "kga_global_shortcuts_by_key", return_value=[]), \
                mock.patch.object(mod, "run_busctl", side_effect=off_busctl):
            mod.write_recorded_tiling_preset("off", [])
            ov_plan = mod.apply_tiling_preset("vim", require_online=True)
            self.assertTrue(ov_plan["errors"])
            self.assertEqual(off_state[act_tile], [])
            self.assertEqual(mod.read_recorded_tiling_preset(), ("off", None))

        # Vim -> Arrows: setter accepts bind for act_master but drops key to [] (mismatch); rollback restores vim_master!
        mm_state = {act_tile: [vim_tile], act_master: [vim_master]}
        mm_dropped_once = [False]

        def mm_busctl(args, expect_json=False, timeout=10):
            if "setForeignShortcutKeys" in args:
                act = args[args.index("kwin") + 1]
                cnt = int(args[args.index("kwin") + 4])
                codes = [int(args[args.index("kwin") + 6 + 5 * k]) for k in range(cnt)]
                if act == act_master and codes and not mm_dropped_once[0]:
                    mm_dropped_once[0] = True
                    mm_state[act] = []
                    return True, ""
                mm_state[act] = codes
                return True, ""
            return False, "unexpected"

        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "kga_available", return_value=True), \
                mock.patch.object(mod, "kga_component_shortcut_names", return_value=[act_tile, act_master]), \
                mock.patch.object(mod, "kga_shortcut_keys", side_effect=lambda c, a, unsupported=None: list(mm_state[a])), \
                mock.patch.object(mod, "kga_global_shortcuts_by_key", return_value=[]), \
                mock.patch.object(mod, "run_busctl", side_effect=mm_busctl):
            mod.write_recorded_tiling_preset("vim", [act_tile, act_master])
            mm_plan = mod.apply_tiling_preset("arrows", require_online=True)
            self.assertTrue(mm_plan["errors"])
            self.assertEqual(mm_state[act_tile], [vim_tile])
            self.assertEqual(mm_state[act_master], [vim_master])
            self.assertEqual(mod.read_recorded_tiling_preset(), ("vim", [act_master, act_tile]))

        # Phase B claimant reconsideration: Overview requests [X, Y] while Snap Left holds [Y] and requests [X].
        # Overview cannot succeed without Snap Left, so Snap Left must be allowed to take [X]!
        code_y = mod.parse_key_sequence("Meta+Y")
        pb_state = {"Overview": [], "Plasma Fusion: Snap Left": [code_y]}

        def pb_holders(code):
            return [("kwin", a) for a, ks in pb_state.items() if code in ks]

        def pb_set(comp, act, codes, verify=True):
            pb_state[act] = list(codes)
            return True

        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "kga_available", return_value=True), \
                mock.patch.object(mod, "kga_component_shortcut_names", return_value=list(pb_state.keys())), \
                mock.patch.object(mod, "kga_shortcut_keys", side_effect=lambda c, a, unsupported=None: list(pb_state[a])), \
                mock.patch.object(mod, "kga_global_shortcuts_by_key", side_effect=pb_holders), \
                mock.patch.object(mod, "kga_set_foreign_shortcut_keys", side_effect=pb_set):
            pb_cnt, _pb_notes = mod.import_shortcuts([
                {"component": "kwin", "action": "Overview", "keys": ["Meta+X", "Meta+Y"], "codes": [code_x, code_y]},
                {"component": "kwin", "action": "Plasma Fusion: Snap Left", "keys": ["Meta+X"], "codes": [code_x]},
            ], dry_run=False, online=True)
        self.assertEqual(pb_cnt, 1)
        self.assertEqual(pb_state["Plasma Fusion: Snap Left"], [code_x])
        self.assertEqual(pb_state["Overview"], [])

        # Dependent Pass-2 group rollback: A holds X, B->X succeeds, then A->Y hits live conflict.
        # B must be undone before A restores X; unrelated C->Z stays applied.
        code_z = mod.parse_key_sequence("Meta+Z")
        dep_state = {
            "Overview": [],
            "Plasma Fusion: Snap Left": [code_x],
            "Plasma Fusion: Snap Right": [],
        }
        dep_log = []
        live_y_taken = [False]

        def dep_holders(code):
            out = [("kwin", a) for a, ks in dep_state.items() if code in ks]
            if code == code_y and live_y_taken[0]:
                out.append(("org.external.app", "StoleY"))
            return out

        def dep_set(comp, act, codes, verify=True):
            dep_log.append((act, list(codes)))
            dep_state[act] = list(codes)
            if act == "Overview" and codes == [code_x]:
                live_y_taken[0] = True
            return True

        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "kga_available", return_value=True), \
                mock.patch.object(mod, "kga_component_shortcut_names", return_value=list(dep_state.keys())), \
                mock.patch.object(mod, "kga_shortcut_keys", side_effect=lambda c, a, unsupported=None: list(dep_state[a])), \
                mock.patch.object(mod, "kga_global_shortcuts_by_key", side_effect=dep_holders), \
                mock.patch.object(mod, "kga_set_foreign_shortcut_keys", side_effect=dep_set):
            dep_cnt, _dep_notes = mod.import_shortcuts([
                {"component": "kwin", "action": "Overview", "keys": ["Meta+X"], "codes": [code_x]},
                {"component": "kwin", "action": "Plasma Fusion: Snap Right", "keys": ["Meta+Z"], "codes": [code_z]},
                {"component": "kwin", "action": "Plasma Fusion: Snap Left", "keys": ["Meta+Y"], "codes": [code_y]},
            ], dry_run=False, online=True)
        self.assertEqual(dep_cnt, 1)
        self.assertEqual(dep_state["Overview"], [])
        self.assertEqual(dep_state["Plasma Fusion: Snap Left"], [code_x])
        self.assertEqual(dep_state["Plasma Fusion: Snap Right"], [code_z])
        self.assertLess(dep_log.index(("Overview", [])), dep_log.index(("Plasma Fusion: Snap Left", [code_x])))

        # Pass-1 subset update records preset ownership when narrowing [vim_tile, Meta+F9] -> [vim_tile].
        code_f9 = mod.parse_key_sequence("Meta+F9")
        p1_state = {act_tile: [vim_tile, code_f9]}
        with mock.patch.dict(os.environ, env_patch, clear=True), \
                mock.patch.object(mod, "kga_available", return_value=True), \
                mock.patch.object(mod, "kga_component_shortcut_names", return_value=[act_tile]), \
                mock.patch.object(mod, "kga_shortcut_keys", side_effect=lambda c, a, unsupported=None: list(p1_state[a])), \
                mock.patch.object(mod, "kga_global_shortcuts_by_key", return_value=[]), \
                mock.patch.object(mod, "kga_set_foreign_shortcut_keys", side_effect=lambda c, a, k, verify=True: p1_state.__setitem__(a, list(k)) or True):
            mod.write_recorded_tiling_preset("vim", [])
            p1_cnt, _p1_notes = mod.import_shortcuts([
                {"component": "kwin", "action": act_tile, "keys": ["Meta+Shift+Space"], "codes": [vim_tile]},
            ], dry_run=False, online=True, adopted_preset="vim")
            self.assertEqual(p1_cnt, 1)
            self.assertEqual(p1_state[act_tile], [vim_tile])
            self.assertEqual(mod.read_recorded_tiling_preset(), ("vim", [act_tile]))

        # Legacy v1 snippet extraction: explicit "[]" -> [], missing/invalid -> None;
        # offline v1 import with skipped layout must NOT overwrite local Quick Settings snippets.
        v1_empty_lay = {
            "version": 1,
            "panels": [{"widgets": [{
                "type": "org.plasmafusion.quicksettings",
                "config": [{"group": ["General"], "keys": {"clipboardSnippets": "[]"}}],
            }]}],
        }
        v1_bad_lay = {
            "version": 1,
            "panels": [{"widgets": [{
                "type": "org.plasmafusion.quicksettings",
                "config": [{"group": ["General"], "keys": {"clipboardSnippets": "not-json"}}],
            }]}],
        }
        self.assertEqual(mod.extract_legacy_snippets_from_layout(v1_empty_lay), [])
        self.assertIsNone(mod.extract_legacy_snippets_from_layout(v1_bad_lay))
        self.assertIsNone(mod.extract_legacy_snippets_from_layout({"version": 1, "panels": []}))

        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][2]\nlocation=3\nplugin=org.kde.panel\n\n"
                "[Containments][2][Applets][4]\nplugin=org.plasmafusion.quicksettings\n\n"
                "[Containments][2][Applets][4][Configuration][General]\n"
                'clipboardSnippets=[{"id":"local1","title":"Local","tags":[],"body":"keep-me"}]\n'
            )
        v1_skip_file = os.path.join(self.tmp, "v1-offline-skip.json")
        with open(v1_skip_file, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 1,
                "settings": {"glass": 0},
                "layout": {
                    "version": 1,
                    "panels": [{
                        "screen": 0, "location": "top", "height": 34, "floating": False, "floatingApplets": False,
                        "lengthMode": "fill", "alignment": "center", "hiding": "none", "opacity": "adaptive",
                        "config": [],
                        "widgets": [{
                            "type": "org.plasmafusion.quicksettings", "shortcut": "",
                            "config": [{"group": ["General"], "keys": {
                                "clipboardSnippets": json.dumps([{"id": "rem1", "title": "Remote", "tags": [], "body": "clobber"}]),
                            }}],
                        }],
                    }],
                },
            }, f)
        res_v1_off = _run_cli(self.pkg, self.env, "import", v1_skip_file)
        self.assertEqual(res_v1_off.returncode, 0, res_v1_off.stderr.decode())
        self.assertIn("layout: skipped", res_v1_off.stdout.decode())
        with mock.patch.dict(os.environ, env_patch, clear=True):
            _qs_after, sn_after = mod.export_quick_settings_and_snippets(online=False)
        self.assertEqual([s["body"] for s in sn_after], ["keep-me"])

        # 19. Disabling everyDock or everyScreen offline is skipped (preserving plasmafusionrc) when
        #     persisted appletsrc has generated secondary copies / screen-filter state or extra top bars,
        #     but still applies cleanly on a single-dock / single-topbar offline desktop.
        with open(os.path.join(cfg, "plasmafusionrc"), "w", encoding="utf-8") as f:
            f.write("[Dock]\nEveryScreen=true\n\n[TopBar]\nEveryScreen=true\n")
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][2]\nlastScreen=0\nplugin=org.kde.panel\n\n"
                "[Containments][2][Applets][3]\nplugin=org.plasmafusion.appname\n\n"
                "[Containments][4]\nlastScreen=1\nplugin=org.kde.panel\n\n"
                "[Containments][4][Applets][5]\nplugin=org.plasmafusion.appname\n\n"
                "[Containments][6]\nlastScreen=0\nplugin=org.kde.panel\n\n"
                "[Containments][6][Applets][7]\nplugin=org.plasmafusion.dock\n\n"
                "[Containments][6][Applets][7][Configuration][General]\nshowOnlyCurrentScreen=true\n\n"
                "[Containments][6][Applets][7][Configuration][PlasmaFusion]\nonlyCurrentScreenBefore=false\n\n"
                "[Containments][8]\nlastScreen=1\nplugin=org.kde.panel\n\n"
                "[Containments][8][PlasmaFusion]\neveryScreenCopy=true\n\n"
                "[Containments][8][Applets][9]\nplugin=org.plasmafusion.dock\n\n"
                "[Containments][8][Applets][9][Configuration][PlasmaFusion]\neveryScreenCopy=true\n"
            )
        with mock.patch.dict(os.environ, env_patch, clear=True):
            dry_ed_ap, dry_ed_nt, dry_ed_notes = mod.import_settings_section({"everyDock": False}, dry_run=True, online=False)
            self.assertEqual((dry_ed_ap, dry_ed_nt), (0, 0))
            self.assertTrue(any("everyDock=false" in n for n in dry_ed_notes), dry_ed_notes)

            ed_ap, ed_nt, ed_notes = mod.import_settings_section({"everyDock": False}, dry_run=False, online=False)
            self.assertEqual((ed_ap, ed_nt), (0, 0))
            self.assertTrue(any("everyDock=false" in n for n in ed_notes), ed_notes)

            es_ap, es_nt, es_notes = mod.import_settings_section({"everyScreen": False}, dry_run=False, online=False)
            self.assertEqual((es_ap, es_nt), (0, 0))
            self.assertTrue(any("everyScreen=false" in n for n in es_notes), es_notes)

            pf_still = mod.read_kconfig_file("plasmafusionrc")
            self.assertEqual(pf_still.get(("Dock", "EveryScreen")), "true")
            self.assertEqual(pf_still.get(("TopBar", "EveryScreen")), "true")

        # Single-dock / single-topbar offline desktop applies everyDock=false and everyScreen=false cleanly.
        with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][2]\nlastScreen=0\nplugin=org.kde.panel\n\n"
                "[Containments][2][Applets][3]\nplugin=org.plasmafusion.appname\n\n"
                "[Containments][6]\nlastScreen=0\nplugin=org.kde.panel\n\n"
                "[Containments][6][Applets][7]\nplugin=org.plasmafusion.dock\n"
            )
        with mock.patch.dict(os.environ, env_patch, clear=True):
            ok_ap, ok_nt, ok_notes = mod.import_settings_section({"everyDock": False, "everyScreen": False}, dry_run=False, online=False)
            self.assertEqual((ok_ap, ok_nt, ok_notes), (2, 0, []))
            pf_done = mod.read_kconfig_file("plasmafusionrc")
            self.assertEqual(pf_done.get(("Dock", "EveryScreen")), "false")
            self.assertEqual(pf_done.get(("TopBar", "EveryScreen")), "false")


@unittest.skipUnless(
    all(shutil.which(cmd) for cmd in ("dbus-run-session", "busctl", "node")),
    "requires dbus-run-session, busctl, and node",
)
class OnlineSessionTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="pf-profile-io-on-")
        self.pkg = _build_fake_pkg(self.tmp)

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def _run_on_private_bus(self, layout_obj, kga_state_obj, script_body):
        layout_path = os.path.join(self.tmp, "layout.json")
        kga_path = os.path.join(self.tmp, "kga.json")
        calls_path = os.path.join(self.tmp, "calls.log")
        mock_out = os.path.join(self.tmp, "mock.out")
        with open(layout_path, "w", encoding="utf-8") as f:
            json.dump(layout_obj, f)
        with open(kga_path, "w", encoding="utf-8") as f:
            json.dump(kga_state_obj, f)

        runner = os.path.join(self.tmp, "runner.sh")
        with open(runner, "w", encoding="utf-8") as f:
            f.write(
                "#!/bin/bash\nset -euo pipefail\n"
                f'python3 "{MOCK_SESSION}" --address "$DBUS_SESSION_BUS_ADDRESS" '
                f'--layout "{layout_path}" --log "{calls_path}" --node "$(command -v node)" '
                f'--kglobalaccel --kglobalaccel-state "{kga_path}" >"{mock_out}" 2>&1 &\n'
                "MOCK_PID=$!\n"
                'trap "kill $MOCK_PID 2>/dev/null || true; wait $MOCK_PID 2>/dev/null || true" EXIT\n'
                f'for _ in $(seq 200); do grep -q ready "{mock_out}" 2>/dev/null && break; sleep 0.05; done\n'
                f'grep -q ready "{mock_out}" || {{ cat "{mock_out}" >&2; exit 1; }}\n'
                + script_body
            )
        os.chmod(runner, 0o755)
        env = _base_env(self.tmp, self.pkg, bus_addr=None)
        rt = os.path.join(self.tmp, "runtime")
        os.makedirs(rt, mode=0o700, exist_ok=True)
        env["XDG_RUNTIME_DIR"] = rt
        proc = subprocess.run(
            ["dbus-run-session", f"--config-file={SESSION_BUS_CONF}", "--", "bash", runner],
            env=env,
            capture_output=True,
            text=True,
            timeout=60,
            check=False,
        )
        return proc, layout_path, kga_path, calls_path

    def test_online_tiling_presets_full_lifecycle(self):
        layout = {
            "knownWidgetTypes": ["org.plasmafusion.appname", "org.plasmafusion.quicksettings", "org.plasmafusion.dock"],
            "desktops": [{"id": 1, "widgets": []}],
            "panels": [
                {"id": 2, "location": "top", "widgets": [
                    {"id": 3, "type": "org.plasmafusion.appname", "config": {}},
                    {"id": 4, "type": "org.plasmafusion.quicksettings", "config": {"sharedRevision": 1}},
                ]},
            ],
        }
        kga = {
            "components": {
                "kwin": {
                    "Plasma Fusion: Tile Workspace": [],
                    "Plasma Fusion: Use Master/Stack Layout": [],
                    "Plasma Fusion: Use Dwindle Layout": [],
                    "Plasma Fusion: Toggle Master Column Width": [],
                    "Plasma Fusion: Promote Window to Master": [],
                    "Plasma Fusion: Tile Focus Master": [],
                    "Plasma Fusion: Tile Focus Next": [],
                    "Plasma Fusion: Tile Focus Previous": [],
                },
                "org.example.app": {
                    # Hold Meta+Alt+M (0x1800004D) to test conflict detection on arrows preset.
                    "ExternalAction": [[0x1800004D, 0, 0, 0]],
                },
            }
        }
        cli_bin = os.path.join(self.pkg, "bin", "plasma-fusion")
        body = f"""
bash "{cli_bin}" tiling-shortcuts check vim
bash "{cli_bin}" tiling-shortcuts apply vim --dry-run
test ! -e "$XDG_CONFIG_HOME/plasmafusionrc"
bash "{cli_bin}" tiling-shortcuts apply vim
bash "{cli_bin}" tiling-shortcuts status
# Conflict check on arrows must exit 1 and name org.example.app / ExternalAction.
rc=0
out=$(bash "{cli_bin}" tiling-shortcuts check arrows) || rc=$?
test "$rc" = 1
grep -qF "org.example.app / ExternalAction" <<<"$out"
# Customize Tile Workspace to Meta+F9 (0x11000038), then switch vim -> arrows.
busctl --user call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel \
  setForeignShortcutKeys "asa(ai)" 4 kwin "Plasma Fusion: Tile Workspace" "" "" 1 4 285212728 0 0 0
bash "{cli_bin}" tiling-shortcuts apply arrows
# Clear preset-owned only (keeps Meta+F9).
bash "{cli_bin}" tiling-shortcuts clear
"""
        proc, _lay, kga_path, calls_path = self._run_on_private_bus(layout, kga, body)
        self.assertEqual(proc.returncode, 0, f"STDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}")
        with open(calls_path, encoding="utf-8") as f:
            calls_text = f.read()
        self.assertNotIn("ShortKeySeq", calls_text)
        with open(kga_path, encoding="utf-8") as f:
            state = json.load(f)
        # User custom Meta+F9 preserved; external holder untouched; preset-owned keys cleared.
        self.assertEqual(state["components"]["kwin"]["Plasma Fusion: Tile Workspace"], [[0x11000038, 0, 0, 0]])
        self.assertEqual(state["components"]["org.example.app"]["ExternalAction"], [[0x1800004D, 0, 0, 0]])
        self.assertEqual(state["components"]["kwin"]["Plasma Fusion: Toggle Master Column Width"], [])

    def test_online_tiling_force_and_clear_all_and_unregistered(self):
        layout = {"knownWidgetTypes": [], "desktops": [], "panels": []}
        # Only 6 actions registered (actions 4 & 5 absent), action 1 has custom binding Meta+F9.
        kga = {
            "components": {
                "kwin": {
                    "Plasma Fusion: Tile Workspace": [[0x11000038, 0, 0, 0]],
                    "Plasma Fusion: Use Master/Stack Layout": [],
                    "Plasma Fusion: Use Dwindle Layout": [],
                    "Plasma Fusion: Tile Focus Master": [],
                    "Plasma Fusion: Tile Focus Next": [],
                    "Plasma Fusion: Tile Focus Previous": [],
                }
            }
        }
        cli_bin = os.path.join(self.pkg, "bin", "plasma-fusion")
        body = f"""
bash "{cli_bin}" tiling-shortcuts apply vim --force
# Verify --force actually overwrote custom Meta+F9 with Meta+Shift+Space (0x12000020) BEFORE clearing.
python3 - "{os.path.join(self.tmp, 'kga.json')}" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
assert s["components"]["kwin"]["Plasma Fusion: Tile Workspace"] == [[0x12000020, 0, 0, 0]], s
PY
bash "{cli_bin}" tiling-shortcuts clear --all
"""
        proc, _lay, kga_path, _calls = self._run_on_private_bus(layout, kga, body)
        self.assertEqual(proc.returncode, 0, f"STDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}")
        self.assertIn("not registered", proc.stdout)
        with open(kga_path, encoding="utf-8") as f:
            state = json.load(f)
        for act, seqs in state["components"]["kwin"].items():
            self.assertEqual(seqs, [], f"expected {act} cleared")

    def test_online_export_import_full_v2_and_quicksettings_sync(self):
        layout = {
            "knownWidgetTypes": ["org.plasmafusion.appname", "org.plasmafusion.quicksettings", "org.plasmafusion.dock"],
            "screens": 2,
            "desktops": [{"id": 1, "widgets": []}],
            "panels": [
                {"id": 2, "screen": 0, "location": "top", "height": 34, "floating": False,
                 "lengthMode": "fill", "alignment": "center", "hiding": "none", "opacity": "adaptive",
                 "widgets": [
                     {"id": 3, "type": "org.plasmafusion.appname", "config": {}},
                     {"id": 4, "type": "org.plasmafusion.quicksettings", "config": {"General": {
                         "sharedRevision": "12",
                         "tileOrder": "wifi,vpn,bluetooth",
                         "hiddenTiles": "osk",
                         "addedTiles": "hotspot",
                         "popupWidth": "448",
                         "clipboardSnippets": json.dumps([{"id": "sn1", "title": "T", "tags": ["a"], "body": "B\u2029C"}]),
                     }}},
                 ]},
                {"id": 20, "screen": 1, "location": "top", "height": 34, "floating": False,
                 "lengthMode": "fill", "alignment": "center", "hiding": "none", "opacity": "adaptive",
                 "widgets": [
                     {"id": 21, "type": "org.plasmafusion.quicksettings", "config": {"General": {"sharedRevision": "1"}}},
                 ]},
            ],
        }
        kga = {
            "components": {
                "kwin": {
                    "Plasma Fusion: Snap Left": [[0x11000012, 0, 0, 0]],
                    "Plasma Fusion: Snap Right": [[0x11000014, 0, 0, 0]],
                },
                "org.plasmafusion.notifications.desktop": {
                    "_launch": [[0x1000004E, 0, 0, 0]],
                },
            }
        }
        cli_bin = os.path.join(self.pkg, "bin", "plasma-fusion")
        exported = os.path.join(self.tmp, "online.json")
        body = f"""
bash "{cli_bin}" export "{exported}"
# Clear shortcuts and reset widget config, then import quickSettings + snippets + shortcuts.
busctl --user call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel \
  setForeignShortcutKeys "asa(ai)" 4 kwin "Plasma Fusion: Snap Left" "" "" 0
busctl --user call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel \
  setForeignShortcutKeys "asa(ai)" 4 org.plasmafusion.notifications.desktop _launch "" "" 0
bash "{cli_bin}" import "{exported}" --section quick-settings --section snippets --section shortcuts
"""
        proc, layout_path, kga_path, calls_path = self._run_on_private_bus(layout, kga, body)
        self.assertEqual(proc.returncode, 0, f"STDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}")
        with open(calls_path, encoding="utf-8") as f:
            self.assertNotIn("ShortKeySeq", f.read())
        with open(exported, encoding="utf-8") as f:
            doc = json.load(f)
        self.assertEqual(doc["version"], 2)
        self.assertIn("layout", doc)
        self.assertEqual(doc["quickSettings"]["popupWidth"], 448)
        self.assertEqual(doc["snippets"][0]["body"], "B\u2029C")

        with open(layout_path, encoding="utf-8") as f:
            lay_after = json.load(f)
        qs0 = lay_after["panels"][0]["widgets"][1]["config"]["General"]
        qs1 = lay_after["panels"][1]["widgets"][0]["config"]["General"]
        self.assertEqual(qs0["tileOrder"], "wifi,vpn,bluetooth")
        self.assertEqual(qs1["tileOrder"], "wifi,vpn,bluetooth")
        self.assertEqual(int(qs0["sharedRevision"]), int(qs1["sharedRevision"]))
        self.assertGreater(int(qs0["sharedRevision"]), 12)
        self.assertEqual(json.loads(qs1["clipboardSnippets"])[0]["body"], "B\u2029C")

        with open(kga_path, encoding="utf-8") as f:
            kga_after = json.load(f)
        self.assertEqual(kga_after["components"]["kwin"]["Plasma Fusion: Snap Left"], [[0x11000012, 0, 0, 0]])
        self.assertEqual(kga_after["components"]["org.plasmafusion.notifications.desktop"]["_launch"], [[0x1000004E, 0, 0, 0]])

    def test_online_review_regressions_style_topbar_shortcuts_preset_and_pair_remap(self):
        # 1. Mock plasma-apply-lookandfeel & plasma-apply-colorscheme in pkg/bin.
        tool_log = os.path.join(self.tmp, "tools.log")
        lnf_mock = os.path.join(self.pkg, "bin", "plasma-apply-lookandfeel")
        with open(lnf_mock, "w", encoding="utf-8") as f:
            f.write(
                "#!/bin/bash\nset -euo pipefail\n"
                f'echo "lookandfeel $*" >> "{tool_log}"\n'
                'theme="${2:-}"\n'
                'mkdir -p "$XDG_CONFIG_HOME"\n'
                'python3 - "$XDG_CONFIG_HOME/kdeglobals" "$theme" <<\'PY\'\n'
                'import sys\n'
                'path, theme = sys.argv[1], sys.argv[2]\n'
                'with open(path, "w", encoding="utf-8") as out:\n'
                '    out.write(f"[KDE]\\nLookAndFeelPackage={theme}\\n\\n[General]\\nAccentColor=1,2,3\\n")\n'
                'PY\n'
            )
        os.chmod(lnf_mock, 0o755)
        cs_mock = os.path.join(self.pkg, "bin", "plasma-apply-colorscheme")
        with open(cs_mock, "w", encoding="utf-8") as f:
            f.write(f'#!/bin/bash\necho "colorscheme $*" >> "{tool_log}"\n')
        os.chmod(cs_mock, 0o755)

        layout = {
            "knownWidgetTypes": [
                "org.plasmafusion.appname", "org.kde.plasma.appmenu",
                "org.plasmafusion.meters", "org.plasmafusion.quicksettings",
                "org.plasmafusion.dock",
            ],
            "screens": 1,
            "desktops": [{"id": 1, "widgets": []}],
            "panels": [
                {"id": 2, "screen": 0, "location": "top", "height": 34, "floating": False,
                 "lengthMode": "fill", "alignment": "center", "hiding": "none", "opacity": "adaptive",
                 "widgets": [
                     {"id": 3, "type": "org.plasmafusion.appname", "config": {}},
                     {"id": 4, "type": "org.plasmafusion.quicksettings", "config": {"General": {"sharedRevision": "1"}}},
                 ]},
            ],
        }
        # Pre-bind ALL 8 vim keys manually (non-owned) + test Menu/unsupported/multi-chord + conflict preservation.
        kga = {
            "components": {
                "kwin": {
                    "Plasma Fusion: Tile Workspace": [[0x12000020, 0, 0, 0]],
                    "Plasma Fusion: Use Master/Stack Layout": [[0x1800004D, 0, 0, 0]],
                    "Plasma Fusion: Use Dwindle Layout": [[0x18000044, 0, 0, 0]],
                    "Plasma Fusion: Toggle Master Column Width": [[0x1C00004C, 0, 0, 0]],
                    "Plasma Fusion: Promote Window to Master": [[0x13000004, 0, 0, 0]],
                    "Plasma Fusion: Tile Focus Master": [[0x12000048, 0, 0, 0]],
                    "Plasma Fusion: Tile Focus Next": [[0x1200004A, 0, 0, 0]],
                    "Plasma Fusion: Tile Focus Previous": [[0x1200004B, 0, 0, 0]],
                    "Overview": [[0x10000041, 0, 0, 0]],  # Meta+A
                    "Plasma Fusion: Snap Left": [[0x11000055, 0, 0, 0]],  # Meta+Menu
                    "Plasma Fusion: Snap Right": [[0x0100FFFF, 0, 0, 0]],  # unknown Qt key -> omitted
                    "Plasma Fusion: Snap Up": [[0x04000058, 0x04000053, 0, 0]],  # multi-chord -> omitted
                },
                "org.example.other": {
                    "HoldMetaB": [[0x10000042, 0, 0, 0]],  # Meta+B
                },
            }
        }
        cli_bin = os.path.join(self.pkg, "bin", "plasma-fusion")
        style_profile = os.path.join(self.tmp, "style-topbar.json")
        with open(style_profile, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "settings": {
                    "style": 0,
                    "accentMode": 1,
                    "accentColor": "#123456",
                    "globalMenu": True,
                    "systemMeters": True,
                },
                "shortcuts": [
                    {"component": "kwin", "action": "Overview", "keys": ["Meta+B"]},
                ],
            }, f)
        topbar_off_profile = os.path.join(self.tmp, "topbar-off.json")
        with open(topbar_off_profile, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "settings": {"globalMenu": False, "systemMeters": False},
            }, f)
        exp_sc = os.path.join(self.tmp, "exp-sc.json")
        exp_err = os.path.join(self.tmp, "exp-sc.err")
        remap_profile = os.path.join(self.tmp, "remap.json")
        remap_got = os.path.join(self.tmp, "remap-got.json")
        with open(remap_profile, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "appPairs": [{
                    "id": "org.plasmafusion.pair-src999.desktop",
                    "left": "org.kde.dolphin.desktop",
                    "right": "org.kde.konsole.desktop",
                    "share": 0.5,
                }],
                "layout": {
                    "version": 1,
                    "panels": [{
                        "screen": 0, "location": "bottom", "height": 72, "floating": True,
                        "floatingApplets": False, "lengthMode": "fit", "alignment": "center",
                        "hiding": "dodgewindows", "opacity": "translucent", "config": [],
                        "widgets": [{
                            "type": "org.plasmafusion.dock",
                            "shortcut": "",
                            "config": [{
                                "group": ["General"],
                                "keys": {"launchers": "applications:org.kde.dolphin.desktop,applications:org.plasmafusion.pair-src999.desktop"},
                            }],
                        }],
                    }],
                },
            }, f)
        # Override import-layout.js in fake pkg to record the remapped LAYOUT it received.
        lnf_layouts = os.path.join(self.pkg, "share", "plasma", "look-and-feel", "org.plasmafusion.dark.desktop", "contents", "layouts")
        with open(os.path.join(lnf_layouts, "import-layout.js"), "w", encoding="utf-8") as f:
            f.write(
                'if (PHASE === "remove") { print(JSON.stringify({ removed: panels().length })); }\n'
                'else { print(JSON.stringify({ panels: LAYOUT.panels.length, widgets: 1, screens: screenCount, '
                'notInstalled: [], leftOut: 0, keys: [], '
                'seenLaunchers: LAYOUT.panels[0].widgets[0].config[0].keys.launchers })); }\n'
            )

        body = f"""
export PATH="{os.path.join(self.pkg, 'bin')}:$PATH"
# A. Pre-existing vim bindings: apply vim writes explicit empty TilingPresetOwned, clear preserves all 8!
bash "{cli_bin}" tiling-shortcuts apply vim
grep -qxF 'TilingPresetOwned=' "$XDG_CONFIG_HOME/plasmafusionrc"
bash "{cli_bin}" tiling-shortcuts clear

# B. Export shortcuts: Menu preserved, unknown Qt key and multi-chord omitted with stderr warnings.
bash "{cli_bin}" export "{exp_sc}" --no-layout --section shortcuts 2>"{exp_err}"

# C. Online style + accent + globalMenu/systemMeters + shortcut conflict preservation.
bash "{cli_bin}" import "{style_profile}" --section settings --section shortcuts
cp "{os.path.join(self.tmp, 'layout.json')}" "{os.path.join(self.tmp, 'layout-on.json')}"
bash "{cli_bin}" import "{topbar_off_profile}" --section settings

# D. Existing local pair under different ID: appPairs reuses existing ID and remaps dock launchers.
mkdir -p "$XDG_DATA_HOME/applications"
cat >"$XDG_DATA_HOME/applications/org.plasmafusion.pair-local777.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Dolphin · Konsole
X-PlasmaFusion-PairLeft=org.kde.dolphin.desktop
X-PlasmaFusion-PairRight=org.kde.konsole.desktop
X-PlasmaFusion-PairShare=0.5
DESKTOP
bash "{cli_bin}" import "{remap_profile}" --section app-pairs --section layout >"{remap_got}"
"""
        proc, layout_path, kga_path, calls_path = self._run_on_private_bus(layout, kga, body)
        self.assertEqual(proc.returncode, 0, f"STDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}")

        # Verify A: all 8 pre-existing user vim bindings survived apply + clear!
        with open(kga_path, encoding="utf-8") as f:
            kga_after = json.load(f)
        self.assertEqual(kga_after["components"]["kwin"]["Plasma Fusion: Tile Workspace"], [[0x12000020, 0, 0, 0]])
        self.assertEqual(kga_after["components"]["kwin"]["Plasma Fusion: Tile Focus Next"], [[0x1200004A, 0, 0, 0]])
        # Verify C (conflict): Overview kept Meta+A instead of losing it!
        self.assertEqual(kga_after["components"]["kwin"]["Overview"], [[0x10000041, 0, 0, 0]])

        # Verify B: Menu exported, unknown Qt key & multi-chord omitted with warning.
        with open(exp_sc, encoding="utf-8") as f:
            exp_doc = json.load(f)
        sc_map = {(s["component"], s["action"]): s["keys"] for s in exp_doc["shortcuts"]}
        self.assertEqual(sc_map[("kwin", "Plasma Fusion: Snap Left")], ["Meta+Menu"])
        self.assertNotIn(("kwin", "Plasma Fusion: Snap Right"), sc_map)
        self.assertNotIn(("kwin", "Plasma Fusion: Snap Up"), sc_map)
        with open(exp_err, encoding="utf-8") as f:
            err_text = f.read()
        self.assertIn("Plasma Fusion: Snap Right", err_text)
        self.assertIn("Plasma Fusion: Snap Up", err_text)

        # Verify C (style + accent ordering): plasma-apply-lookandfeel ran, and custom accent won after it.
        with open(tool_log, encoding="utf-8") as f:
            tlog = f.read()
        self.assertIn("lookandfeel --apply org.plasmafusion.light.desktop", tlog)
        self.assertIn("colorscheme --accent-color #123456", tlog)
        with open(os.path.join(self.tmp, "config", "kdeglobals"), encoding="utf-8") as f:
            kg_after = f.read()
        self.assertIn("LookAndFeelPackage=org.plasmafusion.light.desktop", kg_after)
        self.assertIn("AccentColor=18,52,86", kg_after)

        # Verify C (top bar widgets): appmenu and meters were added on top bar, then removed on off.
        with open(os.path.join(self.tmp, "layout-on.json"), encoding="utf-8") as f:
            lay_on = json.load(f)
        types_on = [w["type"] for w in lay_on["panels"][0]["widgets"]]
        self.assertEqual(types_on, [
            "org.plasmafusion.appname",
            "org.kde.plasma.appmenu",
            "org.plasmafusion.meters",
            "org.plasmafusion.quicksettings",
        ])
        with open(layout_path, encoding="utf-8") as f:
            lay_off = json.load(f)
        types_off = [w["type"] for w in lay_off["panels"][0]["widgets"]]
        self.assertEqual(types_off, ["org.plasmafusion.appname", "org.plasmafusion.quicksettings"])

        # Verify D: dock launcher pin was remapped from pair-src999 to pair-local777!
        with open(calls_path, encoding="utf-8") as f:
            self.assertIn("applications:org.plasmafusion.pair-local777.desktop", f.read())

    def test_online_multichord_tiling_large_snippets_and_layout_qs_sanitization(self):
        # 1. Seed Quick Settings widget with non-portable local keys + local snippets,
        #    and seed a multi-chord binding on a tiling action.
        layout = {
            "knownWidgetTypes": ["org.plasmafusion.quicksettings", "org.plasmafusion.dock"],
            "desktops": [{"id": 1, "widgets": []}],
            "panels": [
                {"id": 2, "location": "top", "opacity": "adaptive", "widgets": [
                    {"id": 4, "type": "org.plasmafusion.quicksettings", "config": {"General": {
                        "sharedRevision": "7",
                        "tileOrder": "wifi,vpn",
                        "lastVpnConnection": "local-corp-vpn",
                        "lockedA2dpDevices": "AA:BB:CC:DD",
                        "airplaneRestore": "wifi",
                        "clipboardSnippets": json.dumps([
                            {"id": "loc-1", "title": "Local", "tags": ["priv"], "body": "keep\u2028me\u2029safe"}
                        ], ensure_ascii=False),
                    }}},
                ]},
                {"id": 5, "location": "bottom", "opacity": "translucent", "widgets": [
                    {"id": 6, "type": "org.plasmafusion.dock", "config": {"General": {"magnify": "false"}}},
                ]},
            ],
        }
        kga_state = {
            "components": {
                "kwin": {
                    # Multi-chord binding: Ctrl+A, Ctrl+B on Tile Workspace.
                    "Plasma Fusion: Tile Workspace": [[0x04000041, 0x04000042, 0, 0]],
                    "Plasma Fusion: Tile Focus Left": [],
                    "Plasma Fusion: Tile Focus Right": [],
                    "Plasma Fusion: Tile Focus Up": [],
                    "Plasma Fusion: Tile Focus Down": [],
                    "Plasma Fusion: Tile Swap Left": [],
                    "Plasma Fusion: Tile Swap Right": [],
                    "Plasma Fusion: Tile Cycle Layout": [],
                    "Overview": [[0x10000057, 0, 0, 0]],  # Meta+W
                }
            }
        }
        # Stub export-layout.js to return the live panel with raw Quick Settings keys, and
        # stub import-layout.js to replace the panel with a fresh Quick Settings widget.
        lnf_layouts = os.path.join(
            self.pkg, "share", "plasma", "look-and-feel",
            "org.plasmafusion.dark.desktop", "contents", "layouts",
        )
        os.makedirs(lnf_layouts, exist_ok=True)
        with open(os.path.join(lnf_layouts, "export-layout.js"), "w", encoding="utf-8") as f:
            f.write(
                'var out = { version: 1, panels: [] };\n'
                'for (var i = 0; i < panels().length; i++) {\n'
                '  var p = panels()[i];\n'
                '  var ws = [];\n'
                '  for (var j = 0; j < p.widgets().length; j++) {\n'
                '    var w = p.widgets()[j];\n'
                '    w.currentConfigGroup = ["General"];\n'
                '    var keys = {};\n'
                '    var names = ["tileOrder", "lastVpnConnection", "lockedA2dpDevices", "airplaneRestore", "clipboardSnippets"];\n'
                '    for (var k = 0; k < names.length; k++) {\n'
                '      var kn = names[k]; var v = w.readConfig(kn, ""); if (v !== "") keys[kn] = v;\n'
                '    }\n'
                '    ws.push({ type: w.type, shortcut: "", config: [{ group: ["General"], keys: keys }] });\n'
                '  }\n'
                '  out.panels.push({ screen: 0, location: p.location, height: 30, floating: false, '
                'floatingApplets: false, lengthMode: "fill", alignment: "center", hiding: "none", '
                'opacity: "translucent", config: [], widgets: ws });\n'
                '}\n'
                'print(JSON.stringify(out));\n'
            )
        with open(os.path.join(lnf_layouts, "import-layout.js"), "w", encoding="utf-8") as f:
            f.write(
                'if (PHASE === "remove") { print(JSON.stringify({ removed: panels().length })); }\n'
                'else {\n'
                '  var p = panels()[0];\n'
                '  var w = p.widgets()[0];\n'
                '  w.currentConfigGroup = ["General"];\n'
                '  var incoming = LAYOUT.panels[0].widgets[0].config[0].keys;\n'
                '  w.writeConfig("tileOrder", incoming.tileOrder || "wifi");\n'
                '  w.writeConfig("lastVpnConnection", incoming.lastVpnConnection || "");\n'
                '  w.writeConfig("lockedA2dpDevices", incoming.lockedA2dpDevices || "");\n'
                '  w.writeConfig("airplaneRestore", incoming.airplaneRestore || "");\n'
                '  w.writeConfig("clipboardSnippets", incoming.clipboardSnippets || "");\n'
                '  var sc = LAYOUT.panels[0].widgets[0].shortcut || "";\n'
                '  var keys = sc ? [{ id: w.id, type: w.type, key: sc }] : [];\n'
                '  print(JSON.stringify({ panels: 1, widgets: 1, screens: screenCount, '
                'notInstalled: [], leftOut: 0, keys: keys }));\n'
                '}\n'
            )

        # Build a >150 KiB snippets import file + a dirty layout-only import file.
        big_snips = [
            {"id": f"on-{i}", "title": f"Online {i}", "tags": ["t"], "body": "y" * 1600}
            for i in range(100)
        ]
        big_prof = os.path.join(self.tmp, "online-big.json")
        with open(big_prof, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "snippets": big_snips}, f)

        dirty_layout_prof = os.path.join(self.tmp, "dirty-layout.json")
        with open(dirty_layout_prof, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "layout": {
                    "version": 1,
                    "panels": [{
                        "screen": 0, "location": "top", "height": 30, "floating": False,
                        "floatingApplets": False, "lengthMode": "fill", "alignment": "center",
                        "hiding": "none", "opacity": "translucent", "config": [],
                        "widgets": [{
                            "type": "org.plasmafusion.quicksettings",
                            "shortcut": "Meta+W",
                            "config": [{
                                "group": ["General"],
                                "keys": {
                                    "tileOrder": "wifi,bluetooth",
                                    "lastVpnConnection": "evil-foreign-vpn",
                                    "lockedA2dpDevices": "FF:FF:FF",
                                    "airplaneRestore": "bluetooth",
                                    "clipboardSnippets": '[{"id":"evil","title":"X","body":"bad"}]',
                                },
                            }],
                        }],
                    }],
                },
                "shortcuts": [
                    {"component": "kwin", "action": "Overview", "keys": ["Meta+O"]},
                ],
            }, f)

        cli_bin = os.path.join(self.pkg, "bin", "plasma-fusion")
        exported = os.path.join(self.tmp, "online-export.json")
        exported_after_solid = os.path.join(self.tmp, "online-after-solid.json")
        solid_off_prof = os.path.join(self.tmp, "solid-off.json")
        with open(solid_off_prof, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"solidTopBar": False}}, f)
        clear_multi_prof = os.path.join(self.tmp, "clear-multi.json")
        with open(clear_multi_prof, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "shortcuts": [{"component": "kwin", "action": "Plasma Fusion: Tile Workspace", "keys": []}],
            }, f)
        cfg_dir = os.path.join(self.tmp, "config")
        os.makedirs(cfg_dir, exist_ok=True)
        with open(os.path.join(cfg_dir, "plasmafusionrc"), "w", encoding="utf-8") as f:
            f.write("[Power]\nTier=critical\nLighterOnCritical=true\nUserDockMagnify=true\n[Dock]\nEveryScreen=true\n[TopBar]\nEveryScreen=true\n")
        with open(os.path.join(lnf_layouts, "ensure-topbars.js"), "w", encoding="utf-8") as f:
            f.write('print("post-layout-ensure: ok");\n')
        systemctl_log = os.path.join(self.tmp, "systemctl.log")
        fake_systemctl = os.path.join(self.pkg, "bin", "systemctl")
        with open(fake_systemctl, "w", encoding="utf-8") as f:
            f.write(f'#!/bin/sh\necho "$@" >> "{systemctl_log}"\n')
        os.chmod(fake_systemctl, 0o755)
        # D. Large >150 KiB snippets import succeeds online WITHOUT python3-gobject (pure-Python D-Bus socket)!
        no_gi_dir = os.path.join(self.tmp, "no-gi")
        os.makedirs(no_gi_dir, exist_ok=True)
        with open(os.path.join(no_gi_dir, "gi.py"), "w", encoding="utf-8") as f:
            f.write('raise ImportError("gi intentionally unavailable")\n')
        body = f"""
export PATH="{os.path.join(self.pkg, 'bin')}:$PATH"
# A. Multi-chord tiling shortcut is preserved as custom on apply vim & status!
bash "{cli_bin}" tiling-shortcuts apply vim
bash "{cli_bin}" tiling-shortcuts status
# B. Export strips non-portable QS keys/snippets from layout AND exports UserDockMagnify=true under critical power!
bash "{cli_bin}" export "{exported}"
# C. Layout+shortcuts import strips foreign QS keys, preserves local state, transfers Meta+W, and reconciles panels.
bash "{cli_bin}" import "{dirty_layout_prof}" --section layout --section shortcuts
# D. Large >150 KiB snippets import succeeds online without gi via direct Unix D-Bus socket!
PYTHONPATH="{no_gi_dir}" bash "{cli_bin}" import "{big_prof}" --section snippets
# E. Settings-only solidTopBar: false updates live top bar opacity to translucent and re-exports false!
bash "{cli_bin}" import "{solid_off_prof}" --section settings
bash "{cli_bin}" export "{exported_after_solid}" --no-layout
# F. Explicit keys: [] clears a multi-chord-only shortcut!
bash "{cli_bin}" import "{clear_multi_prof}" --section shortcuts
"""
        proc, layout_path, kga_path, calls_path = self._run_on_private_bus(layout, kga_state, body)
        self.assertEqual(proc.returncode, 0, proc.stdout + "\n" + proc.stderr)
        self.assertIn("[custom ] Plasma Fusion: Tile Workspace = <multi-chord/custom>", proc.stdout)
        with open(calls_path, encoding="utf-8") as f:
            self.assertIn("post-layout-ensure: ok", f.read())
        with open(systemctl_log, encoding="utf-8") as f:
            self.assertIn("--user try-restart plasma-fusion-powerfx.service", f.read())

        # Verify F: explicit keys: [] cleared the multi-chord binding and Overview moved to Meta+O!
        with open(kga_path, encoding="utf-8") as f:
            kga_after = json.load(f)
        self.assertEqual(kga_after["components"]["kwin"]["Plasma Fusion: Tile Workspace"], [])
        self.assertEqual(kga_after["components"]["kwin"]["Overview"], [[0x1000004F, 0, 0, 0]])

        # Verify B: exported layout stripped non-portable QS keys, exported UserDockMagnify=true,
        # iconSize default 3, AND preserved U+2028/U+2029 inside online snippet JSON!
        with open(exported, encoding="utf-8") as f:
            exp_doc = json.load(f)
        self.assertIs(exp_doc["settings"]["magnify"], True)
        self.assertEqual(exp_doc["settings"]["iconSize"], 3)
        self.assertEqual(exp_doc["snippets"][0]["body"], "keep\u2028me\u2029safe")
        qs_keys = exp_doc["layout"]["panels"][0]["widgets"][0]["config"][0]["keys"]
        for forbidden in ("lastVpnConnection", "lockedA2dpDevices", "airplaneRestore", "clipboardSnippets"):
            self.assertNotIn(forbidden, qs_keys)

        # Verify E: solidTopBar: false updated live top bar opacity and re-exported as false!
        with open(exported_after_solid, encoding="utf-8") as f:
            self.assertIs(json.load(f)["settings"]["solidTopBar"], False)

        # Verify C/D/E: local non-portable QS keys survived, >150 KiB snippets wrote, widget got Meta+W, and panel opacity is translucent!
        with open(layout_path, encoding="utf-8") as f:
            final_layout = json.load(f)
        self.assertEqual(final_layout["panels"][0].get("opacity"), "translucent")
        self.assertEqual(final_layout["panels"][0]["widgets"][0].get("shortcut"), "Meta+W")
        final_qs = final_layout["panels"][0]["widgets"][0]["config"]["General"]
        self.assertEqual(final_qs.get("lastVpnConnection"), "local-corp-vpn")
        self.assertEqual(final_qs.get("lockedA2dpDevices"), "AA:BB:CC:DD")
        self.assertEqual(final_qs.get("airplaneRestore"), "wifi")
        final_snips = json.loads(final_qs.get("clipboardSnippets", "[]"))
        self.assertEqual(len(final_snips), 100)

    def test_online_topbar_autohide_docksize_tablet_refresh_and_multiscreen_reconcile(self):
        layout = {
            "screens": 2,
            "knownWidgetTypes": [
                "org.plasmafusion.appname", "org.plasmafusion.livechips",
                "org.plasmafusion.quicksettings", "org.plasmafusion.dock",
            ],
            "desktops": [{"id": 1, "widgets": []}],
            "panels": [
                {"id": 2, "screen": 0, "location": "top", "hiding": "none", "opacity": "adaptive", "widgets": [
                    {"id": 3, "type": "org.plasmafusion.appname", "config": {}},
                    {"id": 7, "type": "org.plasmafusion.livechips", "config": {"General": {"alwaysShowIsland": "false"}}},
                    {"id": 4, "type": "org.plasmafusion.quicksettings", "config": {"General": {"sharedRevision": "1"}}},
                ]},
                {"id": 12, "screen": 1, "location": "top", "hiding": "none", "opacity": "adaptive", "widgets": [
                    {"id": 13, "type": "org.plasmafusion.appname", "config": {}},
                ]},
                {"id": 5, "screen": 0, "location": "bottom", "height": 60, "opacity": "translucent", "widgets": [
                    {"id": 6, "type": "org.plasmafusion.dock", "config": {"General": {"dockSize": "0", "magnify": "false"}}},
                ]},
                {"id": 15, "screen": 1, "location": "bottom", "height": 60, "opacity": "translucent",
                 "config": {"PlasmaFusion": {"everyScreenCopy": "true"}}, "widgets": [
                    {"id": 16, "type": "org.plasmafusion.dock",
                     "config": {"General": {"dockSize": "0"}, "PlasmaFusion": {"everyScreenCopy": "true"}}},
                ]},
            ],
        }
        kga_state = {"components": {"kwin": {"Plasma Fusion: Tablet Window Mode": []}}}

        # Seed stub ensure-topbars.js to verify everyScreen/everyDock true invokes it.
        lnf_layouts = os.path.join(
            self.pkg, "share", "plasma", "look-and-feel",
            "org.plasmafusion.dark.desktop", "contents", "layouts",
        )
        os.makedirs(lnf_layouts, exist_ok=True)
        with open(os.path.join(lnf_layouts, "ensure-topbars.js"), "w", encoding="utf-8") as f:
            f.write('print("ensure-topbars: ok");\n')

        cfg_dir = os.path.join(self.tmp, "config")
        os.makedirs(cfg_dir, exist_ok=True)
        with open(os.path.join(cfg_dir, "plasmafusionrc"), "w", encoding="utf-8") as f:
            f.write("[Power]\nTier=critical\nLighterOnCritical=true\nUserDockMagnify=true\n")

        imp1 = os.path.join(self.tmp, "imp-parity-1.json")
        with open(imp1, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "settings": {
                    "topBarAutoHide": True,
                    "alwaysShowIsland": True,
                    "dockSize": 2,
                    "tabletApps": 1,
                    "tabletDock": 1,
                    "everyScreen": False,
                    "everyDock": False,
                    "magnify": False,
                },
            }, f)
        imp2 = os.path.join(self.tmp, "imp-parity-2.json")
        with open(imp2, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "settings": {"everyScreen": True, "everyDock": True},
            }, f)

        cli_bin = os.path.join(self.pkg, "bin", "plasma-fusion")
        exp1 = os.path.join(self.tmp, "exp-parity-1.json")
        body = f"""
bash "{cli_bin}" import "{imp1}" --section settings
bash "{cli_bin}" export "{exp1}" --no-layout
bash "{cli_bin}" import "{imp2}" --section settings
"""
        proc, layout_path, _kga_path, calls_path = self._run_on_private_bus(layout, kga_state, body)
        self.assertEqual(proc.returncode, 0, proc.stdout + "\n" + proc.stderr)

        with open(exp1, encoding="utf-8") as f:
            s1 = json.load(f)["settings"]
        self.assertIs(s1["topBarAutoHide"], True)
        self.assertIs(s1["alwaysShowIsland"], True)
        self.assertEqual(s1["dockSize"], 2)
        self.assertIs(s1["magnify"], False)

        with open(layout_path, encoding="utf-8") as f:
            lay = json.load(f)
        # Secondary top bar (id 12) and secondary dock (id 15) were removed on everyScreen/everyDock false.
        panel_ids = [p["id"] for p in lay["panels"]]
        self.assertEqual(panel_ids, [2, 5])
        self.assertEqual(lay["panels"][0]["hiding"], "autohide")
        self.assertEqual(lay["panels"][0]["widgets"][1]["config"]["General"]["alwaysShowIsland"], "true")
        self.assertEqual(lay["panels"][1]["height"], 78)
        self.assertEqual(lay["panels"][1]["widgets"][0]["config"]["General"]["dockSize"], "2")

        with open(os.path.join(cfg_dir, "plasmafusionrc"), encoding="utf-8") as f:
            pf_text = f.read()
        self.assertIn("UserDockMagnify=false", pf_text)
        self.assertIn("PageDockMagnify=false", pf_text)

        with open(calls_path, encoding="utf-8") as f:
            calls = f.read()
        self.assertIn("kglobalaccel invokeShortcut kwin Plasma Fusion: Tablet Window Mode", calls)
        self.assertIn("ensure-topbars: ok", calls)

    def test_always_show_island_counts_skipped_when_no_livechips_or_eval_fails(self):
        # Offline import with no org.plasmafusion.livechips applet increments skipped count.
        cfg_dir = os.path.join(self.tmp, "config-no-lc")
        os.makedirs(cfg_dir, exist_ok=True)
        with open(os.path.join(cfg_dir, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write("[Containments][2][Applets][10]\nplugin=org.plasmafusion.quicksettings\n")
        env = _base_env(self.tmp, self.pkg, bus_addr=None)
        env["XDG_CONFIG_HOME"] = cfg_dir
        prof = os.path.join(self.tmp, "only-island.json")
        with open(prof, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"alwaysShowIsland": True}}, f)
        cli_bin = os.path.join(self.pkg, "bin", "plasma-fusion")
        res = subprocess.run(
            ["bash", cli_bin, "import", prof, "--section", "settings"],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(res.returncode, 0, res.stdout + "\n" + res.stderr)
        self.assertIn("0 value(s) applied", res.stdout)
        self.assertIn("no Live Chips widget", res.stdout)

        # Online import when running panels contain no Live Chips widget also increments skipped count.
        layout = {
            "desktops": [{"id": 1, "type": "org.kde.plasma.folder", "config": {"General": {}}}],
            "panels": [
                {
                    "id": 2,
                    "location": "top",
                    "height": 34,
                    "hiding": "none",
                    "widgets": [{"id": 10, "type": "org.plasmafusion.quicksettings", "config": {"General": {}}}],
                }
            ],
        }
        body = f'bash "{cli_bin}" import "{prof}" --section settings\n'
        proc, _lp, _kp, _cp = self._run_on_private_bus(layout, {}, body)
        self.assertEqual(proc.returncode, 0, proc.stdout + "\n" + proc.stderr)
        self.assertIn("0 value(s) applied", proc.stdout)
        self.assertIn("no Live Chips widget on running panels", proc.stdout)


class WorkspaceSetsPortabilityTest(unittest.TestCase):
    def setUp(self):
        import importlib.util
        spec = importlib.util.spec_from_file_location("pf_profile_io_ws", PROFILE_IO)
        assert spec is not None and spec.loader is not None
        self.mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.mod)
        self.tmp = tempfile.mkdtemp(prefix="pf-ws-profile-io-")
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.cfg = os.path.join(self.tmp, "config")
        self.data = os.path.join(self.tmp, "data")
        self.home = os.path.join(self.tmp, "home")
        os.makedirs(self.cfg, exist_ok=True)
        os.makedirs(self.data, exist_ok=True)
        os.makedirs(os.path.join(self.home, ".local", "libexec", "plasma-fusion"), exist_ok=True)
        self.helper = os.path.join(self.home, ".local", "libexec", "plasma-fusion", "plasma-fusion-workspace-set")
        with open(self.helper, "w", encoding="utf-8") as f:
            f.write("#!/bin/sh\nexit 0\n")
        os.chmod(self.helper, 0o755)

    def _sample_set(self, set_id="coding", name="Coding Studio", desktop_entry=True):
        return {
            "id": set_id,
            "name": name,
            "desktopEntry": desktop_entry,
            "apps": [
                {"desktopId": "org.kde.konsole.desktop", "desktop": 1, "screen": "DP-1", "x": 0.0, "y": 0.0, "width": 0.3333, "height": 1.0},
                {"desktopId": "org.kde.kate.desktop", "desktop": 1, "screen": "DP-1", "x": 0.3333, "y": 0.0, "width": 0.3334, "height": 1.0},
                {"desktopId": "org.mozilla.firefox.desktop", "desktop": 2, "screen": "", "x": 0.6667, "y": 0.0, "width": 0.3333, "height": 1.0},
            ],
        }

    def test_section_aliases_and_internal_shortcuts_excluded(self):
        self.assertIn("workspaceSets", self.mod.ALL_SECTIONS)
        for alias in ("workspace-sets", "workspacesets", "workspaceSets"):
            self.assertEqual(self.mod.parse_sections_arg([alias]), ["workspaceSets"])
        for internal in ("Plasma Fusion: Apply Workspace Set", "Plasma Fusion: Capture Workspace Set"):
            self.assertNotIn(("kwin", internal), self.mod.MANAGED_SHORTCUT_SET)
            with self.assertRaises(ValueError):
                self.mod.validate_shortcuts([{"component": "kwin", "action": internal, "keys": ["Meta+W"]}])

    def test_validate_workspace_sets_accepts_sanitized_and_rejects_invalid(self):
        good = self._sample_set(name="Coding\u202e\x07 Studio")
        good["apps"][0]["screen"] = "DP-1\u202e\x07"
        out = self.mod.validate_workspace_sets([good])
        self.assertEqual(len(out), 1)
        self.assertEqual(out[0]["name"], "Coding Studio")
        self.assertEqual(out[0]["apps"][0]["screen"], "DP-1")

        # Profile with only workspaceSets is valid in v2.
        v2_only = self.mod.parse_and_validate_profile(json.dumps({
            "format": "plasma-fusion-settings",
            "version": 2,
            "workspaceSets": [self._sample_set()],
        }).encode("utf-8"))
        self.assertEqual(len(v2_only["workspaceSets"]), 1)

        base = self._sample_set()
        bad_cases = [
            "not-a-list",
            [self._sample_set(set_id=f"set-{i}") for i in range(33)],
            [base, base],
            [{**base, "id": "../evil"}],
            [{**base, "id": "Upper"}],
            [{**base, "name": "\x00\u202e"}],
            [{**base, "name": "x" * 81}],
            [{**base, "name": "bad\ud800name"}],
            [{**base, "desktopEntry": "yes"}],
            [{**base, "Exec": "sh -c id"}],
            [{**base, "apps": []}],
            [{**base, "apps": [base["apps"][0]] * 13}],
            [{**base, "apps": [{**base["apps"][0], "desktopId": "../evil.desktop"}]}],
            [{**base, "apps": [{**base["apps"][0], "Exec": "id"}]}],
            [{**base, "apps": [{**base["apps"][0], "desktop": 0}]}],
            [{**base, "apps": [{**base["apps"][0], "desktop": 26}]}],
            [{**base, "apps": [{**base["apps"][0], "desktop": True}]}],
            [{**base, "apps": [{**base["apps"][0], "screen": "s" * 65}]}],
            [{**base, "apps": [{**base["apps"][0], "screen": "DP-\udc00"}]}],
            [{**base, "apps": [{**base["apps"][0], "x": 0.7, "width": 0.5}]}],
            [{**base, "apps": [{**base["apps"][0], "width": 0.04}]}],
        ]
        for bad in bad_cases:
            with self.assertRaises(ValueError, msg=f"must reject {bad!r}"):
                self.mod.validate_workspace_sets(bad)

    def test_export_import_roundtrip_dry_run_and_symlink_refusal(self):
        from unittest import mock
        env_patch = {"HOME": self.home, "XDG_CONFIG_HOME": self.cfg, "XDG_DATA_HOME": self.data}
        store = os.path.join(self.cfg, "plasmafusion-workspacesets.json")
        apps_dir = os.path.join(self.data, "applications")
        os.makedirs(apps_dir, exist_ok=True)
        pair_file = os.path.join(apps_dir, "org.plasmafusion.pair-keep123.desktop")
        with open(pair_file, "w", encoding="utf-8") as f:
            f.write("[Desktop Entry]\nType=Application\nName=Pair\n")

        with mock.patch.dict(os.environ, env_patch, clear=False):
            # Missing store exports empty list cleanly.
            self.assertEqual(self.mod.export_workspace_sets(), [])

            # Write source store and export via CLI --section workspace-sets.
            src_set = self._sample_set()
            with open(store, "w", encoding="utf-8") as f:
                json.dump({"version": 1, "sets": [src_set]}, f)
            exported_path = os.path.join(self.tmp, "ws-profile.json")
            rc = self.mod.cmd_export([exported_path, "--section", "workspace-sets", "--no-layout"])
            self.assertEqual(rc, 0)
            with open(exported_path, encoding="utf-8") as f:
                exported_doc = json.load(f)
            self.assertEqual(exported_doc["workspaceSets"], [src_set])

            # Dry-run import on clean config writes nothing.
            os.unlink(store)
            rc_dry = self.mod.cmd_import([exported_path, "--dry-run", "--section", "workspace-sets"])
            self.assertEqual(rc_dry, 0)
            self.assertFalse(os.path.exists(store))

            # Real import writes 0600 store and desktop entry without touching App Pairs.
            rc_imp = self.mod.cmd_import([exported_path, "--section", "workspace-sets"])
            self.assertEqual(rc_imp, 0)
            self.assertTrue(os.path.isfile(store))
            self.assertEqual(stat.S_IMODE(os.stat(store).st_mode), 0o600)
            with open(store, encoding="utf-8") as f:
                reloaded = json.load(f)
            self.assertEqual(reloaded, {"version": 1, "sets": [src_set]})
            ws_desktop = os.path.join(apps_dir, "org.plasmafusion.workspaceset-coding.desktop")
            self.assertTrue(os.path.isfile(ws_desktop))
            with open(ws_desktop, encoding="utf-8") as f:
                de_text = f.read()
            self.assertIn(f'Exec="{self.helper}" open coding\n', de_text)
            self.assertTrue(os.path.isfile(pair_file), "App Pair file untouched")

            # Literal backslash sequences in Name= are escaped per Desktop Entry Spec 1.2.
            esc_set = dict(src_set, id="esc-coding", name=r"Dev\tLab")
            self.mod.import_workspace_sets([esc_set], dry_run=False)
            esc_desktop = os.path.join(apps_dir, "org.plasmafusion.workspaceset-esc-coding.desktop")
            with open(esc_desktop, encoding="utf-8") as f:
                self.assertIn("Name=Dev\\\\tLab\n", f.read())

            # Symlink store refused on export and import.
            os.unlink(store)
            decoy = os.path.join(self.tmp, "decoy.json")
            with open(decoy, "w", encoding="utf-8") as f:
                f.write('{"version":1,"sets":[]}\n')
            os.symlink(decoy, store)
            with self.assertRaises(ValueError):
                self.mod.export_workspace_sets()
            with self.assertRaises(ValueError):
                self.mod.import_workspace_sets([src_set], dry_run=False)
            os.unlink(store)

            # Dry-run enforces 1 MiB merged store limit without creating store or lock files.
            lock_path = os.path.join(self.cfg, "plasmafusion-workspacesets.lock")
            if os.path.exists(lock_path):
                os.unlink(lock_path)
            huge_set = self._sample_set(set_id="huge", desktop_entry=False)
            huge_set["apps"] = [
                {
                    "desktopId": ("a" * (1024 * 1024)) + ".desktop",
                    "desktop": 1,
                    "screen": "",
                    "x": 0.0,
                    "y": 0.0,
                    "width": 1.0,
                    "height": 1.0,
                }
            ]
            with self.assertRaisesRegex(ValueError, "1 MiB"):
                self.mod.import_workspace_sets([huge_set], dry_run=True)
            self.assertFalse(os.path.exists(store))
            self.assertFalse(os.path.exists(lock_path))

            # Store read-merge-write is serialized via plasmafusion-workspacesets.lock.
            import fcntl
            import threading
            import time

            set_a = self._sample_set(set_id="set-a", name="Set A", desktop_entry=False)
            set_b = self._sample_set(set_id="set-b", name="Set B", desktop_entry=False)
            set_c = self._sample_set(set_id="set-c", name="Set C", desktop_entry=False)
            with open(store, "w", encoding="utf-8") as f:
                json.dump({"version": 1, "sets": [set_a]}, f)
            lock_fd = os.open(lock_path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
            fcntl.flock(lock_fd, fcntl.LOCK_EX)
            err_box = []

            def run_import():
                try:
                    self.mod.import_workspace_sets([set_b], dry_run=False)
                except Exception as exc:  # pragma: no cover
                    err_box.append(exc)

            worker = threading.Thread(target=run_import)
            worker.start()
            time.sleep(0.12)
            # While lock is held, concurrent writer saves set_c; import must wait and merge both.
            self.assertTrue(worker.is_alive(), "import_workspace_sets must wait for store lock")
            with open(store, "w", encoding="utf-8") as f:
                json.dump({"version": 1, "sets": [set_a, set_c]}, f)
            fcntl.flock(lock_fd, fcntl.LOCK_UN)
            os.close(lock_fd)
            worker.join(timeout=5.0)
            self.assertFalse(worker.is_alive())
            self.assertEqual(err_box, [])
            with open(store, encoding="utf-8") as f:
                merged_ids = [s["id"] for s in json.load(f)["sets"]]
            self.assertEqual(sorted(merged_ids), ["set-a", "set-b", "set-c"])

            # Symlink store lock file is refused cleanly.
            os.unlink(lock_path)
            os.symlink(decoy, lock_path)
            with self.assertRaisesRegex(ValueError, "symbolic link"):
                self.mod.import_workspace_sets([set_b], dry_run=False)
            os.unlink(lock_path)

            # Store lock stays held through desktop-entry synchronization so an overlapping
            # save or remove cannot interleave between JSON store commit and .desktop updates.
            lock_held_at_helper = []
            real_find_helper = self.mod.find_helper

            def probing_find_helper(name):
                probe_fd = os.open(lock_path, os.O_RDWR | os.O_NOFOLLOW)
                try:
                    try:
                        fcntl.flock(probe_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                        fcntl.flock(probe_fd, fcntl.LOCK_UN)
                        lock_held_at_helper.append(False)
                    except BlockingIOError:
                        lock_held_at_helper.append(True)
                finally:
                    os.close(probe_fd)
                return real_find_helper(name)

            set_sync = self._sample_set(set_id="set-sync", name="Set Sync", desktop_entry=True)
            with mock.patch.object(self.mod, "find_helper", side_effect=probing_find_helper):
                self.mod.import_workspace_sets([set_sync], dry_run=False)
            self.assertEqual(lock_held_at_helper, [True], "store lock must remain held during desktop-entry sync")
            probe_fd = os.open(lock_path, os.O_RDWR | os.O_NOFOLLOW)
            try:
                fcntl.flock(probe_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                fcntl.flock(probe_fd, fcntl.LOCK_UN)
            finally:
                os.close(probe_fd)


class TilingTuningAndDesktopLayoutsProfileTest(unittest.TestCase):
    """Profile v2 parity for ActiveWindowBorder, tiling tuning keys, desktopLayouts, and P1 shortcuts."""

    def setUp(self):
        import importlib.util
        spec = importlib.util.spec_from_file_location("pf_profile_io_tiling", PROFILE_IO)
        assert spec is not None and spec.loader is not None
        self.mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.mod)
        self.tmp = tempfile.mkdtemp(prefix="pf-tiling-prof-test-")
        self.pkg = _build_fake_pkg(self.tmp)
        self.env = _base_env(self.tmp, self.pkg)

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_tiling_preset_specs_19_actions_zero_collision_and_allowlisted(self):
        self.assertEqual(len(self.mod.TILING_PRESET_SPECS), 19)
        vim_codes = {}
        arrow_codes = {}
        for action, vim_key, arrow_key in self.mod.TILING_PRESET_SPECS:
            self.assertIn(("kwin", action), self.mod.MANAGED_SHORTCUT_SET)
            vc = self.mod.parse_key_sequence(vim_key)
            ac = self.mod.parse_key_sequence(arrow_key)
            self.assertIsNotNone(vc, f"invalid vim key {vim_key!r} for {action}")
            self.assertIsNotNone(ac, f"invalid arrows key {arrow_key!r} for {action}")
            self.assertNotIn(vc, vim_codes, f"duplicate vim key {vim_key!r}")
            self.assertNotIn(ac, arrow_codes, f"duplicate arrows key {arrow_key!r}")
            vim_codes[vc] = action
            arrow_codes[ac] = action
        # Vim and Arrow presets must stay disjoint so switching presets never self-conflicts.
        self.assertEqual(set(vim_codes).intersection(arrow_codes), set())
        # Neither preset may collide with stock Plasma KDE Keyboard Layout Switcher defaults
        # (Meta+Alt+K / Meta+Alt+L), Snap Layouts (Meta+Z), or Plasma Fusion scratchpad/sticky defaults (Meta+Alt+G/H/P).
        reserved = {
            self.mod.parse_key_sequence(k): k
            for k in ("Meta+Z", "Meta+Alt+K", "Meta+Alt+L", "Meta+Alt+G", "Meta+Alt+H", "Meta+Alt+P")
        }
        for code, key_str in reserved.items():
            self.assertNotIn(code, vim_codes, f"vim preset collides with reserved {key_str}")
            self.assertNotIn(code, arrow_codes, f"arrows preset collides with reserved {key_str}")
        for expected_action in (
            "Plasma Fusion: Use Columns Layout",
            "Plasma Fusion: Toggle Window Floating",
            "Plasma Fusion: Toggle Tile Zoom",
            "Plasma Fusion: Tile Focus Left",
            "Plasma Fusion: Tile Focus Down",
            "Plasma Fusion: Tile Focus Up",
            "Plasma Fusion: Tile Focus Right",
            "Plasma Fusion: Tile Swap Left",
            "Plasma Fusion: Tile Swap Down",
            "Plasma Fusion: Tile Swap Up",
            "Plasma Fusion: Tile Swap Right",
        ):
            self.assertIn(expected_action, self.mod.TILING_ACTION_NAMES)
        by_action = {act: (v, a) for act, v, a in self.mod.TILING_PRESET_SPECS}
        self.assertEqual(by_action["Plasma Fusion: Use Columns Layout"], ("Meta+Shift+C", "Meta+Alt+C"))
        self.assertEqual(by_action["Plasma Fusion: Toggle Tile Zoom"], ("Meta+Shift+Z", "Meta+Alt+Z"))

    def test_section_aliases_and_validate_desktop_layouts(self):
        self.assertIn("desktopLayouts", self.mod.ALL_SECTIONS)
        for alias in ("desktop-layouts", "desktoplayouts", "desktopLayouts"):
            self.assertEqual(self.mod.parse_sections_arg([alias]), ["desktopLayouts"])
        valid_dl = self.mod.validate_desktop_layouts({
            "c760cb08-1234-5678-9abc-def012345678": "dwindle",
            "818667f1-f0c2-4034-9987-ff9906543d47": "master-stack",
            "a2b3c4d5-1111-4222-8333-445566778899": "columns",
            "12": "floating",
        })
        self.assertEqual(valid_dl["12"], "floating")
        self.assertEqual(valid_dl["a2b3c4d5-1111-4222-8333-445566778899"], "columns")
        # v2 profile with only desktopLayouts is valid.
        parsed = self.mod.parse_and_validate_profile(json.dumps({
            "format": "plasma-fusion-settings",
            "version": 2,
            "desktopLayouts": valid_dl,
        }).encode("utf-8"))
        self.assertEqual(parsed["desktopLayouts"], valid_dl)

        for bad in (
            ["dwindle"],
            {"": "dwindle"},
            {"../evil": "dwindle"},
            {"desk=evil": "dwindle"},
            {"desk\n[Evil]": "dwindle"},
            {"desk-1": "spiral"},
            {"desk-1": 1},
            {f"desk-{i}": "dwindle" for i in range(65)},
        ):
            with self.assertRaises(ValueError, msg=f"expected rejection for {bad!r}"):
                self.mod.validate_desktop_layouts(bad)

    def test_tiling_tuning_active_border_and_desktop_layouts_roundtrip(self):
        # Defaults on clean HOME.
        default_out = os.path.join(self.tmp, "defaults.json")
        r = _run_cli(self.pkg, self.env, "export", default_out, "--no-layout")
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(default_out, encoding="utf-8") as f:
            defaults_doc = json.load(f)
        s = defaults_doc["settings"]
        self.assertIs(s["activeWindowBorder"], False)
        self.assertEqual(s["tilingGap"], 8)
        self.assertEqual(s["tilingMasterFraction"], 50)
        self.assertIs(s["tilingSmartGaps"], False)
        self.assertIs(s["tilingLayoutOsd"], True)
        self.assertEqual(s["tilingDefaultLayout"], "floating")
        self.assertEqual(s["tilingAutoFloatApps"], "")
        self.assertEqual(defaults_doc["desktopLayouts"], {})

        # Configure non-default values (including extended main.xml bounds 48 px and 0.25), desktopLayouts, and P1/P2 shortcuts.
        cfg = self.env["XDG_CONFIG_HOME"]
        with open(os.path.join(cfg, "plasmafusionrc"), "w", encoding="utf-8") as f:
            f.write("[Decoration]\nActiveWindowBorder=true\n")
        with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Script-plasmafusion-placement]\n"
                "StackGap=48\n"
                "MasterFraction=0.25\n"
                "SmartGaps=true\n"
                "LayoutSwitchOsd=false\n"
                "DefaultWorkspaceLayout=columns\n"
                "AutoFloatApps=kcalc, , org.kde.spectacle, KCalc\n"
            )
        with open(os.path.join(cfg, "plasmafusion-layouts.ini"), "w", encoding="utf-8") as f:
            f.write(
                "[DesktopLayouts]\n"
                "c760cb08-1234-5678-9abc-def012345678=dwindle\n"
                "818667f1-f0c2-4034-9987-ff9906543d47=master-stack\n"
                "a2b3c4d5-1111-4222-8333-445566778899=columns\n"
            )
        with open(os.path.join(cfg, "kglobalshortcutsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[kwin]\n"
                "Plasma Fusion: Use Columns Layout=Meta+Shift+C,none,Use Columns Layout\n"
                "Plasma Fusion: Toggle Window Floating=Meta+Shift+F,none,Toggle Window Floating\n"
                "Plasma Fusion: Toggle Tile Zoom=Meta+Shift+Z,none,Toggle Tile Zoom\n"
                "Plasma Fusion: Tile Focus Left=Ctrl+Meta+H,none,Tile Focus Left\n"
                "Plasma Fusion: Tile Swap Right=Ctrl+Meta+Shift+L,none,Tile Swap Right\n"
            )

        exported = os.path.join(self.tmp, "exported.json")
        r = _run_cli(self.pkg, self.env, "export", exported, "--no-layout")
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(exported, encoding="utf-8") as f:
            doc = json.load(f)
        self.assertIs(doc["settings"]["activeWindowBorder"], True)
        self.assertEqual(doc["settings"]["tilingGap"], 48)
        self.assertEqual(doc["settings"]["tilingMasterFraction"], 25)
        self.assertIs(doc["settings"]["tilingSmartGaps"], True)
        self.assertIs(doc["settings"]["tilingLayoutOsd"], False)
        self.assertEqual(doc["settings"]["tilingDefaultLayout"], "columns")
        self.assertEqual(doc["settings"]["tilingAutoFloatApps"], "kcalc, org.kde.spectacle")
        self.assertEqual(
            doc["desktopLayouts"],
            {
                "c760cb08-1234-5678-9abc-def012345678": "dwindle",
                "818667f1-f0c2-4034-9987-ff9906543d47": "master-stack",
                "a2b3c4d5-1111-4222-8333-445566778899": "columns",
            },
        )
        sc_map = {(e["component"], e["action"]): e["keys"] for e in doc["shortcuts"]}
        self.assertEqual(sc_map[("kwin", "Plasma Fusion: Use Columns Layout")], ["Meta+Shift+C"])
        self.assertEqual(sc_map[("kwin", "Plasma Fusion: Toggle Window Floating")], ["Meta+Shift+F"])
        self.assertEqual(sc_map[("kwin", "Plasma Fusion: Toggle Tile Zoom")], ["Meta+Shift+Z"])
        self.assertEqual(sc_map[("kwin", "Plasma Fusion: Tile Focus Left")], ["Meta+Ctrl+H"])
        self.assertEqual(sc_map[("kwin", "Plasma Fusion: Tile Swap Right")], ["Meta+Ctrl+Shift+L"])

        # Import into fresh destination HOME with an existing local desktop layout to verify merge + dry-run.
        dst_tmp = tempfile.mkdtemp(prefix="pf-tiling-prof-dst-")
        self.addCleanup(lambda: shutil.rmtree(dst_tmp, ignore_errors=True))
        dst_env = _base_env(dst_tmp, self.pkg)
        dst_cfg = dst_env["XDG_CONFIG_HOME"]
        with open(os.path.join(dst_cfg, "plasmafusion-layouts.ini"), "w", encoding="utf-8") as f:
            f.write("[DesktopLayouts]\nlocal-only=floating\n")

        r_dry = _run_cli(self.pkg, dst_env, "import", exported, "--dry-run")
        self.assertEqual(r_dry.returncode, 0, r_dry.stderr.decode("utf-8", errors="replace"))
        self.assertIn("[dry-run] desktopLayouts: 3 layout(s) would write", r_dry.stdout.decode("utf-8"))
        self.assertFalse(os.path.exists(os.path.join(dst_cfg, "kwinrc")))

        r_imp = _run_cli(self.pkg, dst_env, "import", exported)
        self.assertEqual(r_imp.returncode, 0, r_imp.stderr.decode("utf-8", errors="replace"))
        with open(os.path.join(dst_cfg, "plasmafusionrc"), encoding="utf-8") as f:
            self.assertIn("ActiveWindowBorder=true", f.read())
        with open(os.path.join(dst_cfg, "kwinrc"), encoding="utf-8") as f:
            kwin_text = f.read()
        self.assertIn("StackGap=48", kwin_text)
        self.assertIn("MasterFraction=0.25", kwin_text)
        self.assertIn("SmartGaps=true", kwin_text)
        self.assertIn("LayoutSwitchOsd=false", kwin_text)
        self.assertIn("DefaultWorkspaceLayout=columns", kwin_text)
        self.assertIn("AutoFloatApps=kcalc, org.kde.spectacle", kwin_text)
        dl_path = os.path.join(dst_cfg, "plasmafusion-layouts.ini")
        self.assertEqual(stat.S_IMODE(os.stat(dl_path).st_mode), 0o600)
        with open(dl_path, encoding="utf-8") as f:
            dl_text = f.read()
        self.assertIn("local-only=floating", dl_text)
        self.assertIn("c760cb08-1234-5678-9abc-def012345678=dwindle", dl_text)
        self.assertIn("818667f1-f0c2-4034-9987-ff9906543d47=master-stack", dl_text)
        self.assertIn("a2b3c4d5-1111-4222-8333-445566778899=columns", dl_text)

        # Invalid settings values are ignored without altering existing config; empty AutoFloatApps deletes the key.
        bad_vals = os.path.join(dst_tmp, "bad-vals.json")
        with open(bad_vals, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "settings": {
                    "activeWindowBorder": "yes",
                    "tilingGap": 49,
                    "tilingMasterFraction": 24,
                    "tilingSmartGaps": 1,
                    "tilingLayoutOsd": "yes",
                    "tilingDefaultLayout": "spiral",
                    "tilingAutoFloatApps": "bad\n[Evil]",
                },
            }, f)
        r_bad = _run_cli(self.pkg, dst_env, "import", bad_vals)
        self.assertEqual(r_bad.returncode, 0, r_bad.stderr.decode("utf-8", errors="replace"))
        self.assertIn("7 ignored", r_bad.stdout.decode("utf-8"))
        with open(os.path.join(dst_cfg, "kwinrc"), encoding="utf-8") as f:
            kwin_after = f.read()
        self.assertIn("StackGap=48", kwin_after)
        self.assertIn("LayoutSwitchOsd=false", kwin_after)
        self.assertIn("AutoFloatApps=kcalc, org.kde.spectacle", kwin_after)

        # Backward compatibility: v2 profile without any of these fields leaves them untouched.
        compat_file = os.path.join(dst_tmp, "compat.json")
        with open(compat_file, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"hotCorner": False}}, f)
        r_compat = _run_cli(self.pkg, dst_env, "import", compat_file)
        self.assertEqual(r_compat.returncode, 0, r_compat.stderr)
        with open(os.path.join(dst_cfg, "kwinrc"), encoding="utf-8") as f:
            kwin_compat = f.read()
        self.assertIn("DefaultWorkspaceLayout=columns", kwin_compat)
        self.assertIn("LayoutSwitchOsd=false", kwin_compat)

        # Clearing AutoFloatApps removes the entry cleanly.
        clear_af = os.path.join(dst_tmp, "clear-af.json")
        with open(clear_af, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"tilingAutoFloatApps": ""}}, f)
        r_clear = _run_cli(self.pkg, dst_env, "import", clear_af)
        self.assertEqual(r_clear.returncode, 0, r_clear.stderr)
        with open(os.path.join(dst_cfg, "kwinrc"), encoding="utf-8") as f:
            self.assertNotIn("AutoFloatApps=", f.read())

        # Boundary: 64 distinct 31-char comma-joined IDs (raw 2047, normalized 2110 > 2048) must be
        # rejected, while an exact 2048-char normalized list imports and re-exports intact.
        over_af = ",".join(f"app{i:02d}_" + "x" * 25 for i in range(64))
        self.assertEqual(len(over_af), 2047)
        exact_af = ",".join(f"app{i:02d}_" + "x" * (25 if i < 2 else 24) for i in range(64))
        exact_norm = ", ".join(f"app{i:02d}_" + "x" * (25 if i < 2 else 24) for i in range(64))
        self.assertEqual(len(exact_norm), 2048)

        over_file = os.path.join(dst_tmp, "over-af.json")
        with open(over_file, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"tilingAutoFloatApps": over_af}}, f)
        r_over = _run_cli(self.pkg, dst_env, "import", over_file)
        self.assertEqual(r_over.returncode, 0, r_over.stderr)
        self.assertIn("1 ignored", r_over.stdout.decode("utf-8"))
        with open(os.path.join(dst_cfg, "kwinrc"), encoding="utf-8") as f:
            self.assertNotIn("AutoFloatApps=", f.read())

        exact_file = os.path.join(dst_tmp, "exact-af.json")
        with open(exact_file, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"tilingAutoFloatApps": exact_af}}, f)
        r_exact = _run_cli(self.pkg, dst_env, "import", exact_file)
        self.assertEqual(r_exact.returncode, 0, r_exact.stderr)
        r_reexp = _run_cli(self.pkg, dst_env, "export", "--no-layout")
        self.assertEqual(r_reexp.returncode, 0, r_reexp.stderr)
        self.assertEqual(json.loads(r_reexp.stdout.decode("utf-8"))["settings"]["tilingAutoFloatApps"], exact_norm)

        # Symlink plasmafusion-layouts.ini is refused on both export and import.
        decoy = os.path.join(dst_tmp, "decoy.ini")
        with open(decoy, "w", encoding="utf-8") as f:
            f.write("[DesktopLayouts]\nd=dwindle\n")
        os.unlink(dl_path)
        os.symlink(decoy, dl_path)
        r_sym_exp = _run_cli(self.pkg, dst_env, "export", "--section", "desktop-layouts")
        self.assertNotEqual(r_sym_exp.returncode, 0)
        r_sym_imp = _run_cli(self.pkg, dst_env, "import", exported, "--section", "desktop-layouts")
        self.assertNotEqual(r_sym_imp.returncode, 0)

    def test_shadow_csd_export_import_and_capability_gate(self):
        sc_chr = "50467368-6164-4f77-8001-6368726f6d69"
        sc_stm = "50467368-6164-4f77-8002-737465616d63"
        cfg = self.env["XDG_CONFIG_HOME"]

        # Default export reports shadowCsd=False.
        r0 = _run_cli(self.pkg, self.env, "export", "--no-layout")
        self.assertEqual(r0.returncode, 0, r0.stderr)
        self.assertIs(json.loads(r0.stdout.decode("utf-8"))["settings"]["shadowCsd"], False)

        # With ShadowCsd=true, export reports shadowCsd=True.
        with open(os.path.join(cfg, "plasmafusionrc"), "w", encoding="utf-8") as f:
            f.write("[Decoration]\nShadowCsd=true\n")
        with open(os.path.join(cfg, "kwinrc"), "w", encoding="utf-8") as f:
            f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\ntheme=\n")
        exported = os.path.join(self.tmp, "shadow-profile.json")
        r1 = _run_cli(self.pkg, self.env, "export", exported, "--no-layout")
        self.assertEqual(r1.returncode, 0, r1.stderr)
        with open(exported, encoding="utf-8") as f:
            doc = json.load(f)
        self.assertIs(doc["settings"]["shadowCsd"], True)

        # Build isolated fake bins (kwin_wayland + qtplugininfo6) and fake decoration plugin.
        def make_env(tag, kwin_ver, styles_json):
            d = tempfile.mkdtemp(prefix=f"pf-sc-{tag}-")
            self.addCleanup(lambda p=d: shutil.rmtree(p, ignore_errors=True))
            env = _base_env(d, self.pkg)
            fbin = os.path.join(d, "fbin")
            fplug = os.path.join(d, "fplug")
            os.makedirs(fbin, exist_ok=True)
            os.makedirs(os.path.join(fplug, "org.kde.kdecoration3"), exist_ok=True)
            with open(os.path.join(fplug, "org.kde.kdecoration3", "org.plasmafusion.decoration.so"), "wb") as f:
                f.write(b"\x7fELFstub")
            kw = os.path.join(fbin, "kwin_wayland")
            with open(kw, "w", encoding="utf-8") as f:
                f.write(f"#!/bin/sh\necho 'kwin {kwin_ver}'\n")
            os.chmod(kw, 0o755)
            qpi = os.path.join(fbin, "qtplugininfo6")
            with open(qpi, "w", encoding="utf-8") as f:
                f.write(f"#!/bin/sh\necho '{{\"MetaData\":{{\"org.kde.kdecoration3\":{{\"styles\":{styles_json}}}}}}}'\n")
            os.chmod(qpi, 0o755)
            env["PATH"] = f"{fbin}:{env['PATH']}"
            env["QT_PLUGIN_PATH"] = fplug
            return d, env

        prof_on = os.path.join(self.tmp, "on.json")
        with open(prof_on, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"fusionDecoration": True, "shadowCsd": True}}, f)
        prof_off = os.path.join(self.tmp, "off.json")
        with open(prof_off, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"shadowCsd": False}}, f)
        prof_breeze = os.path.join(self.tmp, "breeze.json")
        with open(prof_breeze, "w", encoding="utf-8") as f:
            json.dump({
                "format": "plasma-fusion-settings",
                "version": 2,
                "settings": {"fusionDecoration": False, "decoration": {"library": "org.kde.breeze"}, "shadowCsd": True},
            }, f)

        # 1. Capable Plasma 6.8.4 system with existing user rule -> appends ours at END of Order=, no rules=/count=.
        _d68, env68 = make_env("68", "6.8.4", '["titled","shadow"]')
        kr68 = os.path.join(env68["XDG_CONFIG_HOME"], "kwinrulesrc")
        with open(kr68, "w", encoding="utf-8") as f:
            f.write("[user-1]\nDescription=User\nwmclass=kcalc\nwmclassmatch=1\n\n[General]\nOrder=user-1\n")
        r_dry = _run_cli(self.pkg, env68, "import", prof_on, "--dry-run")
        self.assertEqual(r_dry.returncode, 0, r_dry.stderr)
        self.assertNotIn("shadowCsd requires Plasma 6.8", r_dry.stdout.decode("utf-8"))
        r_ok = _run_cli(self.pkg, env68, "import", prof_on)
        self.assertEqual(r_ok.returncode, 0, r_ok.stderr)
        with open(kr68, encoding="utf-8") as f:
            kr_text = f.read()
        self.assertIn(f"Order=user-1,{sc_chr},{sc_stm}", kr_text)
        self.assertNotIn("rules=", kr_text)
        self.assertNotIn("count=", kr_text)
        self.assertIn(r"com\\.google\\.Chrome", kr_text)
        self.assertIn(r"com\\.valvesoftware\\.Steam", kr_text)
        state_file = os.path.join(env68["XDG_STATE_HOME"], "plasma-fusion", "shadow-csd-rules")
        with open(state_file, encoding="utf-8") as f:
            self.assertEqual(f.read().splitlines(), [sc_chr, sc_stm])
        with open(os.path.join(env68["XDG_CONFIG_HOME"], "plasmafusionrc"), encoding="utf-8") as f:
            self.assertIn("ShadowCsd=true", f.read())

        # Legacy rules= + count= preserved and ours appended at END of both Order= and rules=.
        with open(kr68, "w", encoding="utf-8") as f:
            f.write("[1]\nDescription=Legacy\nwmclass=kcalc\n\n[General]\ncount=1\nrules=1\n")
        r_leg = _run_cli(self.pkg, env68, "import", prof_on)
        self.assertEqual(r_leg.returncode, 0, r_leg.stderr)
        with open(kr68, encoding="utf-8") as f:
            leg_text = f.read()
        self.assertIn(f"Order=1,{sc_chr},{sc_stm}", leg_text)
        self.assertIn(f"rules=1,{sc_chr},{sc_stm}", leg_text)
        self.assertIn("count=1", leg_text)

        # 2. Plasma 6.7.5 skips shadowCsd: true with informational note without touching kwinrulesrc.
        _d67, env67 = make_env("67", "6.7.5", '["titled","shadow"]')
        kr67 = os.path.join(env67["XDG_CONFIG_HOME"], "kwinrulesrc")
        r67_dry = _run_cli(self.pkg, env67, "import", prof_on, "--dry-run")
        self.assertEqual(r67_dry.returncode, 0, r67_dry.stderr)
        self.assertIn("shadowCsd requires Plasma 6.8", r67_dry.stdout.decode("utf-8"))
        r67 = _run_cli(self.pkg, env67, "import", prof_on)
        self.assertEqual(r67.returncode, 0, r67.stderr)
        self.assertIn("shadowCsd requires Plasma 6.8", r67.stdout.decode("utf-8"))
        self.assertFalse(os.path.exists(kr67))

        # 3. shadowCsd: false ALWAYS works even on Plasma 6.7.5, removing emptied kwinrulesrc & state file.
        with open(kr67, "w", encoding="utf-8") as f:
            f.write(f"[{sc_chr}]\nDescription=C\n\n[General]\nOrder={sc_chr}\n")
        r67_off = _run_cli(self.pkg, env67, "import", prof_off)
        self.assertEqual(r67_off.returncode, 0, r67_off.stderr)
        self.assertFalse(os.path.exists(kr67))
        with open(os.path.join(env67["XDG_CONFIG_HOME"], "plasmafusionrc"), encoding="utf-8") as f:
            self.assertIn("ShadowCsd=false", f.read())

        # 4. Plugin lacking "shadow" metadata skips shadowCsd: true with note.
        _dns, env_ns = make_env("ns", "6.8.4", '["titled"]')
        r_ns = _run_cli(self.pkg, env_ns, "import", prof_on)
        self.assertEqual(r_ns.returncode, 0, r_ns.stderr)
        self.assertIn("shadowCsd requires Plasma 6.8", r_ns.stdout.decode("utf-8"))
        self.assertFalse(os.path.exists(os.path.join(env_ns["XDG_CONFIG_HOME"], "kwinrulesrc")))

        # 5. Profile selecting Breeze decoration skips shadowCsd: true with note.
        _dbr, env_br = make_env("br", "6.8.4", '["titled","shadow"]')
        r_br = _run_cli(self.pkg, env_br, "import", prof_breeze)
        self.assertEqual(r_br.returncode, 0, r_br.stderr)
        self.assertIn("shadowCsd requires Plasma 6.8", r_br.stdout.decode("utf-8"))
        self.assertFalse(os.path.exists(os.path.join(env_br["XDG_CONFIG_HOME"], "kwinrulesrc")))

        # 6. Profile enabling shadowCsd without fusionDecoration resolves inherited kdedefaults/kwinrc
        #    (and XDG_CONFIG_DIRS) in both dry-run and apply, while respecting user kwinrc overrides.
        prof_only_shadow = os.path.join(self.tmp, "only-shadow.json")
        with open(prof_only_shadow, "w", encoding="utf-8") as f:
            json.dump({"format": "plasma-fusion-settings", "version": 2, "settings": {"shadowCsd": True}}, f)

        # 6a. Inherited via ~/.config/kdedefaults/kwinrc (no user kwinrc override): dry-run & apply succeed.
        _dkd, env_kd = make_env("kd", "6.8.4", '["titled","shadow"]')
        kd_dir = os.path.join(env_kd["XDG_CONFIG_HOME"], "kdedefaults")
        os.makedirs(kd_dir, exist_ok=True)
        with open(os.path.join(kd_dir, "kwinrc"), "w", encoding="utf-8") as f:
            f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\ntheme=\n")
        kr_kd = os.path.join(env_kd["XDG_CONFIG_HOME"], "kwinrulesrc")
        r_kd_dry = _run_cli(self.pkg, env_kd, "import", prof_only_shadow, "--dry-run")
        self.assertEqual(r_kd_dry.returncode, 0, r_kd_dry.stderr)
        self.assertNotIn("shadowCsd requires Plasma 6.8", r_kd_dry.stdout.decode("utf-8"))
        self.assertIn("[dry-run] settings: 1 value(s) validated", r_kd_dry.stdout.decode("utf-8"))
        self.assertFalse(os.path.exists(kr_kd))
        r_kd = _run_cli(self.pkg, env_kd, "import", prof_only_shadow)
        self.assertEqual(r_kd.returncode, 0, r_kd.stderr)
        self.assertNotIn("shadowCsd requires Plasma 6.8", r_kd.stdout.decode("utf-8"))
        self.assertIn("settings: 1 value(s) applied", r_kd.stdout.decode("utf-8"))
        with open(kr_kd, encoding="utf-8") as f:
            kd_kr_text = f.read()
        self.assertIn(f"Order={sc_chr},{sc_stm}", kd_kr_text)
        with open(os.path.join(env_kd["XDG_CONFIG_HOME"], "plasmafusionrc"), encoding="utf-8") as f:
            self.assertIn("ShadowCsd=true", f.read())

        # 6b. User kwinrc override (Breeze) or [$d] deletion marker overrides kdedefaults/kwinrc.
        for tag_ov, kwin_body in (
            ("ov-breeze", "[org.kde.kdecoration2]\nlibrary=org.kde.breeze\n"),
            ("ov-del", "[org.kde.kdecoration2]\nlibrary[$d]\n"),
        ):
            _dov, env_ov = make_env(tag_ov, "6.8.4", '["titled","shadow"]')
            ov_kd = os.path.join(env_ov["XDG_CONFIG_HOME"], "kdedefaults")
            os.makedirs(ov_kd, exist_ok=True)
            with open(os.path.join(ov_kd, "kwinrc"), "w", encoding="utf-8") as f:
                f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\n")
            with open(os.path.join(env_ov["XDG_CONFIG_HOME"], "kwinrc"), "w", encoding="utf-8") as f:
                f.write(kwin_body)
            kr_ov = os.path.join(env_ov["XDG_CONFIG_HOME"], "kwinrulesrc")
            r_ov_dry = _run_cli(self.pkg, env_ov, "import", prof_only_shadow, "--dry-run")
            self.assertEqual(r_ov_dry.returncode, 0, r_ov_dry.stderr)
            self.assertIn("shadowCsd requires Plasma 6.8", r_ov_dry.stdout.decode("utf-8"))
            r_ov = _run_cli(self.pkg, env_ov, "import", prof_only_shadow)
            self.assertEqual(r_ov.returncode, 0, r_ov.stderr)
            self.assertIn("shadowCsd requires Plasma 6.8", r_ov.stdout.decode("utf-8"))
            self.assertFalse(os.path.exists(kr_ov))

        # 6c. Inherited via XDG_CONFIG_DIRS system kwinrc: dry-run & apply succeed, and inherited
        #     kwinrulesrc [General] Order is preserved ahead of Plasma Fusion's managed UUIDs.
        d_sys, env_sys = make_env("sys", "6.8.4", '["titled","shadow"]')
        sys_cfg = os.path.join(d_sys, "sys-xdg")
        os.makedirs(sys_cfg, exist_ok=True)
        with open(os.path.join(sys_cfg, "kwinrc"), "w", encoding="utf-8") as f:
            f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\n")
        with open(os.path.join(sys_cfg, "kwinrulesrc"), "w", encoding="utf-8") as f:
            f.write("[sys-rule-1]\nDescription=System\nwmclass=kcalc\nwmclassmatch=1\n\n[General]\nOrder=sys-rule-1\n")
        env_sys["XDG_CONFIG_DIRS"] = sys_cfg
        kr_sys = os.path.join(env_sys["XDG_CONFIG_HOME"], "kwinrulesrc")
        r_sys_dry = _run_cli(self.pkg, env_sys, "import", prof_only_shadow, "--dry-run")
        self.assertEqual(r_sys_dry.returncode, 0, r_sys_dry.stderr)
        self.assertNotIn("shadowCsd requires Plasma 6.8", r_sys_dry.stdout.decode("utf-8"))
        r_sys = _run_cli(self.pkg, env_sys, "import", prof_only_shadow)
        self.assertEqual(r_sys.returncode, 0, r_sys.stderr)
        self.assertNotIn("shadowCsd requires Plasma 6.8", r_sys.stdout.decode("utf-8"))
        with open(kr_sys, encoding="utf-8") as f:
            self.assertIn(f"Order=sys-rule-1,{sc_chr},{sc_stm}", f.read())
        with open(os.path.join(sys_cfg, "kwinrulesrc"), encoding="utf-8") as f:
            self.assertNotIn(sc_chr, f.read())

        # 6d. Explicit inherited Order= is authoritative and does not activate unlisted local groups.
        with open(kr_sys, "w", encoding="utf-8") as f:
            f.write("[dormant]\nDescription=Dormant local rule\nwmclass=kate\n")
        r_sys_auth = _run_cli(self.pkg, env_sys, "import", prof_only_shadow)
        self.assertEqual(r_sys_auth.returncode, 0, r_sys_auth.stderr)
        with open(kr_sys, encoding="utf-8") as f:
            self.assertIn(f"Order=sys-rule-1,{sc_chr},{sc_stm}", f.read())

        # 7. shadowCsd=false leaves unrelated kwinrulesrc byte-identical when no managed UUIDs exist.
        _dnoop, env_noop = make_env("noop", "6.8.4", '["titled","shadow"]')
        kr_noop = os.path.join(env_noop["XDG_CONFIG_HOME"], "kwinrulesrc")
        raw_user_rules = "# user comment\n[user-keep]\nDescription=Keep me\n\n[General]\n# keep comment\nOrder=user-keep\n"
        with open(kr_noop, "w", encoding="utf-8") as f:
            f.write(raw_user_rules)
        r_noop = _run_cli(self.pkg, env_noop, "import", prof_off)
        self.assertEqual(r_noop.returncode, 0, r_noop.stderr)
        with open(kr_noop, encoding="utf-8") as f:
            self.assertEqual(f.read(), raw_user_rules)

        # 7b. Empty local [General] Order= masking inherited system rules survives shadowCsd=false
        #     both when no managed rules exist and when stripping managed-only Order=.
        d_mask, env_mask = make_env("mask", "6.8.4", '["titled","shadow"]')
        mask_sys = os.path.join(d_mask, "sys-xdg")
        os.makedirs(mask_sys, exist_ok=True)
        with open(os.path.join(mask_sys, "kwinrulesrc"), "w", encoding="utf-8") as f:
            f.write("[sys-rule-1]\nDescription=System\n\n[General]\nOrder=sys-rule-1\n")
        env_mask["XDG_CONFIG_DIRS"] = mask_sys
        kr_mask = os.path.join(env_mask["XDG_CONFIG_HOME"], "kwinrulesrc")
        with open(kr_mask, "w", encoding="utf-8") as f:
            f.write("[General]\nOrder=\n")
        r_mask1 = _run_cli(self.pkg, env_mask, "import", prof_off)
        self.assertEqual(r_mask1.returncode, 0, r_mask1.stderr)
        self.assertTrue(os.path.isfile(kr_mask))
        with open(kr_mask, encoding="utf-8") as f:
            self.assertEqual(f.read(), "[General]\nOrder=\n")
        with open(kr_mask, "w", encoding="utf-8") as f:
            f.write(f"[{sc_chr}]\nDescription=C\n\n[General]\nOrder={sc_chr}\n")
        r_mask2 = _run_cli(self.pkg, env_mask, "import", prof_off)
        self.assertEqual(r_mask2.returncode, 0, r_mask2.stderr)
        self.assertTrue(os.path.isfile(kr_mask))
        with open(kr_mask, encoding="utf-8") as f:
            self.assertIn("Order=", f.read())

        # 7c. Local empty Order= with an unlisted [dormant] group survives enable -> disable -> enable
        #     without ever activating [dormant].
        _ddorm, env_dorm = make_env("dormant", "6.8.4", '["titled","shadow"]')
        kr_dorm = os.path.join(env_dorm["XDG_CONFIG_HOME"], "kwinrulesrc")
        with open(kr_dorm, "w", encoding="utf-8") as f:
            f.write("[dormant]\nDescription=Dormant\n\n[General]\nOrder=\n")
        self.assertEqual(_run_cli(self.pkg, env_dorm, "import", prof_on).returncode, 0)
        self.assertEqual(_run_cli(self.pkg, env_dorm, "import", prof_off).returncode, 0)
        with open(kr_dorm, encoding="utf-8") as f:
            self.assertIn("Order=", f.read())
        self.assertEqual(_run_cli(self.pkg, env_dorm, "import", prof_on).returncode, 0)
        with open(kr_dorm, encoding="utf-8") as f:
            self.assertIn(f"Order={sc_chr},{sc_stm}", f.read())

        # 8. Dangling symlink at kwinrulesrc is rejected cleanly without aborting remaining settings.
        _dsym, env_sym = make_env("sym", "6.8.4", '["titled","shadow"]')
        kr_sym = os.path.join(env_sym["XDG_CONFIG_HOME"], "kwinrulesrc")
        os.symlink(os.path.join(self.tmp, "does-not-exist-target"), kr_sym)
        prof_sym = os.path.join(self.tmp, "sym-plus-border.json")
        with open(prof_sym, "w", encoding="utf-8") as f:
            json.dump(
                {"format": "plasma-fusion-settings", "version": 2, "settings": {"shadowCsd": False, "activeWindowBorder": True}},
                f,
            )
        r_sym = _run_cli(self.pkg, env_sym, "import", prof_sym)
        self.assertEqual(r_sym.returncode, 0, r_sym.stderr)
        self.assertIn("shadowCsd could not be disabled", r_sym.stdout.decode("utf-8"))
        self.assertTrue(os.path.islink(kr_sym))
        with open(os.path.join(env_sym["XDG_CONFIG_HOME"], "plasmafusionrc"), encoding="utf-8") as f:
            self.assertIn("ActiveWindowBorder=true", f.read())

        # 9. Explicit fusionDecoration=false vetoes shadowCsd=true even when external decoration fails to install,
        #    and NoPlugin=true disables fusionDecoration on export and shadowCsd on import.
        _dveto, env_veto = make_env("veto", "6.8.4", '["titled","shadow"]')
        with open(os.path.join(env_veto["XDG_CONFIG_HOME"], "kwinrc"), "w", encoding="utf-8") as f:
            f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\n")
        prof_veto = os.path.join(self.tmp, "veto.json")
        with open(prof_veto, "w", encoding="utf-8") as f:
            json.dump(
                {
                    "format": "plasma-fusion-settings",
                    "version": 2,
                    "settings": {
                        "fusionDecoration": False,
                        "decoration": {"library": "org.example.uninstalled"},
                        "shadowCsd": True,
                    },
                },
                f,
            )
        r_veto = _run_cli(self.pkg, env_veto, "import", prof_veto)
        self.assertEqual(r_veto.returncode, 0, r_veto.stderr)
        self.assertIn("shadowCsd requires Plasma 6.8", r_veto.stdout.decode("utf-8"))
        self.assertFalse(os.path.exists(os.path.join(env_veto["XDG_CONFIG_HOME"], "kwinrulesrc")))

        _dnp, env_np = make_env("noplugin", "6.8.4", '["titled","shadow"]')
        with open(os.path.join(env_np["XDG_CONFIG_HOME"], "kwinrc"), "w", encoding="utf-8") as f:
            f.write("[org.kde.kdecoration2]\nlibrary=org.plasmafusion.decoration\nNoPlugin=true\n")
        r_np = _run_cli(self.pkg, env_np, "import", prof_only_shadow)
        self.assertEqual(r_np.returncode, 0, r_np.stderr)
        self.assertIn("shadowCsd requires Plasma 6.8", r_np.stdout.decode("utf-8"))
        self.assertFalse(os.path.exists(os.path.join(env_np["XDG_CONFIG_HOME"], "kwinrulesrc")))
        exp_np = os.path.join(self.tmp, "exp-noplugin.json")
        r_exp_np = _run_cli(self.pkg, env_np, "export", exp_np, "--section", "settings", "--no-layout")
        self.assertEqual(r_exp_np.returncode, 0, r_exp_np.stderr)
        with open(exp_np, encoding="utf-8") as f:
            self.assertFalse(json.load(f)["settings"]["fusionDecoration"])


# Synthetic personal text for the sharing export: each value appears once in the seeded state, so
# finding any of them (in any letter case) in a sharing export or its preview is a leak.
SHARE_SNIPPET_MARKERS = ("snipidq7x", "SnipTitleQ7x", "sniptagq7x", "SnipBodyQ7x")
SHARE_SET_MARKERS = ("wsslugq7x", "WsNameQ7x", "QkLabelQ7x")
SHARE_SET_DESKTOP = "org.plasmafusion.workspaceset-wsslugq7x.desktop"


def _share_snippets_json():
    return json.dumps([{"id": "snipidq7x", "title": "SnipTitleQ7x", "tags": ["sniptagq7x"], "body": "SnipBodyQ7x"}])


def _share_set_store():
    return {"version": 1, "sets": [{
        "id": "wsslugq7x", "name": "WsNameQ7x", "desktopEntry": False,
        "apps": [{"desktopId": "org.kde.kate.desktop", "desktop": 1, "screen": "", "x": 0.0, "y": 0.0, "width": 1.0, "height": 1.0}],
    }]}


def _seed_share_state(env):
    cfg = env["XDG_CONFIG_HOME"]
    with open(os.path.join(cfg, "plasmafusionrc"), "w", encoding="utf-8") as f:
        f.write("[Effects]\nGlass=Reduced\n")
    with open(os.path.join(cfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
        f.write(
            "[Containments][2]\nlocation=3\nplugin=org.kde.panel\n\n"
            "[Containments][2][Applets][4]\nplugin=org.plasmafusion.quicksettings\n\n"
            "[Containments][2][Applets][4][Configuration][General]\n"
            "sharedRevision=5\n"
            "tileOrder=wifi,bluetooth,vpn\n"
            f"clipboardSnippets={_share_snippets_json()}\n"
        )
    with open(os.path.join(cfg, "plasmafusion-workspacesets.json"), "w", encoding="utf-8") as f:
        json.dump(_share_set_store(), f)


def _share_layout():
    """A panel layout as export-layout.js prints it, referring to the saved set in every typed place.

    Each reference sits between entries that must survive the filter unchanged: an activity-scoped
    pin whose KConfig list escapes its comma, a pinned file whose name holds an escaped comma, a
    fallback pair, an App Pair pin and two Quick Keys that do not open a set.
    """
    quick_keys = json.dumps([
        {"key": "ed", "target": "app:org.kde.kate.desktop", "label": "Editor"},
        {"key": "ws", "target": "workspace-set:wsslugq7x", "label": "QkLabelQ7x"},
        {"key": "wx", "target": "query:weather", "label": ""},
    ], separators=(",", ":"))
    return {"version": 1, "screens": 1, "left": [], "panels": [
        {"screen": 0, "location": "top", "height": 34, "floating": False, "lengthMode": "fill",
         "alignment": "center", "hiding": "none", "opacity": "adaptive", "floatingApplets": False,
         "config": [], "widgets": [
             {"type": "org.plasmafusion.launcher", "shortcut": "Meta+Space", "config": [{"group": ["General"], "keys": {
                 "quickKeys": quick_keys,
                 "favorites": f"org.kde.dolphin.desktop,{SHARE_SET_DESKTOP}|org.kde.kate.desktop,preferred://browser",
                 "hiddenApplications": f"{SHARE_SET_DESKTOP},org.kde.kinfocenter.desktop",
             }}]},
             {"type": "org.plasmafusion.quicksettings", "shortcut": "", "config": [{"group": ["General"], "keys": {
                 "tileOrder": "wifi,bluetooth,vpn",
                 "clipboardSnippets": _share_snippets_json(),
             }}]},
         ]},
        {"screen": 0, "location": "bottom", "height": 64, "floating": True, "lengthMode": "fit",
         "alignment": "center", "hiding": "none", "opacity": "translucent", "floatingApplets": False,
         "config": [], "widgets": [
             {"type": "org.plasmafusion.dock", "shortcut": "", "config": [{"group": ["General"], "keys": {
                 "launchers": (
                     "applications:org.kde.dolphin.desktop,"
                     f"applications:{SHARE_SET_DESKTOP},"
                     f"[act-1\\,act-2]\napplications:{SHARE_SET_DESKTOP},"
                     "[act-1\\,act-2]\napplications:org.kde.konsole.desktop,"
                     "file:///home/demo/notes\\,draft.txt,"
                     "applications:org.plasmafusion.pair-112233445566.desktop"
                 ),
                 "launcherFallbacks": (
                     f"applications:{SHARE_SET_DESKTOP}=applications:org.kde.kate.desktop,"
                     "applications:org.kde.kmail2.desktop=applications:org.kde.kontact.desktop"
                 ),
                 "magnify": "true",
             }}]},
         ]},
    ]}


# Setting names and widget types are text from the panels too: one that names a set, or holds
# personal text, must not reach a refusal's reason (the settings module's test uses these too).
SHARE_PRIVATE_NAME_MARKERS = ("private-marker-q71", "workspace-set:", "workspaceset-", "wsslugq7x", "/home/demo")


def _share_private_name_layouts():
    """Layouts the sharing filter refuses, each through a panel or widget setting whose name or
    widget type holds private text."""
    def widget(wtype, keys):
        return {"type": wtype, "shortcut": "", "config": [{"group": ["General"], "keys": keys}]}

    pin = f"applications:{SHARE_SET_DESKTOP}"
    path = f"file:///home/demo/.local/share/applications/{SHARE_SET_DESKTOP}"
    layouts = []
    for group, panel_keys in ((["General"], {"workspace-set:private-marker-q71": pin}),
                              (["General"], {"note-private-marker-q71": "workspace-set:wsslugq7x"}),
                              (["workspace-set:private-marker-q71"], {"note": pin})):
        layout = _share_layout()
        layout["panels"][0]["config"] = [{"group": group, "keys": panel_keys}]
        layouts.append(layout)
    for extra in (widget("org.kde.plasma.icon", {"workspace-set:private-marker-q71": pin}),
                  dict(widget("org.kde.plasma.icon", {"url": pin}), config=[{"group": ["private-marker-q71"], "keys": {"url": pin}}]),
                  widget("org.example.private-marker-q71", {"url": path}),
                  widget("workspace-set:private-marker-q71", {"url": "workspace-set:wsslugq7x"}),
                  widget("org.kde.plasma.icon", {"workspace-set:private-marker-q71": "plain text"})):
        layout = _share_layout()
        layout["panels"][1]["widgets"].append(extra)
        layouts.append(layout)
    layout = _share_layout()
    layout["panels"][1]["widgets"][0]["config"][0]["keys"]["private-marker-q71"] = "workspace-set:wsslugq7x"
    layouts.append(layout)
    return layouts


# Quick Keys nested deeper than Qt's JSON parser reads (1024 arrays and objects), the second far
# past what Python's parser can recurse through.
SHARE_DEEP_QUICK_KEYS = tuple('[{"key":"ed","x":' + "[" * depth + "]" * depth + "}]" for depth in (1023, 200000))
# Quick Keys the settings module's filter cannot read (Qt's JSON parser): NaN or Infinity, also
# nested, a number beyond a double's range either way, U+001C to U+001F with nothing else but
# blanks, or nested too deep. Both tools refuse them for sharing.
SHARE_MALFORMED_QUICK_KEYS = (
    "\x1c", " \x1d\t", "\x1e\x1f", "[NaN]", "[Infinity]", "[-Infinity]",
    '[{"key":"ed","target":"app:org.kde.kate.desktop","n":1e400}]', "[" + "9" * 400 + "]",
    '[{"key":"ws","target":"workspace-set:wsslugq7x","n":-1e999}]', "[1e-400]", "[2e-324]",
    '[{"key":"ed","x":{"y":[1,{"z":NaN}]}}]',
) + SHARE_DEEP_QUICK_KEYS
# Quick Keys both read: blank (kept as it is), the edges of a double, a surrogate pair, a lone
# surrogate escape and 1024 levels of nesting, each kept next to a Quick Key that opens a set
# (written back without it, the escape as an escape).
SHARE_READABLE_QUICK_KEYS = (
    "", " \t\n", '[{"key":"ed","target":"app:org.kde.kate.desktop","label":"Ed","n":1.5e300}]',
    '[{"key":"ed","target":"app:org.kde.kate.desktop","label":"\\ud83d\\ude00","n":3e-324,"z":0e-400}]',
    '[{"key":"ed","label":"\\ud800"},{"key":"ws","target":"workspace-set:wsslugq7x"}]',
    '[{"key":"ed","x":' + "[" * 1022 + "]" * 1022 + '},{"key":"ws","target":"workspace-set:wsslugq7x"}]',
)


def _assert_no_share_markers(test, data, markers, what):
    text = data.decode("utf-8") if isinstance(data, bytes) else data
    folded = text.casefold()
    for marker in markers:
        test.assertNotIn(marker.casefold(), folded, f"{what} leaks {marker!r}")


class SharingFilterUnitTests(unittest.TestCase):
    """filter_workspace_set_references() on synthetic layouts, without any session."""

    def setUp(self):
        import importlib.util
        spec = importlib.util.spec_from_file_location("pf_profile_io_share", PROFILE_IO)
        assert spec is not None and spec.loader is not None
        self.mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.mod)

    def _keys(self, layout, panel, widget):
        return layout["panels"][panel]["widgets"][widget]["config"][0]["keys"]

    def test_drops_every_typed_reference_and_keeps_neighbours(self):
        source = _share_layout()
        before = json.dumps(source, sort_keys=True)
        filtered, removed = self.mod.filter_workspace_set_references(source)
        self.assertEqual(json.dumps(source, sort_keys=True), before, "the input layout is not modified")
        self.assertEqual(removed, 6)
        launcher = self._keys(filtered, 0, 0)
        self.assertEqual(json.loads(launcher["quickKeys"]), [
            {"key": "ed", "target": "app:org.kde.kate.desktop", "label": "Editor"},
            {"key": "wx", "target": "query:weather", "label": ""},
        ])
        self.assertEqual(launcher["favorites"], "org.kde.dolphin.desktop,preferred://browser")
        self.assertEqual(launcher["hiddenApplications"], "org.kde.kinfocenter.desktop")
        dock = self._keys(filtered, 1, 0)
        self.assertEqual(dock["launchers"], (
            "applications:org.kde.dolphin.desktop,"
            "[act-1\\,act-2]\napplications:org.kde.konsole.desktop,"
            "file:///home/demo/notes\\,draft.txt,"
            "applications:org.plasmafusion.pair-112233445566.desktop"
        ))
        self.assertEqual(dock["launcherFallbacks"], "applications:org.kde.kmail2.desktop=applications:org.kde.kontact.desktop")
        self.assertEqual(dock["magnify"], "true")
        self.assertEqual(filtered["panels"][0]["widgets"][0]["shortcut"], "Meta+Space")
        _assert_no_share_markers(self, json.dumps(filtered, ensure_ascii=False), ("wsslugq7x", "QkLabelQ7x"), "filtered layout")

    def test_layout_without_references_is_unchanged(self):
        layout = _share_layout()
        widgets = layout["panels"][1]["widgets"]
        widgets[0]["config"][0]["keys"] = {"launchers": "applications:org.kde.dolphin.desktop", "magnify": "true"}
        layout["panels"][0]["widgets"][0]["config"][0]["keys"] = {"quickKeys": '[{"key":"ed","target":"app:org.kde.kate.desktop","label":"Ed"}]'}
        filtered, removed = self.mod.filter_workspace_set_references(layout)
        self.assertEqual(removed, 0)
        self.assertEqual(filtered, layout)

    def test_reference_in_any_letter_case_is_dropped(self):
        layout = _share_layout()
        self._keys(layout, 1, 0)["launchers"] = "applications:Org.PlasmaFusion.WorkspaceSet-wsslugq7x.desktop,applications:org.kde.dolphin.desktop"
        filtered, _removed = self.mod.filter_workspace_set_references(layout)
        self.assertEqual(self._keys(filtered, 1, 0)["launchers"], "applications:org.kde.dolphin.desktop")

    def test_a_set_in_the_icon_widgets_link_is_refused_by_its_known_names_only(self):
        # The stock Icon widget's url is a setting these rules know but cannot remove a set from:
        # the refusal names the widget type and setting, never the link it holds.
        layout = _share_layout()
        layout["panels"][1]["widgets"].append({"type": "org.kde.plasma.icon", "shortcut": "", "config": [
            {"group": ["General"], "keys": {"url": f"file:///home/demo/.local/share/applications/{SHARE_SET_DESKTOP}"}},
        ]})
        with self.assertRaises(ValueError) as ctx:
            self.mod.filter_workspace_set_references(layout)
        message = str(ctx.exception)
        self.assertIn("org.kde.plasma.icon", message)
        self.assertIn("url", message)
        _assert_no_share_markers(self, message, ("wsslugq7x", "/home/demo"), "error message")

    def test_reference_in_panel_settings_is_refused(self):
        layout = _share_layout()
        layout["panels"][0]["config"] = [{"group": ["General"], "keys": {"note": "workspace-set:wsslugq7x"}}]
        with self.assertRaises(ValueError):
            self.mod.filter_workspace_set_references(layout)

    def test_unreadable_quick_keys_are_refused(self):
        for raw in ("not json", '{"key": "ws"}', "[1, 2"):
            layout = _share_layout()
            self._keys(layout, 0, 0)["quickKeys"] = raw
            with self.subTest(raw=raw):
                with self.assertRaises(ValueError) as ctx:
                    self.mod.filter_workspace_set_references(layout)
                self.assertIn("quickKeys", str(ctx.exception))

    def test_refusals_never_echo_setting_names_or_widget_types(self):
        # Setting names and widget types are text from the panels: a reason names only the
        # fixed labels this tool knows (org.kde.plasma.icon's url above), never what it read.
        for index, layout in enumerate(_share_private_name_layouts()):
            with self.subTest(layout=index):
                with self.assertRaises(ValueError) as ctx:
                    self.mod.filter_workspace_set_references(layout)
                message = str(ctx.exception)
                self.assertTrue(message)
                _assert_no_share_markers(self, message, SHARE_PRIVATE_NAME_MARKERS, "error message")

    def test_an_unknown_widget_is_pointed_at_by_its_place_on_the_panels(self):
        # A widget type these rules do not know is text from the panels: the refusal says where
        # the widget is instead (its place on its panel, the panel's edge and screen, from 1).
        def unknown(wtype):
            return {"type": wtype, "shortcut": "", "config": [{"group": ["General"], "keys": {"url": f"applications:{SHARE_SET_DESKTOP}"}}]}

        cases = []
        for wtype in ("org.example.private-marker-q71", "workspace-set:private-marker-q71"):
            layout = _share_layout()
            layout["panels"][1]["widgets"].append(unknown(wtype))
            cases.append((layout, "a setting of widget 2 on the bottom panel of screen 1 names a Workspace Set"))
        layout = _share_layout()
        layout["panels"][1].update(screen=1, location="left")
        layout["panels"][1]["widgets"].insert(0, unknown("org.example.private-marker-q71"))
        cases.append((layout, "a setting of widget 1 on the left panel of screen 2 names a Workspace Set"))
        # A place the panels' export never gives is text from the panels too: not repeated.
        for panel in ({"location": "private-marker-q71"}, {"screen": -1}, {"screen": "private-marker-q71"}, {"screen": True}):
            layout = _share_layout()
            layout["panels"][1].update(panel)
            layout["panels"][1]["widgets"].append(unknown("org.example.private-marker-q71"))
            cases.append((layout, "a widget's setting names a Workspace Set"))
        for index, (layout, expected) in enumerate(cases):
            with self.subTest(case=index):
                with self.assertRaises(ValueError) as ctx:
                    self.mod.filter_workspace_set_references(layout)
                self.assertIn(expected, str(ctx.exception))
                _assert_no_share_markers(self, str(ctx.exception), SHARE_PRIVATE_NAME_MARKERS, "error message")

    def test_malformed_quick_keys_are_refused_as_the_settings_module_refuses_them(self):
        # Qt's JSON parser (the settings module's filter) takes no NaN or Infinity, also nested,
        # no number beyond a double's range either way, no U+001C to U+001F with nothing else but
        # blanks, and nothing nested deeper than 1024 arrays and objects. A lone surrogate escape
        # it does read (SHARE_READABLE_QUICK_KEYS below).
        for raw in SHARE_MALFORMED_QUICK_KEYS:
            layout = _share_layout()
            self._keys(layout, 0, 0)["quickKeys"] = raw
            with self.subTest(raw=raw[:80]):
                with self.assertRaises(ValueError) as ctx:
                    self.mod.filter_workspace_set_references(layout)
                self.assertIn("quickKeys", str(ctx.exception))
        # Still taken: blank values and those without a set's Quick Key as they are, the others
        # without it, as UTF-8 text. The other references are removed as before.
        _filtered, all_removed = self.mod.filter_workspace_set_references(_share_layout())
        for raw in SHARE_READABLE_QUICK_KEYS:
            layout = _share_layout()
            self._keys(layout, 0, 0)["quickKeys"] = raw
            with self.subTest(raw=raw[:80]):
                filtered, removed = self.mod.filter_workspace_set_references(layout)
                text = self._keys(filtered, 0, 0)["quickKeys"]
                text.encode("utf-8")
                if "workspace-set:" not in raw:
                    self.assertEqual(text, raw)
                    self.assertEqual(removed, all_removed - 1)
                else:
                    self.assertEqual(json.loads(text), [e for e in json.loads(raw) if "workspace-set:" not in json.dumps(e)])
                    self.assertEqual(removed, all_removed)

    def test_a_lone_surrogate_escape_is_written_back_as_the_escape(self):
        # As the launcher (JSON.stringify) and the settings module (Qt) write it: a lone surrogate
        # has no UTF-8 form, so the copy could not be written with it as a character.
        layout = _share_layout()
        self._keys(layout, 0, 0)["quickKeys"] = '[{"key":"ed","label":"\\ud800 \\uDC00"},{"key":"ws","target":"workspace-set:x"}]'
        filtered, _removed = self.mod.filter_workspace_set_references(layout)
        self.assertEqual(self._keys(filtered, 0, 0)["quickKeys"], '[{"key":"ed","label":"\\ud800 \\udc00"}]')

    def test_kconfig_list_split_matches_kconfig_escapes(self):
        # KConfigGroupPrivate::deserializeList (KF 6.33) splits at commas a backslash does not escape.
        self.assertEqual(self.mod._split_kconfig_list("a\\,b,c\\\\,d"), ["a\\,b", "c\\\\", "d"])
        self.assertEqual(self.mod._split_kconfig_list(""), [""])


class SharingExportOfflineTests(unittest.TestCase):
    """plasma-fusion export --for-sharing and --dry-run without a desktop session."""

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="pf-profile-io-share-")
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.pkg = _build_fake_pkg(self.tmp)
        self.env = _base_env(self.tmp, self.pkg)
        _seed_share_state(self.env)
        self.out = os.path.join(self.tmp, "out")
        os.makedirs(self.out)

    def _export(self, *args):
        return _run_cli(self.pkg, self.env, "export", *args)

    def _read(self, path):
        with open(path, "rb") as f:
            return f.read()

    def test_full_export_still_includes_snippets_and_workspace_sets(self):
        dest = os.path.join(self.out, "full.json")
        res = self._export(dest)
        self.assertEqual(res.returncode, 0, res.stderr)
        doc = json.loads(self._read(dest))
        self.assertEqual(doc["snippets"][0]["body"], "SnipBodyQ7x")
        self.assertEqual(doc["workspaceSets"][0]["name"], "WsNameQ7x")

    def test_for_sharing_leaves_out_snippets_and_workspace_sets(self):
        dest = os.path.join(self.out, "share.json")
        res = self._export(dest, "--for-sharing")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(stat.S_IMODE(os.stat(dest).st_mode), 0o600)
        data = self._read(dest)
        doc = json.loads(data)
        self.assertNotIn("snippets", doc)
        self.assertNotIn("workspaceSets", doc)
        self.assertEqual(doc["quickSettings"]["tileOrder"], ["wifi", "bluetooth", "vpn"])
        self.assertIn("settings", doc)
        _assert_no_share_markers(self, data, SHARE_SNIPPET_MARKERS + SHARE_SET_MARKERS, "sharing export")
        _assert_no_share_markers(self, res.stdout + res.stderr, SHARE_SNIPPET_MARKERS + SHARE_SET_MARKERS + (self.tmp,),
                                 "export output")

    def test_for_sharing_to_stdout_leaves_out_both_sections(self):
        res = self._export("--for-sharing")
        self.assertEqual(res.returncode, 0, res.stderr)
        doc = json.loads(res.stdout)
        self.assertNotIn("snippets", doc)
        self.assertNotIn("workspaceSets", doc)
        _assert_no_share_markers(self, res.stdout, SHARE_SNIPPET_MARKERS + SHARE_SET_MARKERS, "sharing export")

    def test_include_options_add_each_section_on_its_own(self):
        with_snippets = os.path.join(self.out, "snippets.json")
        res = self._export(with_snippets, "--for-sharing", "--include-snippets")
        self.assertEqual(res.returncode, 0, res.stderr)
        doc = json.loads(self._read(with_snippets))
        self.assertEqual(doc["snippets"][0]["title"], "SnipTitleQ7x")
        self.assertNotIn("workspaceSets", doc)
        _assert_no_share_markers(self, self._read(with_snippets), SHARE_SET_MARKERS, "export with snippets")

        with_sets = os.path.join(self.out, "sets.json")
        res = self._export(with_sets, "--for-sharing", "--include-workspace-sets")
        self.assertEqual(res.returncode, 0, res.stderr)
        doc = json.loads(self._read(with_sets))
        self.assertEqual(doc["workspaceSets"][0]["id"], "wsslugq7x")
        self.assertNotIn("snippets", doc)
        _assert_no_share_markers(self, self._read(with_sets), SHARE_SNIPPET_MARKERS, "export with Workspace Sets")

        res = self._export(os.path.join(self.out, "sections.json"), "--for-sharing", "--include-snippets",
                           "--section", "snippets,settings")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(sorted(json.loads(self._read(os.path.join(self.out, "sections.json")))),
                         ["format", "settings", "snippets", "version"])

    def test_dry_run_prints_counts_and_writes_nothing(self):
        existing = os.path.join(self.out, "existing.json")
        with open(existing, "wb") as f:
            f.write(b"kept as it was\n")
        for args in (("--for-sharing", "--dry-run"), (existing, "--for-sharing", "--dry-run"), ("-", "--dry-run", "--for-sharing")):
            with self.subTest(args=args):
                res = self._export(*args)
                self.assertEqual(res.returncode, 0, res.stderr)
                out = res.stdout.decode("utf-8")
                self.assertIn("[dry-run] settings: ", out)
                self.assertIn("[dry-run] quick-settings: custom order of 3 tile(s) would export", out)
                self.assertIn("[dry-run] snippets: 1 snippet(s) left out for sharing (add with --include-snippets)", out)
                self.assertIn(
                    "[dry-run] workspace-sets: 1 set(s) left out for sharing (add with --include-workspace-sets)", out)
                self.assertIn("[dry-run] nothing was written", out)
                self.assertNotIn("plasma-fusion-settings", out, "the preview never prints the profile")
                _assert_no_share_markers(self, res.stdout + res.stderr, SHARE_SNIPPET_MARKERS + SHARE_SET_MARKERS,
                                         "preview")
        self.assertEqual(self._read(existing), b"kept as it was\n")
        self.assertEqual(sorted(os.listdir(self.out)), ["existing.json"])

        res = self._export("--dry-run")
        self.assertEqual(res.returncode, 0, res.stderr)
        out = res.stdout.decode("utf-8")
        self.assertIn("[dry-run] snippets: 1 snippet(s) would export", out)
        self.assertIn("[dry-run] workspace-sets: 1 set(s) would export", out)
        _assert_no_share_markers(self, res.stdout + res.stderr, SHARE_SNIPPET_MARKERS + SHARE_SET_MARKERS,
                                 "full preview")

        res = self._export("--for-sharing", "--include-snippets", "--dry-run")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("[dry-run] snippets: 1 snippet(s) would export", res.stdout.decode("utf-8"))
        self.assertEqual(sorted(os.listdir(self.out)), ["existing.json"])

    def test_contradictory_options_are_refused_before_writing(self):
        dest = os.path.join(self.out, "refused.json")
        cases = (
            ("--include-snippets",),
            ("--include-workspace-sets",),
            ("--include-snippets", "--dry-run"),
            ("--for-sharing", "--section", "snippets"),
            ("--for-sharing", "--section", "settings,workspace-sets"),
            ("--for-sharing", "--include-snippets", "--section", "workspace-sets"),
            ("--for-sharing", "--section", "settings", "--include-snippets"),
            ("--for-sharing", "--section", "settings", "--include-workspace-sets"),
            ("--for-sharing", "--section", "snippets", "--include-snippets", "--include-workspace-sets"),
        )
        for args in cases:
            with self.subTest(args=args):
                res = self._export(dest, *args)
                self.assertEqual(res.returncode, 2, res.stderr)
                self.assertEqual(res.stdout, b"")
                self.assertIn(b"plasma-fusion export: ", res.stderr)
                self.assertNotIn(b"unknown option", res.stderr, "refused as a conflict, not as an unknown option")
                self.assertFalse(os.path.exists(dest))

    def test_dry_run_counts_only_selected_sections_it_could_read(self):
        res = self._export("--for-sharing", "--section", "settings", "--dry-run")
        self.assertEqual(res.returncode, 0, res.stderr)
        out = res.stdout.decode("utf-8")
        self.assertIn("[dry-run] settings: ", out)
        self.assertNotIn("snippets", out, "an unselected section is not reported")
        self.assertNotIn("workspace-sets", out, "an unselected section is not reported")
        self.assertNotIn("left out", out)

        # Without a Quick Settings widget there are no snippets to count, not zero of them.
        with open(os.path.join(self.env["XDG_CONFIG_HOME"], "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write("[Containments][2]\nlocation=3\nplugin=org.kde.panel\n")
        res = self._export("--for-sharing", "--dry-run")
        self.assertEqual(res.returncode, 0, res.stderr)
        out = res.stdout.decode("utf-8")
        self.assertNotIn("[dry-run] snippets", out)
        self.assertNotIn("0 snippet", out)
        self.assertIn("[dry-run] workspace-sets: 1 set(s) left out for sharing (add with --include-workspace-sets)", out)

    def test_dry_run_calls_an_empty_tile_order_the_default_one(self):
        # An empty tileOrder is the release's default order of every tile (the Quick Settings
        # widget's tiles.js), not a widget without tiles.
        with open(os.path.join(self.env["XDG_CONFIG_HOME"], "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write("[Containments][2]\nlocation=3\nplugin=org.kde.panel\n\n"
                    "[Containments][2][Applets][4]\nplugin=org.plasmafusion.quicksettings\n\n"
                    "[Containments][2][Applets][4][Configuration][General]\nsharedRevision=5\ntileOrder=\n")
        for args in (("--for-sharing", "--dry-run"), ("--dry-run",)):
            with self.subTest(args=args):
                res = self._export(*args)
                self.assertEqual(res.returncode, 0, res.stderr)
                out = res.stdout.decode("utf-8")
                self.assertIn("[dry-run] quick-settings: default tile order would export", out)
                self.assertNotIn("0 tile", out)

    def test_an_export_after_a_dry_run_reads_everything_again(self):
        # A dry run and the export after it are two runs, each reading anew: a change made in
        # between is in the file though the dry run did not show it. (The settings module's
        # preview instead holds its read until the copy is saved.)
        res = self._export("--for-sharing", "--dry-run")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("[dry-run] quick-settings: custom order of 3 tile(s) would export", res.stdout.decode("utf-8"))
        with open(os.path.join(self.env["XDG_CONFIG_HOME"], "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write("[Containments][2]\nlocation=3\nplugin=org.kde.panel\n\n"
                    "[Containments][2][Applets][4]\nplugin=org.plasmafusion.quicksettings\n\n"
                    "[Containments][2][Applets][4][Configuration][General]\nsharedRevision=5\ntileOrder=\n")
        dest = os.path.join(self.out, "share.json")
        res = self._export(dest, "--for-sharing")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(json.loads(self._read(dest))["quickSettings"]["tileOrder"], [])

    def test_unreadable_excluded_store_stays_private(self):
        store = os.path.join(self.env["XDG_CONFIG_HOME"], "plasmafusion-workspacesets.json")
        broken = _share_set_store()
        broken["sets"].append(dict(broken["sets"][0]))
        too_wide = _share_set_store()
        too_wide["sets"][0]["apps"][0]["width"] = int("1" + "0" * 400)
        corrupt_stores = (
            json.dumps(broken),  # the duplicate ID is named in the full export's message
            json.dumps(_share_set_store())[:-30],  # cut short
            json.dumps(too_wide),  # a number too large for a double
        )
        private = SHARE_SNIPPET_MARKERS + SHARE_SET_MARKERS + (self.tmp,)
        dest = os.path.join(self.out, "share.json")
        for content in corrupt_stores:
            with self.subTest(content=content[-20:]):
                with open(store, "w", encoding="utf-8") as f:
                    f.write(content)
                res = self._export(dest, "--for-sharing", "--dry-run")
                self.assertEqual(res.returncode, 0, res.stderr)
                self.assertIn(b"[dry-run] workspace-sets: left out for sharing (add with --include-workspace-sets)",
                              res.stdout)
                _assert_no_share_markers(self, res.stdout + res.stderr, private, "preview with an unreadable store")
                self.assertFalse(os.path.exists(dest))

                res = self._export(dest, "--for-sharing")
                self.assertEqual(res.returncode, 0, res.stderr)
                _assert_no_share_markers(self, res.stdout + res.stderr, private, "sharing export with an unreadable store")
                _assert_no_share_markers(self, self._read(dest), SHARE_SNIPPET_MARKERS + SHARE_SET_MARKERS, "sharing export")
                os.unlink(dest)

                # Sets the export would hold: a full preview fails, without the details.
                res = self._export(dest, "--dry-run")
                self.assertEqual(res.returncode, 1, res.stderr)
                self.assertIn(b"cannot export workspace-sets", res.stderr)
                _assert_no_share_markers(self, res.stdout + res.stderr, private, "full preview with an unreadable store")

                # A full backup still fails as it did, with its detailed reason.
                res = self._export(dest)
                self.assertEqual(res.returncode, 1, res.stderr)
                self.assertIn(b"workspace", res.stderr)
                self.assertFalse(os.path.exists(dest))

    def test_a_store_python_cannot_read_through_ends_as_an_invalid_one(self):
        # Besides invalid JSON, a store can fail two more ways: nested past what Python's JSON
        # reader recurses through, or kept in a directory the export may not search (a symbolic
        # link loop stands in for it, as root searches any directory). Neither leaves a traceback
        # or a path in a private message: a copy that leaves the sets out is still written without
        # them, any other export names the section.
        store = os.path.join(self.env["XDG_CONFIG_HOME"], "plasmafusion-workspacesets.json")
        with open(store, "w", encoding="utf-8") as f:
            f.write('{"version":1,"sets":' + "[" * 150000 + "]" * 150000 + "}")
        dest = os.path.join(self.out, "share.json")
        seen = []

        def export(env, *args):
            res = _run_cli(self.pkg, env, "export", *args)
            seen.append(res.stdout + res.stderr)
            return res

        res = export(self.env, "--for-sharing", "--dry-run")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn(b"[dry-run] workspace-sets: left out for sharing (add with --include-workspace-sets)", res.stdout)
        self.assertIn(b"the saved Workspace Sets could not be read, so they are not counted", res.stderr)
        res = export(self.env, dest, "--for-sharing")
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertNotIn("workspaceSets", json.loads(self._read(dest)))
        os.unlink(dest)
        res = export(self.env, "--dry-run")
        self.assertEqual(res.returncode, 1, res.stderr)
        self.assertIn(b"cannot export workspace-sets: the saved Workspace Sets could not be read", res.stderr)
        res = export(self.env, dest)
        self.assertEqual(res.returncode, 1, res.stderr)
        self.assertIn(b"cannot read the workspace-sets section:", res.stderr)
        self.assertFalse(os.path.exists(dest))
        _assert_no_share_markers(self, b"".join(seen[:3]), (self.tmp,), "private export")

        # No store in a directory that cannot be searched can be read, so the desktop layouts end
        # the copy and the previews themselves; the sets are left out before that.
        loop = os.path.join(self.tmp, "loop")
        os.symlink("loop", loop)
        loop_env = dict(self.env, XDG_CONFIG_HOME=loop)
        res = export(loop_env, dest, "--for-sharing")
        self.assertEqual(res.returncode, 1, res.stderr)
        self.assertIn(b"cannot export desktop-layouts: the saved desktop layouts could not be read", res.stderr)
        self.assertFalse(os.path.exists(dest))
        res = export(loop_env, "--dry-run")
        self.assertEqual(res.returncode, 1, res.stderr)
        self.assertIn(b"cannot export workspace-sets: the saved Workspace Sets could not be read", res.stderr)
        _assert_no_share_markers(self, b"".join(seen[-2:]), (self.tmp,), "private export")
        res = export(loop_env, dest)
        self.assertEqual(res.returncode, 1, res.stderr)
        self.assertIn(b"cannot read the workspace-sets section:", res.stderr)
        self.assertFalse(os.path.exists(dest))
        for output in seen:
            self.assertNotIn(b"Traceback", output)

    def test_an_unparsed_shortcut_is_named_without_its_text_in_a_private_export(self):
        # A stored key sequence the parser cannot read can be any text, a path too. The preview and
        # a copy to share name the action alone; a full export keeps the detailed warning.
        with open(os.path.join(self.env["XDG_CONFIG_HOME"], "kglobalshortcutsrc"), "w", encoding="utf-8") as f:
            f.write("[kwin]\nPlasma Fusion: Snap Left=/home/demo/private,none,Snap Left\n")
        named = b"omitted kwin / Plasma Fusion: Snap Left: unsupported key sequence"
        for args in (("--for-sharing", "--dry-run"), ("--dry-run",), ("--for-sharing",)):
            with self.subTest(args=args):
                res = self._export(*args)
                self.assertEqual(res.returncode, 0, res.stderr)
                self.assertIn(named + b"\n", res.stderr)
                self.assertNotIn(b"/home/demo", res.stdout + res.stderr)
        res = self._export()
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn(named + b" (/home/demo/private)", res.stderr)

    def test_set_named_by_another_section_is_refused_without_writing(self):
        apps = os.path.join(self.env["XDG_DATA_HOME"], "applications")
        os.makedirs(apps, exist_ok=True)
        with open(os.path.join(apps, "org.plasmafusion.pair-a1b2c3d4e5f6.desktop"), "w", encoding="utf-8") as f:
            f.write(
                "[Desktop Entry]\nType=Application\nName=Pair\n"
                "X-PlasmaFusion-PairLeft=org.kde.dolphin.desktop\n"
                f"X-PlasmaFusion-PairRight={SHARE_SET_DESKTOP}\n"
                "X-PlasmaFusion-PairShare=0.5\n"
            )
        dest = os.path.join(self.out, "share.json")
        res = self._export(dest, "--for-sharing")
        self.assertEqual(res.returncode, 1, res.stderr)
        self.assertIn(b"app-pairs", res.stderr)
        _assert_no_share_markers(self, res.stdout + res.stderr, SHARE_SET_MARKERS, "error output")
        self.assertFalse(os.path.exists(dest))
        res = self._export(dest, "--for-sharing", "--include-workspace-sets")
        self.assertEqual(res.returncode, 0, res.stderr)

    def test_write_failure_names_the_file_only_for_a_full_backup(self):
        dest = os.path.join(self.out, "no-such-dir-q7x", "share.json")
        res = self._export(dest, "--for-sharing")
        self.assertEqual(res.returncode, 1, res.stderr)
        self.assertIn(b"cannot write the file", res.stderr)
        _assert_no_share_markers(self, res.stdout + res.stderr, (self.tmp, "no-such-dir-q7x"), "sharing write failure")
        res = self._export(dest)
        self.assertEqual(res.returncode, 1, res.stderr)
        self.assertIn(dest.encode("utf-8"), res.stderr, "a full backup's message is unchanged")
        self.assertFalse(os.path.exists(os.path.dirname(dest)))

    def test_help_names_sharing_and_preview(self):
        res = self._export("--help")
        self.assertEqual(res.returncode, 0, res.stderr)
        text = res.stdout.decode("utf-8")
        for option in ("--for-sharing", "--include-snippets", "--include-workspace-sets", "--dry-run"):
            self.assertIn(option, text)

    def test_import_of_a_sharing_export_keeps_the_recipients_snippets_and_sets(self):
        dest = os.path.join(self.out, "share.json")
        res = self._export(dest, "--for-sharing")
        self.assertEqual(res.returncode, 0, res.stderr)

        recipient = os.path.join(self.tmp, "recipient")
        os.makedirs(recipient)
        renv = _base_env(recipient, self.pkg)
        rcfg = renv["XDG_CONFIG_HOME"]
        own_snippets = json.dumps([{"id": "own", "title": "Own", "tags": [], "body": "recipient text"}])
        with open(os.path.join(rcfg, "plasma-org.kde.plasma.desktop-appletsrc"), "w", encoding="utf-8") as f:
            f.write(
                "[Containments][7]\nlocation=3\nplugin=org.kde.panel\n\n"
                "[Containments][7][Applets][8]\nplugin=org.plasmafusion.quicksettings\n\n"
                "[Containments][7][Applets][8][Configuration][General]\n"
                f"tileOrder=wifi\nclipboardSnippets={own_snippets}\n"
            )
        own_store = {"version": 1, "sets": [{
            "id": "recipient-set", "name": "Recipient", "desktopEntry": False,
            "apps": [{"desktopId": "org.kde.dolphin.desktop", "desktop": 1, "screen": "", "x": 0.0, "y": 0.0, "width": 1.0, "height": 1.0}],
        }]}
        store_path = os.path.join(rcfg, "plasmafusion-workspacesets.json")
        with open(store_path, "w", encoding="utf-8") as f:
            json.dump(own_store, f)
        with open(store_path, "rb") as f:
            store_before = f.read()

        res = _run_cli(self.pkg, renv, "import", dest)
        self.assertEqual(res.returncode, 0, res.stderr)
        with open(store_path, "rb") as f:
            self.assertEqual(f.read(), store_before, "the recipient's Workspace Sets stay as they were")
        with open(os.path.join(rcfg, "plasma-org.kde.plasma.desktop-appletsrc"), encoding="utf-8") as f:
            appletsrc = f.read()
        self.assertIn("recipient text", appletsrc, "the recipient's snippets stay as they were")
        self.assertIn("tileOrder=wifi,bluetooth,vpn", appletsrc, "the shared tile layout is applied")


@unittest.skipUnless(
    all(shutil.which(cmd) for cmd in ("dbus-run-session", "busctl", "node")),
    "requires dbus-run-session, busctl, and node",
)
class SharingExportOnlineTests(unittest.TestCase):
    """Sharing exports with panels read from a stand-in plasmashell on a private bus."""

    _run_on_private_bus = OnlineSessionTests._run_on_private_bus

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="pf-profile-io-share-on-")
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.pkg = _build_fake_pkg(self.tmp)
        _seed_share_state(_base_env(self.tmp, self.pkg))
        self.mock_layout = {
            "knownWidgetTypes": ["org.plasmafusion.quicksettings"],
            "desktops": [{"id": 1, "widgets": []}],
            "panels": [{"id": 2, "location": "top", "widgets": [
                {"id": 4, "type": "org.plasmafusion.quicksettings", "config": {"General": {
                    "sharedRevision": "5", "tileOrder": "wifi,bluetooth,vpn",
                    "clipboardSnippets": _share_snippets_json(),
                }}},
            ]}],
        }

    def _stub_export_layout(self, layout):
        lnf_layouts = os.path.join(self.pkg, "share", "plasma", "look-and-feel", "org.plasmafusion.dark.desktop",
                                   "contents", "layouts")
        with open(os.path.join(lnf_layouts, "export-layout.js"), "w", encoding="utf-8") as f:
            f.write(f"print(JSON.stringify({json.dumps(layout)}));\n")

    def test_sharing_export_removes_nested_references_and_keeps_full_backup(self):
        self._stub_export_layout(_share_layout())
        cli = os.path.join(self.pkg, "bin", "plasma-fusion")
        full = os.path.join(self.tmp, "full.json")
        share = os.path.join(self.tmp, "share.json")
        preview = os.path.join(self.tmp, "preview.txt")
        unwritten = os.path.join(self.tmp, "unwritten.json")
        body = f"""
bash "{cli}" export "{full}"
bash "{cli}" export "{share}" --for-sharing 2>"{share}.err"
bash "{cli}" export "{unwritten}" --for-sharing --dry-run >"{preview}" 2>"{preview}.err"
"""
        proc, _lay, _kga, _calls = self._run_on_private_bus(self.mock_layout, {"components": {}}, body)
        self.assertEqual(proc.returncode, 0, f"STDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}")

        with open(full, "rb") as f:
            full_bytes = f.read()
        full_doc = json.loads(full_bytes)
        self.assertEqual(full_doc["snippets"][0]["body"], "SnipBodyQ7x")
        self.assertEqual(full_doc["workspaceSets"][0]["name"], "WsNameQ7x")
        self.assertIn(SHARE_SET_DESKTOP, full_bytes.decode("utf-8"), "a full backup keeps the pins")
        self.assertIn("QkLabelQ7x", full_bytes.decode("utf-8"), "a full backup keeps the Quick Keys")

        with open(share, "rb") as f:
            share_bytes = f.read()
        _assert_no_share_markers(self, share_bytes, SHARE_SNIPPET_MARKERS + SHARE_SET_MARKERS, "sharing export")
        doc = json.loads(share_bytes)
        self.assertNotIn("snippets", doc)
        self.assertNotIn("workspaceSets", doc)
        dock = doc["layout"]["panels"][1]["widgets"][0]["config"][0]["keys"]
        self.assertIn("applications:org.plasmafusion.pair-112233445566.desktop", dock["launchers"])
        self.assertIn("file:///home/demo/notes\\,draft.txt", dock["launchers"])
        launcher = doc["layout"]["panels"][0]["widgets"][0]["config"][0]["keys"]
        self.assertEqual([k["key"] for k in json.loads(launcher["quickKeys"])], ["ed", "wx"])
        with open(share + ".err", encoding="utf-8") as f:
            self.assertIn("can contain personal details", f.read())

        with open(preview, encoding="utf-8") as f:
            text = f.read()
        with open(preview + ".err", encoding="utf-8") as f:
            err = f.read()
        self.assertIn("[dry-run] layout: 2 panel(s), 3 widget(s) would export (6 Workspace Set reference(s) removed)", text)
        _assert_no_share_markers(self, text + err, SHARE_SNIPPET_MARKERS + SHARE_SET_MARKERS + (self.tmp,), "preview")
        self.assertFalse(os.path.exists(unwritten))

    def test_sharing_round_trip_keeps_the_recipients_snippets_and_sets(self):
        """Export for sharing, then import on a desktop with its own snippets and Workspace Sets.

        The stand-in shell cannot make panels, so the import-layout.js stand-in empties the
        recipient's panels in its remove step and builds the file's widgets, with their settings,
        in them in its add step: the recipient's Quick Settings widget and its snippets are gone
        until the import gives them back.
        """
        self._stub_export_layout(_share_layout())
        lnf_layouts = os.path.join(self.pkg, "share", "plasma", "look-and-feel", "org.plasmafusion.dark.desktop",
                                   "contents", "layouts")
        with open(os.path.join(lnf_layouts, "import-layout.js"), "w", encoding="utf-8") as f:
            f.write(
                'var ps = panels();\n'
                'if (PHASE === "remove") {\n'
                '  for (var i = 0; i < ps.length; ++i) {\n'
                '    var ws = ps[i].widgets();\n'
                '    for (var j = ws.length - 1; j >= 0; --j) ws[j].remove();\n'
                '  }\n'
                '  print(JSON.stringify({ removed: ps.length }));\n'
                '} else {\n'
                '  var made = 0;\n'
                '  for (var i = 0; i < LAYOUT.panels.length && i < ps.length; ++i) {\n'
                '    var want = LAYOUT.panels[i].widgets;\n'
                '    for (var j = 0; j < want.length; ++j) {\n'
                '      var w = ps[i].addWidget(want[j].type);\n'
                '      ++made;\n'
                '      for (var g = 0; g < want[j].config.length; ++g) {\n'
                '        w.currentConfigGroup = want[j].config[g].group;\n'
                '        for (var k in want[j].config[g].keys) w.writeConfig(k, want[j].config[g].keys[k]);\n'
                '      }\n'
                '    }\n'
                '  }\n'
                '  print(JSON.stringify({ panels: LAYOUT.panels.length, widgets: made, screens: screenCount, '
                'notInstalled: [], leftOut: 0, keys: [] }));\n'
                '}\n'
            )
        self.mock_layout["panels"].append({"id": 5, "location": "bottom", "widgets": [
            {"id": 6, "type": "org.plasmafusion.dock", "config": {"General": {"launchers": "applications:org.kde.kcalc.desktop"}}},
        ]})

        # The sender's Workspace Sets live in their own configuration; the receiver's are here.
        sender = os.path.join(self.tmp, "sender")
        sender_env = _base_env(sender, self.pkg)
        _seed_share_state(sender_env)
        recipient_cfg = os.path.join(self.tmp, "config")
        os.unlink(os.path.join(recipient_cfg, "plasmafusion-workspacesets.json"))
        own_store = {"version": 1, "sets": [{
            "id": "recipient-set", "name": "Recipient", "desktopEntry": True,
            "apps": [{"desktopId": "org.kde.dolphin.desktop", "desktop": 1, "screen": "", "x": 0.0, "y": 0.0, "width": 1.0, "height": 1.0}],
        }]}
        store = os.path.join(recipient_cfg, "plasmafusion-workspacesets.json")
        with open(store, "w", encoding="utf-8") as f:
            json.dump(own_store, f)
        apps = os.path.join(self.tmp, "data", "applications")
        os.makedirs(apps, exist_ok=True)
        own_entry = os.path.join(apps, "org.plasmafusion.workspaceset-recipient-set.desktop")
        with open(own_entry, "w", encoding="utf-8") as f:
            f.write("[Desktop Entry]\nType=Application\nName=Recipient\nX-PlasmaFusion-WorkspaceSet=recipient-set\n")
        with open(store, "rb") as f:
            store_before = f.read()
        with open(own_entry, "rb") as f:
            entry_before = f.read()

        own_snippets = json.dumps([{"id": "own", "title": "Own", "tags": [], "body": "recipient text"}])
        become_recipient = os.path.join(self.tmp, "recipient.js")
        with open(become_recipient, "w", encoding="utf-8") as f:
            f.write(
                'var w = panels()[0].widgets("org.plasmafusion.quicksettings")[0];\n'
                'w.currentConfigGroup = ["General"];\n'
                'w.writeConfig("tileOrder", "wifi");\n'
                f'w.writeConfig("clipboardSnippets", {json.dumps(own_snippets)});\n'
                'print("ok");\n'
            )
        cli = os.path.join(self.pkg, "bin", "plasma-fusion")
        share = os.path.join(self.tmp, "share.json")
        body = f"""
XDG_CONFIG_HOME="{sender_env['XDG_CONFIG_HOME']}" XDG_DATA_HOME="{sender_env['XDG_DATA_HOME']}" \\
XDG_STATE_HOME="{sender_env['XDG_STATE_HOME']}" bash "{cli}" export "{share}" --for-sharing
busctl --user call org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell evaluateScript s "$(cat "{become_recipient}")" >/dev/null
bash "{cli}" import "{share}"
"""
        proc, layout_path, _kga, _calls = self._run_on_private_bus(self.mock_layout, {"components": {}}, body)
        self.assertEqual(proc.returncode, 0, f"STDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}")

        with open(share, "rb") as f:
            shared = json.loads(f.read())
        self.assertIn("layout", shared)
        self.assertIn("quickSettings", shared)
        with open(layout_path, encoding="utf-8") as f:
            desktop = json.load(f)
        top = desktop["panels"][0]["widgets"]
        self.assertEqual([w["type"] for w in top], ["org.plasmafusion.launcher", "org.plasmafusion.quicksettings"])
        qs = top[1]["config"]["General"]
        self.assertEqual(json.loads(qs["clipboardSnippets"]), json.loads(own_snippets), "the recipient's snippets stay")
        self.assertEqual(qs["tileOrder"], "wifi,bluetooth,vpn", "the shared tile layout is applied")
        self.assertEqual([k["key"] for k in json.loads(top[0]["config"]["General"]["quickKeys"])], ["ed", "wx"])
        dock = desktop["panels"][1]["widgets"][0]
        self.assertEqual(dock["type"], "org.plasmafusion.dock")
        self.assertIn("applications:org.plasmafusion.pair-112233445566.desktop", dock["config"]["General"]["launchers"])
        self.assertNotIn("org.kde.kcalc.desktop", dock["config"]["General"]["launchers"], "the shared panels replace the old")
        _assert_no_share_markers(self, json.dumps(desktop, ensure_ascii=False), SHARE_SNIPPET_MARKERS + SHARE_SET_MARKERS,
                                 "recipient desktop")
        with open(store, "rb") as f:
            self.assertEqual(f.read(), store_before, "the recipient's Workspace Sets stay")
        with open(own_entry, "rb") as f:
            self.assertEqual(f.read(), entry_before, "the recipient's set entry stays")
        self.assertEqual(sorted(os.listdir(apps)), ["org.plasmafusion.workspaceset-recipient-set.desktop"])

    def test_reference_that_cannot_be_filtered_fails_without_writing(self):
        layout = _share_layout()
        layout["panels"][1]["widgets"].append({"type": "org.kde.plasma.icon", "shortcut": "", "config": [
            {"group": ["General"], "keys": {"url": f"applications:{SHARE_SET_DESKTOP}"}},
        ]})
        self._stub_export_layout(layout)
        cli = os.path.join(self.pkg, "bin", "plasma-fusion")
        share = os.path.join(self.tmp, "share.json")
        included = os.path.join(self.tmp, "included.json")
        body = f"""
printf 'earlier export\\n' >"{share}"
rc=0
bash "{cli}" export "{share}" --for-sharing 2>"{share}.err" || rc=$?
test "$rc" = 1
rc=0
bash "{cli}" export --for-sharing --dry-run >/dev/null 2>&1 || rc=$?
test "$rc" = 1
bash "{cli}" export "{included}" --for-sharing --include-workspace-sets
"""
        proc, _lay, _kga, _calls = self._run_on_private_bus(self.mock_layout, {"components": {}}, body)
        self.assertEqual(proc.returncode, 0, f"STDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}")
        with open(share, "rb") as f:
            self.assertEqual(f.read(), b"earlier export\n", "a refused export leaves the destination unchanged")
        with open(share + ".err", encoding="utf-8") as f:
            err = f.read()
        self.assertIn("org.kde.plasma.icon", err)
        _assert_no_share_markers(self, err, SHARE_SET_MARKERS, "error output")
        with open(included, encoding="utf-8") as f:
            self.assertEqual(json.load(f)["workspaceSets"][0]["id"], "wsslugq7x")

    def test_refusal_and_preview_repeat_no_setting_name_or_widget_type_from_the_panels(self):
        # A panel or widget setting named after a set (or with personal text) that names one:
        # --dry-run and the export are refused, nothing is written, no name is repeated.
        cli = os.path.join(self.pkg, "bin", "plasma-fusion")
        stub = os.path.join(self.pkg, "share", "plasma", "look-and-feel", "org.plasmafusion.dark.desktop",
                            "contents", "layouts", "export-layout.js")
        share = os.path.join(self.tmp, "share.json")
        layouts = _share_private_name_layouts()
        lines = [f"printf 'earlier export\\n' >\"{share}\""]
        for index, layout in enumerate(layouts):
            source = os.path.join(self.tmp, f"export-layout-{index}.js")
            with open(source, "w", encoding="utf-8") as f:
                f.write(f"print(JSON.stringify({json.dumps(layout)}));\n")
            out = os.path.join(self.tmp, f"names-{index}")
            lines += [
                f'cp "{source}" "{stub}"',
                f'rc=0; bash "{cli}" export --for-sharing --dry-run >"{out}.preview" 2>&1 || rc=$?; echo "$rc" >"{out}.rc"',
                f'rc=0; bash "{cli}" export "{share}" --for-sharing >"{out}.export" 2>&1 || rc=$?; echo "$rc" >>"{out}.rc"',
            ]
        proc, _lay, _kga, _calls = self._run_on_private_bus(self.mock_layout, {"components": {}}, "\n".join(lines) + "\n")
        self.assertEqual(proc.returncode, 0, f"STDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}")
        for index in range(len(layouts)):
            out = os.path.join(self.tmp, f"names-{index}")
            with self.subTest(layout=index):
                with open(f"{out}.rc", encoding="utf-8") as f:
                    self.assertEqual(f.read().split(), ["1", "1"], "the preview and the export are refused")
                for kind in ("preview", "export"):
                    with open(f"{out}.{kind}", encoding="utf-8") as f:
                        text = f.read()
                    self.assertIn("cannot export for sharing", text)
                    _assert_no_share_markers(self, text, SHARE_PRIVATE_NAME_MARKERS, f"{kind} output")
        with open(share, "rb") as f:
            self.assertEqual(f.read(), b"earlier export\n", "a refused export leaves the destination unchanged")

    def test_quick_keys_nested_too_deep_are_refused_without_a_traceback(self):
        cli = os.path.join(self.pkg, "bin", "plasma-fusion")
        stub = os.path.join(self.pkg, "share", "plasma", "look-and-feel", "org.plasmafusion.dark.desktop",
                            "contents", "layouts", "export-layout.js")
        share = os.path.join(self.tmp, "share.json")
        lines = [f"printf 'earlier export\\n' >\"{share}\""]
        for index, raw in enumerate(SHARE_DEEP_QUICK_KEYS):
            layout = _share_layout()
            layout["panels"][0]["widgets"][0]["config"][0]["keys"]["quickKeys"] = raw
            source = os.path.join(self.tmp, f"export-layout-deep-{index}.js")
            with open(source, "w", encoding="utf-8") as f:
                f.write(f"print(JSON.stringify({json.dumps(layout)}));\n")
            out = os.path.join(self.tmp, f"deep-{index}")
            lines += [
                f'cp "{source}" "{stub}"',
                f'rc=0; bash "{cli}" export --for-sharing --dry-run >"{out}.preview" 2>&1 || rc=$?; echo "$rc" >"{out}.rc"',
                f'rc=0; bash "{cli}" export "{share}" --for-sharing >"{out}.export" 2>&1 || rc=$?; echo "$rc" >>"{out}.rc"',
            ]
        proc, _lay, _kga, _calls = self._run_on_private_bus(self.mock_layout, {"components": {}}, "\n".join(lines) + "\n")
        self.assertEqual(proc.returncode, 0, f"STDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}")
        for index in range(len(SHARE_DEEP_QUICK_KEYS)):
            out = os.path.join(self.tmp, f"deep-{index}")
            with self.subTest(depth=index):
                with open(f"{out}.rc", encoding="utf-8") as f:
                    self.assertEqual(f.read().split(), ["1", "1"], "the preview and the export are refused")
                for kind in ("preview", "export"):
                    with open(f"{out}.{kind}", encoding="utf-8") as f:
                        text = f.read()
                    self.assertIn("cannot export for sharing", text)
                    self.assertIn("quickKeys setting cannot be read", text)
                    self.assertNotIn("Traceback", text)
                    self.assertLess(len(text), 1000, "one line, not the value")
        with open(share, "rb") as f:
            self.assertEqual(f.read(), b"earlier export\n", "a refused export leaves the destination unchanged")


if __name__ == "__main__":
    unittest.main(verbosity=2)
