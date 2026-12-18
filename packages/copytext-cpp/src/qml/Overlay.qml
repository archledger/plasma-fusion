// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later

import QtQuick
import QtQuick.Shapes
import QtQuick.Window

// One screen's overlay (CopyText board): the screen as it was at the click, under the veil (clear
// in Color picker mode); floating mode strip for Text (1), Pin (2), Color (3), QR (4) plus
// contextual OCR language / color format pills, hidden while drawing a box.
Window {
    id: overlay

    required property string screenName
    required property url picture

    property bool managedByHost: false
    property string mode: "ocr"
    property string colorFormat: "oklch"
    property real captureDpr: 1.0
    property int captureSerial: 1
    property int nativeWidth: 0
    property int nativeHeight: 0
    property real pointerX: 0
    property real pointerY: 0
    property int sampleNativeX: 0
    property int sampleNativeY: 0
    property color sampledColor: "#000000"
    property string sampledColorText: ""
    property url loupePicture: ""
    property bool hasSample: false
    property var availableLanguages: []
    property var selectedLanguages: []
    property bool languageMenuOpen: false
    property bool gestureActive: false

    signal chosen(string screenName, rect area)
    signal cancelled()
    signal modeChangedByUser(string mode)
    signal colorFormatCycleRequested()
    signal colorSampleRequested(string screenName, real logicalX, real logicalY)
    signal colorNudgeRequested(string screenName, int dx, int dy)
    signal colorPicked(string screenName, int nativeX, int nativeY)
    signal languageToggled(string code)

    // The box being drawn, in this window's logical pixels; from: where the drag started.
    property point from: Qt.point(0, 0)
    property rect box: Qt.rect(0, 0, 0, 0)
    readonly property bool drawing: mode !== "color" && (box.width > 0 || box.height > 0)
    readonly property color veil: Qt.rgba(8 / 255, 11 / 255, 22 / 255, 0.45)
    readonly property color accent: "#5b9dff"
    readonly property real dpr: overlay.devicePixelRatio > 0
        ? overlay.devicePixelRatio
        : (Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : (captureDpr > 0 ? captureDpr : 1.0))
    readonly property real hairline: Math.max(1, Math.floor(dpr + 0.25)) / dpr

    onModeChanged: {
        // Discard any in-flight pointer gesture whenever mode switches (via keyboard, toolbar, or host).
        overlay.gestureActive = false;
        overlay.box = Qt.rect(0, 0, 0, 0);
        if (overlay.mode === "color") {
            keyRoot.forceActiveFocus();
        }
    }

    function setMode(nextMode) {
        if (nextMode !== "ocr" && nextMode !== "pin" && nextMode !== "color" && nextMode !== "qr") {
            return;
        }
        overlay.gestureActive = false;
        overlay.box = Qt.rect(0, 0, 0, 0);
        overlay.languageMenuOpen = false;
        overlay.mode = nextMode;
        if (!overlay.managedByHost && nextMode === "color" && !overlay.hasSample) {
            overlay.sampleAt(overlay.width / 2, overlay.height / 2);
        }
        overlay.modeChangedByUser(nextMode);
    }

    function toggleLanguageMenu(focusFirstChip) {
        if (overlay.mode !== "ocr" || overlay.availableLanguages.length === 0) {
            return;
        }
        overlay.languageMenuOpen = !overlay.languageMenuOpen;
        if (overlay.languageMenuOpen && focusFirstChip) {
            Qt.callLater(function() {
                if (langChipRepeater.count > 0) {
                    const first = langChipRepeater.itemAt(0);
                    if (first) {
                        first.forceActiveFocus();
                    }
                }
            });
        } else if (!overlay.languageMenuOpen && focusFirstChip) {
            keyRoot.forceActiveFocus();
        }
    }

    function cycleColorFormat() {
        if (!overlay.managedByHost) {
            if (overlay.colorFormat === "oklch") {
                overlay.colorFormat = "hex";
            } else if (overlay.colorFormat === "hex") {
                overlay.colorFormat = "rgb";
            } else {
                overlay.colorFormat = "oklch";
            }
        }
        overlay.colorFormatCycleRequested();
    }

    function sampleAt(lx, ly) {
        overlay.pointerX = lx;
        overlay.pointerY = ly;
        overlay.hasSample = true;
        if (!overlay.managedByHost) {
            const dpr = overlay.captureDpr > 0 ? overlay.captureDpr : 1.0;
            const natW = overlay.nativeWidth > 0 ? overlay.nativeWidth : Math.round(overlay.width * dpr);
            const natH = overlay.nativeHeight > 0 ? overlay.nativeHeight : Math.round(overlay.height * dpr);
            const scaleX = overlay.width > 0 ? (natW / overlay.width) : dpr;
            const scaleY = overlay.height > 0 ? (natH / overlay.height) : dpr;
            const maxX = Math.max(0, natW - 1);
            const maxY = Math.max(0, natH - 1);
            overlay.sampleNativeX = Math.max(0, Math.min(maxX, Math.floor(lx * scaleX)));
            overlay.sampleNativeY = Math.max(0, Math.min(maxY, Math.floor(ly * scaleY)));
        }
        overlay.colorSampleRequested(overlay.screenName, lx, ly);
    }

    function nudgeSample(dx, dy) {
        if (!overlay.managedByHost) {
            const dpr = overlay.captureDpr > 0 ? overlay.captureDpr : 1.0;
            const natW = overlay.nativeWidth > 0 ? overlay.nativeWidth : Math.round(overlay.width * dpr);
            const natH = overlay.nativeHeight > 0 ? overlay.nativeHeight : Math.round(overlay.height * dpr);
            const scaleX = overlay.width > 0 ? (natW / overlay.width) : dpr;
            const scaleY = overlay.height > 0 ? (natH / overlay.height) : dpr;
            const maxX = Math.max(0, natW - 1);
            const maxY = Math.max(0, natH - 1);
            if (!overlay.hasSample) {
                overlay.sampleNativeX = Math.floor(maxX / 2);
                overlay.sampleNativeY = Math.floor(maxY / 2);
            }
            overlay.sampleNativeX = Math.max(0, Math.min(maxX, overlay.sampleNativeX + dx));
            overlay.sampleNativeY = Math.max(0, Math.min(maxY, overlay.sampleNativeY + dy));
            overlay.pointerX = (overlay.sampleNativeX + 0.5) / scaleX;
            overlay.pointerY = (overlay.sampleNativeY + 0.5) / scaleY;
            overlay.hasSample = true;
        }
        overlay.colorNudgeRequested(overlay.screenName, dx, dy);
    }

    function toggleLanguage(code) {
        if (!overlay.managedByHost) {
            const avail = overlay.availableLanguages || [];
            if (avail.indexOf(code) < 0) {
                return;
            }
            const cur = (overlay.selectedLanguages || []).slice();
            const idx = cur.indexOf(code);
            if (idx >= 0) {
                if (cur.length > 1) {
                    cur.splice(idx, 1);
                    overlay.selectedLanguages = cur;
                }
            } else if (cur.length < 4) {
                cur.push(code);
                overlay.selectedLanguages = cur;
            }
        }
        overlay.languageToggled(code);
    }

    function isLanguageSelected(code) {
        const cur = overlay.selectedLanguages || [];
        return cur.indexOf(code) >= 0;
    }

    function langPillLabel() {
        const sel = overlay.selectedLanguages || [];
        if (sel.length > 0) {
            return sel.join("+").toUpperCase();
        }
        const avail = overlay.availableLanguages || [];
        return avail.length > 0 ? String(avail[0]).toUpperCase() : "";
    }

    function formatPillLabel() {
        if (overlay.colorFormat === "hex") {
            return "HEX";
        }
        if (overlay.colorFormat === "rgb") {
            return "RGB";
        }
        return "OKLCH";
    }

    function modeHintText() {
        if (overlay.mode === "pin") {
            return i18nc("@info the hint over the still screen", "Draw a box to pin to screen");
        }
        if (overlay.mode === "color") {
            return i18nc("@info the hint over the still screen", "Click or Enter to pick color · Arrows nudge · Tab format");
        }
        if (overlay.mode === "qr") {
            return i18nc("@info the hint over the still screen", "Draw a box around a QR code or barcode");
        }
        return i18nc("@info the hint over the still screen", "Draw a box around the text");
    }

    color: "#000000"
    flags: Qt.FramelessWindowHint

    Item {
        id: keyRoot
        anchors.fill: parent
        focus: true

        Keys.onPressed: event => {
            if (overlay.mode !== "color") {
                return;
            }
            if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                overlay.cycleColorFormat();
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                if (overlay.managedByHost) {
                    // Let Overlay pick the centrally tracked active sample regardless of which monitor has focus.
                    overlay.colorPicked("", -1, -1);
                } else {
                    if (!overlay.hasSample) {
                        overlay.sampleAt(overlay.width / 2, overlay.height / 2);
                    }
                    overlay.colorPicked(overlay.screenName, overlay.sampleNativeX, overlay.sampleNativeY);
                }
                event.accepted = true;
                return;
            }
            const step = (event.modifiers & Qt.ShiftModifier) ? 10 : 1;
            if (event.key === Qt.Key_Left) {
                overlay.nudgeSample(-step, 0);
                event.accepted = true;
            } else if (event.key === Qt.Key_Right) {
                overlay.nudgeSample(step, 0);
                event.accepted = true;
            } else if (event.key === Qt.Key_Up) {
                overlay.nudgeSample(0, -step);
                event.accepted = true;
            } else if (event.key === Qt.Key_Down) {
                overlay.nudgeSample(0, step);
                event.accepted = true;
            }
        }
    }

    Image {
        anchors.fill: parent
        source: overlay.picture
        cache: false
        smooth: true
    }

    // The veil everywhere but the box (omitted in Color picker mode so screen colors stay true).
    Rectangle {
        visible: overlay.mode !== "color"
        width: overlay.width
        height: overlay.drawing ? overlay.box.y : overlay.height
        color: overlay.veil
    }
    Rectangle {
        visible: overlay.mode !== "color" && overlay.drawing
        y: overlay.box.y + overlay.box.height
        width: overlay.width
        height: overlay.height - y
        color: overlay.veil
    }
    Rectangle {
        visible: overlay.mode !== "color" && overlay.drawing
        y: overlay.box.y
        width: overlay.box.x
        height: overlay.box.height
        color: overlay.veil
    }
    Rectangle {
        visible: overlay.mode !== "color" && overlay.drawing
        x: overlay.box.x + overlay.box.width
        y: overlay.box.y
        width: overlay.width - x
        height: overlay.box.height
        color: overlay.veil
    }

    // The halo, then the edge, just outside the box.
    Rectangle {
        objectName: "halo"
        visible: overlay.drawing
        x: overlay.box.x - 6
        y: overlay.box.y - 6
        width: overlay.box.width + 12
        height: overlay.box.height + 12
        radius: 8
        color: "transparent"
        border.width: 4
        border.color: Qt.rgba(91 / 255, 157 / 255, 1, 0.22)
    }
    Rectangle {
        objectName: "edge"
        visible: overlay.drawing
        x: overlay.box.x - 2
        y: overlay.box.y - 2
        width: overlay.box.width + 4
        height: overlay.box.height + 4
        radius: 4
        color: "transparent"
        border.width: 2
        border.color: overlay.accent
    }

    // The hint: the island's black and type, centred 46 px from the top (under a 34 px bar).
    Rectangle {
        objectName: "hint"
        visible: !overlay.drawing
        anchors.horizontalCenter: parent.horizontalCenter
        y: 46
        height: 32
        width: hint.implicitWidth + 24
        radius: 16
        color: "#000000"
        Row {
            id: hint
            x: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 10
            Shape {
                anchors.verticalCenter: parent.verticalCenter
                width: 16
                height: 16
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    scale: Qt.size(16 / 24, 16 / 24)
                    strokeColor: "#ffffff"
                    strokeWidth: 1.8
                    fillColor: "transparent"
                    capStyle: ShapePath.RoundCap
                    joinStyle: ShapePath.RoundJoin
                    PathSvg {
                        path: "M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M8.5 9h7M8.5 12h7M8.5 15h4.5"
                    }
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: overlay.modeHintText()
                textFormat: Text.PlainText
                color: "#ffffff"
                font.pixelSize: 13
                font.weight: Font.Bold
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: i18nc("@info the hint over the still screen", "Esc cancels")
                textFormat: Text.PlainText
                color: Qt.rgba(1, 1, 1, 0.62)
                font.pointSize: 9.375 // 12.5 px at 96 dpi (pixelSize takes whole pixels)
                font.weight: Font.DemiBold
            }
        }
    }

    MouseArea {
        objectName: "canvasArea"
        anchors.fill: parent
        hoverEnabled: overlay.mode === "color"
        cursorShape: Qt.CrossCursor
        Accessible.role: Accessible.Canvas
        Accessible.name: i18nc("@info:whatsthis", "Draw a box around the text to copy it; Esc cancels")
        onPressed: mouse => {
            if (overlay.languageMenuOpen) {
                overlay.languageMenuOpen = false;
                overlay.gestureActive = false;
                return;
            }
            overlay.gestureActive = true;
            if (overlay.mode === "color") {
                overlay.sampleAt(mouse.x, mouse.y);
                return;
            }
            overlay.from = Qt.point(mouse.x, mouse.y);
            overlay.box = Qt.rect(mouse.x, mouse.y, 0, 0);
        }
        onPositionChanged: mouse => {
            if (overlay.mode === "color") {
                overlay.sampleAt(mouse.x, mouse.y);
                return;
            }
            if (!pressed || !overlay.gestureActive) {
                return;
            }
            const x = Math.max(0, Math.min(overlay.from.x, mouse.x));
            const y = Math.max(0, Math.min(overlay.from.y, mouse.y));
            overlay.box = Qt.rect(x, y, Math.min(overlay.width, Math.max(overlay.from.x, mouse.x)) - x,
                                  Math.min(overlay.height, Math.max(overlay.from.y, mouse.y)) - y);
        }
        onReleased: mouse => {
            if (!overlay.gestureActive) {
                return;
            }
            overlay.gestureActive = false;
            if (overlay.mode === "color") {
                overlay.sampleAt(mouse.x, mouse.y);
                overlay.colorPicked(overlay.screenName, overlay.sampleNativeX, overlay.sampleNativeY);
                return;
            }
            if (overlay.box.width >= 4 && overlay.box.height >= 4) {
                overlay.chosen(overlay.screenName, overlay.box);
            } else {
                overlay.cancelled();
            }
        }
    }

    // Freeze-zoom 15x15 pixel loupe card in Color picker mode, auto-flipping near screen edges.
    Rectangle {
        id: colorLoupe
        objectName: "colorLoupe"
        visible: overlay.mode === "color" && overlay.hasSample
        z: 8
        width: 214
        height: 234
        radius: 12
        color: Qt.rgba(10 / 255, 12 / 255, 18 / 255, 0.94)
        border.width: overlay.hairline
        border.color: Qt.rgba(1, 1, 1, 0.18)

        readonly property real preferredX: (overlay.pointerX + 20 + width > overlay.width - 8)
            ? (overlay.pointerX - 20 - width)
            : (overlay.pointerX + 20)
        readonly property real preferredY: (overlay.pointerY + 20 + height > overlay.height - 8)
            ? (overlay.pointerY - 20 - height)
            : (overlay.pointerY + 20)
        x: Math.max(8, Math.min(Math.max(8, overlay.width - width - 8), preferredX))
        y: Math.max(8, Math.min(Math.max(8, overlay.height - height - 8), preferredY))

        // 15x15 native pixels stretched to 180x180 (12 px per pixel, nearest-neighbor).
        Rectangle {
            id: loupeFrame
            anchors.horizontalCenter: parent.horizontalCenter
            y: 12
            width: 180
            height: 180
            radius: 6
            color: "#101218"
            border.width: overlay.hairline
            border.color: Qt.rgba(1, 1, 1, 0.22)
            clip: true

            Image {
                anchors.fill: parent
                source: overlay.loupePicture
                cache: false
                smooth: false
                fillMode: Image.Stretch
            }

            // Center pixel reticle (cell 7,7 of 15x15 at 12 px/cell).
            Rectangle {
                x: 84
                y: 84
                width: 12
                height: 12
                color: "transparent"
                border.width: 2
                border.color: "#ffffff"
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 2
                    color: "transparent"
                    border.width: overlay.hairline
                    border.color: "#000000"
                }
            }
        }

        Row {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.leftMargin: 13
            anchors.rightMargin: 13
            anchors.bottomMargin: 10
            spacing: 8

            Rectangle {
                width: 20
                height: 20
                radius: 5
                anchors.verticalCenter: parent.verticalCenter
                color: overlay.sampledColor
                border.width: overlay.hairline
                border.color: Qt.rgba(1, 1, 1, 0.45)
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 28
                spacing: 1

                Text {
                    objectName: "loupeColorText"
                    width: parent.width
                    text: overlay.sampledColorText.length > 0 ? overlay.sampledColorText : overlay.formatPillLabel()
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: "#ffffff"
                    font.pixelSize: 11
                    font.weight: Font.Bold
                }
                Text {
                    width: parent.width
                    text: overlay.sampleNativeX + ", " + overlay.sampleNativeY + " · " + overlay.formatPillLabel()
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Qt.rgba(1, 1, 1, 0.62)
                    font.pixelSize: 10
                    font.weight: Font.Medium
                }
            }
        }
    }

    // Floating mode strip toolbar directly beneath the hint pill; hides cleanly while drawing.
    Rectangle {
        id: modeToolbar
        objectName: "modeToolbar"
        visible: !overlay.drawing && overlay.height >= 130
        anchors.horizontalCenter: parent.horizontalCenter
        y: 84
        height: 34
        width: toolbarRow.implicitWidth + 16
        radius: 17
        color: "#000000"
        border.width: overlay.hairline
        border.color: Qt.rgba(1, 1, 1, 0.14)
        z: 10

        Row {
            id: toolbarRow
            anchors.centerIn: parent
            spacing: 4

            // Text (1)
            Rectangle {
                objectName: "modeBtn_ocr"
                height: 26
                width: ocrBtnRow.implicitWidth + 16
                radius: 13
                color: overlay.mode === "ocr" ? overlay.accent : (ocrBtnMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "transparent")
                border.width: activeFocus ? overlay.hairline : 0
                border.color: "#ffffff"
                activeFocusOnTab: visible && overlay.mode !== "color"
                Accessible.role: Accessible.Button
                Accessible.name: i18nc("@action:button", "Text mode (1)")
                Accessible.onPressAction: overlay.setMode("ocr")
                Keys.onReturnPressed: overlay.setMode("ocr")
                Keys.onEnterPressed: overlay.setMode("ocr")
                Keys.onSpacePressed: overlay.setMode("ocr")
                Row {
                    id: ocrBtnRow
                    anchors.centerIn: parent
                    spacing: 5
                    Text {
                        text: i18nc("@action:button short mode label", "Text")
                        textFormat: Text.PlainText
                        color: "#ffffff"
                        font.pixelSize: 12
                        font.weight: overlay.mode === "ocr" ? Font.Bold : Font.DemiBold
                    }
                    Text {
                        text: "1"
                        textFormat: Text.PlainText
                        color: Qt.rgba(1, 1, 1, overlay.mode === "ocr" ? 0.9 : 0.55)
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
                MouseArea {
                    id: ocrBtnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: overlay.setMode("ocr")
                }
            }

            // Pin (2)
            Rectangle {
                objectName: "modeBtn_pin"
                height: 26
                width: pinBtnRow.implicitWidth + 16
                radius: 13
                color: overlay.mode === "pin" ? overlay.accent : (pinBtnMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "transparent")
                border.width: activeFocus ? overlay.hairline : 0
                border.color: "#ffffff"
                activeFocusOnTab: visible && overlay.mode !== "color"
                Accessible.role: Accessible.Button
                Accessible.name: i18nc("@action:button", "Pin mode (2)")
                Accessible.onPressAction: overlay.setMode("pin")
                Keys.onReturnPressed: overlay.setMode("pin")
                Keys.onEnterPressed: overlay.setMode("pin")
                Keys.onSpacePressed: overlay.setMode("pin")
                Row {
                    id: pinBtnRow
                    anchors.centerIn: parent
                    spacing: 5
                    Text {
                        text: i18nc("@action:button short mode label", "Pin")
                        textFormat: Text.PlainText
                        color: "#ffffff"
                        font.pixelSize: 12
                        font.weight: overlay.mode === "pin" ? Font.Bold : Font.DemiBold
                    }
                    Text {
                        text: "2"
                        textFormat: Text.PlainText
                        color: Qt.rgba(1, 1, 1, overlay.mode === "pin" ? 0.9 : 0.55)
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
                MouseArea {
                    id: pinBtnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: overlay.setMode("pin")
                }
            }

            // Color (3)
            Rectangle {
                objectName: "modeBtn_color"
                height: 26
                width: colorBtnRow.implicitWidth + 16
                radius: 13
                color: overlay.mode === "color" ? overlay.accent : (colorBtnMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "transparent")
                border.width: activeFocus ? overlay.hairline : 0
                border.color: "#ffffff"
                activeFocusOnTab: visible && overlay.mode !== "color"
                Accessible.role: Accessible.Button
                Accessible.name: i18nc("@action:button", "Color picker mode (3)")
                Accessible.onPressAction: overlay.setMode("color")
                Keys.onReturnPressed: overlay.setMode("color")
                Keys.onEnterPressed: overlay.setMode("color")
                Keys.onSpacePressed: overlay.setMode("color")
                Row {
                    id: colorBtnRow
                    anchors.centerIn: parent
                    spacing: 5
                    Text {
                        text: i18nc("@action:button short mode label", "Color")
                        textFormat: Text.PlainText
                        color: "#ffffff"
                        font.pixelSize: 12
                        font.weight: overlay.mode === "color" ? Font.Bold : Font.DemiBold
                    }
                    Text {
                        text: "3"
                        textFormat: Text.PlainText
                        color: Qt.rgba(1, 1, 1, overlay.mode === "color" ? 0.9 : 0.55)
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
                MouseArea {
                    id: colorBtnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: overlay.setMode("color")
                }
            }

            // QR (4)
            Rectangle {
                objectName: "modeBtn_qr"
                height: 26
                width: qrBtnRow.implicitWidth + 16
                radius: 13
                color: overlay.mode === "qr" ? overlay.accent : (qrBtnMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "transparent")
                border.width: activeFocus ? overlay.hairline : 0
                border.color: "#ffffff"
                activeFocusOnTab: visible && overlay.mode !== "color"
                Accessible.role: Accessible.Button
                Accessible.name: i18nc("@action:button", "QR and barcode mode (4)")
                Accessible.onPressAction: overlay.setMode("qr")
                Keys.onReturnPressed: overlay.setMode("qr")
                Keys.onEnterPressed: overlay.setMode("qr")
                Keys.onSpacePressed: overlay.setMode("qr")
                Row {
                    id: qrBtnRow
                    anchors.centerIn: parent
                    spacing: 5
                    Text {
                        text: i18nc("@action:button short mode label", "QR")
                        textFormat: Text.PlainText
                        color: "#ffffff"
                        font.pixelSize: 12
                        font.weight: overlay.mode === "qr" ? Font.Bold : Font.DemiBold
                    }
                    Text {
                        text: "4"
                        textFormat: Text.PlainText
                        color: Qt.rgba(1, 1, 1, overlay.mode === "qr" ? 0.9 : 0.55)
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
                MouseArea {
                    id: qrBtnMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: overlay.setMode("qr")
                }
            }

            // Divider before mode-contextual pill
            Rectangle {
                visible: (overlay.mode === "ocr" && overlay.availableLanguages.length > 0) || overlay.mode === "color"
                width: overlay.hairline
                height: 16
                anchors.verticalCenter: parent.verticalCenter
                color: Qt.rgba(1, 1, 1, 0.22)
            }

            // Contextual OCR language pill (Text mode when installed languages exist; L also toggles)
            Rectangle {
                objectName: "ocrLangButton"
                visible: overlay.mode === "ocr" && overlay.availableLanguages.length > 0
                height: 26
                width: ocrLangRow.implicitWidth + 16
                radius: 13
                color: overlay.languageMenuOpen ? Qt.rgba(91 / 255, 157 / 255, 1, 0.35)
                                                : (ocrLangMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.08))
                border.width: overlay.hairline
                border.color: activeFocus ? "#ffffff" : (overlay.languageMenuOpen ? overlay.accent : Qt.rgba(1, 1, 1, 0.18))
                activeFocusOnTab: visible
                Accessible.role: Accessible.Button
                Accessible.name: i18nc("@action:button", "OCR languages")
                Accessible.onPressAction: overlay.toggleLanguageMenu(false)
                Keys.onReturnPressed: overlay.toggleLanguageMenu(true)
                Keys.onEnterPressed: overlay.toggleLanguageMenu(true)
                Keys.onSpacePressed: overlay.toggleLanguageMenu(true)
                Row {
                    id: ocrLangRow
                    anchors.centerIn: parent
                    spacing: 4
                    Text {
                        text: overlay.langPillLabel()
                        textFormat: Text.PlainText
                        color: "#ffffff"
                        font.pixelSize: 11
                        font.weight: Font.Bold
                    }
                    Text {
                        text: overlay.languageMenuOpen ? "▴" : "▾"
                        textFormat: Text.PlainText
                        color: Qt.rgba(1, 1, 1, 0.72)
                        font.pixelSize: 10
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
                MouseArea {
                    id: ocrLangMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: overlay.toggleLanguageMenu(false)
                }
            }

            // Contextual Color format pill (Color mode; Tab also cycles)
            Rectangle {
                objectName: "colorFormatButton"
                visible: overlay.mode === "color"
                height: 26
                width: colorFmtText.implicitWidth + 18
                radius: 13
                color: colorFmtMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.18) : Qt.rgba(1, 1, 1, 0.10)
                border.width: overlay.hairline
                border.color: activeFocus ? "#ffffff" : Qt.rgba(1, 1, 1, 0.22)
                activeFocusOnTab: false
                Accessible.role: Accessible.Button
                Accessible.name: i18nc("@action:button", "Cycle color format (Tab)")
                Accessible.onPressAction: overlay.cycleColorFormat()
                Keys.onReturnPressed: overlay.cycleColorFormat()
                Keys.onEnterPressed: overlay.cycleColorFormat()
                Keys.onSpacePressed: overlay.cycleColorFormat()
                Text {
                    id: colorFmtText
                    anchors.centerIn: parent
                    text: overlay.formatPillLabel()
                    textFormat: Text.PlainText
                    color: "#ffffff"
                    font.pixelSize: 11
                    font.weight: Font.Bold
                }
                MouseArea {
                    id: colorFmtMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: overlay.cycleColorFormat()
                }
            }
        }
    }

    // Inline OCR language chip dropdown (1 to 4 installed Tesseract languages, persisted to spectaclerc).
    Rectangle {
        id: ocrLangMenu
        objectName: "ocrLangMenu"
        visible: !overlay.drawing && overlay.mode === "ocr" && overlay.languageMenuOpen && overlay.availableLanguages.length > 0
        anchors.horizontalCenter: parent.horizontalCenter
        y: 124
        readonly property real maxChipHeight: Math.max(40, overlay.height - y - 16 - 20 - langCaption.implicitHeight - 8)
        width: langMenuCol.width + 24
        height: langMenuCol.implicitHeight + 20
        radius: 14
        color: Qt.rgba(10 / 255, 12 / 255, 18 / 255, 0.95)
        border.width: overlay.hairline
        border.color: Qt.rgba(1, 1, 1, 0.18)
        clip: true
        z: 20

        Column {
            id: langMenuCol
            anchors.centerIn: parent
            width: Math.min(360, Math.max(180, overlay.width - 56))
            spacing: 8

            Flickable {
                id: langChipFlick
                objectName: "langChipFlick"
                width: parent.width
                height: Math.min(langChipFlow.implicitHeight, ocrLangMenu.maxChipHeight)
                contentWidth: width
                contentHeight: langChipFlow.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick

                Flow {
                    id: langChipFlow
                    width: langChipFlick.width
                    spacing: 6

                    Repeater {
                        id: langChipRepeater
                        model: overlay.availableLanguages
                        delegate: Rectangle {
                            id: langChip
                            required property string modelData
                            readonly property bool active: (overlay.selectedLanguages || []).indexOf(modelData) >= 0
                            objectName: "langChip_" + modelData
                            height: 26
                            width: chipLabel.implicitWidth + 18
                            radius: 13
                            color: active ? overlay.accent : (chipMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.08))
                            border.width: overlay.hairline
                            border.color: activeFocus ? "#ffffff" : (active ? overlay.accent : Qt.rgba(1, 1, 1, 0.16))
                            activeFocusOnTab: ocrLangMenu.visible
                            Accessible.role: Accessible.Button
                            Accessible.name: i18nc("@action:button", "Toggle OCR language %1", modelData)
                            Accessible.onPressAction: overlay.toggleLanguage(langChip.modelData)
                            Keys.onReturnPressed: overlay.toggleLanguage(langChip.modelData)
                            Keys.onEnterPressed: overlay.toggleLanguage(langChip.modelData)
                            Keys.onSpacePressed: overlay.toggleLanguage(langChip.modelData)

                            onActiveFocusChanged: {
                                if (activeFocus) {
                                    if (y < langChipFlick.contentY) {
                                        langChipFlick.contentY = y;
                                    } else if (y + height > langChipFlick.contentY + langChipFlick.height) {
                                        langChipFlick.contentY = Math.max(0, y + height - langChipFlick.height);
                                    }
                                }
                            }

                            Text {
                                id: chipLabel
                                anchors.centerIn: parent
                                text: langChip.modelData
                                textFormat: Text.PlainText
                                color: "#ffffff"
                                font.pixelSize: 12
                                font.weight: langChip.active ? Font.Bold : Font.DemiBold
                            }

                            MouseArea {
                                id: chipMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: overlay.toggleLanguage(langChip.modelData)
                            }
                        }
                    }
                }
            }

            Text {
                id: langCaption
                width: parent.width
                text: i18nc("@info helper caption in OCR language selector", "Select 1 to 4 installed languages")
                textFormat: Text.PlainText
                color: Qt.rgba(1, 1, 1, 0.62)
                font.pixelSize: 11
                horizontalAlignment: Text.AlignHCenter
            }
        }
    }

    Shortcut {
        sequence: "Escape"
        onActivated: overlay.cancelled()
    }
    Shortcut {
        sequence: "1"
        onActivated: overlay.setMode("ocr")
    }
    Shortcut {
        sequence: "2"
        onActivated: overlay.setMode("pin")
    }
    Shortcut {
        sequence: "3"
        onActivated: overlay.setMode("color")
    }
    Shortcut {
        sequence: "4"
        onActivated: overlay.setMode("qr")
    }
    Shortcut {
        enabled: !overlay.drawing && overlay.mode === "ocr" && overlay.availableLanguages.length > 0
        sequence: "L"
        onActivated: overlay.toggleLanguageMenu(true)
    }
}
