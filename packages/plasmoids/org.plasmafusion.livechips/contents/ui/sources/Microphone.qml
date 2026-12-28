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

    function parsePropInt(props: var, key: string): real {
        if (!props || typeof props !== "object") {
            return -1;
        }
        const raw = String(props[key] ?? "").trim();
        if (!/^[0-9]+$/.test(raw)) {
            return -1;
        }
        const n = Number(raw);
        return isFinite(n) && n >= 0 && n !== Chips.PA_INVALID_INDEX ? n : -1;
    }

    function sourceSnapshot(): var {
        const indices = [];
        const names = [];
        const nodeIds = [];
        const monitorNames = [];
        const monitorIndices = [];
        const monitorNodeIds = [];
        let defaultSource = "";
        let defaultSourceIndex = -1;
        const indexRole = sources.role("Index");
        const nameRole = sources.role("Name");
        const propsRole = sources.role("Properties");
        const defaultRole = sources.role("Default");
        if (indexRole < 0) {
            return {
                indices: indices,
                names: names,
                nodeIds: nodeIds,
                monitorNames: monitorNames,
                monitorIndices: monitorIndices,
                monitorNodeIds: monitorNodeIds,
                defaultSource: defaultSource,
                defaultSourceIndex: defaultSourceIndex
            };
        }
        const count = sources.rowCount();
        for (let i = 0; i < count; ++i) {
            const idx = sources.index(i, 0);
            const sname = nameRole >= 0 ? String(sources.data(idx, nameRole) || "").trim().toLowerCase() : "";
            const props = propsRole >= 0 ? sources.data(idx, propsRole) : null;
            const devClass = props && typeof props === "object"
                ? String(props["device.class"] || "").trim().toLowerCase() : "";
            const isMonitor = (sname.length >= 8 && sname.slice(-8) === ".monitor") || devClass === "monitor";
            const isDef = defaultRole >= 0 && sources.data(idx, defaultRole) === true;
            const devIndex = Number(sources.data(idx, indexRole));
            const validDevIndex = isFinite(devIndex) && devIndex >= 0 && devIndex !== Chips.PA_INVALID_INDEX;
            const objId = parsePropInt(props, "object.id");
            const objSerial = parsePropInt(props, "object.serial");
            if (isMonitor) {
                if (sname.length > 0) {
                    monitorNames.push(sname);
                }
                if (props && typeof props === "object") {
                    const mnname = String(props["node.name"] || "").trim().toLowerCase();
                    if (mnname.length > 0 && mnname !== sname) {
                        monitorNames.push(mnname);
                    }
                }
                if (validDevIndex) {
                    monitorIndices.push(devIndex);
                }
                if (objSerial >= 0 && objSerial !== devIndex) {
                    monitorIndices.push(objSerial);
                }
                if (objId >= 0) {
                    monitorNodeIds.push(objId);
                }
                if (isDef) {
                    defaultSource = sname.length > 0 ? sname : "@default_monitor@";
                    defaultSourceIndex = -1;
                }
                continue;
            }
            if (validDevIndex) {
                indices.push(devIndex);
                if (objSerial >= 0 && objSerial !== devIndex) {
                    indices.push(objSerial);
                }
                if (objId >= 0) {
                    nodeIds.push(objId);
                }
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
                if (isDef) {
                    defaultSource = sname;
                    defaultSourceIndex = devIndex;
                }
            }
        }
        return {
            indices: indices,
            names: names,
            nodeIds: nodeIds,
            monitorNames: monitorNames,
            monitorIndices: monitorIndices,
            monitorNodeIds: monitorNodeIds,
            defaultSource: defaultSource,
            defaultSourceIndex: defaultSourceIndex
        };
    }

    function refresh(): void {
        const snap = sourceSnapshot();
        const opts = {
            realNodeIds: snap.nodeIds,
            monitorIndices: snap.monitorIndices,
            monitorNodeIds: snap.monitorNodeIds,
            defaultSource: snap.defaultSource,
            defaultSourceIndex: snap.defaultSourceIndex
        };
        const list = [];
        if (snap.indices.length > 0) {
            for (let i = 0; i < rows.count; ++i) {
                const row = rows.objectAt(i);
                if (row && !row.corked && Chips.isRealMicStream(row, snap.indices, snap.names, snap.monitorNames, opts)) {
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
            // A paused stream can stay in the model. Muting keeps the stream open and controllable.
            readonly property bool corked: model.Corked === true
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
            onCorkedChanged: Qt.callLater(microphone.refresh)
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
