/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import org.kde.plasma.core as PlasmaCore

PlasmaCore.Dialog {
    property rect area: Qt.rect(0, 0, 1, 1)
    readonly property int areaWidth: Math.max(1, area.width)
    readonly property int areaHeight: Math.max(1, area.height)

    type: PlasmaCore.Dialog.Normal
    location: PlasmaCore.Types.Floating
    backgroundHints: PlasmaCore.Dialog.NoBackground
    flags: Qt.FramelessWindowHint
    hideOnWindowDeactivate: false
    x: area.x
    y: area.y

    // A late Wayland configure can restore the old size even outside the new limits.
    // Let Dialog finish writing that size into its main item before correcting the window.
    function fitWorkArea(): void {
        if (!visible || visibility !== Window.Windowed) {
            return;
        }
        width = Math.max(minimumWidth, Math.min(width, maximumWidth));
        height = Math.max(minimumHeight, Math.min(height, maximumHeight));
    }
    onWidthChanged: Qt.callLater(fitWorkArea)
    onHeightChanged: Qt.callLater(fitWorkArea)
    onAreaChanged: Qt.callLater(fitWorkArea)
}
