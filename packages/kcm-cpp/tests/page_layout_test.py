#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Test tooling (not installed): where the page's content column stands, rendered offscreen
(offscreen_preview.py --report) in System Settings' widths. In a window wider than the column
(560 px) the column stands in the middle of the page, as System Settings' own pages centre their
form (Kirigami.FormLayout), on a whole pixel; in a narrow one it takes the whole width.
Then the touchpad gestures group (offscreen_preview.py --gestures, board Gestures.dc.html): each
row shows the module's choice, a key in a drop-down sets the module's value, and the notes on
KWin's own gestures show on their rows while the module says KWin uses them, and a note under the
group while the snap script, which does the gestures, is off. And the dock's rows
(offscreen_preview.py --rows, --act; board DockSize.dc.html): Dock size and Group an app's windows
show the module's values and a click sets them, the magnified size reads +8 / +14 px; Dock position
(board DockPosition.dc.html) shows the module's edge with its note and a click sets it; Hide the top
bar automatically (board Island.dc.html) shows the module's value with its note and a click sets it.
And Export for sharing's preview (offscreen_preview.py --sharing): opened with the keyboard, it
shows each section's count with the two choices unchecked and the focus on the first; Space adds a
section; Escape, Cancel and a cancelled file picker drop the preview, Save Copy… saves through the
picker; a copy that cannot be made cannot be saved; it fits a narrow window and large text; Qt's
accessibility interface reads each row once, as its section with its count, in the order shown.

    tests/page_layout_test.py
"""
import json
import os
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))

failed = 0


def check(ok, what):
    global failed
    failed += not ok
    print(("PASS " if ok else "FAIL ") + what)


def preview(width, prefix, *extra, env_extra=None):
    env = None
    if env_extra:
        env = dict(os.environ)
        env.update(env_extra)
    with tempfile.TemporaryDirectory(prefix="pfkm-layout-") as tmp:
        out = subprocess.run([sys.executable, os.path.join(HERE, "offscreen_preview.py"), os.path.join(tmp, "page.png"), "dark",
                              "--width", str(width), "--height", "700", *extra],
                             capture_output=True, text=True, timeout=120, env=env)
    for line in out.stdout.splitlines():
        if line.startswith(prefix + " "):
            return json.loads(line[len(prefix) + 1:])
    raise SystemExit("no %s at %d px (rc %d):\n%s%s" % (prefix, width, out.returncode, out.stdout, out.stderr))


def report(width, env_extra=None):
    return preview(width, "REPORT", "--report", env_extra=env_extra)


def gestures(*extra):
    return preview(900, "REPORT_GESTURES", "--gestures", *extra)


def rows(*extra):
    r = preview(900, "REPORT_ROWS", "--rows", *extra)
    return {row["text"]: row for row in r["rows"]}, r["kcm"]


def notes(r):
    return [row["text"] for row in r["rows"] if row["note"]]


def sharing(action, *extra, width=900, height=700):
    """Export for sharing's preview (offscreen_preview.py --sharing): before ACTION, after it, and
    the page's QML warnings."""
    with tempfile.TemporaryDirectory(prefix="pfkm-layout-") as tmp:
        out = subprocess.run([sys.executable, os.path.join(HERE, "offscreen_preview.py"), os.path.join(tmp, "page.png"), "dark",
                              "--width", str(width), "--height", str(height), "--sharing", action, *extra],
                             capture_output=True, text=True, timeout=120)
    found = {}
    for line in out.stdout.splitlines():
        for prefix in ("REPORT_SHARING", "REPORT_SHARING_AFTER"):
            if line.startswith(prefix + " "):
                found[prefix] = json.loads(line[len(prefix) + 1:])
    if len(found) != 2:
        raise SystemExit("no sharing report for %s (rc %d):\n%s%s" % (action, out.returncode, out.stdout, out.stderr))
    warnings = [line for line in out.stdout.splitlines() if line.startswith("QML:")]
    return found["REPORT_SHARING"]["before"], found["REPORT_SHARING_AFTER"], warnings


def sharing_fits(state):
    g = state["geometry"]
    return (g is not None and g["x"] >= 0 and g["y"] >= 0 and g["x"] + g["width"] <= g["windowWidth"]
            and g["y"] + g["height"] <= g["windowHeight"])


