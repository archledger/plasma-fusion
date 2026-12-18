// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import org.kde.plasma.private.volume

import "../../code/chips.js" as Chips

// The apps recording from a real microphone: every SourceOutput in SourceOutputModel that is not
// virtual, whose DeviceIndex belongs to a real (non-monitor) source in SourceModel, and whose
// PipeWire/PulseAudio properties do not mark it as a sink monitor or DSP/test loopback (catching
// cava, OBS desktop audio, EasyEffects output monitors, and pw-loopback). main.qml loads this file
// with a Loader, so a system without plasma-pa's QML module has no microphone chip.
Item {
    id: microphone

    // One entry per real microphone stream: { name, muted, setMuted(bool) }.
    property var apps: []
    readonly property bool inUse: apps.length > 0

    function realSourceIndices(): var {
        const out = [];
        const indexRole = sources.role("Index");
        const nameRole = sources.role("Name");
        if (indexRole < 0) {
            return out;
        }
        const count = sources.rowCount();
        for (let i = 0; i < count; ++i) {
            const idx = sources.index(i, 0);
            if (nameRole >= 0) {
                const sname = String(sources.data(idx, nameRole) || "").trim().toLowerCase();
                if (sname.length >= 8 && sname.slice(-8) === ".monitor") {
                    continue;
                }
            }
            const devIndex = Number(sources.data(idx, indexRole));
            if (isFinite(devIndex) && devIndex >= 0) {
                out.push(devIndex);
            }
        }
        return out;
    }

    function refresh(): void {
        const realSources = realSourceIndices();
        const list = [];
        if (realSources.length > 0) {
            for (let i = 0; i < rows.count; ++i) {
                const row = rows.objectAt(i);
                if (row && Chips.isRealMicStream(row, realSources)) {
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
