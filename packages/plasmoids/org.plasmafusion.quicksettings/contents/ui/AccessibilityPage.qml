// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

import "components"
import "components/Icons.js" as Icons

// Accessibility drill-down: Bedside grayscale (shown only when KWin supports the
// colorblindnesscorrection effect), High contrast, Reduce motion, Large text, and footer
// shortcuts to System Settings' Accessibility and Fonts modules.
ColumnLayout {
    id: page

    required property var backend
    required property FusionPalette pal
    required property FusionMetrics metrics
    property bool tablet: pal.tablet
    property real pageWidth: 0

    signal back()
    signal backRequested()

    readonly property Item firstFocusItem: header.backButton
    readonly property var a11y: page.backend && page.backend.accessibility ? page.backend.accessibility : null
    readonly property bool touchMode: page.pal.touch || page.tablet

    width: pageWidth > 0 ? pageWidth : metrics.px(324)
    spacing: metrics.px(12)

    component SwitchRow: RowLayout {
        id: row

        required property FusionPalette pal
        required property FusionMetrics metrics
        required property string title
        required property string subtitle
        required property bool checked
        property bool switchEnabled: true
        property string switchObjectName: ""

        signal toggled(bool on)

        spacing: metrics.px(10)

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.alignment: Qt.AlignVCenter
            spacing: row.metrics.px(2)

            FText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                pal: row.pal
                metrics: row.metrics
                text: row.title
                font.weight: Font.Bold
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
            FText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                pal: row.pal
                metrics: row.metrics
                px: 11.5
                color: row.pal.secondary
                text: row.subtitle
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
            }
        }

        FusionSwitch {
            objectName: row.switchObjectName
            Layout.alignment: Qt.AlignVCenter
            pal: row.pal
            text: row.title
            Accessible.description: row.subtitle
            checked: row.checked
            enabled: row.switchEnabled
            onToggled: {
                const next = checked;
                checked = Qt.binding(() => row.checked);
                row.toggled(next);
            }
        }
    }

    PageHeader {
        id: header
        Layout.fillWidth: true
        pal: page.pal
        metrics: page.metrics
        title: i18nc("@title", "Accessibility")
        onBack: {
            page.back();
            page.backRequested();
        }
    }

    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: page.metrics.px(8)

        SwitchRow {
            id: grayscaleRow
            objectName: "a11y-grayscale-row"
            Layout.fillWidth: true
            Layout.minimumHeight: Math.max(page.metrics.px(44), page.touchMode ? 44 : 0)
            visible: Boolean(page.a11y && page.a11y.grayscaleSupported)
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@option:check", "Bedside grayscale")
            subtitle: i18nc("@info", "Desaturate the screen to monochrome")
            checked: Boolean(page.a11y && page.a11y.grayscaleActive)
            switchEnabled: Boolean(page.a11y && page.a11y.ready && !page.a11y.busy)
            switchObjectName: "a11y-grayscale-switch"
            onToggled: on => {
                if (page.a11y) {
                    page.a11y.setGrayscale(on);
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: page.metrics.hairline
            visible: grayscaleRow.visible
            color: page.pal.overlay(0.08)
        }

        SwitchRow {
            id: highContrastRow
            objectName: "a11y-highcontrast-row"
            Layout.fillWidth: true
            Layout.minimumHeight: Math.max(page.metrics.px(44), page.touchMode ? 44 : 0)
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@option:check", "High contrast")
            subtitle: i18nc("@info", "Stronger borders and surface contrast")
            checked: Boolean(page.a11y && page.a11y.highContrastActive)
            switchEnabled: Boolean(page.a11y && page.a11y.ready && !page.a11y.busy)
            switchObjectName: "a11y-highcontrast-switch"
            onToggled: on => {
                if (page.a11y) {
                    page.a11y.setHighContrast(on);
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: page.metrics.hairline
            color: page.pal.overlay(0.08)
        }

        SwitchRow {
            id: reduceMotionRow
            objectName: "a11y-reducemotion-row"
            Layout.fillWidth: true
            Layout.minimumHeight: Math.max(page.metrics.px(44), page.touchMode ? 44 : 0)
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@option:check", "Reduce motion")
            subtitle: i18nc("@info", "Disable window and panel animations")
            checked: Boolean(page.a11y && page.a11y.reduceMotionActive)
            switchEnabled: Boolean(page.a11y && page.a11y.ready && !page.a11y.busy)
            switchObjectName: "a11y-reducemotion-switch"
            onToggled: on => {
                if (page.a11y) {
                    page.a11y.setReduceMotion(on);
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: page.metrics.hairline
            color: page.pal.overlay(0.08)
        }

        SwitchRow {
            id: largeTextRow
            objectName: "a11y-largetext-row"
            Layout.fillWidth: true
            Layout.minimumHeight: Math.max(page.metrics.px(44), page.touchMode ? 44 : 0)
            pal: page.pal
            metrics: page.metrics
            title: i18nc("@option:check", "Large text")
            subtitle: i18nc("@info", "Increase interface font size by 3 pt")
            checked: Boolean(page.a11y && page.a11y.largeTextActive)
            switchEnabled: Boolean(page.a11y && page.a11y.ready && !page.a11y.busy)
            switchObjectName: "a11y-largetext-switch"
            onToggled: on => {
                if (page.a11y) {
                    page.a11y.setLargeText(on);
                }
            }
        }
    }

    Item {
        Layout.fillHeight: true
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: page.metrics.hairline
        color: page.pal.overlay(0.08)
    }

    GridLayout {
        id: footer
        objectName: "a11y-footer"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        readonly property bool stacked: leftBtn.implicitWidth + rightBtn.implicitWidth + 2 * columnSpacing > page.width
        columns: stacked ? 2 : 3
        columnSpacing: page.metrics.px(8)
        rowSpacing: page.metrics.px(6)

        TextButton {
            id: leftBtn
            objectName: "a11y-settings-button"
            Layout.row: 0
            Layout.column: 0
            Layout.columnSpan: footer.stacked ? 2 : 1
            Layout.minimumWidth: 0
            Layout.maximumWidth: page.width
            pal: page.pal
            metrics: page.metrics
            targetHeight: page.metrics.px(32)
            sidePadding: 0
            fill: "transparent"
            textColor: page.pal.link
            fontSize: 12.5
            text: i18nc("@action:button", "Accessibility…")
            onClicked: {
                if (page.backend && typeof page.backend.openSettings === "function") {
                    page.backend.openSettings("kcm_access", []);
                }
            }
        }

        Item {
            Layout.row: footer.stacked ? 1 : 0
            Layout.column: footer.stacked ? 0 : 1
            Layout.fillWidth: true
        }

        TextButton {
            id: rightBtn
            objectName: "a11y-fonts-button"
            Layout.row: footer.stacked ? 1 : 0
            Layout.column: footer.stacked ? 1 : 2
            Layout.alignment: Qt.AlignRight
            Layout.minimumWidth: 0
            Layout.maximumWidth: page.width
            pal: page.pal
            metrics: page.metrics
            targetHeight: page.metrics.px(32)
            sidePadding: page.metrics.px(14)
            fill: page.pal.overlay(0.08)
            fontSize: 12.5
            iconPath: Icons.settingsSmall
            text: i18nc("@action:button", "Fonts…")
            onClicked: {
                if (page.backend && typeof page.backend.openSettings === "function") {
                    page.backend.openSettings("kcm_fonts", []);
                }
            }
        }
    }
}
