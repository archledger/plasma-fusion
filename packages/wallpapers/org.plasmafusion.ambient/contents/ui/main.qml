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
import org.kde.plasma.plasmoid
import org.kde.plasma.workspace.dbus as DBus

WallpaperItem {
    id: root

    // The drift pauses while the machine runs on battery: UPower's system-wide OnBattery, not a
    // peripheral's battery and not a charge percentage.
    property bool onBattery: false

    function readPower(): void {
        DBus.SystemBus.asyncCall({
            "service": "org.freedesktop.UPower",
            "path": "/org/freedesktop/UPower",
            "iface": "org.freedesktop.DBus.Properties",
            "member": "Get",
            "arguments": [new DBus.string("org.freedesktop.UPower"), new DBus.string("OnBattery")],
            "signature": "(ss)"
        }, reply => {
            const value = reply.value;
            root.onBattery = value === true || String(value) === "true";
        }, () => {
            // No UPower on this bus: keep drifting; the setting still applies.
        });
    }

    AmbientScene {
        id: scene
        objectName: "ambientScene"
        anchors.fill: parent
        picture: root.configuration.Image
        video: root.configuration.Video
        motion: String(root.configuration.Motion || "always")
        onBattery: root.onBattery
        packageDir: String(Qt.resolvedUrl("../.."))
    }

    // One line in the journal when the chosen clip is bigger than this screen: a wallpaper never
    // needs more pixels than the output has, and the extra ones are pure decode cost.
    Connections {
        target: scene
        function onVideoOversizedChanged() {
            if (scene.videoOversized) {
                console.warn("ambient wallpaper: the video is " + scene.videoWidth + "x" + scene.videoHeight
                             + " on a " + scene.screenWidth + "x" + scene.screenHeight
                             + " screen; it will cost more than it needs to. Fit it to the screen size.");
            }
        }
    }

    Component.onCompleted: {
        readPower();
        scene.play();
    }

    DBus.SignalWatcher {
        enabled: true
        busType: DBus.BusType.System
        service: "org.freedesktop.UPower"
        path: "/org/freedesktop/UPower"
        iface: "org.freedesktop.DBus.Properties"
        function dbusPropertiesChanged(iface, changed, invalidated) {
            if (changed && changed.OnBattery !== undefined) {
                const value = changed.OnBattery;
                root.onBattery = value === true || String(value) === "true";
            }
        }
    }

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
            const locked = String(active) === "true" || active === true;
            // Never decode a video behind the lock screen, and settle again when it comes back.
            scene.locked = locked;
            if (!locked) {
                scene.play();
            }
        }
    }
}
