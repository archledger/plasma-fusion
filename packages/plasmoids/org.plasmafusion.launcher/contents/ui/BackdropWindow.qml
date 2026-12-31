/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import QtQuick.Layouts

// Dim layer behind the open launcher (board: rgba(6,8,18,0.4) dark, rgba(221,230,244,0.35) light).
// A normal-layer window without decoration, so panels and the launcher stay above it.
WorkAreaWindow {
    id: backdrop

    property color dimColor: Qt.rgba(6 / 255, 8 / 255, 18 / 255, 0.4)

    signal clicked()

    flags: Qt.FramelessWindowHint | Qt.WindowDoesNotAcceptFocus

    mainItem: Rectangle {
        width: backdrop.areaWidth
        height: backdrop.areaHeight
        Layout.minimumWidth: backdrop.areaWidth
        Layout.maximumWidth: backdrop.areaWidth
        Layout.minimumHeight: backdrop.areaHeight
        Layout.maximumHeight: backdrop.areaHeight
        color: backdrop.dimColor

        MouseArea {
            // A pointer convenience over the dimmed screen (Esc and the button close the launcher).
            Accessible.ignored: true
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
            onPressed: backdrop.clicked()
        }
    }
}
