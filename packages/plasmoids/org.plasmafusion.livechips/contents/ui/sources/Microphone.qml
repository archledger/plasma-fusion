// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import org.kde.plasma.private.volume

import "../../code/chips.js" as Chips

// The apps recording from a real microphone: every SourceOutput in SourceOutputModel that is not
// virtual, whose DeviceIndex (or PipeWire target property when DeviceIndex is PA_INVALID_INDEX)
// belongs to a real (non-monitor) source in SourceModel, and whose PipeWire/PulseAudio properties
// do not mark it as a sink monitor or DSP/test loopback (catching cava, OBS desktop audio,
// EasyEffects output monitors, and pw-loopback). main.qml loads this file with a Loader, so a
// system without plasma-pa's QML module has no microphone chip.
Item {
    id: microphone

    // One entry per real microphone stream: { name, muted, setMuted(bool) }.
    property var apps: []
    readonly property bool inUse: apps.length > 0

    function sourceSnapshot(): var {
        const indices = [];
        const names = [];
        const monitorNames = [];
        const indexRole = sources.role("Index");
        const nameRole = sources.role("Name");
        const propsRole = sources.role("Properties");
        if (indexRole < 0) {
            return { indices: indices, names: names, monitorNames: monitorNames };
        }
        const count = sources.rowCount();
        for (let i = 0; i < count; ++i) {
            const idx = sources.index(i, 0);
            const sname = nameRole >= 0 ? String(sources.data(idx, nameRole) || "").trim().toLowerCase() : "";
            const props = propsRole >= 0 ? sources.data(idx, propsRole) : null;
            const devClass = props && typeof props === "object"
                ? String(props["device.class"] || "").trim().toLowerCase() : "";
            const isMonitor = (sname.length >= 8 && sname.slice(-8) === ".monitor") || devClass === "monitor";
            if (isMonitor) {
                if (sname.length > 0) {
                    monitorNames.push(sname);
                }
                continue;
            }
            const devIndex = Number(sources.data(idx, indexRole));
            if (isFinite(devIndex) && devIndex >= 0 && devIndex !== Chips.PA_INVALID_INDEX) {
                indices.push(devIndex);
                if (sname.length > 0) {
                    names.push(sname);
                }
                if (props && typeof props === "object") {
                    const nname = String(props["node.name"] || "").trim().toLowerCase();
                    if (nname.length > 0 && nname !== sname
                            && !(nname.length >= 8 && nname.slice(-8) === ".monitor")) {
                        names.push(nname);
                    }
                }
            }
        }
        return { indices: indices, names: names, monitorNames: monitorNames };
    }

    function refresh(): void {
        const snap = sourceSnapshot();
        const list = [];
        if (snap.indices.length > 0) {
            for (let i = 0; i < rows.count; ++i) {
                const row = rows.objectAt(i);
                if (row && Chips.isRealMicStream(row, snap.indices, snap.names, snap.monitorNames)) {
                    list.push(row);
                }
            }
        }
        apps = list;
    }

    SourceModel {
        id: sources
    }
    Connections {
        target: sources
        function onRowsInserted() { Qt.callLater(microphone.refresh); }
        function onRowsRemoved() { Qt.callLater(microphone.refresh); }
        function onModelReset() { Qt.callLater(microphone.refresh); }
        function onDataChanged() { Qt.callLater(microphone.refresh); }
    }

    Instantiator {
        id: rows
        model: SourceOutputModel {}
        delegate: QtObject {
            required property var model
            readonly property bool virtualStream: model.VirtualStream === true
            readonly property real deviceIndex: model.DeviceIndex !== undefined && model.DeviceIndex !== null
                ? Number(model.DeviceIndex) : -1
            readonly property var properties: model.Properties || ({})
            // The app's name as plasma-pa's own list shows it.
            readonly property string name: {
                const client = model.Client;
                if (client && client.name && client.name !== "pipewire-media-session") {
                    return String(client.name);
                }
                return String(model.Name || "");
            }
            readonly property bool muted: model.Muted === true
            function setMuted(value: bool): void {
                model.Muted = value;
            }
            onVirtualStreamChanged: Qt.callLater(microphone.refresh)
            onDeviceIndexChanged: Qt.callLater(microphone.refresh)
            onPropertiesChanged: Qt.callLater(microphone.refresh)
            onNameChanged: Qt.callLater(microphone.refresh)
            onMutedChanged: Qt.callLater(microphone.refresh)
        }
        onObjectAdded: Qt.callLater(microphone.refresh)
        onObjectRemoved: Qt.callLater(microphone.refresh)
    }

    Component.onCompleted: Qt.callLater(refresh)
}
