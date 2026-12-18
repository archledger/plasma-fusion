// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import org.kde.pipewire.monitor as Monitor

import "../../code/chips.js" as Chips

// A camera in use, combining PipeWire (kpipewire's camera monitor + `pw-dump` for reader apps) and
// direct V4L2 `/dev/video*` readers (`plasma-fusion-v4l2-readers`, KDE #482614). Readers from both
// sources are merged and deduplicated in Chips.mergeCameraReaders(). main.qml loads this file with
// a Loader, so a system without kpipewire's QML module has no camera chip.
Item {
    id: camera

    // Debug output for tests: QT_LOGGING_RULES="org.plasmafusion.livechips.debug=true".
    LoggingCategory {
        id: log
        name: "org.plasmafusion.livechips"
        defaultLogLevel: LoggingCategory.Warning
    }

    readonly property bool pipewireInUse: monitor.detectionAvailable && monitor.runningCount > 0
    readonly property bool inUse: pipewireInUse || v4l2List.length > 0
    // The names of the running cameras ("Integrated Camera", "USB Camera").
    property var cameras: []
    // Enriched merged readers: [{ name, pid, appId, camera, device, source }].
    property var readers: []
    // The app names reading them (backward-compatible string list).
    property var apps: []
    // How often PipeWire readers are looked up again while a PipeWire camera runs (ms).
    property int refreshInterval: 10000
    // Direct V4L2 `/dev/video*` polling (disabled automatically if helper exits 127).
    property bool v4l2Enabled: true
    property bool v4l2Available: true
    property int v4l2Interval: 4000

    property var _monitorCameras: []
    property var _pwReaders: []
    property var v4l2List: []
    property bool _v4l2Pending: false

    // Canonical 5-path HELPER_DIRS lookup (matching tools/device/fusion-config.sh).
    readonly property string v4l2Command: "sh -c 'for d in \"$HOME/.local/libexec/plasma-fusion\" "
        + "/usr/local/libexec/plasma-fusion /usr/libexec/plasma-fusion /usr/lib/plasma-fusion "
        + "/run/current-system/sw/libexec/plasma-fusion; do "
        + "if [ -x \"$d/plasma-fusion-v4l2-readers\" ]; then exec \"$d/plasma-fusion-v4l2-readers\"; fi; done; "
        + "exit 127'"

    function publishState(): void {
        const merged = Chips.mergeCameraReaders(_pwReaders, v4l2List);
        const camNames = [];
        for (const name of _monitorCameras) {
            if (name !== "" && camNames.indexOf(name) < 0) {
                camNames.push(name);
            }
        }
        for (const r of v4l2List) {
            if (r.camera !== "" && camNames.indexOf(r.camera) < 0) {
                camNames.push(r.camera);
            }
        }
        const appNames = [];
        for (const r of merged) {
            if (r.name !== "" && appNames.indexOf(r.name) < 0) {
                appNames.push(r.name);
            }
        }
        cameras = camNames;
        readers = merged;
        apps = appNames;
    }

    function refresh(): void {
        const names = [];
        for (let i = 0; i < rows.count; ++i) {
            const row = rows.objectAt(i);
            if (row && row.running && row.name !== "" && names.indexOf(row.name) < 0) {
                names.push(row.name);
            }
        }
        _monitorCameras = names;
        if (pipewireInUse) {
            // The app's stream links to the camera a moment after the camera starts: a second look.
            lookUp();
            again.restart();
        } else {
            again.stop();
            _pwReaders = [];
            publishState();
        }
    }

    function lookUp(): void {
        exec.run("pw-dump 2>/dev/null", (code, out) => {
            if (!camera.pipewireInUse) {
                return;
            }
            let objects = null;
            try {
                objects = JSON.parse(out);
            } catch (e) {
                objects = null;
            }
            camera._pwReaders = Chips.cameraReaders(objects);
            camera.publishState();
            console.debug(log, "livechips: camera apps " + JSON.stringify(camera.apps) + " (" + (code === 0 ? "pw-dump" : "no pw-dump") + ")");
        });
    }

    function lookUpV4l2(): void {
        if (!v4l2Enabled || !v4l2Available || _v4l2Pending) {
            return;
        }
        _v4l2Pending = true;
        exec.run(v4l2Command, (code, out) => {
            camera._v4l2Pending = false;
            if (code === 127) {
                camera.v4l2Available = false;
                camera.v4l2List = [];
                camera.publishState();
                console.debug(log, "livechips: plasma-fusion-v4l2-readers not installed; V4L2 polling disabled");
                return;
            }
            if (code !== 0) {
                camera.v4l2List = [];
                camera.publishState();
                console.debug(log, "livechips: v4l2 helper exited " + code);
                return;
            }
            let parsed = null;
            try {
                parsed = JSON.parse(out);
            } catch (e) {
                parsed = null;
            }
            const next = Chips.v4l2Readers(parsed);
            if (JSON.stringify(next) !== JSON.stringify(camera.v4l2List)) {
                camera.v4l2List = next;
                camera.publishState();
                console.debug(log, "livechips: v4l2 camera readers " + JSON.stringify(next));
            }
        });
    }

    onPipewireInUseChanged: Qt.callLater(refresh)
    onV4l2EnabledChanged: {
        if (!v4l2Enabled && v4l2List.length > 0) {
            v4l2List = [];
            publishState();
        }
    }

    Timer {
        id: again
        interval: 1500
        onTriggered: camera.lookUp()
    }
    Timer {
        interval: camera.refreshInterval
        repeat: true
        running: camera.pipewireInUse
        onTriggered: camera.lookUp()
    }
    Timer {
        id: v4l2Timer
        interval: camera.v4l2Interval
        repeat: true
        running: camera.v4l2Enabled && camera.v4l2Available
        onTriggered: camera.lookUpV4l2()
    }

    Exec {
        id: exec
    }

    Monitor.MediaMonitor {
        id: monitor
        role: Monitor.MediaRole.Camera
    }
    Instantiator {
        id: rows
        model: monitor
        delegate: QtObject {
            required property var model
            required property string display
            readonly property string name: String(display || "")
            readonly property bool running: model.state === Monitor.NodeState.Running
            onRunningChanged: Qt.callLater(camera.refresh)
            onNameChanged: Qt.callLater(camera.refresh)
        }
        onObjectAdded: Qt.callLater(camera.refresh)
        onObjectRemoved: Qt.callLater(camera.refresh)
    }
}
