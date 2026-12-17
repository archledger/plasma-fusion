// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

// Streaming archive listing (libarchive, zero extraction): summary bar plus a virtualized list of
// sanitized paths and sizes. Keyboard focus stays with Main.qml.
ColumnLayout {
    id: viewer
    objectName: "archiveViewer"

    // QuickLookItem (quicklook.h).
    required property var item
    readonly property bool ready: viewer.item ? !viewer.item.archiveLoading : false
    readonly property var report: ({
        format: viewer.item ? viewer.item.archiveFormat : "",
        files: viewer.item ? viewer.item.archiveFileCount : 0,
        dirs: viewer.item ? viewer.item.archiveDirCount : 0,
        entries: entryList.count,
        totalSize: viewer.item ? viewer.item.archiveTotalSize : 0,
        truncated: viewer.item ? viewer.item.archiveTruncated : false,
        error: viewer.item ? viewer.item.archiveError : ""
    })
    readonly property string extra: {
        if (!viewer.item || viewer.item.archiveLoading || viewer.item.archiveError.length > 0) {
            return "";
        }
        const filesText = i18ncp("@info files in an archive", "%1 file", "%1 files", viewer.item.archiveFileCount);
        if (viewer.item.archiveDirCount > 0) {
            return filesText + " · " + i18ncp("@info folders in an archive", "%1 folder", "%1 folders", viewer.item.archiveDirCount);
        }
        return filesText;
    }

    function copySelection() {
        if (!viewer.item) {
            return;
        }
        viewer.item.copyText(viewer.item.archivePlainText());
    }

    spacing: 0

    Kirigami.InlineMessage {
        Layout.fillWidth: true
        visible: viewer.item ? (!viewer.item.archiveLoading && viewer.item.archiveError.length > 0) : false
        type: Kirigami.MessageType.Error
        position: Kirigami.InlineMessage.Position.Header
        text: i18nc("@info", "This archive could not be fully read.")
    }

    Kirigami.InlineMessage {
        Layout.fillWidth: true
        visible: viewer.item ? (!viewer.item.archiveLoading && viewer.item.archiveTruncated) : false
        type: Kirigami.MessageType.Information
        position: Kirigami.InlineMessage.Position.Header
        text: i18nc("@info", "Showing the first part of this archive. Open it to inspect all entries.")
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: Kirigami.Units.gridUnit * 2
        visible: viewer.item ? (!viewer.item.archiveLoading && (viewer.item.archiveError.length === 0 || entryList.count > 0)) : false
        color: Kirigami.Theme.alternateBackgroundColor

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Kirigami.Units.largeSpacing
            anchors.rightMargin: Kirigami.Units.largeSpacing
            spacing: Kirigami.Units.mediumSpacing

            QQC2.Label {
                visible: viewer.item ? viewer.item.archiveFormat.length > 0 : false
                text: viewer.item ? viewer.item.archiveFormat : ""
                textFormat: Text.PlainText
                font.bold: true
                elide: Text.ElideRight
            }
            QQC2.Label {
                Layout.fillWidth: true
                text: viewer.extra
                textFormat: Text.PlainText
                opacity: 0.78
                elide: Text.ElideRight
            }
            QQC2.Label {
                visible: viewer.item ? viewer.item.archiveTotalSize > 0 : false
                text: viewer.item ? i18nc("@info total uncompressed size of an archive", "%1 uncompressed", viewer.item.archiveTotalSizeText) : ""
                textFormat: Text.PlainText
                opacity: 0.78
                font.features: {"tnum": 1}
            }
        }

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 1
            color: Kirigami.Theme.textColor
            opacity: 0.14
        }
    }

    Item {
        Layout.fillWidth: true
        Layout.fillHeight: true

        QQC2.BusyIndicator {
            anchors.centerIn: parent
            running: viewer.item ? viewer.item.archiveLoading : false
            visible: viewer.item ? viewer.item.archiveLoading : false
        }

        ColumnLayout {
            anchors.centerIn: parent
            width: Math.min(parent.width - Kirigami.Units.gridUnit * 4, Kirigami.Units.gridUnit * 28)
            visible: viewer.item ? (!viewer.item.archiveLoading && viewer.item.archiveError.length > 0 && entryList.count === 0) : false
            spacing: Kirigami.Units.smallSpacing

            Kirigami.Icon {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: Kirigami.Units.iconSizes.huge
                Layout.preferredHeight: Kirigami.Units.iconSizes.huge
                source: "dialog-warning"
            }
            QQC2.Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: i18nc("@info", "Unable to list this archive")
                textFormat: Text.PlainText
                font.bold: true
                wrapMode: Text.Wrap
            }
            QQC2.Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: viewer.item ? viewer.item.archiveError : ""
                textFormat: Text.PlainText
                opacity: 0.75
                wrapMode: Text.Wrap
            }
        }

        Kirigami.PlaceholderMessage {
            anchors.centerIn: parent
            width: parent.width - Kirigami.Units.gridUnit * 4
            visible: viewer.item ? (!viewer.item.archiveLoading && !viewer.item.archiveTruncated && viewer.item.archiveError.length === 0 && entryList.count === 0) : false
            icon.name: viewer.item ? viewer.item.iconName : ""
            text: i18nc("@info", "This archive is empty")
        }

        ListView {
            id: entryList
            anchors.fill: parent
            visible: viewer.item ? (!viewer.item.archiveLoading && entryList.count > 0) : false
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            activeFocusOnTab: false
            keyNavigationEnabled: false
            focus: false
            model: viewer.item ? viewer.item.archiveModel : null
            QQC2.ScrollBar.vertical: QQC2.ScrollBar {
                Accessible.name: i18nc("@label vertical scrollbar for archive listing", "Archive entries")
            }

            delegate: Item {
                required property int index
                required property string entryPath
                required property string symlinkTarget
                required property string sizeText
                required property bool isDir
                required property bool isSymlink
                required property bool suspicious
                required property string iconName

                width: ListView.view ? ListView.view.width : 0
                height: Math.round(Kirigami.Units.gridUnit * 1.8)

                Rectangle {
                    anchors.fill: parent
                    color: Kirigami.Theme.alternateBackgroundColor
                    opacity: index % 2 === 1 ? 0.35 : 0
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Kirigami.Units.largeSpacing
                    anchors.rightMargin: Kirigami.Units.largeSpacing
                    spacing: Kirigami.Units.smallSpacing

                    Kirigami.Icon {
                        Layout.preferredWidth: Kirigami.Units.iconSizes.small
                        Layout.preferredHeight: Kirigami.Units.iconSizes.small
                        source: iconName
                    }
                    Kirigami.Icon {
                        visible: suspicious
                        Layout.preferredWidth: Kirigami.Units.iconSizes.small
                        Layout.preferredHeight: Kirigami.Units.iconSizes.small
                        source: "dialog-warning"
                    }
                    QQC2.Label {
                        Layout.fillWidth: true
                        text: isSymlink && symlinkTarget.length > 0 ? entryPath + " → " + symlinkTarget : entryPath
                        textFormat: Text.PlainText
                        elide: Text.ElideMiddle
                        maximumLineCount: 1
                    }
                    QQC2.Label {
                        visible: !isDir
                        text: sizeText
                        textFormat: Text.PlainText
                        horizontalAlignment: Text.AlignRight
                        opacity: 0.72
                        font.features: {"tnum": 1}
                    }
                }

                Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 1
                    color: Kirigami.Theme.textColor
                    opacity: 0.08
                }
            }
        }
    }
}