def sharing_read_as_rows(state):
    """Whether a screen reader walking Qt's accessibility interface reads each row once, as its
    section with its count, in the order shown and right after the intro: no section name or count
    on its own. The rows are two columns of labels; without that, it read every section name first
    and then every count."""
    read = [node["name"] for node in state["accessible"] or [] if node["role"] == "StaticText"]
    rows = ["%s: %s" % row for row in zip(state["labels"], state["summaries"])]
    start = read.index(state["intro"]) + 1 if state["intro"] in read else 0
    return (bool(rows) and start > 0 and read[start:start + len(rows)] == rows
            and not any(text in read for text in state["labels"] + state["summaries"]))


def sharing_checks():
    sections = ["Settings", "Panels", "Shortcuts", "App Pairs", "Workspace Sets", "Desktop layouts", "Quick Settings",
                "Clipboard snippets"]
    tab = ["sharingIncludeSnippets", "sharingIncludeWorkspaceSets", "Save Copy…", "Cancel", "Close", "sharingIncludeSnippets"]
    before, after, warnings = sharing("show")
    check(before["open"] and before["title"] == "Export for Sharing" and before["labels"] == sections
          and before["summaries"][4] == "Left out (1 set)" and before["summaries"][7] == "Left out (1 snippet)"
          and "6 Workspace Set references removed" in before["summaries"][1],
          "sharing: the preview opens from the keyboard with every section's count, snippets and sets left out (%s)" % before)
    check([c["checked"] for c in before["checks"]] == [False, False] and all(c["enabled"] and c["visible"] for c in before["checks"])
          and before["saveEnabled"] is True and before["problem"] is None and before["calls"] == [["previewSharingExport"]],
          "sharing: both choices start unchecked, Save Copy… can be pressed (%s)" % before)
    check(before["tabOrder"] == tab, "sharing: the focus starts at the first choice; Tab: choices, Save Copy…, Cancel, Close (%s)"
          % before["tabOrder"])
    check(after["open"] and after["calls"] == [["previewSharingExport"]] and not warnings and sharing_fits(before),
          "sharing: left open, nothing else is called, the dialog is in the window, no QML warning (%s %s)" % (after, warnings))
    check(sharing_read_as_rows(before) and "Workspace Sets: Left out (1 set)" in [n["name"] for n in before["accessible"]],
          "sharing: a screen reader reads each section with its count, in order, nothing on its own (%s)" % before["accessible"])

    _, after, _ = sharing("toggle")
    check(after["include"] == {"snippets": True, "sets": True} and [c["checked"] for c in after["checks"]] == [True, True]
          and after["summaries"][4] == "1 set" and after["summaries"][7] == "1 snippet" and after["summaries"][1] == "2 panels, 3 widgets",
          "sharing: Space on each choice adds the section, and the preview shows it (%s)" % after)
    check(sharing_read_as_rows(after) and "Clipboard snippets: 1 snippet" in [n["name"] for n in after["accessible"]],
          "sharing: after the choices, a screen reader reads the new counts with their sections (%s)" % after["accessible"])
    for action in ("escape", "cancel", "picker-cancel"):
        _, after, _ = sharing(action)
        check(not after["open"] and not after["pickerOpen"] and after["calls"] == [["previewSharingExport"], ["cancelSharingExport"]]
              and after["pickerOpenedBySave"] == (action == "picker-cancel"),
              "sharing: %s drops the preview, and nothing is saved (%s)" % (action, after["calls"]))
    _, after, _ = sharing("save")
    check(not after["open"] and after["calls"] == [["previewSharingExport"],
                                                    ["exportForSharing", after["documents"] + "/plasma-fusion-settings-for-sharing.json"]],
          "sharing: Save Copy… and the file picker save the copy, by default in Documents (%s)" % after["calls"])
    _, after, _ = sharing("reopen")
    dropped = [["previewSharingExport"], ["cancelSharingExport"]]
    check((after["reopened"] or {}).get("open") is True and (after["reopened"] or {}).get("calls") == dropped + [["previewSharingExport"]]
          and not after["open"] and not after["pickerOpen"] and after["calls"] == dropped * 2,
          "sharing: the picker cancelled and the preview opened again before it closed: the new one's Cancel drops"
          " what it read (%s)" % after)
    # Save Copy… writes a file and sends nothing itself, but a synced or network folder it is
    # saved in can share it: the dialog says so, and does not promise that nothing is sent.
    check(before["intro"] is not None and "Save Copy… writes it to a local file" in before["intro"]
          and "a synced or network folder can share" in before["intro"] and "nothing is sent" not in before["intro"],
          "sharing: the preview says Save Copy… writes a local file, which a synced or network folder can share (%s)"
          % before["intro"])
    check(before["warning"] is not None and "can hold personal details" in before["warning"],
          "sharing: the preview still warns that other widget settings can hold personal details (%s)" % before["warning"])

    problem = "The org.kde.plasma.icon widget's url setting opens a Workspace Set in a way that cannot be removed safely."
    before, _, _ = sharing("show", "--state", "sharingProblemText=" + problem)
    check(before["problem"] == problem and before["saveEnabled"] is False,
          "sharing: a copy that cannot be made says why, and Save Copy… cannot be pressed (%s)" % before)
    read_as_rows = [before]
    before, _, _ = sharing("show", "--state", "sharingSetsReadable=false")
    check(before["summaries"][4] == "Left out (could not be read)" and before["checks"][1]["enabled"] is False
          and before["tabOrder"] == ["sharingIncludeSnippets", "Save Copy…", "Cancel", "Close", "sharingIncludeSnippets"],
          "sharing: Workspace Sets that cannot be read are left out and cannot be chosen (%s)" % before)
    read_as_rows.append(before)
    before, _, _ = sharing("show", "--state", "sharingQuickSettings=false")
    check(before["labels"] == sections[:6] and before["checks"][0]["visible"] is False
          and before["tabOrder"][0] == "sharingIncludeWorkspaceSets",
          "sharing: without a Quick Settings widget there is no snippets choice (%s)" % before)
    read_as_rows.append(before)
    for width, height, extra in ((420, 640, ()), (900, 700, ("--font-pt", "15"))):
        before, _, warnings = sharing("show", *extra, width=width, height=height)
        check(sharing_fits(before) and before["saveEnabled"] is True and not warnings,
              "sharing: the dialog fits a %d px window%s (%s %s)" % (width, " with large text" if extra else "", before["geometry"], warnings))
        read_as_rows.append(before)
    check(all(sharing_read_as_rows(state) for state in read_as_rows),
          "sharing: with a problem, unreadable sets, no Quick Settings, a 420 px window and 15 pt text, each row is read"
          " once with its count (%s)" % [state["accessible"] for state in read_as_rows if not sharing_read_as_rows(state)])


