/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    The ambient wallpaper: the Plasma Fusion Dusk Ridge scene, still for now. Task 4 moves the
    picture logic into AmbientScene.qml and adds the settle.
*/
import QtQuick
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid

WallpaperItem {
    id: root

    readonly property bool dark: Kirigami.Theme.colorSet === Kirigami.Theme.Dark
    readonly property string aspect: root.width > root.height
        ? (root.width / root.height < 1.7 ? "16x10" : "16x9")
        : "portrait"

    function resolveScene(): url {
        const variant = root.dark ? "dark" : "light";
        const folder = root.dark ? "../images_dark/" : "../images/";
        return Qt.resolvedUrl(folder + "PlasmaFusion-" + variant + "-" + root.aspect + ".svg");
    }

    Image {
        anchors.fill: parent
        source: root.resolveScene()
        fillMode: Image.PreserveAspectCrop
        asynchronous: false
        sourceSize.width: Math.ceil(width * Screen.devicePixelRatio)
        sourceSize.height: Math.ceil(height * Screen.devicePixelRatio)
    }
}
