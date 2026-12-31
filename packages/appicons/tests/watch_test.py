# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Watch detection for user hicolor PWA icons (Chrome, Chromium, Brave, Edge, Vivaldi): creating,
# overwriting in place, replacing, or deleting a PNG under ~/.local/share/icons/hicolor/*/apps
# changes signature() and wakes Inotify, while Plasma Fusion's own output writes under
# PlasmaFusion/ and PlasmaFusion-Dark/ never change signature() or trigger Inotify (no self-loop).
# Standard library only.
# Usage: python3 watch_test.py <path to plasma-fusion-app-icons>
import importlib.machinery, importlib.util, io, os, pathlib, select, sys, tempfile
from unittest.mock import patch


def check_retry(tool, failure, fails):
    elapsed = 0
    attempts = []

    def sleep(seconds):
        nonlocal elapsed
        elapsed += seconds

    def refresh(cmd, timeout):
        attempts.append(elapsed)
        if len(attempts) > 2:
            raise AssertionError("refresh repeated after successful recovery")
        if len(attempts) == 1:
            if isinstance(failure, Exception):
                raise failure
            return tool.subprocess.CompletedProcess(cmd, failure)
        return tool.subprocess.CompletedProcess(cmd, 0)

    with (patch.object(tool, "Inotify") as notify, patch.object(tool.signal, "signal"),
          patch.object(tool.time, "sleep", sleep), patch.object(tool.subprocess, "run", refresh)):
        notify.return_value.wait.side_effect = [None, None, StopIteration]
        try:
            tool.watch()
        except StopIteration:
            pass
    if attempts != [0, 30]:
        fails.append(f"expected one delayed retry then idle after {failure}, got {attempts}")


