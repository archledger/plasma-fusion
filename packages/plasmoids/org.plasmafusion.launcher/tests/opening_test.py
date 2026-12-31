#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Exercise main.qml's opening handlers on controlled windows, loaders and output replies.

The production QML blocks run unchanged except for their external screen/config/bus objects.
This tests request ownership, not rendering, Kicker's models or real D-Bus transport.
Run: python3 packages/plasmoids/org.plasmafusion.launcher/tests/opening_test.py
"""
import argparse
import json
import os
import shutil
from pathlib import Path
import sys
import tempfile

os.environ["QT_QPA_PLATFORM"] = "offscreen"
os.environ["QT_QUICK_BACKEND"] = "software"
from PySide6.QtCore import Q_ARG, Q_RETURN_ARG, QMetaObject, QUrl, Qt  # noqa: E402
from PySide6.QtGui import QGuiApplication  # noqa: E402
from PySide6.QtQml import QQmlComponent, QQmlEngine  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--source", type=Path, default=Path(__file__).resolve().parents[1] / "contents/ui/main.qml")
source = parser.parse_args().source.read_text()
opening = source.split("    // The card is built on idle;", 1)[1].split("    // BEGIN tablet sheet", 1)[0]
sheet = source.split("    // BEGIN tablet sheet", 1)[1].split("    // END tablet sheet", 1)[0]
expanded = source.split("    // `expanded` mirrors", 1)[1].split("    LauncherWindow {", 1)[0]
# Preserve handlers and control flow; substitute only their external dependencies.
logic = ("    // The card is built on idle;" + opening + "    // BEGIN tablet sheet" + sheet
         + "    // `expanded` mirrors" + expanded)
logic += source[source.index("    function screenArea()"):source.index("    // The card is built on idle;")]
logic += source[source.index("    Timer {\n        id: deferredActionTimer"):source.index("    // Built the first time a review")]
logic = logic.replace("Qt.application.screens", "root.screens").replace("DBus.SessionBus", "bus")
logic = logic.replace("target: Qt.application\n", "target: root\n")
logic = logic.replace("Plasmoid.configuration", "root.config").replace("Plasmoid.containment", "root.containment")

fixture = r"""
import QtQuick
import "commands.js" as Commands
import "launcher.js" as Launcher
Item {
    id: root
    property bool tablet: false
    property bool expanded: false
    readonly property bool menuOpen: launcherWindow.visible || sheetWindow.visible
    property var config: ({dimBackground: true, glass: "full", bottomOffset: 108})
    property var containment: ({screen: 0})
    QtObject {
        id: shell
        property int numScreens: 2
        signal availableScreenRectChanged(int id)
        signal screenAdded(int id)
        signal screenRemoved(int id)
        property var workAreas: ({})
        // Plasma's screen IDs need not follow the order in Qt.application.screens.
        function screenGeometry(id) {
            return id === 0 ? Qt.rect(otherScreen.virtualX, otherScreen.virtualY, otherScreen.width, otherScreen.height)
                            : root.screenGeometry;
        }
        function availableScreenRect(id) {
            return id === 0 ? shell.workAreas.other : Qt.rect(76, 34, 1364, 790);
        }
    }
    property rect screenGeometry: Qt.rect(0, 0, 1440, 900)
    property rect availableScreenRect: Qt.rect(0, 34, 1440, 866)
    property var screens: [{}]
    QtObject {
        id: otherScreen
        property string name: "B"
        property int virtualX: 1440
        property int virtualY: 0
        property int width: 1920
        property int height: 1080
    }
    property string searchText: ""
    property double lastClosed: 0
    property int framesDrawn: 0
    property int wsRefreshes: 0
    property string opened: ""
    property var modes: []
    property bool synchronousCard: false
    property bool synchronousSheet: false
    property string dockEdge: ""
    property rect dockRect
    function surfaceBounds(): string {
        const bounds = a => [a.x, a.y, a.width, a.height];
        const cardBounds = () => [launcherWindow.x, launcherWindow.y, launcherWindow.cardWidth, launcherWindow.cardHeight];
        readyCard();
        openOn("home", "", "");
        const own = bounds(backdrop.area);
        const cardRect = cardBounds();
        availableScreenRect = Qt.rect(0, 34, 1440, 710);
        const ownBottom = cardBounds();
        screens = [{}, otherScreen];
        otherScreen.virtualX = -1920;
        otherScreen.virtualY = 25;
        // Only the primary screen reserves a side and bottom dock.
        availableScreenRect = Qt.rect(76, 34, 1364, 790);
        openOn("home", "", "B");
        const other = bounds(backdrop.area);
        shell.workAreas.other = Qt.rect(-1920, 87, 1920, 1018);
        containment = {screen: 1, corona: shell};
        openOn("home", "", "B");
        const taller = bounds(backdrop.area);
        shell.workAreas.other = Qt.rect(-1920, 25, 1920, 1080);
        shell.availableScreenRectChanged(0);
        const panelFree = bounds(backdrop.area);
        shell.numScreens = 0;
        shell.screenRemoved(0);
        const detached = bounds(backdrop.area);
        shell.numScreens = 2;
        shell.screenAdded(0);
        const reattached = bounds(backdrop.area);
        shell.workAreas.other = Qt.rect(0, 34, 1440, 866);
        shell.availableScreenRectChanged(0);
        const stale = bounds(backdrop.area);
        otherScreen.width = 800;
        shell.workAreas.other = Qt.rect(-1820, 25, 700, 1080);
        openOn("home", "", "B");
        const left = cardBounds();
        shell.workAreas.other = Qt.rect(-1920, 25, 700, 880);
        shell.availableScreenRectChanged(0);
        const rightAndBottom = cardBounds();
        screens = [{}];
        const fallback = cardBounds();
        screenGeometry = Qt.rect(-1440, 50, 1440, 900);
        const moved = cardBounds();
        screenGeometry = Qt.rect(100, -900, 900, 1440);
        availableScreenRect = Qt.rect(0, 45, 900, 1395);
        const rotated = cardBounds();
        backdrop.clicked();
        const dismissed = !launcherWindow.visible;
        tablet = true;
        screenGeometry = Qt.rect(0, 0, 1440, 900);
        availableScreenRect = Qt.rect(0, 45, 1440, 855);
        readySheet();
        openSheet("home", "", false);
        const landscape = bounds(sheetWindow.area);
        screenGeometry = Qt.rect(100, -900, 900, 1440);
        availableScreenRect = Qt.rect(0, 45, 900, 1395);
        return JSON.stringify({own, cardRect, other, taller, panelFree, detached, reattached, stale,
                               ownBottom, left, rightAndBottom, fallback, moved, rotated, dismissed, landscape,
                               portrait: bounds(sheetWindow.area)});
    }
    function refreshWorkspaceSets() { wsRefreshes += 1; }
    property var completion
    property var messages: []
    readonly property bool dispatchPending: deferredActionTimer.running
    property var execs: []
    property var workspaceSets: [{id: "desk", name: "Desk", appCount: 2}]
    function runExec(command, handler) { completion = handler; execs = execs.concat([command]); }
    // The review window (WorkspaceReview.qml) behind its Loader: only what main.qml asks of it.
    Item {
        id: workspaceReview
        visible: false
        property rect area
        property var started: []
        function start(id, name) { started = started.concat([[id, name]]); visible = true; }
    }
    QtObject {
        id: workspaceReviewLoader
        property bool active: false
        readonly property var item: active ? workspaceReview : null
    }
    function reviewSet(id: string): string {
        execs = [];
        launcherWindow.visible = true;
        runCommand({dispatch: {kind: "workspace-review", value: id}});
        return JSON.stringify({card: launcherWindow.visible, started: workspaceReview.started, execs: execs,
                               loaded: workspaceReviewLoader.active});
    }
    function reviewState(): string {
        return JSON.stringify({review: workspaceReview.visible, started: workspaceReview.started, execs: execs,
                               area: [workspaceReview.area.x, workspaceReview.area.y,
                                      workspaceReview.area.width, workspaceReview.area.height],
                               card: launcherWindow.visible, sheet: sheetWindow.visible});
    }
    // A review opened after the card opened on `output` ("" for the applet's own screen), with
    // these screens and this free area of the applet's screen; then `after` changes them while
    // the review is open. Returns the review's area before and after.
    function placeReview(setup: string): string {
        const s = JSON.parse(setup);
        const rect = a => Qt.rect(a[0], a[1], a[2], a[3]);
        if (s.avail) availableScreenRect = rect(s.avail);
        if (s.screens) screens = s.screens;
        if (s.after && s.after.resize) screens = [screens[0], otherScreen];
        tablet = !!s.tablet;
        readyCard();
        openOn("home", "", s.output || "");
        close();
        if (s.before) screens = s.before;
        startWorkspaceReview("desk");
        const area = a => [a.x, a.y, a.width, a.height];
        const first = area(workspaceReview.area);
        if (s.after && s.after.screens) screens = s.after.screens;
        if (s.after && s.after.avail) availableScreenRect = rect(s.after.avail);
        if (s.after && s.after.resize) {
            // Same two outputs, no screensChanged or applet geometry signal.
            otherScreen.virtualX = -1280;
            otherScreen.virtualY = 25;
            otherScreen.width = 1280;
            otherScreen.height = 720;
        }
        return JSON.stringify({first: first, then: area(workspaceReview.area)});
    }
    function dismissLauncher(how: string): void {
        if (how === "close") close();
        else if (how === "posture") tablet = !tablet;
        else if (how === "expanded") { expanded = true; expanded = false; }
        else if (how === "sheet") { tablet = true; readySheet(); open("home", ""); sheetWindow.active = true; sheetWindow.active = false; }
    }
    function i18nc(context, text, value) { return text.replace("%1", value); }
    function i18ncp(context, one, many, n) { return (n === 1 ? one : many).replace("%1", n); }
    function showOsd(icon, text) { messages.push(text); }
    function sendQuickSettingsRequest(mode) { messages = messages.concat([mode]); }
    function quickAction(mode: string) {
        messages = [];
        runCommand({dispatch: {kind: "qs", value: mode}});
    }
    function reopen(code: int, output: string): string {
        messages = [];
        runCommand({dispatch: {kind: "workspace-set", value: "desk"}});
        completion(code, output);
        return JSON.stringify(messages);
    }
    QtObject { id: motion; property int popupIn: 1; property int popupOut: 1 }
    Item {
        id: card
        property var pal: ({dark: true})
        function openMode(mode, argument) { root.opened = argument; root.modes.push(mode); }
    }
    Item {
        id: sheetContent
        property real progress: 0
        function reset() {}
        function focusSearch(argument) { root.opened = argument; }
    }
    Item {
        id: launcherWindow
        property int cardWidth
        property int cardHeight
        property QtObject metrics: QtObject {
            function px(n) { return n; }
            function windowSize(n) { return Math.round(n); }
        }
        visible: false
        property var card: null
        property bool cardWanted: false
        signal cardReady()
        function requestActivate() {}
        onCardWantedChanged: if (cardWanted && root.synchronousCard) root.readyCard()
        onVisibleChanged: if (!visible) root.syncExpanded()
    }
    QtObject {
        id: bus
        property var replies: []
        function asyncCall(call, success, failure) { replies.push({success: success, failure: failure}); }
        function finish(index, failed) {
            if (failed) replies[index].failure();
            else replies[index].success({value: ""});
        }
    }
    function readyCard() { launcherWindow.card = card; launcherWindow.cardReady(); }
    function readySheet() { sheetWindow.sheet = sheetContent; sheetWindow.sheetReady(); }
    function exercise(name: string): string {
        if (name.startsWith("output")) { readyCard(); screens = [{}, {}]; }
        if (name.startsWith("sheet")) tablet = true;
        synchronousCard = name === "card-immediate";
        synchronousSheet = name === "sheet-immediate";
        if (name.includes("owned")) expanded = true;
        else if (name.endsWith("expanded")) { expanded = true; expanded = false; }
        else if (name === "card-prewarm") prepareCard();
        else if (name === "sheet-swipe") beginReveal();
        else open("search", "old");
        if (name.includes("replace")) open("search", "new");
        else if (name === "sheet-direct-close" || name === "sheet-owned-direct") closeSheet();
        else if (name.endsWith("close") || name.endsWith("error")) close();
        else if (name.endsWith("posture")) tablet = !tablet;
        else if (name.endsWith("switch")) { tablet = !tablet; open("search", "new"); }
        if (name.startsWith("output")) {
            if (name.includes("replace")) bus.finish(1, false);
            bus.finish(0, name.endsWith("error"));
        } else if (name.startsWith("card") && !name.endsWith("immediate")) readyCard();
        else if (!name.startsWith("card") && !name.endsWith("immediate")) readySheet();
        if (name === "card-posture" || name === "card-switch") readySheet();
        if (name === "sheet-switch") readyCard();
        const result = {card: launcherWindow.visible, sheet: sheetWindow.visible,
                        opened: opened, modes: modes, warmed: launcherWindow.cardWanted,
                        sheetWarmed: sheetWindow.sheetWanted, wsRefreshes: wsRefreshes};
        if (name.includes("owned")) {
            result.cancelledExpanded = expanded;
            expanded = true;
            if (tablet) readySheet();
            else {
                readyCard();
                if (screens.length > 1) bus.finish(bus.replies.length - 1, false);
            }
            result.nextCard = launcherWindow.visible;
            result.nextSheet = sheetWindow.visible;
            result.nextTablet = tablet;
        }
        return JSON.stringify(result);
    }
    // PRODUCTION_LOGIC
}
""".replace("    // PRODUCTION_LOGIC", logic)

app = QGuiApplication(sys.argv[:1])
failures = []
cases = {"card-close": False, "output-close": False, "output-error": False,
         "sheet-close": False, "sheet-posture": False, "card-posture": False,
         "output-posture": False, "card-replace": True, "output-replace": True,
         "sheet-replace": True, "card-open": True, "output-open": True, "sheet-open": True,
         "sheet-swipe": True,
         "card-expanded": False, "output-expanded": False, "sheet-expanded": False,
         "sheet-direct-close": False, "output-replace-error": True, "card-switch": True,
         "sheet-switch": True, "card-prewarm": False, "card-immediate": True, "sheet-immediate": True,
         "card-owned-close": False, "output-owned-close": False, "sheet-owned-close": False,
         "sheet-owned-direct": False, "card-owned-posture": False, "output-owned-posture": False,
         "sheet-owned-posture": False}
with tempfile.TemporaryDirectory(prefix="pf-launcher-opening-") as directory:
    path = Path(directory)
    shutil.copyfile(Path(__file__).resolve().parents[1] / "contents/code/commands.js", path / "commands.js")
    shutil.copyfile(Path(__file__).resolve().parents[1] / "contents/code/launcher.js", path / "launcher.js")
    (path / "BackdropWindow.qml").write_text("""import QtQuick
