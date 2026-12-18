/*
    A setting row with a label, a full-width single-line text field below it, and an optional
    subtitle, in the rhythm of the segmented and spin rows (1 px line under every row but the
    last). In touch/tablet mode the input grows to at least 44 px tall.

    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T

Item {
    id: row

    required property FusionPalette pal
    property string title
    property string subtitle
    property string text
    property string placeholderText
    property int maximumLength: 2048
    property bool touchFriendly: false
    property bool last: false
    signal textModified(string newText)

    readonly property real fieldHeight: Math.max(touchFriendly ? 44 : 0, pal.m.px(touchFriendly ? 44 : 36))
    readonly property real fieldTop: label.y + label.implicitHeight + pal.m.px(6)

    Layout.minimumWidth: 0
    implicitWidth: Math.max(label.implicitWidth, pal.m.px(200))
    implicitHeight: fieldTop + fieldHeight + pal.m.px(8)
        + (subtitleLabel.visible ? subtitleLabel.implicitHeight + pal.m.px(6) : 0) + (last ? 0 : 1)

    function syncControl(): void {
        if (field.text !== row.text) {
            field.text = row.text;
        }
    }

    onTextChanged: syncControl()

    Text {
        id: label
        anchors.left: parent.left
        anchors.right: parent.right
        y: row.pal.m.px(10)
        elide: Text.ElideRight
        text: row.title
        font.family: row.pal.family
        font.pixelSize: row.pal.m.font(13)
        color: row.pal.text
        opacity: row.enabled ? 1 : 0.5
        Accessible.ignored: true
    }

    T.TextField {
        id: field

        readonly property bool ringed: visualFocus || activeFocus

        anchors.left: parent.left
        anchors.right: parent.right
        y: row.fieldTop
        height: row.fieldHeight
        leftPadding: 12
        rightPadding: 12
        topPadding: 0
        bottomPadding: 0
        verticalAlignment: TextInput.AlignVCenter
        font.family: row.pal.family
        font.pixelSize: row.pal.m.font(12.5)
        color: row.pal.text
        selectionColor: row.pal.accent
        selectedTextColor: row.pal.accentText
        placeholderText: row.placeholderText
        placeholderTextColor: row.pal.section
        maximumLength: row.maximumLength
        selectByMouse: true
        enabled: row.enabled
        opacity: enabled ? 1 : 0.5
        focusPolicy: Qt.StrongFocus

        Accessible.name: row.title
        Accessible.description: row.subtitle

        Component.onCompleted: row.syncControl()
        onTextEdited: {
            if (text !== row.text) {
                row.textModified(text);
            }
        }

        background: Item {
            Rectangle {
                visible: field.ringed
                anchors.fill: parent
                anchors.margins: -3
                radius: 13
                color: row.pal.optionSelected
            }
            Rectangle {
                anchors.fill: parent
                radius: 10
                color: row.pal.dropBackground
                border.width: field.ringed ? 1.5 : 1
                border.color: field.ringed ? row.pal.focusRing : row.pal.dropBorder
            }
        }
    }

    Text {
        id: subtitleLabel
        visible: row.subtitle !== ""
        anchors.left: parent.left
        anchors.right: parent.right
        y: row.fieldTop + field.height + row.pal.m.px(4)
        wrapMode: Text.WordWrap
        text: row.subtitle
        font.family: row.pal.family
        font.pointSize: 8.625 * row.pal.m.ts // 11.5 px (pixelSize is an integer)
        color: row.pal.section
        Accessible.ignored: true
    }

    Rectangle {
        visible: !row.last
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 1
        color: row.pal.rowLine
    }
}
