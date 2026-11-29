/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    The wallpaper's settings page: the Plasma Fusion scene, or a picture of the user's own. The
    choice is the Image key in contents/config/main.xml, which FusionBackdrop reads as well, so the
    glass surfaces follow it. No other setting exists: the motion is the feature, not a knob.
*/
import QtQuick
import QtQuick.Controls as QQC
import QtQuick.Dialogs
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

ColumnLayout {
    id: root

    // Injected by plasmashell's wallpaper configuration dialog.
    property var wallpaperConfiguration: wallpaper.configuration
    property var parentLayout

    spacing: Kirigami.Units.smallSpacing

    QQC.Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: root.wallpaperConfiguration.Image !== ""
            ? i18nd("plasmafusion", "Your picture, with the Plasma Fusion settle when the desktop appears.")
            : i18nd("plasmafusion", "The Plasma Fusion scene, with the settle when the desktop appears.")
    }

    Image {
        Layout.preferredWidth: Kirigami.Units.gridUnit * 16
        Layout.preferredHeight: Kirigami.Units.gridUnit * 9
        Layout.alignment: Qt.AlignHCenter
        visible: source != ""
        fillMode: Image.PreserveAspectCrop
        source: root.wallpaperConfiguration.Image
    }

    QQC.Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: i18nd("plasmafusion", "Motion")
        font.weight: Font.DemiBold
    }

    QQC.RadioButton {
        text: i18nd("plasmafusion", "Always (paused on battery power)")
        checked: String(root.wallpaperConfiguration.Motion || "always") === "always"
        onClicked: {
            root.wallpaperConfiguration.Motion = "always";
            root.wallpaperConfiguration.writeConfig();
        }
    }

    QQC.RadioButton {
        text: i18nd("plasmafusion", "Only when the desktop appears")
        checked: String(root.wallpaperConfiguration.Motion || "always") === "appearance"
        onClicked: {
            root.wallpaperConfiguration.Motion = "appearance";
            root.wallpaperConfiguration.writeConfig();
        }
    }

    QQC.RadioButton {
        text: i18nd("plasmafusion", "Still")
        checked: String(root.wallpaperConfiguration.Motion || "always") === "off"
        onClicked: {
            root.wallpaperConfiguration.Motion = "off";
            root.wallpaperConfiguration.writeConfig();
        }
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
            enabled: String(root.wallpaperConfiguration.Video || "") !== ""
            onClicked: {
                root.wallpaperConfiguration.Video = "";
                root.wallpaperConfiguration.writeConfig();
            }
        }

        QQC.Button {
            text: i18nd("plasmafusion", "Plasma Fusion scene")
            enabled: root.wallpaperConfiguration.Image !== ""
            onClicked: {
                root.wallpaperConfiguration.Image = "";
                root.wallpaperConfiguration.writeConfig();
            }
        }
    }

    FileDialog {
        id: videoPicker
        title: i18nd("plasmafusion", "Choose a silent video")
        nameFilters: [i18nd("plasmafusion", "Videos") + " (*.webm *.mp4 *.mkv *.mov *.avi)"]
        onAccepted: {
            root.wallpaperConfiguration.Video = selectedFile.toString();
            root.wallpaperConfiguration.writeConfig();
        }
    }

    FileDialog {
        id: picker
        title: i18nd("plasmafusion", "Choose a picture")
        nameFilters: [i18nd("plasmafusion", "Images") + " (*.png *.jpg *.jpeg *.webp *.avif *.jxl *.svg *.svgz *.bmp)"]
        onAccepted: {
            root.wallpaperConfiguration.Image = selectedFile.toString();
            root.wallpaperConfiguration.writeConfig();
        }
    }
}
