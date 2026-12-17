/*
    A setting row with a label on the left and a spin box on the right, in the rhythm of the
    segmented and drop-down rows (1 px line under every row but the last). In a narrow window the
    spin box moves under the label; in touch/tablet mode the spin box and its step buttons grow
    to at least 44 px tall. An optional subtitle wraps under both.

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
    property bool last: false
    property int from: 0
    property int to: 100
    property int stepSize: 1
    property int value: 0
    property bool editable: true
    property string suffix
    property bool touchFriendly: false
    signal valueModified(int newValue)

    readonly property real controlHeight: Math.max(touchFriendly ? 44 : 0, pal.m.px(touchFriendly ? 44 : 34))
    readonly property real rowHeight: Math.max(44, pal.m.px(44), controlHeight + pal.m.px(10))
    readonly property bool stacked: label.implicitWidth + 16 + control.implicitWidth > width
    readonly property real controlTop: stacked ? label.y + label.implicitHeight + pal.m.px(6) : (rowHeight - control.height) / 2

    Layout.minimumWidth: 0
    implicitWidth: label.implicitWidth + 16 + control.implicitWidth
    implicitHeight: (stacked ? controlTop + control.height + pal.m.px(8) : rowHeight)
        + (subtitleLabel.visible ? subtitleLabel.implicitHeight + pal.m.px(6) : 0) + (last ? 0 : 1)

    // Keep the SpinBox synchronized with external updates (load, defaults, reset) even after user
    // edits broke any direct QML binding, and after from/to finish initializing.
    function syncControl(): void {
        if (control.value !== value) {
            control.value = value;
        }
    }

    onValueChanged: syncControl()
    onFromChanged: syncControl()
    onToChanged: syncControl()

    FontMetrics {
        id: valueMetrics
        font.family: row.pal.family
        font.pixelSize: row.pal.m.font(12)
        font.weight: Font.ExtraBold
    }

    Text {
        id: label
        anchors.left: parent.left
        width: row.stacked ? row.width : Math.max(0, row.width - control.width - 16)
        y: row.stacked ? row.pal.m.px(10) : (row.rowHeight - height) / 2
        elide: Text.ElideRight
        text: row.title
        font.family: row.pal.family
        font.pixelSize: row.pal.m.font(13)
        color: row.pal.text
        opacity: row.enabled ? 1 : 0.5
        Accessible.ignored: true
    }

    T.SpinBox {
        id: control

        readonly property real buttonWidth: Math.max(row.touchFriendly ? 44 : 0, row.pal.m.px(row.touchFriendly ? 44 : 34))
        readonly property string sampleText: String(Math.max(Math.abs(row.from), Math.abs(row.to)))
        readonly property real valueFieldWidth: Math.ceil(valueMetrics.advanceWidth(sampleText + row.suffix)) + row.pal.m.px(20)
        readonly property bool ringed: visualFocus || valueInput.activeFocus

        anchors.right: parent.right
        width: row.stacked ? row.width : implicitWidth
        height: row.controlHeight
        y: row.controlTop
        implicitWidth: Math.max(row.pal.m.px(148), buttonWidth * 2 + valueFieldWidth)
        implicitHeight: row.controlHeight
        // Reserve indicator areas on the SpinBox itself so contentItem sits strictly between the
        // minus and plus buttons and never intercepts pointer presses intended for them.
        leftPadding: buttonWidth
        rightPadding: buttonWidth

        from: row.from
        to: row.to
        stepSize: row.stepSize
        editable: row.editable
        enabled: row.enabled
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        wheelEnabled: false
        opacity: enabled ? 1 : 0.5

        Accessible.name: row.title
        Accessible.description: row.subtitle

        validator: IntValidator {
            bottom: Math.min(control.from, control.to)
            top: Math.max(control.from, control.to)
        }
        textFromValue: function(val) {
            return String(val);
        }
        valueFromText: function(text) {
            const parsed = Number.parseInt(text.trim(), 10);
            return Number.isNaN(parsed) ? control.value : parsed;
        }

        Component.onCompleted: row.syncControl()
        onValueModified: {
            if (value !== row.value) {
                row.valueModified(value);
            }
        }

        background: Item {
            Rectangle {
                visible: control.ringed
                anchors.fill: parent
                anchors.margins: -3
                radius: 13
                color: row.pal.optionSelected
            }
            Rectangle {
                anchors.fill: parent
                radius: 10
                color: row.pal.dropBackground
                border.width: control.ringed ? 1.5 : 1
                border.color: control.ringed ? row.pal.focusRing : row.pal.dropBorder
            }
        }

        contentItem: TextInput {
            id: valueInput
            text: control.displayText
            font.family: row.pal.family
            font.pixelSize: row.pal.m.font(12)
            font.weight: Font.ExtraBold
            color: row.pal.text
            selectionColor: row.pal.accent
            selectedTextColor: row.pal.accentText
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            leftPadding: 6
            rightPadding: 6 + (suffixText.visible ? suffixText.implicitWidth : 0)
            readOnly: !control.editable
            validator: control.validator
            inputMethodHints: Qt.ImhDigitsOnly
            selectByMouse: true
            clip: true

            Accessible.name: row.title
            Accessible.description: row.subtitle

            Text {
                id: suffixText
                visible: row.suffix !== ""
                text: row.suffix
                x: Math.min(
                    parent.width - 4 - implicitWidth,
                    parent.leftPadding + (parent.width - parent.leftPadding - parent.rightPadding + parent.contentWidth) / 2
                )
                anchors.verticalCenter: parent.verticalCenter
                font.family: row.pal.family
                font.pixelSize: row.pal.m.font(12)
                font.weight: Font.DemiBold
                color: row.pal.section
                Accessible.ignored: true
            }
        }

        down.indicator: Item {
            x: 0
            width: control.buttonWidth
            height: control.height

            Rectangle {
                anchors.fill: parent
                anchors.margins: 2
                radius: 8
                color: control.down.pressed ? row.pal.segmentBackground
                    : control.down.hovered ? row.pal.segmentHover : "transparent"
            }
            Rectangle {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: parent.height - 12
                color: row.pal.rowLine
            }
            Rectangle {
                anchors.centerIn: parent
                width: 10
                height: 2
                radius: 1
                color: row.pal.text
                opacity: control.value > control.from ? 1 : 0.35
            }
        }

        up.indicator: Item {
            x: control.width - width
            width: control.buttonWidth
            height: control.height

            Rectangle {
                anchors.fill: parent
                anchors.margins: 2
                radius: 8
                color: control.up.pressed ? row.pal.segmentBackground
                    : control.up.hovered ? row.pal.segmentHover : "transparent"
            }
            Rectangle {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: parent.height - 12
                color: row.pal.rowLine
            }
            Rectangle {
                anchors.centerIn: parent
                width: 10
                height: 2
                radius: 1
                color: row.pal.text
                opacity: control.value < control.to ? 1 : 0.35
            }
            Rectangle {
                anchors.centerIn: parent
                width: 2
                height: 10
                radius: 1
                color: row.pal.text
                opacity: control.value < control.to ? 1 : 0.35
            }
        }
    }

    Text {
        id: subtitleLabel
        visible: row.subtitle !== ""
        anchors.left: parent.left
        anchors.right: parent.right
        y: row.stacked ? row.controlTop + control.height + row.pal.m.px(4) : row.rowHeight - row.pal.m.px(4)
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
