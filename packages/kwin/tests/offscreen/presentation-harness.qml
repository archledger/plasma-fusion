// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
//
// Offscreen QML harness for packages/kwin/scripts/plasmafusion-presentation/contents/ui/main.qml.
// Driven by packages/kwin/tests/offscreen/presentation_test.py.
import QtQuick
import org.kde.kwin

Item {
    id: harness

    property var script: null
    property var problems: []
    property bool done: false

    component MockWindow: QtObject {
        property string internalId: ""
        property string resourceClass: ""
        property string desktopFileName: ""
        property var deleted: false
        property bool excludeFromCapture: false
        property bool triggerSignalsOnRestore: false
        property var onRestoreHook: null

        onExcludeFromCaptureChanged: {
            if (triggerSignalsOnRestore && !excludeFromCapture && onRestoreHook) {
                onRestoreHook();
            }
        }
    }

    function fail(msg) {
        problems = problems.concat([msg]);
    }

    function assertEq(actual, expected, label) {
        if (actual !== expected) {
            fail(label + ": expected " + JSON.stringify(expected) + ", got " + JSON.stringify(actual));
        }
    }

    property MockWindow wKeepass: MockWindow {
        internalId: "win-keepass"
        resourceClass: "KeePassXC"
        desktopFileName: "org.keepassxc.KeePassXC"
        excludeFromCapture: false
    }
    property MockWindow wSeahorse: MockWindow {
        internalId: "win-seahorse"
        resourceClass: "seahorse"
        desktopFileName: "org.gnome.seahorse.Application"
        excludeFromCapture: false
    }
    property MockWindow wFirefox: MockWindow {
        internalId: "win-firefox"
        resourceClass: "firefox"
        desktopFileName: "org.mozilla.firefox"
        excludeFromCapture: false
    }
    property MockWindow wManual: MockWindow {
        internalId: "win-manual-signal"
        resourceClass: "signal"
        desktopFileName: "signal-desktop"
        excludeFromCapture: true
    }
    property MockWindow wDeleted: MockWindow {
        internalId: "win-deleted-bitwarden"
        resourceClass: "bitwarden"
        desktopFileName: "bitwarden"
        deleted: true
        excludeFromCapture: false
    }
    property MockWindow wDestroyed: MockWindow {
        internalId: "win-destroyed-element"
        resourceClass: "element"
        desktopFileName: "im.element.Element"
        deleted: undefined
        excludeFromCapture: false
    }
    property MockWindow wThunderbird: MockWindow {
        internalId: "win-thunderbird"
        resourceClass: "thunderbird"
        desktopFileName: "org.mozilla.Thunderbird"
        excludeFromCapture: false
    }
    property MockWindow wLateBitwarden: MockWindow {
        internalId: "win-late-bitwarden"
        resourceClass: ""
        desktopFileName: ""
        excludeFromCapture: false
    }
    property MockWindow wPostUnload: MockWindow {
        internalId: "win-post-unload"
        resourceClass: "1password"
        desktopFileName: "1password"
        excludeFromCapture: false
    }

    function setupInitialWindows() {
        Workspace.windows = [wKeepass, wSeahorse, wFirefox, wManual, wDeleted, wDestroyed];
    }

    function checkInactiveStart() {
        assertEq(wKeepass.excludeFromCapture, false, "inactive start leaves keepassxc false");
        assertEq(wSeahorse.excludeFromCapture, false, "inactive start leaves seahorse false");
        assertEq(wFirefox.excludeFromCapture, false, "inactive start leaves firefox false");
        assertEq(wManual.excludeFromCapture, true, "inactive start leaves manual signal true");
        assertEq(wDeleted.excludeFromCapture, false, "inactive start skips deleted window");
        assertEq(wDestroyed.excludeFromCapture, false, "inactive start skips destroyed window");
    }

    function emitConfigChanged() {
        Options.configChanged();
    }

    function checkActivated() {
        assertEq(wKeepass.excludeFromCapture, true, "active excludes keepassxc");
        assertEq(wSeahorse.excludeFromCapture, true, "active excludes seahorse");
        assertEq(wFirefox.excludeFromCapture, false, "active leaves firefox unexcluded");
        assertEq(wManual.excludeFromCapture, true, "active keeps manual signal true");
        assertEq(wDeleted.excludeFromCapture, false, "active ignores deleted window");
        assertEq(wDestroyed.excludeFromCapture, false, "active ignores destroyed window");
    }

    function addDynamicWindows() {
        Workspace.windows = Workspace.windows.concat([wThunderbird, wLateBitwarden]);
        Workspace.windowAdded(wThunderbird);
        Workspace.windowAdded(wLateBitwarden);
        assertEq(wThunderbird.excludeFromCapture, true, "windowAdded excludes thunderbird");
        assertEq(wLateBitwarden.excludeFromCapture, false, "unnamed window not excluded yet");

        // Late desktopFileName assignment after map triggers exclusion.
        wLateBitwarden.desktopFileName = "bitwarden.desktop";
        assertEq(wLateBitwarden.excludeFromCapture, true, "late desktopFileName change excludes bitwarden");

        // Dead/destroyed windowAdded must not throw or mutate.
        Workspace.windowAdded(wDeleted);
        Workspace.windowAdded(wDestroyed);
        assertEq(wDeleted.excludeFromCapture, false, "windowAdded ignores deleted window");
        assertEq(wDestroyed.excludeFromCapture, false, "windowAdded ignores destroyed window");
    }

    function checkAfterThunderbirdRemovedFromList() {
        assertEq(wThunderbird.excludeFromCapture, false, "removing thunderbird from ExcludedApps restores it");
        assertEq(wKeepass.excludeFromCapture, true, "keepassxc remains excluded");
        assertEq(wSeahorse.excludeFromCapture, true, "seahorse remains excluded");
        assertEq(wLateBitwarden.excludeFromCapture, true, "late bitwarden remains excluded");
        assertEq(wManual.excludeFromCapture, true, "manual signal remains excluded");
    }

    function checkDeactivated() {
        assertEq(wKeepass.excludeFromCapture, false, "deactivation restores keepassxc");
        assertEq(wSeahorse.excludeFromCapture, false, "deactivation restores seahorse");
        assertEq(wLateBitwarden.excludeFromCapture, false, "deactivation restores bitwarden");
        assertEq(wThunderbird.excludeFromCapture, false, "thunderbird stays false");
        assertEq(wFirefox.excludeFromCapture, false, "firefox stays false");
        assertEq(wManual.excludeFromCapture, true, "deactivation NEVER clears manual exclusion on signal");
    }

    function armTeardownReentryTrap() {
        // When Component.onDestruction restores wKeepass, synchronously emit KWin signals to prove
        // going=true and disconnected signals prevent any re-entry or KWin.readConfig access.
        wKeepass.triggerSignalsOnRestore = true;
        wKeepass.onRestoreHook = function () {
            Options.configChanged();
            Workspace.windowAdded(wPostUnload);
        };
    }

    function checkAfterUnload() {
        assertEq(wKeepass.excludeFromCapture, false, "unload restores keepassxc");
        assertEq(wSeahorse.excludeFromCapture, false, "unload restores seahorse");
        assertEq(wLateBitwarden.excludeFromCapture, false, "unload restores bitwarden");
        assertEq(wManual.excludeFromCapture, true, "unload NEVER clears manual exclusion on signal");
        assertEq(wPostUnload.excludeFromCapture, false, "reentry trap during unload did not exclude new window");

        // Signals emitted AFTER unload must not invoke destroyed script handlers.
        Workspace.windows = Workspace.windows.concat([wPostUnload]);
        Workspace.windowAdded(wPostUnload);
        Options.configChanged();
        assertEq(wPostUnload.excludeFromCapture, false, "post-unload signals do nothing");
    }
}
