#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Test support for scenario-adaptive-tiling.sh (test use only).

    layout_windows.py open APP_ID TITLE MIN_WxH [SECONDS]
        One window in a process of its own. APP_ID is the Wayland app id, which KWin reports as
        the resource class; distinct ids keep the native same-app guard out of the test. The
        window has that minimum size and the process quits after SECONDS (default 300).
    layout_windows.py phase NAME SPEC_JSON
        Record every window and output as OUT/phase-NAME.json and check SPEC_JSON (see check());
        PASS and FAIL lines go to OUT/checks.txt.
    layout_windows.py memory [RECORDED_JSON]
        Check that no rectangle in plasmafusion-placementrc is an automatic cell that an earlier
        phase recorded, and that each app of RECORDED_JSON ({app: phase}) has a record equal to
        its frame in that phase.

Rectangles are logical pixels. At a fractional scale KWin rounds frames to device pixels, so
every comparison allows one logical pixel either way.
"""
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import time

TOLERANCE = 1.0
STATE = r"""
var list = workspace.windowList(), out = {windows: [], outputs: []};
for (var i = 0; i < list.length; ++i) {
    var w = list[i];
    if (!w.normalWindow || w.deleted) { continue; }
    var g = w.frameGeometry, c = w.clientGeometry, m = w.minSize;
    out.windows.push({cls: String(w.resourceClass), caption: String(w.caption), id: String(w.internalId),
        frame: [g.x, g.y, g.width, g.height], client: [c.x, c.y, c.width, c.height], min: [m.width, m.height], tiled: !!w.tile,
        maximize: w.maximizeMode, fullScreen: w.fullScreen, minimized: w.minimized,
        active: workspace.activeWindow === w, output: w.output ? String(w.output.name) : ""});
}
var screens = workspace.screens;
for (var s = 0; s < screens.length; ++s) {
    var o = screens[s], a = workspace.clientArea(KWin.MaximizeArea, o, workspace.currentDesktop);
    out.outputs.push({name: String(o.name), scale: o.devicePixelRatio,
        geometry: [o.geometry.x, o.geometry.y, o.geometry.width, o.geometry.height],
        work: [a.x, a.y, a.width, a.height]});
}
report(out);
"""


def js_round(v):
    """Math.round of the placement script: halves go up."""
    return math.floor(v + 0.5)


def stack_cells(area, divider, gap, count):
    """Tiling.js stackRects: the master/stack column."""
    ax, ay, aw, ah = area
    x = divider + math.ceil(gap / 2)
    w = max(1, ax + aw - x)
    cells = []
    for i in range(count):
        y0 = ay + js_round(ah * i / count)
        y1 = ay + ah if i == count - 1 else ay + js_round(ah * (i + 1) / count)
        g = (0 if i == 0 else math.ceil(gap / 2)) + (0 if i == count - 1 else math.ceil(gap / 2))
        cells.append([x, y0 + (0 if i == 0 else math.ceil(gap / 2)), w, max(1, y1 - y0 - g)])
    return cells


def dwindle_cells(area, divider, gap, count):
    """Tiling.js dwindleCells: split the newest leaf, side by side when it is 1.2 times wider."""
    ax, ay, aw, ah = area
    x = divider + math.ceil(gap / 2)
    cells = [[x, ay, max(0, ax + aw - x), ah]]
    while len(cells) < count:
        cx, cy, cw, ch = cells.pop()
        if cw >= ch * 1.2:
            first = max(0, math.floor((cw - gap) / 2))
            second = cx + first + gap
            cells += [[cx, cy, first, ch], [second, cy, max(0, cx + cw - second), ch]]
        else:
            first = max(0, math.floor((ch - gap) / 2))
            second = cy + first + gap
            cells += [[cx, cy, cw, first], [cx, second, cw, max(0, cy + ch - second)]]
    return cells[:count]


def near(a, b):
    return a is not None and b is not None and all(abs(p - q) <= TOLERANCE for p, q in zip(a, b))


def out_dir():
    return Path(os.environ["OUT"])


def checks(line):
    with open(out_dir() / "checks.txt", "a", encoding="utf-8") as f:
        f.write(line + "\n")


def verdict(ok, label, detail):
    checks(("PASS " if ok else "FAIL ") + label + ": " + detail)


def read_state():
    sys.path.insert(0, str(Path.home() / "pf-tools" / "tests" / "lib"))
    from pfkwin import run
    return run(STATE)


def window(state, app):
    """The newest window of APP; a name without a dot takes the LW_APP_PREFIX app id prefix."""
    want = app if "." in app else os.environ.get("LW_APP_PREFIX", "") + app
    found = [w for w in state["windows"] if w["cls"] == want]
    return found[-1] if found else None


def load_phase(name):
    return json.loads((out_dir() / ("phase-" + name + ".json")).read_text(encoding="utf-8"))


def evaluate(name, spec, state):
    """The phase's results [(ok, label, detail)] and the automatic cells it expects."""
    label = "phase " + name
    if not state["outputs"]:
        return [(False, label, "KWin reported no output")], {}
    results, cells_by_app = [], {}
    area = state["outputs"][0]["work"]

    def frame(app):
        return (window(state, app) or {}).get("frame")

    anchor = frame(spec["anchor"]) if spec.get("anchor") else None
    if spec.get("anchor") and not anchor:
        results.append((False, label, "no window of the anchor " + spec["anchor"]))
    if spec.get("layout") and anchor:
        members = spec.get("members", [])
        divider = anchor[0] + anchor[2]
        layout = dwindle_cells if spec["layout"] == "dwindle" else stack_cells
        for app, cell in zip(members, layout(area, divider, spec.get("gap", 8), len(members))):
            cells_by_app[app] = cell
            results.append((near(frame(app), cell), label + " " + spec["layout"] + " cell of " + app,
                            "got %s, wanted %s (area %s, divider %s)" % (frame(app), cell, area, divider)))
    for app, phase in spec.get("same", {}).items():
        earlier = (window(load_phase(phase)["state"], app) or {}).get("frame")
        results.append((near(frame(app), earlier), label + " " + app + " as in phase " + phase,
                        "got %s, wanted %s" % (frame(app), earlier)))
    for app, phase in spec.get("moved", {}).items():
        earlier = (window(load_phase(phase)["state"], app) or {}).get("frame")
        results.append((frame(app) is not None and earlier is not None and not near(frame(app), earlier),
                        label + " " + app + " moved since phase " + phase, "got %s, was %s" % (frame(app), earlier)))
    for app, fields in spec.get("fields", {}).items():
        w = window(state, app) or {}
        got = {k: w.get(k) for k in fields}
        results.append((got == fields, label + " " + app + " reports " + json.dumps(fields, sort_keys=True),
                        "got %s" % json.dumps(got, sort_keys=True)))
    for app, phase in spec.get("away", {}).items():
        cell = load_phase(phase)["cells"].get(app)
        results.append((frame(app) is not None and cell is not None and not near(frame(app), cell),
                        label + " " + app + " off its phase " + phase + " cell", "got %s, cell %s" % (frame(app), cell)))
    for app in spec.get("centered", []):
        got = frame(app)
        ok = got is not None and abs(got[0] + got[2] / 2 - (area[0] + area[2] / 2)) <= TOLERANCE \
            and abs(got[1] + got[3] / 2 - (area[1] + area[3] / 2)) <= TOLERANCE
        results.append((ok, label + " " + app + " on its centred float", "got %s, area %s" % (got, area)))
    for app, (phase, other) in spec.get("sizeLike", {}).items():
        earlier = (window(load_phase(phase)["state"], other) or {}).get("frame")
        got = frame(app)
        ok = got is not None and earlier is not None and near(got[2:], earlier[2:])
        results.append((ok, label + " " + app + " has the size " + other + " opened with in phase " + phase,
                        "got %s, wanted the size of %s" % (got, earlier)))
    for app in spec.get("onscreen", []):
        got = frame(app)
        ok = got is not None and got[0] >= area[0] - TOLERANCE and got[1] >= area[1] - TOLERANCE \
            and got[0] + got[2] <= area[0] + area[2] + TOLERANCE and got[1] + got[3] <= area[1] + area[3] + TOLERANCE
        results.append((ok, label + " " + app + " lies on the work area", "got %s, area %s" % (got, area)))
    for app, want in spec.get("tiled", {}).items():
        got = (window(state, app) or {}).get("tiled")
        results.append((got is want, label + " " + app + (" tiled" if want else " not tiled"), "got %s" % got))
    for app in spec.get("gone", []):
        results.append((frame(app) is None, label + " no window of " + app, "got %s" % frame(app)))
    return results, cells_by_app


