// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.syntaxhighlighting

// Rendered GitHub-flavored Markdown (via QTextDocument with raw HTML disabled and all image
// resources stripped) plus a syntax-highlighted Source toggle (M or click). Keyboard focus stays
// with Main.qml so Space, Esc, Arrows, and Return keep working.
ColumnLayout {
    id: viewer
    objectName: "markdownViewer"

    // QuickLookItem (quicklook.h).
    required property var item
    property bool sourceMode: false
    property bool toggledSourceChecked: false

    readonly property string renderedHtml: viewer.item ? viewer.item.renderMarkdown(
        Kirigami.Theme.textColor,
        Kirigami.Theme.backgroundColor,
        Kirigami.Theme.linkColor,
        Kirigami.Theme.alternateBackgroundColor
    ) : ""
    readonly property int words: {
        const trimmed = viewer.item ? viewer.item.text.trim() : "";
        return trimmed.length === 0 ? 0 : trimmed.split(/\s+/).length;
    }
    readonly property bool ready: viewer.item ? sourceArea.text.length === viewer.item.text.length : false
    readonly property var report: ({
        mode: sourceMode ? "source" : "rendered",
        sourceLength: viewer.item ? viewer.item.text.length : 0,
        renderedLength: renderedArea.length,
        hasImgTag: renderedHtml.toLowerCase().indexOf("<img") >= 0,
        truncated: viewer.item ? viewer.item.textTruncated : false,
        definition: highlighter.definition ? highlighter.definition.name : "",
        toggledSource: toggledSourceChecked
    })
    readonly property string extra: i18ncp("@info words in a markdown document", "%1 word", "%1 words", words)

    function copySelection() {
        if (!viewer.item) {
            return;
        }
        const active = sourceMode ? sourceArea : renderedArea;
        if (active.selectionEnd > active.selectionStart) {
            viewer.item.copyText(active.getText(active.selectionStart, active.selectionEnd));
        } else {
            viewer.item.copyText(viewer.item.text);
        }
    }

    function testAction() {
        if (!viewer.item) {
            return;
        }
        sourceMode = true;
        toggledSourceChecked = sourceMode && sourceArea.text === viewer.item.text;
        sourceMode = false;
    }

    Shortcut {
        sequence: "M"
        onActivated: viewer.sourceMode = !viewer.sourceMode
    }

    spacing: 0

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: Kirigami.Units.gridUnit * 2.2
        color: Kirigami.Theme.alternateBackgroundColor

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Kirigami.Units.largeSpacing
            anchors.rightMargin: Kirigami.Units.largeSpacing
            spacing: Kirigami.Units.smallSpacing

            QQC2.ToolButton {
                text: i18nc("@action:button markdown view mode", "Rendered")
                icon.name: "document-preview"
                checkable: true
                checked: !viewer.sourceMode
                activeFocusOnTab: false
                focusPolicy: Qt.NoFocus
                Accessible.name: i18nc("@action:button markdown view mode", "Rendered")
                QQC2.ToolTip.text: i18nc("@info:tooltip", "Show rendered Markdown (M)")
                QQC2.ToolTip.visible: hovered
                onClicked: viewer.sourceMode = false
            }
            QQC2.ToolButton {
                text: i18nc("@action:button markdown view mode", "Source")
                icon.name: "code-context"
                checkable: true
                checked: viewer.sourceMode
                activeFocusOnTab: false
                focusPolicy: Qt.NoFocus
                Accessible.name: i18nc("@action:button markdown view mode", "Source")
                QQC2.ToolTip.text: i18nc("@info:tooltip", "Show Markdown source (M)")
                QQC2.ToolTip.visible: hovered
                onClicked: viewer.sourceMode = true
            }
            Item {
                Layout.fillWidth: true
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

    Kirigami.InlineMessage {
        Layout.fillWidth: true
        visible: viewer.item ? viewer.item.textTruncated : false
        type: Kirigami.MessageType.Information
        position: Kirigami.InlineMessage.Position.Header
        text: i18nc("@info", "This is the beginning of the file. Open it to see all of it.")
    }

    Item {
        Layout.fillWidth: true
        Layout.fillHeight: true

        QQC2.ScrollView {
            anchors.fill: parent
            visible: !viewer.sourceMode

            QQC2.TextArea {
                id: renderedArea
                text: viewer.renderedHtml
                textFormat: TextEdit.RichText
                readOnly: true
                selectByMouse: true
                activeFocusOnPress: false
                activeFocusOnTab: false
                wrapMode: TextEdit.Wrap
                leftPadding: Kirigami.Units.largeSpacing
                rightPadding: Kirigami.Units.largeSpacing
                topPadding: Kirigami.Units.mediumSpacing
                bottomPadding: Kirigami.Units.mediumSpacing
                background: null
                Accessible.name: viewer.item ? viewer.item.name : ""
            }
        }

        QQC2.ScrollView {
            anchors.fill: parent
            visible: viewer.sourceMode

            QQC2.TextArea {
                id: sourceArea
                text: viewer.item ? viewer.item.text : ""
                textFormat: TextEdit.PlainText
                readOnly: true
                selectByMouse: true
                activeFocusOnPress: false
                activeFocusOnTab: false
                wrapMode: TextEdit.NoWrap
                font: Kirigami.Theme.fixedWidthFont
                background: null
                Accessible.name: viewer.item ? viewer.item.name : ""
            }
        }
    }

    SyntaxHighlighter {
        id: highlighter
        textEdit: sourceArea
        definition: Repository.definitionForFileName(viewer.item ? viewer.item.name : "")
        theme: Repository.defaultTheme(Kirigami.ColorUtils.brightnessForColor(Kirigami.Theme.backgroundColor) === Kirigami.ColorUtils.Dark
                                       ? Repository.DarkTheme : Repository.LightTheme)
    }
}
