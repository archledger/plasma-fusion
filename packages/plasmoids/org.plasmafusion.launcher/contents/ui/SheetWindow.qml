/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

// The tablet launcher's window (TABLET 4.5): a frameless normal-layer dialog without
// the style's background (no KWin blur; the panels stay above it). Unlike the dim layer it takes
// the focus, so the search pill can get the keyboard; it does not hide by itself, the launcher
// closes it when another window becomes active. The sheet is built in the background the first
// time it is wanted and then kept.
WorkAreaWindow {
    id: window

    property var launcher
    property int screenNumber: 0
    // The widget's glass key (full, reduced, solid) for the sheet's backdrop.
    property string glass: "full"
    property bool sheetWanted: false
    readonly property TabletSheet sheet: sheetLoader.item as TabletSheet

    signal sheetReady()
    signal closeRequested()

    mainItem: Item {
        id: holder
        width: window.areaWidth
        height: window.areaHeight
        Layout.minimumWidth: window.areaWidth
        Layout.maximumWidth: window.areaWidth
        Layout.minimumHeight: window.areaHeight
        Layout.maximumHeight: window.areaHeight

        Kirigami.Theme.colorSet: Kirigami.Theme.Window
        Kirigami.Theme.inherit: false

        FusionMetrics {
            id: fusionMetrics
            area: window.launcher ? window.launcher.availableScreenRect : Qt.rect(0, 0, 1440, 900)
            tablet: true
        }
        FusionColors {
            id: colors
            dark: {
                const c = Kirigami.Theme.backgroundColor;
                return (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) < 0.5;
            }
            accent: Kirigami.Theme.highlightColor
        }
        Motion {
            id: motionTokens
        }

        Loader {
            id: sheetLoader
            anchors.fill: parent
            focus: true
            active: window.sheetWanted
            asynchronous: true
            onLoaded: window.sheetReady()
            sourceComponent: TabletSheet {
                focus: true
                launcher: window.launcher
                pal: colors
                metrics: fusionMetrics
                motion: motionTokens
                screenNumber: window.screenNumber
                glass: window.glass
                shown: window.visible
                onCloseRequested: window.closeRequested()
            }
        }
    }
}