def check(name, spec):
    """SPEC keys (each optional):
    anchor    app id of the native anchor; its right edge is the divider of the expected cells
    layout    "master-stack" or "dwindle", with members (app ids in session order) and gap (8)
    same      {app: phase}: the frame equals the frame that phase recorded
    moved     {app: phase}: the frame is no longer the frame that phase recorded
    fields    {app: {field: value}}: reported fields such as maximize (0 or 3) or fullScreen
    away      {app: phase}: the frame is not the automatic cell that phase expected for the app
    centered  [app, ...]: the frame is centred on the work area (the seed's Centered placement;
              KWin cascades a window that would cover another, so only the first window)
    sizeLike  {app: [phase, other]}: the frame has the size the other app's frame had in that phase
    onscreen  [app, ...]: the frame lies inside the work area
    tiled     {app: bool}: whether KWin reports the window in a tile (quick tile or native leaf)
    gone      [app, ...]: no window of that app is open
    settle    seconds before the first read (default 1.5): a frame that moves later fails
    within    seconds to keep reading until every result holds (default 6): configures settle
    """
    time.sleep(spec.get("settle", 1.5))
    deadline = time.monotonic() + spec.get("within", 6)
    while True:
        state = read_state()
        results, cells_by_app = evaluate(name, spec, state)
        if all(ok for ok, _, _ in results) or time.monotonic() >= deadline:
            break
        time.sleep(0.5)
    for ok, label, detail in results:
        verdict(ok, label, detail)
    record = {"phase": name, "spec": spec, "state": state, "cells": cells_by_app}
    (out_dir() / ("phase-" + name + ".json")).write_text(json.dumps(record, indent=1, sort_keys=True), encoding="utf-8")


