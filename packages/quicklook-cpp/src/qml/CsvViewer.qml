// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

// Rendered CSV/TSV table: synchronized horizontally-scrolling frozen bold header row plus a
// virtualized row ListView with explicit PlainText cells. Keyboard focus stays with Main.qml.
ColumnLayout {
    id: viewer
    objectName: "csvViewer"

    // QuickLookItem (quicklook.h).
    required property var item
    readonly property int totalWidth: {
        if (!viewer.item) {
            return 0;
        }
        const widths = viewer.item.csvColumnWidths;
        let sum = 0;
        for (let i = 0; i < widths.length; ++i) {
            sum += widths[i];
        }
        return sum;
    }
    readonly property bool ready: viewer.item !== null && viewer.item !== undefined
    readonly property var report: ({
        rows: viewer.item ? viewer.item.csvRowCount : 0,
        columns: viewer.item ? viewer.item.csvColumnCount : 0,
        headers: viewer.item ? viewer.item.csvHeaders : [],
        delimiter: viewer.item ? viewer.item.csvDelimiterName : "",
        truncated: viewer.item ? viewer.item.csvTruncated : false,
        listRows: rowList.count
    })
    readonly property string extra: {
        if (!viewer.item || viewer.item.csvColumnCount === 0) {
            return "";
        }
        return i18ncp("@info rows in a CSV table", "%1 row", "%1 rows", viewer.item.csvRowCount) + " · "
            + i18ncp("@info columns in a CSV table", "%1 column", "%1 columns", viewer.item.csvColumnCount) + " · "
            + viewer.item.csvDelimiterName;
    }

    function copySelection() {
        if (!viewer.item) {
            return;
        }
        viewer.item.copyText(viewer.item.csvPlainText());
    }

    spacing: 0

    Kirigami.InlineMessage {
        Layout.fillWidth: true
        visible: viewer.item ? viewer.item.csvTruncated : false
        type: Kirigami.MessageType.Information
        position: Kirigami.InlineMessage.Position.Header
        text: i18nc("@info", "Showing the first part of this table. Open it to see all rows and columns.")
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: Math.round(Kirigami.Units.gridUnit * 2)
        visible: viewer.item ? viewer.item.csvColumnCount > 0 : false
        clip: true
        color: Kirigami.Theme.alternateBackgroundColor

        Row {
            x: -hFlick.contentX
            height: parent.height

            Repeater {
                model: viewer.item ? viewer.item.csvHeaders : []

                delegate: Item {
                    required property int index
                    required property string modelData

                    width: viewer.item && index < viewer.item.csvColumnWidths.length ? viewer.item.csvColumnWidths[index] : 120
                    height: parent ? parent.height : Math.round(Kirigami.Units.gridUnit * 2)

                    QQC2.Label {
                        anchors.fill: parent
                        anchors.leftMargin: Kirigami.Units.smallSpacing * 2
                        anchors.rightMargin: Kirigami.Units.smallSpacing * 2
                        verticalAlignment: Text.AlignVCenter
                        text: modelData
                        textFormat: Text.PlainText
                        font.bold: true
                        elide: Text.ElideRight
                        maximumLineCount: 1
                    }
                    Rectangle {
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.right: parent.right
                        width: 1
                        color: Kirigami.Theme.textColor
                        opacity: 0.14
                    }
                }
            }
        }

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 1
            color: Kirigami.Theme.textColor
            opacity: 0.2
        }
    }

    Item {
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true

        Kirigami.PlaceholderMessage {
            anchors.centerIn: parent
            width: parent.width - Kirigami.Units.gridUnit * 4
            visible: viewer.item ? (viewer.item.csvColumnCount === 0 && viewer.item.csvRowCount === 0) : false
            icon.name: viewer.item ? viewer.item.iconName : ""
            text: i18nc("@info", "This table is empty")
        }

        Flickable {
            id: hFlick
            anchors.fill: parent
            visible: viewer.item ? viewer.item.csvColumnCount > 0 : false
            clip: true
            contentWidth: Math.max(width, viewer.totalWidth)
            contentHeight: height
            flickableDirection: Flickable.HorizontalFlick
            boundsBehavior: Flickable.StopAtBounds
            QQC2.ScrollBar.horizontal: hBar

            ListView {
                id: rowList
                x: 0
                y: 0
                width: Math.max(hFlick.width, viewer.totalWidth)
                height: hFlick.height
                clip: true
                flickableDirection: Flickable.VerticalFlick
                boundsBehavior: Flickable.StopAtBounds
                activeFocusOnTab: false
                keyNavigationEnabled: false
                focus: false
                model: viewer.item ? viewer.item.csvModel : null
                QQC2.ScrollBar.vertical: vBar

                delegate: Item {
                    required property var displayCells
                    required property int rowIndex

                    width: ListView.view ? ListView.view.width : viewer.totalWidth
                    height: Math.round(Kirigami.Units.gridUnit * 1.8)

                    Rectangle {
                        anchors.fill: parent
                        color: Kirigami.Theme.alternateBackgroundColor
                        opacity: rowIndex % 2 === 1 ? 0.45 : 0
                    }

                    Row {
                        height: parent.height

                        Repeater {
                            model: displayCells

                            delegate: Item {
                                required property int index
                                required property string modelData

                                width: viewer.item && index < viewer.item.csvColumnWidths.length ? viewer.item.csvColumnWidths[index] : 120
                                height: parent ? parent.height : Math.round(Kirigami.Units.gridUnit * 1.8)

                                QQC2.Label {
                                    anchors.fill: parent
                                    anchors.leftMargin: Kirigami.Units.smallSpacing * 2
                                    anchors.rightMargin: Kirigami.Units.smallSpacing * 2
                                    verticalAlignment: Text.AlignVCenter
                                    text: modelData
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                }
                                Rectangle {
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    anchors.right: parent.right
                                    width: 1
                                    color: Kirigami.Theme.textColor
                                    opacity: 0.1
                                }
                            }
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

        QQC2.ScrollBar {
            id: vBar
            orientation: Qt.Vertical
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            Accessible.name: i18nc("@label vertical scrollbar for CSV table", "Table rows")
        }

        QQC2.ScrollBar {
            id: hBar
            orientation: Qt.Horizontal
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            Accessible.name: i18nc("@label horizontal scrollbar for CSV table", "Table columns")
        }
    }
}