def run():
    with tempfile.TemporaryDirectory() as d:
        d = pathlib.Path(d)
        for k, sub in (("XDG_DATA_HOME", "data"), ("XDG_STATE_HOME", "state"), ("XDG_CONFIG_HOME", "config")):
            os.environ[k] = str(d / sub)
        os.environ["XDG_DATA_DIRS"] = str(d / "system")
        os.environ["HOME"] = str(d)

        loader = importlib.machinery.SourceFileLoader("appicons", sys.argv[1])
        spec = importlib.util.spec_from_loader("appicons", loader)
        tool = importlib.util.module_from_spec(spec)
        loader.exec_module(tool)
        tool.FLATPAK = []

        data = d / "data"
        (d / "config").mkdir(parents=True)
        (d / "config/plasmafusionrc").write_text("[Icons]\nAppIcons=familiar\n")
        (data / "applications").mkdir(parents=True)
        for theme in tool.THEMES:
            (data / "icons" / theme / "apps/scalable").mkdir(parents=True)
        (data / "icons" / tool.THEMES[0] / "designed-apps.txt").write_text("org.kde.kate\n")
        hicolor = data / "icons/hicolor"
        apps_256 = hicolor / "256x256/apps"
        apps_256.mkdir(parents=True)

        fails = []
        watched = tool.watch_paths()
        if watched[-1] != tool.CONFIG / "plasmafusionrc":
            fails.append(f"plasmafusionrc must remain last in watch_paths(), got {watched[-1]}")
        if hicolor not in watched:
            fails.append("watch_paths() does not include user hicolor root")
        if apps_256 not in watched or (hicolor / "scalable/apps") not in watched:
            fails.append("watch_paths() does not include user hicolor app-icon subdirectories")

        forbidden = {
            data / "icons",
            data / "icons" / tool.THEMES[0] / "apps",
            data / "icons" / tool.THEMES[0] / "apps/scalable",
            data / "icons" / tool.THEMES[1],
            data / "icons" / tool.THEMES[1] / "apps",
            data / "icons" / tool.THEMES[1] / "apps/scalable",
            tool.STATE,
        }
        overlap = forbidden.intersection(watched)
        if overlap:
            fails.append(f"watch_paths() watches output directory (self-loop risk): {sorted(str(p) for p in overlap)}")

        # Chrome writes .desktop first, then writes the PWA PNG under hicolor slightly later.
        pwa_id = "chrome-agimnkijcaahngcdmfeangaknmldooml-Default"
        (data / "applications" / f"{pwa_id}.desktop").write_text(
            f"[Desktop Entry]\nType=Application\nName=YouTube\nIcon={pwa_id}\n"
        )
        if pwa_id in tool.wanted():
            fails.append("wanted() unexpectedly found PWA icon before PNG was written")

        sig0 = tool.signature()
        png = apps_256 / f"{pwa_id}.png"
        png.write_bytes(b"png-v1")
        os.utime(png, ns=(1_700_000_000_000_000_000, 1_700_000_000_000_000_000))
        sig1 = tool.signature()
        if sig1 == sig0:
            fails.append("creating PWA PNG under hicolor/256x256/apps did not change signature()")
        want = tool.wanted()
        if pwa_id not in want or tool.app_tile_name(pwa_id) not in want:
            fails.append(f"wanted() missed newly created PWA icon: {sorted(want)}")

        # In-place overwrite updates the file's mtime without changing the directory's mtime.
        dir_stat = apps_256.stat()
        png.write_bytes(b"png-v2-updated")
        os.utime(png, ns=(1_700_000_005_000_000_000, 1_700_000_005_000_000_000))
        os.utime(apps_256, ns=(dir_stat.st_atime_ns, dir_stat.st_mtime_ns))
        sig2 = tool.signature()
        if sig2 == sig1:
            fails.append("in-place overwrite of PWA PNG under hicolor did not change signature()")

        # Atomic replacement via rename.
        tmp_png = apps_256 / f"{pwa_id}.png.new"
        tmp_png.write_bytes(b"png-v3-atomic")
        os.utime(tmp_png, ns=(1_700_000_010_000_000_000, 1_700_000_010_000_000_000))
        tmp_png.replace(png)
        sig3 = tool.signature()
        if sig3 == sig2:
            fails.append("atomic replacement of PWA PNG under hicolor did not change signature()")

        # Deleting a PWA PNG.
        png.unlink()
        sig4 = tool.signature()
        if sig4 == sig3:
            fails.append("deleting PWA PNG under hicolor did not change signature()")

        # Creating a brand-new size directory (512x512/apps) that did not exist before.
        apps_512 = hicolor / "512x512/apps"
        apps_512.mkdir(parents=True)
        vivaldi_png = apps_512 / "vivaldi-mpnpojknpmmopombnjdcgaaiekajbnjb-Default.png"
        vivaldi_png.write_bytes(b"vivaldi-png")
        sig5 = tool.signature()
        if sig5 == sig4:
            fails.append("creating new hicolor/512x512/apps PNG did not change signature()")

        # Self-loop check with real Inotify: writing Plasma Fusion's own generated icons and record
        # must neither change signature() nor queue any inotify event.
        notify = tool.Inotify()
        try:
            sig_steady = tool.signature()
            notify.arm([pathlib.Path(p) for p, _ in sig_steady[:-1]] + [tool.CONFIG])
            familiar_svg = tool.MARK + "<svg/>"
            for theme in tool.THEMES:
                tool.write_icon(theme, pwa_id, familiar_svg)
                tool.write_icon(theme, tool.app_tile_name(pwa_id), familiar_svg)
                tool.write_icon(theme, tool.MARKER, tool.MARKER_SVG)
            tool.save_record({"version": tool.VERSION, "mode": "familiar", "icons": {pwa_id: {"src": str(png), "mtime": 1}}})
            for theme in tool.THEMES:
                tool.drop_icon(theme, pwa_id)

            if tool.signature() != sig_steady:
                fails.append("writing Plasma Fusion output icons changed signature() (self-loop!)")
            ready, _, _ = select.select([notify.fd], [], [], 0.05)
            if ready:
                fails.append("writing Plasma Fusion output icons triggered Inotify (self-loop!)")

            # Writing a new PWA PNG into hicolor wakes Inotify immediately.
            png.write_bytes(b"png-inotify-1")
            ready, _, _ = select.select([notify.fd], [], [], 0.5)
            if not ready:
                fails.append("creating PWA PNG under hicolor/256x256/apps did not wake Inotify")
            else:
                notify.wait(0)

            # Overwriting the PWA PNG in place also wakes Inotify immediately.
            png.write_bytes(b"png-inotify-2")
            ready, _, _ = select.select([notify.fd], [], [], 0.5)
            if not ready:
                fails.append("in-place overwrite of PWA PNG under hicolor/256x256/apps did not wake Inotify")
        finally:
            os.close(notify.fd)

        # Subsecond overwrite within the same wall-clock second must change wanted() mtime (ns)
        # AND legacy second-precision records must be treated as stale by refresh().
        os.utime(png, ns=(1700000000_100_000_000, 1700000000_100_000_000))
        w1 = tool.wanted()
        m1 = w1.get(pwa_id, {}).get("mtime")
        m1_app = w1.get(tool.app_tile_name(pwa_id), {}).get("mtime")
        if m1 != 1700000000_100_000_000 or m1_app != 1700000000_100_000_000:
            fails.append(f"wanted() did not record nanosecond mtime: {m1!r}, {m1_app!r}")
        os.utime(png, ns=(1700000000_600_000_000, 1700000000_600_000_000))
        w2 = tool.wanted()
        m2 = w2.get(pwa_id, {}).get("mtime")
        if m2 != 1700000000_600_000_000 or m2 == m1:
            fails.append(f"same-second subsecond overwrite did not update wanted() mtime: {m1!r} -> {m2!r}")
        # Verify refresh(dry=True) marks both subsecond-stale and legacy second-precision records dirty.
        for theme in tool.THEMES:
            tool.write_icon(theme, pwa_id, tool.MARK + "<svg/>")
            tool.write_icon(theme, tool.app_tile_name(pwa_id), tool.MARK + "<svg/>")
            tool.write_icon(theme, tool.MARKER, tool.MARKER_SVG)
        tool.save_record({
            "version": tool.VERSION,
            "mode": "familiar",
            "icons": {
                pwa_id: {"src": str(png), "mtime": 1700000000_100_000_000},
                tool.app_tile_name(pwa_id): {"src": str(png), "mtime": 1700000000},
            },
        })
        orig_stdout = sys.stdout
        buf = io.StringIO()
        try:
            sys.stdout = buf
            tool.refresh(force=False, dry=True)
        finally:
            sys.stdout = orig_stdout
        if "would build 2," not in buf.getvalue():
            fails.append(f"refresh(dry=True) did not rebuild subsecond/legacy mtime records: {buf.getvalue()!r}")

        check_retry(tool, 1, fails)
        check_retry(tool, tool.subprocess.TimeoutExpired("refresh", 600), fails)
        for f in fails:
            print("app-icons watch test:", f, file=sys.stderr)
        if fails:
            sys.exit(1)
        print("app-icons watch test: hicolor PWA updates detected via signature and Inotify without self-loop")


if __name__ == "__main__":
    run()
