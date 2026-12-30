/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Offscreen QML harness for plasmafusion-tablet border preservation (test use only): loads the
    real plasmafusion-tablet/contents/ui/main.qml against the stand-in org.kde.kwin module and
    verifies that enter() -> leave() preserves noBorder on CSD windows (Chrome, Electron, Firefox,
    GTK 4) while still restoring SSD title bars that tablet mode removed.
*/

pragma ComponentBehavior: Bound

import QtQuick
import org.kde.kwin as KWinStubs

Item {
    id: harness

    property bool done: false
    property var problems: []
    property int checks: 0
    property var script: null
    property var screenObj: null
    property var desktopObj: null

    function fail(message) {
        problems = problems.concat([message]);
    }

    function expect(condition, message) {
        checks += 1;
        if (!condition) {
            fail(message);
        }
    }

    Component {
        id: fakeScreen
        QtObject {
            property string name: "eDP-1"
            property rect geometry: Qt.rect(0, 0, 1440, 900)
            property real devicePixelRatio: 1
            signal scaleChanged()
        }
    }

    Component {
        id: fakeDesktop
        QtObject {
            property string id: "desktop-1"
            property string name: "Desktop 1"
        }
    }

    Component {
        id: fakeTile
        QtObject {
            property rect relativeGeometry: Qt.rect(0.5, 0, 0.5, 1)
            property rect absoluteGeometry: Qt.rect(720, 34, 720, 866)
            property var parent: null
            function unmanage(w) {
                if (w && w.tile === this) {
                    w.tile = null;
                }
            }
        }
    }

    Component {
        id: fakeWindow
        QtObject {
            id: win
            property string internalId: ""
            property string resourceClass: ""
            property string resourceName: ""
            property string caption: ""
            property bool deleted: false
            property bool normalWindow: true
            property bool dock: false
            property bool onScreenDisplay: false
            property bool maximizable: true
            property bool fullScreen: false
            property bool minimized: false
            property bool skipTaskbar: false
            // "transient" is a reserved QML identifier; omitting it leaves w.transient undefined (falsy).
            property bool modal: false
            property var transientFor: null
            property bool onAllDesktops: false
            property var desktops: []
            property var activities: []
            property var output: null
            property var tile: null
            property int maximizeMode: 0
            property bool csd: false
            property bool clearNoBorderOnUnmax: false
            property bool noBorder: false
            property size minSize: Qt.size(200, 150)
            property size maxSize: Qt.size(4096, 4096)
            property rect frameGeometry: Qt.rect(100, 100, 900, 600)
            property real opacity: 1
            property bool hidden: false
            signal decorationPolicyChanged()
            signal maximizedChanged()

            onNoBorderChanged: decorationPolicyChanged()

            function setMaximize(vertical, horizontal, rect) {
                const nextMode = (vertical ? 1 : 0) | (horizontal ? 2 : 0);
                if (nextMode === 3 && KWinStubs.Options.borderlessMaximizedWindows) {
                    noBorder = true;
                } else if (nextMode === 0 && KWinStubs.Options.borderlessMaximizedWindows) {
                    if (!csd || clearNoBorderOnUnmax) {
                        noBorder = false;
                    }
                }
                if (rect !== undefined && rect !== null) {
                    frameGeometry = rect;
                }
                maximizeMode = nextMode;
                maximizedChanged();
            }

            function exitFullScreen(nextMode) {
                maximizeMode = nextMode;
                noBorder = (nextMode === 3 && KWinStubs.Options.borderlessMaximizedWindows) ? true : csd;
                fullScreen = false;
            }
        }
    }

    Connections {
        target: KWinStubs.Options
        function onBorderlessMaximizedWindowsChanged() {
            if (!KWinStubs.Options.borderlessMaximizedWindows) {
                return;
            }
            const list = KWinStubs.Workspace.windows;
            for (let i = 0; i < list.length; ++i) {
                const w = list[i];
                if (w && !w.deleted && w.maximizeMode === 3 && !w.noBorder) {
                    w.noBorder = true;
                }
            }
        }
    }

    function mkWin(props) {
        const base = {
            output: screenObj,
            desktops: [desktopObj],
            activities: ["a"]
        };
        for (const k in props) {
            base[k] = props[k];
        }
        return fakeWindow.createObject(harness, base);
    }

    function resetWorkspace(borderlessLaptop) {
        KWinStubs.Options.placement = 0;
        KWinStubs.Options.borderlessMaximizedWindows = borderlessLaptop;
        KWinStubs.Options.interactiveWindowMoveEnabled = true;
        KWinStubs.Workspace.windows = [];
        KWinStubs.Workspace.activeWindow = null;
        KWinStubs.Workspace.quickTileRequest = function (role) {
            const aw = KWinStubs.Workspace.activeWindow;
            if (!aw) {
                return;
            }
            const geom = role === 0 ? Qt.rect(0, 0, 0.5, 1) : Qt.rect(0.5, 0, 0.5, 1);
            const abs = role === 0 ? Qt.rect(0, 34, 720, 866) : Qt.rect(720, 34, 720, 866);
            aw.tile = fakeTile.createObject(harness, { relativeGeometry: geom, absoluteGeometry: abs });
        };
    }

    function addWindow(w) {
        KWinStubs.Workspace.windows = KWinStubs.Workspace.windows.concat([w]);
        KWinStubs.Workspace.windowAdded(w);
    }

    function runAll() {
        screenObj = fakeScreen.createObject(harness);
        desktopObj = fakeDesktop.createObject(harness);
        KWinStubs.Workspace.screens = [screenObj];
        KWinStubs.Workspace.activeScreen = screenObj;
        KWinStubs.Workspace.desktops = [desktopObj];
        KWinStubs.Workspace.currentDesktop = desktopObj;
        KWinStubs.Workspace.currentActivity = "a";
        KWinStubs.Workspace.maximizeArea = Qt.rect(0, 34, 1440, 866);

        const comp = Qt.createComponent("file://" + scriptDir + "/contents/ui/main.qml");
        if (comp.status !== Component.Ready) {
            fail("plasmafusion-tablet main.qml failed to load: " + comp.errorString());
            done = true;
            return;
        }
        script = comp.createObject(harness);
        if (!script) {
            fail("plasmafusion-tablet main.qml createObject returned null");
            done = true;
            return;
        }

        // ---- Scenario 1: Pre-existing maximized CSD (Chrome/Electron) & SSD (Konsole) windows
        resetWorkspace(false);
        const chromeMax = mkWin({
            internalId: "s1-chrome",
            resourceClass: "google-chrome",
            csd: true,
            noBorder: true,
            maximizeMode: 3
        });
        const electronMax = mkWin({
            internalId: "s1-electron",
            resourceClass: "code",
            csd: true,
            noBorder: true,
            maximizeMode: 3
        });
        const konsoleMax = mkWin({
            internalId: "s1-konsole",
            resourceClass: "org.kde.konsole",
            csd: false,
            noBorder: false,
            maximizeMode: 3
        });
        const firefoxUserNoBar = mkWin({
            internalId: "s1-user-nobar",
            resourceClass: "org.kde.okular",
            csd: false,
            noBorder: true,
            maximizeMode: 3
        });
        KWinStubs.Workspace.windows = [chromeMax, electronMax, konsoleMax, firefoxUserNoBar];

        script.enter();
        expect(script.applied === true, "s1: tablet policy applied");
        expect(KWinStubs.Options.borderlessMaximizedWindows === true, "s1: borderless option enabled");
        expect(konsoleMax.noBorder === true, "s1: maximized SSD window loses title bar in tablet mode");
        expect(chromeMax.noBorder === true, "s1: maximized CSD Chrome stays borderless in tablet mode");
        expect(electronMax.noBorder === true, "s1: maximized CSD Electron stays borderless in tablet mode");

        script.leave();
        expect(script.applied === false, "s1: tablet policy left");
        expect(KWinStubs.Options.borderlessMaximizedWindows === false, "s1: borderless option restored");
        expect(chromeMax.noBorder === true, "s1: maximized CSD Chrome keeps noBorder === true after leave()");
        expect(electronMax.noBorder === true, "s1: maximized CSD Electron keeps noBorder === true after leave()");
        expect(firefoxUserNoBar.noBorder === true, "s1: pre-existing user-borderless maximized window keeps noBorder === true");
        expect(konsoleMax.noBorder === false, "s1: maximized SSD Konsole restores noBorder === false after leave()");

        // ---- Scenario 2: Pre-existing floating CSD & SSD -> enter -> user unmax -> user remax -> leave
        resetWorkspace(false);
        const chromeFloat = mkWin({
            internalId: "s2-chrome",
            resourceClass: "google-chrome",
            csd: true,
            noBorder: true,
            maximizeMode: 0
        });
        const dolphinFloat = mkWin({
            internalId: "s2-dolphin",
            resourceClass: "org.kde.dolphin",
            csd: false,
            noBorder: false,
            maximizeMode: 0
        });
        KWinStubs.Workspace.windows = [chromeFloat, dolphinFloat];

        script.enter();
        expect(chromeFloat.maximizeMode === 3 && dolphinFloat.maximizeMode === 3, "s2: floating windows maximized");
        // User un-maximizes both in tablet mode, then re-maximizes both before unfolding.
        chromeFloat.setMaximize(false, false);
        dolphinFloat.setMaximize(false, false);
        script.settleUnmaximized();
        chromeFloat.tile = null;
        dolphinFloat.tile = null;
        chromeFloat.setMaximize(true, true);
        dolphinFloat.setMaximize(true, true);

        script.leave();
        expect(chromeFloat.noBorder === true, "s2: re-maximized CSD Chrome keeps noBorder === true after leave()");
        expect(dolphinFloat.noBorder === false, "s2: re-maximized SSD Dolphin restores noBorder === false after leave()");

        // ---- Scenario 3: Pre-existing minimized maximized CSD & SSD -> un-minimized in tablet -> leave
        resetWorkspace(false);
        const chromeMin = mkWin({
            internalId: "s3-chrome-min",
            resourceClass: "brave-browser",
            csd: true,
            noBorder: true,
            maximizeMode: 3,
            minimized: true
        });
        const konsoleMin = mkWin({
            internalId: "s3-konsole-min",
            resourceClass: "org.kde.konsole",
            csd: false,
            noBorder: false,
            maximizeMode: 3,
            minimized: true
        });
        KWinStubs.Workspace.windows = [chromeMin, konsoleMin];

        script.enter();
        chromeMin.minimized = false;
        konsoleMin.minimized = false;
        script.leave();
        expect(chromeMin.noBorder === true, "s3: un-minimized CSD Brave keeps noBorder === true after leave()");
        expect(konsoleMin.noBorder === false, "s3: un-minimized SSD Konsole restores noBorder === false after leave()");

        // ---- Scenario 4: Opened floating in tablet mode (e.g. X11 position hints), then maximized -> leave
        resetWorkspace(false);
        script.enter();
        const openedCsdFloat = mkWin({
            internalId: "s4-csd-float",
            resourceClass: "google-chrome",
            csd: true,
            clearNoBorderOnUnmax: true,
            noBorder: true,
            maximizeMode: 0
        });
        const openedCsdRemax = mkWin({
            internalId: "s4-csd-remax",
            resourceClass: "vivaldi-stable",
            csd: true,
            noBorder: true,
            maximizeMode: 0
        });
        const openedSsdFloat = mkWin({
            internalId: "s4-ssd-float",
            resourceClass: "org.kde.kwrite",
            csd: false,
            noBorder: false,
            maximizeMode: 0
        });
        addWindow(openedCsdFloat);
        addWindow(openedCsdRemax);
        addWindow(openedSsdFloat);
        // Simulate openedCheck maximizing windows that opened floating (200 ms check), and
        // user manually maximizing openedCsdRemax and openedSsdFloat.
        script.maximizedByUs[script.key(openedCsdFloat)] = true;
        openedCsdFloat.setMaximize(true, true);
        openedCsdRemax.setMaximize(true, true);
        openedSsdFloat.setMaximize(true, true);

        script.leave();
        expect(openedCsdFloat.noBorder === true, "s4: CSD opened floating & maximized by tablet keeps noBorder === true");
        expect(openedCsdRemax.noBorder === true, "s4: CSD opened floating & maximized by user keeps noBorder === true");
        expect(openedSsdFloat.noBorder === false, "s4: SSD opened floating & maximized restores noBorder === false");

        // ---- Scenario 5: Opened ALREADY maximized in tablet mode -> user unmax -> user remax -> leave
        resetWorkspace(false);
        script.enter();
        const openedCsdMax = mkWin({
            internalId: "s5-csd-max",
            resourceClass: "chromium",
            csd: true,
            noBorder: true,
            maximizeMode: 3
        });
        const openedSsdMax = mkWin({
            internalId: "s5-ssd-max",
            resourceClass: "org.kde.dolphin",
            csd: false,
            noBorder: true,
            maximizeMode: 3
        });
        addWindow(openedCsdMax);
        addWindow(openedSsdMax);
        openedCsdMax.setMaximize(false, false);
        openedSsdMax.setMaximize(false, false);
        script.settleUnmaximized();
        openedCsdMax.tile = null;
        openedSsdMax.tile = null;
        openedCsdMax.setMaximize(true, true);
        openedSsdMax.setMaximize(true, true);

        script.leave();
        expect(openedCsdMax.noBorder === true, "s5: CSD opened maximized, unmaxed & remaxed keeps noBorder === true");
        expect(openedSsdMax.noBorder === false, "s5: SSD opened maximized, unmaxed & remaxed restores noBorder === false");

        // ---- Scenario 6: Pre-existing tiled CSD & SSD windows -> enter -> leave
        resetWorkspace(false);
        const chromeTiled = mkWin({
            internalId: "s6-chrome-tile",
            resourceClass: "google-chrome",
            csd: true,
            noBorder: true,
            tile: fakeTile.createObject(harness)
        });
        const kateTiled = mkWin({
            internalId: "s6-kate-tile",
            resourceClass: "org.kde.kate",
            csd: false,
            noBorder: false,
            tile: fakeTile.createObject(harness)
        });
        KWinStubs.Workspace.windows = [chromeTiled, kateTiled];

        script.enter();
        expect(kateTiled.noBorder === true, "s6: tiled SSD Kate loses title bar in tablet mode");
        script.leave();
        expect(chromeTiled.noBorder === true, "s6: tiled CSD Chrome keeps noBorder === true after leave()");
        expect(kateTiled.noBorder === false, "s6: tiled SSD Kate restores noBorder === false after leave()");

        // ---- Scenario 7: laptopBorderless === true leaves maximized SSD & CSD borderless
        resetWorkspace(true);
        const ssdBorderless = mkWin({
            internalId: "s7-ssd",
            resourceClass: "org.kde.konsole",
            csd: false,
            noBorder: true,
            maximizeMode: 3
        });
        const csdBorderless = mkWin({
            internalId: "s7-csd",
            resourceClass: "google-chrome",
            csd: true,
            noBorder: true,
            maximizeMode: 3
        });
        KWinStubs.Workspace.windows = [ssdBorderless, csdBorderless];
        script.enter();
        script.leave();
        expect(KWinStubs.Options.borderlessMaximizedWindows === true, "s7: laptop borderless setting kept");
        expect(ssdBorderless.noBorder === true, "s7: maximized SSD stays borderless when laptopBorderless is true");
        expect(csdBorderless.noBorder === true, "s7: maximized CSD stays borderless when laptopBorderless is true");

        // ---- Scenario 8: Windows excluded from geometry eligible() (dialogs, transients, modals,
        // skipTaskbar) still have their pre-policy border state tracked so SSD dialogs restore
        // noBorder === false on leave() while CSD dialogs preserve noBorder === true.
        resetWorkspace(false);
        const ssdTransientDialog = {
            internalId: "s8-ssd-transient",
            resourceClass: "org.kde.kwrite",
            resourceName: "kwrite",
            deleted: false,
            normalWindow: false,
            transient: true,
            modal: false,
            skipTaskbar: false,
            maximizable: true,
            fullScreen: false,
            minimized: false,
            output: screenObj,
            maximizeMode: 3,
            noBorder: false
        };
        const csdTransientDialog = {
            internalId: "s8-csd-transient",
            resourceClass: "google-chrome",
            resourceName: "google-chrome",
            deleted: false,
            normalWindow: false,
            transient: true,
            modal: false,
            skipTaskbar: false,
            maximizable: true,
            fullScreen: false,
            minimized: false,
            output: screenObj,
            maximizeMode: 3,
            noBorder: true
        };
        const ssdModalDialog = mkWin({
            internalId: "s8-ssd-modal",
            resourceClass: "org.kde.dolphin",
            normalWindow: false,
            modal: true,
            csd: false,
            noBorder: false,
            maximizeMode: 3
        });
        const ssdSkipTaskbar = mkWin({
            internalId: "s8-ssd-skip",
            resourceClass: "org.kde.konsole",
            normalWindow: true,
            skipTaskbar: true,
            csd: false,
            noBorder: false,
            maximizeMode: 3
        });
        KWinStubs.Workspace.windows = [ssdTransientDialog, csdTransientDialog, ssdModalDialog, ssdSkipTaskbar];

        script.enter();
        expect(ssdTransientDialog.noBorder === true, "s8: maximized SSD transient dialog loses title bar in tablet mode");
        expect(ssdModalDialog.noBorder === true, "s8: maximized SSD modal dialog loses title bar in tablet mode");
        expect(ssdSkipTaskbar.noBorder === true, "s8: maximized SSD skipTaskbar window loses title bar in tablet mode");
        expect(csdTransientDialog.noBorder === true, "s8: maximized CSD transient dialog stays borderless in tablet mode");

        // Also open floating SSD and CSD dialogs while in tablet mode and maximize them manually.
        const openedSsdDialog = mkWin({
            internalId: "s8-opened-ssd-dialog",
            resourceClass: "org.kde.kwrite",
            normalWindow: false,
            modal: true,
            csd: false,
            noBorder: false,
            maximizeMode: 0
        });
        const openedCsdDialog = mkWin({
            internalId: "s8-opened-csd-dialog",
            resourceClass: "google-chrome",
            normalWindow: false,
            modal: true,
            csd: true,
            noBorder: true,
            maximizeMode: 0
        });
        addWindow(openedSsdDialog);
        addWindow(openedCsdDialog);
        openedSsdDialog.setMaximize(true, true);
        openedCsdDialog.setMaximize(true, true);

        script.leave();
        expect(ssdTransientDialog.noBorder === false, "s8: maximized SSD transient dialog restores noBorder === false after leave()");
        expect(ssdModalDialog.noBorder === false, "s8: maximized SSD modal dialog restores noBorder === false after leave()");
        expect(ssdSkipTaskbar.noBorder === false, "s8: maximized SSD skipTaskbar window restores noBorder === false after leave()");
        expect(csdTransientDialog.noBorder === true, "s8: maximized CSD transient dialog keeps noBorder === true after leave()");
        expect(openedSsdDialog.noBorder === false, "s8: SSD dialog opened floating & maximized restores noBorder === false after leave()");
        expect(openedCsdDialog.noBorder === true, "s8: CSD dialog opened floating & maximized keeps noBorder === true after leave()");

        // ---- Scenario 9: Windows fullscreen when tablet mode starts that exit fullscreen
        // during tablet mode track border ownership and restore SSD title bars on leave()
        // without adding SSD frames to CSD windows or disturbing still-fullscreen windows.
        resetWorkspace(false);
        const ssdFsToMax = mkWin({
            internalId: "s9-ssd-fs-max",
            resourceClass: "org.kde.konsole",
            csd: false,
            fullScreen: true,
            noBorder: true,
            maximizeMode: 3
        });
        const ssdFsToFloat = mkWin({
            internalId: "s9-ssd-fs-float",
            resourceClass: "org.kde.kwrite",
            csd: false,
            fullScreen: true,
            noBorder: true,
            maximizeMode: 0
        });
        const csdFsToFloat = mkWin({
            internalId: "s9-csd-fs-float",
            resourceClass: "google-chrome",
            csd: true,
            fullScreen: true,
            noBorder: true,
            maximizeMode: 0
        });
        const ssdStaysFs = mkWin({
            internalId: "s9-ssd-stays-fs",
            resourceClass: "mpv",
            csd: false,
            fullScreen: true,
            noBorder: true,
            maximizeMode: 3
        });
        KWinStubs.Workspace.windows = [ssdFsToMax, ssdFsToFloat, csdFsToFloat, ssdStaysFs];

        script.enter();
        ssdFsToMax.exitFullScreen(3);
        expect(ssdFsToMax.noBorder === true, "s9: SSD exiting fullscreen to maximized stays borderless in tablet mode");
        ssdFsToFloat.exitFullScreen(0);
        expect(ssdFsToFloat.noBorder === false, "s9: SSD exiting fullscreen to floating shows title bar");
        ssdFsToFloat.setMaximize(true, true);
        expect(ssdFsToFloat.noBorder === true, "s9: SSD maximized after fullscreen exit loses title bar in tablet mode");
        csdFsToFloat.exitFullScreen(0);
        csdFsToFloat.setMaximize(true, true);

        script.leave();
        expect(ssdFsToMax.noBorder === false, "s9: SSD exiting fullscreen directly to maximized restores noBorder === false on leave()");
        expect(ssdFsToFloat.noBorder === false, "s9: SSD exiting fullscreen to floating then maximized restores noBorder === false on leave()");
        expect(csdFsToFloat.noBorder === true, "s9: CSD exiting fullscreen to floating then maximized keeps noBorder === true on leave()");
        expect(ssdStaysFs.noBorder === true, "s9: window still fullscreen at leave() keeps noBorder === true");

        resetWorkspace(false);
        script.enter();
        const filelight = mkWin({
            internalId: "rules-filelight", resourceClass: "org.kde.filelight",
            maximizeMode: 3, noBorder: true
        });
        const kcalc = mkWin({
            internalId: "rules-kcalc", resourceClass: "org.kde.kcalc",
            maximizeMode: 3, noBorder: true
        });
        addWindow(filelight);
        addWindow(kcalc);
        script.leave();
        expect(!filelight.noBorder && filelight.maximizeMode === 0, "Filelight: server wins over none");
        expect(kcalc.noBorder && kcalc.maximizeMode === 0, "KCalc: apply initially keeps no bar");

        // The panel is already 34 px high but KWin still reserves its tablet height of 44 px.
        resetWorkspace(false);
        KWinStubs.Workspace.maximizeArea = Qt.rect(0, 44, 1440, 856);
        script.enter();
        const opened = mkWin({
            internalId: "s10-dolphin", resourceClass: "org.kde.dolphin",
            maximizeMode: 3, noBorder: true
        });
        addWindow(opened);
        script.barWindows = [{
            dock: true, resourceClass: "plasmashell", output: screenObj, deleted: false,
            x: 0, y: 0, width: 1440, height: 34, hidden: false
        }];
        script.appliedChanged.connect(function () {
            expect(opened.frameGeometry === Qt.rect(216, 164, 1008, 606),
                "s10: center the window at 70% of the laptop work area");
            expect(!opened.noBorder && opened.maximizeMode === 0, "s10: restore the title bar");
            harness.done = true;
        });
        script.sync();
        expect(script.applied && opened.maximizeMode === 3, "s10: wait for the laptop work area");
        KWinStubs.Workspace.maximizeArea = Qt.rect(0, 34, 1440, 866);
    }

    Component.onCompleted: Qt.callLater(runAll)
}