def main():
    # 1720: the content area of the owner's System Settings window; 900 and 640: smaller ones.
    for width in (1720, 900, 640):
        r = report(width)
        if r is None:
            check(False, "%d px: the page has its content column" % width)
            continue
        middle = r["x"] + r["width"] / 2
        check(r["width"] == 560 and abs(middle - r["parentWidth"] / 2) <= 0.5,
              "%d px: the 560 px column stands in the middle of the page (%s)" % (width, r))
        check(r["x"] == int(r["x"]), "%d px: on a whole pixel (x %s)" % (width, r["x"]))
    r = report(500)
    check(r is not None and r["x"] == 0 and r["width"] == r["parentWidth"],
          "500 px: the column takes the page's whole width (%s)" % r)

    r = gestures()
    check(r["choices"] == ["Overview", "Show desktop", "Nothing", "Nothing", "Launcher", "Show desktop"],
          "gestures: each row shows the module's choice (%s)" % r["choices"])
    check(notes(r) == [] and r["oneRow"] is True, "  no note while KWin uses none of them, the switch on (%s)" % r)
    check(r["snapOffNote"] is None, "  no note on the snap script while KWin loads it (%s)" % r["snapOffNote"])
    r = gestures("--state", "snapScriptOn=false")
    check(r["snapOffNote"] is not None and "do nothing" in r["snapOffNote"] and "KWin Scripts" in r["snapOffNote"],
          "  the snap script off: the group says the gestures do nothing and where it is turned on (%s)" % r["snapOffNote"])
    r = gestures("--state", "gestureSidewaysShared=true")
    check(notes(r) == ["Swipe right with three fingers"] and "left and right" in r["rows"][3]["note"],
          "  KWin's three fingers sideways: the note under the left and right rows (%s)" % notes(r))
    r = gestures("--state", "gestureUpDownShared=true", "desktopsInOneRow=false")
    check(notes(r) == ["Swipe down with three fingers"] and "up and down" in r["rows"][1]["note"] and r["oneRow"] is False,
          "  KWin's three fingers up and down: the note under the up and down rows (%s)" % notes(r))
    r = gestures("--key-dropdown", "2", "Down")
    check(r["kcm"]["gestureSwipeLeft"] == 1 and r["choices"][2] == "Overview",
          "  Down in the left row's drop-down sets the module's value to the next choice (%s)" % r["kcm"])
    r = gestures("--key-dropdown", "4", "End")
    check(r["kcm"]["gesturePinchIn"] == 8 and r["choices"][4] == "Snap layouts",
          "  End in the pinch-in row's drop-down: the last choice, Snap layouts (%s)" % r["kcm"])
    by, k = rows("--state", "dockSize=2", "groupWindows=false")
    size, group, magnified = by.get("Dock size"), by.get("Group an app's windows"), by.get("Magnified icon size")
    check(size is not None and size["labels"] == ["Small", "Medium", "Large"] and size["index"] == 2,
          "dock: Dock size shows the module's size, Large (%s)" % size)
    check(group is not None and group["checked"] is False and group["note"] == "Off: one icon for each window.",
          "  Group an app's windows shows off, with its note (%s)" % group)
    check(magnified is not None and magnified["labels"] == ["+8 px", "+14 px"] and magnified["index"] == 1,
          "  the magnified size as a step: +8 / +14 px, +14 chosen (62) (%s)" % magnified)
    by, k = rows("--act", "Dock size=0", "--act", "Group an app's windows")
    check(k["dockSize"] == 0 and k["groupWindows"] is False and by["Dock size"]["index"] == 0,
          "  a click on Small and on the switch sets the module's values (%s)" % k)
    by, k = rows("--act", "Magnified icon size=0")
    check(k["magnifiedSize"] == 56, "  +8 px is the Medium dock's 56 px (%s)" % k)
    by, k = rows("--state", "dockPosition=2")
    pos = by.get("Dock position")
    check(pos is not None and pos["labels"] == ["Bottom", "Left", "Right"] and pos["index"] == 2
          and pos["note"] == "In tablet mode the dock is at the bottom.",
          "  Dock position shows the module's edge, Right, with its note (%s)" % pos)
    by, k = rows("--act", "Dock position=1")
    check(k["dockPosition"] == 1 and by["Dock position"]["index"] == 1,
          "  a click on Left sets the module's value (%s)" % k)
    by, k = rows("--state", "topBarAutoHide=true")
    hide = by.get("Hide the top bar automatically")
    check(hide is not None and hide["checked"] is True and hide["note"].startswith("Move the pointer to the top of the screen"),
          "top bar: Hide the top bar automatically shows on, with its note (%s)" % hide)
    by, k = rows("--act", "Hide the top bar automatically")
    check(k["topBarAutoHide"] is True and by["Hide the top bar automatically"]["checked"] is True,
          "  a click turns it on (%s)" % k)
    by, k = rows("--state", "alwaysShowIsland=true")
    island = by.get("Always show the Live Activity pill")
    check(island is not None and island["objectName"] == "alwaysShowIslandRow"
          and island["checked"] is True and island["enabled"] is True
          and "floating island" in island["note"].lower(),
          "top bar: Always show the Live Activity pill shows on, with its note (%s)" % island)
    by, k = rows("--act", "Always show the Live Activity pill")
    check(k["alwaysShowIsland"] is True and by["Always show the Live Activity pill"]["checked"] is True,
          "  a click toggles alwaysShowIsland on (%s)" % k)
    by, k = rows("--state", "liveChipsAvailable=false")
    island_off = by.get("Always show the Live Activity pill")
    check(island_off is not None and island_off["enabled"] is False
          and "live chips" in island_off["note"].lower(),
          "  disabled with missing-widget note when live chips are absent (%s)" % island_off)
    by, k = rows("--state", "quickSettingsWidth=440")
    qsw = by.get("Quick Settings pop-up width")
    check(qsw is not None and qsw["objectName"] == "quickSettingsWidthRow" and qsw["value"] == 440
          and qsw["from"] == 356 and qsw["to"] == 560 and qsw["stepSize"] == 4 and qsw["suffix"] == " px"
          and qsw["enabled"] is True and "356" in qsw["note"] and "560" in qsw["note"],
          "quick settings: pop-up width spin row shows module value, range, step and note (%s)" % qsw)
    by, k = rows("--act", "Quick Settings pop-up width=480")
    check(k["quickSettingsWidth"] == 480 and by["Quick Settings pop-up width"]["value"] == 480,
          "  modifying the spin row sets quickSettingsWidth (%s)" % k)
    by, k = rows("--state", "quickSettingsWidth=440", "--act", "Quick Settings pop-up width=+")
    check(k["quickSettingsWidth"] == 444 and by["Quick Settings pop-up width"]["value"] == 444,
          "  pointer click on + indicator increments quickSettingsWidth by stepSize (%s)" % k)
    by, k = rows("--state", "quickSettingsWidth=440", "--act", "Quick Settings pop-up width=-")
    check(k["quickSettingsWidth"] == 436 and by["Quick Settings pop-up width"]["value"] == 436,
          "  pointer click on - indicator decrements quickSettingsWidth by stepSize (%s)" % k)
    by, k = rows("--state", "quickSettingsAvailable=false")
    qsw_off = by.get("Quick Settings pop-up width")
    check(qsw_off is not None and qsw_off["enabled"] is False and "quick settings" in qsw_off["note"].lower(),
          "  disabled with missing-widget note when quick settings are absent (%s)" % qsw_off)
    by, k = rows("--state", "tabletModeActive=true")
    qsw_touch = by.get("Quick Settings pop-up width")
    check(qsw_touch is not None and qsw_touch["height"] >= 44,
          "  touch/tablet mode keeps row height >= 44 px (%s)" % qsw_touch)
    by, k = rows("--section", "2")
    shadow_row = by.get("Drop shadows for Chromium and Steam")
    check(shadow_row is not None and shadow_row["objectName"] == "shadowCsdRow"
          and shadow_row["checked"] is False and shadow_row["enabled"] is True
          and "Plasma 6.8" in shadow_row["note"] and "reopen" in shadow_row["note"].lower(),
          "windows: Drop shadows for Chromium and Steam defaults off and enabled when available (%s)" % shadow_row)
    by, k = rows("--section", "2", "--act", "Drop shadows for Chromium and Steam")
    check(k["shadowCsd"] is True and by["Drop shadows for Chromium and Steam"]["checked"] is True,
          "  clicking Drop shadows for Chromium and Steam toggles shadowCsd on (%s)" % k)
    by, k = rows("--section", "2", "--state", "shadowCsdAvailable=false")
    shadow_unavail = by.get("Drop shadows for Chromium and Steam")
    check(shadow_unavail is not None and shadow_unavail["enabled"] is False
          and "Plasma 6.8" in shadow_unavail["note"] and "Plasma Fusion title bars" in shadow_unavail["note"],
          "  disabled with Plasma 6.8 + title bars note when unavailable and off (%s)" % shadow_unavail)
    by, k = rows("--section", "2", "--state", "shadowCsdAvailable=false", "shadowCsd=true")
    shadow_turnoff = by.get("Drop shadows for Chromium and Steam")
    check(shadow_turnoff is not None and shadow_turnoff["enabled"] is True and shadow_turnoff["checked"] is True,
          "  remains enabled to turn off when unavailable while currently on (%s)" % shadow_turnoff)

    by, k = rows("--section", "2")
    tiling = by.get("Dynamic tiling shortcuts")
    check(tiling is not None and tiling["objectName"] == "tilingShortcutPresetRow"
          and tiling["labels"] == ["Off (manual)", "Vim-style", "Arrow-style"]
          and tiling["index"] == 0 and tiling["enabled"] is True,
          "windows: Dynamic tiling shortcuts row shows expected labels and default Off (%s)" % tiling)
    by, k = rows("--section", "2", "--act", "Dynamic tiling shortcuts=1")
    check(k["tilingShortcutPreset"] == 1 and by["Dynamic tiling shortcuts"]["index"] == 1
          and "Meta+Shift+Space" in by["Dynamic tiling shortcuts"]["note"]
          and "Ctrl+Meta+H/J/K/L" in by["Dynamic tiling shortcuts"]["note"]
          and "Z zooms" in by["Dynamic tiling shortcuts"]["note"]
          and "M/D/C" in by["Dynamic tiling shortcuts"]["note"],
          "  activating Vim-style updates tilingShortcutPreset and note (%s)" % k)
    by, k = rows("--section", "2", "--act", "Dynamic tiling shortcuts=2")
    check(k["tilingShortcutPreset"] == 2 and by["Dynamic tiling shortcuts"]["index"] == 2
          and "Meta+Alt+T" in by["Dynamic tiling shortcuts"]["note"]
          and "Z zooms" in by["Dynamic tiling shortcuts"]["note"]
          and "M/D/C" in by["Dynamic tiling shortcuts"]["note"],
          "  activating Arrow-style updates tilingShortcutPreset and note (%s)" % k)
    by, k = rows("--section", "2", "--state", "dynamicTilingAvailable=false")
    tiling_off = by.get("Dynamic tiling shortcuts")
    check(tiling_off is not None and tiling_off["enabled"] is False and "full profile" in tiling_off["note"].lower(),
          "  disabled with full-profile note when dynamic tiling is unavailable (%s)" % tiling_off)
    by, k = rows("--section", "2", "--state", "tilingShortcutPreset=1",
                 "tilingShortcutNote=Skipped due to conflicts: Meta+Shift+M (kwin / Other).")
    tiling_note = by.get("Dynamic tiling shortcuts")
    check(tiling_note is not None and "kwin / Other" in tiling_note["note"],
          "  displays conflict note from tilingShortcutNote (%s)" % tiling_note)

    by, k = rows("--section", "2")
    def_layout = by.get("Default workspace layout")
    check(def_layout is not None and def_layout["objectName"] == "tilingDefaultLayoutRow"
          and def_layout["labels"] == ["Floating", "Master/Stack", "Dwindle", "Columns"] and def_layout["index"] == 0,
          "tiling: Default workspace layout shows labels and default Floating (%s)" % def_layout)
    gap_row = by.get("Inner gap")
    check(gap_row is not None and gap_row["objectName"] == "tilingGapRow" and gap_row["value"] == 8
          and gap_row["from"] == 0 and gap_row["to"] == 48 and gap_row["stepSize"] == 1 and gap_row["suffix"] == " px",
          "tiling: Inner gap spin row shows default 8 px and range 0..48 (%s)" % gap_row)
    master_row = by.get("Master width")
    check(master_row is not None and master_row["objectName"] == "tilingMasterFractionRow" and master_row["value"] == 50
          and master_row["from"] == 25 and master_row["to"] == 75 and master_row["stepSize"] == 5 and master_row["suffix"] == "%",
          "tiling: Master width spin row shows default 50%% and range 25..75 (%s)" % master_row)
    smart_row = by.get("Smart gaps")
    check(smart_row is not None and smart_row["objectName"] == "tilingSmartGapsRow" and smart_row["checked"] is False,
          "tiling: Smart gaps switch defaults off (%s)" % smart_row)
    osd_row = by.get("Layout switch on-screen display")
    check(osd_row is not None and osd_row["objectName"] == "tilingLayoutOsdRow" and osd_row["checked"] is True,
          "tiling: Layout switch on-screen display switch defaults on (%s)" % osd_row)
    border_row = by.get("Active window accent border")
    check(border_row is not None and border_row["objectName"] == "activeWindowBorderRow"
          and border_row["checked"] is False and "Plasma Fusion title bars" in border_row["note"],
          "tiling: Active window accent border switch defaults off with titlebar note (%s)" % border_row)
    float_row = by.get("Auto-float apps")
    check(float_row is not None and float_row["objectName"] == "tilingAutoFloatAppsRow" and float_row["value"] == "",
          "tiling: Auto-float apps text row defaults empty (%s)" % float_row)

    by, k = rows("--section", "2", "--act", "Default workspace layout=3", "--act", "Inner gap=+",
                 "--act", "Master width=+", "--act", "Smart gaps", "--act", "Layout switch on-screen display",
                 "--act", "Active window accent border", "--act", "Auto-float apps=kcalc, org.kde.spectacle")
    check(k["tilingDefaultLayout"] == "columns" and by["Default workspace layout"]["index"] == 3
          and k["tilingGap"] == 9 and by["Inner gap"]["value"] == 9
          and k["tilingMasterFraction"] == 55 and by["Master width"]["value"] == 55
          and k["tilingSmartGaps"] is True and by["Smart gaps"]["checked"] is True
          and k["tilingLayoutOsd"] is False and by["Layout switch on-screen display"]["checked"] is False
          and k["activeWindowBorder"] is True and by["Active window accent border"]["checked"] is True
          and k["tilingAutoFloatApps"] == "kcalc, org.kde.spectacle"
          and by["Auto-float apps"]["value"] == "kcalc, org.kde.spectacle",
          "tiling: interacting with all tiling controls updates module properties (%s)" % k)
    by, k = rows("--section", "2", "--state", "tabletModeActive=true", "fusionDecoration=true")
    check(by["Inner gap"]["height"] >= 44 and by["Master width"]["height"] >= 44
          and by["Auto-float apps"]["height"] >= 44
          and "Needs the Plasma Fusion title bars" not in by["Active window accent border"]["note"],
          "tiling: tablet mode keeps row heights >= 44 px and hides titlebar note when Fusion deco active")

    # Regression test: force act() to stay in flight inside nested Qt event loops past both the
    # 1000 ms rows_report timer and the 1200 ms grab/quit timer, and verify REPORT_ROWS contains
    # every completed interaction and the screenshot is still written without early quit.
    with tempfile.TemporaryDirectory(prefix="pfkm-act-gate-") as tmp:
        page = os.path.join(tmp, "page.png")
        started = time.monotonic()
        out = subprocess.run(
            [sys.executable, os.path.join(HERE, "offscreen_preview.py"), page, "dark",
             "--width", "900", "--height", "700", "--section", "2", "--rows",
             "--act-delay", "450",
             "--act", "Inner gap=+", "--act", "Smart gaps", "--act", "Layout switch on-screen display"],
            capture_output=True, text=True, timeout=120, check=False,
        )
        elapsed = time.monotonic() - started
        delayed_report = None
        for line in out.stdout.splitlines():
            if line.startswith("REPORT_ROWS "):
                delayed_report = json.loads(line[len("REPORT_ROWS "):])
                break
        delayed_by = {r["text"]: r for r in delayed_report["rows"]} if delayed_report else {}
        delayed_k = delayed_report["kcm"] if delayed_report else {}
        shot_ok = os.path.isfile(page) and os.path.getsize(page) > 0
        check(
            out.returncode == 0 and shot_ok and elapsed >= 1.8 and delayed_report is not None
            and delayed_k.get("tilingGap") == 9 and delayed_by.get("Inner gap", {}).get("value") == 9
            and delayed_k.get("tilingSmartGaps") is True and delayed_by.get("Smart gaps", {}).get("checked") is True
            and delayed_k.get("tilingLayoutOsd") is False
            and delayed_by.get("Layout switch on-screen display", {}).get("checked") is False,
            "preview harness: rows_report and grab wait for slow in-flight act() steps "
            "(rc=%d, shot=%s, elapsed=%.2fs, k=%s)" % (out.returncode, shot_ok, elapsed, delayed_k),
        )

    # WallpaperPill HiDPI snapping & devicePixelRatioChanged repaint hook.
    for scale, exp_w in (("1", 1.0), ("1.5", 1.0 / 1.5), ("2", 1.0)):
        r = report(900, env_extra={"QT_SCALE_FACTOR": scale})
        pill = r.get("wallpaperPill") if r else None
        check(pill is not None and abs(pill["dpr"] - float(scale)) < 1e-6
              and abs(pill["snappedLineWidth"] - exp_w) < 1e-6
              and abs(pill["snappedOffset"] - exp_w / 2.0) < 1e-6
              and pill["repaintedOnDprSignal"] is True
              and pill["warnings"] == [],
              "wallpaper pill HiDPI (scale %s): snapped lineWidth/offset and DPR repaint (%s)" % (scale, pill))

    sharing_checks()
    print("page_layout_test: %s" % ("all passed" if not failed else "%d failed" % failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
