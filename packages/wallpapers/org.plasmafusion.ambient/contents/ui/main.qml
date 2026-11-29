/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    The ambient wallpaper: the Plasma Fusion scene (or the picture the user chose) settles into
    place when the desktop appears, then stays still. All the decisions live in AmbientScene.qml;
    this file only wires it to the containment and to the session.

    The settle runs at login, when the picture changes and when the session unlocks. The unlock
    signal is org.freedesktop.ScreenSaver's ActiveChanged, the same one the lock screen owns; if a
    future Plasma stops offering it, the wallpaper still settles on load and on a picture change.
*/
import QtQuick
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import org.kde.plasma.workspace.dbus as DBus

WallpaperItem {
    id: root

    readonly property bool dark: Kirigami.Theme.colorSet === Kirigami.Theme.Dark

    AmbientScene {
        id: scene
        objectName: "ambientScene"
        anchors.fill: parent
        dark: root.dark
        picture: root.configuration.Image
        packageDir: String(Qt.resolvedUrl("../.."))
    }

    Component.onCompleted: scene.play()

    // The picture was chosen in System Settings: show it, and settle again.
    Connections {
        target: root.configuration
        function onImageChanged() {
            scene.play();
        }
    }

    DBus.SignalWatcher {
        enabled: true
        busType: DBus.BusType.Session
        service: "org.freedesktop.ScreenSaver"
        path: "/ScreenSaver"
        iface: "org.freedesktop.ScreenSaver"
        // The module hands signal arguments over as typed values, not plain JavaScript ones.
        function dbusActiveChanged(active) {
            if (String(active) === "false" || active === false) {
                scene.play();
            }
        }
    }
}