Item { property rect area; property color dimColor; signal clicked() }
""")
    (path / "SheetWindow.qml").write_text("""import QtQuick
Item {
    property var launcher
    property string glass
    property rect area
    property int screenNumber
    property bool sheetWanted: false
    onSheetWantedChanged: if (sheetWanted && launcher.synchronousSheet) launcher.readySheet()
    property var sheet: null
    property bool active: false
    signal sheetReady()
    signal closeRequested()
    signal frameSwapped()
    function requestActivate() {}
}
""")
    engine = QQmlEngine()
    component = QQmlComponent(engine)
    component.setData(fixture.encode(), QUrl.fromLocalFile(str(path / "Fixture.qml")))
    if component.isError():
        raise AssertionError("; ".join(error.toString() for error in component.errors()))
    root = component.create()
    bounds = json.loads(QMetaObject.invokeMethod(root, "surfaceBounds", Qt.DirectConnection, Q_RETURN_ARG(str)))
    assert bounds == {
        "own": [0, 34, 1440, 866], "cardRect": [380, 92, 680, 700],
        "ownBottom": [380, 42, 680, 698],
        "other": [-1920, 59, 1920, 1046], "dismissed": True,
        "taller": [-1920, 87, 1920, 1018], "panelFree": [-1920, 25, 1920, 1080],
        "detached": [-1920, 59, 1920, 1046], "reattached": [-1920, 25, 1920, 1080],
        "stale": [-1920, 59, 1920, 1046],
        "left": [-1804, 121, 668, 960], "rightAndBottom": [-1904, 33, 668, 868],
        "fallback": [380, 92, 680, 700], "moved": [-1060, 142, 680, 700],
        "rotated": [210, -528, 680, 960],
        "landscape": [0, 45, 1440, 855], "portrait": [100, -855, 900, 1395],
    }, bounds
    root.deleteLater()
    app.processEvents()
    for name, should_open in cases.items():
        root = component.create()
        if root is None:
            raise AssertionError("; ".join(error.toString() for error in component.errors()))
        result = json.loads(QMetaObject.invokeMethod(root, "exercise", Qt.DirectConnection,
                                                    Q_RETURN_ARG(str), Q_ARG(str, name)))
        shown = result["card"] or result["sheet"]
        expected_argument = "" if name == "sheet-swipe" else ("new" if "replace" in name or name.endswith("switch") else "old")
        passed = shown == should_open and (not should_open or result["opened"] == expected_argument)
        if name in ("card-open", "sheet-open", "sheet-swipe", "sheet-immediate"):
            passed &= result["wsRefreshes"] == 1
        if should_open:
            expected_sheet = (name.startswith("sheet") and not name.endswith("switch")) or name == "card-switch"
            passed &= result["sheet"] == expected_sheet and result["card"] != expected_sheet
            if not expected_sheet:
                passed &= bool(result["modes"]) and result["modes"][-1] == "search"
        if "owned" in name:
            passed &= (not result["cancelledExpanded"] and result["nextSheet"] == result["nextTablet"]
                       and result["nextCard"] != result["nextTablet"])
        passed &= result["sheetWarmed"] if name.startswith("sheet") else result["warmed"] or name.startswith("output")
        print(("PASS" if passed else "FAIL"), name, json.dumps(result))
        if not passed:
            failures.append(name)
        root.deleteLater()
        app.processEvents()
    root = component.create()

    for mode in ("presentation", "next-favorite-output"):
        QMetaObject.invokeMethod(root, "quickAction", Q_ARG(str, mode))
        assert root.property("messages").toVariant() == [] and root.property("dispatchPending"), \
            f"wait for launcher dismissal before {mode}"
        # A second dispatch would restart the timer or leave two messages.
        for _ in range(100):
            if root.property("messages").toVariant() and not root.property("dispatchPending"):
                break
            QTest.qWait(20)
        # A separate later request: keep watching for 260 ms, past the longest deferred dispatch
        # (250 ms). The window is bounded, so a duplicate sent even later would still pass.
        for _ in range(13):
            if root.property("messages").toVariant() != [mode]:
                break
            QTest.qWait(20)
        assert root.property("messages").toVariant() == [mode] and not root.property("dispatchPending"), \
            f"dispatch {mode} exactly once"

    def reopen(code, output):
        return json.loads(QMetaObject.invokeMethod(root, "reopen", Qt.DirectConnection,
                                                   Q_RETURN_ARG(str), Q_ARG(int, code), Q_ARG(str, output)))

    normal = {"acknowledged": True, "missingScreen": False, "reused": 1, "requested": 1, "failed": []}
    assert reopen(0, json.dumps(normal)) == []
    no_ack = dict(normal, acknowledged=False, missingScreen=None, reused=0)
    unconfirmed, = reopen(0, json.dumps(no_ack))
    unavailable, = reopen(0, json.dumps(dict(normal, missingScreen=True)))
    assert unconfirmed and unavailable and unconfirmed != unavailable
    # Plasma broadcasts OSD text and shared screens show it. Show the count and layout
    # outcome only; open --json keeps the app IDs.
    for desktop_id in ("Editor.desktop", "org.example.VeryLongApplicationNameForAnEditor.desktop"):
        for reply, reason in ((no_ack, unconfirmed), (dict(normal, missingScreen=True), unavailable)):
            combined, = reopen(1, json.dumps(dict(reply, failed=[desktop_id])))
            assert combined == "1 app failed · " + reason, combined
        alone, = reopen(1, json.dumps(dict(normal, failed=[desktop_id])))
        assert alone == "1 app failed", alone
    crowded = dict(normal, missingScreen=True, reused=0, requested=0, failed=["a" * 700 + ".desktop"] * 12)
    crowded, = reopen(1, json.dumps(crowded))
    assert crowded == "12 apps failed · " + unavailable, crowded
    generic, = reopen(127, "")
    assert generic and "private" not in reopen(1, "private path")[0]
    print("Workspace Set feedback: quiet success, combined warnings, missing display and helper failures passed")
    root.deleteLater()
    app.processEvents()

    # Review and Retry: the launcher closes, then the review window starts on its own; nothing
    # runs before the review asks, and closing or dismissing the launcher leaves the review open.
    def review_call(name, *args):
        return json.loads(QMetaObject.invokeMethod(root, name, Qt.DirectConnection, Q_RETURN_ARG(str),
                                                   *[Q_ARG(str, a) for a in args]))

    for how in ("close", "posture", "expanded", "sheet"):
        root = component.create()
        state = review_call("reviewSet", "desk")
        assert not state["card"], "the launcher closes for the review"
        assert state["started"] == [] and state["execs"] == [], "the review waits for the launcher to go"
        assert not state["loaded"], "the review window is built only when a review is asked for"
        QTest.qWait(160)
        state = review_call("reviewState")
        assert state["review"] and state["started"] == [["desk", "Desk"]], state
        assert state["execs"] == [], "main.qml runs no helper command for a review: the window does"
        assert state["area"] == [0, 34, 1440, 866], f"the free area of the screen (34 px top bar): {state}"
        QMetaObject.invokeMethod(root, "dismissLauncher", Qt.DirectConnection, Q_ARG(str, how))
        QTest.qWait(50)
        state = review_call("reviewState")
        assert state["review"] and state["started"] == [["desk", "Desk"]], f"launcher {how} keeps the review: {state}"
        root.deleteLater()
        app.processEvents()
    root = component.create()
    review_call("reviewSet", "../desk")
    QTest.qWait(160)
    assert review_call("reviewState")["started"] == [], "an invalid set id starts nothing"
    print("Workspace Set review: deferred start, no helper call, survives launcher close, posture and sheet dismissal")
    root.deleteLater()
    app.processEvents()

    # The review fits the part of the screen that panels leave free (the applet's
    # availableScreenRect, relative to its screen). Plasma gives an applet only its own screen's
    # panels, so another screen is taken to keep the same edges free; if that screen is gone, the
    # applet's own screen. Also while the review is open. Placement of the set's apps is not
    # involved.
    own = {"name": "A", "virtualX": 0, "virtualY": 0, "width": 1440, "height": 900}
    second = {"name": "B", "virtualX": 1440, "virtualY": 0, "width": 1920, "height": 1080}
    bottom, top, left, right = (0, 0, 1440, 854), (0, 46, 1440, 854), (60, 0, 1380, 900), (0, 0, 1380, 900)
    review_cases = [
        ("a 46 px bottom panel", {"avail": bottom, "screens": [own]}, [0, 0, 1440, 854], None),
        ("a 46 px top panel", {"avail": top, "screens": [own]}, [0, 46, 1440, 854], None),
        ("a 60 px left panel", {"avail": left, "screens": [own]}, [60, 0, 1380, 900], None),
        ("a 60 px right panel", {"avail": right, "screens": [own]}, [0, 0, 1380, 900], None),
        ("no free area known yet", {"avail": (0, 0, 0, 0), "screens": [own]}, [0, 0, 1440, 900], None),
        ("the card on another screen", {"avail": bottom, "screens": [own, second], "output": "B"},
         [1440, 0, 1920, 1034], None),
        ("tablet: the applet's screen", {"avail": bottom, "screens": [own, second], "output": "B", "tablet": True},
         [0, 0, 1440, 854], None),
        ("that screen gone before the review", {"avail": bottom, "screens": [own, second], "output": "B",
                                                "before": [own]}, [0, 0, 1440, 854], None),
        ("other screen moved and resized in place", {"avail": bottom, "screens": [own, second], "output": "B",
                                                      "after": {"resize": True}}, [1440, 0, 1920, 1034],
         [-1280, 25, 1280, 674]),
        ("that screen gone while the review is open", {"avail": bottom, "screens": [own, second], "output": "B",
                                                       "after": {"screens": [own]}}, [1440, 0, 1920, 1034],
         [0, 0, 1440, 854]),
        ("the panel moved to the top while it is open", {"avail": bottom, "screens": [own],
                                                         "after": {"avail": top}}, [0, 0, 1440, 854], [0, 46, 1440, 854]),
    ]
    for label, setup, first, then in review_cases:
        root = component.create()
        got = review_call("placeReview", json.dumps(setup))
        ok = got["first"] == first and got["then"] == (then or first)
        print(("PASS" if ok else "FAIL"), "review area:", label, json.dumps(got))
        if not ok:
            failures.append("review area: " + label)
        root.deleteLater()
        app.processEvents()
    print(f"Review area: {len(review_cases)} cases")
    del component
    del engine
if failures:
    raise SystemExit("Opening request failures: " + ", ".join(failures))
print(f"Opening requests: {len(cases)} cases passed")
