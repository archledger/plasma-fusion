#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""The dock's file-transfer progress (contents/ui/TransferJobs.qml) on Plasma's real job server.

QT_QPA_PLATFORM=offscreen dbus-run-session --config-file=packages/kwin/tests/offscreen/session-bus.conf \
    -- python3 packages/plasmoids/org.plasmafusion.dock/tests/transfers_test.py
Requires PySide6, python3-dbus and Plasma's notificationmanager QML module (plasma-workspace).

TransferJobs.qml's notification model starts libnotificationmanager's job server on the private bus,
the one KIO reports file copies to. Jobs are started on it the way KIO's job tracker does
(org.kde.JobViewServerV2.requestView with the app's desktop entry, then JobViewV3 updates), and the
progress per app must follow: one copy, a second one of the same app (their mean), a suspended job,
another app, and none once the jobs end. On a dock tile (TaskItem.qml, staged with the shared blocks
as the build does) the progress ring shows next to an unread count, as in the stock task manager.
The tile's running marks count a group's windows, three at most, the active app's first one the
pill (board DockSize.dc.html, "Window count"). On a dock on the left or right the tile is upright:
its icon on the edge side, the marks upright beside it (board DockPosition.dc.html). A pinned
tile dragged 48 px away from the dock's edge starts the launcher drag (desktopDrag), one dragged
48 px towards the edge does not, on each edge (real pointer events in a window).
"""

from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

here = Path(__file__).resolve().parent
package = here.parent
root = package.parents[2]

home = Path(tempfile.mkdtemp(prefix="pf-dock-transfers-"))
for key, sub in (("XDG_DATA_HOME", ".local/share"), ("XDG_CONFIG_HOME", ".config"), ("XDG_CACHE_HOME", ".cache")):
    os.environ[key] = str(home / sub)
    (home / sub).mkdir(parents=True)
os.environ["HOME"] = str(home)
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

# The stage of the package: contents plus the shared blocks, as tools/build.d/73-dock.sh does.
stage = home / "stage"
shutil.copytree(package / "contents", stage / "contents")
subprocess.run(["bash", str(root / "tools/build-lib/shared-qml.sh"), "install", str(package), str(stage / "contents/ui")],
               check=True, timeout=120, env=dict(os.environ, ROOT=str(root)))
ui = stage / "contents/ui"

import dbus  # noqa: E402
from PySide6.QtCore import Q_ARG, Q_RETURN_ARG, QMetaObject, QPoint, Qt, QUrl  # noqa: E402
from PySide6.QtGui import QGuiApplication  # noqa: E402
from PySide6.QtQml import QQmlComponent, QQmlEngine  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402

checks = 0


def check(condition, message):
    global checks
    assert condition, message
    checks += 1
    print("PASS", message)


def wait_for(predicate, message, seconds=10):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        QTest.qWait(50)
        if predicate():
            return
    raise AssertionError(message)


def pumped(fn, *args):
    """Run a blocking D-Bus call in a thread while Qt runs: the job server answering it lives in
    this process (in the notification model the harness loads)."""
    future = calls.submit(fn, *args)
    while not future.done():
        QTest.qWait(10)
    return future.result()


calls = ThreadPoolExecutor(max_workers=1)
HARNESS = b"""
import QtQuick
import "../code/jobs.js" as Jobs
Item {
    width: 200
    height: 120
    TransferJobs {
        id: transfers
    }
    Loader {
        id: launcherEntryLoader
        asynchronous: true
        source: "LauncherEntries.qml"
    }
    readonly property var liveLauncherEntries: launcherEntryLoader.status === Loader.Ready && launcherEntryLoader.item
        ? launcherEntryLoader.item.entries : ({})
    property var launcherEntries: ({})
    readonly property var dockEntries: Jobs.withJobs(Jobs.mergeEntries(liveLauncherEntries, launcherEntries), transfers.progress)
    function progress() { return JSON.stringify(transfers.progress); }
    function launcherLoaderState() {
        return JSON.stringify({ ready: launcherEntryLoader.status === Loader.Ready,
                                error: launcherEntryLoader.status === Loader.Error,
                                liveKeys: Object.keys(liveLauncherEntries) });
    }
    function setLauncherOverride(appId, count, countVisible, progress, progressVisible) {
        const next = Object.assign({}, launcherEntries);
        next[appId] = { count: count, countVisible: countVisible, progress: progress,
                        progressVisible: progressVisible, urgent: false };
        launcherEntries = next;
    }
    function clearLauncherOverrides() { launcherEntries = ({}); }

    // A Dolphin tile as the dock builds it (main.qml: dockEntries = Jobs.withJobs(...)), with
    // `unread` notifications not seen yet.
    property int unread: 0
    DockPalette {
        id: palette
        dark: true
    }
    Motion {
        id: motion
    }
    TaskItem {
        id: tile
        y: 20
        height: 90
        index: 0
        model: ({ AppId: "org.kde.dolphin", AppName: "Dolphin", decoration: "system-file-manager", IsLauncher: false,
                  IsStartup: false, IsActive: false, IsDemandingAttention: false })
        pal: palette
        motion: motion
        entry: Jobs.entryFor(dockEntries, tile.model.AppId)
        notificationCount: unread
    }
    // The dock's tablet tile at its boundary (main.qml: minTaskTile is 44 in tablet posture when
    // the dock is crowded, with the tablet bottom padding): its icon and interactive surface must
    // reach the touch minimum there, so a regression below 44 fails tightly.
    TaskItem {
        id: tabletTile
        x: 400
        width: 44
        height: 90
        tablet: true
        iconSize: 44
        bottomPad: 12
        index: 1
        model: ({ AppId: "org.kde.dolphin", AppName: "Dolphin", decoration: "system-file-manager", IsLauncher: false,
                  IsStartup: false, IsActive: false, IsDemandingAttention: false })
        pal: palette
        motion: motion
        entry: null
        notificationCount: 0
    }
    // A Konsole tile whose model the test sets: a group of `children` windows or one window,
    // active or not, with the wide (Large dock, tablet) marks or not.
    property bool countGroup: false
    property int countChildren: 0
    property bool countActive: false
    property bool countWide: false
    TaskItem {
        id: countTile
        x: 300
        width: 48
        height: 90
        index: 2
        wideIndicators: countWide
        model: ({ AppId: "org.kde.konsole", AppName: "Konsole", decoration: "utilities-terminal", IsLauncher: false,
                  IsStartup: false, IsActive: countActive, IsDemandingAttention: false, IsGroupParent: countGroup,
                  ChildCount: countChildren })
        pal: palette
        motion: motion
        entry: null
        notificationCount: 0
    }
    // A tile on a dock on the left or right (the panel's 72 px across, 48 along): `edgeSide`.
    property string edgeSide: "left"
    Item {
        x: 500
        width: 72
        height: 200
        TaskItem {
            id: edgeTile
            edge: edgeSide
            along: 40
            index: 3
            model: ({ AppId: "org.kde.konsole", AppName: "Konsole", decoration: "utilities-terminal", IsLauncher: false,
                      IsStartup: false, IsActive: true, IsDemandingAttention: false, IsGroupParent: true, ChildCount: 2 })
            pal: palette
            motion: motion
            entry: null
            notificationCount: 0
        }
    }
    property real growth: 0
    onGrowthChanged: tile.grow = growth
    function zoomState() {
        return JSON.stringify([tile, countTile].map(t => {
            const loader = t.iconItem.children.find(c => c instanceof Loader && c.asynchronous);
            return !loader.active ? "idle" : !loader.item ? "loading"
                : loader.item.visible ? "visible" : "cached";
        }));
    }
    function hasSingleIcon() {
        return tile.iconItem.children.some(c => c instanceof FusionIconTile && c.visible
            || c instanceof Loader && c.item instanceof FusionIconTile && c.item.visible);
    }
    property string partner: ""
    onPartnerChanged: tile.pair = !partner ? null : {
        label: "Files and " + partner,
        left: { source: "system-file-manager", iconName: "dolphin", missing: false },
        right: { source: "utilities-terminal", iconName: partner, missing: partner === "gone" }
    }
    function pairState() {
        function findPair(item) {
            if (item instanceof FusionPairTile) return item;
            for (const child of item.children) {
                const result = findPair(child);
                if (result) return result;
            }
            return null;
        }
        const pair = findPair(tile.iconItem);
        return JSON.stringify(pair ? [pair.visible, pair.leftIconName, pair.rightIconName,
                                     pair.rightMissing, pair.width === tile.iconItem.width] : []);
    }
    // The upright tile: its box, its icon's box, and its marks' boxes in the tile.
    function edgeState() {
        const row = find(edgeTile, "indicator");
        const marks = row ? row.children.filter(c => c.width === 4 || c.height === 4).filter(c => c.width > 0 && c.height > 0)
            .map(c => { const q = c.mapToItem(edgeTile, 0, 0); return [Math.round(q.x), Math.round(q.y), Math.round(c.width), Math.round(c.height)]; }) : [];
        const i = edgeTile.iconItem;
        return JSON.stringify({ tile: [edgeTile.x, edgeTile.y, edgeTile.width, edgeTile.height],
                                icon: [Math.round(i.x), Math.round(i.y), Math.round(i.width), Math.round(i.height)], marks: marks });
    }
    // The widths of the tile's marks, left to right.
    function marks() {
        const row = find(countTile, "indicator");
        return row ? JSON.stringify(row.children.filter(c => c.height === 4).sort((a, b) => a.x - b.x).map(c => Math.round(c.width))) : "null";
    }
    // The tile's mouse area (its interactive surface), found by the property only it declares.
    function touchTarget(item) {
        for (const child of item.children) {
            if (child.pressPoint !== undefined) {
                return child;
            }
            const found = touchTarget(child);
            if (found) {
                return found;
            }
        }
        return null;
    }
    function tabletTarget() {
        const a = touchTarget(tabletTile);
        return a ? JSON.stringify([Math.round(a.width), Math.round(a.height),
                                   Math.round(tabletTile.iconItem.width)]) : "null";
    }
    function find(item, name) {
        if (item.objectName === name) {
            return item;
        }
        for (const child of item.children) {
            const found = find(child, name);
            if (found) {
                return found;
            }
        }
        return null;
    }
    function tileState() {
        const ring = find(tile, "progressRing");
        const badge = find(tile, "countBadge");
        const r = ring.mapToItem(tile.iconItem, 0, 0);
        const b = badge.mapToItem(tile.iconItem, 0, 0);
        return JSON.stringify({ ring: ring.visible, badge: badge.visible, progress: tile.progress,
                                ringBox: [r.x, r.y, ring.width, ring.height], badgeBox: [b.x, b.y, badge.width, badge.height],
                                icon: tile.iconItem.width });
    }
}
"""

# A pinned tile on a dock on SIDE in a window, for real pointer events: the panel's 72 px across, the
# tile 48 px along, 120 px from the window's edges; `drags` counts the launcher drags it starts.
DRAG_HARNESS = b"""
import QtQuick
import QtQuick.Window
Window {
    width: 400
    height: 400
    visible: true
    property string side: "left"
    property int drags: 0
    DockPalette {
        id: palette
        dark: true
    }
    Motion {
        id: motion
    }
    Item {
        id: panel
        x: side === "bottom" ? 120 : 160
        y: side === "bottom" ? 160 : 120
        width: side === "bottom" ? 200 : 72
        height: side === "bottom" ? 72 : 200
        TaskItem {
            id: dragTile
            edge: side
            along: 40
            index: 0
            model: ({ AppId: "org.kde.konsole", AppName: "Konsole", decoration: "utilities-terminal", IsLauncher: true,
                      IsStartup: false, IsActive: false, IsDemandingAttention: false })
            pal: palette
            motion: motion
            entry: null
            notificationCount: 0
            onDesktopDrag: active => { if (active) drags++; }
        }
    }
    function iconCentre() {
        const i = dragTile.iconItem;
        const c = i.mapToItem(null, i.width / 2, i.height / 2);
        return JSON.stringify([Math.round(c.x), Math.round(c.y)]);
    }
}
"""

app = QGuiApplication(sys.argv[:1])
bus = dbus.SessionBus()
if bus.name_has_owner("org.kde.plasmashell"):
    raise SystemExit("Run on a fresh private bus; refusing a live desktop bus")
try:
    engine = QQmlEngine()
    launcherentry_qml_dir = os.environ.get("PF_LAUNCHERENTRY_QML_DIR")
    if launcherentry_qml_dir:
        engine.addImportPath(launcherentry_qml_dir)
    component = QQmlComponent(engine)
    # The harness sits next to TransferJobs.qml, so the type resolves from the folder as in the dock.
    component.setData(HARNESS, QUrl.fromLocalFile(str(ui / "TransfersHarness.qml")))
    item = component.create()
    if item is None:
        raise AssertionError("harness did not load: " + "; ".join(e.toString() for e in component.errors()))

    def zoom_state():
        return json.loads(QMetaObject.invokeMethod(item, "zoomState", Q_RETURN_ARG("QVariant")))

    def pair_state():
        return json.loads(QMetaObject.invokeMethod(item, "pairState", Q_RETURN_ARG("QVariant")))

    check(pair_state() == [], "a single task has no hidden pair of app icons")
    item.setProperty("partner", "konsole")
    check(pair_state() == [True, "dolphin", "konsole", False, True], "a pair is ready at the task size immediately")
    item.setProperty("partner", "gone")
    check(pair_state() == [True, "dolphin", "gone", True, True], "a reused pair follows the missing partner")
    item.setProperty("partner", "")
    check(pair_state() == [], "reusing the row for a single task releases the pair")

    check(zoom_state() == ["idle", "idle"], "no large tiles at rest")
    item.setProperty("growth", 14)
    check(zoom_state()[0] != "idle", "growth starts loading the large tile")
    wait_for(lambda: zoom_state() == ["visible", "idle"], "only the growing tile should load")
    item.setProperty("growth", 0)
    check(zoom_state() == ["cached", "idle"], "only the previously grown tile stays cached")
    item.setProperty("growth", 6)
    check(zoom_state() == ["visible", "idle"], "a second hover reuses the large tile immediately")
    item.setProperty("partner", "konsole")
    check(pair_state()[0] and zoom_state()[0] == "idle", "a pair replaces the magnified icon")
    item.setProperty("partner", "")
    check(QMetaObject.invokeMethod(item, "hasSingleIcon", Q_RETURN_ARG("QVariant")),
          "the single icon is visible while its large tile reloads")
    wait_for(lambda: zoom_state() == ["visible", "idle"], "the magnified icon returns after a pair")
    item.setProperty("growth", 0)

    def progress():
        return json.loads(QMetaObject.invokeMethod(item, "progress", Q_RETURN_ARG("QVariant")))

    def tile():
        return json.loads(QMetaObject.invokeMethod(item, "tileState", Q_RETURN_ARG("QVariant")))

    def loader_state():
        return json.loads(QMetaObject.invokeMethod(item, "launcherLoaderState", Q_RETURN_ARG("QVariant")))

    def overlap(a, b):
        return a[0] < b[0] + b[2] and b[0] < a[0] + a[2] and a[1] < b[1] + b[3] and b[1] < a[1] + a[3]

    wait_for(lambda: loader_state()["ready"] or loader_state()["error"],
             "LauncherEntries loader did not settle")
    ls = loader_state()
    if launcherentry_qml_dir:
        check(ls["ready"] and not ls["error"],
              "LauncherEntries.qml loads cleanly when org.plasmafusion.launcherentry is present (%s)" % ls)
    else:
        check((ls["ready"] or ls["error"]) and ls["liveKeys"] == [],
              "LauncherEntries.qml settles cleanly without breaking the dock (%s)" % ls)

    wait_for(lambda: bus.name_has_owner("org.kde.JobViewServer"), "the job server did not start")
    server = dbus.Interface(pumped(bus.get_object, "org.kde.JobViewServer", "/JobViewServer"), "org.kde.JobViewServerV2")

    def start(desktop_entry):
        path = pumped(server.requestView, desktop_entry, dbus.Int32(0), dbus.Dictionary({}, signature="sv"))
        return dbus.Interface(pumped(bus.get_object, "org.kde.JobViewServer", path), "org.kde.JobViewV3")

    def update(view, **props):
        pumped(view.update, dbus.Dictionary(props, signature="sv"))

    check(progress() == {}, "no jobs: no progress")
    copy = start("org.kde.dolphin")
    update(copy, percent=dbus.UInt32(37), infoMessage="Copying")
    wait_for(lambda: progress().get("org.kde.dolphin", {}).get("progress") == 0.37, "Dolphin's copy did not show 37 %")
    check(progress() == {"org.kde.dolphin": {"count": 1, "progress": 0.37}}, "a Dolphin copy at 37 % shows on Dolphin")
    update(copy, percent=dbus.UInt32(60))
    wait_for(lambda: progress().get("org.kde.dolphin", {}).get("progress") == 0.6, "the progress did not follow")
    check(True, "the progress follows the copy (60 %)")
    t = tile()
    check(t["ring"] and not t["badge"] and t["progress"] == 0.6, "the Dolphin tile shows the ring at 60 %% (%s)" % t)
    item.setProperty("unread", 2)
    QTest.qWait(100)
    t = tile()
    check(t["badge"] and t["ring"], "with two unread notifications the tile shows the count and the ring (%s)" % t)
    check(not overlap(t["ringBox"], t["badgeBox"]) and 0 <= t["ringBox"][0] and t["ringBox"][0] + t["ringBox"][2] <= t["icon"]
          and t["ringBox"][1] + t["ringBox"][3] <= t["icon"], "the ring moves inside the icon, clear of the count (%s)" % t)
    item.setProperty("unread", 0)

    # Unity LauncherEntry merge + TransferJobs precedence on the tile: a Unity unread count merges
    # beside the KIO transfer ring, and an app's own Unity progress takes precedence over KIO.
    QMetaObject.invokeMethod(item, "setLauncherOverride",
                             Q_ARG("QVariant", "org.kde.dolphin"), Q_ARG("QVariant", 5), Q_ARG("QVariant", True),
                             Q_ARG("QVariant", 0.0), Q_ARG("QVariant", False))
    QTest.qWait(100)
    t = tile()
    check(t["badge"] and t["ring"] and t["progress"] == 0.6,
          "Unity count merges beside KIO TransferJobs ring at 60 %% (%s)" % t)
    QMetaObject.invokeMethod(item, "setLauncherOverride",
                             Q_ARG("QVariant", "org.kde.dolphin"), Q_ARG("QVariant", 5), Q_ARG("QVariant", True),
                             Q_ARG("QVariant", 0.85), Q_ARG("QVariant", True))
    QTest.qWait(100)
    t = tile()
    check(t["badge"] and t["ring"] and t["progress"] == 0.85,
          "Unity progress (85 %%) takes precedence over KIO TransferJobs (60 %%) (%s)" % t)
    QMetaObject.invokeMethod(item, "clearLauncherOverrides")
    QTest.qWait(100)
    t = tile()
    check(not t["badge"] and t["ring"] and t["progress"] == 0.6,
          "clearing Unity override restores KIO TransferJobs ring alone (%s)" % t)

    if launcherentry_qml_dir:
        check(bool(bus.name_has_owner("com.canonical.Unity")),
              "LauncherEntries.qml advertises com.canonical.Unity on the session bus")
        # Live end-to-end signal over the private bus through LauncherEntries.qml onto TaskItem.
        sig = dbus.lowlevel.SignalMessage("/com/canonical/unity/launcherentry/4242",
                                          "com.canonical.Unity.LauncherEntry", "Update")
        sig.append("application://org.kde.dolphin.desktop",
                   dbus.Dictionary({"progress": dbus.Double(0.82), "progress-visible": dbus.Boolean(True)},
                                   signature="sv"),
                   signature="sa{sv}")
        bus.send_message(sig)
        wait_for(lambda: abs(tile()["progress"] - 0.82) < 1e-6,
                 "live Unity LauncherEntry signal did not override KIO job on Dolphin tile")
        check(True, "live Unity LauncherEntry D-Bus signal drives TaskItem progress ring (82 %)")
        clear_sig = dbus.lowlevel.SignalMessage("/com/canonical/unity/launcherentry/4242",
                                                "com.canonical.Unity.LauncherEntry", "Update")
        clear_sig.append("application://org.kde.dolphin.desktop",
                         dbus.Dictionary({"progress-visible": dbus.Boolean(False)}, signature="sv"),
                         signature="sa{sv}")
        bus.send_message(clear_sig)
        wait_for(lambda: abs(tile()["progress"] - 0.6) < 1e-6,
                 "hiding live Unity progress did not restore KIO job progress")
        check(True, "hiding live Unity progress restores KIO job ring cleanly")

    second = start("org.kde.dolphin")
    update(second, percent=dbus.UInt32(21))
    wait_for(lambda: progress().get("org.kde.dolphin", {}).get("count") == 2, "the second job did not count")
    check(progress()["org.kde.dolphin"]["progress"] == 0.4, "two Dolphin jobs: their mean (60 and 21: 40 %)")
    update(second, suspended=True)
    QTest.qWait(400)
    check(progress()["org.kde.dolphin"]["count"] == 2, "a paused job still counts")

    other = start("org.kde.ark")
    update(other, percent=dbus.UInt32(5))
    wait_for(lambda: "org.kde.ark" in progress(), "another app's job did not show")
    check(progress()["org.kde.ark"] == {"count": 1, "progress": 0.05}, "another app's job shows on that app only")

    for view in (copy, second, other):
        pumped(view.terminate, dbus.UInt32(0), "", dbus.Dictionary({}, signature="sv"))
    wait_for(lambda: progress() == {}, "finished jobs still show progress")
    check(True, "finished jobs show no progress")
    def tablet_target():
        return json.loads(QMetaObject.invokeMethod(item, "tabletTarget", Q_RETURN_ARG("QVariant")))

    target = tablet_target()
    check(target is not None and min(target) >= 44,
          "the tablet tile's touch target and icon reach 44 px at the boundary (%r)" % (target,))

    # The running marks count a group's windows (board DockSize.dc.html, "Window count").
    def marks(group, children, active, wide=False):
        for name, value in (("countGroup", group), ("countChildren", children), ("countActive", active), ("countWide", wide)):
            item.setProperty(name, value)
        QTest.qWait(400)
        return json.loads(QMetaObject.invokeMethod(item, "marks", Q_RETURN_ARG("QVariant")))

    for args, want, what in [
        ((False, 0, False), [5], "one window: one dot"),
        ((True, 2, False), [5, 5], "two windows grouped: two dots"),
        ((True, 3, False), [5, 5, 5], "three: three dots"),
        ((True, 5, False), [5, 5, 5], "five: three dots at most"),
        ((False, 0, True), [16], "the active app, one window: the pill"),
        ((True, 2, True), [16, 5], "the active app, two windows: the pill and a dot"),
        ((True, 2, True, True), [18, 6], "on the Large dock: the wide pill and dot"),
        ((True, 0, False), [5], "a group that lists no window yet: one dot"),
    ]:
        got = marks(*args)
        check(got == want, "marks: %s (%r)" % (what, got))

    # Upright tiles (board DockPosition.dc.html): on the left the icon 14 px from the edge (the
    # bottom padding), the pill and a dot upright 5 px to its left, centred on it; on the right
    # mirrored.
    def edge_state(side):
        item.setProperty("edgeSide", side)
        QTest.qWait(400)
        return json.loads(QMetaObject.invokeMethod(item, "edgeState", Q_RETURN_ARG("QVariant")))

    left = edge_state("left")
    check(left["tile"] == [0, 40, 72, 48], "left: the tile spans the panel's width at its place along the row (%r)" % (left["tile"],))
    check(left["icon"] == [14, 0, 48, 48], "  its icon 14 px from the edge (%r)" % (left["icon"],))
    check(left["marks"] == [[5, 12, 4, 16], [5, 31, 4, 5]], "  the pill and a dot upright, 5 px left of the icon (%r)" % (left["marks"],))
    right = edge_state("right")
    check(right["icon"] == [10, 0, 48, 48], "right: its icon 14 px from the edge (%r)" % (right["icon"],))
    check(right["marks"] == [[63, 12, 4, 16], [63, 31, 4, 5]], "  the marks upright, 5 px right of the icon (%r)" % (right["marks"],))

    # The launcher drag (TaskItem's DragHandler): 48 px away from the edge starts it, 48 px towards
    # the edge does not (from the icon's far end there is room for that before the screen's edge).
    drag_component = QQmlComponent(engine)
    drag_component.setData(DRAG_HARNESS, QUrl.fromLocalFile(str(ui / "DragHarness.qml")))
    window = drag_component.create()
    if window is None:
        raise AssertionError("drag harness did not load: " + "; ".join(e.toString() for e in drag_component.errors()))

    def drags(side, dx, dy):
        """Press on the tile's icon on SIDE's dock, move by (dx, dy) in steps, release: the number
        of launcher drags started."""
        window.setProperty("side", side)
        window.setProperty("drags", 0)
        QTest.qWait(300)
        start = QPoint(*json.loads(QMetaObject.invokeMethod(window, "iconCentre", Q_RETURN_ARG("QVariant"))))
        QTest.mousePress(window, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, start)
        for step in range(1, 9):
            QTest.mouseMove(window, QPoint(start.x() + dx * step // 8, start.y() + dy * step // 8))
            QTest.qWait(20)
        end = QPoint(start.x() + dx, start.y() + dy)
        QTest.mouseRelease(window, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, end)
        QTest.qWait(100)
        return window.property("drags")

    check(drags("left", 60, 0) == 1, "left dock: a drag 60 px to the right (away from the edge) is a launcher drag")
    check(drags("left", -60, 0) == 0, "  60 px to the left (towards the edge) is not")
    check(drags("right", -60, 0) == 1, "right dock: 60 px to the left is a launcher drag")
    check(drags("right", 60, 0) == 0, "  60 px to the right is not")
    check(drags("bottom", 0, -60) == 1, "bottom dock: 60 px up is a launcher drag")
    check(drags("bottom", 0, 60) == 0, "  60 px down is not")

    print(f"transfers: {checks} checks passed")
finally:
    calls.shutdown(wait=False)
    shutil.rmtree(home, ignore_errors=True)
