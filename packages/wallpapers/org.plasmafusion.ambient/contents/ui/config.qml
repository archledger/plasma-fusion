/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    The wallpaper's settings page: the Plasma Fusion scene or a picture of the user's own, a silent
    video, and the motion. The keys are contents/config/main.xml's (Image, which FusionBackdrop
    reads as well, so the glass surfaces follow it; Video; Motion).

    The choices live in cfg_Image, cfg_Video and cfg_Motion until Apply, Plasma's contract for a
    wallpaper page (ConfigurationContainmentAppearance.qml, plasma-desktop 6.8): the dialog fills
    them from the configuration of the wallpaper being configured and, on Apply, writes them there.
    The page never writes `wallpaperConfiguration` itself: the dialog binds it to the RUNNING
    wallpaper, which right after switching from another wallpaper is that other plugin's, so every
    choice was lost on the first Apply (and the image wallpaper's picture changed meanwhile).
*/
import QtQuick
import QtQuick.Controls as QQC
import QtQuick.Dialogs
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

ColumnLayout {
    id: root

    // Injected by plasmashell's wallpaper configuration dialog; read-only here (see above).
    property var configDialog
    property var wallpaperConfiguration
    property var parentLayout
    property string cfg_Image
    property string cfg_Video
    property string cfg_Motion
    readonly property string motion: cfg_Motion !== "" ? cfg_Motion : "always"

    spacing: Kirigami.Units.smallSpacing

    QQC.Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: root.cfg_Image !== ""
            ? i18nd("plasmafusion", "Your picture, with the Plasma Fusion settle when the desktop appears.")
            : i18nd("plasmafusion", "The Plasma Fusion scene, with the settle when the desktop appears.")
    }

    Image {
        Layout.preferredWidth: Kirigami.Units.gridUnit * 16
        Layout.preferredHeight: Kirigami.Units.gridUnit * 9
        Layout.alignment: Qt.AlignHCenter
        visible: source != ""
        fillMode: Image.PreserveAspectCrop
        source: root.cfg_Image
    }

    QQC.Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: i18nd("plasmafusion", "Motion")
        font.weight: Font.DemiBold
    }

    QQC.RadioButton {
        text: i18nd("plasmafusion", "Always (paused on battery power)")
        checked: root.motion === "always"
        onClicked: root.cfg_Motion = "always"
    }

    QQC.RadioButton {
        text: i18nd("plasmafusion", "Only when the desktop appears")
        checked: root.motion === "appearance"
        onClicked: root.cfg_Motion = "appearance"
    }

    QQC.RadioButton {
        text: i18nd("plasmafusion", "Still")
        checked: root.motion === "off"
        onClicked: root.cfg_Motion = "off"
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing

        QQC.Button {
            text: i18nd("plasmafusion", "Choose picture…")
            onClicked: picker.open()
        }

        QQC.Button {
            text: i18nd("plasmafusion", "Choose video…")
            onClicked: videoPicker.open()
        }

        QQC.Button {
            text: i18nd("plasmafusion", "No video")
            enabled: root.cfg_Video !== ""
            onClicked: root.cfg_Video = ""
        }

        QQC.Button {
            text: i18nd("plasmafusion", "Plasma Fusion scene")
            enabled: root.cfg_Image !== ""
            onClicked: root.cfg_Image = ""
        }
    }

    FileDialog {
        id: videoPicker
        title: i18nd("plasmafusion", "Choose a silent video")
        nameFilters: [i18nd("plasmafusion", "Videos") + " (*.webm *.mp4 *.mkv *.mov *.avi)"]
        onAccepted: root.cfg_Video = selectedFile.toString()
    }

    FileDialog {
        id: picker
        title: i18nd("plasmafusion", "Choose a picture")
        nameFilters: [i18nd("plasmafusion", "Images") + " (*.png *.jpg *.jpeg *.webp *.avif *.jxl *.svg *.svgz *.bmp)"]
        onAccepted: root.cfg_Image = selectedFile.toString()
    }
}