def memory(recorded):
    """No automatic cell is placement memory, and each app in RECORDED ({app: phase}) has a record
    equal to its frame in that phase: the user's geometry is recorded, so an empty or unread
    memory does not pass."""
    cells = []
    for path in sorted(out_dir().glob("phase-*.json")):
        cells += [(path.stem, app, cell) for app, cell in json.loads(path.read_text(encoding="utf-8"))["cells"].items()]
    raw = subprocess.run(["kreadconfig6", "--file", str(Path.home() / ".config" / "plasmafusion-placementrc"),
                          "--group", "Windows", "--key", "windows"], capture_output=True, text=True).stdout
    try:
        apps = json.loads(raw).get("apps", {}) if raw.strip() else {}
    except ValueError:
        verdict(False, "placement memory", "the memory is not JSON: " + raw[:200])
        return
    (out_dir() / "placement-memory.json").write_text(json.dumps(apps, indent=1, sort_keys=True), encoding="utf-8")
    hits = []
    for key, r in apps.items():
        rect = [r.get("x"), r.get("y"), r.get("width"), r.get("height")]
        hits += ["%s=%s is the %s cell of %s" % (key, rect, phase, app)
                 for phase, app, cell in cells if near(rect, cell)]
    verdict(not hits and bool(cells), "placement memory holds no automatic cell",
            "%d record(s), %d cell(s) compared%s" % (len(apps), len(cells), "; " + "; ".join(hits) if hits else ""))
    for app, phase in recorded.items():
        key = app if "." in app else os.environ.get("LW_APP_PREFIX", "") + app
        r = apps.get(key) or {}
        rect = [r.get("x"), r.get("y"), r.get("width"), r.get("height")] if r else None
        frame = (window(load_phase(phase)["state"], app) or {}).get("frame")
        verdict(rect is not None and near(rect, frame), "placement memory records " + app + " as it stood in phase " + phase,
                "record %s, frame %s" % (rect, frame))


def open_window(app_id, title, minimum, seconds):
    from PySide6.QtCore import QTimer
    from PySide6.QtGui import QColor, QPalette
    from PySide6.QtWidgets import QApplication, QLabel, QVBoxLayout, QWidget

    app = QApplication([sys.argv[0]])
    app.setApplicationName(app_id.rsplit(".", 1)[-1])
    app.setDesktopFileName(app_id)
    w = QWidget()
    w.setWindowTitle(title)
    pal = w.palette()
    pal.setColor(QPalette.Window, QColor("#2e3d73"))
    pal.setColor(QPalette.WindowText, QColor("#f4f1ea"))
    w.setPalette(pal)
    w.setAutoFillBackground(True)
    QVBoxLayout(w).addWidget(QLabel(title))
    min_w, min_h = (int(v) for v in minimum.split("x"))
    w.setMinimumSize(min_w, min_h)
    w.resize(max(min_w, 420), max(min_h, 300))
    w.show()
    QTimer.singleShot(int(seconds * 1000), app.quit)
    return app.exec()


def main(argv):
    if len(argv) >= 4 and argv[0] == "open":
        return open_window(argv[1], argv[2], argv[3], float(argv[4]) if len(argv) > 4 else 300)
    if len(argv) == 3 and argv[0] == "phase":
        check(argv[1], json.loads(argv[2]))
        return 0
    if argv[:1] == ["memory"] and len(argv) <= 2:
        memory(json.loads(argv[1]) if len(argv) == 2 else {})
        return 0
    raise SystemExit(__doc__)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
