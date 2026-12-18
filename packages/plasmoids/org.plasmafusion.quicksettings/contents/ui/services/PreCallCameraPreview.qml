// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import org.kde.pipewire as PipeWire

// Loader-gated PipeWire camera preview surface for PreCallPage. Isolated under services/ so
// tools/tests/packages/qml-imports.sh treats org.kde.pipewire as optional and systems without
// kpipewire degrade cleanly without breaking Quick Settings.
Item {
    id: preview

    // PipeWire object.serial of the selected camera node (from MediaMonitor).
    property real objectSerial: 0
    // Mirror self-preview horizontally like a video-call preview.
    property bool mirror: true

    readonly property bool ready: stream.ready
    readonly property bool streaming: stream.state === PipeWire.PipeWireSourceItem.Streaming
    readonly property string streamState: {
        switch (stream.state) {
        case PipeWire.PipeWireSourceItem.Streaming:
            return "streaming";
        case PipeWire.PipeWireSourceItem.Connecting:
            return "connecting";
        case PipeWire.PipeWireSourceItem.Paused:
            return "paused";
        case PipeWire.PipeWireSourceItem.Error:
            return "error";
        default:
            return "unconnected";
        }
    }
    readonly property string errorText: stream.state === PipeWire.PipeWireSourceItem.Error
        ? String(stream.error() || "")
        : ""
    readonly property size streamSize: stream.streamSize

    clip: true

    PipeWire.PipeWireSourceItem {
        id: stream
        objectName: "precall-pipewire-source-item"
        anchors.fill: parent
        objectSerial: preview.objectSerial > 0 ? Math.floor(preview.objectSerial) : 0
        transform: Scale {
            origin.x: stream.width / 2
            origin.y: stream.height / 2
            xScale: preview.mirror ? -1 : 1
        }
    }
}
