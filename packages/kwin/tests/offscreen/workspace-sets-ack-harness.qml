/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    Loads the real placement main.qml for tiling_lifecycle_test.py's workspace-set-ack scenario,
    which writes Workspace Set requests and reads KWin's replies with the real helper. One output,
    Virtual-1, so a plan naming DP-1 has a missing display.
*/

import QtQuick
import org.kde.kwin as KWinStubs

Item {
    id: harness

    property QtObject script: null
    property string problem: ""

    Component {
        id: fakeDesktop
        QtObject {
            property string id: ""
            property string name: ""
            property bool _destroyed: false
        }
    }

    Component {
        id: fakeOutput
        QtObject {
            property string name: ""
            property rect geometry: Qt.rect(0, 0, 1440, 900)
            property real devicePixelRatio: 1
        }
    }

    function apply() {
        script.applyWorkspaceSetFromIpc();
    }

    Component.onCompleted: {
        const ws = KWinStubs.Workspace;
        const output = fakeOutput.createObject(harness, { name: "Virtual-1" });
        const desktop = fakeDesktop.createObject(harness, { id: "desk-1", name: "Work" });
        ws.screens = [output];
        ws.activeScreen = output;
        ws.desktops = [desktop];
        ws.currentDesktop = desktop;
        ws.windows = [];
        ws.activeWindow = null;
        ws.currentActivity = "act-1";
        ws.activities = ["act-1"];
        const comp = Qt.createComponent("file://" + packagesRoot
            + "/scripts/plasmafusion-placement/contents/ui/main.qml");
        if (comp.status !== Component.Ready) {
            problem = "placement main.qml failed to load: " + comp.errorString();
            return;
        }
        script = comp.createObject(harness);
        if (!script) {
            problem = "placement main.qml createObject returned null";
        }
    }
}
