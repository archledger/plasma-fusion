/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    The ambient wallpaper: the Plasma Fusion scene (or the picture the user chose) settles into
    place when the desktop appears, then stays still. All the decisions live in AmbientScene.qml;
    this file only wires it to the containment, to the session and to the windows over it.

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
        covered: coverWatch.item ? coverWatch.item.covered : false
        videoRate: coverWatch.item ? coverWatch.item.videoRate : 1
        packageDir: String(Qt.resolvedUrl("../.."))
    }

    // A maximized or full-screen window over this screen pauses the drift and the video: KWin keeps
    // repainting a covered desktop (measured on the ThinkPad under a maximized window: the drift
    // about 10 % of a core and a 1080p30 video about 17 % before, 0.0-0.2 % with the pause;
    // docs/parts/foundation.md). Its own file, so a missing task manager module leaves the Loader in
    // Error and the wallpaper as it was.
    Loader {
        id: coverWatch
        objectName: "coverWatch"
        source: "CoverWatch.qml"
        onLoaded: {
            item.trackTiles = Qt.binding(() => scene.videoAllowed);
            // Plasma parents the wallpaper to the containment. Its available rect is local.
            item.workArea = Qt.binding(() => {
                const area = root.parent?.availableScreenRect;
                if (!area || !root.Window.window) {
                    return Qt.rect(0, 0, 0, 0);
                }
                return Qt.rect(root.Screen.virtualX + area.x, root.Screen.virtualY + area.y,
                               area.width, area.height);
            });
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

    // ActiveChanged only reports changes: a wallpaper made while the session is already locked (a
    // shell restarted behind the lock screen) asks for the state, or it would play the video and
    // the drift behind the lock until the next unlock (measured on the ThinkPad: 6-8 % of a core).
    // The question is asked whenever the screen saver appears on the bus, as the system card does.
    // An answer that comes after a newer ActiveChanged or a change of registration is older news
    // and is dropped.
    property int lockSignals: 0
    function readLockState(): void {
        if (!screenSaverService.registered) {
            return;
        }
        const asked = lockSignals;
        DBus.SessionBus.asyncCall({
            "service": "org.freedesktop.ScreenSaver",
            "path": "/ScreenSaver",
            "iface": "org.freedesktop.ScreenSaver",
            "member": "GetActive"
        }, reply => {
            if (asked === root.lockSignals) {
                scene.locked = reply.value === true || String(reply.value) === "true";
            }
        }, () => {
            // No answer: the signal below still reports the next change.
        });
    }
    DBus.DBusServiceWatcher {
        id: screenSaverService
        busType: DBus.BusType.Session
        watchedService: "org.freedesktop.ScreenSaver"
        // Asked only while the service is there, so the call never starts one. A new registration
        // is newer news too: an answer still coming from the screen saver that gave up the name
        // (it can stay on the bus and answer late) must not overwrite the new one's.
        onRegisteredChanged: {
            root.lockSignals++;
            root.readLockState();
        }
        Component.onCompleted: root.readLockState()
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
            root.lockSignals++;
            // Never decode a video behind the lock screen, and settle again when it comes back.
            scene.locked = locked;
            if (!locked) {
                scene.play();
            }
        }
    }
}
