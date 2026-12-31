# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Names the theme draws with a designed tile (designed-apps.txt) get no familiar icon; every other app
# also gets a per-app tile under its desktop id (path icons, generic Breeze names and names the theme
# hands back to Breeze only there); the
# backup of the file a familiar icon hides follows a redeployed theme: dropping the familiar icon
# puts the newest file back, or keeps a file that replaced it since. Standard library only.
# Usage: python3 designed_test.py <path to plasma-fusion-app-icons>
import importlib.machinery, importlib.util, os, pathlib, sys, tempfile
from unittest.mock import patch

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
    theme = tool.THEMES[0]
    root = data / "icons" / theme
    (root / "art").mkdir(parents=True)
    (root / "apps/scalable").mkdir(parents=True)
    for art in ("tile-old", "tile-new", "tile-app-kate"):
        (root / "art" / (art + ".svg")).write_text("<svg/>")
    (root / "designed-apps.txt").write_text("org.kde.kate\n")
    (data / "applications").mkdir(parents=True)
    (data / "icons/hicolor/scalable/apps").mkdir(parents=True)
    for did, icon in (("org.kde.kate", "org.kde.kate"), ("foo", "foo")):
        (data / "applications" / (did + ".desktop")).write_text(
            f"[Desktop Entry]\nType=Application\nName={did}\nIcon={icon}\n")
        (data / "icons/hicolor/scalable/apps" / (icon + ".svg")).write_text("<svg/>")

    # an app whose icon is a file path, and one naming a Breeze icon outside apps/ (Emoji Selector)
    (d / "art").mkdir()
    (d / "art/bar.png").write_text("png")
    (data / "applications/bar-app.desktop").write_text(
        "[Desktop Entry]\nType=Application\nName=bar\nIcon=" + str(d / "art/bar.png") + "\n")
    (data / "icons/breeze/preferences/32").mkdir(parents=True)
    (data / "icons/breeze/preferences/32/preferences-desktop-emoticons.svg").write_text("<svg/>")
    (data / "applications/org.kde.plasma.emojier.desktop").write_text(
        "[Desktop Entry]\nType=Application\nName=Emoji\nIcon=preferences-desktop-emoticons\n")

    # an app naming an icon the theme hands back to Breeze (KMail Import Wizard: kontact-import-wizard)
    (root / "index.theme").write_text("[Icon Theme]\nName=Test\n")
    (root / "breeze/actions/16").mkdir(parents=True)
    os.symlink("/usr/share/icons/breeze/actions/16/kontact-import-wizard.svg", root / "breeze/actions/16/kontact-import-wizard.svg")
    (data / "icons/hicolor/scalable/apps/kontact-import-wizard.svg").write_text("<svg/>")
    (data / "applications/org.kde.akonadiimportwizard.desktop").write_text(
        "[Desktop Entry]\nType=Application\nName=Import\nIcon=kontact-import-wizard\n")

    fails = []
    want = tool.wanted()
    expected = ["foo", "plasmafusion_app.bar_app", "plasmafusion_app.foo", "plasmafusion_app.org.kde.akonadiimportwizard",
                "plasmafusion_app.org.kde.plasma.emojier"]
    if sorted(want) != expected:
        fails.append(f"wanted() {sorted(want)}, expected {expected} (org.kde.kate is designed; the path icon, "
                     "the generic Breeze name and the handed-back name get a per-app tile only)")
    elif want["plasmafusion_app.bar_app"]["src"] != str((d / "art/bar.png").resolve()):
        fails.append("the per-app tile of a path icon does not use that file")

    path = tool.theme_file(theme, "foo")
    saved = tool.BACKUP / theme / "foo.svg"
    familiar = tool.MARK + "<svg/>"

    # a familiar icon hides the theme's link; dropping it puts the link back
    os.symlink("../../art/tile-old.svg", path)
    tool.write_icon(theme, "foo", familiar)
    if not tool.ours(path) or os.readlink(saved) != "../../art/tile-old.svg":
        fails.append("write_icon did not keep the theme's link as the backup")
    tool.drop_icon(theme, "foo")
    if not path.is_symlink() or os.readlink(path) != "../../art/tile-old.svg" or os.path.lexists(saved):
        fails.append("drop_icon did not put the theme's link back")

    # the theme is redeployed while the familiar icon is in place: the new link stays
    tool.write_icon(theme, "foo", familiar)
    path.unlink()
    os.symlink("../../art/tile-new.svg", path)
    tool.drop_icon(theme, "foo")
    if not path.is_symlink() or os.readlink(path) != "../../art/tile-new.svg":
        fails.append("drop_icon replaced a newer theme link with an old backup")
    if os.path.lexists(saved):
        fails.append("drop_icon kept an out-of-date backup")

    # rebuilt after a redeploy: the backup is the newest link
    tool.write_icon(theme, "foo", familiar)
    path.unlink()
    os.symlink("../../art/tile-old.svg", path)          # older art written over it, e.g. a rollback
    tool.write_icon(theme, "foo", familiar)
    if os.readlink(saved) != "../../art/tile-old.svg":
        fails.append("write_icon kept an older backup instead of the file it hid")

    # hicolor PWA icon updates change signature(), while PlasmaFusion output writes do not self-loop
    sig_before = tool.signature()
    tool.write_icon(theme, "foo", familiar)
    if tool.signature() != sig_before:
        fails.append("write_icon into PlasmaFusion changed signature() (self-loop)")
    pwa_dir = data / "icons/hicolor/256x256/apps"
    pwa_dir.mkdir(parents=True)
    (pwa_dir / "chrome-agimnkijcaahngcdmfeangaknmldooml-Default.png").write_bytes(b"png")
    if tool.signature() == sig_before:
        fails.append("new PWA PNG under hicolor/256x256/apps did not change signature()")

    tool.icons_changed = lambda: None
    tool.Painter = object
    tool.wanted = lambda: {"foo": want["foo"]}
    tool.compose = lambda painter, src: (familiar, {"kind": "tile"})
    tool.refresh(False, False)
    original = tool.load_record()["icons"]
    for name in ("foo", tool.MARKER):
        for t in tool.THEMES:
            output = tool.theme_file(t, name)
            output.unlink()
            tool.refresh(False, False)
            if not tool.ours(output):
                fails.append(f"refresh did not repair {t}/{name}")
                tool.write_icon(t, name, tool.MARKER_SVG if name == tool.MARKER else familiar)

    tool.compose = lambda painter, src: (None, None)
    tool.refresh(True, False)
    rec = tool.load_record()
    if rec["icons"] != original or rec["failed"] != ["foo"]:
        fails.append("failed redraw lost the previous record")
    if not all(tool.ours(tool.theme_file(t, "foo")) for t in tool.THEMES) or not saved.is_symlink():
        fails.append("failed redraw lost a familiar icon or its backup")
    tool.compose = lambda painter, src: (familiar, {"kind": "tile"})
    tool.refresh(False, False)
    if tool.load_record()["failed"]:
        fails.append("ordinary refresh did not retry a failed forced redraw")

    # Older versions recorded failed redraws only in 'failed'.
    tool.save_record(dict(rec, icons={}))
    tool.CONFIG.mkdir()
    (tool.CONFIG / "plasmafusionrc").write_text("[Icons]\nAppIcons=designs\n")
    unrelated = tool.theme_file(theme, "unrelated")
    unrelated.write_text("mine")
    tool.refresh(False, True)
    if not tool.ours(path) or not saved.is_symlink():
        fails.append("dry run changed the icon or backup")
    tool.refresh(False, False)
    if not path.is_symlink() or os.readlink(path) != "../../art/tile-old.svg" or os.path.lexists(saved):
        fails.append("designs did not restore the original link after a failed redraw")
    if tool.theme_file(tool.THEMES[1], "foo").exists() or unrelated.read_text() != "mine":
        fails.append("designs left a familiar icon or changed an unrelated file")
    for t in tool.THEMES:
        tool.write_icon(t, tool.MARKER, tool.MARKER_SVG)
    tool.save_record({"version": tool.VERSION, "mode": "familiar", "icons": {}})
    tool.refresh(False, False)
    if any(tool.theme_file(t, tool.MARKER).exists() for t in tool.THEMES):
        fails.append("designs left markers with no familiar icons")

    (tool.CONFIG / "plasmafusionrc").write_text("[Icons]\nAppIcons=familiar\n")
    tool.refresh(False, False)
    tool.compose = lambda painter, src: (None, None)
    tool.refresh(True, False)
    replacement = tool.theme_file(tool.THEMES[1], "foo")
    replacement.write_text("new design")
    (tool.CONFIG / "plasmafusionrc").write_text("[Icons]\nAppIcons=designs\n")
    tool.refresh(False, False)
    if not path.is_symlink() or replacement.read_text() != "new design" or tool.load_record()["icons"]:
        fails.append("designs did not restore the link and keep the newer design")

    config = tool.CONFIG / "plasmafusionrc"
    tool.compose = lambda painter, src: (familiar, {"kind": "tile"})
    write_icon = tool.write_icon

    def interrupt(t, name, svg):
        if t == tool.THEMES[1]:
            raise InterruptedError("second theme")
        write_icon(t, name, svg)

    for reset in ("designs", "uninstall"):
        config.write_text("[Icons]\nAppIcons=familiar\n")
        tool.wanted = lambda: {"new": want["foo"]}
        light, dark = [tool.theme_file(t, "new") for t in tool.THEMES]
        light.write_text("original")
        dark.write_text("untouched")
        with patch.object(tool, "write_icon", interrupt):
            try:
                tool.refresh(False, False)
            except InterruptedError:
                pass
        if not tool.ours(light) or dark.read_text() != "untouched":
            fails.append("fixture did not interrupt the refresh between themes")
        if reset == "designs":
            config.write_text("[Icons]\nAppIcons=designs\n")
        else:
            tool.wanted = lambda: {}
        tool.refresh(False, False)
        if light.read_text() != "original" or dark.read_text() != "untouched" or (tool.BACKUP / theme / "new.svg").exists():
            fails.append(f"{reset} left a partial tile or backup, or changed the other theme")

    tool.wanted = lambda: {"foo": want["foo"], "another": want["foo"]}
    with patch.object(tool, "save_record", wraps=tool.save_record) as save:
        tool.refresh(False, False)
    if save.call_count != 2 or tool.load_record().get("pending"):
        fails.append("refresh did not save and clear pending ownership once per batch")
    replacement.parent.rename(d / "removed-scalable")
    config.write_text("[Icons]\nAppIcons=designs\n")
    try:
        tool.refresh(False, False)
    except FileNotFoundError as e:
        fails.append(f"designs failed with missing theme directory: {e}")
    if not replacement.exists() or replacement.read_text() != "new design":
        fails.append("designs did not recreate the directory and restore its backup")

    for f in fails:
        print("app-icons designed test:", f, file=sys.stderr)
    if fails:
        sys.exit(1)
    print("app-icons designed test: designed names skipped; backups follow the theme")
